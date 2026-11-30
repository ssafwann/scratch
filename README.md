# Scratch

Scratch is an open-source macOS sticky-note to-do app in development. When the note loses focus, it shows the list name and tasks. When it gains focus, it reveals the controls for editing and organizing the list.

Scratch targets macOS 14 and later on Apple silicon and Intel. See the [product specification](SPEC.md) for the intended behavior and development milestones.

## Run from source

Open `Scratch.xcodeproj` in Xcode, select the Scratch scheme, and press Cmd+R.

Enable or disable login startup from **Scratch → Launch at Login**.

Run the data-layer tests with `swift test --package-path ScratchData`. From a logged-in macOS desktop with Xcode and Python 3, run `Tests/AppKitEdgeCases/run.zsh` to exercise tab submissions and window interactions against a temporary database. The window checks cover frame ordering, title anchor geometry, interrupted transitions, multiline footer resizing, key-window handoffs, and drag cleanup. They observe AppKit frames and SwiftUI layout geometry. Cross-display pointer behaviour and composited frames require desktop verification.

## License

Scratch is licensed under the [MIT License](LICENSE). See the bundled license notices for [Lucide](Scratch/Lucide-LICENSE.txt) and [GRDB](Scratch/GRDB-LICENSE.txt).
