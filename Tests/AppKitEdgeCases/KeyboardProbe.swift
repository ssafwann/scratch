import AppKit
import ScratchData

extension NoteWindowController {
    func runKeyboardAudit() async {
        guard let panel = window as? NotePanel else { return }
        func result(_ name: String, _ passed: Bool) {
            print("KEYBOARD \(passed ? "PASS" : "FAIL") \(name)")
        }
        func until(_ predicate: () -> Bool) async -> Bool {
            for _ in 0..<50 {
                if predicate() { return true }
                try? await Task.sleep(for: .milliseconds(20))
            }
            return false
        }
        func sendKey(_ code: UInt16, _ characters: String, modifiers: NSEvent.ModifierFlags = []) {
            guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0,
                                               windowNumber: panel.windowNumber, context: nil, characters: characters,
                                               charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)
            else { return }
            if modifiers.contains(.command) {
                NSApp.sendEvent(event)
            } else {
                panel.sendEvent(event)
            }
        }
        func editor(in view: NSView, containing text: String) -> NSTextView? {
            if let editor = view as? NSTextView, editor.string == text { return editor }
            return view.subviews.lazy.compactMap { editor(in: $0, containing: text) }.first
        }

        selectList(at: 2)
        panel.makeKeyAndOrderFront(nil)
        edgeApplyFocusImmediately(true)
        let ready = await until { panel.isKeyWindow && EdgeEditorProbe.footer?.isEditable == true }
        panel.makeFirstResponder(nil)
        sendKey(48, "\t")
        let reachedFooter = await until { panel.firstResponder === EdgeEditorProbe.footer }
        result("Tab from the idle panel focuses Add task", ready && reachedFooter)

        guard let footer = EdgeEditorProbe.footer else { return }
        let draftKey = DraftKey(.newTask, edgeNote.list.id)
        footer.insertText("Keyboard capture", replacementRange: footer.selectedRange())
        sendKey(36, "\r")
        let submitted = await until { footer.string.isEmpty && edgeNote.tasks.count == 1 }
        result("Return creates a task and keeps Add task focused", submitted && panel.firstResponder === footer)

        footer.insertText("Unfinished capture", replacementRange: footer.selectedRange())
        sendKey(53, "\u{1b}")
        let escaped = panel.firstResponder !== footer && edgeNote.draft(for: draftKey) == "Unfinished capture"
        sendKey(48, "\t")
        let resumed = await until { panel.firstResponder === footer }
        result("Escape clears Add task focus and Tab resumes the draft",
               escaped && resumed && footer.string == "Unfinished capture")

        edgeNote.beginRenaming()
        let titleKey = DraftKey(.listTitle, edgeNote.list.id)
        edgeNote.saveDraft("Keyboard list", for: titleKey)
        let reachedTitle = await until { (panel.firstResponder as? NSTextView)?.string == "Keyboard list" }
        sendKey(48, "\t")
        let returnedToFooter = await until { panel.firstResponder === footer }
        result("Tab commits the title and focuses Add task",
               reachedTitle && returnedToFooter && edgeNote.list.name == "Keyboard list" && !edgeNote.isRenaming)

        edgeNote.beginRenaming()
        edgeNote.saveDraft("Unfinished title", for: titleKey)
        let editingTitle = await until { (panel.firstResponder as? NSTextView)?.string == "Unfinished title" }
        sendKey(53, "\u{1b}")
        result("Escape keeps the title draft without renaming the list",
               editingTitle && !edgeNote.isRenaming && edgeNote.list.name == "Keyboard list"
               && edgeNote.draft(for: titleKey) == "Unfinished title")

        guard let task = edgeNote.tasks.first else { return }
        edgeNote.beginEditing(task)
        let taskKey = DraftKey(.taskEdit, task.id)
        edgeNote.saveDraft("Unfinished edit", for: taskKey)
        let reachedTask = await until { (panel.firstResponder as? NSTextView)?.string == "Unfinished edit" }
        guard let taskEditor = panel.firstResponder as? NSTextView, reachedTask,
              let host = panel.contentView else { return }
        let next = NSTextField(string: "Next key view")
        next.frame = CGRect(x: 10, y: 10, width: 110, height: 20)
        host.addSubview(next)
        let recalculatesKeyViewLoop = panel.autorecalculatesKeyViewLoop
        panel.autorecalculatesKeyViewLoop = false
        defer {
            next.removeFromSuperview()
            panel.autorecalculatesKeyViewLoop = recalculatesKeyViewLoop
        }
        let firstTaskOrder = edgeNote.tasks
        sendKey(48, "\t")
        result("Tab on the first task keeps its hierarchy, focus and draft",
               panel.firstResponder === taskEditor && edgeNote.tasks == firstTaskOrder
               && edgeNote.draft(for: taskKey) == "Unfinished edit")
        let control = KeyboardProbeButton(title: "Focused control", target: nil, action: nil)
        host.addSubview(control)
        panel.makeFirstResponder(control)
        let controlFocused = panel.firstResponder === control
        let focusRequest = edgePresentation.footerFocusRequest
        sendKey(48, "\t")
        result("Tab from a focused control leaves quick capture inactive",
               controlFocused && focusRequest == edgePresentation.footerFocusRequest)
        control.removeFromSuperview()
        panel.makeFirstResponder(taskEditor)
        sendKey(53, "\u{1b}")
        result("Escape leaves task editing with the draft intact",
               panel.firstResponder !== taskEditor && edgeNote.editingTaskID == nil
               && edgeNote.draft(for: taskKey) == "Unfinished edit")

