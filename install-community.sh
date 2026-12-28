#!/bin/sh
# Use a trusted copy of this script. community.sh pins these two values for each DMG.
set -eu
PATH=/usr/bin:/bin:/usr/sbin:/sbin
export PATH
image_name=''
image_sha256=''
fail() { printf '%s\n' "$2" >&2; exit "$1"; }

dest=/Applications
if [ "${1:-}" = --user ]; then
    dest="${HOME:?}/Applications"
    shift
fi
if [ "$#" -eq 0 ] && [ -n "$image_name" ]; then
    image="$(dirname "$0")/$image_name"
elif [ "$#" -eq 2 ] && [ -z "$image_name" ]; then
    image=$1
    image_sha256=$2
else
    fail 2 '用法：随包脚本 [--user]，或仓库脚本 [--user] <DMG 路径> <可信的 SHA-256>'
fi
case "$image" in /*) ;; *) image="$PWD/$image" ;; esac
[ "$(uname -s)" = Darwin ] || fail 2 '仅支持 macOS'
[ "$(sw_vers -productVersion | cut -d. -f1)" -ge 14 ] || fail 2 '需要 macOS 14 或更新版本'
[ -f "$image" ] && [ ! -L "$image" ] || fail 2 '找不到社区版 DMG 或路径为符号链接'
[ ! -L "$dest" ] || fail 3 '应用程序目录为符号链接，已停止'
app='Voice Key Community.app'
target="$dest/$app"
work=$(mktemp -d "${TMPDIR:-/tmp}/voice-key-install.XXXXXX")
mountpoint=''
stage=''
cleanup() {
    result=0
    if [ -n "$mountpoint" ]; then
        hdiutil detach -quiet "$mountpoint" || { echo "请手动推出 $mountpoint" >&2; result=1; }
    fi
    if [ -n "$stage" ]; then rm -rf "$stage"; fi
    if [ "$result" = 0 ]; then rm -rf "$work"; fi
    return "$result"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

# A private copy prevents a file swap after verification and leaves existing mounts alone.
ditto --qtn "$image" "$work/install.dmg"
if xattr -p com.apple.quarantine "$image" >/dev/null 2>&1; then
    xattr -p com.apple.quarantine "$work/install.dmg" >/dev/null ||
        fail 2 '未能保留下载隔离标记，已停止'
fi
actual=$(shasum -a 256 < "$work/install.dmg")
[ "${actual%% *}" = "$image_sha256" ] || fail 2 'SHA-256 不匹配，已停止'
hdiutil attach -readonly -nobrowse -noautoopen -plist "$work/install.dmg" > "$work/mount.plist"
i=0
while plutil -extract "system-entities.$i" xml1 -o - "$work/mount.plist" >/dev/null 2>&1; do
    if mountpoint=$(plutil -extract "system-entities.$i.mount-point" raw "$work/mount.plist" 2>/dev/null); then
        break
    fi
    mountpoint=''
    i=$((i + 1))
done
[ -n "$mountpoint" ] || fail 2 '镜像没有可用的挂载点'
source_app="$mountpoint/$app"
verify() {
    [ -d "$1" ] && [ ! -L "$1" ] &&
        [ "$(plutil -extract CFBundleIdentifier raw "$1/Contents/Info.plist")" = local.voicekey.gamebrick.community ] &&
        [ -x "$1/Contents/MacOS/VoiceKeyGameBrick" ] &&
        codesign --verify --deep --strict --all-architectures "$1"
}
verify "$source_app" || fail 2 '社区版应用标识或签名校验失败'
if [ -e "$target" ] || [ -L "$target" ]; then
    verify "$target" && diff -qr "$source_app" "$target" >/dev/null ||
        fail 3 '目标已存在且内容不同，已保留原件。更新请用访达确认替换。'
    status=already_installed
else
    mkdir -p "$dest"
    [ -w "$dest" ] || fail 3 '没有写入权限，可用 --user 安装到个人应用程序目录'
    stage=$(mktemp -d "$dest/.voice-key.XXXXXX")
    ditto --qtn "$source_app" "$stage/$app"
    # A command-line copy from a downloaded disk image must retain its quarantine.
    if quarantine=$(xattr -px com.apple.quarantine "$work/install.dmg" 2>/dev/null); then
        xattr -px com.apple.quarantine "$stage/$app" >/dev/null 2>&1 ||
            xattr -wx com.apple.quarantine "$quarantine" "$stage/$app"
    fi
    verify "$stage/$app" || fail 2 '安装副本校验失败'
    # Pass the parent directory, so a concurrent install cannot nest one app inside another.
    mv -n "$stage/$app" "$dest/"
    [ ! -e "$stage/$app" ] || fail 3 '安装位置已被占用'
    status=installed
fi
trap - EXIT
cleanup
printf 'status=%s\npath=%s\n' "$status" "$target"
