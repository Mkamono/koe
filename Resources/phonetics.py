"""Local phonetic matching for Japanese dictation. No audio or window history."""
import ctypes as c
import re
import espeakng_loader
from rapidfuzz.distance import Levenshtein, DamerauLevenshtein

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


# Restrict approximate spelling matches to names, not arbitrary English prose.
developer_terms = ("GitHub Actions", "GitHub", "SwiftUI", "TypeScript", "mise", "Rayvy")
latin = re.compile(r"[A-Za-z]+")
protected = re.compile(r"`[^`\n]*(?:`|$)|[A-Za-z0-9_@./:#?%+~=-]*[0-9_@/:#%+~=-][A-Za-z0-9_@./:#?%+~=-]*|[A-Za-z]+(?:\.[A-Za-z]+)+")
mise_context = re.compile(r"パッケージ管理|バージョン管理|ツール管理|開発環境|インストール|設定ファイル|バージョンを切り替え")


# Match whole names inside a single sentence. Short names need evidence
# from the surrounding Japanese, especially "go" which can be a command.
coding = re.compile(r"開発|実装|リファクタ|コード(?:を|の|レビュー)|プログラミング|エージェント|Claude Code|クロードコード|GitHub|TypeScript|SwiftUI")
frontend = re.compile(r"フロントエンド|コンポーネント|レンダリング|ライブラリ|実装|開発|TypeScript|JavaScript|JSX|Next\.js")
tool_names = re.compile(
    r"(?<![A-Za-zァ-ヺー])(?:(?i:claude|クロード) *(?i:code|コード)|コデックス|(?i:codex)|リアクト|react|go|ゴー)(?![A-Za-zァ-ヺー])"
)
go_before = re.compile(r"(?:バックエンド|サーバーサイド|開発言語|プログラミング言語|実装言語|使用言語)(?:には|は|に|を|として)[、 ]*$")
go_after = re.compile(r"^(?:言語|で(?:API|実装|開発|書|作|プログラミング)|の(?:コード|ライブラリ|標準パッケージ|バージョン))")


def format_tools(part, reserved):
    def replace(match):
        token = match[0]
        if token in reserved or token.isupper():
            return token
        left = re.split(r"[。！？!?\n]", part[max(0,match.start()-30):match.start()])[-1]
        right = re.split(r"[。！？!?\n]", part[match.end():match.end()+30])[0]
        if token in ("go", "ゴー"):
            if go_after.search(right) or (go_before.search(left) and re.match(r'^(?:で|を|に|です|、|$)', right)):
                return "Go"
        elif token in ("リアクト", "react"):
            if frontend.search(left) or frontend.search(right):
                return "React"
        elif token == "コデックス" or token.lower() == "codex":
            if coding.search(left) or coding.search(right):
                return "Codex"
        else:
            return "Claude Code"
        return token
    return tool_names.sub(replace, part)


class EnglishNames:
    def __init__(self, screen, installed):
        self.exact = {}
        self.approx = {}
        for word in (*developer_terms, *installed, *screen):
            if not english_name(word) and not re.fullmatch('[A-Za-z]{3}', word):
                continue
            key = word.lower().replace(' ', '')
            self.exact.setdefault(key, word)
            # Keep plain words on screen as vetoes. For spelling corrections,
            # prefer distinctive names over normal title-cased UI labels.
            if (len(key) >= 6 and (word in developer_terms or word in installed
                                   or re.search('[a-z][A-Z]', word) or ' ' in word)):
                self.approx.setdefault(key, word)

    def resolve(self, token, nearby):
        key = token.lower().replace(' ', '')
        if token.isupper() or len(key) > 32:
            return token
        # Short words are ambiguous, even with a one-letter difference.
        if re.fullmatch(r'm(?:es|ise|ee[sz]|iiz|iz)', key) and mise_context.search(nearby):
            return 'mise'
        if key in self.exact:
            return self.approx.get(key, token)
        if len(key) < 6:
            return token
        matches = []
        for target, name in self.approx.items():
            if key[:2] != target[:2] or key[-1] != target[-1]:
                continue
            limit = 2 if len(target) >= 11 and key[-4:] == target[-4:] else 1
            distance = DamerauLevenshtein.distance(key, target, score_cutoff=limit)
            if distance <= limit:
                matches.append(name)
        return matches[0] if len(matches) == 1 else token

    def correct(self, text, reserved=()):
        def plain(part):
            part = format_tools(part, reserved)
            # Match complete multiword names before their individual words.
            if 'タイプスクリプト' not in reserved:
                part = re.sub(r"(?<![ァ-ヺー])タイプスクリプト(?![ァ-ヺー])", "TypeScript", part)
            part = re.sub(r"((?:パッケージ|バージョン|ツール)管理(?:には|は|に|を)[、 ]*)(ミーズ|ミズ|ビーズ)(?=で|を|に|です|。|$)",
                          lambda m: m.group(1) + (m.group(2) if m.group(2) in reserved else "mise"), part)
            # Multiword names may have errors on both sides of a space.
            # Require the distinctive GitHub stem and a close Actions ending.
            def github(match):
                first, second = match.groups()
                if match[0].isupper() or match[0] in reserved or first in reserved or second in reserved:
                    return match[0]
                if second == 'アクションズ' or DamerauLevenshtein.distance(second.lower(), 'actions') <= 2:
                    return 'GitHub Actions'
                return match[0]
            part = re.sub(r'(?<![A-Za-z])(github|gith) *(act[a-z]{1,3}n[a-z]?s|アクションズ)(?![A-Za-zァ-ヺー])',
                          github, part, flags=re.I)
            pieces = list(latin.finditer(part))
            out, end = [], 0
            for i, match in enumerate(pieces):
                start = match.start()
                if start < end:
                    continue
                out.append(part[end:start])
                end = match.end()
                for other in reversed(pieces[i+1:i+4]):
                    phrase = part[start:other.end()]
                    if (re.fullmatch(r'[A-Za-z]+(?: [A-Za-z]+)+', phrase)
                            and phrase.lower().replace(' ', '') in self.approx):
                        end = other.end()
                        break
                token = part[start:end]
                before = re.split(r"[。！？!?\n]", part[max(0,start-20):start])[-1]
                after = re.split(r"[。！？!?\n]", part[end:end+20])[0]
                out.append(token if token in reserved else self.resolve(token, before + token + after))
            return ''.join(out) + part[end:]

        result, end = [], 0
        for match in protected.finditer(text):
            result.extend([plain(text[end:match.start()]), match.group()])
            end = match.end()
        return ''.join(result) + plain(text[end:])
