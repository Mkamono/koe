<img src="Resources/Icon.png" width="96" alt="">

# Koe

Apple Silicon Mac 用の日本語音声入力アプリです。録音中は入力欄に途中結果が現れます。

- **Control を短く2回**押すと録音開始。録音中は **Control を単独で1回** 押して離すと停止し、最後の文字を確定します。無音でも録音は続きます。
- **2回目を長押し**（約0.3秒以上）すると、離したときに録音を終了します。最後の文字の確定はその後も続きます。
- 左右の Control に対応します。⌃⌥V とメニューからも開始・停止できます。

## 導入

1. [Releases](https://github.com/Mkamono/koe/releases) の arm64 ZIP と SHA-256 を取得し、照合後に Koe.app をアプリケーションフォルダに移動します。macOS 15 以降が対象です。配布物はアドホック署名で公証はありません。
2. 初回起動時に uv、Python 3.12、認識ライブラリとモデルをダウンロードします。インターネット接続と数GBの空き容量が必要です。実行環境は `~/Library/Application Support/Koe` に保存します。セットアップ後の音声認識と表記補正はオフラインで動きます。
3. メニューバーの波形アイコン →「入力権限を確認」でアクセシビリティを許可してください。初回は ⌃⌥V でマイクを許可してください。
4. Koe だけを使う場合は、システム設定の「キーボード」で「音声入力」をオフにします。純正も併用するなら、純正のショートカットを Control 2回以外に設定してください。

メニューバーの波形は待機中はモノクロ、録音中は青、エラー時はオレンジです。アイコンにポインタを合わせるか、クリックすると状態を確認できます。

マイクの音を端末上で判定し、発話を検出した区間だけを文字起こしします。小声や短い発話を拾えない場合や、周囲の話し声を認識する場合があります。

入力欄の近くに「音声入力中」と音量を示す波形が現れます。途中結果は通常のテキストとして入力されます。録音開始時に選択していた文字は停止時に置き換えます。録音中は発話の間を優先して約5〜14秒ごとに音声を区切ります。区切り付近での誤認識にはご注意ください。

## 録音中の送信・修正・移動

- Enter、Shift + Enter、テンキーの Enter はアプリ側で通常どおり動作します。送信や改行の前後で音声を区切り、録音は続けます。押した時点で表示されている文字が送信対象です。
- 手入力やカーソル移動の後は、入力済みの部分を確定して新しい位置で続けます。別の欄に移ったときは、まだ入力していない続きだけを転記します。移動先で文字を選択している間は転記を待ちます。
- 一瞬のフォーカス移動には約0.3秒の猶予があります。入力先が見つからなければ下書きに切り替えます。パスワード欄には入力しません。
- Esc で録音を終了し、それまでに入力した文字を残します。Esc は入力先にも届きます。
- 送信前の未入力分や手動修正と重なる認識結果は、別の下書きとして保留します。どこまで入力済みか確認できない場合は、その区間の全文を保留します。メニューの「保留した下書きをコピー」で取り出せます。保留分は自動転記されず、「保留した下書きを破棄」またはアプリ終了までメモリ内に残ります。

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

## リリース

`Resources/Info.plist` のバージョンとビルド番号を上げて main に push し、CI の結果を確認します。main とプルリクエストの CI は GitHub の macOS 環境で実行します。タグの push だけでは公開されません。

### この Mac が使えるとき

Apple Silicon の Mac で、上記の仮想環境かセットアップ済みの Koe と、認証済みの GitHub CLI を使います。

```sh
scripts/release.sh              # HEAD のテスト、ビルド、ZIP 展開と署名の検証
scripts/release.sh --publish    # 同じ検証後、タグと GitHub Release を公開
```

公開にはリモートと一致するクリーンな main が必要です。スクリプトは公開後に配布ファイルを再取得し、ローカルで計算した SHA-256 と照合します。途中で失敗したら、既存のタグと Release を確認し、公開済みのファイルは上書きしません。

### この Mac が使えないとき

GitHub ホストのランナーで公開するには、テスト済みの main で次の手順を実行します。ローカル公開を行った版には実行しません。

```sh
tag=vX.Y.Z  # 実際のバージョンに置き換える
git tag "$tag"
git push origin "refs/tags/$tag"
gh workflow run release.yml --ref "$tag" --repo Mkamono/koe
```

どちらの方法でも、公開後は [dot の更新手順](https://github.com/Mkamono/dot#自作アプリの更新) に沿ってバージョンと SHA-256 を同期し、Mac で適用と動作確認を行います。

## 使用技術

[MLX Audio](https://github.com/Blaizzy/mlx-audio) と [Cohere Transcribe 2 Nano 8bit](https://huggingface.co/mlx-community/cohere-transcribe-2.0-nano-8bit) で認識し、[eSpeak NG](https://github.com/espeak-ng/espeak-ng) と [RapidFuzz](https://github.com/rapidfuzz/RapidFuzz) で発音を照合します。依存ライブラリとモデルは初回セットアップで個別に取得します。

発話検出には [Silero VAD の MLX 版](https://huggingface.co/mlx-community/silero-vad/tree/7bc17f22d3c0451bd3a6cd71e759b009271ff49a) を同梱しています。[ライセンス](Resources/silero-vad/LICENSE)

実機で発話検出を確認する場合は、セットアップ済みの環境で次のコマンドを実行します。合成した環境音と短い返答を使い、マイクは使いません。

```sh
say -v Kyoko -o dist/hai.wav --data-format=LEI16@16000 'はい。'
python="$HOME/Library/Application Support/Koe/env-$(shasum -a 256 Resources/requirements.txt | cut -c1-16)/bin/python"
"$python" Tests/check_audio.py dist/Koe.app dist/hai.wav
```
