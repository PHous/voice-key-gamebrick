#!/bin/sh
set -eu
cd "$(dirname "$0")"
mkdir -p .build
build_dir="$(mktemp -d .build/gamebrick.XXXXXX)"
trap 'rm -rf "$build_dir"' EXIT
app="$build_dir/Voice Key GameBrick.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
for arch in arm64 x86_64; do
    swiftc -swift-version 5 -O -target "${arch}-apple-macos14.0" \
        Control.swift Model.swift App.swift \
        -o "$build_dir/$arch"
done
lipo -create "$build_dir/arm64" "$build_dir/x86_64" -output "$app/Contents/MacOS/VoiceKeyGameBrick"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>VoiceKeyGameBrick</string>
<key>CFBundleIdentifier</key><string>local.voicekey.gamebrick.oss</string>
<key>CFBundleName</key><string>Voice Key GameBrick</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.4.11</string>
<key>CFBundleVersion</key><string>20</string>
<key>LSMultipleInstancesProhibited</key><true/>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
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
