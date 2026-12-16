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
    # Match palatalized consonants and a long final "ar" across word
    # boundaries in Japanese readings of English phrases.
    if language == b"en-us" and " " in text:
        ipa = re.sub(r"ɑːɹ(?= |$)", "a", ipa).replace("nj", "n").replace("oʊ", "o")
    if short:
        # Keep vowel distinctions and doubled stops for short Japanese readings.
        ipa = ipa.translate(str.maketrans("ɑæ", "oa"))
        return re.sub("[^a-z]", "", ipa.translate(mapping)).replace("l", "r")
    latin = re.sub("[^a-z]", "", ipa.translate(mapping))
    return re.sub(r"(.)\1+", r"\1", latin.replace("l", "r"))


def english_name(text):
    return 4 <= len(text) <= 32 and re.fullmatch(r"[A-Za-z]+(?: [A-Za-z]+)*", text)


def app_names(folders):
    names = {}
    for folder in folders:
        try:
            for path in sorted(folder.glob("*.app")):
                if english_name(path.stem) and path.is_dir():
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
        elif english_name(word):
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

    def exact_short(word):
        if not short or word.endswith("ー"):
            return None
        sound = key(word, b"ja", short=True)
        matches = [name for other, name in short if sound == other]
        return matches[0] if len(matches) == 1 else None

    def ranked_match(word, prefix=False):
        sound = key(word, b"ja")
        if len(sound) < 5:
            return None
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
            return None
        ranked = sorted(scores)
        cost, best = ranked[0]
        if cost > min(3, len(sound) // 4) or (len(ranked) > 1 and ranked[1][0] - cost < 2):
            return None
        if prefix:
            # A partial match needs stronger evidence than a standalone word.
            if not any(name == best and consonants(other) == skeleton
                       for other, name in regular + list(apps)):
                return None
        return cost, best

    def boundary(word, i):
        return word[i] not in "ァィゥェォッャュョヮー" and word[i-1] != "ッ"

    def replace(match):
        word = match.group()
        if not 2 <= len(word) <= 32:
            return word
        if len(word) <= 3:
            if re.match(r"[一-鿿々A-Za-z0-9_]", text[match.end():match.end()+1]):
                return word
            return exact_short(word) or word

        whole = ranked_match(word)
        if whole:
            # A weak match must not swallow a short ending after an exact name.
            if whole[0]:
                for i in range(max(4, len(word) - 2), len(word)):
                    if boundary(word, i) and ranked_match(word[:i], prefix=True) == (0, whole[1]):
                        return word
            return whole[1]

        # Only split once. Keep at least three kana intact after the name.
        # Prefer a complete name (GitHub) to a short prefix (Git).
        prefixes = {}
        for i in range(4, len(word) - 2):
            if not boundary(word, i):
                continue
            result = ranked_match(word[:i], prefix=True)
            if result:
                cost, name = result
                prefixes[name] = min(prefixes.get(name, (cost, i)), (cost, i))
        if len(prefixes) > 1:
            return word
        if prefixes:
            name, (_, end) = next(iter(prefixes.items()))
            return name + word[end:]
        for i in (3, 2):
            if len(word) - i < 3 or not boundary(word, i):
                continue
            name = exact_short(word[:i])
            if name:
                return name + word[i:]
        return word

    return katakana.sub(replace, text)
