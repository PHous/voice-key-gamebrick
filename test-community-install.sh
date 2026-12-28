#!/bin/sh
# Exercise the generated installer in a disposable user directory. Never launch the app.
set -eu
installer=$1
work=$(mktemp -d "${TMPDIR:-/tmp}/voice-key-test.XXXXXX")
trap 'rm -rf "$work"' EXIT
export HOME="$work/test user"
apps="$HOME/Applications"
target="$apps/Voice Key Community.app"
mkdir -p "$apps/Voice Key GameBrick.app"
echo keep > "$apps/Voice Key GameBrick.app/marker"
expect_failure() {
    expected=$1
    shift
    if "$@" > "$work/error.log" 2>&1; then
        echo '预期拒绝安装，但脚本返回成功' >&2
        exit 1
    else
        code=$?
    fi
    [ "$code" = "$expected" ] || { cat "$work/error.log" >&2; exit 1; }
}
out=$("$installer" --user)
echo "$out" | grep -qx 'status=installed'
[ -x "$target/Contents/MacOS/VoiceKeyGameBrick" ]
inode=$(stat -f %i "$target")
out=$("$installer" --user)
echo "$out" | grep -qx 'status=already_installed'
[ "$inode" = "$(stat -f %i "$target")" ]
mv "$target" "$work/original.app"
ln -s "$work/original.app" "$target"
expect_failure 3 "$installer" --user
[ -L "$target" ]
mv "$target" "$work/alias"
echo keep > "$target"
expect_failure 3 "$installer" --user
[ "$(cat "$target")" = keep ]
[ "$(cat "$apps/Voice Key GameBrick.app/marker")" = keep ]
# A file with the expected name but different contents must fail before mounting.
mkdir "$work/bad"
cp "$installer" "$work/bad/install-community.sh"
set -- "$(dirname "$installer")"/*.dmg
[ "$#" = 1 ] && [ -f "$1" ] || exit 1
copy="$work/bad/$(basename "$1")"
echo corrupt > "$copy"
expect_failure 2 "$work/bad/install-community.sh" --user
grep -q 'SHA-256' "$work/error.log"
# Exercise propagation only. A synthetic attribute cannot validate Gatekeeper's UI.
cp "$1" "$copy"
xattr -w com.apple.quarantine "0081;$(printf '%x' "$(date +%s)");VoiceKeyTest;$(uuidgen)" "$copy"
HOME="$work/download" "$work/bad/install-community.sh" --user > "$work/download.log"
xattr -p com.apple.quarantine "$work/download/Applications/Voice Key Community.app" >/dev/null
echo 'Agent 安装、重复执行、旧版保护、路径冲突、错误镜像和隔离标记检查通过'
