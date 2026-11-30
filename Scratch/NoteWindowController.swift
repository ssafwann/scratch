import AppKit
import SwiftUI

@MainActor
final class NotePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    var isAdjustingNoteFrame = false
    var isCompact = false
    var onCompactDoubleClick: (() -> Void)?
    var taskEditDismissal: ((NSPoint) -> (() -> Void)?)?
    private var dismissAfterClick: (() -> Void)?

    override func sendEvent(_ event: NSEvent) {
        if isCompact, event.type == .leftMouseDown,
           frameInWindow.insetBy(dx: NotePresentation.collapsedInset, dy: NotePresentation.collapsedInset)
            .contains(event.locationInWindow) {
            makeKey()
            if event.clickCount == 2 {
                onCompactDoubleClick?()
            } else {
                performDrag(with: event)
            }
            return
        }
        switch event.type {
        case .leftMouseDown:
            dismissAfterClick = taskEditDismissal?(event.locationInWindow)
        case .leftMouseDragged:
            dismissAfterClick = nil
        case .leftMouseUp:
            let dismiss = dismissAfterClick
            dismissAfterClick = nil
            super.sendEvent(event)
            // Let the clicked control receive the event before its row may move.
            if let dismiss { DispatchQueue.main.async { dismiss() } }
            return
        default:
            break
        }
        super.sendEvent(event)
    }

    private var frameInWindow: NSRect { NSRect(origin: .zero, size: frame.size) }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        // These frame changes extend an already positioned note around a fixed title.
        isAdjustingNoteFrame ? frameRect : super.constrainFrameRect(frameRect, to: screen)
    }
}

@MainActor
final class NoteWindowController: NSWindowController, NSWindowDelegate {
    private static let frameKey = "noteFrame"
    private static let pinnedKey = "notePinned"
    private static let frameSaveDelay: TimeInterval = 0.2
    private static let revealAnimation = Animation.timingCurve(0.25, 0.1, 0.25, 1, duration: 0.18)
    private static let defaultSize = NSSize(width: 320, height: 360)
    private static let minimumSize = NSSize(width: 280, height: 200)

    private let defaults: UserDefaults
    private let presentation: NotePresentation
    private let note: NoteTasks
    private let didClose: () -> Void
    private weak var hostingView: NSHostingView<NoteView>?
    private var panelLayout = NotePresentation.WindowLayout()
    private var frameSaveTimer: Timer?
    private var frameSaveDeadline: Date?
    private var focusRevealTimer: Timer?
    private var footerHeight = NotePresentation.footerHeight
    private var expandedHeight = defaultSize.height
    private var transitionID = 0
    private var isTransitioning = false
    private var isPresentingInitialWindow = true

