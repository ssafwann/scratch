import AppKit
import ScratchData

@MainActor
enum EdgeWindowGeometry {
    static var header: CGRect?
    static var reduceMotion = false
}

extension NoteWindowController {
    func runWindowStateAudit() async {
        guard let panel = window as? NotePanel else { return }
        let tolerance = 1 / max(panel.backingScaleFactor, 1) + 0.01
        func near(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) <= tolerance }
        func sameFrame(_ a: CGRect, _ b: CGRect) -> Bool {
            near(a.minX, b.minX) && near(a.minY, b.minY)
                && near(a.width, b.width) && near(a.height, b.height)
        }
        func result(_ name: String, _ ok: Bool) {
            print("WINDOW \(ok ? "PASS" : "FAIL") \(name)")
            if !ok {
                print("  frame=\(panel.frame) layout=\(edgePresentation.windowLayout) header=\(String(describing: EdgeWindowGeometry.header))")
                print("  focused=\(edgePresentation.isFocused) collapsed=\(edgePresentation.isCollapsed) edges=\(edgePresentation.showsEdges) tasks=\(edgePresentation.showsTasks) animating=\(edgeIsTransitioning) dragging=\(edgeIsMovingWindow) footer=\(edgeFooterHeight)")
            }
        }
        func until(_ condition: () -> Bool) async -> Bool {
            let clock = ContinuousClock()
            let deadline = clock.now.advanced(by: .seconds(2))
            while !condition() {
                guard clock.now < deadline else { return false }
                try? await Task.sleep(for: .milliseconds(5))
            }
            return true
        }
        func stationary(untilSettled frame: CGRect) async -> Bool {
            let clock = ContinuousClock()
            let deadline = clock.now.advanced(by: .seconds(2))
            var held = true
            while edgeIsTransitioning {
                guard clock.now < deadline else { return false }
                held = held && sameFrame(panel.frame, frame)
                try? await Task.sleep(for: .milliseconds(5))
            }
            return held
        }
        func headerY() -> CGFloat? {
            EdgeWindowGeometry.header.map { panel.frame.maxY - $0.midY }
        }
        func anchored(_ y: CGFloat?) -> Bool {
            guard let y, let current = headerY() else { return false }
            return near(y, current)
        }
        func sendMouse(_ type: NSEvent.EventType, x: CGFloat) {
            guard let event = NSEvent.mouseEvent(
                with: type, location: CGPoint(x: x, y: 100), modifierFlags: [], timestamp: 0,
                windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
            ) else { return }
            panel.sendEvent(event)
        }

        selectList(at: 5)
        edgeApplyFocusImmediately(false)
        let base = panel.frame
        let baseHeaderReady = await until {
            if let header = EdgeWindowGeometry.header {
                return near(header.midY, NotePresentation.toolbarRestHeight + NotePresentation.headerHeight / 2)
            }
            return false
        }
        let anchor = headerY()

        edgeSetFocused(true)
        let expanded = panel.frame
        result("reveal reserves native space before showing controls",
               baseHeaderReady && edgeIsTransitioning && !edgePresentation.showsEdges
               && expanded.height > base.height && near(expanded.minX, base.minX) && near(expanded.width, base.width))
        let headerMovedWithFrame = await until { edgeIsTransitioning && edgePresentation.showsEdges && anchored(anchor) }
        result("revealing preserves the measured title anchor", headerMovedWithFrame)
        _ = await until { !edgeIsTransitioning }

        edgeSetFocused(false)
        let concealing = edgeIsTransitioning && !edgePresentation.showsEdges && sameFrame(panel.frame, expanded)
        let heldDuringConceal = await stationary(untilSettled: expanded)
        let concealedAnchor = await until { anchored(anchor) }
        result("conceal holds the native frame until completion and restores the note",
               concealing && heldDuringConceal && sameFrame(panel.frame, base) && concealedAnchor)

        edgeToggleCollapse()
        let collapsing = edgeIsTransitioning && edgePresentation.isCollapsed && !edgePresentation.showsTasks
            && !panel.isCompact && sameFrame(panel.frame, base)
        let heldDuringCollapse = await stationary(untilSettled: base)
        let compactAnchor = await until { anchored(anchor) }
        edgeSaveFrame()
        let savedFrame = edgeSavedFrame
        result("collapse conceals the body before applying the compact frame and saves the expanded size",
               collapsing && heldDuringCollapse && panel.isCompact && edgePresentation.windowLayout.isCompact
               && near(panel.frame.height, NotePresentation.collapsedHeight) && compactAnchor
               && savedFrame.map { sameFrame($0, base) } == true)

        edgeSetFocused(true)
        let compact = panel.frame
        let compactFocus = edgePresentation.isFocused && !edgePresentation.showsEdges && sameFrame(panel.frame, compact)
        edgeToggleCollapse()
        let expanding = edgeIsTransitioning && !panel.isCompact && !edgePresentation.showsTasks
            && panel.frame.height > compact.height
        let expandedAgain = await until { !edgeIsTransitioning }
        let expandedAnchor = await until { anchored(anchor) }
        result("compact focus leaves the frame alone and expansion restores the focused note",
               compactFocus && expanding && expandedAgain && expandedAnchor
               && edgePresentation.showsEdges && edgePresentation.showsTasks && sameFrame(panel.frame, expanded))

