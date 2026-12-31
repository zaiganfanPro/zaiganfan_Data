#!/bin/zsh
# 从 packages 合并通用版安装包。传入 --check 可跳过 Finder 展示。
set -eu
cd "$(dirname "$0")"
mkdir -p dist
file="dist/镜序 Studio-macOS-universal.zip"
tmp=$(mktemp dist/restore.XXXXXX)
trap 'rm -f "$tmp"' EXIT
cat packages/macOS.?? > "$tmp"
[[ "$(shasum -a 256 "$tmp" | cut -d' ' -f1)" == "$(cut -d' ' -f1 macOS.sha256)" ]] || { echo "分卷不完整，请重新下载"; exit 1; }
mv "$tmp" "$file"
unzip -tq "$file"
if [[ "${1:-}" != --check ]]; then open -R "$file"; fi
