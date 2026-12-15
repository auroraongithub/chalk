"""Canned lines for tests: no model, no network."""

import wave

LINES = [
    "Okay class, so today ang topic natin is normalization sa databases.",
    "Remember, lalabas ito sa exam: first normal form means walang repeating groups.",
    "Second normal form, dapat walang partial dependency sa composite key.",
]


class Fake:
    name = "fake"

    def __init__(self, spec):
        self.lines = spec.get("lines") or LINES
        self.i = 0

    def transcribe(self, path, prompt=None, language=None):
        with wave.open(path, "rb") as w:
            dur = w.getnframes() / float(w.getframerate())
        text = self.lines[self.i % len(self.lines)]
        self.i += 1
        return [{"start": 0.0, "end": max(1.0, dur - 0.5), "text": text}]
