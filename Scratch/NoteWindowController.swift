import AppKit
import QuartzCore
import SwiftUI

enum WindowDragRegion {
    case header, emptyChecklist
}

private final class NoteHostingView: NSHostingView<NoteView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }
}

@MainActor
final class NotePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    var isAdjustingNoteFrame = false
    var isCompact = false
    var onBackgroundDoubleClick: (() -> Void)?
    var taskEditDismissal: ((NSPoint) -> (() -> Void)?)?
    var dragRegion: ((NSPoint) -> WindowDragRegion?)?
    var onBeginWindowDrag: (((() -> Void)?, Bool) -> Void)?
    var onEndPointerDrag: ((Bool) -> Void)?
    var onFocusClick: (() -> Void)?
    private var pointerDrag: PointerDrag?
    private var dragDisplayLink: CADisplayLink?
    private var pendingDragOrigin: NSPoint?
    private var dismissAfterClick: (() -> Void)?
    private var shouldFocusOnMouseUp = false

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            shouldFocusOnMouseUp = false
            if let previous = pointerDrag {
                cancelPointerDrag()
                onEndPointerDrag?(previous.didMove)
            }
            dismissAfterClick = taskEditDismissal?(event.locationInWindow)
            if let region = windowDragRegion(at: event.locationInWindow) {
                let dismiss = dismissAfterClick
                dismissAfterClick = nil
                if region == .header, event.clickCount == 2 {
                    focusFromClick()
                    onBackgroundDoubleClick?()
                } else if let pointer = event.cgEvent?.location {
                    pointerDrag = PointerDrag(start: pointer, origin: frame.origin)
                    onBeginWindowDrag?(dismiss, false)
                    focusFromClick()
                } else {
                    onBeginWindowDrag?(dismiss, true)
                    focusFromClick()
                    performDrag(with: event)
                }
                return
            }
            shouldFocusOnMouseUp = true
        case .leftMouseDragged:
            shouldFocusOnMouseUp = false
            dismissAfterClick = nil
            if pointerDrag != nil {
                updateDragOrigin(with: event)
                return
            }
        case .leftMouseUp:
            if let drag = pointerDrag {
                if drag.didMove { updateDragOrigin(with: event) }
                placeDraggedWindow()
                cancelPointerDrag()
                if !drag.didMove { focusFromClick() }
                onEndPointerDrag?(drag.didMove)
                return
            }
            let dismiss = dismissAfterClick
            let focus = shouldFocusOnMouseUp
            dismissAfterClick = nil
            shouldFocusOnMouseUp = false
            super.sendEvent(event)
            if focus { focusFromClick() }
            // Let the clicked control receive the event before its row may move.
            if let dismiss { DispatchQueue.main.async { dismiss() } }
            return
        default:
            break
        }
        super.sendEvent(event)
    }

    func focusFromClick() {
        // The panel can receive a background click while another app is active.
        if !NSApp.isActive { NSApp.activate() }
        if !isKeyWindow { makeKeyAndOrderFront(nil) }
        if NSApp.isActive { onFocusClick?() }
    }

    func cancelPointerDrag() {
        dragDisplayLink?.invalidate()
        dragDisplayLink = nil
        pendingDragOrigin = nil
        pointerDrag = nil
    }

    private func updateDragOrigin(with event: NSEvent) {
        guard var drag = pointerDrag, let pointer = event.cgEvent?.location,
              let origin = drag.targetOrigin(at: pointer) else { return }
        pointerDrag = drag
        pendingDragOrigin = origin
        if dragDisplayLink == nil {
            // Keep one refresh source for the whole gesture, including while the
            // window's backing scale changes at a display boundary.
            let selector = #selector(placeDraggedWindow(_:))
            let link = NSScreen.screens.first?.displayLink(target: self, selector: selector)
                ?? displayLink(target: self, selector: selector)
            link.add(to: .main, forMode: .common)
            dragDisplayLink = link
        }
    }

    @objc private func placeDraggedWindow(_ link: CADisplayLink? = nil) {
        guard let origin = pendingDragOrigin else { return }
        pendingDragOrigin = nil
        guard frame.origin != origin else { return }
        isAdjustingNoteFrame = true
        defer { isAdjustingNoteFrame = false }
        setFrame(NSRect(origin: origin, size: frame.size), display: false, animate: false)
    }

    func windowDragRegion(at point: NSPoint) -> WindowDragRegion? {
        if isCompact {
            let inset = NotePresentation.collapsedInset
            return CGRect(origin: .zero, size: frame.size).insetBy(dx: inset, dy: inset).contains(point) ? .header : nil
        }
        return dragRegion?(point)
    }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        // Edge reveals extend an already positioned note around its fixed title.
        isAdjustingNoteFrame ? frameRect : super.constrainFrameRect(frameRect, to: screen)
    }
}

