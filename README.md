<div align="center">
  <img src="docs/images/scratch-icon.png" width="96" height="96" alt="">
  <h1>Scratch</h1>
  <p><strong>A floating to-do list for your Mac.</strong></p>
  <a href="https://github.com/ssafwann/scratch/actions/workflows/macos.yml"><img src="https://github.com/ssafwann/scratch/actions/workflows/macos.yml/badge.svg?branch=main" alt="macOS build and test status"></a>
</div>

Scratch keeps your checklist on your desktop. Click the note to reveal its controls, add tasks, or switch lists. Click away and the note shows just your list title, tasks, and remaining count. Your lists are stored locally on your Mac.

| Focused | Unfocused |
| :---: | :---: |
| <img src="docs/images/scratch-focused.png" width="280" alt="Focused blue Scratch note showing six tab dots, a toolbar, a checklist with subtasks, and the Add task field"> | <img src="docs/images/scratch-unfocused.png" width="280" alt="The same Scratch note with the toolbar and Add task field hidden and a remaining count beside the title"> |

## Features

- **One floating window, six lists.** Switch between blue, green, purple, pink, yellow, and orange notes. Scratch starts pinned above other windows and remembers your window position, size, and pin setting.
- **Quick task capture.** Add tasks in the footer and keep typing after each one. Add a subtask from the footer or from the inline field that appears when you edit a task.
- **Checklists with structure.** Add one level of subtasks, write multiline tasks, and use inline Markdown for bold, italics, code, strikethrough, and links. Checking a parent checks its subtasks.
- **Organize and undo.** Drag tasks to reorder them, hide or clear completed items, and undo up to 50 content changes per list while Scratch is running.
- **Light and dark.** Follow your Mac’s appearance or switch it from the toolbar. Collapse the window to a title and a count when you only need a quick glance.

## Install

Scratch runs on **macOS 14 (Sonoma) or later** on **Apple silicon and Intel**. The options below are available once the first release appears on [GitHub Releases](https://github.com/ssafwann/scratch/releases).

```sh
curl -fsSL https://raw.githubusercontent.com/ssafwann/scratch/main/scripts/install.sh | sh
```

The [installer](scripts/install.sh) downloads and verifies the release, puts Scratch in Applications, and opens it. To update, quit Scratch and run the same command again. Your lists stay where they are.

For a manual install, download **Scratch.zip** from the [latest release](https://github.com/ssafwann/scratch/releases/latest), unzip it, and drag **Scratch.app** to Applications. Scratch is distributed without notarization. If macOS blocks the first launch, see [Apple’s instructions for opening a trusted app](https://support.apple.com/en-us/102445).

To have Scratch open automatically, enable **Scratch → Launch at Login**. It restores your window without taking keyboard focus.

## Using Scratch

- **Switch lists** by clicking a tab dot or pressing **⌘1–6**. Hover over a dot to preview its title. Click the current title to rename it.
- **Edit a task** by clicking its text. Hover over the row to reveal the delete button. Drag the task text to reorder it. Dragging a parent moves its subtasks with it.
- **Manage completed tasks** from the checklist menu. Hide completed items, move them to the bottom, or clear them with the wand button.
- **Collapse** with the toolbar chevron. Double-click an empty part of the header to collapse or expand the note.

## Keyboard shortcuts

| Shortcut | Where | Action |
| --- | --- | --- |
| **Tab** | Focused note with no active control | Focus Add task |
| **Tab** | Editing the title | Save the title and focus Add task |
| **Return** | Text field | Save an edit or add a task. The footer keeps focus for the next task. |
| **Shift+Return** | Task text | Insert a line break |
| **Tab / Shift+Tab** | Add task footer | Switch between adding subtasks under the last parent and adding regular tasks |
| **Tab / Shift+Tab** | Editing an existing task | Indent under the preceding parent or promote a subtask |
| **Esc** | Text field | Leave the field and keep the draft. The footer returns to regular task mode. |
| **⌘Z / ⌘⇧Z** | Focused note | Undo or redo typing in the active field, or a committed change when no editor is active |
| **⌘1–6** | Scratch | Switch lists |
| **⌘W** | Scratch | Close Scratch |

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
