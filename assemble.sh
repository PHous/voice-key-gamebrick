#!/bin/sh
# Build into a caller-owned, empty staging directory. Signing is caller-specific.
set -eu
build_dir=${1:?staging directory required}
app="$build_dir/Voice Key GameBrick.app"
[ -d "$build_dir" ] && [ ! -e "$app" ] || exit 1
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
for arch in arm64 x86_64; do
    swiftc -swift-version 5 -O -target "${arch}-apple-macos14.0" \
        Control.swift Devices/*.swift Installation.swift Model.swift App.swift \
        -o "$build_dir/$arch"
done
lipo -create "$build_dir/arm64" "$build_dir/x86_64" -output "$app/Contents/MacOS/VoiceKeyGameBrick"
cp Info.plist "$app/Contents/Info.plist"
plutil -lint "$app/Contents/Info.plist"
lipo "$app/Contents/MacOS/VoiceKeyGameBrick" -verify_arch arm64 x86_64
