"""toybox.os through its MCP endpoint (write_page). The class lands as a page under its subject; sending again
replaces that page's body. Config: {"kind": "toybox", "url": "https://...", "token_file": "...", "token_env": "..."}.
"""

import json
import urllib.request

from . import page_title


class Toybox:
    name = "toybox"

    def __init__(self, spec, secret):
        self.id = spec.get("id", "toybox")
        self.auto = spec.get("auto", True)
        self.url = spec["url"].rstrip("/") + "/mcp"
        self.token = secret(spec, "token")
        self.n = 0

    def call(self, tool, args):
        if not self.token:
            raise RuntimeError("no toybox token (token_file / token_env)")
        self.n += 1
        body = json.dumps({"jsonrpc": "2.0", "id": self.n, "method": "tools/call",
                           "params": {"name": tool, "arguments": args}}).encode()
        req = urllib.request.Request(self.url, data=body, method="POST", headers={
            "Authorization": "Bearer " + self.token,
            "Content-Type": "application/json",
            "Accept": "application/json, text/event-stream",
        })
        with urllib.request.urlopen(req, timeout=60) as r:
            o = json.loads(r.read())
        if o.get("error"):
            raise RuntimeError(o["error"].get("message"))
        res = o.get("result") or {}
        text = " ".join(c.get("text", "") for c in res.get("content") or [] if c.get("type") == "text")
        if res.get("isError"):
            raise RuntimeError(text or "toybox refused")
        return text

    def send(self, m, md, transcript):
        subject = m.get("subject") or "Class"
        self.call("write_page", {"title": subject, "kind": "subject"})
        title = page_title(m)
        return self.call("write_page", {"title": title, "body": md, "mode": "replace", "under": subject})
