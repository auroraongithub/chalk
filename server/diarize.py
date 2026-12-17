"""Who said each transcript line. Runs in its own venv (sherpa-onnx, numpy) so the server stays dependency-free:
`~/chalk-diar/bin/python diarize.py recording.m4a lines.json > speakers.json`, where lines.json is
[[start, end], ...] in seconds.

One voice fingerprint (CAM++, 512 numbers) per line, then lines that sound alike are grouped (average linkage on
cosine distance). About 0.2 s of CPU per 5 s of speech: a 90-minute class takes ~3 minutes on nijika.
Lines under a second are too short to tell and get no label.

Output: {"who": [0, 0, 1, null, ...] per line, "talk": {"0": seconds}, "main": 0, "secs": runtime}
"main" is the speaker with the most talk: in a lecture, the professor.
"""

import json
import os
import subprocess
import sys
import time

import numpy as np
import sherpa_onnx

MODELS = os.environ.get("CHALK_DIAR_MODELS", os.path.expanduser("~/chalk-diar/models"))
EMB = os.path.join(MODELS, "3dspeaker_speech_campplus_sv_en_voxceleb_16k.onnx")
MIN_LINE = 1.0


def load(path):
    """Any audio file as 16 kHz mono float32, through ffmpeg."""
    raw = subprocess.run(["ffmpeg", "-v", "error", "-i", path, "-ac", "1", "-ar", "16000", "-f", "f32le", "-"],
                         check=True, capture_output=True).stdout
    return np.frombuffer(raw, dtype=np.float32)


def embed(audio, lines):
    ex = sherpa_onnx.SpeakerEmbeddingExtractor(
        sherpa_onnx.SpeakerEmbeddingExtractorConfig(model=EMB, num_threads=max(1, (os.cpu_count() or 2) - 2)))
    out = []
    for s, e in lines:
        a, b = int(max(0, s) * 16000), int(min(len(audio) / 16000, e) * 16000)
        if (b - a) / 16000 < MIN_LINE:
            out.append(None)
            continue
        st = ex.create_stream()
        st.accept_waveform(16000, audio[a:b])
        st.input_finished()
        v = np.array(ex.compute(st), dtype=np.float32)
        out.append(v / (np.linalg.norm(v) + 1e-9))
    return out


def cluster(vecs, threshold=0.55):
    """Average-linkage grouping on cosine distance; stops when the closest groups are further than threshold."""
    idx = [i for i, v in enumerate(vecs) if v is not None]
    if not idx:
        return [None] * len(vecs)
    X = np.stack([vecs[i] for i in idx])
    groups = [[k] for k in range(len(idx))]
    sim = X @ X.T
    # group similarity = mean of member similarities; keep a matrix of sums and sizes
    sums = sim.copy()
    np.fill_diagonal(sums, -np.inf)
    sizes = np.ones(len(idx))
    alive = np.ones(len(idx), dtype=bool)
    while alive.sum() > 1:
        avg = sums / np.outer(sizes, sizes)
        avg[~alive, :] = -np.inf
        avg[:, ~alive] = -np.inf
        a, b = np.unravel_index(np.argmax(avg), avg.shape)
        if 1 - avg[a, b] > threshold:
            break
        sums[a, :] += sums[b, :]
        sums[:, a] += sums[:, b]
        sums[a, a] = -np.inf
        sizes[a] += sizes[b]
        alive[b] = False
        groups[a] += groups[b]
        groups[b] = []
    who = [None] * len(vecs)
    for g, members in enumerate(sorted((m for m in groups if m), key=len, reverse=True)):
        for k in members:
            who[idx[k]] = g
    return who


def by_lines(path, lines, threshold=0.55):
    t0 = time.time()
    audio = load(path)
    who = cluster(embed(audio, lines), threshold)
    talk = {}
    for (s, e), w in zip(lines, who):
        if w is not None:
            talk[str(w)] = round(talk.get(str(w), 0) + e - s, 1)
    main = int(max(talk, key=talk.get)) if talk else None
    return {"who": who, "talk": talk, "main": main, "secs": round(time.time() - t0, 1)}


if __name__ == "__main__":
    lines = json.load(open(sys.argv[2]))
    th = float(sys.argv[3]) if len(sys.argv) > 3 else 0.55
    json.dump(by_lines(sys.argv[1], lines, th), sys.stdout)
