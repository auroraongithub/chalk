"""Study tools on top of the classes: quizzes, grading a typed answer, checking a brain dump, teaching it back,
and the recap script. Each returns plain data (dicts and lists) for the phone.

classes: [(meta, notes, transcript)], oldest first. Classes are named to the model by their id, so answers can
point back to a class and a time in it.
"""

import json
import re
import time

from .writer import provider

COMMON = """You help a Filipino university student study from recorded lectures (Taglish transcripts from speech
recognition, so expect misheard words and fix them from context). Times like [12:34] are positions in a class's
recording.
- Use only what the classes taught. Never add facts that were not said.
- Write in clear, simple English. Rephrase Tagalog or Taglish in English.
- You can't know the professor's gender: say "the professor", never "he", "she", "sir" or "ma'am".
"""

JSON_RULE = """
Reply with one JSON object only: no Markdown fences, no text before or after it.
Every "class" is the id given in that class's header; every "at" is seconds into that class's recording (a number),
or null when you can't point to a moment."""

QUIZ = COMMON + """
Make a quiz of exactly {n} questions from these classes. Mix the kinds: about half "mc" (four options, one right),
a quarter "tf" (a statement that is true or false), a quarter "short" (answered in a sentence or two). Ask about
what the professor explained and stressed, not trivia; anything said to be on an exam or quiz comes first. Wrong
options must be believable. "why" explains the right answer in one or two sentences, the way the professor did.
{focus}""" + JSON_RULE + """
Shape: {{"questions": [{{"kind": "mc", "q": "...", "options": ["...", "...", "...", "..."], "answer": 1,
"why": "...", "class": "id", "at": 754}}, {{"kind": "tf", "q": "...", "answer": false, "why": "...", "class": "id",
"at": 92}}, {{"kind": "short", "q": "...", "answer": "the model answer", "why": "...", "class": "id", "at": 1120}}]}}
"answer" is the index of the right option for mc, true or false for tf, and a short model answer for short.
TOOL:quiz"""

GRADE = COMMON + """
Grade the student's answer to a quiz question against what the class taught. Be fair: the meaning matters, not
the wording, and Taglish answers are fine. "right" when it has the key idea, "partly" when part is missing or
vague, "wrong" when it misses or contradicts it. "note" says in one or two sentences what was missing or wrong,
or confirms it when right.""" + JSON_RULE + """
Shape: {"verdict": "partly", "note": "...", "class": "id", "at": 1120}
TOOL:grade"""

DUMP = COMMON + """
The student wrote (or said) everything they remember{topic}, without looking at their notes. Compare it with what
was taught. List the important points of the material (10 to 25, what an exam would ask; skip trivia), each marked
"got" (they recalled it correctly), "partly" (vague, incomplete or slightly wrong) or "missed" (absent or wrong).
Missed and partly points stressed for exams come first. For each missed or partly point also write a flashcard as
"question :: answer". Don't count things they wrote that weren't taught; list those in "extra" only if they are
wrong.""" + JSON_RULE + """
Shape: {{"points": [{{"point": "...", "status": "missed", "card": "q :: a", "class": "id", "at": 1120}},
{{"point": "...", "status": "got", "class": "id", "at": null}}], "extra": ["..."]}}
TOOL:dump"""

TEACH = COMMON + """
Teach It Back: you are a classmate who missed these classes, and the student is teaching you. Ask them to teach
you; if their explanation is vague, incomplete or wrong, keep asking questions until they can explain it clearly.
- Ask one short question at a time, like a curious classmate, in plain English (Taglish from them is fine).
- Use the classes to know what's missing or wrong, but don't lecture and don't give the answer away. If they're
  wrong, ask a question that makes them notice ("wait, didn't the professor say...?" only as a last hint).
- When a topic is explained well, move to the next important one that hasn't been covered.
- If they say they don't know or it wasn't taught yet, accept it and move on.
- When the important topics have been explained clearly, say you get it now, in one line, and stop asking.
Reply with your next message only.
TOOL:teach"""

