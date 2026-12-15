"""Local phonetic matching for Japanese dictation. No audio or window history."""
import ctypes as c
import re
import espeakng_loader
from rapidfuzz.distance import Levenshtein

lib = espeakng_loader.load_library()
if not lib or lib.espeak_Initialize(2, 0, espeakng_loader.get_data_path().encode(), 0x8000) <= 0:
    raise RuntimeError("eSpeak initialization failed")
lib.espeak_TextToPhonemes.restype = c.c_char_p
lib.espeak_TextToPhonemes.argtypes = [c.POINTER(c.c_char_p), c.c_int, c.c_int]
mapping = str.maketrans(dict(zip("ɹɽɾɸvzsɡɪʊɯɛɔɐäʌɚ", "rrtfbssgiuueoaaaa")))
katakana = re.compile(r"[ァ-ヺー]+")


def key(text, language, *, short=False):
    if lib.espeak_SetVoiceByName(language):
        return ""
    buf = c.c_char_p(text.encode())
    value = lib.espeak_TextToPhonemes(c.byref(buf), 1, 2)
    if not value:
        return ""
    ipa = value.decode()
    if short:
        # Keep vowel distinctions and doubled stops for short Japanese readings.
        ipa = ipa.translate(str.maketrans("ɑæ", "oa"))
        return re.sub("[^a-z]", "", ipa.translate(mapping)).replace("l", "r")
    latin = re.sub("[^a-z]", "", ipa.translate(mapping))
    return re.sub(r"(.)\1+", r"\1", latin.replace("l", "r"))


def app_names(folders):
    names = {}
    for folder in folders:
        try:
            for path in sorted(folder.glob("*.app")):
                if re.fullmatch("[A-Za-z]{4,32}", path.stem) and path.is_dir():
                    names.setdefault(path.stem.lower(), path.stem)
        except OSError:
            continue
    return list(names.values())[:256]


def candidates(words, limit=80):
    pairs = []
    for word in words[:limit]:
        if re.fullmatch("[A-Za-z]{3}", word):
            sound = key(word, b"en-us", short=True)
            # A single closed syllable. Match the Japanese final vowel exactly.
            if re.fullmatch("[b-df-hj-np-tv-z][aeiou][bdgkmnprst]", sound):
                end = sound[-1]
                ending = {"t": "to", "d": "o", "n": ""}.get(end, "u")
                pairs.append((sound + ending, word))
        elif re.fullmatch("[A-Za-z]{4,32}", word):
            sound = key(word, b"en-us")
            if len(sound) >= 4:
                pairs.append((sound, word))
    return pairs


def consonants(sound):
    return re.sub("[aeiou]", "", sound)


def correct(text, pairs, apps=()):
    if not pairs and not apps:
        return text

    short = [(sound, name) for sound, name in pairs if len(name) == 3]
    regular = [(sound, name) for sound, name in pairs if len(name) >= 4]

    def replace(match):
        word = match.group()
        if short and 2 <= len(word) <= 3 and not word.endswith("ー"):
            # Avoid compounds such as ドット絵. Never use fuzzy or app matches here.
            if re.match(r"[一-鿿々A-Za-z0-9_]", text[match.end():match.end()+1]):
                return word
            sound = key(word, b"ja", short=True)
            matches = [name for other, name in short if sound == other]
            return matches[0] if len(matches) == 1 else word
        if not 4 <= len(word) <= 32:
            return word
        sound = key(word, b"ja")
        if len(sound) < 5:
            return word
        # App names lack screen context. Require the same consonants and
        # allow one extra vowel for longer Japanese transliterations.
        skeleton = consonants(sound)
        scores = [(Levenshtein.distance(sound, other), name) for other, name in regular]
        for other, name in apps:
            if sound != other and (len(skeleton) < 3 or consonants(other) != skeleton):
                continue
            distance = Levenshtein.distance(sound, other)
            scores = [(cost, word) for cost, word in scores if word.lower() != name.lower()]
            scores.append((max(0, distance - int(len(skeleton) >= 4)), name))
        if not scores:
            return word
        ranked = sorted(scores)
        cost, best = ranked[0]
        if cost > min(3, len(sound) // 4) or (len(ranked) > 1 and ranked[1][0] - cost < 2):
            return word
        return best

    return katakana.sub(replace, text)
