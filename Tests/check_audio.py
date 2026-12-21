"""Run manually with the installed Koe Python environment on an Apple Silicon Mac."""
import json
from pathlib import Path
import struct
import subprocess
import sys

import numpy as np
from scipy.io import wavfile


def check(worker, samples, expected, preview=False):
    data = samples.astype("<f4").tobytes()
    worker.stdin.write(struct.pack("<III", len(data), 16000, 2 | (int(preview) << 31)) + b"[]" + data)
    worker.stdin.flush()
    text = json.loads(worker.stdout.readline())["text"]
    assert text.rstrip("。") == expected, (len(samples), text)


def run():
    script = Path(sys.argv[1]) / "Contents/Resources/run.sh"
    with subprocess.Popen(["/bin/bash", script], stdin=subprocess.PIPE, stdout=subprocess.PIPE) as worker:
        try:
            while not json.loads(worker.stdout.readline()).get("ready"):
                pass
            rng = np.random.default_rng(123)
            for n in (7200, 16000, 80000):
                check(worker, np.zeros(n), "")
                check(worker, np.eye(1, n, 200).ravel() * 0.1, "")
                check(worker, rng.normal(0, 0.002, n), "")
                tone = np.sin(np.arange(n) * 2 * np.pi * 100 / 16000)
                check(worker, tone * 0.015 + rng.normal(0, 0.002, n), "")
                taps = np.zeros(n)
                for i in range(200, n-480, 3600):
                    taps[i:i+480] = np.exp(-np.arange(480)/90) * rng.normal(0, 0.03, 480)
                check(worker, taps, "")
            for filename in sys.argv[2:]:
                rate, audio = wavfile.read(filename)
                assert audio.dtype == np.int16
                audio = audio.astype(np.float32) / 32768
                assert rate == 16000 and audio.ndim == 1
                for gain in (1, 0.05):
                    check(worker, audio * gain, "はい", preview=True)
                    check(worker, audio * gain, "はい")
        finally:
            worker.stdin.close()
    print("Non-speech: 15 passed. Short replies:", 4 * len(sys.argv[2:]), "passed.")


if __name__ == "__main__":
    run()