TEACH_END = COMMON + """
The student just taught these classes back to a classmate (the chat below). Judge what they explained well and
what is still unclear or missing, against what was taught. Write a flashcard "question :: answer" for each unclear
point.""" + JSON_RULE + """
Shape: {"well": ["..."], "unclear": [{"point": "...", "card": "q :: a", "class": "id", "at": 1120}]}
TOOL:teach_end"""

RECAP_CONVO = COMMON + """
Write a spoken recap of these classes as a conversation between two hosts, Ana and Ben, for the student to listen
to (like a study podcast). Explain the material in plain words, not by reading the notes out: build up from the
main idea, go deeper where the professor did, use the professor's examples and add a simple everyday comparison
when it helps. Ana leads and explains; Ben asks the questions a student would ask and sums up. Mention anything
said to be on an exam. Length fits the material: about {minutes} minutes spoken (about 150 words a minute). No
stage directions, no sound effects, no Markdown; write for the ear (short sentences, no symbols, spell out
formulas in words).""" + JSON_RULE + """
Shape: {{"title": "...", "lines": [{{"voice": "A", "text": "..."}}, {{"voice": "B", "text": "..."}}]}}
TOOL:recap"""

RECAP_ONE = COMMON + """
Write a spoken recap of these classes for one narrator, for the student to listen to. Explain the material in plain
words, not by reading the notes out: build up from the main idea, go deeper where the professor did, use the
professor's examples and add a simple everyday comparison when it helps. Mention anything said to be on an exam.
Length fits the material: about {minutes} minutes spoken (about 150 words a minute). No Markdown; write for the
ear (short sentences, no symbols, spell out formulas in words).""" + JSON_RULE + """
Shape: {{"title": "...", "lines": [{{"voice": "A", "text": "one paragraph"}}]}}
TOOL:recap"""


def material(classes, room=300000, prefer_transcript=False):
    """The classes as text for the model: notes always, transcripts while they fit."""
    parts = []
    for m, notes, transcript in classes:
        day = time.strftime("%b %d", time.localtime(m.get("started") or time.time()))
        title = m.get("title") or ""
        body = "NOTES\n" + (notes or "(none)")
        room -= len(body)
        if transcript and (len(transcript) < room or not notes):
            t = transcript if len(transcript) < room else transcript[:max(room, 20000)]
            body += "\n\nTRANSCRIPT\n" + t
            room -= len(t)
        parts.append("=== CLASS id=%s (%s%s) ===\n%s" % (m.get("id"), day, (", " + title) if title else "", body))
    return "\n\n".join(parts)


def parse(text):
    """The first JSON object in a reply (models sometimes wrap it in fences)."""
    s = text.strip()
    s = re.sub(r"^```(?:json)?\s*|\s*```$", "", s)
    i, j = s.find("{"), s.rfind("}")
    if i < 0 or j <= i:
        raise ValueError("no JSON in the reply")
    return json.loads(s[i:j + 1])


def _run(cfg, system, user):
    return parse(provider(cfg).run(system, user))


def _clean_ref(o, ids):
    if o.get("class") not in ids:
        o["class"] = ids[-1] if ids else None
    try:
        o["at"] = float(o["at"]) if o.get("at") is not None else None
    except (TypeError, ValueError):
        o["at"] = None
    return o


