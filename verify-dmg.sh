#!/bin/sh
# Inspect the actual read-only image. Never open the app or write into /Applications.
set -eu
image=$1
case "${2:-}" in
    ""|--community|--distribution) ;;
    *) echo '未知的镜像验收模式' >&2; exit 2 ;;
esac
hdiutil verify -quiet "$image"
attachment=$(mktemp "${TMPDIR:-/tmp}/voice-key-attach.XXXXXX")
trap 'rm -f "$attachment"' EXIT
hdiutil attach -readonly -nobrowse -noautoopen -plist "$image" > "$attachment"
# Entity order differs between APFS and HFS images. Use the actual mounted volume.
mountpoint=$(python3 - "$attachment" <<'PYTHON'
import plistlib, sys
with open(sys.argv[1], "rb") as stream:
    entities = plistlib.load(stream)["system-entities"]
print(next(item["mount-point"] for item in entities if "mount-point" in item))
PYTHON
)
trap 'rm -f "$attachment"; hdiutil detach "$mountpoint" || exit 1' EXIT
if [ "${2:-}" = --community ]; then
    app="$mountpoint/Voice Key Community.app"
    cmp COMMUNITY.txt "$mountpoint/安装说明.txt"
    python3 - "$app/Contents/Info.plist" <<'PYTHON'
import plistlib, sys
with open("Info.plist", "rb") as f:
    expected = plistlib.load(f)
expected.update(CFBundleName="Voice Key Community", CFBundleIdentifier="local.voicekey.gamebrick.community")
with open(sys.argv[1], "rb") as f:
    if plistlib.load(f) != expected:
        sys.exit("社区版标识或版本不符")
PYTHON
else
    app="$mountpoint/Voice Key GameBrick.app"
    cmp Info.plist "$app/Contents/Info.plist"
fi
[ "$(readlink "$mountpoint/Applications")" = /Applications ]
[ ! -L "$app" ] && [ -d "$app" ] || exit 1
[ -s "$app/Contents/Resources/AppIcon.icns" ]
lipo "$app/Contents/MacOS/VoiceKeyGameBrick" -verify_arch arm64 x86_64
codesign --verify --deep --strict --all-architectures "$app"
if [ "${2:-}" = --distribution ]; then
    codesign --verify --strict "$image"
    xcrun stapler validate "$image"
    xcrun stapler validate "$app"
    spctl --assess --type open --context context:primary-signature --verbose=2 "$image"
    spctl --assess --type execute --verbose=2 "$app"
fi
printf '%s\n' 'DMG 已核对应用、Applications 快捷方式、签名和双架构'
