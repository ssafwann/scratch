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
        sendKey(6, "z", modifiers: .command)
        result("A title editor with no text undo leaves note content and its draft intact",
               reachedTitle && edgeNote.isRenaming && edgeNote.tasks.count == 1
               && edgeNote.draft(for: titleKey) == "Keyboard list" && !panel.historyMenuTitle(redo: false).enabled)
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
        sendKey(6, "z", modifiers: .command)
        result("An inline composer with no text undo leaves note history idle",
               panel.firstResponder === subtask && edgeNote.tasks.count == 1
               && edgeNote.draft(for: subtaskKey) == "Unfinished subtask" && !panel.historyMenuTitle(redo: false).enabled)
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
        result("An active task editor with no text undo does not undo indentation",
               edgeNote.tasks == nested && editorRetained() && !panel.historyMenuTitle(redo: false).enabled)
        edgeNote.applyHistory(redo: false)
        let undone = await until { edgeNote.tasks.last?.indentLevel == 0 && editorRetained() }
        result("Undo restores the original position and the childless parent's completion",
               undone && edgeNote.tasks.first?.isCompleted == false && edgeNote.tasks.last?.isCompleted == true)
        edgeNote.applyHistory(redo: true)
        let redone = await until { edgeNote.tasks == nested && editorRetained() }
        result("Redo restores indentation without replacing the draft or caret", redone)

        edgeNote.saveDraft("Remaining sibling", for: subtaskKey)
        guard edgeNote.submitDraft(subtaskKey), let sibling = edgeNote.tasks.last else { return }
        sendKey(48, "\u{19}", modifiers: .shift)
        let promoted = await until { edgeNote.tasks.last?.id == moved.id && editorRetained() }
        result("Shift-Tab promotes after the parent group while keeping siblings in place",
               promoted && edgeNote.tasks.map(\.id) == [task.id, sibling.id, moved.id]
               && edgeNote.tasks.map(\.indentLevel) == [0, 1, 0] && edgeNote.tasks.last?.isCompleted == true)
        edgeNote.applyHistory(redo: false)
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

        guard let child = edgeNote.visibleGroups.last?.children.first else { return }
        let siblingText = "Sibling from the group composer"
        edgeNote.saveDraft(siblingText, for: childKey)
        let reachedComposer = await until { editor(in: host, containing: siblingText) != nil }
        guard reachedComposer, let composer = editor(in: host, containing: siblingText) else { return }
        edgeNote.beginEditing(child)
        let switchedToChild = await until { (panel.firstResponder as? NSTextView)?.string == child.text }
        let keptComposer = editor(in: host, containing: siblingText) === composer
        let isBelowChild = editor(in: host, containing: child.text).map {
            composer.convert(composer.bounds, to: nil).midY < $0.convert($0.bounds, to: nil).midY
        } ?? false
        result("Switching from parent to child keeps the same composer below the group",
               switchedToChild && keptComposer && isBelowChild && edgeNote.editingGroupID == parent.id)
        panel.makeFirstResponder(composer)
        sendKey(36, "\r")
        let addedSibling = await until { edgeNote.visibleGroups.last?.children.count == 2 }
        result("Return in the child group's composer appends a sibling",
               addedSibling && edgeNote.visibleGroups.last?.children.map(\.text) == [child.text, siblingText]
               && edgeNote.editingTaskID == child.id)

        let drag = TaskDrag()
        drag.viewport = CGRect(x: 0, y: 20, width: 200, height: 200)
        drag.setLayoutOrigin(CGPoint(x: 0, y: 20), note: edgeNote)
        drag.setGroupFrame(CGRect(x: 10, y: 0, width: 180, height: 78), for: task.id)
        drag.setRowFrame(CGRect(x: 10, y: 0, width: 180, height: 26), for: task.id)
        drag.setRowFrame(CGRect(x: 10, y: 26, width: 180, height: 26), for: moved.id)
        drag.setGroupFrame(CGRect(x: 10, y: 78, width: 180, height: 104), for: parent.id)
        func keepsEditing(_ x: CGFloat, _ y: CGFloat) -> Bool {
            drag.keepsEditing(at: CGPoint(x: x, y: y), groupID: parent.id, visibleGroups: edgeNote.visibleGroups)
        }
        result("Group clicks and other groups' checkboxes keep editing, while outside clicks dismiss",
               keepsEditing(80, 190) && keepsEditing(16, 29) && keepsEditing(40, 55)
               && !keepsEditing(80, 29) && !keepsEditing(16, 55) && !keepsEditing(80, 215))

        let otherGroupDraft = "Draft for the first group"
        edgeNote.saveDraft(otherGroupDraft, for: subtaskKey)
        edgeNote.beginEditing(task)
        let movedComposer = await until {
            editor(in: host, containing: otherGroupDraft) != nil && edgeNote.editingGroupID == task.id
        }
        result("Editing another group brings back that group's own composer draft", movedComposer)
        edgeNote.beginEditing(child)
        edgeNote.saveDraft(siblingText, for: childKey)
        let restoredComposer = await until { editor(in: host, containing: siblingText) != nil }
        applicationDidResignActive()
        let hidComposer = await until { editor(in: host, containing: siblingText) == nil }
        result("Window blur hides the group composer and keeps its draft",
               restoredComposer && hidComposer && edgeNote.editingGroupID == nil
               && edgeNote.draft(for: childKey) == siblingText)
        edgeApplyFocusImmediately(true)

        let footerListID = edgeNote.lists[3].id
        let footerKey = DraftKey(.newTask, footerListID)
        edgeNote.saveDraft("Last parent", for: footerKey)
        selectList(at: 3)
        guard await until({ footer.string == "Last parent" }), panel.makeFirstResponder(footer) else { return }
        sendKey(48, "\t")
        result("Footer Tab cannot enter subtask mode on an empty note",
               edgeNote.footerParentID == nil && panel.firstResponder === footer)

        sendKey(36, "\r")
        guard await until({ footer.string.isEmpty }), let footerParent = edgeNote.tasks.last else { return }
        let regularX = footer.convert(footer.bounds, to: nil).minX
        footer.insertText("First child", replacementRange: footer.selectedRange())
        let caretRange = NSRange(location: 3, length: 2)
        footer.setSelectedRange(caretRange)
        sendKey(48, "\t")
        let nestedFooter = await until { footer.accessibilityLabel() == "Add subtask…" }
        result("Footer Tab indents and preserves the editor, draft and selection",
               nestedFooter && panel.firstResponder === footer && edgeNote.footerParentID == footerParent.id
               && footer.string == "First child" && footer.selectedRange() == caretRange
               && abs(footer.convert(footer.bounds, to: nil).minX - regularX - TaskRow.subtaskIndent) < 1)
        sendKey(48, "\u{19}", modifiers: .shift)
        let regularFooter = await until { footer.accessibilityLabel() == "Add task…" }
        result("Footer Shift-Tab returns to regular creation without changing the draft or selection",
               regularFooter && edgeNote.footerParentID == nil && footer.string == "First child"
               && footer.selectedRange() == caretRange && panel.firstResponder === footer)

        sendKey(48, "\t")
        sendKey(36, "\r")
        let firstChildAdded = await until { footer.string.isEmpty && edgeNote.subtaskCount(for: footerParent.id) == 1 }
        footer.insertText("Second child", replacementRange: footer.selectedRange())
        sendKey(36, "\r")
        let secondChildAdded = await until { footer.string.isEmpty && edgeNote.subtaskCount(for: footerParent.id) == 2 }
        result("Footer Return adds consecutive children under the same parent and keeps focus",
               firstChildAdded && secondChildAdded && panel.firstResponder === footer
               && edgeNote.visibleGroups.last?.children.map(\.text) == ["First child", "Second child"]
               && edgeNote.footerParentID == footerParent.id)

        footer.insertText("Kept draft", replacementRange: footer.selectedRange())
        sendKey(53, "\u{1b}")
        result("Footer Escape exits subtask mode and keeps the draft",
               edgeNote.footerParentID == nil && panel.firstResponder !== footer
               && edgeNote.draft(for: footerKey) == "Kept draft")

        panel.makeFirstResponder(footer)
        sendKey(48, "\t")
        edgeNote.delete(footerParent)
        sendKey(36, "\r")
        result("A deleted footer parent cannot redirect its draft to another destination",
               edgeNote.tasks.isEmpty && edgeNote.draft(for: footerKey) == "Kept draft")

        selectList(at: 1)
        let unaffected = edgeNote.tasks
        edgeNote.submitFooterDraft(in: footerListID)
        result("Switching notes resets footer mode and rejects a stale submission",
               edgeNote.footerParentID == nil && edgeNote.tasks == unaffected
               && edgeNote.draft(for: footerKey) == "Kept draft")

        selectList(at: 4)
        let undoListID = edgeNote.list.id
        let undoKey = DraftKey(.newTask, undoListID)
        edgeNote.saveDraft("Committed", for: undoKey)
        guard await until({ footer.string == "Committed" }), panel.makeFirstResponder(footer) else { return }
        sendKey(36, "\r")
        let created = await until { footer.string.isEmpty && edgeNote.tasks.count == 1 }
        sendKey(6, "z", modifiers: .command)
        result("A focused footer with no typing to undo keeps its submitted task",
               created && edgeNote.tasks.count == 1 && !panel.historyMenuTitle(redo: false).enabled)
        sendKey(0, "a")
        let hasTypingUndo = await until { footer.string == "a" && panel.historyMenuTitle(redo: false).enabled }
        sendKey(6, "z", modifiers: .command)
        let nativeUndid = await until { footer.string.isEmpty && panel.historyMenuTitle(redo: true).enabled }
        sendKey(6, "Z", modifiers: [.command, .shift])
        let nativeRedid = await until { footer.string == "a" && edgeNote.draft(for: undoKey) == "a" }
        result("Native text undo and redo only affect the active footer draft",
               hasTypingUndo && nativeUndid && nativeRedid && edgeNote.tasks.count == 1)
        sendKey(53, "\u{1b}")
        let menu = NSMenu(title: "Edit")
        NotePanel.addHistoryItems(to: menu)
        guard let undoItem = menu.item(at: 0), let redoItem = menu.item(at: 1), let action = undoItem.action else { return }
        let undoEnabled = panel.validateMenuItem(undoItem)
        let menuUndid = NSApp.sendAction(action, to: nil, from: undoItem)
        let contentUndid = await until { edgeNote.tasks.isEmpty }
        let redoEnabled = panel.validateMenuItem(redoItem)
        sendKey(6, "Z", modifiers: [.command, .shift])
        let contentRedid = await until { edgeNote.tasks.first?.text == "Committed" }
        result("With the editor closed, menu state and shortcuts use note history",
               undoEnabled && undoItem.title == "Undo Create Task" && menuUndid && contentUndid
               && redoEnabled && redoItem.title == "Redo Create Task" && contentRedid
               && edgeNote.draft(for: undoKey) == "a")
        selectList(at: 1)
    }
}

private final class KeyboardProbeButton: NSButton {
    override var acceptsFirstResponder: Bool { true }
}