        // Reverse a transition while its deferred reveal is still queued.
        edgeSetFocused(false)
        _ = await until { !edgeIsTransitioning }
        edgeSetFocused(true)
        let revealWasQueued = edgeIsTransitioning && !edgePresentation.showsEdges
        applicationDidResignActive()
        let queuedReversal = await until { !edgeIsTransitioning }
        // Reverse another one after SwiftUI has received its concealment transaction.
        edgeSetFocused(true)
        _ = await until { !edgeIsTransitioning }
        edgeSetFocused(false)
        try? await Task.sleep(for: .milliseconds(35))
        let concealWasRunning = edgeIsTransitioning && !edgePresentation.showsEdges && sameFrame(panel.frame, expanded)
        edgeSetFocused(true)
        let activeReversal = await until { !edgeIsTransitioning }
        try? await Task.sleep(for: .milliseconds(250))
        result("queued and active transition callbacks cannot overwrite newer intent",
               revealWasQueued && queuedReversal && concealWasRunning && activeReversal
               && edgePresentation.isFocused && edgePresentation.showsEdges && sameFrame(panel.frame, expanded))

        edgeToggleCollapse()
        try? await Task.sleep(for: .milliseconds(35))
        let collapseWasRunning = edgeIsTransitioning && !edgePresentation.showsTasks && !panel.isCompact
        edgeToggleCollapse()
        let collapseReversal = await until { !edgeIsTransitioning }
        result("reversing a collapse keeps the expanded frame and title anchor",
               collapseWasRunning && collapseReversal && !edgePresentation.isCollapsed
               && edgePresentation.showsTasks && edgePresentation.showsEdges && !panel.isCompact
               && sameFrame(panel.frame, expanded) && anchored(anchor))

        let footerKey = DraftKey(.newTask, edgeNote.list.id)
        let singleLine = edgeFooterHeight
        edgeNote.saveDraft("First row\nSecond row\nThird row\nFourth row", for: footerKey)
        let measuredGrowth = await until { panel.frame.height > expanded.height && edgeFooterHeight > singleLine }
        result("live multiline geometry adds space below the title", measuredGrowth
               && near(panel.frame.maxY, expanded.maxY) && near(panel.frame.minX, expanded.minX) && anchored(anchor))
        edgeNote.saveDraft(nil, for: footerKey)
        let cleared = await until { sameFrame(panel.frame, expanded) }

