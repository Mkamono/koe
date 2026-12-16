import sys
import tempfile
import unittest
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "Resources"))
from speech_gate import sustained
from phonetics import app_names, candidates, correct


class SpeechGateTests(unittest.TestCase):
    def test_only_sustained_speech_passes(self):
        self.assertFalse(sustained([]))
        self.assertFalse(sustained([0.9, 0.8, 0.1, 0.9, 0.7]))
        self.assertTrue(sustained([0.1, 0.5, 0.8, 0.6, 0.0]))


class Matching(unittest.TestCase):
    def setUp(self):
        self.pairs = candidates("Terraform Kubernetes Rayvy GitHub Ruby Swift Python Chrome Docker Redis".split())

    def test_context(self):
        self.assertEqual(correct("テラフォーム、クバネティス、レイビー、ギットハブ。", self.pairs),
                         "Terraform、Kubernetes、Rayvy、GitHub。")
        self.assertEqual(correct("クバネキスを使う", self.pairs), "Kubernetesを使う")

    def test_short_screen_words(self):
        pairs = candidates("dot Git Hub get net log".split())
        self.assertEqual(correct("ドット、ギットとハブ。ゲット、ネット、ログ", pairs),
                         "dot、GitとHub。get、net、log")
        self.assertEqual(correct("ドットは英語表記", candidates(["Dot"])), "Dotは英語表記")
        for text in ("ドット絵", "ドット柄", "ドットコム", "ドト", "ダット", "ギト", "ハブー"):
            self.assertEqual(correct(text, pairs), text)
        self.assertEqual(correct("ドット", [], pairs), "ドット")
        self.assertEqual(correct("ハット", candidates(["hat", "hut"])), "ハット")
        self.assertEqual(correct("ゲット", candidates(["Git"])), "ゲット")
        self.assertEqual(correct("レイビー", self.pairs + pairs), "Rayvy")

    def test_compounds(self):
        pairs = candidates("Git Hub GitHub dot Rayvy Vivaldi".split())
        for source, expected in [
            ("ドットリポジトリ", "dotリポジトリ"),
            ("ギットコマンド", "Gitコマンド"),
            ("ギットハブ", "GitHub"),
            ("ギットハブコマンド", "GitHubコマンド"),
            ("ビバルディブラウザ", "Vivaldiブラウザ"),
            ("レイビーショートカット", "Rayvyショートカット"),
            ("レイビーショップ", "Rayvyショップ"),
            ("ドットコム", "ドットコム"),
            ("ドットーコマンド", "ドットーコマンド"),
        ]:
            self.assertEqual(correct(source, pairs), expected, source)
        self.assertEqual(correct("ドットリポジトリ", self.pairs), "ドットリポジトリ")
        self.assertEqual(correct("ハットリポジトリ", candidates(["hat", "hut"])), "ハットリポジトリ")
        self.assertEqual(correct("ギットハブ", candidates(["Git"])), "ギットハブ")

    def test_multiword_names(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / "Menu Bar Shelf.app").mkdir()
            apps = candidates(app_names([root]))
        self.assertTrue(apps)
        screen = candidates(["Menu Bar Shelf", "Menu", "Bar", "Shelf"])
        for pairs, installed in [(screen, []), ([], apps), (screen, apps)]:
            self.assertEqual(correct("メニューバーシェルフを開く", pairs, installed), "Menu Bar Shelfを開く")
        self.assertEqual(correct("メニューバーシェルフ", []), "メニューバーシェルフ")
        self.assertEqual(correct("メニューバー", [], apps), "メニューバー")
        self.assertEqual(correct("グーグルクローム", [], candidates(["Google Chrome"])), "Google Chrome")

    def test_apps(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            for name in ("Vivaldi.app", "Codex.app", "Other.bundle", "Test123.app"):
                (root / name).mkdir()
            (root / "File.app").touch()
            names = app_names([root, root, root / "missing"])
            self.assertEqual(names, ["Codex", "Vivaldi"])
        apps = candidates(names)
        self.assertEqual(correct("レイビー", [], candidates(["Rayvy"])), "Rayvy")
        for term in ("ビバルディ", "ヴィヴァルディ"):
            self.assertEqual(correct(term + "も", [], apps), "Vivaldiも")
            self.assertEqual(correct(term, candidates(["vivaldi"]), apps), "Vivaldi")
        self.assertEqual(correct("コーデックス", [], apps), "Codex")
        self.assertEqual(correct("ビバルディ", candidates(["Vivaldi"])), "Vivaldi")
        self.assertEqual(correct("ビバルディ", [], apps + [("bibrdi", "Other")]), "ビバルディ")
        self.assertEqual(correct("ビバルディブラウザ", [], apps), "Vivaldiブラウザ")

    def test_reject(self):
        for term in ("レベル", "ルビー", "英語", "GitHub", "カメラ", "レイビーショ"):
            self.assertEqual(correct(term, self.pairs), term)
        self.assertEqual(correct("レイビー", []), "レイビー")
        self.assertEqual(correct("レイビー", self.pairs * 2), "レイビー")
        self.assertEqual(candidates(["abc@example.com", "1234", "a" * 200]), [])


if __name__ == "__main__":
    unittest.main()
