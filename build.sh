#!/bin/sh
set -eu
cd "$(dirname "$0")"
mkdir -p .build
build_dir="$(mktemp -d .build/gamebrick.XXXXXX)"
trap 'rm -rf "$build_dir"' EXIT
app="$build_dir/Voice Key GameBrick.app"
./assemble.sh "$build_dir"
codesign --force --sign - --timestamp=none "$app"
codesign --verify --strict --all-architectures "$app"
out=".build/Voice Key GameBrick.app"
if [ -d "$out" ]; then
    mv "$out" "$build_dir/previous.app"
fi
mv "$app" "$out" || {
    if [ -d "$build_dir/previous.app" ]; then mv "$build_dir/previous.app" "$out"; fi
    exit 1
}
echo "$out"
