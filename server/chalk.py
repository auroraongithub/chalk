"""chalk server: takes a class recording in pieces, transcribes each one as it arrives, writes notes after class
and hands them to the connectors (toybox, a folder, ...). Standard library only; the engines, the notes writer and
the connectors are small modules picked by config.json.

Run: python server/chalk.py   (config.json next to this file, see config.example.json)
"""

import json
import os
import subprocess
import re
import secrets
import sys
import threading
import time
import traceback
import wave
import array
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlparse, parse_qs

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

import engines  # noqa: E402
import connectors  # noqa: E402
from notes import writer as notes_writer  # noqa: E402
from notes import tools as study_tools  # noqa: E402


def load_config():
    p = os.environ.get("CHALK_CONFIG") or os.path.join(HERE, "config.json")
    if not os.path.exists(p):
        p = os.path.join(HERE, "config.example.json")
    with open(p, encoding="utf-8") as f:
        cfg = json.load(f)
    cfg["_dir"] = os.path.dirname(os.path.abspath(p))
    return cfg


CFG = load_config()
DATA = os.path.abspath(os.path.join(CFG["_dir"], CFG.get("data", "data")))
WWW = os.path.abspath(os.path.join(CFG["_dir"], CFG.get("www", "../dist")))
os.makedirs(os.path.join(DATA, "sessions"), exist_ok=True)


def dotenv():
    """KEY=value lines from .env next to this file (read each time, so a new key needs no restart)."""
    out = {}
    p = os.path.join(CFG["_dir"], ".env")
    if os.path.exists(p):
        with open(p, encoding="utf-8") as fh:
            for line in fh:
                line = line.strip()
                if line and not line.startswith("#") and "=" in line:
                    k, v = line.split("=", 1)
                    out[k.strip()] = v.strip().strip('"').strip("'")
    return out


def read_secret(spec, name):
    """A secret from {name}_env (environment or .env) or {name}_file (path) in a config block."""
    env = spec.get(name + "_env")
    if env and (os.environ.get(env) or dotenv().get(env)):
        return (os.environ.get(env) or dotenv()[env]).strip()
    f = spec.get(name + "_file")
    if f:
        f = os.path.expanduser(f)
        if not os.path.isabs(f):
            f = os.path.join(CFG["_dir"], f)
        if os.path.exists(f):
            with open(f, encoding="utf-8") as fh:
                return fh.read().strip()
    return ""


def server_token():
    t = read_secret(CFG, "token")
    if t:
        return t
    f = os.path.join(CFG["_dir"], CFG.get("token_file") or "token.txt")
    t = secrets.token_urlsafe(24)
    with open(f, "w", encoding="utf-8") as fh:
        fh.write(t)
    try:
        os.chmod(f, 0o600)
    except OSError:
        pass
    print("made a new token in", f)
    return t


TOKEN = server_token()
ENGINE = engines.make(CFG.get("engine") or {"kind": "fake"}, read_secret)
CONNECTORS = connectors.make_all(CFG.get("connectors") or [], read_secret)
LOCK = threading.RLock()
VERSION = "0.1"
_CS = {"at": 0, "v": None}


def claude_status():
    if time.time() - _CS["at"] > 60 or _CS["v"] is None:
        try:
            _CS["v"] = notes_writer.provider(CFG.get("notes") or {}).status()
        except Exception as e:
            _CS["v"] = {"ok": False, "detail": type(e).__name__}
        _CS["at"] = time.time()
    return _CS["v"]


PAIR = os.path.join(DATA, "pair.json")
_FAILS = []


def claim_pair(code):
    """Trade the one-time code from `chalk.py pair` for the token. 20 wrong tries per 10 min lock it."""
    now = time.time()
    _FAILS[:] = [t for t in _FAILS if now - t < 600]
    if len(_FAILS) >= 20:
        return None
    p = jload(PAIR)
    code = re.sub(r"[^A-Z0-9]", "", code.upper())
    if p and code and now < p.get("exp", 0) and secrets.compare_digest(code, p.get("code", "")):
        os.remove(PAIR)
        return TOKEN
    _FAILS.append(now)
    return None


def new_pair_code():
    code = "".join(secrets.choice("ABCDEFGHJKLMNPQRSTUVWXYZ23456789") for _ in range(8))
    jsave(PAIR, {"code": code, "exp": time.time() + 600})
    try:
        os.chmod(PAIR, 0o600)
    except OSError:
        pass
    return code
WAKE = threading.Event()

# ---------------------------------------------------------------- sessions on disk


def sdir(sid):
    if not re.fullmatch(r"[A-Za-z0-9_-]{6,40}", sid or ""):
        raise KeyError(sid)
    return os.path.join(DATA, "sessions", sid)


