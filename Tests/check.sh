#!/bin/zsh
set -eu
cd "$(dirname "$0")/.."
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
swiftc Sources/Models/{NamingTemplate,AssetItem}.swift Sources/Services/{ChineseLabelService,RelatedFileService,RenameService,TemplateEngine}.swift Tests/main.swift -o "$tmp/preview"
"$tmp/preview"
