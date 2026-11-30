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
cat "$test_dir/WindowProbe.swift" >> "$scratch_test_dir/source/Scratch/NoteWindowController.swift"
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
import subprocess
import sys

root = Path(sys.argv[1]).resolve()
app = root / "build/Build/Products/Release/Scratch.app"
home = root / "home"
home.mkdir()
subprocess.run(["plutil", "-replace", "CFBundleIdentifier", "-string",
                "com.ssafwann.scratch.edge-tests", app / "Contents/Info.plist"], check=True)
subprocess.run(["codesign", "--force", "--sign", "-", "--timestamp=none", app], check=True)
run = subprocess.run([app / "Contents/MacOS/Scratch"], env=dict(
    os.environ, CFFIXED_USER_HOME=str(home), SCRATCH_EDGE_DATABASE=str(root / "fixture.sqlite")),
    timeout=30, text=True, stdout=subprocess.PIPE, check=True)
print(run.stdout, end="")
lines = [line for line in run.stdout.splitlines() if line.startswith("EDGE ")]
if len(lines) != 6 or any(line.startswith("EDGE FAIL") for line in lines):
    raise SystemExit(1)
PY
