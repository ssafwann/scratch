import Foundation
import ScratchData

extension NoteWindowController {
    func runHistoryAudit() {
        func result(_ name: String, _ ok: Bool) { print("HISTORY \(ok ? "PASS" : "FAIL") \(name)") }
        let suite = "ScratchHistoryProbe.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else { return }
        defer { defaults.removePersistentDomain(forName: suite) }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        defer { try? FileManager.default.removeItem(at: directory) }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            let path = directory.appendingPathComponent("Scratch.sqlite").path
            let store = try TaskStore(path: path)
            let note = try NoteTasks(store: store, defaults: defaults)
            func add(_ text: String, under parent: NoteTask? = nil) throws -> NoteTask {
                let key = parent.map { DraftKey(.newSubtask, $0.id) } ?? DraftKey(.newTask, note.list.id)
                let before = Set(note.taskIDs)
                note.saveDraft(text, for: key)
                guard note.submitDraft(key), let task = note.tasks.first(where: { !before.contains($0.id) })
                else { throw TaskStoreError.invalidChecklist }
                return task
            }
            func undo() -> Bool { note.applyHistory(redo: false) }
            func redo() -> Bool { note.applyHistory(redo: true) }
            func roundTrip(_ before: [NoteTask]) -> Bool {
                let after = note.tasks
                return undo() && note.tasks == before && redo() && note.tasks == after
            }
            let parent = try add("**Parent**")
            result("Task creation restores the original record on redo", roundTrip([]))
            let beforeChild = note.tasks
            let first = try add("First\n`child`", under: parent)
            let second = try add("*Second*", under: parent)
            let withChildren = note.tasks
            result("Repeated undo and redo of subtask creation preserve sibling order",
                   undo() && undo() && note.tasks == beforeChild && redo() && redo() && note.tasks == withChildren)

            var before = note.tasks
            note.toggle(parent)
            let checked = note.tasks.allSatisfy(\.isCompleted) && roundTrip(before)
            before = note.tasks
            note.toggle(first)
            let unchecked = note.tasks.filter(\.isCompleted).map(\.id) == [second.id] && roundTrip(before)
            result("Checking a parent and unchecking a child restore every related completion state", checked && unchecked)

            before = note.tasks
            note.delete(second)
            let childDeleted = !note.taskIDs.contains(second.id) && roundTrip(before)
            guard undo() else { throw TaskStoreError.invalidChecklist }
            note.delete(parent)
            result("Undo and redo restore a deleted child or entire parent block with original IDs",
                   childDeleted && note.tasks.isEmpty && roundTrip(before))
            guard undo() else { throw TaskStoreError.invalidChecklist }

            let tail = try add("Tail")
            let completed = try add("Completed tail")
            note.toggle(completed)
            before = note.tasks
            note.clearCompleted()
            result("Clear completed restores separated records and their exact positions as one action",
                   note.taskIDs == [parent.id, first.id, tail.id] && roundTrip(before))
            guard undo() else { throw TaskStoreError.invalidChecklist }
            before = note.tasks
            note.moveTask(parent.id, to: TaskDropPosition(listID: note.list.id))
            result("Reordering moves and restores the entire parent group", note.taskIDs.suffix(3) == [parent.id, first.id, second.id]
                   && roundTrip(before))

            before = note.tasks
            note.beginEditing(parent)
            let parentKey = DraftKey(.taskEdit, parent.id)
            note.saveDraft("Intermediate", for: parentKey)
            note.saveDraft("**Edited parent**", for: parentKey)
            let parentEdited = note.finishEditing() && roundTrip(before)
            before = note.tasks
            note.beginEditing(first)
            note.saveDraft("`Edited child`", for: DraftKey(.taskEdit, first.id))
            result("Committed task and subtask Markdown edits are one history entry each",
                   parentEdited && note.finishEditing() && roundTrip(before))

            let oldName = note.list.name
            note.beginRenaming()
            note.saveDraft("Renamed", for: DraftKey(.listTitle, note.list.id))
            result("Rename history restores and reapplies the note title",
                   note.finishRenaming() && undo() && note.list.name == oldName && redo() && note.list.name == "Renamed")

            note.beginEditing(first)
            let firstKey = DraftKey(.taskEdit, first.id)
            note.saveDraft("Leaving this note commits an active editor", for: firstKey)
            let originalListID = note.list.id
            let footerKey = DraftKey(.newTask, originalListID)
            note.saveDraft("Unsubmitted footer", for: footerKey)
            var independent = true
            for index in 1..<6 {
                note.selectList(at: index)
                independent = independent && note.historyActionName(redo: false) == nil
                _ = try add("Note \(index)")
            }
            for index in 1..<6 {
                note.selectList(at: index)
                independent = independent && note.tasks.map(\.text) == ["Note \(index)"]
                    && undo() && note.tasks.isEmpty && redo()
            }
            note.selectList(at: 0)
            result("All six notes retain independent histories, committed editors and unfinished drafts across switches",
                   independent && note.draft(for: footerKey) == "Unsubmitted footer"
                   && note.historyActionName(redo: false) == "Edit Subtask"
                   && undo() && note.tasks.first(where: { $0.id == first.id })?.text == "`Edited child`")
            note.setCompletedOption(.hide, enabled: true)
            let preferenceKeptRedo = note.historyActionName(redo: true) == "Edit Subtask"
            note.beginEditing(first)
            let unchangedKeptRedo = note.finishEditing() && note.historyActionName(redo: true) == "Edit Subtask"
            note.toggle(parent)
            result("A new content action clears redo; preferences, drafts and unchanged edits preserve it",
                   preferenceKeptRedo && unchangedKeptRedo && note.completedOption(.hide)
                   && note.historyActionName(redo: true) == nil)

            note.selectList(at: 5)
            guard let target = note.tasks.first else { return }
            for _ in 0..<55 { note.toggle(target) }
            var undoCount = 0
            while undo() { undoCount += 1 }
            var redoCount = 0
            while redo() { redoCount += 1 }
            result("Rapid changes retain exactly 50 undoable and redoable operations",
                   undoCount == 50 && redoCount == 50 && note.taskIDs == [target.id])

            let lastTitle = note.historyActionName(redo: false)
            before = note.tasks
            let rejectedMove = !note.moveTask(target.id, to: TaskDropPosition(listID: note.list.id, parentID: target.id))
            try store.editTask(target.id, text: "Conflicting external edit")
            let rejectedUndo = !undo()
            let persistedEdit = try store.tasks(in: note.list.id).first?.text
            result("Failed operations do not consume history or overwrite changed content",
                   rejectedMove && rejectedUndo && note.tasks == before && note.historyActionName(redo: false) == lastTitle
                   && persistedEdit == "Conflicting external edit")
            try store.editTask(target.id, text: target.text)

            let persistedUndo = undo()
            let reopenedUndo = try TaskStore(path: path).tasks(in: note.list.id)
            let matchedUndo = reopenedUndo == note.tasks
            let persistedRedo = redo()
            let reopened = try NoteTasks(store: TaskStore(path: path), defaults: defaults)
            result("Undo and redo persist content; a new app model starts with empty history",
                   persistedUndo && matchedUndo && persistedRedo && reopened.tasks == note.tasks
                   && reopened.historyActionName(redo: false) == nil)

            note.beginRenaming()
            note.saveDraft("Transfer source", for: DraftKey(.listTitle, note.list.id))
            let named = note.finishRenaming()
            let transferred = note.moveTask(target.id, to: TaskDropPosition(listID: note.lists[1].id))
            let sourceSafe = note.tasks.isEmpty && note.historyActionName(redo: false) == "Rename Note"
            note.selectList(at: 1)
            let targetSafe = note.taskIDs.contains(target.id) && note.historyActionName(redo: false) == nil
            note.selectList(at: 2)
            result("Cross-note transfer discards affected task history while retaining rename and third-note history",
                   named && transferred && sourceSafe && targetSafe && note.historyActionName(redo: false) == "Create Task")
        } catch {
            result("History fixture completed: \(error)", false)
        }
    }
}
