<div align="center">
  <img src="docs/images/scratch-icon.png" width="96" height="96" alt="">
  <h1>Scratch</h1>
  <p><strong>A floating to-do list for your Mac.</strong><br>It looks like a sticky note until you click it.</p>
  <a href="https://github.com/ssafwann/scratch/actions/workflows/macos.yml"><img src="https://github.com/ssafwann/scratch/actions/workflows/macos.yml/badge.svg?branch=main" alt="macOS build and test status"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B-lightgrey" alt="macOS 14 or later">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-blue" alt="MIT license"></a>
</div>

Scratch keeps your checklist on your desktop, pinned above other windows by default. Unfocused, it shows your list title, your tasks, and how many are left. Click it and the controls appear. Click away and they hide again. Your lists are stored locally on your Mac.

| Focused | Unfocused |
| :---: | :---: |
| <img src="docs/images/scratch-focused.png" width="280" alt="Focused blue Scratch note showing six tab dots, a toolbar, a checklist with subtasks, and the Add task field"> | <img src="docs/images/scratch-unfocused.png" width="280" alt="The same Scratch note with the toolbar and Add task field hidden and a remaining count beside the title"> |

## What makes Scratch different

- **It looks like a sticky note.** Tabs, the toolbar, and contextual controls appear when the note is focused.
- **Six lists in one window.** Every list has a tab dot. Switch with **⌘1 to ⌘6**, or hover over a dot to preview its title.
- **Move tasks between lists.** Drag a task onto another list's tab dot.
- **Capture without the mouse.** The Add task field keeps focus after each task. Tab switches to adding subtasks under the last parent, and Shift+Tab switches back.
- **Small by design.** Scratch focuses on local to-do lists. Updates are manual.

## Features

- **Six colored lists.** Blue, green, purple, pink, yellow, and orange. Scratch remembers your window position, size, and pin setting.
- **Subtasks.** One level deep. Add them from the footer or from the inline field that appears when you edit a task. Checking a parent checks its subtasks.
- **Inline Markdown.** Use bold, italics, code, strikethrough, and links in tasks. Tasks can span multiple lines.
- **Drag to reorder.** Dragging a parent moves its subtasks with it. Drag a subtask to another parent, or press Shift+Tab while editing it to move it to the top level.
- **Completed tasks.** Hide them, move them to the bottom, or clear them.
- **Undo and redo.** Each list keeps up to 50 content changes while Scratch is running.
- **Collapse.** Shrink the note to the list name and a count.
- **Light and dark.** Follow your Mac's appearance or switch it from the toolbar.

## Install

Scratch runs on **macOS 14 (Sonoma) or later** on **Apple silicon and Intel**. Install from Terminal or get the app from the [latest release](https://github.com/ssafwann/scratch/releases/latest).

```sh
curl -fsSL https://raw.githubusercontent.com/ssafwann/scratch/main/scripts/install.sh | sh
```

The [installer](scripts/install.sh) downloads and verifies the release, installs Scratch in `/Applications` or `~/Applications`, and opens it. To update, quit Scratch and run the same command again. Your lists stay where they are.

To install manually, [download Scratch.zip](https://github.com/ssafwann/scratch/releases/latest/download/Scratch.zip), unzip it, and drag **Scratch.app** to Applications.

### First launch

Scratch is distributed without notarization. If macOS says it can't verify Scratch when you first open it, proceed only if you trust the download:

1. Go to **System Settings → Privacy & Security**.
2. Scroll down to **Security** and choose **Open Anyway**.
3. Confirm when macOS asks you to open Scratch.

Once approved, Scratch opens normally. See [Apple's instructions for opening a trusted app](https://support.apple.com/en-us/102445) for details.

### Launch at login

To have Scratch open automatically, enable **Scratch → Launch at Login**. It restores your window without taking keyboard focus.

## Using Scratch

- **Switch lists** by clicking a tab dot or pressing **⌘1 to ⌘6**. Click the current title to rename it.
- **Edit a task** by clicking its text. Hover over the row in a focused note to reveal the delete button.
- **Reorder or move tasks** by dragging the task text. Drop a task onto a tab dot to move it to that list. A move between lists clears task undo and redo history for both lists.
- **Manage completed tasks** from the checklist menu. Hide completed items, move them to the bottom, or clear them with the wand button.
- **Collapse** with the toolbar chevron. Double-click an empty part of the header to collapse or expand the note.

## Keyboard shortcuts

| Shortcut | Where | Action |
| --- | --- | --- |
| **⌘1 to ⌘6** | Scratch | Switch lists |
| **⌘W** | Scratch | Close Scratch |
| **⌘Z / ⌘⇧Z** | Focused note | Undo or redo typing in the active field, or a committed change when no editor is active |
| **Tab** | Focused note with no active control | Focus Add task |
| **Tab** | Editing the title | Save the title and focus Add task |
| **Return** | Text field | Save an edit or add a task. The footer keeps focus for the next task. |
| **Shift+Return** | Task or subtask input | Insert a line break |
| **Tab / Shift+Tab** | Add task footer | Switch between adding subtasks under the last parent and adding regular tasks |
| **Tab / Shift+Tab** | Editing an existing task | Indent under the preceding parent or promote a subtask |
| **Esc** | Text field | Leave the field and keep the draft. The footer returns to regular task mode. |

## Contributing

Scratch uses SwiftUI in an AppKit `NSPanel` and stores tasks in SQLite via GRDB. The [contributing guide](CONTRIBUTING.md) covers bug reports, the project layout, and local tests. See the [product specification](SPEC.md) for the scope of the app.

### Build from source

```sh
git clone https://github.com/ssafwann/scratch.git
cd scratch
open Scratch.xcodeproj
```

Select the **Scratch** scheme in Xcode and press **⌘R**. GitHub Actions uses Xcode 26.2 to build and test the project.

## License

Scratch is available under the [MIT License](LICENSE). See the bundled notices for [Lucide](Scratch/Lucide-LICENSE.txt) and [GRDB](Scratch/GRDB-LICENSE.txt).