private struct PointerDrag {
    let start: CGPoint
    let origin: NSPoint
    private(set) var didMove = false

    mutating func targetOrigin(at pointer: CGPoint) -> NSPoint? {
        // Quartz's desktop y-axis points down, while AppKit's points up.
        let dx = pointer.x - start.x
        let dy = start.y - pointer.y
        guard didMove || hypot(dx, dy) >= 3 else { return nil }
        didMove = true
        return NSPoint(x: origin.x + dx, y: origin.y + dy)
    }
}

@MainActor
final class NoteWindowController: NSWindowController, NSWindowDelegate {
    private static let frameKey = "noteFrame"
    private static let pinnedKey = "notePinned"
    private static let frameSaveDelay: TimeInterval = 0.2
    private static let landingDelay: TimeInterval = 0.045
    private static let revealAnimation = Animation.timingCurve(0.25, 0.1, 0.25, 1, duration: 0.18)
    private static let defaultSize = NSSize(width: 320, height: 360)
    private static let minimumSize = NSSize(width: 280, height: 200)

    private let defaults: UserDefaults
    private let presentation: NotePresentation
    private let note: NoteTasks
    private let didClose: () -> Void
    private var frameSaveTimer: Timer?
    private var windowDragTimer: Timer?
    private var landingTimer: Timer?
    private var dragStartOrigin: NSPoint?
    private var lastDragMove: TimeInterval = 0
    private var dismissAfterDragClick: (() -> Void)?
    private var footerHeight = NotePresentation.footerHeight
    private var expandedHeight = defaultSize.height
    private var transitionID = 0
    private var isTransitioning = false
    private var isPresentingInitialWindow = true
    private var lastRevealDisplay: CGRect?

    private var isUpdatingFrame: Bool { (window as? NotePanel)?.isAdjustingNoteFrame == true }
    private var isMovingWindow: Bool { dragStartOrigin != nil }
    private var isSettlingWindow: Bool { isMovingWindow || landingTimer != nil }

    init(note: NoteTasks, defaults: UserDefaults = .standard, didClose: @escaping () -> Void) {
        self.note = note
        self.defaults = defaults
        self.didClose = didClose
        let pinned = defaults.object(forKey: Self.pinnedKey) as? Bool ?? true
        presentation = NotePresentation(isPinned: pinned)

        let panel = NotePanel(
            contentRect: NSRect(origin: .zero, size: Self.defaultSize),
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        super.init(window: panel)

        panel.title = "Scratch"
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.titlebarSeparatorStyle = .none
        panel.tabbingMode = .disallowed
        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            panel.standardWindowButton(button)?.isHidden = true
        }
        panel.delegate = self
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.isFloatingPanel = false
        panel.level = pinned ? .floating : .normal
        panel.isMovableByWindowBackground = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.onBackgroundDoubleClick = { [weak self] in
            guard let self else { return }
            self.finishWindowDrag()
            self.finishWindowLanding()
            self.toggleCollapse()
        }
        panel.taskEditDismissal = { [weak self] point in self?.taskEditDismissal(at: point) }
        panel.dragRegion = { [weak self] point in self?.dragRegion(at: point) }
        panel.onBeginWindowDrag = { [weak self] dismiss, needsMouseUpPoll in
            self?.beginWindowDrag(dismiss: dismiss, needsMouseUpPoll: needsMouseUpPoll)
        }
        panel.onEndPointerDrag = { [weak self] moved in self?.finishWindowDrag(moved: moved) }
        panel.onFocusClick = { [weak self] in self?.setFocused(true) }
        panel.contentMinSize = Self.minimumSize
        panel.minSize = Self.minimumSize
        restoreFrame(of: panel)
        lastRevealDisplay = screen(containing: panel.frame)?.frame
    }

