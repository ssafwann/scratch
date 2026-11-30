
@MainActor
enum EdgeWindowGeometry {
    static var header: CGRect?
}

extension NotePanel {
    fileprivate var edgeDragIsIdle: Bool {
        pointerDrag == nil && pendingDragMove == nil && dragDisplayLink == nil
    }

    fileprivate var edgeDragDidMove: Bool { pointerDrag?.didMove == true }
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
                print("  frame=\(panel.frame) layout=\(presentation.windowLayout) header=\(String(describing: EdgeWindowGeometry.header))")
                print("  focused=\(presentation.isFocused) collapsed=\(presentation.isCollapsed) edges=\(presentation.showsEdges) tasks=\(presentation.showsTasks) animating=\(isTransitioning) dragging=\(isMovingWindow) footer=\(footerHeight)")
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
            while isTransitioning {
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
        applyFocusImmediately(false)
        let base = panel.frame
        let baseHeaderReady = await until {
            if let header = EdgeWindowGeometry.header {
                return near(header.midY, NotePresentation.toolbarRestHeight + NotePresentation.headerHeight / 2)
            }
            return false
        }
        let anchor = headerY()

        setFocused(true)
        let expanded = panel.frame
        result("reveal reserves native space before showing controls",
               baseHeaderReady && isTransitioning && !presentation.showsEdges
               && expanded.height > base.height && near(expanded.minX, base.minX) && near(expanded.width, base.width))
        let headerMovedWithFrame = await until { isTransitioning && presentation.showsEdges && anchored(anchor) }
        result("revealing preserves the measured title anchor", headerMovedWithFrame)
        _ = await until { !isTransitioning }

        setFocused(false)
        let concealing = isTransitioning && !presentation.showsEdges && sameFrame(panel.frame, expanded)
        let heldDuringConceal = await stationary(untilSettled: expanded)
        let concealedAnchor = await until { anchored(anchor) }
        result("conceal holds the native frame until completion and restores the note",
               concealing && heldDuringConceal && sameFrame(panel.frame, base) && concealedAnchor)

        toggleCollapse()
        let collapsing = isTransitioning && presentation.isCollapsed && !presentation.showsTasks
            && !panel.isCompact && sameFrame(panel.frame, base)
        let heldDuringCollapse = await stationary(untilSettled: base)
        let compactAnchor = await until { anchored(anchor) }
        saveFrame()
        let savedFrame = defaults.string(forKey: Self.frameKey).map(NSRectFromString)
        result("collapse conceals the body before applying the compact frame and saves the expanded size",
               collapsing && heldDuringCollapse && panel.isCompact && presentation.windowLayout.isCompact
               && near(panel.frame.height, NotePresentation.collapsedHeight) && compactAnchor
               && savedFrame.map { sameFrame($0, base) } == true)

        setFocused(true)
        let compact = panel.frame
        let compactFocus = presentation.isFocused && !presentation.showsEdges && sameFrame(panel.frame, compact)
        toggleCollapse()
        let expanding = isTransitioning && !panel.isCompact && !presentation.showsTasks
            && panel.frame.height > compact.height
        let expandedAgain = await until { !isTransitioning }
        let expandedAnchor = await until { anchored(anchor) }
        result("compact focus leaves the frame alone and expansion restores the focused note",
               compactFocus && expanding && expandedAgain && expandedAnchor
               && presentation.showsEdges && presentation.showsTasks && sameFrame(panel.frame, expanded))

        // Reverse a transition while its deferred reveal is still queued.
        setFocused(false)
        _ = await until { !isTransitioning }
        setFocused(true)
        let revealWasQueued = isTransitioning && !presentation.showsEdges
        applicationDidResignActive()
        let queuedReversal = await until { !isTransitioning }
        // Reverse another one after SwiftUI has received its concealment transaction.
        setFocused(true)
        _ = await until { !isTransitioning }
        setFocused(false)
        try? await Task.sleep(for: .milliseconds(35))
        let concealWasRunning = isTransitioning && !presentation.showsEdges && sameFrame(panel.frame, expanded)
        setFocused(true)
        let activeReversal = await until { !isTransitioning }
        try? await Task.sleep(for: .milliseconds(250))
        result("queued and active transition callbacks cannot overwrite newer intent",
               revealWasQueued && queuedReversal && concealWasRunning && activeReversal
               && presentation.isFocused && presentation.showsEdges && sameFrame(panel.frame, expanded))

        toggleCollapse()
        try? await Task.sleep(for: .milliseconds(35))
        let collapseWasRunning = isTransitioning && !presentation.showsTasks && !panel.isCompact
        toggleCollapse()
        let collapseReversal = await until { !isTransitioning }
        result("reversing a collapse keeps the expanded frame and title anchor",
               collapseWasRunning && collapseReversal && !presentation.isCollapsed
               && presentation.showsTasks && presentation.showsEdges && !panel.isCompact
               && sameFrame(panel.frame, expanded) && anchored(anchor))

        let footerKey = DraftKey(.newTask, note.list.id)
        let singleLine = footerHeight
        note.saveDraft("First row\nSecond row\nThird row\nFourth row", for: footerKey)
        let measuredGrowth = await until { panel.frame.height > expanded.height && footerHeight > singleLine }
        result("live multiline geometry adds space below the title", measuredGrowth
               && near(panel.frame.maxY, expanded.maxY) && near(panel.frame.minX, expanded.minX) && anchored(anchor))
        note.saveDraft(nil, for: footerKey)
        let cleared = await until { sameFrame(panel.frame, expanded) }

        // Submit a measurement at an exact point in the reveal, independent of text layout scheduling.
        setFocused(false)
        _ = await until { !isTransitioning }
        setFocused(true)
        let reserved = panel.frame
        let measuredHeight = singleLine + 25
        resizeFooter(to: singleLine + 12)
        resizeFooter(to: measuredHeight)
        let deferred = sameFrame(panel.frame, reserved) && isTransitioning
        let resized = await until { !isTransitioning && near(presentation.windowLayout.bottom, measuredHeight) }
        result("the latest footer measurement during reveal is applied at completion",
               cleared && deferred && resized && near(panel.frame.maxY, expanded.maxY)
               && near(panel.frame.height, expanded.height + 25))
        resizeFooter(to: singleLine)

        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
        let becameKey = await until { panel.isKeyWindow && presentation.isFocused }
        let secondary = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 120, height: 100),
                                 styleMask: [.titled], backing: .buffered, defer: false)
        secondary.isReleasedWhenClosed = false
        secondary.makeKeyAndOrderFront(nil)
        let handedOff = await until {
            NSApp.isActive && secondary.isKeyWindow && NSApp.keyWindow === secondary && !panel.isKeyWindow
        }
        let blurred = await until { !presentation.isFocused && !presentation.showsEdges && !isTransitioning }
        if !handedOff || !blurred {
            print("WINDOW-INFO app active=\(NSApp.isActive), secondary key=\(secondary.isKeyWindow), note key=\(panel.isKeyWindow)")
        }
        panel.makeKeyAndOrderFront(nil)
        let returned = await until { panel.isKeyWindow && presentation.isFocused && !isTransitioning }
        secondary.close()
        result("a native key-window handoff blurs and refocuses the note",
               becameKey && handedOff && blurred && returned
               && presentation.showsEdges && sameFrame(panel.frame, expanded))

        applyFocusImmediately(false)
        let beforeDrag = panel.frame
        let originalRegion = panel.dragRegion
        panel.dragRegion = { _ in .header }
        sendMouse(.leftMouseDown, x: 100)
        sendMouse(.leftMouseDragged, x: 102)
        let belowThreshold = isMovingWindow && !panel.edgeDragDidMove && sameFrame(panel.frame, beforeDrag)
        applicationDidResignActive()
        result("interruption before the drag threshold clears the pointer without moving the note",
               belowThreshold && !isMovingWindow && panel.edgeDragIsIdle && sameFrame(panel.frame, beforeDrag))

        sendMouse(.leftMouseDown, x: 100)
        sendMouse(.leftMouseDragged, x: 140)
        let startedMoving = isMovingWindow && panel.edgeDragDidMove
        sendMouse(.leftMouseUp, x: 150)
        result("moving an unfocused note preserves size and does not reveal controls",
               startedMoving && !isMovingWindow && panel.edgeDragIsIdle && !presentation.showsEdges
               && near(panel.frame.width, beforeDrag.width) && near(panel.frame.height, beforeDrag.height)
               && !near(panel.frame.minX, beforeDrag.minX))

        applyFocusImmediately(true)
        let focusedAfterMove = panel.frame
        sendMouse(.leftMouseDown, x: 100)
        sendMouse(.leftMouseDragged, x: 140)
        let frameWhenMeasured = panel.frame
        resizeFooter(to: measuredHeight)
        let heldForDrag = sameFrame(panel.frame, frameWhenMeasured) && near(presentation.windowLayout.bottom, singleLine)
        sendMouse(.leftMouseUp, x: 150)
        result("drag release applies deferred footer space and releases the display link",
               heldForDrag && !isMovingWindow && panel.edgeDragIsIdle
               && near(presentation.windowLayout.bottom, measuredHeight)
               && near(panel.frame.height, focusedAfterMove.height + 25))
        resizeFooter(to: singleLine)
        panel.dragRegion = originalRegion
    }
}
