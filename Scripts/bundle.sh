#!/bin/zsh
set -euo pipefail

root=${0:A:h:h}
configuration=${1:-debug}
if [[ -n ${CABY_SIGN_IDENTITY:-} ]]; then
    identity=$CABY_SIGN_IDENTITY
elif security find-identity -v -p codesigning 2>/dev/null | grep -Fq '"Caby Local Dev"'; then
    identity="Caby Local Dev"
else
    identity="-"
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
output="$root/build/Caby.app"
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
rm -rf -- "$output"
mv "$app" "$output"
print -r -- "$output"