    func showInitialWindow() {
        guard let panel = window as? NotePanel else { return }
        // Let AppKit settle the initial key state before SwiftUI lays out the note.
        panel.alphaValue = 0
        panel.makeKeyAndOrderFront(nil)

        let hostingView = NoteHostingView(rootView: NoteView(
            presentation: presentation,
            note: note,
            togglePin: { [weak self] in self?.togglePin() },
            close: { [weak panel] in panel?.close() },
            toggleCollapse: { [weak self] in self?.toggleCollapse() },
            resizeFooter: { [weak self] height in
                Task { @MainActor in self?.resizeFooter(to: height) }
            }
        ))
        hostingView.sizingOptions = []
        panel.contentView = hostingView
        isPresentingInitialWindow = false
        panel.alphaValue = 1
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    func windowDidBecomeKey(_ notification: Notification) {
        if !isPresentingInitialWindow, !isSettlingWindow, NSEvent.pressedMouseButtons & 1 != 0,
           let panel = window as? NotePanel,
           let event = NSApp.currentEvent, event.window === panel, event.type == .leftMouseDown, event.clickCount == 1,
           panel.windowDragRegion(at: event.locationInWindow) != nil {
            beginWindowDrag(dismiss: nil)
        }
        setFocused(true)
    }

    func windowDidResignKey(_ notification: Notification) {
        // The note can receive an intentional click before AppKit assigns it key
        // status. A key-window handoff within our active app need not hide it.
        if NSApp.isActive, NSApp.keyWindow == nil || NSApp.keyWindow === window { return }
        resignFocus()
    }

    func applicationDidResignActive() {
        if presentation.isFocused { resignFocus() }
    }

    private func resignFocus() {
        guard !isSettlingWindow else { return }
        note.finishRenaming()
        note.finishEditing()
        setFocused(false)
    }

    func windowWillMove(_ notification: Notification) {
        if !isUpdatingFrame, !isMovingWindow, NSEvent.pressedMouseButtons & 1 != 0 {
            beginWindowDrag(dismiss: nil)
        }
    }

    func windowDidMove(_ notification: Notification) {
        guard !isUpdatingFrame else { return }
        if isMovingWindow {
            lastDragMove = ProcessInfo.processInfo.systemUptime
            return
        }
        scheduleFrameSave()
    }

    private func scheduleFrameSave() {
        // Keep frame serialization and preferences updates out of the drag loop.
        if let frameSaveTimer {
            frameSaveTimer.fireDate = Date(timeIntervalSinceNow: Self.frameSaveDelay)
        } else {
            frameSaveTimer = Timer.scheduledTimer(withTimeInterval: Self.frameSaveDelay, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.frameSaveTimer = nil
                    if !self.isSettlingWindow {
                        self.saveFrame()
                    } else {
                        self.scheduleFrameSave()
                    }
                }
            }
        }
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        saveFrame()
    }

    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        clampedWindowSize(frameSize)
    }

    func windowDidResize(_ notification: Notification) {
        guard !isUpdatingFrame, !isSettlingWindow, let window = window as? NotePanel else { return }
        let frame = window.frame
        let size = clampedWindowSize(frame.size)
        if frame.size != size {
            // Window managers can set a frame without going through live resize.
            let correctedFrame = NSRect(x: frame.minX, y: frame.maxY - size.height,
                                        width: size.width, height: size.height)
            window.isAdjustingNoteFrame = true
            window.setFrame(correctedFrame, display: false)
            window.isAdjustingNoteFrame = false
        }
        if !window.inLiveResize { scheduleFrameSave() }
    }

    func windowWillClose(_ notification: Notification) {
        (window as? NotePanel)?.cancelPointerDrag()
        windowDragTimer?.invalidate()
        windowDragTimer = nil
        landingTimer?.invalidate()
        landingTimer = nil
        note.finishRenaming()
        note.finishEditing()
        saveFrame()
        DispatchQueue.main.async { [weak self] in self?.didClose() }
    }

    func selectList(at index: Int) {
        note.selectList(at: index)
    }

    func savePendingFrame() {
        if frameSaveTimer != nil || isSettlingWindow { saveFrame() }
    }

    private func togglePin() {
        presentation.isPinned.toggle()
        window?.level = presentation.isPinned ? .floating : .normal
        defaults.set(presentation.isPinned, forKey: Self.pinnedKey)
    }

    private func taskEditDismissal(at windowPoint: NSPoint) -> (() -> Void)? {
        guard let id = note.editingTaskID, let view = window?.contentView else { return nil }
        let point = view.convert(windowPoint, from: nil)
        let viewPoint = CGPoint(x: point.x, y: view.isFlipped ? point.y : view.bounds.height - point.y)
        guard !presentation.taskDrag.containsEditingPoint(viewPoint, for: id) else { return nil }
        return { [weak note] in
            guard let note, note.editingTaskID == id else { return }
            note.finishEditing()
        }
    }

    private func dragRegion(at windowPoint: NSPoint) -> WindowDragRegion? {
        guard let view = window?.contentView else { return nil }
        let converted = view.convert(windowPoint, from: nil)
        let point = CGPoint(x: converted.x, y: view.isFlipped ? converted.y : view.bounds.height - converted.y)
        let margin: CGFloat = 6
        guard view.bounds.insetBy(dx: margin, dy: margin).contains(point) else { return nil }
        if presentation.showsEdges, presentation.toolbarDragFrame.contains(point) { return .header }

        let headerBottom = presentation.windowLayout.top + NotePresentation.toolbarRestHeight + NotePresentation.headerHeight
        if point.y < headerBottom, !presentation.titleFrame.contains(point) {
            if !presentation.showsEdges || point.y >= headerBottom - NotePresentation.headerHeight {
                let overTab = presentation.isFocused && presentation.taskDrag.tabFrames.values.contains { $0.contains(point) }
                return overTab ? nil : .header
            }
        }
        return note.visibleGroups.isEmpty && presentation.taskDrag.viewport.contains(point) ? .emptyChecklist : nil
    }

    private func beginWindowDrag(dismiss: (() -> Void)?, needsMouseUpPoll: Bool = true) {
        if let dismiss { dismissAfterDragClick = dismiss }
        if !isMovingWindow {
            guard let window else { return }
            landingTimer?.invalidate()
            landingTimer = nil
            dragStartOrigin = window.frame.origin
            lastDragMove = 0
        }
        guard needsMouseUpPoll else {
            windowDragTimer?.invalidate()
            windowDragTimer = nil
            return
        }
        guard windowDragTimer == nil else { return }
        // The Window Server may consume mouse-up. Resume on the default run loop once
        // the button is up and move notifications have settled.
        windowDragTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { [weak self] timer in
            let keepWaiting = MainActor.assumeIsolated {
                guard let self else { return false }
                let elapsed = ProcessInfo.processInfo.systemUptime - self.lastDragMove
                if NSEvent.pressedMouseButtons & 1 != 0 || elapsed < 1.0 / 60 { return true }
                self.finishWindowDrag()
                return false
            }
            if !keepWaiting { timer.invalidate() }
        }
    }

    private func finishWindowDrag(moved: Bool? = nil) {
        guard let dragStartOrigin, let window = window as? NotePanel else { return }
        windowDragTimer?.invalidate()
        windowDragTimer = nil
        let didMove = moved ?? (dragStartOrigin != window.frame.origin)
        let dismiss = dismissAfterDragClick
        self.dragStartOrigin = nil
        dismissAfterDragClick = nil
        if didMove {
            scheduleFrameSave()
            // Mouse-up, key-window changes and display reassignment can arrive on
            // different run-loop turns. Resolve the final state together.
            landingTimer = Timer.scheduledTimer(withTimeInterval: Self.landingDelay, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.finishWindowLanding() }
            }
            return
        }
        if moved == nil { window.focusFromClick() }
        dismiss?()
        let focused = window.isKeyWindow || NSApp.isActive
        if !focused, presentation.isFocused {
            note.finishRenaming()
            note.finishEditing()
        }
        setFocused(focused)
        if !isTransitioning {
            setWindowLayout(layout(showsEdges: presentation.showsEdges, showsTasks: presentation.showsTasks))
        }
    }

    private func finishWindowLanding() {
        guard let landingTimer else { return }
        landingTimer.invalidate()
        self.landingTimer = nil
        guard let window else { return }
        // The drag already established user intent. Key status can briefly be nil
        // while the app remains active, especially when crossing between displays.
        let focused = NSApp.isActive || window.isKeyWindow
        if !focused, presentation.isFocused {
            note.finishRenaming()
            note.finishEditing()
        }
        if focused != presentation.isFocused || isTransitioning {
            if focused, let display = screen(containing: window.frame) { lastRevealDisplay = display.frame }
            applyFocusImmediately(focused)
        } else {
            setWindowLayout(layout(showsEdges: presentation.showsEdges, showsTasks: presentation.showsTasks))
        }
    }

    private func saveFrame() {
        frameSaveTimer?.invalidate()
        frameSaveTimer = nil
        guard !isUpdatingFrame, let window else { return }
        defaults.set(NSStringFromRect(noteFrame(in: window.frame)), forKey: Self.frameKey)
    }

    private func setFocused(_ focused: Bool) {
        guard presentation.isFocused != focused, !isSettlingWindow else { return }
        let display = window.flatMap { screen(containing: $0.frame)?.frame }
        let isFirstRevealOnDisplay = focused && display != nil && display != lastRevealDisplay
        if focused, !presentation.isCollapsed, let display { lastRevealDisplay = display }
        if presentation.isCollapsed {
            presentation.isFocused = focused
        } else if isPresentingInitialWindow || isFirstRevealOnDisplay {
            // Resize and reveal in one update on the first focus after a display
            // change, while the window is still settling into its new backing scale.
            applyFocusImmediately(focused)
        } else {
            presentation.isFocused = focused
            transition(showsEdges: focused, showsTasks: true)
        }
    }

    private func applyFocusImmediately(_ focused: Bool) {
        transitionID += 1
        isTransitioning = false
        let showsTasks = !presentation.isCollapsed
        let showsEdges = focused && showsTasks
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            if presentation.isFocused != focused { presentation.isFocused = focused }
            if presentation.showsTasks != showsTasks { presentation.showsTasks = showsTasks }
            if presentation.showsEdges != showsEdges { presentation.showsEdges = showsEdges }
            setWindowLayout(layout(showsEdges: showsEdges, showsTasks: showsTasks))
        }
    }

    private func toggleCollapse() {
        guard note.finishRenaming(), note.finishEditing() else { return }
        presentation.isCollapsed.toggle()
        transition(showsEdges: presentation.isFocused && !presentation.isCollapsed,
                   showsTasks: !presentation.isCollapsed)
    }

    private func transition(showsEdges: Bool, showsTasks: Bool) {
        transitionID += 1
        let id = transitionID
        isTransitioning = true
        let current = presentation.windowLayout
        let needsSpace = (showsEdges && current.top == 0) || (showsTasks && current.isCompact)
        if needsSpace {
            setWindowLayout(layout(showsEdges: showsEdges, showsTasks: showsTasks))
            // Let AppKit lay out the larger transparent window before animating its contents.
            DispatchQueue.main.async { [weak self] in
                self?.animate(showsEdges: showsEdges, showsTasks: showsTasks, id: id)
            }
        } else {
            animate(showsEdges: showsEdges, showsTasks: showsTasks, id: id)
        }
    }

    private func animate(showsEdges: Bool, showsTasks: Bool, id: Int) {
        guard transitionID == id else { return }
        var transaction = Transaction(animation: Self.revealAnimation)
        transaction[NoteRevealTransitionKey.self] = true
        transaction.addAnimationCompletion(criteria: .logicallyComplete) { [weak self] in
            guard let self, self.transitionID == id else { return }
            self.isTransitioning = false
            self.setWindowLayout(self.layout(showsEdges: showsEdges, showsTasks: showsTasks))
        }
        withTransaction(transaction) {
            if presentation.showsEdges != showsEdges { presentation.showsEdges = showsEdges }
            if presentation.showsTasks != showsTasks { presentation.showsTasks = showsTasks }
        }
    }

    private func layout(showsEdges: Bool, showsTasks: Bool) -> NotePresentation.WindowLayout {
        if !showsTasks { return .init(isCompact: true) }
        if !showsEdges { return .init() }
        return .init(top: NotePresentation.toolbarHeight - NotePresentation.toolbarRestHeight, bottom: footerHeight)
    }

    private func resizeFooter(to height: CGFloat) {
        guard height > 0, height != footerHeight else { return }
        footerHeight = height
        if presentation.showsEdges, !isTransitioning {
            setWindowLayout(layout(showsEdges: true, showsTasks: true))
        }
    }

    private func setWindowLayout(_ layout: NotePresentation.WindowLayout) {
        guard let panel = window as? NotePanel, !isSettlingWindow,
              presentation.windowLayout != layout else { return }
        let base = noteFrame(in: panel.frame)
        var target = base
        if layout.isCompact {
            expandedHeight = base.height
            target.size.height = NotePresentation.collapsedHeight
            target.origin.y = base.maxY - collapsedTopOffset - target.height
        } else {
            target.size.height += layout.top + layout.bottom
            target.origin.y -= layout.bottom
        }

        panel.isAdjustingNoteFrame = true
        defer { panel.isAdjustingNoteFrame = false }
        presentation.windowLayout = layout
        panel.isCompact = layout.isCompact
        let minimum = clampedWindowSize(.zero)
        if panel.minSize != minimum { panel.minSize = minimum }
        if panel.contentMinSize != minimum { panel.contentMinSize = minimum }
        let maximum = NSSize(width: CGFloat.greatestFiniteMagnitude,
                             height: layout.isCompact ? NotePresentation.collapsedHeight : CGFloat.greatestFiniteMagnitude)
        if panel.maxSize != maximum { panel.maxSize = maximum }
        panel.setFrame(target, display: false, animate: false)
    }

    private func noteFrame(in frame: NSRect) -> NSRect {
        let layout = presentation.windowLayout
        if layout.isCompact {
            let top = frame.maxY + collapsedTopOffset
            return NSRect(x: frame.minX, y: top - expandedHeight, width: frame.width, height: expandedHeight)
        }
        return NSRect(x: frame.minX, y: frame.minY + layout.bottom,
                      width: frame.width, height: frame.height - layout.top - layout.bottom)
    }

    private var collapsedTopOffset: CGFloat {
        NotePresentation.toolbarRestHeight - NotePresentation.collapsedHeaderOffset
    }

    private func clampedWindowSize(_ size: NSSize) -> NSSize {
        let layout = presentation.windowLayout
        let minimumHeight = Self.minimumSize.height + layout.top + layout.bottom
        return NSSize(width: max(size.width, Self.minimumSize.width),
                      height: layout.isCompact ? NotePresentation.collapsedHeight : max(size.height, minimumHeight))
    }

    private func restoreFrame(of panel: NSPanel) {
        guard let saved = defaults.string(forKey: Self.frameKey) else {
            panel.center()
            return
        }

        let frame = NSRectFromString(saved)
        guard !frame.isEmpty, let screen = screen(containing: frame) else {
            panel.center()
            return
        }

        let bounds = screen.visibleFrame
        let size = Self.clampedSize(NSSize(width: min(frame.width, bounds.width),
                                          height: min(frame.height, bounds.height)))
        let x = max(bounds.minX, min(frame.minX, bounds.maxX - size.width))
        let y = max(bounds.minY, min(frame.maxY - size.height, bounds.maxY - size.height))
        panel.setFrame(NSRect(x: x, y: y, width: size.width, height: size.height), display: false)
    }

    private func screen(containing frame: CGRect) -> NSScreen? {
        NSScreen.screens.filter { $0.visibleFrame.intersects(frame) }.max {
            let first = $0.visibleFrame.intersection(frame)
            let second = $1.visibleFrame.intersection(frame)
            return first.width * first.height < second.width * second.height
        }
    }

    private static func clampedSize(_ size: NSSize) -> NSSize {
        NSSize(width: max(size.width, minimumSize.width), height: max(size.height, minimumSize.height))
    }
}
