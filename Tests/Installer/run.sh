#!/bin/sh
set -eu

repo=$(cd "$(dirname "$0")/../.." && pwd)
archive_dir=$(cd "$1" && pwd)
test_dir=$(mktemp -d)
test_dir=$(cd "$test_dir" && pwd -P)
trap 'rm -rf "$test_dir"' EXIT

export SCRATCH_INSTALL_DIR="$test_dir/Applications with spaces"
export TEST_DOWNLOADS="$test_dir/downloads"
export TEST_OPEN_LOG="$test_dir/opened"
mkdir "$test_dir/bin" "$TEST_DOWNLOADS"
cp "$archive_dir/Scratch.zip" "$archive_dir/Scratch.zip.sha256" "$TEST_DOWNLOADS"

# Supply the real archive locally and record the requested launch.
cat > "$test_dir/bin/curl" <<'SH'
#!/bin/sh
set -eu
while [ "$#" -gt 0 ]; do
    case "$1" in
        https://github.com/ssafwann/scratch/releases/latest/download/*) asset=${1##*/} ;;
        -o) shift; output=$1 ;;
    esac
    shift
done
cp "$TEST_DOWNLOADS/$asset" "$output"
SH
cat > "$test_dir/bin/open" <<'SH'
#!/bin/sh
printf '%s\n' "$1" > "$TEST_OPEN_LOG"
SH
cat > "$test_dir/bin/pgrep" <<'SH'
#!/bin/sh
[ "${TEST_SCRATCH_RUNNING:-0}" = 1 ]
SH
cat > "$test_dir/bin/mv" <<'SH'
#!/bin/sh
case "$1" in
    */unpacked/Scratch.app) [ "${TEST_FAIL_SWAP:-0}" != 1 ] || exit 1 ;;
esac
exec /bin/mv "$@"
SH
chmod +x "$test_dir/bin/"*
export PATH="$test_dir/bin:$PATH"

app="$SCRATCH_INSTALL_DIR/Scratch.app"
stage="$SCRATCH_INSTALL_DIR/.scratch-install"
install_scratch() { sh < "$repo/scripts/install.sh"; }
expect_failure() {
    if install_scratch; then
        printf 'Expected the installer to fail\n' >&2
        exit 1
    fi
}

install_scratch
[ "$(cat "$TEST_OPEN_LOG")" = "$app" ]
codesign --verify --deep --strict "$app"
[ ! -e "$stage" ]

touch "$app/old-copy"
printf 'bad-checksum\n' > "$TEST_DOWNLOADS/Scratch.zip.sha256"
expect_failure
[ -f "$app/old-copy" ]
[ ! -e "$stage" ]
cp "$archive_dir/Scratch.zip.sha256" "$TEST_DOWNLOADS"

(export TEST_SCRATCH_RUNNING=1; expect_failure)
[ -f "$app/old-copy" ]
[ ! -e "$stage" ]

(export TEST_FAIL_SWAP=1; expect_failure)
[ -f "$app/old-copy" ]
[ ! -e "$stage" ]

install_scratch
[ ! -e "$app/old-copy" ]
[ ! -e "$stage" ]
codesign --verify --deep --strict "$app"

mv "$app" "$test_dir/saved.app"
ln -s "$test_dir/saved.app" "$app"
expect_failure
[ -L "$app" ]
printf 'Installer checks passed.\n'
