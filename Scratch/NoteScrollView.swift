import AppKit
import SwiftUI

private let noteScrollCoordinateSpace = "note scroll viewport"

struct NoteScrollView<Content: View>: View {
    let accent: Color
    let isCompact: Bool
    @ViewBuilder let content: () -> Content

    @State private var scroll = ChecklistScrollState()
    @Environment(TaskDrag.self) private var drag

    var body: some View {
        ScrollView {
            content()
                .background {
                    ScrollViewProbe(scroller: scroll).allowsHitTesting(false)
                }
                .onGeometryChange(for: CGRect.self) {
                    $0.frame(in: .named(noteScrollCoordinateSpace))
                } action: { scroll.updateContentFrame($0, tracksActivity: !isCompact) }
        }
        .coordinateSpace(name: noteScrollCoordinateSpace)
        .scrollIndicators(.never)
        .onHover { scroll.isHovered = $0 }
        .onChange(of: isCompact) { _, compact in
            if compact { scroll.stopActivity() }
        }
        .onDisappear { scroll.stopActivity() }
        .task(id: drag.isEdgeScrolling) {
            while drag.isEdgeScrolling, !Task.isCancelled {
                scroll.scroll(by: drag.edgeScrollStep)
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
        .overlay(alignment: .trailing) {
            if !isCompact {
                ChecklistScrollThumb(accent: accent, scroll: scroll)
                    .frame(width: 4)
                    .padding(.trailing, 3)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }
}

private struct ChecklistScrollThumb: View {
    let accent: Color
    let scroll: ChecklistScrollState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geometry in
            let viewportHeight = geometry.size.height
            let contentFrame = scroll.contentFrame
            let scrollRange = contentFrame.height - viewportHeight
            if scrollRange > 0.5, viewportHeight > 8 {
                let trackHeight = viewportHeight - 8
                let thumbHeight = min(trackHeight, max(16, trackHeight * viewportHeight / contentFrame.height))
                let progress = min(max(-contentFrame.minY / scrollRange, 0), 1)
                let isVisible = scroll.isHovered || scroll.isScrolling
                Capsule()
                    .fill(accent.opacity(0.45))
                    .frame(width: 4, height: thumbHeight)
                    .offset(y: 4 + progress * (trackHeight - thumbHeight))
                    .opacity(isVisible ? 1 : 0)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isVisible)
            }
        }
    }
}

private struct ScrollViewProbe: NSViewRepresentable {
    let scroller: ChecklistScrollState

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        scroller.view = view
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

@MainActor
@Observable
private final class ChecklistScrollState {
    private(set) var contentFrame = CGRect.zero
    private(set) var isScrolling = false
    var isHovered = false

    @ObservationIgnored weak var view: NSView?
    @ObservationIgnored private var hideTimer: Timer?

    func updateContentFrame(_ frame: CGRect, tracksActivity: Bool) {
        let moved = abs(frame.minY - contentFrame.minY) > 0.5
        contentFrame = frame
        guard tracksActivity, moved else { return }
        if !isScrolling { isScrolling = true }

        if let hideTimer {
            hideTimer.fireDate = Date(timeIntervalSinceNow: 0.65)
            return
        }

        let timer = Timer(timeInterval: 0.65, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.stopScrolling()
            }
        }
        timer.tolerance = 0.05
        hideTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func stopActivity() {
        stopScrolling()
        isHovered = false
    }

    private func stopScrolling() {
        hideTimer?.invalidate()
        hideTimer = nil
        isScrolling = false
    }

    func scroll(by delta: CGFloat) {
        guard let scrollView = view?.enclosingScrollView else { return }
        let clip = scrollView.contentView
        let bounds = clip.bounds
        let target = clip.constrainBoundsRect(bounds.offsetBy(dx: 0, dy: clip.isFlipped ? delta : -delta))
        guard target.origin != bounds.origin else { return }
        clip.scroll(to: target.origin)
        scrollView.reflectScrolledClipView(clip)
    }
}
