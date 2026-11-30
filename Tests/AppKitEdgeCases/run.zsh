#!/bin/zsh
# Run from a logged-in macOS desktop with Xcode and Python 3.
set -euo pipefail
test_dir="${0:A:h}"
repo="${test_dir:h:h}"
scratch_test_dir=$(mktemp -d "${TMPDIR:-/tmp}/scratch-edge-tests.XXXXXX")
trap 'rm -rf -- "$scratch_test_dir"' EXIT

# Instrument a copy of the app so the shipped target has no test hooks.
mkdir -p "$scratch_test_dir/source"
git -C "$repo" archive HEAD | tar -x -C "$scratch_test_dir/source"
cp "$repo"/Scratch/*.swift "$scratch_test_dir/source/Scratch/"
cp "$repo"/ScratchData/Sources/ScratchData/*.swift "$scratch_test_dir/source/ScratchData/Sources/ScratchData/"
cat "$test_dir/WindowProbe.swift" "$test_dir/WindowStateProbe.swift" >> "$scratch_test_dir/source/Scratch/NoteWindowController.swift"
python3 - "$scratch_test_dir/source/Scratch" <<'PY'
from pathlib import Path
import sys

root = Path(sys.argv[1])

def replace_once(text, old, new):
    if text.count(old) != 1:
        raise RuntimeError(f"Could not locate test hook: {old}")
    return text.replace(old, new)

editor = root / "TaskTextField.swift"
source = replace_once(editor.read_text(), "        let editor = TaskEditor()", """        let editor = TaskEditor()
        if label == "Add task…" { EdgeEditorProbe.footer = editor }""")
editor.write_text(source + "\n@MainActor enum EdgeEditorProbe { static weak var footer: NSTextView? }\n")

note_view = root / "NoteView.swift"
source = replace_once(note_view.read_text(), "                    header\n", """                    header
                        .onGeometryChange(for: CGRect.self) {
                            $0.frame(in: .named(TaskDrag.coordinateSpace))
                        } action: { EdgeWindowGeometry.header = $0 }
""")
note_view.write_text(source)

app = root / "ScratchApp.swift"
source = replace_once(app.read_text(), "            tasks = try NoteTasks(store: TaskStore.openDefault())", """            guard let path = ProcessInfo.processInfo.environment["SCRATCH_EDGE_DATABASE"] else {
                throw CocoaError(.fileNoSuchFile)
            }
            tasks = try NoteTasks(store: TaskStore(path: path))""")
source = replace_once(source, "        note.showInitialWindow()", """        note.showInitialWindow()
        Task { @MainActor in await note.runEdgeAudit() }""")
app.write_text(source)
PY

package_args=()
if [[ -d "$repo/DerivedData/SourcePackages" ]]; then
    package_args=(-clonedSourcePackagesDirPath "$repo/DerivedData/SourcePackages")
fi
xcodebuild -project "$scratch_test_dir/source/Scratch.xcodeproj" -scheme Scratch \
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
app = root / "build/Build/Products/Release/Scratch.app"
home = root / "home"
home.mkdir()
subprocess.run(["plutil", "-replace", "CFBundleIdentifier", "-string",
                "com.ssafwann.scratch.edge-tests", app / "Contents/Info.plist"], check=True)
subprocess.run(["codesign", "--force", "--sign", "-", "--timestamp=none", app], check=True)
output = root / "probe.stdout"
errors = root / "probe.stderr"
output.touch()
errors.touch()
try:
    # Launch as a foreground application so AppKit can really transfer key status.
    subprocess.run(["open", "-W", "-n", "-a", app, "--stdout", output, "--stderr", errors,
                    "--env", f"CFFIXED_USER_HOME={home}",
                    "--env", f"SCRATCH_EDGE_DATABASE={root / 'fixture.sqlite'}"],
                   timeout=30, check=True)
except subprocess.TimeoutExpired:
    # open waits for the application, so a timeout must also stop the fixture.
    executable = str(app / "Contents/MacOS/Scratch")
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
for prefix, expected in [("EDGE", 8), ("WINDOW", 13)]:
    lines = [line for line in stdout.splitlines() if line.startswith(prefix + " ")]
    passed = sum(line.startswith(prefix + " PASS ") for line in lines)
    if len(lines) != expected or passed != expected:
        raise SystemExit(f"{prefix}: expected {expected} passing checks, got {passed} of {len(lines)}")
PY
