"""Who writes the text. A provider has .name, .status() -> {ok, detail} and .run(system, user) -> str.
claude_cli = Claude Code signed in on this machine (Sean's plan). fake = canned output for tests.
An API-key provider for a store build would be one more class here.
"""

import json
import os
import shutil
import subprocess
import tempfile

STRIP = ("ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN", "ANTHROPIC_BASE_URL", "CLAUDECODE")


def make(spec):
    kind = spec.get("kind", "claude_cli")
    if kind == "claude_cli":
        return ClaudeCLI(spec)
    if kind == "fake":
        return Fake(spec)
    raise ValueError("unknown notes provider " + kind)


class ClaudeCLI:
    def __init__(self, spec):
        self.exe = spec.get("exe") or shutil.which("claude") or os.path.expanduser("~/.local/bin/claude")
        self.model = spec.get("model", "sonnet")
        self.timeout = int(spec.get("timeout", 900))
        self.name = "claude:" + self.model

    def env(self):
        return {k: v for k, v in os.environ.items() if k not in STRIP}

    def cmd(self):
        return ([os.sys.executable] if self.exe.endswith(".py") else []) + [self.exe]

    def status(self):
        try:
            r = subprocess.run(self.cmd() + ["auth", "status"], capture_output=True, text=True, timeout=30,
                               env=self.env(), creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))
            o = json.loads(r.stdout or "{}")
            ok = bool(o.get("loggedIn"))
            return {"ok": ok, "detail": "signed in" if ok else "not signed in", "method": o.get("authMethod")}
        except FileNotFoundError:
            return {"ok": False, "detail": "claude not installed"}
        except (subprocess.TimeoutExpired, ValueError) as e:
            return {"ok": False, "detail": type(e).__name__}

    def run(self, system, user):
        with tempfile.TemporaryDirectory(prefix="chalk-") as d:
            sp = os.path.join(d, "system.md")
            with open(sp, "w", encoding="utf-8") as f:
                f.write(system)
            args = self.cmd() + [
                "-p", "--output-format", "json",
                "--safe-mode", "--restricted", "--strict-mcp-config", "--disable-slash-commands",
                "--no-session-persistence", "--model", self.model, "--system-prompt-file", sp, "--tools", "",
            ]
            r = subprocess.run(args, input=user, capture_output=True, text=True, encoding="utf-8", cwd=d,
                               timeout=self.timeout, env=self.env(),
                               creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))
        try:
            o = json.loads(r.stdout)
        except ValueError:
            raise RuntimeError("claude failed: " + (r.stderr or r.stdout)[-400:])
        if o.get("is_error") or r.returncode:
            raise RuntimeError("claude: " + str(o.get("result") or o.get("subtype") or r.stderr)[-400:])
        return str(o.get("result") or "").strip()


class Fake:
    name = "fake"

    def __init__(self, spec):
        self.reply = spec.get("reply")
        self.calls = []

    def status(self):
        return {"ok": True, "detail": "fake"}

    def run(self, system, user):
        self.calls.append((system, user))
        if self.reply:
            return self.reply
        return "# Notes\n\n## Main points\n- %s\n\n## Flashcards\nWhat is tested? :: what was taught\n" % (
            user.strip().splitlines()[-1][:120] if user.strip() else "nothing")
