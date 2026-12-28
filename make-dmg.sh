#!/bin/sh
set -eu
app=$1
image=$2
codesign --verify --deep --strict --all-architectures "$app"
volume="$(mktemp -d "$(dirname "$image")/volume.XXXXXX")"
trap 'rm -rf "$volume"' EXIT
ditto "$app" "$volume/$(basename "$app")"
if [ "${3:-}" = --community ]; then
    cp COMMUNITY.txt "$volume/安装说明.txt"
fi
ln -s /Applications "$volume/Applications"
hdiutil create -quiet -fs HFS+ -format UDZO -volname 'Voice Key · 拖到应用程序' \
    -srcfolder "$volume" "$image"
