#!/usr/bin/env bash
set -euo pipefail

source_dir="$(cd "$(dirname "$0")" && pwd)"
output_dir="$source_dir/../dist/macOS"
if [[ $# -ne 0 ]]; then
    if [[ $# -ne 2 || ${1:-} != --output-dir || -z ${2:-} ]]; then
        printf 'Usage: %s [--output-dir DIR]\n' "$0" >&2
        exit 2
    fi
    output_dir="$2"
fi

swift build --package-path "$source_dir" -c release
binary_dir="$(swift build --package-path "$source_dir" -c release --show-bin-path)"
plutil -lint "$source_dir/Info.plist"
icon_file="$(plutil -extract CFBundleIconFile raw "$source_dir/Info.plist")"
mkdir -p -- "$output_dir"
output_dir="$(cd -- "$output_dir" && pwd -P)"
app="$output_dir/Craft SigmaTab.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
install -m 755 "$binary_dir/CraftSigmaTab" "$app/Contents/MacOS/CraftSigmaTab"
install -m 755 "$binary_dir/CraftSigmaTabMCP" "$app/Contents/MacOS/CraftSigmaTabMCP"
install -m 644 "$source_dir/Info.plist" "$app/Contents/Info.plist"
install -m 644 "$source_dir/Resources/$icon_file" "$app/Contents/Resources/$icon_file"
install -m 644 "$source_dir/../LICENSE" "$app/Contents/Resources/LICENSE.txt"
install -m 644 "$source_dir/.build/checkouts/ZIPFoundation/LICENSE" "$app/Contents/Resources/ZIPFoundation-LICENSE.txt"
if [[ -d "$binary_dir/ZIPFoundation_ZIPFoundation.bundle" ]]; then
    ditto "$binary_dir/ZIPFoundation_ZIPFoundation.bundle" "$app/Contents/Resources/ZIPFoundation_ZIPFoundation.bundle"
fi
touch "$app"
codesign --force --sign - "$app/Contents/MacOS/CraftSigmaTabMCP"
codesign --force --sign - "$app"
codesign --verify --strict "$app/Contents/MacOS/CraftSigmaTabMCP"
codesign --verify --strict "$app"
printf '%s\n' "$app"
