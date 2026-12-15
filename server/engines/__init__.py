"""Server-side transcription engines (a fallback: the phone normally transcribes itself).

An engine has .name and .transcribe(wav_path, prompt=None, language=None) -> [{start, end, text, no_speech?, logprob?}]
with times in seconds from the start of the piece. Add one = a module here + a line in KINDS.
"""


def make(spec, secret):
    kind = spec.get("kind", "fake")
    if kind == "groq":
        from .groq import Groq

        return Groq(spec, secret)
    if kind == "local":
        from .local import Local

        return Local(spec)
    if kind == "fake":
        from .fake import Fake

        return Fake(spec)
    raise ValueError("unknown engine " + kind)