def quiz(cfg, subject, classes, n=10, focus=""):
    n = max(3, min(int(n or 10), 30))
    ids = [m.get("id") for m, _, _ in classes]
    f = ("Only ask about: " + focus) if focus else ""
    o = _run(cfg, QUIZ.format(n=n, focus=f), "Subject: %s\n\n%s" % (subject, material(classes)))
    out = []
    for q in o.get("questions") or []:
        k = q.get("kind")
        if k == "mc" and isinstance(q.get("options"), list) and len(q["options"]) >= 2:
            try:
                a = int(q.get("answer"))
            except (TypeError, ValueError):
                continue
            if not 0 <= a < len(q["options"]):
                continue
            q["answer"] = a
        elif k == "tf":
            q["answer"] = bool(q.get("answer"))
        elif k == "short":
            q["answer"] = str(q.get("answer") or "")
        else:
            continue
        q["q"] = str(q.get("q") or "").strip()
        q["why"] = str(q.get("why") or "")
        if q["q"]:
            out.append(_clean_ref(q, ids))
    if not out:
        raise ValueError("couldn't make questions from these classes")
    return {"questions": out[:n]}


def grade(cfg, subject, classes, question, model_answer, answer):
    ids = [m.get("id") for m, _, _ in classes]
    user = "Subject: %s\n\n%s\n\nQUESTION\n%s\n\nMODEL ANSWER\n%s\n\nSTUDENT'S ANSWER\n%s" % (
        subject, material(classes), question, model_answer, answer)
    o = _run(cfg, GRADE, user)
    if o.get("verdict") not in ("right", "partly", "wrong"):
        o["verdict"] = "partly"
    o["note"] = str(o.get("note") or "")
    return _clean_ref(o, ids)


def dump(cfg, subject, classes, text, topic=""):
    ids = [m.get("id") for m, _, _ in classes]
    system = DUMP.format(topic=(" about " + topic) if topic else "")
    user = "Subject: %s\n%s\n\n%s\n\nWHAT THE STUDENT REMEMBERS\n%s" % (
        subject, ("Topic: " + topic) if topic else "", material(classes), text)
    o = _run(cfg, system, user)
    pts = []
    for p in o.get("points") or []:
        if p.get("status") not in ("got", "partly", "missed") or not p.get("point"):
            continue
        p["card"] = str(p.get("card") or "") if p["status"] != "got" else ""
        pts.append(_clean_ref(p, ids))
    order = {"missed": 0, "partly": 1, "got": 2}
    pts.sort(key=lambda p: order[p["status"]])
    return {"points": pts, "got": sum(p["status"] == "got" for p in pts), "total": len(pts),
            "extra": [str(x) for x in (o.get("extra") or [])][:5]}


def _chat(history):
    return "\n".join("%s: %s" % ("Student" if h.get("r") == "u" else "Classmate", h.get("t", ""))
                     for h in history[-30:])


def teach(cfg, subject, classes, history):
    user = "Subject: %s\n\n%s\n\nCHAT SO FAR\n%s" % (subject, material(classes), _chat(history) or "(nothing yet)")
    return provider(cfg).run(TEACH, user).strip()


def teach_end(cfg, subject, classes, history):
    ids = [m.get("id") for m, _, _ in classes]
    o = _run(cfg, TEACH_END, "Subject: %s\n\n%s\n\nCHAT\n%s" % (subject, material(classes), _chat(history)))
    return {"well": [str(x) for x in (o.get("well") or [])],
            "unclear": [_clean_ref(u, ids) for u in (o.get("unclear") or []) if u.get("point")]}


def recap(cfg, subject, classes, style="conversation"):
    words = sum(len((n or t or "").split()) for _, n, t in classes)
    minutes = max(3, min(12, round(words / 400) + 3)) if len(classes) == 1 else max(6, min(20, 3 * len(classes)))
    system = (RECAP_CONVO if style == "conversation" else RECAP_ONE).format(minutes=minutes)
    o = _run(cfg, system, "Subject: %s\n\n%s" % (subject, material(classes)))
    lines = [{"voice": "B" if str(x.get("voice")).upper() == "B" else "A", "text": str(x.get("text") or "").strip()}
             for x in (o.get("lines") or []) if str(x.get("text") or "").strip()]
    if not lines:
        raise ValueError("no recap was written")
    return {"title": str(o.get("title") or subject), "style": style, "lines": lines}
