"""faster-whisper on this machine (fast on an NVIDIA GPU, slow on a CPU-only box like nijika)."""

import threading


class Local:
    def __init__(self, spec):
        self.model_name = spec.get("model", "large-v3")
        self.device = spec.get("device", "auto")
        self.compute = spec.get("compute_type", "default")
        self.beam = int(spec.get("beam_size", 5))
        self.name = "local:" + self.model_name
        self._m = None
        self._lock = threading.Lock()

    def model(self):
        with self._lock:
            if self._m is None:
                from faster_whisper import WhisperModel

                self._m = WhisperModel(self.model_name, device=self.device, compute_type=self.compute)
            return self._m

    def transcribe(self, path, prompt=None, language=None):
        segs, _info = self.model().transcribe(
            path,
            language=language or None,
            initial_prompt=prompt or None,
            beam_size=self.beam,
            vad_filter=True,
            condition_on_previous_text=False,
        )
        return [{"start": s.start, "end": s.end, "text": s.text, "no_speech": s.no_speech_prob,
                 "logprob": s.avg_logprob} for s in segs]
