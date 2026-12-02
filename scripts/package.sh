#!/bin/sh
set -eu

if [ "$#" -ne 2 ]; then
    printf 'Usage: %s <Scratch.app> <output-directory>\n' "$0" >&2
    exit 1
fi

app=$1
output=$2
[ "${app##*/}" = Scratch.app ] || { printf 'Expected a Scratch.app bundle\n' >&2; exit 1; }
/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$app/Contents/Info.plist"
lipo "$app/Contents/MacOS/Scratch" -verify_arch arm64 x86_64
codesign --verify --deep --strict "$app"

mkdir -p "$output"
ditto -c -k --keepParent "$app" "$output/Scratch.zip"
(cd "$output" && shasum -a 256 Scratch.zip > Scratch.zip.sha256)
