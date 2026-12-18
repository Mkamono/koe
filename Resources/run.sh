#!/bin/bash
set -euo pipefail
umask 077
cd "$(dirname "$0")"
root="$HOME/Library/Application Support/Koe"
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
export UV_PYTHON_INSTALL_DIR="$root/python" UV_NO_PROGRESS=1
hash=$(shasum -a 256 requirements.txt | cut -c1-16)
envdir="$root/env-$hash"
model="$root/Haas-ja-v1.5-int8"
mkdir -p "$root"
if [[ ! -x "$envdir/bin/python" || ! -e "$envdir/.ready" ]]; then
    printf '{"setup":"Python と音声認識ライブラリを準備中"}\n'
    if [[ ! -x "$root/uv-0.13.9" ]]; then
        tmp=$(mktemp -d "$root/tmp.XXXXXX")
        curl -q -fsSL --retry 3 --proto '=https' https://github.com/astral-sh/uv/releases/download/0.13.9/uv-aarch64-apple-darwin.tar.gz -o "$tmp/uv.tar.gz"
        (cd "$tmp"; echo '5aeca67f2283f75235de40d0bd9c0a5bbc5fce23b6d48b3bf9fa1b2db08382ca  uv.tar.gz' | shasum -a256 -c - >&2)
        tar xzf "$tmp/uv.tar.gz" -C "$tmp" uv-aarch64-apple-darwin/uv
        mv "$tmp/uv-aarch64-apple-darwin/uv" "$root/uv-0.13.9"
        rm -f "$tmp/uv.tar.gz"
        rmdir "$tmp/uv-aarch64-apple-darwin" "$tmp"
    fi
    "$root/uv-0.13.9" --no-config venv --managed-python --python 3.12.16 --allow-existing "$envdir" >&2
    "$root/uv-0.13.9" --no-config pip install --only-binary :all: --require-hashes --python "$envdir/bin/python" -r requirements.txt >&2
    touch "$envdir/.ready"
fi
manifest="$PWD/model.sha256"
if [[ ! -f "$model/.ready" ]] || ! cmp -s "$manifest" "$model/.ready" || [[ ! -f "$model/encoder.mlpackage/Data/com.apple.CoreML/weights/weight.bin" ]]; then
    printf '{"setup":"認識モデルを準備中（約680 MB）"}\n'
    mkdir -p "$model/encoder.mlpackage/Data/com.apple.CoreML/weights"
    (cd "$model"
     while read -r digest file; do
        if ! echo "$digest  $file" | shasum -a256 -c - >/dev/null 2>&1; then
            curl -q -fsSL --retry 3 --proto '=https' "https://huggingface.co/third-intelligence/Haas-ja-v1.5-CoreML/resolve/d94a9ea278fe0b23d2e4fcc3c4d5e11d547ee061/Haas-ja-v1.5-int8/$file" -o "$file.part" </dev/null
            echo "$digest  $file.part" | shasum -a256 -c - >&2
            mv "$file.part" "$file"
        fi
     done < "$manifest"
     cp "$manifest" .ready)
fi
exec "$envdir/bin/python" -IB worker.py "$model" "$HOME/.config/koe/terms.json"
