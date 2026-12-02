#!/bin/sh
set -eu

fail() {
    printf 'Scratch: %s\n' "$*" >&2
    exit 1
}

bundle_id() {
    /usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$1/Contents/Info.plist" 2>/dev/null
}

cleanup() {
    if [ -e "$stage/previous.app" ] && [ ! -e "$app" ]; then
        mv "$stage/previous.app" "$app" ||
            fail "Couldn't restore the previous app. It is at $stage/previous.app."
    fi
    rm -rf "$stage"
}

main() {
    [ "$(uname -s)" = Darwin ] || fail "Scratch runs on macOS."
    macos_version=$(sw_vers -productVersion)
    [ "${macos_version%%.*}" -ge 14 ] || fail "Scratch requires macOS 14 or later."
    if pgrep -x Scratch >/dev/null; then
        fail "Quit Scratch, then run this installer again."
    fi

    install_dir=/Applications
    if [ ! -w "$install_dir" ]; then
        install_dir="$HOME/Applications"
    fi
    install_dir=${SCRATCH_INSTALL_DIR:-$install_dir}
    mkdir -p "$install_dir"
    install_dir=$(cd "$install_dir" && pwd -P)
    app="$install_dir/Scratch.app"
    if [ -e "$app" ] || [ -L "$app" ]; then
        [ ! -L "$app" ] && [ "$(bundle_id "$app")" = com.ssafwann.scratch ] ||
            fail "Can't replace the existing item at $app."
    fi

    # Stage on the destination volume so swapping the bundle uses renames.
    stage="$install_dir/.scratch-install"
    mkdir -m 700 "$stage" || fail "An installation is already staged at $stage."
    trap cleanup EXIT
    trap 'exit 1' HUP INT TERM

    release_url=https://github.com/ssafwann/scratch/releases/latest/download
    printf 'Downloading Scratch…\n'
    curl -fsSL --proto '=https' --proto-redir '=https' "$release_url/Scratch.zip" -o "$stage/Scratch.zip" ||
        fail "Couldn't download the latest Scratch release."
    curl -fsSL --proto '=https' --proto-redir '=https' "$release_url/Scratch.zip.sha256" -o "$stage/Scratch.zip.sha256" ||
        fail "Couldn't download the release checksum."
    expected=$(awk 'NR == 1 {print $1; exit}' "$stage/Scratch.zip.sha256")
    actual=$(shasum -a 256 "$stage/Scratch.zip")
    [ "$expected" = "${actual%% *}" ] || fail "The download didn't match its checksum."
    ditto -x -k "$stage/Scratch.zip" "$stage/unpacked"
    incoming="$stage/unpacked/Scratch.app"
    [ ! -L "$incoming" ] && [ "$(bundle_id "$incoming")" = com.ssafwann.scratch ] ||
        fail "The download didn't contain Scratch.app."
    codesign --verify --deep --strict "$incoming" || fail "Scratch.app failed its signature check."

    if pgrep -x Scratch >/dev/null; then
        fail "Quit Scratch, then run this installer again."
    fi
    if [ -d "$app" ]; then
        mv "$app" "$stage/previous.app"
    fi
    mv "$incoming" "$app"
    printf 'Installed Scratch at %s\n' "$app"
    open "$app"
}

# Keep the entry point last so an incomplete download cannot run the installer.
main "$@"
