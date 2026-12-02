#!/bin/zsh
set -euo pipefail

root=${0:A:h:h}
configuration=debug
output="$root/build/Caby.app"
for argument in "$@"; do
    case "$argument" in
        debug|release) configuration=$argument ;;
        --install) output=/Applications/Caby.app ;;
        *) print -u2 -- "用法：$0 [debug|release] [--install]"; exit 2 ;;
    esac
done

if [[ -n ${CABY_SIGN_IDENTITY:-} ]]; then
    identity=$CABY_SIGN_IDENTITY
elif security find-identity -v -p codesigning 2>/dev/null | grep -F '"Caby Local Dev"' >/dev/null; then
    identity="Caby Local Dev"
else
    identity="-"
fi
if [[ "$identity" == "-" ]]; then
    print -u2 -- "本次使用 ad-hoc 签名。重建后，macOS 可能要求重新授权。"
fi
sdk=()
if [[ -n ${CABY_SWIFT_SDK:-} ]]; then
    sdk=(--sdk "$CABY_SWIFT_SDK")
elif [[ $(xcode-select -p) == /Library/Developer/CommandLineTools && -d /Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk ]]; then
    sdk=(--sdk /Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk)
fi
# Swift Build 的 Bundle.module 会查找应用的 Contents/Resources。
build_args=(--package-path "$root/App" --build-system swiftbuild -c "$configuration" "${sdk[@]}")
swift build "${build_args[@]}" --product Caby
binary_dir=$(swift build "${build_args[@]}" --show-bin-path)
mkdir -p "${output:h}"
work=$(mktemp -d "${output:h}/.caby.XXXXXX")
trap 'rm -rf -- "$work"' EXIT
app="$work/Caby.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources/zh-Hans.lproj"
cp "$binary_dir/Caby" "$app/Contents/MacOS/Caby"
cp "$root/Resources/Info.plist.template" "$app/Contents/Info.plist"
ditto "$root/Resources/Licenses" "$app/Contents/Resources/Licenses"
for bundle in Caby_CabyApp Caby_CabyCore KeyboardShortcuts_KeyboardShortcuts; do
    ditto "$binary_dir/$bundle.bundle" "$app/Contents/Resources/$bundle.bundle"
done
swift "$root/Scripts/generate_icon.swift" "$app/Contents/Resources/Caby.icns"
codesign --force --sign "$identity" "$app"
codesign --verify --strict "$app"

if [[ "$output" == /Applications/Caby.app ]]; then
    bundle_id=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Contents/Info.plist")
    osascript -l JavaScript - "$bundle_id" <<'JXA'
ObjC.import('AppKit')
function run([bundleID]) {
    const running = () => $.NSRunningApplication.runningApplicationsWithBundleIdentifier(bundleID)
    const apps = running()
    for (let i = 0; i < apps.count; i++) apps.objectAtIndex(i).terminate

    const deadline = Date.now() + 5000
    while (running().count > 0 && Date.now() < deadline) {
        $.NSRunLoop.currentRunLoop.runUntilDate($.NSDate.dateWithTimeIntervalSinceNow(0.1))
    }
    if (running().count > 0) throw new Error('请先从菜单栏退出所有 Caby 实例，再重新安装。')
}
JXA
fi

if [[ -e "$output" || -L "$output" ]]; then
    mv -- "$output" "$work/previous.app"
fi
if ! mv -- "$app" "$output"; then
    if [[ -e "$work/previous.app" || -L "$work/previous.app" ]]; then
        if ! mv -- "$work/previous.app" "$output"; then
            trap - EXIT
            print -u2 -- "旧应用包保留在 $work/previous.app"
        fi
    fi
    exit 1
fi
print -r -- "$output"
