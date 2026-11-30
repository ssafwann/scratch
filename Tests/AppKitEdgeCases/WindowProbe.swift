
import ScratchData

extension NoteWindowController {
    func runEdgeAudit() async {
        guard let panel = window as? NotePanel else { return }
        func wait(_ ms: Int) async { try? await Task.sleep(for: .milliseconds(ms)) }
        func result(_ name: String, _ ok: Bool) { print("EDGE \(ok ? "PASS" : "FAIL") \(name)") }
        await wait(450)
        applyFocusImmediately(true)
        let firstID = note.list.id
        let secondID = note.lists[1].id
        note.saveDraft("draft in list one", for: DraftKey(.newTask, firstID))
        note.saveDraft("draft in list two", for: DraftKey(.newTask, secondID))
        await wait(250)
        applyFocusImmediately(true)
        await wait(200)
        if let editor = EdgeEditorProbe.footer,
           let enter = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                       windowNumber: panel.windowNumber, context: nil,
                                       characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36) {
            selectList(at: 1)
            editor.keyDown(with: enter)
            result("outgoing footer callback can neither add to nor clear the destination",
                   note.tasks.isEmpty && note.draft(for: DraftKey(.newTask, secondID)) == "draft in list two")
            result("outgoing list's draft stays intact", note.draft(for: DraftKey(.newTask, firstID)) == "draft in list one")
            note.saveDraft("only once", for: DraftKey(.newTask, secondID))
            await wait(200)
            if let current = EdgeEditorProbe.footer {
                let before = note.tasks.count
                current.keyDown(with: enter)
                current.keyDown(with: enter)
                result("repeated Return adds one task", note.tasks.count == before + 1)
            }
        } else { result("footer attached to window", false) }

        if let parent = note.tasks.first {
            let key = DraftKey(.newSubtask, parent.id)
            note.saveDraft("subtask draft", for: key)
            selectList(at: 0)
            let submittedToWrongList = note.submitDraft(key)
            result("outgoing subtask draft remains on its parent",
                   !submittedToWrongList && note.tasks.isEmpty && note.draft(for: key) == "subtask draft")
            selectList(at: 1)
            let submitted = note.submitDraft(key)
            let submittedAgain = note.submitDraft(key)
            result("subtask draft submits once on its own list",
                   submitted && !submittedAgain && note.draft(for: key) == nil
                   && note.tasks.filter { $0.text == "subtask draft" && $0.indentLevel == 1 }.count == 1)
        } else { result("subtask test has a parent", false) }

        for i in 0..<40 {
            toggleCollapse()
            setFocused(i % 2 == 0)
            selectList(at: i % 6)
        }
        await wait(450)
        result("rapid transitions settle in expanded layout",
               !isTransitioning && !presentation.isCollapsed && !presentation.windowLayout.isCompact
               && presentation.showsEdges == presentation.isFocused)

        applyFocusImmediately(true)
        let originalDragRegion = panel.dragRegion
        panel.dragRegion = { _ in .header }
        for (type, point) in [(NSEvent.EventType.leftMouseDown, CGPoint(x: 100, y: 100)),
                              (.leftMouseDragged, CGPoint(x: 140, y: 100))] {
            if let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0,
                                             windowNumber: panel.windowNumber, context: nil,
                                             eventNumber: 0, clickCount: 1, pressure: 1) {
                panel.sendEvent(event)
            }
        }
        result("interrupted window drag starts", isMovingWindow)
        applicationDidResignActive()
        await wait(350)
        result("deactivation without mouse-up releases drag and hides controls",
               !isMovingWindow && !presentation.isFocused && !presentation.showsEdges)
        panel.dragRegion = originalDragRegion
        await runWindowStateAudit()
        fflush(nil)
        NSApp.terminate(nil)
    }
}
