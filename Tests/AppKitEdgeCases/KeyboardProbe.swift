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
        func sendKey(_ code: UInt16, _ characters: String) {
            guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                               windowNumber: panel.windowNumber, context: nil, characters: characters,
                                               charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)
            else { return }
            panel.sendEvent(event)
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
        taskEditor.nextKeyView = next
        sendKey(48, "\t")
        result("Tab from a task follows the key view loop without changing its text",
               next.currentEditor() != nil && next.currentEditor() === panel.firstResponder && edgeNote.draft(for: taskKey) == "Unfinished edit")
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
        result("Tab from a subtask follows the key view loop without changing its text",
               next.currentEditor() != nil && next.currentEditor() === panel.firstResponder
               && edgeNote.draft(for: subtaskKey) == "Unfinished subtask")
        panel.makeFirstResponder(subtask)
        sendKey(53, "\u{1b}")
        result("Escape leaves subtask editing with the draft intact",
               panel.firstResponder !== subtask && edgeNote.editingTaskID == nil
               && edgeNote.draft(for: subtaskKey) == "Unfinished subtask")
        selectList(at: 1)
    }
}

private final class KeyboardProbeButton: NSButton {
    override var acceptsFirstResponder: Bool { true }
}
