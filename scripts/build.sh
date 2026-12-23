#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
root="$(pwd -P)"
dev="$root/dist/GIFMaster Dev.app"
dev_id=com.gifmaster.app.dev
registry=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister

fail() {
    echo "$*" >&2
    exit 1
}

validate_dev() {
    [[ ! -L "$dev" && "$(plutil -extract CFBundleIdentifier raw "$dev/Contents/Info.plist")" == "$dev_id" ]] ||
        fail "無法確認開發版身分，請檢查 $dev"
}

check_apps() {
    local installed=/Applications/GIFMaster.app
    local current_dev=""
    [[ -d "$installed" ]] || installed=""
    if [[ -e "$dev" || -L "$dev" ]]; then
        validate_dev
        current_dev="$dev"
    fi
    find "$root/dist" "$root/.build" -iname '*.app' -prune ! -path "$dev" -print |
        awk '{ print "額外的 App：" $0; bad=1 } END { exit bad }' >&2
    "$registry" -dump | LC_ALL=C awk -v dev="$current_dev" -v id="$dev_id" -v installed="$installed" '
        /^bundle id:/ { path="" }
        /^path:[[:space:]]+/ {
            sub(/^path:[[:space:]]+/, "")
            sub(/ \(0x[[:xdigit:]]+\)$/, "")
            path=$0
        }
        /^identifier:[[:space:]]+/ {
            if (path ~ /\.app$/) seen=1
            if (path != "" && path == installed && $2 == "com.gifmaster.app") next
            if (path != "" && path == dev && $2 == id) next
            if ($2 ~ /^com\.gifmaster\./ || path ~ /\/GIFMaster([ .-].*)?\.app$/) {
                print "額外的系統註冊：" path " (" $2 ")"
                bad=1
            }
        }
        END {
            if (!seen) { print "無法讀取 Launch Services 註冊清單"; exit 1 }
            exit bad
        }' >&2
    echo "GIFMaster 副本與系統註冊檢查通過"
}

mode="${1:-dev}"
[[ $# -le 1 ]] || fail "不支援自訂輸出路徑。用法：$0 [dev|debug|verify|release|check]"
args=(-c release)
name="GIFMaster Dev"
id="$dev_id"
case "$mode" in
    dev) ;;
    debug) args=(-c debug) ;;
    verify) name="GIFMaster Verify"; id=com.gifmaster.app.verify ;;
    release) name=GIFMaster; args+=(--arch arm64 --arch x86_64) ;;
    check) ;;
    *) fail "用法：$0 [dev|debug|verify|release|check]" ;;
esac

[[ ! -L dist && ! -L .build ]] || fail "請使用專案內的 dist 與 .build 目錄"
mkdir -p dist .build
if [[ "$mode" == check ]]; then
    check_apps
    exit 0
fi

work="$root/.build/gifmaster-packaging"
mkdir "$work" || fail "已有打包程序或暫存資料，請檢查 $work"
app="$work/$name.app"
child=""

cleanup() {
    local status=$?
    trap - EXIT INT TERM HUP
    if [[ -n "$child" ]]; then
        if [[ "$status" != 0 ]]; then
            kill -TERM "$child" 2>/dev/null || true
            wait "$child" 2>/dev/null || true
        fi
        "$registry" -u "$app" || status=1
    fi
    if [[ -d "$work/previous" && ! -e "$dev" ]]; then
        mv "$work/previous" "$dev"
    fi
    rm -rf "$work"
    if [[ "$status" == 0 ]]; then
        check_apps
    fi
    exit "$status"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP

swift build "${args[@]}"
binary_dir="$(swift build "${args[@]}" --show-bin-path)"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$binary_dir/GIFMaster" "$app/Contents/MacOS/GIFMaster"
plist="$app/Contents/Info.plist"
cp Resources/Info.plist "$plist"
if [[ "$mode" != release ]]; then
    plutil -replace CFBundleIdentifier -string "$id" "$plist"
    plutil -replace CFBundleName -string "$name" "$plist"
    plutil -replace CFBundleDisplayName -string "$name" "$plist"
    plutil -replace CFBundleDocumentTypes.0.LSHandlerRank -string Alternate "$plist"
fi
cp Resources/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
for localization in Resources/*.lproj; do
    target="$app/Contents/Resources/$(basename "$localization")"
    ditto "$localization" "$target"
    if [[ "$mode" != release ]]; then
        plutil -convert binary1 "$target/InfoPlist.strings"
        plutil -replace CFBundleDisplayName -string "$name" "$target/InfoPlist.strings"
    fi
done
codesign --force --sign - "$app"
codesign --verify --strict "$app"

case "$mode" in
    dev|debug)
        if [[ -e "$dev" || -L "$dev" ]]; then
            validate_dev
            mv "$dev" "$work/previous"
        fi
        mv "$app" "$dev"
        echo "$dev"
        ;;
    verify)
        "$app/Contents/MacOS/GIFMaster" &
        child=$!
        wait "$child"
        ;;
    release)
        archs="$(lipo -archs "$app/Contents/MacOS/GIFMaster")"
        [[ "$archs" == "arm64 x86_64" || "$archs" == "x86_64 arm64" ]] ||
            fail "Universal 架構不符：$archs"
        archive=GIFMaster-macOS.zip
        ditto -c -k --keepParent "$app" "$work/$archive"
        unzip -tq "$work/$archive"
        mv -f "$work/$archive" "dist/$archive"
        echo "$root/dist/$archive"
        ;;
esac
