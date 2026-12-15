import sys
import unittest
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "Resources"))
from phonetics import candidates, correct


class Matching(unittest.TestCase):
    def setUp(self):
        self.pairs = candidates("Terraform Kubernetes Rayvy GitHub Ruby Swift Python Chrome Docker Redis".split())

    def test_context(self):
        self.assertEqual(correct("テラフォーム、クバネティス、レイビー、ギットハブ。", self.pairs),
                         "Terraform、Kubernetes、Rayvy、GitHub。")
        self.assertEqual(correct("クバネキスを使う", self.pairs), "Kubernetesを使う")

    def test_reject(self):
        for term in ("レベル", "ルビー", "英語", "GitHub", "カメラ", "レイビーショップ"):
            self.assertEqual(correct(term, self.pairs), term)
        self.assertEqual(correct("レイビー", []), "レイビー")
        self.assertEqual(correct("レイビー", self.pairs * 2), "レイビー")
        self.assertEqual(candidates(["abc@example.com", "1234", "a" * 200]), [])


if __name__ == "__main__":
    unittest.main()
