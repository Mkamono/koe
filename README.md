<img src="Resources/Icon.png" width="96" alt="">

# Koe

Apple Silicon Mac 用の日本語音声入力アプリです。録音中は入力欄に途中結果が現れます。

- **Control を短く2回**押すと録音開始。もう一度2回押すまで、無音でも録音は続きます。
- **2回目を長押し**（約0.3秒以上）すると、離したときに録音を終了します。最後の文字の確定はその後も続きます。
- 左右の Control に対応します。⌃⌥V とメニューからも開始・停止できます。

## 導入

1. [Releases](https://github.com/Mkamono/koe/releases) の arm64 ZIP と SHA-256 を取得し、照合後に Koe.app をアプリケーションフォルダに移動します。macOS 15 以降が対象です。配布物はアドホック署名で公証はありません。
2. 初回起動時に uv、Python 3.12、認識ライブラリとモデルをダウンロードします。インターネット接続と数GBの空き容量が必要です。実行環境は `~/Library/Application Support/Koe` に保存します。セットアップ後の音声認識と表記補正はオフラインで動きます。
3. メニューバーの波形アイコン →「入力権限を確認」でアクセシビリティを許可してください。初回は ⌃⌥V でマイクを許可してください。
4. macOS の「キーボード」→「音声入力」→「ショートカット」が Control 2回の場合は、マイクキーなど別のキーに変更してください。

メニューバーの波形は待機中はモノクロ、録音中は青、エラー時はオレンジです。アイコンにポインタを合わせるか、クリックすると状態を確認できます。

マイクの音を端末上で判定し、発話を検出した区間だけを文字起こしします。小声や短い発話を拾えない場合や、周囲の話し声を認識する場合があります。

入力欄の近くに「音声入力中」と音量を示す波形が現れます。入力中はカーソルを動かさないでください。選択中の文字は停止時に置き換えます。途中結果は通常のテキストとして入力されます。入力欄の変更や非対応のアプリで入力できなかった場合は「直前の結果をコピー」で全文を取り出せます。録音中は発話の間を優先して約5〜14秒ごとに音声を区切ります。区切り付近での誤認識にはご注意ください。

## 入力先がないとき

入力欄にフォーカスがないときは、画面下部に「下書き」が開きます。録音中に入力欄を選ぶと、そこへ途中結果を移して音声入力を続けます。停止した後は下書きを編集できます。次にフォーカスした対応入力欄に一度だけ転記し、クリップボードは変更しません。入力欄の選択中の文字は置き換えられます。

不要な場合は別の入力欄を選ぶ前に「破棄」を押してください。パスワード欄は転記先に使いません。下書きはメモリ内のみで、終了すると消えます。アクセシビリティ権限がない場合はメニューから手動でコピーできます。

## 英単語の補正

「画面の英単語で補正」がオンのとき、録音開始時に前面ウィンドウのアクセシビリティ情報から静的テキストやリンク内の英単語を最大80語抽出します。スクリーンショットやOCRは使いません。ウィンドウ内の画面外のテキストが含まれる場合もあります。候補が取れないときは通常の認識を続けます。

カタカナ語と候補の発音を比較し、近い候補が一つに絞れるときに表記を変えます。短い語や似た読みの語は変換されない場合があります。画面の語と音声を外部に送信したり履歴ファイルに保存したりしません。直前の認識結果はコピー用にメモリに残ります。

任意で `~/.config/koe/terms.json` を作成すると、発音照合の前に長い語から順に置換します。

```json
{"ギットハブ":"GitHub"}
```

## 開発

Xcode Command Line Tools を導入し、Apple Silicon Mac で実行します。

```sh
python3.12 -m venv .venv
.venv/bin/python -m pip install espeakng-loader==0.2.4 rapidfuzz==3.14.7
PYTHON=.venv/bin/python scripts/test.sh
scripts/build-app.sh
open dist/Koe.app
```

Resources/Info.plist のバージョンを上げて main に push し、同じコミットに vX.Y.Z タグを付けて push すると、GitHub Actions がテストとビルド後に ZIP と SHA-256 を公開します。

## 使用技術

[MLX Audio](https://github.com/Blaizzy/mlx-audio) と [Cohere Transcribe 2 Nano 8bit](https://huggingface.co/mlx-community/cohere-transcribe-2.0-nano-8bit) で認識し、[eSpeak NG](https://github.com/espeak-ng/espeak-ng) と [RapidFuzz](https://github.com/rapidfuzz/RapidFuzz) で発音を照合します。依存ライブラリとモデルは初回セットアップで個別に取得します。

発話検出には [Silero VAD の MLX 版](https://huggingface.co/mlx-community/silero-vad/tree/7bc17f22d3c0451bd3a6cd71e759b009271ff49a) を同梱しています。[ライセンス](Resources/silero-vad/LICENSE)

実機で発話検出を確認する場合は、セットアップ済みの環境で次のコマンドを実行します。合成した環境音と短い返答を使い、マイクは使いません。

```sh
say -v Kyoko -o dist/hai.wav --data-format=LEI16@16000 'はい。'
python="$HOME/Library/Application Support/Koe/env-$(shasum -a 256 Resources/requirements.txt | cut -c1-16)/bin/python"
"$python" Tests/check_audio.py dist/Koe.app dist/hai.wav
```
