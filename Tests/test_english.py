import sys, unittest
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'Resources'))
from phonetics import EnglishNames
from speech_gate import unstable_preview

class EnglishTests(unittest.TestCase):
    def setUp(self):
        self.names = EnglishNames(['JavaScript','TypeScript', 'GitHub', 'Actions', 'Action', 'mes'], ['Vivaldi'])

    def test_preview(self):
        self.assertTrue(unstable_preview('ギッドハブアクアクアクアクアクア'))
        self.assertFalse(unstable_preview('一つずつ、少しずつ'))
        self.assertFalse(unstable_preview('はいはい'))

    def test_dictation(self):
        self.assertEqual(self.names.correct('githactionsでビルド。パッケージ管理はmesです。'),
                         'GitHub Actionsでビルド。パッケージ管理はmiseです。')
        self.assertEqual(self.names.correct('swiftuiとgithub actionsとGitHubActions。'),
                         'SwiftUIとGitHub ActionsとGitHub Actions。')

    def test_second_reading(self):
        names = EnglishNames(['MeeZ','TypeScript','mise'], [])
        for spelling in ('MeeZ','meez','Mees','mes','ミーズ','ビーズ'):
            self.assertEqual(names.correct('パッケージ管理は'+spelling+'でやっています。'), 'パッケージ管理はmiseでやっています。')
        self.assertEqual(names.correct('Codexを使ってタイプスクリプトのコードを修正しました。'),
                         'Codexを使ってTypeScriptのコードを修正しました。')
        for text in ('ビーズを買った。','パッケージ管理はビーズ細工には不要。','水を飲む。','お店に行く。','みずとミズ','これはMeeZです。','タイプスクリプトタグ','パッケージ管理はMEEZです。'):
            self.assertEqual(names.correct(text),text)

    def test_without_screen_context(self):
        names = EnglishNames([], [])
        text = "パッケージ管理にはミーズを使っています。タイプスクリプトで書いたコードをgith actonesでデプロイしてから、本番環境にデプロイしてください。"
        expected = "パッケージ管理にはmiseを使っています。TypeScriptで書いたコードをGitHub Actionsでデプロイしてから、本番環境にデプロイしてください。"
        self.assertEqual(names.correct(text), expected)
        self.assertEqual(names.correct("GitHubアクションズで実行"), "GitHub Actionsで実行")
        for token in ("GitHub actors", "gith actones.txt", "水を飲む。", "`gith actones`", "Vivalldi"):
            self.assertEqual(names.correct(token), token)

    def test_development_terms(self):
        names = EnglishNames([], [])
        self.assertEqual(names.correct("最近はクロードコードとコデックスを使って開発しています。フロントエンドはリアクトで、バックエンドはgoで実装しています。"),
                         "最近はClaude CodeとCodexを使って開発しています。フロントエンドはReactで、バックエンドはGoで実装しています。")
        self.assertEqual(names.correct("Claudeコードとcodexで開発。ゴー言語の実装。"), "Claude CodeとCodexで開発。Go言語の実装。")
        self.assertEqual(names.correct("フロントエンドはリアクトです。", ["リアクト"]), "フロントエンドはリアクトです。")
        for text in ("GitHub Actionsでデプロイしてから、本番環境にデプロイしてください。",
                     "バックエンドはgo testを実行して確認します。", "go build", "let go", "go.mod", "goで遊ぶ",
                     "開発が終わった。リアクトして。", "ゴールで待つ", "コデックスという本", "バックエンドは5で実装",
                     "開発中のreact-nativeとcodex.json", "開発に使う`codex`", "最近は近所のスーパーに買い物に行きました。"):
            self.assertEqual(names.correct(text), text)

    def test_dynamic_names(self):
        self.assertEqual(self.names.correct('VivalldiとJavaScirpt'), 'VivaldiとJavaScript')
        self.assertEqual(EnglishNames([], []).correct('VivalldiとJavaScirpt'), 'VivalldiとJavaScirpt')
        self.assertEqual(EnglishNames(['JavaScript','JavaScropt'], []).correct('JavaScrapt'), 'JavaScrapt')
        self.assertEqual(EnglishNames(['JavaScript','Javascrpt'], []).correct('Javascrpt'), 'Javascrpt')

    def test_dictionary_and_context(self):
        self.assertEqual(self.names.correct('githactionsで', ['githactions']), 'githactionsで')
        self.assertEqual(self.names.correct('パッケージ管理。mesとは何？'), 'パッケージ管理。mesとは何？')

    def test_leave_alone(self):
        for s in ['これはmesです。Meansも水もそのまま。', 'パッケージ管理のMESを調べて。', 'パッケージ管理はmessです。',
                  'github.com/githactions', 'githactions@example.com', 'foo_githactions', 'githactions-v2', 'githactions2',
                  'パッケージ管理は`mes`です。', 'https://example.com/githactions', 'GITHACTIONS', 'githactions.json',
                  'RayvyはSwiftUIで作られています。','バージョン管理はGitで行います。','ブランチは削除しないでください。']:
            self.assertEqual(self.names.correct(s), s)

if __name__ == '__main__':
    unittest.main()
