#!/bin/zsh
set -euo pipefail

root=${0:A:h:h}
configuration=${1:-debug}
identity=${CABY_SIGN_IDENTITY:--}
sdk=()
if [[ -n ${CABY_SWIFT_SDK:-} ]]; then
    sdk=(--sdk "$CABY_SWIFT_SDK")
elif [[ $(xcode-select -p) == /Library/Developer/CommandLineTools && -d /Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk ]]; then
    sdk=(--sdk /Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk)
fi
swift build --package-path "$root/App" -c "$configuration" "${sdk[@]}" --product Caby
binary_dir=$(swift build --package-path "$root/App" -c "$configuration" "${sdk[@]}" --show-bin-path)
app="$root/build/Caby.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources/zh-Hans.lproj"
cp "$binary_dir/Caby" "$app/Contents/MacOS/Caby"
cp "$root/Resources/Info.plist.template" "$app/Contents/Info.plist"
ditto "$root/Resources/Licenses" "$app/Contents/Resources/Licenses"
for bundle in "$binary_dir"/*.bundle(N); do
    ditto "$bundle" "$app/Contents/Resources/${bundle:t}"
done
icon_work=$(mktemp -d)
trap 'rm -f "$icon_work/Caby.png" "$icon_work/Caby.iconset"/*.png(N); rmdir "$icon_work/Caby.iconset" "$icon_work"' EXIT
mkdir "$icon_work/Caby.iconset"
swift "$root/Scripts/generate_icon.swift" "$icon_work/Caby.png"
for size in 16 32 128 256 512; do
    sips -z "$size" "$size" "$icon_work/Caby.png" --out "$icon_work/Caby.iconset/icon_${size}x${size}.png" >/dev/null
    sips -z "$((size * 2))" "$((size * 2))" "$icon_work/Caby.png" --out "$icon_work/Caby.iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$icon_work/Caby.iconset" -o "$app/Contents/Resources/Caby.icns"
codesign --force --sign "$identity" "$app"
print -r -- "$app"