def jload(p, d=None):
    try:
        with open(p, encoding="utf-8") as f:
            return json.load(f)
    except (OSError, ValueError):
        return d


def jsave(p, o):
    tmp = p + ".tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump(o, f, ensure_ascii=False, indent=1)
    os.replace(tmp, p)


def meta(sid):
    m = jload(os.path.join(sdir(sid), "meta.json"))
    if m is None:
        raise KeyError(sid)
    return m


def save_meta(sid, m):
    jsave(os.path.join(sdir(sid), "meta.json"), m)


def segs_of(sid):
    """All transcript pieces in order: [{n, t0, segs:[{t, e, text}]}]."""
    out = []
    p = os.path.join(sdir(sid), "transcript.jsonl")
    if os.path.exists(p):
        with open(p, encoding="utf-8") as f:
            for line in f:
                line = line.strip()
                if line:
                    out.append(json.loads(line))
    last = {}
    for x in out:  # a piece sent again (edited or retried) replaces the earlier one
        last[x["n"]] = x
    return [last[k] for k in sorted(last)]


def new_session(subject, title, sid=None):
    sid = sid or (time.strftime("%Y%m%d-%H%M%S") + "-" + secrets.token_hex(3))
    if os.path.exists(os.path.join(sdir(sid), "meta.json")):
        return meta(sid)
    os.makedirs(os.path.join(sdir(sid), "chunks"))
    m = {
        "id": sid,
        "subject": subject.strip() or "Class",
        "title": title.strip(),
        "started": time.time(),
        "state": "live",  # live -> ending -> notes -> ready | failed
        "chunks": {},  # n -> {t0, dur, state: queued|done|silent|failed, err?}
        "notes_state": "",
        "sent": {},
    }
    save_meta(sid, m)
    return m


# ---------------------------------------------------------------- audio


