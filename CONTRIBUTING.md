# Contributing to Scratch

## Report a problem

Open a [GitHub issue](https://github.com/ssafwann/scratch/issues/new) with the Scratch version or commit, your macOS version, and whether your Mac uses Apple silicon or Intel. Include the steps to reproduce the problem and what you expected to happen. For window or focus bugs, say whether the note was pinned or collapsed. Use sample task text in screenshots and logs.

## Make a change

Follow the [product specification](SPEC.md) and open an issue before starting a feature that changes the product scope. Fork the repo or work on a branch, keep the pull request focused, and describe how you verified the change. Include before-and-after screenshots for visual changes.

Follow the [source build instructions](README.md#build-from-source) to run Scratch. The macOS workflow uses Xcode 26.2. The app and its standalone storage package pin the same GRDB version in their respective `Package.resolved` files.

## Project layout

| Path | Contents |
| --- | --- |
| [`Scratch/`](Scratch/) | AppKit window and lifecycle code, SwiftUI views, and app assets |
| [`ScratchData/`](ScratchData/) | SQLite storage package and its tests |
| [`Tests/AppKitEdgeCases/`](Tests/AppKitEdgeCases/) | Foreground app fixture for window and keyboard tests |
| [`docs/images/`](docs/images/) | README screenshots and icon |

## Test your change

From the repository root, run the storage tests:

```sh
swift test --package-path ScratchData
```

For changes to window behavior, keyboard shortcuts, or editing, run the AppKit fixture from a logged-in macOS desktop with Xcode and Python 3:

```sh
Tests/AppKitEdgeCases/run.zsh
```

The fixture uses a temporary database and isolated preferences. It needs to become the active app during focus tests. [GitHub Actions](.github/workflows/macos.yml) runs the storage tests, verifies the universal Release build, compiles the fixture, and tests the installer with the packaged app. The foreground checks run locally.

## Release

Download the `Scratch-macOS` artifact from the successful workflow run for the release commit on `main`. It contains `Scratch.zip` and `Scratch.zip.sha256`. Test the extracted app and first launch on a clean Mac. Draft a [GitHub release](https://github.com/ssafwann/scratch/releases) with a tag matching the app version, such as `v1.0.0`, targeting that exact commit. Attach both files, then publish the release when it is ready.
