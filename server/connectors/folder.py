"""Markdown files in a folder: <path>/<subject>/<date> <title>.md with a small front matter header.
Point it at an Obsidian vault (or any synced folder) and the notes show up there.
"""

import os

from . import day, page_title, safe_name


class Folder:
    name = "folder"

    def __init__(self, spec):
        self.id = spec.get("id", "folder")
        self.name = spec.get("name", "Folder")
        self.auto = spec.get("auto", True)
        self.path = os.path.expanduser(spec["path"])
        self.transcript = spec.get("transcript", False)

    def send(self, m, md, transcript):
        d = os.path.join(self.path, safe_name(m.get("subject") or "Class"))
        os.makedirs(d, exist_ok=True)
        f = os.path.join(d, "%s %s.md" % (day(m), safe_name(page_title(m))))
        head = "---\nsubject: %s\ndate: %s\nsource: chalk\n---\n\n" % (
            (m.get("subject") or "Class").replace("\n", " "), day(m))
        body = head + md.strip() + "\n"
        if self.transcript and transcript:
            body += "\n## Transcript\n\n" + transcript + "\n"
        with open(f, "w", encoding="utf-8") as fh:
            fh.write(body)
        return "Saved " + f
