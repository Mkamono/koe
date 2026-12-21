import json, sys, struct, math, os
os.environ.update(HF_HUB_OFFLINE="1", TRANSFORMERS_OFFLINE="1", HF_HUB_DISABLE_TELEMETRY="1")
from pathlib import Path
import numpy as np
from scipy.signal import resample_poly
import subprocess

sys.path.insert(0, str(Path(__file__).resolve().parent))
try:
    import phonetics
except Exception:
    phonetics = None

from speech_gate import SpeechGate, unstable_preview

gate = SpeechGate(Path(__file__).resolve().parent / "silero-vad")
engine = subprocess.Popen(["../MacOS/HaasEngine",sys.argv[1]], stdin=subprocess.PIPE, stdout=subprocess.PIPE)
if json.loads(engine.stdout.readline()) != "ready":
    sys.exit(1)
# None disables screen and installed-app context. Built-in terminology is
# independent of those sources. Don't enumerate apps until context is used.
names = None
words = None
pairs = []
apps = []
english = phonetics.EnglishNames([], []) if phonetics else None
builtins_asr = ["GitHub Actions", "SwiftUI", "TypeScript", "Rayvy"]
vocabulary = builtins_asr


def set_context(screen):
    global names, words, pairs, apps, english, vocabulary
    if screen == words:
        return
    words = screen
    if screen is not None and names is None and phonetics:
        names = phonetics.app_names([Path("/Applications"), Path.home() / "Applications"])
        apps = phonetics.candidates(names, limit=256)
    installed = (names or []) if screen is not None else []
    candidates = (screen or []) + installed
    vocabulary = list(dict.fromkeys(builtins_asr + [w for w in candidates if w.lower() != "mise"]))
    if phonetics:
        pairs = phonetics.candidates(screen or [])
        english = phonetics.EnglishNames(screen or [], installed)


def transcribe(samples, preview):
    audio = memoryview(samples).cast("B")
    header = json.dumps(dict(terms=vocabulary, preview=preview, size=len(audio))).encode()
    engine.stdin.write(header + b"\n")
    engine.stdin.write(audio)
    engine.stdin.flush()
    line = engine.stdout.readline()
    if not line:
        sys.exit(1)
    result = json.loads(line)
    if result is None:
        raise RuntimeError("Recognition failed")
    return result.strip()



def recognize(samples,preview):
    if not gate.accepts(samples):
        if not preview: transcribe(b"",False)
        return ""
    text = transcribe(samples,preview)
    if preview and unstable_preview(text):
        return ""
    dictionary = Path(sys.argv[2])
    terms = {}
    if dictionary.exists():
        terms = json.loads(dictionary.read_text())
        for source in sorted(terms, key=len, reverse=True):
            if source:
                text = text.replace(source, terms[source])
    if phonetics and words is not None:
        try:
            text = phonetics.correct(text, pairs, apps)
        except Exception:
            pass
    if not preview and english:
        text = english.correct(text, terms.values())
    return text


print('{"ready":true}',flush=True)
while header := sys.stdin.buffer.read(12):
    size, rate, length = struct.unpack("<III", header)
    preview = bool(length & 0x80000000)
    length &= 0x7fffffff
    if length > 65536:
        break
    current = json.loads(sys.stdin.buffer.read(length))
    if size == rate == 0:
        set_context(None)
        continue
    set_context(current)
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
        print(json.dumps(dict(text=recognize(audio,preview))),flush=True)
    except Exception as e:
        print(json.dumps(dict(error=type(e).__name__)),flush=True)
    finally:
        del audio, data