    private var isUpdatingFrame: Bool { (window as? NotePanel)?.isAdjustingNoteFrame == true }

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
        panel.onCompactDoubleClick = { [weak self] in self?.toggleCollapse() }
        panel.taskEditDismissal = { [weak self] point in self?.taskEditDismissal(at: point) }
        panel.contentMinSize = Self.minimumSize
        panel.minSize = Self.minimumSize
        restoreFrame(of: panel)
    }

    func showInitialWindow() {
        guard let panel = window as? NotePanel else { return }
        // Let AppKit settle the initial key state before SwiftUI lays out the note.
        panel.alphaValue = 0
        panel.makeKeyAndOrderFront(nil)
        setWindowLayout(layout(showsEdges: panel.isKeyWindow, showsTasks: true))

        let hostingView = NSHostingView(rootView: NoteView(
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
        hostingView.autoresizingMask = []
        let container = NSView(frame: .zero)
        container.clipsToBounds = true
        container.addSubview(hostingView)
        panel.contentView = container
        self.hostingView = hostingView
        updateHostedFrame(baseSize: noteFrame(in: panel.frame).size)
        isPresentingInitialWindow = false
        panel.alphaValue = 1
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    func windowDidBecomeKey(_ notification: Notification) {
        setFocused(true)
    }

    func windowDidResignKey(_ notification: Notification) {
        note.finishRenaming()
        note.finishEditing()
        setFocused(false)
    }

    func windowDidMove(_ notification: Notification) {
        guard !isUpdatingFrame else { return }
        // Record the latest move without rescheduling the run-loop timer for every event.
        frameSaveDeadline = Date(timeIntervalSinceNow: Self.frameSaveDelay)
        if frameSaveTimer == nil { scheduleFrameSave(after: Self.frameSaveDelay) }
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        saveFrame()
    }

    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        clampedWindowSize(frameSize)
    }

    func windowDidResize(_ notification: Notification) {
        guard !isUpdatingFrame, let panel = window as? NotePanel else { return }
        let frame = panel.frame
        let size = clampedWindowSize(frame.size)
        if frame.size != size {
            // Window managers can set a frame without going through live resize.
            let correctedFrame = NSRect(x: frame.minX, y: frame.maxY - size.height,
                                        width: size.width, height: size.height)
            panel.isAdjustingNoteFrame = true
            panel.setFrame(correctedFrame, display: false)
            panel.isAdjustingNoteFrame = false
        }
        updateHostedFrame(baseSize: noteFrame(in: panel.frame).size)
        if !panel.inLiveResize { saveFrame() }
    }

    func windowWillClose(_ notification: Notification) {
        focusRevealTimer?.invalidate()
        focusRevealTimer = nil
        note.finishRenaming()
        note.finishEditing()
        saveFrame()
        DispatchQueue.main.async { [weak self] in self?.didClose() }
    }

    func selectList(at index: Int) {
        note.selectList(at: index)
    }

    func savePendingFrame() {
        if frameSaveDeadline != nil { saveFrame() }
    }

    private func togglePin() {
        presentation.isPinned.toggle()
        window?.level = presentation.isPinned ? .floating : .normal
        defaults.set(presentation.isPinned, forKey: Self.pinnedKey)
    }

    private func taskEditDismissal(at windowPoint: NSPoint) -> (() -> Void)? {
        guard let id = note.editingTaskID, let view = hostingView else { return nil }
        let point = view.convert(windowPoint, from: nil)
        let viewPoint = CGPoint(x: point.x, y: view.isFlipped ? point.y : view.bounds.height - point.y)
        guard !presentation.taskDrag.containsEditingPoint(viewPoint, for: id) else { return nil }
        return { [weak note] in
            guard let note, note.editingTaskID == id else { return }
            note.finishEditing()
        }
    }

    private func scheduleFrameSave(after delay: TimeInterval) {
        frameSaveTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let deadline = self.frameSaveDeadline else { return }
                let remaining = deadline.timeIntervalSinceNow
                if NSEvent.pressedMouseButtons & 1 != 0 {
                    self.scheduleFrameSave(after: Self.frameSaveDelay)
                } else if remaining > 0 {
                    self.scheduleFrameSave(after: remaining)
                } else {
                    self.saveFrame()
                }
            }
        }
    }

    private func saveFrame() {
        frameSaveTimer?.invalidate()
        frameSaveTimer = nil
        frameSaveDeadline = nil
        guard !isUpdatingFrame, let window else { return }
        defaults.set(NSStringFromRect(noteFrame(in: window.frame)), forKey: Self.frameKey)
    }

    private func setFocused(_ focused: Bool) {
        guard presentation.isFocused != focused else { return }
        focusRevealTimer?.invalidate()
        focusRevealTimer = nil
        if presentation.isCollapsed || isPresentingInitialWindow {
            presentation.isFocused = focused
            if isPresentingInitialWindow {
                setWindowLayout(layout(showsEdges: focused, showsTasks: true))
                presentation.showsEdges = focused
            }
        } else if NSEvent.pressedMouseButtons & 1 != 0 {
            // A pointer gesture can change focus while AppKit is moving the window.
            // Keep its hit bounds and backing surface steady until that gesture ends.
            presentation.isFocused = focused
            revealFocusAfterMouseUp()
        } else {
            transition(showsEdges: focused, showsTasks: true, focused: focused)
        }
    }

    private func revealFocusAfterMouseUp() {
        focusRevealTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { [weak self] timer in
            let isWaiting = MainActor.assumeIsolated {
                guard let self else { return false }
                guard NSEvent.pressedMouseButtons & 1 == 0 else { return true }
                self.focusRevealTimer = nil
                if !self.presentation.isCollapsed {
                    let focused = self.presentation.isFocused
                    if self.presentation.showsEdges != focused || self.isTransitioning {
                        self.transition(showsEdges: focused, showsTasks: true)
                    }
                }
                return false
            }
            if !isWaiting { timer.invalidate() }
        }
    }

    private func toggleCollapse() {
        guard note.finishRenaming(), note.finishEditing() else { return }
        presentation.isCollapsed.toggle()
        transition(showsEdges: presentation.isFocused && !presentation.isCollapsed,
                   showsTasks: !presentation.isCollapsed)
    }

    private func transition(showsEdges: Bool, showsTasks: Bool, focused: Bool? = nil) {
        transitionID += 1
        let id = transitionID
        isTransitioning = true
        let needsSpace = (showsEdges && panelLayout.top == 0) || (showsTasks && panelLayout.isCompact)
        if needsSpace {
            setWindowLayout(layout(showsEdges: showsEdges, showsTasks: showsTasks))
            if let focused { presentation.isFocused = focused }
            // Let AppKit lay out the larger transparent window before animating its contents.
            DispatchQueue.main.async { [weak self] in
                self?.animate(showsEdges: showsEdges, showsTasks: showsTasks, focused: nil, id: id)
            }
        } else {
            animate(showsEdges: showsEdges, showsTasks: showsTasks, focused: focused, id: id)
        }
    }

    private func animate(showsEdges: Bool, showsTasks: Bool, focused: Bool?, id: Int) {
        guard transitionID == id else { return }
        var transaction = Transaction(animation: Self.revealAnimation)
        transaction[NoteRevealTransitionKey.self] = true
        transaction.addAnimationCompletion(criteria: .logicallyComplete) { [weak self] in
            guard let self, self.transitionID == id else { return }
            self.isTransitioning = false
            self.setWindowLayout(self.layout(showsEdges: showsEdges, showsTasks: showsTasks))
        }
        withTransaction(transaction) {
            if let focused { presentation.isFocused = focused }
            if presentation.showsEdges != showsEdges { presentation.showsEdges = showsEdges }
            if presentation.showsTasks != showsTasks { presentation.showsTasks = showsTasks }
        }
    }

    private func layout(showsEdges: Bool, showsTasks: Bool) -> NotePresentation.WindowLayout {
        if !showsTasks { return .init(isCompact: true) }
        if !showsEdges { return .init() }
        return expandedLayout
    }

    private var expandedLayout: NotePresentation.WindowLayout {
        .init(top: NotePresentation.toolbarHeight - NotePresentation.toolbarRestHeight, bottom: footerHeight)
    }

    private func resizeFooter(to height: CGFloat) {
        guard height > 0, height != footerHeight else { return }
        footerHeight = height
        if !isTransitioning {
            setWindowLayout(layout(showsEdges: presentation.showsEdges, showsTasks: presentation.showsTasks))
        }
    }

    private func setWindowLayout(_ layout: NotePresentation.WindowLayout) {
        guard let panel = window as? NotePanel else { return }
        let hostedLayout = layout.isCompact ? layout : expandedLayout
        guard panelLayout != layout || presentation.windowLayout != hostedLayout else { return }
        let base = noteFrame(in: panel.frame)
        let resizePanel = panelLayout != layout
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
        panelLayout = layout
        if presentation.windowLayout != hostedLayout { presentation.windowLayout = hostedLayout }
        updateHostedFrame(baseSize: base.size)
        guard resizePanel else { return }
        panel.isCompact = layout.isCompact
        let minimum = clampedWindowSize(.zero)
        panel.minSize = minimum
        panel.contentMinSize = minimum
        panel.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude,
                               height: layout.isCompact ? NotePresentation.collapsedHeight : CGFloat.greatestFiniteMagnitude)
        // SwiftUI will redraw for windowLayout. Avoid forcing an intermediate display
        // pass while AppKit resizes the backing surface, especially just after a move.
        panel.setFrame(target, display: false, animate: false)
    }

    private func updateHostedFrame(baseSize: NSSize) {
        guard let hostingView else { return }
        let layout = presentation.windowLayout
        // Keep the SwiftUI viewport at its expanded size on focus changes. The native
        // window clips the hidden strips and still supplies the real mouse hit bounds.
        let size = NSSize(width: baseSize.width, height: layout.isCompact
                          ? NotePresentation.collapsedHeight : baseSize.height + layout.top + layout.bottom)
        let origin = NSPoint(x: 0, y: panelLayout.bottom - layout.bottom)
        if hostingView.frame.size != size { hostingView.setFrameSize(size) }
        if hostingView.frame.origin != origin { hostingView.setFrameOrigin(origin) }
    }

    private func noteFrame(in frame: NSRect) -> NSRect {
        let layout = panelLayout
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
        let layout = panelLayout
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
        guard !frame.isEmpty,
              let screen = NSScreen.screens.max(by: {
                  let first = $0.visibleFrame.intersection(frame)
                  let second = $1.visibleFrame.intersection(frame)
                  return first.width * first.height < second.width * second.height
              }),
              screen.visibleFrame.intersects(frame) else {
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

    private static func clampedSize(_ size: NSSize) -> NSSize {
        NSSize(width: max(size.width, minimumSize.width), height: max(size.height, minimumSize.height))
    }
}
