# Koe の開発とリリース

リポジトリのルートで実行します。ビルド直後のアプリと公開 ZIP の中のアプリは ad-hoc 署名です。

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

公開後はタグや配布ファイルを差し替えられません。配布物の修正はバージョンを上げて公開します。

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

[Haas-ja-v1.5 Core ML int8](https://huggingface.co/third-intelligence/Haas-ja-v1.5-CoreML/tree/d94a9ea278fe0b23d2e4fcc3c4d5e11d547ee061) を使います。初回は必要なファイルだけを取得し、各 SHA-256 を確認します。Engine/HaasCoreML は [Haas-ASR の Swift 実装](https://github.com/third-intelligence/Haas-ASR/tree/b4c7a4febb51c91ca8ec9d11e1851ae61022866c/ondevice/coreml/swift/Sources/HaasCoreML) です。Apache 2.0 ライセンスをアプリに同梱します。Apple Foundation Models を有効にするには macOS 26 以降の SDK でビルドしてください。

[eSpeak NG](https://github.com/espeak-ng/espeak-ng) と [RapidFuzz](https://github.com/rapidfuzz/RapidFuzz) で発音を照合します。依存ライブラリとモデルは初回セットアップで個別に取得します。

発話検出には [Silero VAD の MLX 版](https://huggingface.co/mlx-community/silero-vad/tree/7bc17f22d3c0451bd3a6cd71e759b009271ff49a) を同梱しています。[ライセンス](../Resources/silero-vad/LICENSE)

実機で発話検出を確認する場合は、セットアップ済みの環境で次のコマンドを実行します。合成した環境音と短い返答を使い、マイクは使いません。

```sh
say -v Kyoko -o dist/hai.wav --data-format=LEI16@16000 'はい。'
python="$HOME/Library/Application Support/Koe/env-$(shasum -a 256 Resources/requirements.txt | cut -c1-16)/bin/python"
"$python" Tests/check_audio.py dist/Koe.app dist/hai.wav
```

### 録音中の Enter の確認

送信が外部に届かないローカルの複数行入力欄を使います。途中表示が出ている間に Enter を押し、確定した文章の後に改行が1回だけ入ること、次の発話がその下に入ることを確認します。変換が終わってからの Enter と、無音時の Enter も試します。Koe のメニュー表示に加えて、必ず入力先が実際に改行を受け取ったことを確認してください。
