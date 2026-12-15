#!/bin/bash
# Package only a signed, stapled Xcode export. Never modify the original app.
set -euo pipefail

if [[ $# != 1 || ! -d "$1/Contents" ]]; then
    echo "Usage: Tools/package-release.sh /path/to/LatexOCR.app" >&2
    exit 2
fi

source_app="$1"
version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$source_app/Contents/Info.plist")"
identifier="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$source_app/Contents/Info.plist")"
[[ "$identifier" == org.latexocr.LatexOCR && "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
work="$(mktemp -d "${TMPDIR:-/tmp}/latexocr-release.XXXXXXXX")"
trap 'rm -rf -- "$work"' EXIT
name="LatexOCR-$version-macOS-arm64.zip"
out="$(cd "$(dirname "$0")/.." && pwd)/dist"

# Verify the archive after an actual round trip through the macOS ZIP tools.
/usr/bin/ditto -c -k --keepParent "$source_app" "$work/$name"
/usr/bin/ditto -x -k "$work/$name" "$work/extracted"
app="$work/extracted/LatexOCR.app"
/usr/bin/codesign --verify --deep --strict --verbose=2 "$app"
/usr/bin/codesign -d --verbose=4 "$app" 2>&1 | grep '^Authority=Developer ID Application:'
/usr/bin/xcrun stapler validate "$app"
/usr/sbin/spctl --assess --type execute --verbose=2 "$app"
/usr/bin/lipo -verify_arch arm64 "$app/Contents/MacOS/LatexOCR"

mkdir -p "$out"
cp "$work/$name" "$out/$name"
(cd "$out" && shasum -a 256 "$name" | tee "$name.sha256")
echo "Verified $out/$name"
