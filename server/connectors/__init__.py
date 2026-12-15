"""Where finished notes go. A connector has .id, .name, .auto (send as soon as notes are ready) and
.send(meta, markdown, transcript) -> short message. Add one = a module here + a branch in make().
"""

import re
import time


def make(spec, secret):
    kind = spec.get("kind")
    if kind == "toybox":
        from .toybox import Toybox

        return Toybox(spec, secret)
    if kind == "folder":
        from .folder import Folder

        return Folder(spec)
    raise ValueError("unknown connector " + str(kind))


def make_all(specs, secret):
    out = []
    for s in specs:
        if s.get("off"):
            continue
        out.append(make(s, secret))
    return out


def day(m):
    return time.strftime("%Y-%m-%d", time.localtime(m.get("started") or time.time()))


def page_title(m):
    """'CS 101 · Dec 16' (or the class's own title)."""
    if m.get("title"):
        return m["title"]
    t = time.localtime(m.get("started") or time.time())
    return "%s · %s %d" % (m.get("subject") or "Class", time.strftime("%b", t), t.tm_mday)


def safe_name(s):
    return re.sub(r'[\\/:*?"<>|\x00-\x1f]+', " ", s).strip()[:120] or "Class"
