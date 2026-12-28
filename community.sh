#!/bin/sh
# Explicit non-notarized channel. No account, signing key, network or publication.
set -eu
cd "$(dirname "$0")"
dest=${VOICE_KEY_OUTPUT_DIR:-"$PWD/.build/community"}
mkdir -p "$dest"
dest=$(cd "$dest" && pwd -P)
work=$(mktemp -d "${TMPDIR:-/tmp}/voice-key-community.XXXXXX")
trap 'rm -rf "$work"' EXIT
src="$work/source"
mkdir -p "$src/Devices" "$work/artifacts"

# Build the exact sources in the archive. Never bundle the entire private repository.
for file in LICENSE Devices/*.swift App.swift Control.swift \
    Model.swift Installation.swift ControlTest.swift \
    Info.plist AppIcon.icns COMMUNITY.txt \
    assemble.sh make-dmg.sh verify-dmg.sh \
    install-community.sh test-community-install.sh community.sh; do
    cp "$file" "$src/$file"
done
cd "$src"
version=$(plutil -extract CFBundleShortVersionString raw Info.plist)
build=$(plutil -extract CFBundleVersion raw Info.plist)
name="VoiceKey-Community-$version-$build"
zip -X -q -r "$work/artifacts/$name-source.zip" Devices *.swift *.sh Info.plist AppIcon.icns COMMUNITY.txt LICENSE
swiftc -swift-version 5 Control.swift Devices/*.swift \
    ControlTest.swift -o "$work/control-test"
"$work/control-test"
./assemble.sh "$work"
app="$work/Voice Key Community.app"
mv "$work/Voice Key GameBrick.app" "$app"
plutil -replace CFBundleName -string 'Voice Key Community' "$app/Contents/Info.plist"
plutil -replace CFBundleIdentifier -string local.voicekey.gamebrick.community "$app/Contents/Info.plist"
codesign --force --sign - --options runtime --timestamp=none "$app"
image="$work/artifacts/$name-universal.dmg"
./make-dmg.sh "$app" "$image" --community
./verify-dmg.sh "$image" --community
cd "$work/artifacts"
digest=$(shasum -a 256 < "$image")
sed -e "s/^image_name=''$/image_name='$(basename "$image")'/" \
    -e "s/^image_sha256=''$/image_sha256='${digest%% *}'/" \
    "$src/install-community.sh" > install-community.sh
chmod +x install-community.sh
shasum -a 256 ./*.dmg ./*.zip ./install-community.sh > SHA256SUMS
shasum -a 256 -c SHA256SUMS
"$src/test-community-install.sh" "$work/artifacts/install-community.sh"
output=$(mktemp -d "$dest/$name.XXXXXX")
cp ./*.dmg ./*.zip install-community.sh SHA256SUMS "$output/"
printf '社区版（未公证，未发布）：%s\n' "$output"