        edgeNote.beginEditing(task)
        let subtaskKey = DraftKey(.newSubtask, task.id)
        edgeNote.saveDraft("Unfinished subtask", for: subtaskKey)
        let reachedSubtask = await until { editor(in: host, containing: "Unfinished subtask") != nil }
        guard reachedSubtask, let subtask = editor(in: host, containing: "Unfinished subtask") else { return }
        panel.makeFirstResponder(subtask)
        subtask.nextKeyView = next
        sendKey(48, "\t")
        result("Tab from Add subtask follows the key view loop without changing the draft",
               next.currentEditor() != nil && next.currentEditor() === panel.firstResponder
               && edgeNote.draft(for: subtaskKey) == "Unfinished subtask")
        panel.makeFirstResponder(subtask)
        sendKey(53, "\u{1b}")
        result("Escape leaves subtask editing with the draft intact",
               panel.firstResponder !== subtask && edgeNote.editingTaskID == nil
               && edgeNote.draft(for: subtaskKey) == "Unfinished subtask")

        edgeNote.saveDraft("Task to indent", for: draftKey)
        guard edgeNote.submitDraft(draftKey), let moved = edgeNote.tasks.last else { return }
        edgeNote.toggle(moved)
        edgeNote.beginEditing(moved)
        let movedKey = DraftKey(.taskEdit, moved.id)
        let editedText = "Draft 🧪\nsecond line"
        edgeNote.saveDraft(editedText, for: movedKey)
        let reachedMoved = await until { (panel.firstResponder as? NSTextView)?.string == editedText }
        guard reachedMoved, let movedEditor = panel.firstResponder as? NSTextView else { return }
        let caret = NSRange(location: 8, length: 0)
        movedEditor.setSelectedRange(caret)
        func editorRetained() -> Bool {
            guard let editor = panel.firstResponder as? NSTextView else { return false }
            return editor.string == editedText && editor.selectedRange() == caret
                && edgeNote.editingTaskID == moved.id && edgeNote.draft(for: movedKey) == editedText
        }
        sendKey(48, "\t")
        let indented = await until { edgeNote.tasks.last?.indentLevel == 1 && editorRetained() }
        result("Tab indents under the previous parent and preserves completion, draft and caret",
               indented && edgeNote.tasks.last?.id == moved.id && edgeNote.tasks.last?.isCompleted == true
               && edgeNote.tasks.last?.text == moved.text && edgeNote.subtaskCount(for: task.id) == 1)

        let nested = edgeNote.tasks
        sendKey(48, "\t")
        result("Tab on an existing subtask leaves it alone", edgeNote.tasks == nested && editorRetained())
        sendKey(6, "z", modifiers: .command)
        let undone = await until { edgeNote.tasks.last?.indentLevel == 0 && editorRetained() }
        result("Undo restores the original position and the childless parent's completion",
               undone && edgeNote.tasks.first?.isCompleted == false && edgeNote.tasks.last?.isCompleted == true)
        sendKey(6, "Z", modifiers: [.command, .shift])
        let redone = await until { edgeNote.tasks == nested && editorRetained() }
        result("Redo restores indentation without replacing the draft or caret", redone)

        edgeNote.saveDraft("Remaining sibling", for: subtaskKey)
        guard edgeNote.submitDraft(subtaskKey), let sibling = edgeNote.tasks.last else { return }
        sendKey(48, "\u{19}", modifiers: .shift)
        let promoted = await until { edgeNote.tasks.last?.id == moved.id && editorRetained() }
        result("Shift-Tab promotes after the parent group while keeping siblings in place",
               promoted && edgeNote.tasks.map(\.id) == [task.id, sibling.id, moved.id]
               && edgeNote.tasks.map(\.indentLevel) == [0, 1, 0] && edgeNote.tasks.last?.isCompleted == true)
        sendKey(6, "z", modifiers: .command)
        let nestedAgain = await until { editorRetained() && edgeNote.tasks.map(\.id) == [task.id, moved.id, sibling.id] }
        result("Undo promotion restores the exact sibling slot",
               nestedAgain && edgeNote.tasks.map(\.indentLevel) == [0, 1, 1])

        edgeNote.saveDraft("Parent with children", for: draftKey)
        guard edgeNote.submitDraft(draftKey), let parent = edgeNote.tasks.last else { return }
        let childKey = DraftKey(.newSubtask, parent.id)
        edgeNote.saveDraft("Keeps its parent", for: childKey)
        guard edgeNote.submitDraft(childKey) else { return }
        edgeNote.beginEditing(parent)
        let reachedParent = await until { (panel.firstResponder as? NSTextView)?.string == parent.text }
        let parentOrder = edgeNote.tasks
        sendKey(48, "\t")
        result("Tab leaves a parent with children and its focus in place",
               reachedParent && (panel.firstResponder as? NSTextView)?.string == parent.text
               && edgeNote.tasks == parentOrder && edgeNote.errorMessage == nil)
        selectList(at: 1)
    }
}

private final class KeyboardProbeButton: NSButton {
    override var acceptsFirstResponder: Bool { true }
}
