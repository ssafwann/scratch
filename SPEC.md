# Scratch product specification

## Principles

- An unfocused note should look like a physical sticky note. A focused note shows tabs, a toolbar, and contextual controls.
- Keep the feature set small. Ask before adding features, settings, or dependencies outside this specification.

## Window and navigation

- One AppKit `NSPanel` owns the frame, window level, Spaces behavior, and key state. SwiftUI renders the contents.
- Remember the window position and size. Pin the note above other windows by default.
- Six lists exist from first launch, all named Untitled. Their colors are blue, green, purple, pink, yellow, and orange in that order. Click the title to rename the list. Cmd+1–6 switches lists.
- Left-align the title. Show the uncompleted count at the right when unfocused.
- When focused, show the toolbar above the title row and right-align the tab dots on the title row. Hovering over a dot previews that list's name in the title.
- Animate the toolbar and task input outward on focus and inward on blur over 180 ms. Keep the title and task viewport anchored during the animation.
- The toolbar has pin, close, light/dark, completed filter, clear completed, and collapse controls. Pin and close stay visible in the toolbar. Cmd+W closes the app.
- The completed filter menu offers Hide completed and Move completed to bottom. Show the wand-sparkles clear control only when the list has completed tasks.
- Collapse to a row with the list name and uncompleted count. The toolbar chevron collapses the note. Double-click an empty part of the header to collapse or expand it.

## Tasks

- The focused footer has an “Add task…” input, a circular plus button, the note background, and a subtle top separator. The plus focuses the input or adds the current draft.
- Tasks have square checkboxes. Completed tasks use strikethrough. Click task text to edit. Shift+Enter inserts a newline.
- Support inline Markdown in tasks for **bold**, *italic*, `code`, ~~strikethrough~~, and [links](https://example.com). Bold marks an important task.
- In a focused note, hovering over a task reveals a filled X on the right. Reserve its space to prevent layout shifts. Deletion is immediate and can be undone during the session.
- Allow one level of subtasks. Show an inline “Add subtask” row while editing a task, with a filled plus and no hover background. In the footer, Tab switches to adding subtasks under the last parent task, and Shift+Tab returns to adding regular tasks.
- Checking or unchecking a parent sets all its subtasks to the same completion state. A parent with subtasks is checked when all of them are checked. Deleting a parent removes all its subtasks, including when clear completed deletes that parent.
- Drag to reorder tasks with their subtasks or move a subtask to another parent. Drop onto a list's tab dot to move the task to that list.
- Undo and redo cover up to 50 content actions per note during the session. A grouped action is restored in one step. Focused text editors use native typing undo. A cross-note drag transfer clears task history for its source and destination so note-level undo stays scoped to one note.
- Use a 4-point note-tinted scrollbar thumb with a transparent track. Show it while scrolling or hovering. Hide contextual controls when the note loses focus.

## Implementation

- Swift and SwiftUI, macOS 14+, universal binary.
- SQLite via GRDB. Store tasks in a flat table with `position` and `indentLevel`.
- Use AppKit for keyboard shortcuts and `SMAppService` for launch at login.
- Use Lucide and custom SVGs as template images in the asset catalog.
- Keep v1 to to-dos, with no images, sync, or auto-update.
