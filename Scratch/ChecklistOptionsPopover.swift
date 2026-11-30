import AppKit
import SwiftUI

struct ChecklistOptionsAnchor: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil

    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = nextValue() ?? value
    }
}

struct ChecklistOptionsOverlay: View {
    let anchor: Anchor<CGRect>
    let note: NoteTasks
    let palette: NotePalette
    let dismiss: () -> Void

    private let width: CGFloat = 234
    private let sideInset: CGFloat = 12

    var body: some View {
        GeometryReader { geometry in
            let button = geometry[anchor]
            let left = min(max(sideInset, button.midX - width / 2), geometry.size.width - width - sideInset)

            ZStack(alignment: .topLeading) {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture(perform: dismiss)
                    .accessibilityHidden(true)

                ChecklistOptionsPopover(note: note, palette: palette, arrowX: button.midX - left)
                    .frame(width: width)
                    .offset(x: left, y: button.maxY + 2)
            }
        }
    }
}

private struct ChecklistOptionsPopover: View {
    let note: NoteTasks
    let palette: NotePalette
    let arrowX: CGFloat

    private var surface: Color {
        let paper = NSColor(palette.paper)
        return Color(nsColor: paper.blended(withFraction: 0.065, of: NSColor(palette.accent)) ?? paper)
    }

    var body: some View {
        let outline = ChecklistPopoverOutline(arrowX: arrowX)
        VStack(spacing: 0) {
            option("Hide completed", .hide)
            option("Move completed to bottom", .moveToBottom)
        }
        .toggleStyle(ChecklistSwitchStyle(palette: palette))
        .font(.system(size: 13))
        .foregroundStyle(palette.ink)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .padding(.top, ChecklistPopoverOutline.arrowHeight)
        .background {
            outline.fill(surface)
                .shadow(color: .black.opacity(0.18), radius: 8, x: 0, y: 3)
                .contentShape(outline)
                .onTapGesture { } // Keep padding clicks inside the popover.
        }
        .overlay {
            outline.stroke(palette.accent.opacity(0.24), lineWidth: 1)
                .allowsHitTesting(false)
        }
    }

    private func option(_ title: String, _ option: NoteTasks.CompletedOption) -> some View {
        Toggle(title, isOn: Binding(
            get: { note.completedOption(option) },
            set: { note.setCompletedOption(option, enabled: $0) }
        ))
    }
}

private struct ChecklistSwitchStyle: ToggleStyle {
    let palette: NotePalette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            HStack(spacing: 0) {
                configuration.label
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.trailing, 12)
                Spacer(minLength: 0)
                Capsule()
                    .fill(palette.accent.opacity(configuration.isOn ? 1 : 0.24))
                    .frame(width: 26, height: 14)
                    .overlay {
                        Circle()
                            .fill(configuration.isOn ? palette.paper : palette.accent.opacity(0.65))
                            .frame(width: 10, height: 10)
                            .offset(x: configuration.isOn ? 6 : -6)
                    }
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.14), value: configuration.isOn)
            }
            .frame(height: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }
                .toggleStyle(.switch)
        }
    }
}

private struct ChecklistPopoverOutline: Shape {
    static let arrowHeight: CGFloat = 6
    let arrowX: CGFloat

    func path(in rect: CGRect) -> Path {
        let radius: CGFloat = 8
        let halfArrowWidth: CGFloat = 5
        let body = CGRect(x: rect.minX, y: rect.minY + Self.arrowHeight,
                          width: rect.width, height: rect.height - Self.arrowHeight)
        let tip = rect.minX + min(max(arrowX, radius + halfArrowWidth), rect.width - radius - halfArrowWidth)

        var path = Path()
        path.move(to: CGPoint(x: body.minX + radius, y: body.minY))
        path.addLine(to: CGPoint(x: tip - halfArrowWidth, y: body.minY))
        path.addLine(to: CGPoint(x: tip, y: rect.minY))
        path.addLine(to: CGPoint(x: tip + halfArrowWidth, y: body.minY))
        path.addLine(to: CGPoint(x: body.maxX - radius, y: body.minY))
        path.addQuadCurve(to: CGPoint(x: body.maxX, y: body.minY + radius),
                          control: CGPoint(x: body.maxX, y: body.minY))
        path.addLine(to: CGPoint(x: body.maxX, y: body.maxY - radius))
        path.addQuadCurve(to: CGPoint(x: body.maxX - radius, y: body.maxY),
                          control: CGPoint(x: body.maxX, y: body.maxY))
        path.addLine(to: CGPoint(x: body.minX + radius, y: body.maxY))
        path.addQuadCurve(to: CGPoint(x: body.minX, y: body.maxY - radius),
                          control: CGPoint(x: body.minX, y: body.maxY))
        path.addLine(to: CGPoint(x: body.minX, y: body.minY + radius))
        path.addQuadCurve(to: CGPoint(x: body.minX + radius, y: body.minY),
                          control: CGPoint(x: body.minX, y: body.minY))
        path.closeSubpath()
        return path
    }
}
