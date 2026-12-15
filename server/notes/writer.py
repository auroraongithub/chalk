"""Text jobs: notes after class, edits, material updates, questions, study reviewers."""

import time

from . import prompts
from .providers import make

_P = {}


def provider(cfg):
    key = repr(sorted((cfg or {}).items()))
    if key not in _P:
        _P[key] = make(cfg or {})
    return _P[key]


def head(m):
    t = time.localtime(m.get("started") or time.time())
    lines = ["Subject: " + (m.get("subject") or "Class"),
             "Date: " + time.strftime("%A, %B %d, %Y", t)]
    if m.get("term"):
        lines.append("Term: " + m["term"])
    if m.get("terms"):
        lines.append("Known terms and names (correct spellings): " + ", ".join(m["terms"]))
    return "\n".join(lines)


def write(cfg, m, transcript, secret=None):
    return provider(cfg).run(prompts.NOTES, head(m) + "\n\nTRANSCRIPT\n" + transcript)


def edit(cfg, m, notes, transcript, request, material=""):
    user = "%s\n\nREQUEST\n%s\n\nCURRENT NOTES\n%s\n\nTRANSCRIPT\n%s" % (head(m), request, notes, transcript)
    if material:
        user += "\n\nMATERIALS\n" + material
    return provider(cfg).run(prompts.EDIT, user)


def add_material(cfg, m, notes, transcript, material):
    user = "%s\n\nCURRENT NOTES\n%s\n\nNEW MATERIAL\n%s\n\nTRANSCRIPT\n%s" % (head(m), notes, material, transcript)
    return provider(cfg).run(prompts.MATERIAL, user)


def ask(cfg, m, notes, transcript, question, history=()):
    chat = "\n".join("%s: %s" % ("Student" if h.get("r") == "u" else "You", h.get("t", "")) for h in history[-10:])
    user = "%s\n\nNOTES\n%s\n\nTRANSCRIPT\n%s\n\n%sQUESTION\n%s" % (
        head(m), notes, transcript, ("EARLIER\n" + chat + "\n\n") if chat else "", question)
    return provider(cfg).run(prompts.ASK, user)


def study(cfg, subject, classes, focus=""):
    """classes: [(meta, notes, transcript)]; uses notes, plus transcript when a class has no notes."""
    parts = []
    for m, notes, transcript in classes:
        t = time.localtime(m.get("started") or time.time())
        body = notes or transcript[:60000]
        parts.append("=== CLASS %s ===\n%s" % (time.strftime("%b %d", t), body))
    user = "Subject: %s\n%s\n\n%s" % (subject, ("Focus: " + focus) if focus else "", "\n\n".join(parts))
    return provider(cfg).run(prompts.STUDY, user)