def wav_rms(path):
    """Loudness of a 16-bit PCM wav, 0..1. Used to skip silent pieces (whisper invents text on silence)."""
    try:
        with wave.open(path, "rb") as w:
            if w.getsampwidth() != 2:
                return 1.0
            a = array.array("h", w.readframes(w.getnframes()))
    except (wave.Error, EOFError, OSError):
        return 1.0
    if not a:
        return 0.0
    step = max(1, len(a) // 40000)
    s = 0
    n = 0
    for i in range(0, len(a), step):
        s += a[i] * a[i]
        n += 1
    return (s / n) ** 0.5 / 32768


JUNK = re.compile(
    r"^\s*(thank you\.?|thanks for watching!?|subscribe.*|please subscribe.*|you|\.+|music|\[.*\]|\(.*\))\s*$", re.I
)


def clean_segs(segs, t0):
    out = []
    for s in segs:
        text = (s.get("text") or "").strip()
        if not text or JUNK.match(text):
            continue
        if s.get("no_speech", 0) > 0.7 and s.get("logprob", 0) < -0.8:
            continue
        if out and out[-1]["text"] == text:  # whisper loops
            continue
        out.append({"t": round(t0 + s.get("start", 0), 2), "e": round(t0 + s.get("end", 0), 2), "text": text})
    return out


# ---------------------------------------------------------------- the transcription worker (one at a time)


def prompt_for(sid, m, before_n):
    """Whisper prompt: subject words + the end of what came before, so spellings and the Taglish style carry on."""
    prev = [x for x in segs_of(sid) if x["n"] < before_n]
    tail = " ".join(s["text"] for x in prev[-3:] for s in x["segs"])[-400:]
    base = CFG.get("prompt") or "Lecture in Taglish (Filipino and English mixed). Sige, so ang next topic natin is"
    terms = ", ".join(m.get("terms") or [])
    p = "%s %s. %s %s" % (m["subject"], ("Terms: " + terms + ".") if terms else "", base if not tail else "", tail)
    return p.strip()


def next_job():
    with LOCK:
        best = None
        for sid in sorted(os.listdir(os.path.join(DATA, "sessions"))):
            try:
                m = meta(sid)
            except KeyError:
                continue
            for n, c in m["chunks"].items():
                if c["state"] == "queued":
                    k = (m["started"], int(n))
                    if best is None or k < best[0]:
                        best = (k, sid, int(n))
            if (m["state"] == "ending" and not any(c["state"] == "queued" for c in m["chunks"].values())
                    and len(m["chunks"]) >= int(m.get("expect") or 0)):
                m["state"] = "notes"
                save_meta(sid, m)
                make_notes(sid)
        return best


def transcribe(sid, n):
    m = meta(sid)
    c = m["chunks"][str(n)]
    path = os.path.join(sdir(sid), "chunks", "%05d.wav" % n)
    rms = wav_rms(path)
    if rms < CFG.get("silence_rms", 0.004):
        state, segs, err = "silent", [], ""
    else:
        try:
            t = time.time()
            raw = ENGINE.transcribe(path, prompt=prompt_for(sid, m, n), language=CFG.get("language"))
            segs = clean_segs(raw, c["t0"])
            state, err = "done", ""
            print("piece %s/%d: %d lines in %.1fs" % (sid, n, len(segs), time.time() - t))
        except Exception as e:  # keep going, the piece can be retried
            traceback.print_exc()
            state, segs, err = "failed", [], "%s: %s" % (type(e).__name__, str(e)[:300])
    with LOCK:
        m = meta(sid)
        m["chunks"][str(n)].update(state=state, err=err, at=time.time())
        if segs:
            with open(os.path.join(sdir(sid), "transcript.jsonl"), "a", encoding="utf-8") as f:
                f.write(json.dumps({"n": n, "t0": c["t0"], "segs": segs}, ensure_ascii=False) + "\n")
        save_meta(sid, m)


def worker():
    while True:
        try:
            job = next_job()
        except Exception:
            traceback.print_exc()
            job = None
        if job:
            transcribe(job[1], job[2])
            continue
        WAKE.wait(5)
        WAKE.clear()


# ---------------------------------------------------------------- notes + connectors


def fmt_t(t):
    t = int(t)
    return "%d:%02d:%02d" % (t // 3600, t // 60 % 60, t % 60) if t >= 3600 else "%02d:%02d" % (t // 60, t % 60)


def transcript_text(sid, marks=True):
    """The transcript as [mm:ss] lines, with MARK lines where the student flagged a moment."""
    rows = []
    for x in segs_of(sid):
        for s in x["segs"]:
            rows.append((s["t"], 1, "[%s] %s" % (fmt_t(s["t"]), s["text"])))
    if marks:
        for t in meta(sid).get("marks") or []:
            rows.append((float(t), 0, "[%s] MARK (the student flagged this moment as important)" % fmt_t(t)))
    rows.sort()
    return "\n".join(r[2] for r in rows)


def materials(sid):
    return jload(os.path.join(sdir(sid), "materials.json"), [])


def material_text(items):
    out = []
    for it in items:
        where = (" (taken at [%s])" % fmt_t(it["t"])) if it.get("t") is not None else ""
        out.append("--- %s%s ---\n%s" % (it.get("name") or it.get("kind") or "material", where, it.get("text", "")))
    return "\n\n".join(out)


def save_notes(sid, md):
    with open(os.path.join(sdir(sid), "notes.md"), "w", encoding="utf-8") as f:
        f.write(md.strip() + "\n")


def job(sid, label, fn, ok_state="ready"):
    """Run a notes job in the background; the class shows state 'updating' (or 'notes') until it's done."""

    def run():
        try:
            md = fn()
            if not md.strip():
                raise ValueError("empty reply")
            save_notes(sid, md)
            with LOCK:
                m = meta(sid)
                m.update(state=ok_state, notes_state="", job="", notes_at=time.time())
                save_meta(sid, m)
            if CFG.get("auto_send", True):
                send(sid, [c.id for c in CONNECTORS if c.auto])
            if not speakers(sid):
                label_speakers(sid)  # the recording came before the transcript was complete
        except Exception as e:
            traceback.print_exc()
            with LOCK:
                m = meta(sid)
                had = bool(read_notes(sid))
                m.update(state="ready" if had else "failed", job="",
                         notes_state="%s failed: %s: %s" % (label, type(e).__name__, str(e)[:300]))
                save_meta(sid, m)

    threading.Thread(target=run, daemon=True).start()


# ---------------------------------------------------------------- speakers (who said each line)

DIAR_PY = os.path.expanduser(os.environ.get("CHALK_DIAR_PY", "~/chalk-diar/bin/python"))
DIAR_LOCK = threading.Lock()


def diar_lines(sid):
    """Every transcript line's (start, end), in transcript order."""
    return [(s["t"], s.get("e") or s["t"]) for x in segs_of(sid) for s in x["segs"]]


def speakers(sid):
    """{"lines": [[t, who], ...], "main": n} once the recording has been labeled, else None."""
    return jload(os.path.join(sdir(sid), "speakers.json"))


def label_speakers(sid):
    """Run diarize.py on the class recording (its own venv, one class at a time) and keep a speaker per line."""
    rec = os.path.join(sdir(sid), "recording.m4a")
    if not (os.path.exists(rec) and os.path.exists(DIAR_PY)):
        return

    def run():
        with DIAR_LOCK:
            try:
                lines = diar_lines(sid)
                if not lines:
                    return
                lp = os.path.join(sdir(sid), "lines.json")
                jsave(lp, lines)
                out = subprocess.run([DIAR_PY, os.path.join(HERE, "diarize.py"), rec, lp],
                                     capture_output=True, text=True, timeout=3600, check=True).stdout
                o = json.loads(out)
                jsave(os.path.join(sdir(sid), "speakers.json"),
                      {"lines": [[t, w] for (t, _), w in zip(lines, o["who"])], "main": o["main"],
                       "talk": o["talk"], "secs": o["secs"], "at": time.time()})
            except Exception:
                traceback.print_exc()

    threading.Thread(target=run, daemon=True).start()


def make_notes(sid):
    m = meta(sid)
    text = transcript_text(sid)

    def fn():
        if not text.strip():
            raise ValueError("nothing was transcribed")
        md = notes_writer.write(CFG.get("notes") or {}, m, text)
        mats = materials(sid)
        if mats:
            md = notes_writer.add_material(CFG.get("notes") or {}, m, md, text, material_text(mats))
        return md

    job(sid, "notes", fn)


def read_notes(sid):
    p = os.path.join(sdir(sid), "notes.md")
    if not os.path.exists(p):
        return ""
    with open(p, encoding="utf-8") as f:
        return f.read()


def send(sid, ids):
    m = meta(sid)
    md = read_notes(sid)
    res = {}
    for c in CONNECTORS:
        if c.id not in ids:
            continue
        try:
            res[c.id] = {"ok": True, "msg": c.send(m, md, transcript_text(sid)), "at": time.time()}
        except Exception as e:
            traceback.print_exc()
            res[c.id] = {"ok": False, "msg": "%s: %s" % (type(e).__name__, str(e)[:300]), "at": time.time()}
    with LOCK:
        m = meta(sid)
        m.setdefault("sent", {}).update(res)
        save_meta(sid, m)
    return res


# ---------------------------------------------------------------- http

MIME = {".html": "text/html; charset=utf-8", ".js": "text/javascript", ".css": "text/css", ".json": "application/json",
        ".svg": "image/svg+xml", ".png": "image/png", ".webp": "image/webp", ".woff2": "font/woff2",
        ".webmanifest": "application/manifest+json"}


class H(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, fmt, *a):
        if os.environ.get("CHALK_LOG"):
            sys.stderr.write("%s %s\n" % (self.command, self.path))

    def cors(self):
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Access-Control-Allow-Headers", "Authorization, Content-Type")
        self.send_header("Access-Control-Allow-Methods", "GET, POST, PUT, DELETE, OPTIONS")

    def reply(self, code, obj=None, raw=None, ctype="application/json"):
        body = raw if raw is not None else json.dumps(obj, ensure_ascii=False).encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.cors()
        self.end_headers()
        self.wfile.write(body)

    def body(self, limit=40 << 20):
        n = int(self.headers.get("Content-Length") or 0)
        if n > limit:
            raise ValueError("too big")
        return self.rfile.read(n) if n else b""

    def jbody(self):
        b = self.body(1 << 20)
        return json.loads(b or b"{}")

    def authed(self):
        a = self.headers.get("Authorization") or ""
        return secrets.compare_digest(a.encode(), ("Bearer " + TOKEN).encode())

    def do_OPTIONS(self):
        self.send_response(204)
        self.cors()
        self.send_header("Content-Length", "0")
        self.end_headers()

    def do_GET(self):
        self.route("GET")

    def do_POST(self):
        self.route("POST")

    def do_PUT(self):
        self.route("PUT")

    def do_DELETE(self):
        self.route("DELETE")

    def route(self, method):
        u = urlparse(self.path)
        parts = [p for p in u.path.split("/") if p]
        if not parts or parts[0] != "api":
            if method == "GET":
                return self.static(u.path)
            return self.reply(404, {"error": "not found"})
        if parts == ["api", "ping"]:
            return self.reply(200, {"ok": True, "app": "chalk", "engine": ENGINE.name})
        if parts == ["api", "pair"] and method == "POST":
            try:
                code = str(self.jbody().get("code") or "")
            except ValueError:
                code = ""
            tok = claim_pair(code)
            if not tok:
                return self.reply(403, {"error": "wrong or expired code"})
            return self.reply(200, {"token": tok})
        if not self.authed():
            return self.reply(401, {"error": "token"})
        q = {k: v[0] for k, v in parse_qs(u.query).items()}
        try:
            return self.api(method, parts[1:], q)
        except KeyError:
            return self.reply(404, {"error": "no such class"})
        except ValueError as e:
            return self.reply(400, {"error": str(e)})

    def api(self, method, p, q):
        if p == ["transcribe"] and method == "GET":
            # the phone sends its audio straight to Groq when online; the key lives in groq_key.txt next to this file
            key = read_secret({"key_file": "groq_key.txt", "key_env": "GROQ_API_KEY"}, "key")
            # Cloudflare Workers AI takes over when Groq's free limit is reached (CF_ACCOUNT_ID, CF_API_TOKEN in .env)
            acct = read_secret({"v_env": "CF_ACCOUNT_ID"}, "v")
            tok = read_secret({"v_env": "CF_API_TOKEN"}, "v")
            cf = {"account": acct, "token": tok} if acct and tok else None
            return self.reply(200, {"groq_key": key or None, "cloudflare": cf, "model": "whisper-large-v3-turbo"})
        if p == ["info"] and method == "GET":
            return self.reply(200, {
                "app": "chalk",
                "version": VERSION,
                "claude": claude_status(),
                "engine": ENGINE.name,
                "connectors": [{"id": c.id, "name": c.name, "auto": c.auto} for c in CONNECTORS],
                "subjects": sorted({meta(s)["subject"] for s in os.listdir(os.path.join(DATA, "sessions"))
                                    if os.path.exists(os.path.join(DATA, "sessions", s, "meta.json"))}),
            })
        if p == ["s"] and method == "GET":
            rows = []
            for s in sorted(os.listdir(os.path.join(DATA, "sessions")), reverse=True)[:200]:
                try:
                    m = meta(s)
                except KeyError:
                    continue
                rows.append({k: m.get(k) for k in ("id", "subject", "title", "started", "state", "dur")})
            return self.reply(200, {"sessions": rows})
        if p == ["s"] and method == "POST":
            b = self.jbody()
            m = new_session(str(b.get("subject") or ""), str(b.get("title") or ""), b.get("id") or None)
            if b.get("started"):
                m["started"] = float(b["started"])
                save_meta(m["id"], m)
            return self.reply(200, m)
        if p == ["ask"] and method == "POST":
            # a question across several classes of a subject
            b = self.jbody()
            ids = [i for i in (b.get("ids") or []) if isinstance(i, str)][:60]
            q2 = str(b.get("q") or "").strip()
            if not ids or not q2:
                raise ValueError("pick some classes and ask something")
            classes = sorted(((meta(i), read_notes(i), transcript_text(i)) for i in ids),
                             key=lambda c: c[0].get("started") or 0)
            a = notes_writer.ask_many(CFG.get("notes") or {}, str(b.get("subject") or classes[0][0]["subject"]),
                                      classes, q2, b.get("history") or [])
            return self.reply(200, {"answer": a})
        if p == ["study"] and method == "POST":
            b = self.jbody()
            ids = [i for i in (b.get("ids") or []) if isinstance(i, str)][:60]
            if not ids:
                raise ValueError("pick some classes")
            classes = [(meta(i), read_notes(i), transcript_text(i)) for i in ids]
            jid = time.strftime("%Y%m%d-%H%M%S") + "-" + secrets.token_hex(3)
            jp = os.path.join(DATA, "study", jid + ".json")
            os.makedirs(os.path.dirname(jp), exist_ok=True)
            jsave(jp, {"id": jid, "state": "working", "subject": b.get("subject"), "ids": ids})

            def run_study():
                try:
                    md = notes_writer.study(CFG.get("notes") or {}, str(b.get("subject") or classes[0][0]["subject"]),
                                            classes, str(b.get("focus") or ""))
                    if (jload(jp) or {}).get("state") == "stopped":
                        return
                    jsave(jp, {"id": jid, "state": "ready", "md": md, "ids": ids, "subject": b.get("subject")})
                except Exception as e:
                    traceback.print_exc()
                    jsave(jp, {"id": jid, "state": "failed", "error": "%s: %s" % (type(e).__name__, str(e)[:300])})

            threading.Thread(target=run_study, daemon=True).start()
            return self.reply(200, {"id": jid})
        if len(p) == 2 and p[0] == "study" and method == "DELETE":
            if not re.fullmatch(r"[0-9a-f-]{10,40}", p[1]):
                raise KeyError(p[1])
            jp = os.path.join(DATA, "study", p[1] + ".json")
            o = jload(jp)
            if o is None:
                raise KeyError(p[1])
            if o.get("state") == "working":
                o["state"] = "stopped"
                jsave(jp, o)
            return self.reply(200, {"ok": True})
        if len(p) == 2 and p[0] == "study" and method == "GET":
            if not re.fullmatch(r"[0-9a-f-]{10,40}", p[1]):
                raise KeyError(p[1])
            o = jload(os.path.join(DATA, "study", p[1] + ".json"))
            if o is None:
                raise KeyError(p[1])
            return self.reply(200, o)
        if len(p) == 2 and p[0] == "tool" and method == "POST":
            return self.tool(p[1], self.jbody())
        if len(p) == 2 and p[0] == "job" and method == "GET":
            if not re.fullmatch(r"[0-9a-f-]{10,40}", p[1]):
                raise KeyError(p[1])
            o = jload(os.path.join(DATA, "jobs", p[1] + ".json"))
            if o is None:
                raise KeyError(p[1])
            return self.reply(200, o)
        if len(p) < 2 or p[0] != "s":
            return self.reply(404, {"error": "not found"})
        sid = p[1]
        sdir(sid)
        if len(p) == 2 and method == "GET":
            m = meta(sid)
            since = int(q.get("since") or -1)
            pieces = [x for x in segs_of(sid) if x["n"] > since]
            out = {"meta": m, "pieces": pieces, "speakers": speakers(sid)}
            if m["state"] in ("ready", "failed") or q.get("notes"):
                out["notes"] = read_notes(sid)
            return self.reply(200, out)
        if p[2:] == ["recording"] and method == "PUT":
            # the class's whole recording, sent from Developer settings (for checking transcription quality)
            data = self.body(limit=600 << 20)
            with open(os.path.join(sdir(sid), "recording.m4a"), "wb") as f:
                f.write(data)
            label_speakers(sid)
            return self.reply(200, {"ok": True, "bytes": len(data)})
        if len(p) == 4 and p[2] == "chunk" and method == "PUT":
            n = int(p[3])
            if not 0 <= n < 100000:
                raise ValueError("bad piece number")
            data = self.body()
            if data[:4] != b"RIFF" or data[8:12] != b"WAVE":
                raise ValueError("pieces are 16-bit wav")
            with LOCK:
                m = meta(sid)
                have = m["chunks"].get(str(n))
                if have and have["state"] != "failed":
                    return self.reply(200, {"ok": True, "dup": True})
                with open(os.path.join(sdir(sid), "chunks", "%05d.wav" % n), "wb") as f:
                    f.write(data)
                t0 = float(q.get("t0") or 0)
                dur = float(q.get("dur") or 0)
                m["chunks"][str(n)] = {"t0": t0, "dur": dur, "state": "queued"}
                m["dur"] = max(m.get("dur") or 0, t0 + dur)
                if m["state"] in ("ready", "failed") and m.get("notes_state") != "edited":
                    m["state"] = "ending"  # a late piece after End: redo the notes with it
                save_meta(sid, m)
            WAKE.set()
            return self.reply(200, {"ok": True})
        if len(p) == 4 and p[2] == "text" and method == "PUT":
            # the phone transcribed this piece itself (on-device whisper): just keep the text
            n = int(p[3])
            if not 0 <= n < 100000:
                raise ValueError("bad piece number")
            b = self.jbody()
            t0 = float(q.get("t0") or b.get("t0") or 0)
            dur = float(q.get("dur") or b.get("dur") or 0)
            segs = clean_segs(b.get("segs") or [], t0)
            with LOCK:
                m = meta(sid)
                fresh = str(n) not in m["chunks"]
                m["chunks"][str(n)] = {"t0": t0, "dur": dur, "state": "done", "src": "phone", "at": time.time()}
                m["dur"] = max(m.get("dur") or 0, t0 + dur)
                with open(os.path.join(sdir(sid), "transcript.jsonl"), "a", encoding="utf-8") as f:
                    f.write(json.dumps({"n": n, "t0": t0, "segs": segs}, ensure_ascii=False) + "\n")
                # a late new piece redoes the notes; a fixed piece (transcript correction) doesn't touch them
                if fresh and m["state"] == "failed":
                    m["state"] = "ending"
                save_meta(sid, m)
            WAKE.set()
            return self.reply(200, {"ok": True, "lines": len(segs)})
        if p[2:] == ["end"] and method == "POST":
            b = self.jbody()
            with LOCK:
                m = meta(sid)
                m["expect"] = int(b.get("pieces") or 0)
                m["state"] = "ending"
                m["notes_state"] = ""
                m["ended"] = time.time()
                save_meta(sid, m)
            WAKE.set()
            return self.reply(200, {"ok": True})
        if p[2:] == ["notes"] and method == "PUT":
            md = self.body(2 << 20).decode("utf-8")
            with open(os.path.join(sdir(sid), "notes.md"), "w", encoding="utf-8") as f:
                f.write(md)
            with LOCK:
                m = meta(sid)
                m["notes_state"] = "edited"
                m["edited_at"] = time.time()
                save_meta(sid, m)
            return self.reply(200, {"ok": True})
        if p[2:] == ["redo"] and method == "POST":
            with LOCK:
                m = meta(sid)
                m.update(state="ending", notes_state="")
                for c in m["chunks"].values():
                    if c["state"] == "failed":
                        c["state"] = "queued"
                save_meta(sid, m)
            WAKE.set()
            return self.reply(200, {"ok": True})
        if p[2:] == ["marks"] and method == "POST":
            b = self.jbody()
            with LOCK:
                m = meta(sid)
                m["marks"] = sorted({round(float(t), 1) for t in (b.get("marks") or [])[:500]})
                save_meta(sid, m)
            return self.reply(200, {"ok": True})
        if p[2:] == ["material"] and method == "POST":
            b = self.jbody()
            text = str(b.get("text") or "").strip()
            if not text:
                raise ValueError("no text in the material")
            item = {"id": secrets.token_hex(4), "name": str(b.get("name") or "")[:120], "kind": str(b.get("kind") or "file"),
                    "t": b.get("t"), "text": text[:200000], "at": time.time()}
            with LOCK:
                items = materials(sid) + [item]
                jsave(os.path.join(sdir(sid), "materials.json"), items)
                m = meta(sid)
                ready = m["state"] == "ready" and read_notes(sid)
                if ready:
                    m.update(state="updating", job="material")
                    save_meta(sid, m)
            if ready:
                notes, tr = read_notes(sid), transcript_text(sid)
                job(sid, "material", lambda: notes_writer.add_material(CFG.get("notes") or {}, m, notes, tr,
                                                                     material_text([item])))
            return self.reply(200, {"ok": True, "id": item["id"], "updating": bool(ready)})
        if p[2:] == ["edit"] and method == "POST":
            req = str(self.jbody().get("request") or "").strip()
            if not req:
                raise ValueError("say what to change")
            with LOCK:
                m = meta(sid)
                notes = read_notes(sid)
                if not notes:
                    raise ValueError("no notes yet")
                m.update(state="updating", job="edit")
                save_meta(sid, m)
            tr, mats = transcript_text(sid), material_text(materials(sid))
            job(sid, "edit", lambda: notes_writer.edit(CFG.get("notes") or {}, m, notes, tr, req, mats))
            return self.reply(200, {"ok": True})
        if p[2:] == ["ask"] and method == "POST":
            b = self.jbody()
            q2 = str(b.get("q") or "").strip()
            if not q2:
                raise ValueError("empty question")
            m = meta(sid)
            a = notes_writer.ask(CFG.get("notes") or {}, m, read_notes(sid), transcript_text(sid), q2,
                                 b.get("history") or [])
            return self.reply(200, {"answer": a})
        if p[2:] == ["delete"] and method == "POST":
            with LOCK:
                trash = os.path.join(DATA, "trash")
                os.makedirs(trash, exist_ok=True)
                os.replace(sdir(sid), os.path.join(trash, sid))
            return self.reply(200, {"ok": True})
        if p[2:] == ["send"] and method == "POST":
            b = self.jbody()
            ids = b.get("to") or [c.id for c in CONNECTORS]
            return self.reply(200, {"sent": send(sid, ids)})
        if p[2:] == ["meta"] and method == "POST":
            b = self.jbody()
            with LOCK:
                m = meta(sid)
                for k in ("subject", "title", "term", "year"):
                    if isinstance(b.get(k), str):
                        m[k] = b[k].strip() or m[k]
                if isinstance(b.get("terms"), list):
                    m["terms"] = [str(t)[:60] for t in b["terms"][:80]]
                save_meta(sid, m)
            return self.reply(200, m)
        return self.reply(404, {"error": "not found"})

    def tool(self, kind, b):
        """Study tools over some classes. Quick ones answer now; slow ones (quiz, dump, recap) run as a job the
        phone polls at /api/job/<id>."""
        ids = [i for i in (b.get("ids") or []) if isinstance(i, str)][:60]
        if not ids:
            raise ValueError("pick some classes")
        classes = sorted(((dict(meta(i), id=i), read_notes(i), transcript_text(i)) for i in ids),
                         key=lambda c: c[0].get("started") or 0)
        subject = str(b.get("subject") or classes[0][0].get("subject") or "Class")
        cfg = CFG.get("notes") or {}
        hist = [h for h in (b.get("history") or []) if isinstance(h, dict)]
        if kind == "grade":
            return self.reply(200, study_tools.grade(cfg, subject, classes, str(b.get("q") or ""),
                                                     str(b.get("model") or ""), str(b.get("answer") or "")))
        if kind == "teach":
            return self.reply(200, {"reply": study_tools.teach(cfg, subject, classes, hist)})
        if kind == "teach_end":
            return self.reply(200, study_tools.teach_end(cfg, subject, classes, hist))
        if kind == "quiz":
            fn = lambda: study_tools.quiz(cfg, subject, classes, b.get("count") or 10, str(b.get("focus") or ""))
        elif kind == "dump":
            fn = lambda: study_tools.dump(cfg, subject, classes, str(b.get("text") or ""), str(b.get("topic") or ""))
        elif kind == "recap":
            fn = lambda: study_tools.recap(cfg, subject, classes, str(b.get("style") or "conversation"))
        else:
            return self.reply(404, {"error": "no such tool"})
        jid = time.strftime("%Y%m%d-%H%M%S") + "-" + secrets.token_hex(3)
        jp = os.path.join(DATA, "jobs", jid + ".json")
        os.makedirs(os.path.dirname(jp), exist_ok=True)
        jsave(jp, {"id": jid, "kind": kind, "state": "working"})

        def run():
            try:
                jsave(jp, {"id": jid, "kind": kind, "state": "ready", "result": fn()})
            except Exception as e:
                traceback.print_exc()
                jsave(jp, {"id": jid, "kind": kind, "state": "failed", "error": "%s: %s" % (type(e).__name__, str(e)[:300])})

        threading.Thread(target=run, daemon=True).start()
        return self.reply(200, {"id": jid})

    def static(self, path):
        rel = os.path.normpath(path.lstrip("/")).replace("\\", "/")
        if rel.startswith("..") or rel in (".", ""):
            rel = "index.html"
        f = os.path.join(WWW, rel)
        if not os.path.isfile(f):
            f = os.path.join(WWW, "index.html")
        if not os.path.isfile(f):
            return self.reply(404, {"error": "build the app first (npm run build)"})
        with open(f, "rb") as fh:
            data = fh.read()
        return self.reply(200, raw=data, ctype=MIME.get(os.path.splitext(f)[1], "application/octet-stream"))


def main():
    # pieces left queued by a restart get picked up again; pieces stuck mid-transcribe are re-queued
    threading.Thread(target=worker, daemon=True).start()
    host = CFG.get("host", "0.0.0.0")
    port = int(os.environ.get("CHALK_PORT") or CFG.get("port", 8795))
    print("chalk on http://%s:%d  engine=%s  connectors=%s" % (host, port, ENGINE.name,
                                                                 ",".join(c.id for c in CONNECTORS) or "-"))
    ThreadingHTTPServer((host, port), H).serve_forever()


def addresses():
    """Addresses the phone can use to reach this computer: config 'urls', the LAN address, Tailscale."""
    port = int(os.environ.get("CHALK_PORT") or CFG.get("port", 8795))
    out = list(CFG.get("urls") or [])
    try:
        import socket
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        s.connect(("10.255.255.255", 1))
        out.append("http://%s:%d" % (s.getsockname()[0], port))
        s.close()
    except OSError:
        pass
    try:
        ts = subprocess.run(["tailscale", "ip", "-4"], capture_output=True, text=True, timeout=5).stdout.split()
        out += ["http://%s:%d" % (ip, port) for ip in ts[:1]]
    except (OSError, subprocess.SubprocessError):
        pass
    seen = []
    for u in out:
        if u not in seen:
            seen.append(u)
    return seen


def link_url(code, urls):
    return "chalk://link?u=%s&c=%s" % (",".join(urls), code)


def show_link():
    """Prints a one-time link code and its QR; the phone scans it to get the token."""
    c = new_pair_code()
    urls = addresses()
    url = link_url(c, urls)
    print("Link code (10 min): %s-%s" % (c[:4], c[4:]))
    print("Computer address:   %s" % ", ".join(u.split("://", 1)[1].rsplit(":", 1)[0] for u in urls))
    try:
        import segno
        q = segno.make(url, error="m")
        png = os.path.join(DATA, "link.png")
        q.save(png, scale=10, border=3)
        try:
            q.terminal(compact=True)
        except Exception:
            pass
        print("QR code saved to %s" % png)
        if os.name == "nt" and "--no-open" not in sys.argv:
            os.startfile(png)
    except ImportError:
        print("(pip install segno to show a QR code; or type the address and code on the phone)")


if __name__ == "__main__":
    if sys.argv[1:2] in (["pair"], ["link"]):
        show_link()
    else:
        main()
