#!/usr/bin/env bash
set -euo pipefail
unset CDPATH

source_dir="$(cd "$(dirname "$0")" && pwd)"
output_dir="$source_dir/../dist/macOS"
if [[ $# -ne 0 ]]; then
    if [[ $# -ne 2 || ${1:-} != --output-dir || -z ${2:-} ]]; then
        printf 'Usage: %s [--output-dir DIR]\n' "$0" >&2
        exit 2
    fi
    output_dir="$2"
fi

app="$output_dir/Craft SigmaTab.app"
if [[ -e "$app" || -L "$app" ]]; then
    printf 'Refusing to replace existing bundle or symlink: %s\n' "$app" >&2
    exit 1
fi

swift build --package-path "$source_dir" -c release
binary_dir="$(swift build --package-path "$source_dir" -c release --show-bin-path)"
plutil -lint "$source_dir/Info.plist"
icon_file="$(plutil -extract CFBundleIconFile raw "$source_dir/Info.plist")"
mkdir -p -- "$output_dir"
output_dir="$(cd -- "$output_dir" && pwd -P)"
destination="$output_dir/Craft SigmaTab.app"

staging_dir=""
cleanup() {
    if [[ -n "$staging_dir" && -d "$staging_dir" && ! -L "$staging_dir" ]]; then
        rm -rf -- "$staging_dir"
    fi
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP

staging_dir="$(mktemp -d "$output_dir/.craft-sigmatab-build.XXXXXX")"
app="$staging_dir/Craft SigmaTab.app"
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

python3 -I - "$app" "$destination" <<'PY'
import ctypes
import errno
import os
import sys

RENAME_EXCL = 0x4
source = os.fsencode(sys.argv[1])
target = os.fsencode(sys.argv[2])
rename = ctypes.CDLL(None, use_errno=True).renamex_np
rename.argtypes = (ctypes.c_char_p, ctypes.c_char_p, ctypes.c_uint)
rename.restype = ctypes.c_int
if rename(source, target, RENAME_EXCL) != 0:
    error = ctypes.get_errno()
    if error in (errno.EEXIST, errno.ENOTEMPTY):
        print(f"Refusing to replace existing bundle or symlink: {os.fsdecode(target)}", file=sys.stderr)
    else:
        print(f"Failed to publish {os.fsdecode(target)}: {os.strerror(error)}", file=sys.stderr)
    sys.exit(1)
PY

printf '%s\n' "$destination"
