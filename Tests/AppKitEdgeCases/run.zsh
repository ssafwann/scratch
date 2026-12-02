#!/bin/zsh
# Run from a logged-in macOS desktop with Xcode and Python 3.
set -euo pipefail
test_dir="${0:A:h}"
repo="${test_dir:h:h}"
scratch_test_dir=$(mktemp -d "${TMPDIR:-/tmp}/scratch-edge-tests.XXXXXX")
trap 'rm -rf -- "$scratch_test_dir"' EXIT

package_args=()
if [[ -d "$repo/DerivedData/SourcePackages" ]]; then
    package_args=(-clonedSourcePackagesDirPath "$repo/DerivedData/SourcePackages")
fi
xcodebuild -project "$repo/Scratch.xcodeproj" -scheme ScratchAppKitTests \
    -configuration Release -destination "platform=macOS,arch=$(uname -m)" \
    -derivedDataPath "$scratch_test_dir/build" "${package_args[@]}" \
    -onlyUsePackageVersionsFromResolvedFile -quiet build

python3 - "$scratch_test_dir" <<'PY'
import os
from pathlib import Path
import signal
import subprocess
import sys

root = Path(sys.argv[1]).resolve()
app = root / "build/Build/Products/Release/ScratchAppKitTests.app"
home = root / "home"
home.mkdir()
def run_probe(name, launch_only):
    output = root / f"{name}.stdout"
    errors = root / f"{name}.stderr"
    output.touch()
    errors.touch()
    try:
        # Launch as a foreground application so AppKit can really transfer key status.
        subprocess.run(["open", "-W", "-n", "-a", app, "--stdout", output, "--stderr", errors,
                        "--env", f"CFFIXED_USER_HOME={home}",
                        "--env", f"SCRATCH_EDGE_DATABASE={root / (name + '.sqlite')}",
                        "--env", f"SCRATCH_EDGE_LAUNCH_ONLY={int(launch_only)}"],
                       timeout=30, check=True)
    except subprocess.TimeoutExpired:
        # open waits for the application, so a timeout must also stop the fixture.
        executable = str(app / "Contents/MacOS/ScratchAppKitTests")
        processes = subprocess.check_output(["ps", "-ax", "-o", "pid=", "-o", "command="], text=True)
        for process in processes.splitlines():
            parts = process.strip().split(maxsplit=1)
            if len(parts) != 2:
                continue
            pid, command = parts
            if command == executable or command.startswith(executable + " "):
                try:
                    os.kill(int(pid), signal.SIGKILL)
                except ProcessLookupError:
                    pass
        raise
    finally:
        print(errors.read_text(), end="", file=sys.stderr)
        stdout = output.read_text()
        print(stdout, end="")
    return stdout

# Run startup checks in a fresh process, separate from the focus and drag probes.
stdout = run_probe("window", False) + run_probe("launch", True)
for prefix, expected in [("LAUNCH", 5), ("EDGE", 8), ("KEYBOARD", 35), ("HISTORY", 14), ("WINDOW", 16)]:
    lines = [line for line in stdout.splitlines() if line.startswith(prefix + " ")]
    passed = sum(line.startswith(prefix + " PASS ") for line in lines)
    if len(lines) != expected or passed != expected:
        raise SystemExit(f"{prefix}: expected {expected} passing checks, got {passed} of {len(lines)}")
PY