        // Submit a measurement at an exact point in the reveal, independent of text layout scheduling.
        edgeSetFocused(false)
        _ = await until { !edgeIsTransitioning }
        edgeSetFocused(true)
        let reserved = panel.frame
        let measuredHeight = singleLine + 25
        edgeResizeFooter(to: singleLine + 12)
        edgeResizeFooter(to: measuredHeight)
        let deferred = sameFrame(panel.frame, reserved) && edgeIsTransitioning
        let resized = await until { !edgeIsTransitioning && near(edgePresentation.windowLayout.bottom, measuredHeight) }
        result("the latest footer measurement during reveal is applied at completion",
               cleared && deferred && resized && near(panel.frame.maxY, expanded.maxY)
               && near(panel.frame.height, expanded.height + 25))
        edgeResizeFooter(to: singleLine)

        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
        let becameKey = await until { panel.isKeyWindow && edgePresentation.isFocused }
        let secondary = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 120, height: 100),
                                 styleMask: [.titled], backing: .buffered, defer: false)
        secondary.isReleasedWhenClosed = false
        secondary.makeKeyAndOrderFront(nil)
        let handedOff = await until {
            NSApp.isActive && secondary.isKeyWindow && NSApp.keyWindow === secondary && !panel.isKeyWindow
        }
        let blurred = await until { !edgePresentation.isFocused && !edgePresentation.showsEdges && !edgeIsTransitioning }
        if !handedOff || !blurred {
            print("WINDOW-INFO app active=\(NSApp.isActive), secondary key=\(secondary.isKeyWindow), note key=\(panel.isKeyWindow)")
        }
        panel.makeKeyAndOrderFront(nil)
        let returned = await until { panel.isKeyWindow && edgePresentation.isFocused && !edgeIsTransitioning }
        secondary.close()
        result("a native key-window handoff blurs and refocuses the note",
               becameKey && handedOff && blurred && returned
               && edgePresentation.showsEdges && sameFrame(panel.frame, expanded))

        edgeApplyFocusImmediately(false)
        let beforeDrag = panel.frame
        let originalRegion = panel.dragRegion
        panel.dragRegion = { _ in .header }
        sendMouse(.leftMouseDown, x: 100)
        sendMouse(.leftMouseDragged, x: 102)
        let belowThreshold = edgeIsMovingWindow && !panel.edgeDragDidMove && sameFrame(panel.frame, beforeDrag)
        applicationDidResignActive()
        result("interruption before the drag threshold clears the pointer without moving the note",
               belowThreshold && !edgeIsMovingWindow && panel.edgeDragIsIdle && sameFrame(panel.frame, beforeDrag))

        sendMouse(.leftMouseDown, x: 100)
        sendMouse(.leftMouseDragged, x: 140)
        let startedMoving = edgeIsMovingWindow && panel.edgeDragDidMove
        sendMouse(.leftMouseUp, x: 150)
        result("moving an unfocused note preserves size and does not reveal controls",
               startedMoving && !edgeIsMovingWindow && panel.edgeDragIsIdle && !edgePresentation.showsEdges
               && near(panel.frame.width, beforeDrag.width) && near(panel.frame.height, beforeDrag.height)
               && !near(panel.frame.minX, beforeDrag.minX))

        edgeApplyFocusImmediately(true)
        let focusedAfterMove = panel.frame
        sendMouse(.leftMouseDown, x: 100)
        sendMouse(.leftMouseDragged, x: 140)
        let frameWhenMeasured = panel.frame
        edgeResizeFooter(to: measuredHeight)
        let heldForDrag = sameFrame(panel.frame, frameWhenMeasured) && near(edgePresentation.windowLayout.bottom, singleLine)
        sendMouse(.leftMouseUp, x: 150)
        result("drag release applies deferred footer space and releases the display link",
               heldForDrag && !edgeIsMovingWindow && panel.edgeDragIsIdle
               && near(edgePresentation.windowLayout.bottom, measuredHeight)
               && near(panel.frame.height, focusedAfterMove.height + 25))
        edgeResizeFooter(to: singleLine)
        panel.dragRegion = originalRegion

        edgeApplyFocusImmediately(false)
        let resting = panel.frame
        edgeSetFocused(true)
        let revealQueued = edgeIsTransitioning
        EdgeWindowGeometry.reduceMotion = true
        defer { EdgeWindowGeometry.reduceMotion = false }
        edgeSetFocused(false)
        let immediateBlur = !edgeIsTransitioning && !edgePresentation.showsEdges && sameFrame(panel.frame, resting)
        try? await Task.sleep(for: .milliseconds(250))
        result("Reduce Motion can interrupt a queued reveal without stale geometry",
               revealQueued && immediateBlur && !edgePresentation.showsEdges && sameFrame(panel.frame, resting))

        edgeSetFocused(true)
        let revealed = panel.frame
        let immediateFocus = !edgeIsTransitioning && edgePresentation.showsEdges && revealed.height > resting.height
        edgeToggleCollapse()
        let immediateCollapse = !edgeIsTransitioning && panel.isCompact && !edgePresentation.showsTasks
        edgeToggleCollapse()
        let immediateExpand = !edgeIsTransitioning && !panel.isCompact && edgePresentation.showsTasks
        result("Reduce Motion settles focus, collapse and expansion synchronously",
               immediateFocus && immediateCollapse && immediateExpand && sameFrame(panel.frame, revealed))

        let beforeBorderDoubleClick = panel.frame
        for pt in [CGPoint(x: panel.frame.width / 2, y: panel.frame.height - 1),
                   CGPoint(x: panel.frame.width / 2, y: panel.frame.height - 2),
                   CGPoint(x: panel.frame.width - 1, y: panel.frame.height / 2)] {
            for count in [1, 2] {
                if let down = NSEvent.mouseEvent(with: .leftMouseDown, location: pt, modifierFlags: [],
                                                 timestamp: ProcessInfo.processInfo.systemUptime,
                                                 windowNumber: panel.windowNumber, context: nil,
                                                 eventNumber: count * 2 - 1, clickCount: count, pressure: 1),
                   let up = NSEvent.mouseEvent(with: .leftMouseUp, location: pt, modifierFlags: [],
                                               timestamp: ProcessInfo.processInfo.systemUptime + 0.01,
                                               windowNumber: panel.windowNumber, context: nil,
                                               eventNumber: count * 2, clickCount: count, pressure: 0) {
                    panel.sendEvent(down)
                    panel.sendEvent(up)
                }
            }
        }
        panel.performZoom(nil)
        panel.zoom(nil)
        result("double-clicking resize borders or invoking zoom does not expand the note",
               sameFrame(panel.frame, beforeBorderDoubleClick))

        let suite = "ScratchEdgeTests.DisplayRestore.\(UUID().uuidString)"
        if let defaults = UserDefaults(suiteName: suite) {
            defer { defaults.removePersistentDomain(forName: suite) }
            let saved = CGRect(x: 100_000, y: 100_000, width: 402, height: 457)
            defaults.set(NSStringFromRect(saved), forKey: "noteFrame")
            let restored = NoteWindowController(note: edgeNote, defaults: defaults) {}
            let frame = restored.window?.frame
            let bounds = restored.window?.screen?.visibleFrame
            result("restoring a note from a missing display preserves its size on a visible screen",
                   frame.map { near($0.width, saved.width) && near($0.height, saved.height)
                       && bounds?.contains($0) == true } == true)
        } else {
            result("display restoration has isolated preferences", false)
        }
    }
}
