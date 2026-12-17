"""End-to-end server test: fake engine, fake notes writer, a stand-in toybox MCP, a temp folder connector."""

import io
import json
import os
import subprocess
import sys
import tempfile
import threading
import time
import unittest
import urllib.error
import urllib.request
import wave
import array
import math
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

HERE = os.path.dirname(os.path.abspath(__file__))
TMP = tempfile.mkdtemp(prefix="chalk-test-")
TOYBOX_CALLS = []


class Toybox(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        assert self.headers["Authorization"] == "Bearer tb-token"
        TOYBOX_CALLS.append(body["params"])
        out = json.dumps({"jsonrpc": "2.0", "id": body["id"],
                          "result": {"content": [{"type": "text", "text": "ok " + body["params"]["arguments"]["title"]}]}}).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(out)))
        self.end_headers()
        self.wfile.write(out)


tb = ThreadingHTTPServer(("127.0.0.1", 0), Toybox)
threading.Thread(target=tb.serve_forever, daemon=True).start()
with open(os.path.join(TMP, "tb.txt"), "w") as f:
    f.write("tb-token")
with open(os.path.join(TMP, "token.txt"), "w") as f:
    f.write("test-token")
CFG = {
    "port": 0, "host": "127.0.0.1", "data": "data", "www": "www", "token_file": "token.txt",
    "engine": {"kind": "fake"},
    "notes": {"kind": "fake"},
    "silence_rms": 0.0001,
    "connectors": [
        {"kind": "toybox", "url": "http://127.0.0.1:%d" % tb.server_port, "token_file": "tb.txt"},
        {"kind": "folder", "path": os.path.join(TMP, "vault")},
    ],
}
with open(os.path.join(TMP, "config.json"), "w") as f:
    json.dump(CFG, f)
os.environ["CHALK_CONFIG"] = os.path.join(TMP, "config.json")
sys.path.insert(0, HERE)
import chalk  # noqa: E402

srv = ThreadingHTTPServer(("127.0.0.1", 0), chalk.H)
threading.Thread(target=srv.serve_forever, daemon=True).start()
threading.Thread(target=chalk.worker, daemon=True).start()
BASE = "http://127.0.0.1:%d" % srv.server_port


def call(method, path, body=None, raw=None, token="test-token"):
    data = raw if raw is not None else (json.dumps(body).encode() if body is not None else None)
    req = urllib.request.Request(BASE + path, data=data, method=method)
    if token:
        req.add_header("Authorization", "Bearer " + token)
    try:
        with urllib.request.urlopen(req, timeout=30) as r:
            return r.status, json.loads(r.read())
    except urllib.error.HTTPError as e:
        return e.code, json.loads(e.read() or b"{}")


def wait(sid, states, timeout=20):
    end = time.time() + timeout
    while time.time() < end:
        _, o = call("GET", "/api/s/" + sid)
        if "meta" in o and o["meta"]["state"] in states:
            return o
        time.sleep(0.1)
    raise AssertionError("still " + o["meta"]["state"] + " " + str(o["meta"].get("notes_state")))


