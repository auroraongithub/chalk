"""Does what the iPhone does against a running server, with the real notes writer.

    python e2e_phone.py [http://127.0.0.1:8795]

Reads the token from token.txt (never printed). Takes a few minutes: it waits for real notes.
"""
import json
import os
import sys
import time
import urllib.request

BASE = (sys.argv[1] if len(sys.argv) > 1 else "http://127.0.0.1:8795") + "/api/"
# token from CHALK_TOKEN_FILE (e.g. one copied from the home server), else this folder's token.txt
TOKEN = open(os.environ.get("CHALK_TOKEN_FILE") or os.path.join(os.path.dirname(__file__), "token.txt")).read().strip()

LINES = [
    "Okay good morning class, upo na kayo.",
    "So last meeting we talked about ER diagrams, diba. Today naman, normalization.",
    "Normalization, ang purpose niya is para ma-reduce yung redundancy sa database natin.",
    "Yung paulit-ulit na data, yun yung gusto nating tanggalin.",
    "First normal form, or 1NF. Simple lang to: bawat cell dapat isa lang yung value.",
    "Walang repeating groups.",
    "Halimbawa, kung may student table tayo tapos yung phone column may tatlong numbers, hindi yan 1NF.",
    "Tandaan niyo to ha, lalabas to sa prelim: 1NF is atomic values.",
    "Second normal form, 2NF. Dapat 1NF na siya, tapos walang partial dependency.",
    "Ibig sabihin, kung composite key, lahat ng non-key columns dapat naka-depend sa buong key.",
    "Example, enrollment table with student ID and course code as the key.",
    "Kung yung student name naka-depend lang sa student ID, partial dependency yan.",
    "Okay, yung quiz natin next Friday, coverage is ER diagrams up to 2NF.",
]


def call(method, path, body=None, raw=None, ctype="application/json"):
    data = raw if raw is not None else (json.dumps(body).encode() if body is not None else None)
    r = urllib.request.Request(BASE + path, data=data, method=method,
                               headers={"Authorization": "Bearer " + TOKEN, "Content-Type": ctype})
    with urllib.request.urlopen(r, timeout=300) as f:
        return json.loads(f.read() or b"{}")


def wait(sid, until=("ready", "failed"), limit=600):
    t = time.time()
    while time.time() - t < limit:
        m = call("GET", "s/%s?notes=1" % sid)
        if m["meta"]["state"] in until:
            return m
        time.sleep(3)
    raise SystemExit("timed out in state %s" % m["meta"]["state"])


def main():
    sid = "e2e-" + time.strftime("%Y%m%d-%H%M%S")
    t0 = time.time()
    call("POST", "s", {"id": sid, "subject": "IT 212 Database Systems", "title": "", "started": time.time()})
    call("POST", "s/%s/meta" % sid, {"term": "Prelim", "year": "2026–2027", "terms": ["normalization", "1NF", "2NF"]})
    # 3 pieces like the phone sends them: times relative to the piece, plus an empty piece
    pieces = [LINES[:5], LINES[5:10], LINES[10:], []]
    for n, lines in enumerate(pieces):
        segs = [{"start": i * 5.0, "end": i * 5.0 + 4.5, "text": x} for i, x in enumerate(lines)]
        call("PUT", "s/%s/text/%d" % (sid, n), {"t0": n * 30.0, "dur": 30.0, "segs": segs})
    call("POST", "s/%s/marks" % sid, {"marks": [36.0]})
    call("POST", "s/%s/end" % sid, {"pieces": len(pieces)})
    m = wait(sid)
    assert m["meta"]["state"] == "ready", m["meta"]
    notes = m["notes"]
    print("notes in %.0f s, %d chars" % (time.time() - t0, len(notes)))
    for want in ("toggle=\"true\"", "<callout", "1NF", "2NF", "::"):
        assert want in notes, "notes lack " + want
    # the phone's edits
    call("PUT", "s/%s/notes" % sid, raw=(notes + "\n- my own line\n").encode(), ctype="text/markdown")
    # change by words
    call("POST", "s/%s/edit" % sid, {"request": "Add one more example for 2NF"})
    m = wait(sid, until=("ready",))
    assert "my own line" in m["notes"], "edit lost the phone's edit"
    # material
    call("POST", "s/%s/material" % sid, {"name": "Photo", "kind": "photo", "text": "Slide 4: 3NF removes transitive dependencies", "t": 60})
    m = wait(sid, until=("ready",))
    a = call("POST", "s/%s/ask" % sid, {"q": "Ano coverage ng quiz?", "history": []})["answer"]
    print("ask:", a[:160].replace("\n", " "))
    j = call("POST", "study", {"ids": [sid], "subject": "IT 212 Database Systems", "focus": "quiz"})["id"]
    while True:
        o = call("GET", "study/" + j)
        if o["state"] != "working":
            break
        time.sleep(3)
    assert o["state"] == "ready", o
    print("study guide %d chars" % len(o["md"]))
    out = os.path.join(os.path.dirname(__file__), "data", "e2e-notes.md")
    open(out, "w", encoding="utf-8").write(m["notes"])
    print("PASS in %.0f s; notes saved to %s" % (time.time() - t0, out))


if __name__ == "__main__":
    main()
