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
    static let resizeBorderMargin: CGFloat = 6

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    var isAdjustingNoteFrame = false
    var isCompact = false
    var onBackgroundDoubleClick: (() -> Void)?
    var taskEditDismissal: ((NSPoint) -> (() -> Void)?)?
    var dragRegion: ((NSPoint) -> WindowDragRegion?)?
    var onBeginWindowDrag: (((() -> Void)?) -> Void)?
    var onEndPointerDrag: ((Bool) -> Void)?
    var onFocusClick: (() -> Void)?
    var onEscape: (() -> Bool)?
    var onIdleTab: (() -> Bool)?
    var contentHistoryName: ((Bool) -> String?)?
    var onContentHistory: ((Bool) -> Void)?
    private var pointerDrag: PointerDrag?
    private var dragDisplayLink: CADisplayLink?
    private var pendingDragMove: DragMove?
    private var dismissAfterClick: (() -> Void)?
    private var shouldFocusOnMouseUp = false
    private var isSwallowingMouseSequence = false
    private var lastResizeBorderClickTime: TimeInterval = -.infinity
    private var didResizeDuringLastBorderClick = false

    override func performZoom(_ sender: Any?) {}
    override func zoom(_ sender: Any?) {}

    override func keyDown(with event: NSEvent) {
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if event.charactersIgnoringModifiers == "\t", modifiers.isEmpty, isKeyWindow,
           firstResponder === self || firstResponder === contentView, onIdleTab?() == true {
            return
        }
        super.keyDown(with: event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if isKeyWindow, event.charactersIgnoringModifiers?.lowercased() == "z",
           modifiers == .command || modifiers == [.command, .shift] {
            performHistory(redo: modifiers.contains(.shift))
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    private var activeTextEditor: NSTextView? {
        guard let editor = firstResponder as? NSTextView, editor.isEditable else { return nil }
        return editor
    }

    static func addHistoryItems(to menu: NSMenu) {
        let action = #selector(performHistoryMenuItem(_:))
        menu.addItem(withTitle: "Undo", action: action, keyEquivalent: "z")
        let redo = menu.addItem(withTitle: "Redo", action: action, keyEquivalent: "z")
        redo.tag = 1
        redo.keyEquivalentModifierMask = [.command, .shift]
        menu.addItem(.separator())
    }

    override func validateMenuItem(_ item: NSMenuItem) -> Bool {
        guard item.action == #selector(performHistoryMenuItem(_:)) else { return super.validateMenuItem(item) }
        let state = historyMenuTitle(redo: item.tag == 1)
        item.title = state.title
        return isKeyWindow && state.enabled
    }

    @objc private func performHistoryMenuItem(_ item: NSMenuItem) {
        if isKeyWindow { performHistory(redo: item.tag == 1) }
    }

    func historyMenuTitle(redo: Bool) -> (title: String, enabled: Bool) {
        let verb = redo ? "Redo" : "Undo"
        if let editor = activeTextEditor {
            guard !editor.hasMarkedText(), let history = editor.undoManager else { return (verb, false) }
            return (redo ? history.redoMenuItemTitle : history.undoMenuItemTitle,
                    redo ? history.canRedo : history.canUndo)
        }
        guard let name = contentHistoryName?(redo) else { return (verb, false) }
        return ("\(verb) \(name)", true)
    }

    func performHistory(redo: Bool) {
        if let editor = activeTextEditor {
            guard !editor.hasMarkedText(), let history = editor.undoManager else { return }
            editor.breakUndoCoalescing()
            if redo, history.canRedo { history.redo() }
            if !redo, history.canUndo { history.undo() }
        } else {
            onContentHistory?(redo)
        }
    }

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .keyDown where event.charactersIgnoringModifiers == "\u{1B}":
            if onEscape?() == true { return }
        case .leftMouseDown:
            isSwallowingMouseSequence = false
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
                    isSwallowingMouseSequence = true
                    focusFromClick()
                    onBackgroundDoubleClick?()
                } else {
                    pointerDrag = PointerDrag(start: desktopLocation(of: event), origin: frame.origin,
                                              screens: NSScreen.screens)
                    onBeginWindowDrag?(dismiss)
                }
                return
            }
            if isResizeBorderPoint(event.locationInWindow) {
                let now = ProcessInfo.processInfo.systemUptime
                let withinDoubleClick = !didResizeDuringLastBorderClick
                    && (now - lastResizeBorderClickTime) <= NSEvent.doubleClickInterval
                if event.clickCount >= 2 || withinDoubleClick {
                    dismissAfterClick = nil
                    isSwallowingMouseSequence = true
                    lastResizeBorderClickTime = now
                    return
                }
                let beforeSize = frame.size
                lastResizeBorderClickTime = now
                shouldFocusOnMouseUp = true
                super.sendEvent(event)
                didResizeDuringLastBorderClick = frame.size != beforeSize
                if didResizeDuringLastBorderClick {
                    shouldFocusOnMouseUp = false
                    dismissAfterClick = nil
                }
                return
            }
            shouldFocusOnMouseUp = true
        case .leftMouseDragged:
            if isSwallowingMouseSequence { return }
            shouldFocusOnMouseUp = false
            dismissAfterClick = nil
            if pointerDrag != nil {
                updateDragOrigin(with: event)
                return
            }
        case .leftMouseUp:
            if isSwallowingMouseSequence {
                isSwallowingMouseSequence = false
                return
            }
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
        pendingDragMove = nil
        pointerDrag = nil
    }

    func finishInterruptedPointerDrag() {
        isSwallowingMouseSequence = false
        guard let drag = pointerDrag else { return }
        placeDraggedWindow()
        cancelPointerDrag()
        onEndPointerDrag?(drag.didMove)
    }

    private func updateDragOrigin(with event: NSEvent) {
        guard var drag = pointerDrag, let origin = drag.targetOrigin(at: desktopLocation(of: event)) else { return }
        pointerDrag = drag
        let currentFrame = frame
        let targetFrame = NSRect(origin: origin, size: currentFrame.size)
        let destination = drag.screens.count > 1 ? dominantScreen(for: targetFrame, among: drag.screens) : nil
        let crossesDisplays = drag.screens.count > 1 && dominantScreen(for: currentFrame, among: drag.screens) !== destination
        pendingDragMove = DragMove(origin: origin, destination: destination, crossesDisplays: crossesDisplays)

        if dragDisplayLink == nil {
            startDragUpdates(on: screen ?? drag.screens.first)
        }
        if event.type == .leftMouseDragged, crossesDisplays, let dragDisplayLink {
            // Give AppKit the display change as soon as the note crosses.
            // Waiting for the old display's next refresh adds to the handoff cost.
            placeDraggedWindow(dragDisplayLink)
        }
    }

    private func startDragUpdates(on screen: NSScreen?) {
        let selector = #selector(placeDraggedWindow(_:))
        let link = screen?.displayLink(target: self, selector: selector)
            ?? displayLink(target: self, selector: selector)
        dragDisplayLink?.invalidate()
        dragDisplayLink = link
        link.add(to: .main, forMode: .common)
    }

    @objc private func placeDraggedWindow(_ link: CADisplayLink? = nil) {
        if let link, link !== dragDisplayLink { return }
        guard let move = pendingDragMove else { return }
        pendingDragMove = nil
        guard frame.origin != move.origin else { return }
        isAdjustingNoteFrame = true
        defer { isAdjustingNoteFrame = false }
        if move.crossesDisplays {
            // Let AppKit update the full frame at the display handoff, where a
            // position-only move can leave the note looking translucent.
            setFrame(NSRect(origin: move.origin, size: frame.size), display: false, animate: false)
            // Each display has its own refresh phase. Move with the display
            // showing the note, even when the two nominal refresh rates match.
            if link != nil, let destination = move.destination { startDragUpdates(on: destination) }
        } else {
            setFrameOrigin(move.origin)
        }
    }

    private func dominantScreen(for rect: NSRect, among screens: [NSScreen]) -> NSScreen? {
        var largestArea: CGFloat = 0
        var result: NSScreen?
        for screen in screens {
            let intersection = rect.intersection(screen.frame)
            let area = intersection.width * intersection.height
            if area > largestArea {
                largestArea = area
                result = screen
            }
        }
        return result
    }

    private func desktopLocation(of event: NSEvent) -> CGPoint {
        // Both APIs use the AppKit desktop coordinate space, with y increasing upward.
        event.cgEvent?.unflippedLocation ?? NSEvent.mouseLocation
    }

    private func isResizeBorderPoint(_ point: NSPoint) -> Bool {
        !NSRect(origin: .zero, size: frame.size)
            .insetBy(dx: Self.resizeBorderMargin, dy: Self.resizeBorderMargin)
            .contains(point)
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

private struct DragMove {
    let origin: NSPoint
    let destination: NSScreen?
    let crossesDisplays: Bool
}

private struct PointerDrag {
    let start: CGPoint
    let origin: NSPoint
    let screens: [NSScreen]
    private(set) var didMove = false

    mutating func targetOrigin(at pointer: CGPoint) -> NSPoint? {
        let dx = pointer.x - start.x
        let dy = pointer.y - start.y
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
    private static let revealAnimation = Animation.timingCurve(0.25, 0.1, 0.25, 1, duration: 0.18)
    private static let defaultSize = NSSize(width: 320, height: 360)
    private static let minimumSize = NSSize(width: 280, height: 200)

    private let defaults: UserDefaults
    private let presentation: NotePresentation
    private let note: NoteTasks
    private let shouldReduceMotion: () -> Bool
    private let didClose: () -> Void
    private var frameSaveTimer: Timer?
    private var isMovingWindow = false
    private var dismissAfterDragClick: (() -> Void)?
    private var footerHeight = NotePresentation.footerHeight
    private var expandedHeight = defaultSize.height
    private var transitionID = 0
    private var isTransitioning = false
    private var isPresentingInitialWindow = true
    private var awaitsInitialActivation = false

    private var isUpdatingFrame: Bool { (window as? NotePanel)?.isAdjustingNoteFrame == true }

    init(note: NoteTasks, defaults: UserDefaults = .standard,
         shouldReduceMotion: @escaping () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion },
         didClose: @escaping () -> Void) {
        self.note = note
        self.defaults = defaults
        self.shouldReduceMotion = shouldReduceMotion
        self.didClose = didClose
        let pinned = defaults.object(forKey: Self.pinnedKey) as? Bool ?? true
        presentation = NotePresentation(isPinned: pinned)

        let panel = NotePanel(
            contentRect: NSRect(origin: .zero, size: Self.defaultSize),
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView, .nonactivatingPanel],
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
        // The custom header gesture owns the move. Leaving the native title-bar
        // drag enabled lets the Window Server move the same panel independently.
        panel.isMovable = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.onBackgroundDoubleClick = { [weak self] in self?.toggleCollapse() }
        panel.taskEditDismissal = { [weak self] point in self?.taskEditDismissal(at: point) }
        panel.dragRegion = { [weak self] point in self?.dragRegion(at: point) }
        panel.onBeginWindowDrag = { [weak self] dismiss in
            self?.isMovingWindow = true
            self?.dismissAfterDragClick = dismiss
        }
        panel.onEndPointerDrag = { [weak self] moved in self?.finishWindowDrag(moved: moved) }
        panel.onFocusClick = { [weak self] in self?.setFocused(true) }
        panel.onEscape = { [weak self] in
            guard let self, self.presentation.showsChecklistOptions else { return false }
            self.presentation.showsChecklistOptions = false
            return true
        }
        panel.onIdleTab = { [weak self] in
            guard let self, presentation.isFocused, !presentation.isCollapsed,
                  !presentation.showsChecklistOptions, !note.isRenaming, note.editingTaskID == nil else { return false }
            presentation.requestFooterFocus()
            return true
        }
        panel.contentHistoryName = { [weak self] redo in self?.note.historyActionName(redo: redo) }
        panel.onContentHistory = { [weak self] redo in self?.note.applyHistory(redo: redo) }
        panel.contentMinSize = Self.minimumSize
        panel.minSize = Self.minimumSize
        restoreFrame(of: panel)
        expandedHeight = panel.frame.height
    }

    func showInitialWindow(launch: ScratchLaunch) {
        guard let panel = window as? NotePanel else { return }
        // Let AppKit settle the initial key state before SwiftUI lays out the note.
        panel.alphaValue = 0
        switch launch {
        case .manual:
            NSApp.activate()
            panel.makeKeyAndOrderFront(nil)
        case .login:
            awaitsInitialActivation = true
            panel.orderFront(nil)
        }

        let hostingView = NoteHostingView(rootView: NoteView(
            presentation: presentation,
            note: note,
            togglePin: { [weak self] in self?.togglePin() },
            close: { [weak self] in self?.requestClose() },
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
        if !isPresentingInitialWindow, NSEvent.pressedMouseButtons & 1 != 0,
           let panel = window as? NotePanel,
           let event = NSApp.currentEvent, event.window === panel, event.type == .leftMouseDown, event.clickCount == 1,
           panel.windowDragRegion(at: event.locationInWindow) != nil {
            // The panel gets the rest of this gesture. A press on the handle is
            // ambiguous until it becomes a drag or is released as a click.
            return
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
        // A mouse-up can go to another app after activation changes mid-drag.
        (window as? NotePanel)?.finishInterruptedPointerDrag()
        if presentation.isFocused { resignFocus() }
    }

    func applicationDidBecomeActive() {
        guard awaitsInitialActivation else { return }
        awaitsInitialActivation = false
        if window?.isKeyWindow == false { window?.makeKeyAndOrderFront(nil) }
    }

    private func resignFocus() {
        guard !isMovingWindow else { return }
        note.finishRenaming()
        note.finishEditing()
        setFocused(false)
    }

    func windowDidMove(_ notification: Notification) {
        guard !isUpdatingFrame, !isMovingWindow else { return }
        scheduleFrameSave()
    }

    private func scheduleFrameSave() {
        // Keep frame serialization and preferences updates out of the drag loop.
        if let frameSaveTimer {
            frameSaveTimer.fireDate = Date(timeIntervalSinceNow: Self.frameSaveDelay)
        } else {
            let timer = Timer.scheduledTimer(withTimeInterval: Self.frameSaveDelay, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.frameSaveTimer = nil
                    if !self.isMovingWindow {
                        self.saveFrame()
                    } else {
                        self.scheduleFrameSave()
                    }
                }
            }
            timer.tolerance = 0.05
            frameSaveTimer = timer
        }
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        saveFrame()
    }

    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        clampedWindowSize(frameSize)
    }

    func windowShouldZoom(_ window: NSWindow, toFrame newFrame: NSRect) -> Bool {
        false
    }

    func windowDidResize(_ notification: Notification) {
        guard !isUpdatingFrame, !isMovingWindow, let window = window as? NotePanel else { return }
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
        let layout = presentation.windowLayout
        if !layout.isCompact {
            let height = size.height - layout.top - layout.bottom
            if window.inLiveResize || abs(height - expandedHeight) > 1 { expandedHeight = height }
        }
        if !window.inLiveResize { scheduleFrameSave() }
    }

    func requestClose() {
        if prepareToClose() { window?.close() }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        prepareToClose()
    }

    func prepareToClose() -> Bool {
        guard note.prepareToClose() else {
            let alert = NSAlert()
            alert.messageText = "Scratch couldn’t save your changes."
            alert.informativeText = note.errorMessage ?? "Try closing again after resolving the database error."
            alert.runModal()
            return false
        }
        return true
    }

    func windowWillClose(_ notification: Notification) {
        (window as? NotePanel)?.cancelPointerDrag()
        isMovingWindow = false
        saveFrame()
        DispatchQueue.main.async { [weak self] in self?.didClose() }
    }

    func selectList(at index: Int) {
        note.selectList(at: index)
    }

    func savePendingFrame() {
        if frameSaveTimer != nil || isMovingWindow { saveFrame() }
    }

    private func togglePin() {
        presentation.isPinned.toggle()
        window?.level = presentation.isPinned ? .floating : .normal
        defaults.set(presentation.isPinned, forKey: Self.pinnedKey)
    }

    private func taskEditDismissal(at windowPoint: NSPoint) -> (() -> Void)? {
        guard !presentation.showsChecklistOptions,
              let id = note.editingTaskID, let groupID = note.editingGroupID,
              let view = window?.contentView else { return nil }
        let point = view.convert(windowPoint, from: nil)
        let viewPoint = CGPoint(x: point.x, y: view.isFlipped ? point.y : view.bounds.height - point.y)
        guard !presentation.taskDrag.keepsEditing(at: viewPoint, groupID: groupID,
                                                  visibleGroups: note.visibleGroups) else { return nil }
        return { [weak note] in
            guard let note, note.editingTaskID == id else { return }
            note.finishEditing()
        }
    }

    private func dragRegion(at windowPoint: NSPoint) -> WindowDragRegion? {
        guard !presentation.showsChecklistOptions, let view = window?.contentView else { return nil }
        let converted = view.convert(windowPoint, from: nil)
        let point = CGPoint(x: converted.x, y: view.isFlipped ? converted.y : view.bounds.height - converted.y)
        let margin = NotePanel.resizeBorderMargin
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

    private func finishWindowDrag(moved: Bool) {
        guard isMovingWindow, let window else { return }
        isMovingWindow = false
        let dismiss = dismissAfterDragClick
        dismissAfterDragClick = nil

        if moved {
            scheduleFrameSave()
            // A move carries the note already on screen. Only a click should
            // reveal its controls. If the app lost focus mid-drag, reconcile
            // that loss without resizing an animating window at the drop.
            let lostFocus = presentation.isFocused && !NSApp.isActive && !window.isKeyWindow
            if lostFocus {
                note.finishRenaming()
                note.finishEditing()
            }
            if lostFocus || isTransitioning {
                applyFocusImmediately(presentation.isFocused && !lostFocus)
            }
        } else {
            dismiss?()
            setFocused(window.isKeyWindow || NSApp.isActive)
        }
        if !isTransitioning {
            setWindowLayout(layout(showsEdges: presentation.showsEdges, showsTasks: presentation.showsTasks))
        }
    }

    private func saveFrame() {
        frameSaveTimer?.invalidate()
        frameSaveTimer = nil
        guard !isUpdatingFrame, let window else { return }
        let savedFrame = NSStringFromRect(noteFrame(in: window.frame))
        if defaults.string(forKey: Self.frameKey) != savedFrame {
            defaults.set(savedFrame, forKey: Self.frameKey)
        }
    }

    private func setFocused(_ focused: Bool) {
        guard presentation.isFocused != focused, !isMovingWindow else { return }
        if presentation.isCollapsed {
            presentation.isFocused = focused
        } else if isPresentingInitialWindow {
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
        guard note.finishActiveEditor() else { return }
        presentation.isCollapsed.toggle()
        transition(showsEdges: presentation.isFocused && !presentation.isCollapsed,
                   showsTasks: !presentation.isCollapsed)
    }

    private func transition(showsEdges: Bool, showsTasks: Bool) {
        if shouldReduceMotion() {
            applyFocusImmediately(presentation.isFocused)
            return
        }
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
        guard height > 0 else { return }
        // The single-line footer has a fixed design height. Its fractional
        // padding can round differently on 1× and Retina displays.
        let singleLineHeight = NotePresentation.footerHeight
        let measuredHeight = abs(height - singleLineHeight) <= 1 ? singleLineHeight : height
        guard abs(measuredHeight - footerHeight) > 1 else { return }
        footerHeight = measuredHeight
        if presentation.showsEdges, !isTransitioning {
            setWindowLayout(layout(showsEdges: true, showsTasks: true))
        }
    }

    private func setWindowLayout(_ layout: NotePresentation.WindowLayout) {
        guard let panel = window as? NotePanel, !isMovingWindow,
              presentation.windowLayout != layout else { return }
        let base = noteFrame(in: panel.frame)
        var target = base
        if layout.isCompact {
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
        // AppKit can round the resized frame to backing pixels. Keep the base
        // height from the last user resize so reveals cannot accumulate that rounding.
        let top = frame.maxY - layout.top
        return NSRect(x: frame.minX, y: top - expandedHeight, width: frame.width, height: expandedHeight)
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
        let savedScreen = screen(containing: frame)
        guard !frame.isEmpty, let screen = savedScreen ?? panel.screen ?? NSScreen.main else {
            panel.center()
            return
        }

        let bounds = screen.visibleFrame
        let size = Self.clampedSize(NSSize(width: min(frame.width, bounds.width),
                                          height: min(frame.height, bounds.height)))
        let origin = savedScreen != nil
            ? NSPoint(x: frame.minX, y: frame.maxY - size.height)
            : NSPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2)
        let x = max(bounds.minX, min(origin.x, bounds.maxX - size.width))
        let y = max(bounds.minY, min(origin.y, bounds.maxY - size.height))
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

#if SCRATCH_APPKIT_TESTS
// The foreground AppKit fixture drives controller inputs at exact transition stages.
extension NoteWindowController {
    var edgeNote: NoteTasks { note }
    var edgePresentation: NotePresentation { presentation }
    var edgeIsTransitioning: Bool { isTransitioning }
    var edgeIsMovingWindow: Bool { isMovingWindow }
    var edgeFooterHeight: CGFloat { footerHeight }
    var edgeSavedFrame: NSRect? { defaults.string(forKey: Self.frameKey).map(NSRectFromString) }

    func edgeApplyFocusImmediately(_ focused: Bool) { applyFocusImmediately(focused) }
    func edgeSetFocused(_ focused: Bool) { setFocused(focused) }
    func edgeToggleCollapse() { toggleCollapse() }
    func edgeResizeFooter(to height: CGFloat) { resizeFooter(to: height) }
    func edgeSaveFrame() { saveFrame() }
}

extension NotePanel {
    var edgeDragIsIdle: Bool {
        pointerDrag == nil && pendingDragMove == nil && dragDisplayLink == nil
    }

    var edgeDragDidMove: Bool { pointerDrag?.didMove == true }
}
#endif