def tone_wav(sec=2.0):
    a = array.array("h", (int(8000 * math.sin(i / 16000 * 2 * math.pi * 220)) for i in range(int(16000 * sec))))
    b = io.BytesIO()
    with wave.open(b, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(16000)
        w.writeframes(a.tobytes())
    return b.getvalue()


class T(unittest.TestCase):
    def test_auth(self):
        self.assertEqual(call("GET", "/api/s", token=None)[0], 401)
        self.assertEqual(call("GET", "/api/s", token="nope")[0], 401)
        self.assertEqual(call("GET", "/api/ping", token=None)[0], 200)

    def test_pair(self):
        code = chalk.new_pair_code()
        self.assertEqual(call("POST", "/api/pair", {"code": "WRONG123"}, token=None)[0], 403)
        st, o = call("POST", "/api/pair", {"code": code[:4] + "-" + code[4:].lower()}, token=None)
        self.assertEqual((st, o["token"]), (200, "test-token"))
        self.assertEqual(call("POST", "/api/pair", {"code": code}, token=None)[0], 403)  # one use

    def test_groq_key_for_linked_phones_only(self):
        self.assertEqual(call("GET", "/api/transcribe", token=None)[0], 401)
        kp = os.path.join(TMP, ".env")
        st, o = call("GET", "/api/transcribe")
        self.assertEqual((st, o["groq_key"]), (200, None))
        with open(kp, "w") as f:
            f.write("# keys\nGROQ_API_KEY=gsk_test\n")
        try:
            self.assertEqual(call("GET", "/api/transcribe")[1]["groq_key"], "gsk_test")
            self.assertIsNone(call("GET", "/api/transcribe")[1]["cloudflare"])
            with open(kp, "a") as f:
                f.write("CF_ACCOUNT_ID=acct1\nCF_API_TOKEN=cf_test\n")
            self.assertEqual(call("GET", "/api/transcribe")[1]["cloudflare"], {"account": "acct1", "token": "cf_test"})
        finally:
            os.remove(kp)

    def test_info(self):
        st, o = call("GET", "/api/info")
        self.assertTrue(o["claude"]["ok"])
        self.assertEqual([c["id"] for c in o["connectors"]], ["toybox", "folder"])

    def test_phone_flow(self):
        TOYBOX_CALLS.clear()
        st, m = call("POST", "/api/s", {"id": "phone-abc123", "subject": "CS 101", "started": 1765850400})
        sid = m["id"]
        self.assertEqual(sid, "phone-abc123")
        call("POST", "/api/s/%s/meta" % sid, {"term": "Midterm", "terms": ["normalization"]})
        call("PUT", "/api/s/%s/text/0?t0=0&dur=30" % sid,
             {"segs": [{"start": 1, "end": 5, "text": "Sige class, normalization tayo today."},
                       {"start": 6, "end": 9, "text": "Thank you."}]})
        call("PUT", "/api/s/%s/text/1?t0=30&dur=30" % sid,
             {"segs": [{"start": 2, "end": 8, "text": "First normal form, lalabas sa exam."}]})
        call("POST", "/api/s/%s/marks" % sid, {"marks": [33.0]})
        call("POST", "/api/s/%s/end" % sid, {"pieces": 3})
        time.sleep(0.5)
        self.assertEqual(call("GET", "/api/s/" + sid)[1]["meta"]["state"], "ending")  # waits for piece 2
        call("PUT", "/api/s/%s/text/2?t0=60&dur=10" % sid, {"segs": []})
        o = wait(sid, ("ready",))
        self.assertIn("# Notes", o["notes"])
        tr = chalk.transcript_text(sid)
        self.assertIn("[00:32] First normal form", tr)
        self.assertIn("[00:33] MARK", tr)
        self.assertNotIn("Thank you", tr)
        time.sleep(0.3)
        titles = [c["arguments"]["title"] for c in TOYBOX_CALLS]
        self.assertEqual(titles[:2], ["CS 101", "CS 101 · Dec 16"])
        self.assertEqual(TOYBOX_CALLS[1]["arguments"]["under"], "CS 101")
        vault = os.path.join(TMP, "vault", "CS 101")
        self.assertTrue(os.listdir(vault)[0].endswith(".md"))
        # a resent piece replaces the old one
        call("PUT", "/api/s/%s/text/1?t0=30&dur=30" % sid,
             {"segs": [{"start": 2, "end": 8, "text": "First normal form (1NF), lalabas sa exam."}]})
        self.assertIn("(1NF)", chalk.transcript_text(sid))
        # edit, material, ask
        self.assertEqual(call("POST", "/api/s/%s/edit" % sid, {"request": "shorter"})[0], 200)
        wait(sid, ("ready",))
        st, o = call("POST", "/api/s/%s/material" % sid, {"text": "Slide 3: 1NF = atomic values", "name": "slides.pdf"})
        self.assertTrue(o["updating"])
        wait(sid, ("ready",))
        st, o = call("POST", "/api/s/%s/ask" % sid, {"q": "what is 1NF?"})
        self.assertEqual(st, 200)
        self.assertTrue(o["answer"])
        # ask across classes
        st, o = call("POST", "/api/ask", {"subject": "CS 101", "ids": [sid], "q": "what is 1NF?"})
        self.assertEqual(st, 200)
        self.assertTrue(o["answer"])
        # study
        st, o = call("POST", "/api/study", {"subject": "CS 101", "ids": [sid]})
        for _ in range(100):
            j = call("GET", "/api/study/" + o["id"])[1]
            if j["state"] != "working":
                break
            time.sleep(0.1)
        self.assertEqual(j["state"], "ready")
        # study tools: quiz, dump and recap as jobs; grade, teach and teach_end right away
        for kind, extra in (("quiz", {"count": 5}), ("dump", {"text": "1NF atomic"}), ("recap", {"style": "explainer"})):
            st, o = call("POST", "/api/tool/" + kind, dict({"ids": [sid]}, **extra))
            self.assertEqual(st, 200)
            for _ in range(100):
                j = call("GET", "/api/job/" + o["id"])[1]
                if j["state"] != "working":
                    break
                time.sleep(0.1)
            self.assertEqual(j["state"], "ready", j)
            r = j["result"]
            if kind == "quiz":
                self.assertEqual([q["kind"] for q in r["questions"]], ["mc", "tf", "short"])
                self.assertEqual(r["questions"][0]["class"], sid)  # an unknown class id falls back to a real one
                self.assertEqual(r["questions"][0]["answer"], 0)
            if kind == "dump":
                self.assertEqual(r["points"][0]["status"], "missed")  # missed first
                self.assertEqual((r["got"], r["total"]), (1, 2))
            if kind == "recap":
                self.assertEqual(r["lines"][1]["voice"], "B")
        st, o = call("POST", "/api/tool/grade", {"ids": [sid], "q": "Why?", "model": "x", "answer": "y"})
        self.assertEqual(o["verdict"], "partly")
        st, o = call("POST", "/api/tool/teach", {"ids": [sid], "history": [{"r": "u", "t": "1NF is atomic"}]})
        self.assertTrue(o["reply"])
        st, o = call("POST", "/api/tool/teach_end", {"ids": [sid], "history": []})
        self.assertEqual(o["unclear"][0]["point"], "2NF")
        self.assertEqual(call("POST", "/api/tool/nope", {"ids": [sid]})[0], 404)
        # manual edit sticks
        call("PUT", "/api/s/%s/notes" % sid, raw="# Mine\n".encode())
        self.assertEqual(call("GET", "/api/s/%s?notes=1" % sid)[1]["notes"], "# Mine\n")

    def test_audio_flow(self):
        st, m = call("POST", "/api/s", {"subject": "Math"})
        sid = m["id"]
        self.assertEqual(call("PUT", "/api/s/%s/chunk/0?t0=0&dur=2" % sid, raw=b"nope")[0], 400)
        self.assertEqual(call("PUT", "/api/s/%s/chunk/0?t0=0&dur=2" % sid, raw=tone_wav())[0], 200)
        call("POST", "/api/s/%s/end" % sid, {"pieces": 1})
        o = wait(sid, ("ready",))
        self.assertTrue(o["pieces"][0]["segs"][0]["text"])

    def test_bad_ids(self):
        self.assertEqual(call("GET", "/api/s/..%2F..%2Fetc")[0], 404)
        self.assertEqual(call("GET", "/api/s/nope")[0], 404)


if __name__ == "__main__":
    unittest.main()
