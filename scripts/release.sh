#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
case "${1:---dry-run}" in
  --dry-run) publish=false ;;
  --publish) publish=true ;;
  *) echo "Usage: scripts/release.sh [--dry-run|--publish]" >&2; exit 2 ;;
esac
repo=Mkamono/koe
commit=$(git rev-parse HEAD)
if $publish; then
  [[ $(git branch --show-current) == main && -z $(git status --porcelain) ]] || {
    echo "Publish from a clean main checkout" >&2; exit 1; }
  gh auth status --hostname github.com >/dev/null
fi
if [[ -z ${PYTHON:-} ]]; then
  runtime="$HOME/Library/Application Support/Koe/env-$(shasum -a 256 Resources/requirements.txt | cut -c1-16)/bin/python"
  if [[ -x .venv/bin/python ]]; then export PYTHON="$PWD/.venv/bin/python"
  elif [[ -x $runtime ]]; then export PYTHON="$runtime"; fi
fi
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
echo "Building $commit"
git archive "$commit" | tar -x -C "$tmp"
version=$(plutil -extract CFBundleShortVersionString raw "$tmp/Resources/Info.plist")
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
tag="v$version"
file="Koe-$version-arm64.zip"
(
  cd "$tmp"
  scripts/test.sh
  scripts/build-app.sh
  ditto -c -k --keepParent dist/Koe.app "$file"
  shasum -a 256 "$file" > "$file.sha256"
  ditto -x -k "$file" unpacked
  codesign --verify --strict unpacked/Koe.app
  lipo unpacked/Koe.app/Contents/MacOS/Koe -verify_arch arm64
  [[ $(plutil -extract CFBundleShortVersionString raw unpacked/Koe.app/Contents/Info.plist) == "$version" ]]
  cat "$file.sha256"
)
if ! $publish; then echo "Dry run complete. Nothing published."; exit 0; fi
remote="https://github.com/$repo.git"
[[ $(git ls-remote "$remote" refs/heads/main | cut -f1) == "$commit" ]] || {
  echo "Remote main must match $commit" >&2; exit 1; }
git tag "$tag" "$commit"
git push "$remote" "refs/tags/$tag"
gh release create "$tag" "$tmp/$file" "$tmp/$file.sha256" --repo "$repo" --verify-tag --title "Koe $tag" --generate-notes
gh release download "$tag" --repo "$repo" --dir "$tmp/download" --pattern "$file*"
cd "$tmp/download"
cmp "$file.sha256" "../$file.sha256"
shasum -a 256 -c "$file.sha256"
cat "$file.sha256"
