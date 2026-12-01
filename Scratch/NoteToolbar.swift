import AppKit
import SwiftUI

struct NoteToolbar: View {
    fileprivate static let buttonSize: CGFloat = 24
    private static let iconSize: CGFloat = 16

    let note: NoteTasks
    let palette: NotePalette
    let isDark: Bool
    let isPinned: Bool
    let showsChecklistOptions: Bool
    let toggleAppearance: () -> Void
    let toggleChecklistOptions: () -> Void
    let toggleCollapse: () -> Void
    let togglePin: () -> Void
    let close: () -> Void
    let reportDragFrame: (CGRect) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let iconInset = NotePresentation.contentPadding - (Self.buttonSize - Self.iconSize) / 2
        HStack(spacing: 6) {
            themeButton
            checklistOptionsButton
            if note.hasCompletedTasks {
                button("wand-sparkles", label: "Clear completed tasks", action: note.clearCompleted)
            }
            Spacer()
                .frame(height: Self.buttonSize)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(TaskDrag.coordinateSpace)) }
                    action: { reportDragFrame($0) }
            button("chevron-up", label: "Collapse Note", action: toggleCollapse)
            button(isPinned ? "pin-filled" : "pin", label: isPinned ? "Unpin Note" : "Pin Note",
                   size: 14, action: togglePin)
            button("x", label: "Close", action: close)
        }
        // Align the outside glyphs with the dividers, including the SVG margins.
        .padding(.leading, iconInset - 1)
        .padding(.trailing, iconInset - 3)
        .environment(\.colorScheme, isDark ? .dark : .light)
    }

    private var themeButton: some View {
        let label = isDark ? "Switch to light mode" : "Switch to dark mode"
        return Button(action: toggleAppearance) {
            ZStack {
                themeIcon("sun", visible: isDark, hiddenAngle: -90)
                themeIcon("moon", visible: !isDark, hiddenAngle: 90)
            }
            .frame(width: Self.iconSize, height: Self.iconSize)
            .accessibilityHidden(true)
        }
        .buttonStyle(ToolbarButtonStyle())
        .accessibilityLabel(label)
        .help(label)
    }

    private func themeIcon(_ name: String, visible: Bool, hiddenAngle: Double) -> some View {
        toolbarIcon(name)
            .animation(reduceMotion ? nil : NoteAppearance.ease(duration: 0.30)) { icon in
                icon.rotationEffect(.degrees(visible ? 0 : hiddenAngle))
                    .scaleEffect(visible ? 1 : 0.4)
            }
            .animation(reduceMotion ? nil : NoteAppearance.ease(duration: 0.25)) { icon in
                icon.opacity(visible ? 1 : 0)
            }
    }

    private var checklistOptionsButton: some View {
        Button(action: toggleChecklistOptions) {
            toolbarIcon("list-checks")
        }
        .buttonStyle(ToolbarButtonStyle())
        .accessibilityLabel("Completed tasks")
        .accessibilityValue(showsChecklistOptions ? "Expanded" : "Collapsed")
        .help("Completed tasks")
        .anchorPreference(key: ChecklistOptionsAnchor.self, value: .bounds) { $0 }
    }

    private func toolbarIcon(_ name: String, size: CGFloat = Self.iconSize) -> some View {
        let offset: CGSize = switch name {
        case "moon": CGSize(width: 0.5, height: -0.5)
        case "pin", "pin-filled": CGSize(width: 0, height: 0.5)
        default: .zero
        }
        return Image(name)
            .resizable()
            .renderingMode(.template)
            .foregroundStyle(palette.accent)
            .frame(width: size, height: size)
            .offset(offset)
    }

    private func button(_ name: String, label: String, size: CGFloat = Self.iconSize,
                        action: @escaping () -> Void) -> some View {
        Button(action: action) {
            toolbarIcon(name, size: size)
        }
        .buttonStyle(ToolbarButtonStyle())
        .accessibilityLabel(label)
        .help(label)
    }
}

private struct ToolbarButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.modifier(ToolbarButtonFeedback(isPressed: configuration.isPressed))
    }
}

private struct ToolbarButtonFeedback: ViewModifier {
    let isPressed: Bool

    @State private var isHovered = false

    func body(content: Content) -> some View {
        let tintOpacity = isPressed ? 0.70 : (isHovered ? 1 : 0.85)
        return content
            .opacity(tintOpacity)
            .frame(width: NoteToolbar.buttonSize, height: NoteToolbar.buttonSize)
            .contentShape(Rectangle())
            .onHover { isHovered = $0 }
    }
}
