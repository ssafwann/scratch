import AppKit
import ScratchData

extension NoteWindowController {
    func runEdgeAudit() async {
        guard let panel = window as? NotePanel else { return }
        func wait(_ ms: Int) async { try? await Task.sleep(for: .milliseconds(ms)) }
        func result(_ name: String, _ ok: Bool) { print("EDGE \(ok ? "PASS" : "FAIL") \(name)") }
        await wait(450)
        edgeApplyFocusImmediately(true)
        let firstID = edgeNote.list.id
        let secondID = edgeNote.lists[1].id
        edgeNote.saveDraft("draft in list one", for: DraftKey(.newTask, firstID))
        edgeNote.saveDraft("draft in list two", for: DraftKey(.newTask, secondID))
        await wait(250)
        edgeApplyFocusImmediately(true)
        await wait(200)
        if let editor = EdgeEditorProbe.footer,
           let enter = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                       windowNumber: panel.windowNumber, context: nil,
                                       characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36) {
            selectList(at: 1)
            editor.keyDown(with: enter)
            result("outgoing footer callback can neither add to nor clear the destination",
                   edgeNote.tasks.isEmpty && edgeNote.draft(for: DraftKey(.newTask, secondID)) == "draft in list two")
            result("outgoing list's draft stays intact", edgeNote.draft(for: DraftKey(.newTask, firstID)) == "draft in list one")
            edgeNote.saveDraft("only once", for: DraftKey(.newTask, secondID))
            await wait(200)
            if let current = EdgeEditorProbe.footer {
                let before = edgeNote.tasks.count
                current.keyDown(with: enter)
                current.keyDown(with: enter)
                result("repeated Return adds one task", edgeNote.tasks.count == before + 1)
            }
        } else { result("footer attached to window", false) }

        if let parent = edgeNote.tasks.first {
            let key = DraftKey(.newSubtask, parent.id)
            edgeNote.saveDraft("subtask draft", for: key)
            selectList(at: 0)
            let submittedToWrongList = edgeNote.submitDraft(key)
            result("outgoing subtask draft remains on its parent",
                   !submittedToWrongList && edgeNote.tasks.isEmpty && edgeNote.draft(for: key) == "subtask draft")
            selectList(at: 1)
            let submitted = edgeNote.submitDraft(key)
            let submittedAgain = edgeNote.submitDraft(key)
            result("subtask draft submits once on its own list",
                   submitted && !submittedAgain && edgeNote.draft(for: key) == nil
                   && edgeNote.tasks.filter { $0.text == "subtask draft" && $0.indentLevel == 1 }.count == 1)
        } else { result("subtask test has a parent", false) }

        await runKeyboardAudit()
        runHistoryAudit()

        for i in 0..<40 {
            edgeToggleCollapse()
            edgeSetFocused(i % 2 == 0)
            selectList(at: i % 6)
        }
        await wait(450)
        result("rapid transitions settle in expanded layout",
               !edgeIsTransitioning && !edgePresentation.isCollapsed && !edgePresentation.windowLayout.isCompact
               && edgePresentation.showsEdges == edgePresentation.isFocused)

        edgeApplyFocusImmediately(true)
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
        result("interrupted window drag starts", edgeIsMovingWindow)
        applicationDidResignActive()
        await wait(350)
        result("deactivation without mouse-up releases drag and hides controls",
               !edgeIsMovingWindow && !edgePresentation.isFocused && !edgePresentation.showsEdges)
        panel.dragRegion = originalDragRegion
        await runWindowStateAudit()
        fflush(nil)
        NSApp.terminate(nil)
    }
}
