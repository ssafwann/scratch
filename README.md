# Scratch

Scratch is an open-source macOS sticky-note to-do app in development. When the note loses focus, it shows the list name and tasks. When it gains focus, it reveals the controls for editing and organizing the list.

Scratch targets macOS 14 and later on Apple silicon and Intel. See the [product specification](SPEC.md) for the intended behavior and development milestones.

## Run from source

Open `Scratch.xcodeproj` in Xcode, select the Scratch scheme, and press Cmd+R.

Enable or disable login startup from **Scratch → Launch at Login**. At login, Scratch restores the note without taking keyboard focus.

## Tests

- Run the storage suite with `swift test --package-path ScratchData`.
- Run `Tests/AppKitEdgeCases/run.zsh` from a logged-in macOS desktop with Xcode and Python 3. It builds the `ScratchAppKitTests` scheme and launches a foreground app with a temporary database and isolated preferences. The checks cover launch activation, draft submission, frame ordering, title anchoring, interrupted transitions, footer geometry, native key-window handoffs, drag cleanup, Reduce Motion, and window restoration.

The AppKit fixture compiles the app's window and view sources with test-only access to transition state and measurements. It has a separate entry point and bundle identifier. The runner launches it through LaunchServices so the focus tests can exercise actual key-window changes. Cross-display pointer behaviour and composited frames require physical desktop verification.

GitHub Actions runs the storage suite, checks the universal Release app, and builds the AppKit fixture. Run the foreground checks locally on a desktop where the fixture can become active.

## License

Scratch is licensed under the [MIT License](LICENSE). See the bundled license notices for [Lucide](Scratch/Lucide-LICENSE.txt) and [GRDB](Scratch/GRDB-LICENSE.txt).
