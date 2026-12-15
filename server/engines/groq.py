"""Groq's hosted whisper (OpenAI-compatible /audio/transcriptions). Key: groq_key.txt or GROQ_API_KEY."""

import json
import os
import secrets
import urllib.request


class Groq:
    def __init__(self, spec, secret):
        self.model = spec.get("model", "whisper-large-v3-turbo")
        self.url = spec.get("url", "https://api.groq.com/openai/v1/audio/transcriptions")
        self.key = secret({"key_file": spec.get("key_file", "groq_key.txt"), "key_env": spec.get("key_env", "GROQ_API_KEY")}, "key")
        self.name = "groq:" + self.model

    def transcribe(self, path, prompt=None, language=None):
        if not self.key:
            raise RuntimeError("no Groq key (groq_key.txt or GROQ_API_KEY)")
        b = "----chalk" + secrets.token_hex(8)
        parts = []

        def field(k, v):
            parts.append(("--%s\r\nContent-Disposition: form-data; name=\"%s\"\r\n\r\n%s\r\n" % (b, k, v)).encode())

        field("model", self.model)
        field("response_format", "verbose_json")
        field("temperature", "0")
        if prompt:
            field("prompt", prompt[-800:])
        if language:
            field("language", language)
        with open(path, "rb") as f:
            audio = f.read()
        parts.append(("--%s\r\nContent-Disposition: form-data; name=\"file\"; filename=\"%s\"\r\n"
                      "Content-Type: audio/wav\r\n\r\n" % (b, os.path.basename(path))).encode() + audio + b"\r\n")
        parts.append(("--%s--\r\n" % b).encode())
        req = urllib.request.Request(self.url, data=b"".join(parts), method="POST", headers={
            "Authorization": "Bearer " + self.key,
            "Content-Type": "multipart/form-data; boundary=" + b,
        })
        with urllib.request.urlopen(req, timeout=120) as r:
            o = json.loads(r.read())
        return [{"start": s.get("start", 0), "end": s.get("end", 0), "text": s.get("text", ""),
                 "no_speech": s.get("no_speech_prob", 0), "logprob": s.get("avg_logprob", 0)}
                for s in o.get("segments") or [{"start": 0, "end": 0, "text": o.get("text", "")}]]
