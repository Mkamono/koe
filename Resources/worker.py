import json, sys, struct, math, os
os.environ.update(HF_HUB_OFFLINE="1", TRANSFORMERS_OFFLINE="1", HF_HUB_DISABLE_TELEMETRY="1")
from pathlib import Path
import numpy as np
from scipy.signal import resample_poly
import mlx.core as mx
from mlx_audio.stt import load

sys.path.insert(0, str(Path(__file__).resolve().parent))
try:
    import phonetics
except Exception:
    phonetics = None

from speech_gate import SpeechGate

gate = SpeechGate(Path(__file__).resolve().parent / "silero-vad")
model = load(sys.argv[1])
words = []
pairs = []

apps = None


def recognize(samples):
    if not gate.accepts(samples):
        return ""
    result = model.generate(mx.array(samples),language="ja",transcript_mode="clean",max_tokens=256)
    text = result.text.strip()
    dictionary = Path(sys.argv[2])
    if dictionary.exists():
        terms = json.loads(dictionary.read_text())
        for source in sorted(terms, key=len, reverse=True):
            if source:
                text = text.replace(source, terms[source])
    global apps
    if phonetics and words is not None:
        try:
            if apps is None:
                names = phonetics.app_names([Path("/Applications"), Path.home() / "Applications"])
                apps = phonetics.candidates(names, limit=256)
            return phonetics.correct(text, pairs, apps)
        except Exception:
            pass
    return text

model.generate(mx.zeros((16000,)),language="ja",transcript_mode="clean",max_tokens=4)
print('{"ready":true}',flush=True)
while header := sys.stdin.buffer.read(12):
    size, rate, length = struct.unpack("<III", header)
    if length > 4096:
        break
    current = json.loads(sys.stdin.buffer.read(length))
    if current != words:
        words = current
        try:
            pairs = phonetics.candidates(words) if phonetics and words else []
        except Exception:
            pairs = []
    if size == rate == 0:
        continue
    if size > 32_000_000 or not 8000 <= rate <= 384000:
        break
    data = sys.stdin.buffer.read(size)
    if len(data)!=size:
        break
    try:
        audio = np.frombuffer(data,dtype="<f4")
        g = math.gcd(rate,16000)
        if rate != 16000 and audio.size:
            audio = resample_poly(audio,16000//g,rate//g)
        print(json.dumps(dict(text=recognize(audio))),flush=True)
    except Exception as e:
        print(json.dumps(dict(error=type(e).__name__)),flush=True)
    finally:
        del audio, data
