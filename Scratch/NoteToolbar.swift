import AppKit
import SwiftUI

struct NoteToolbar: View {
    private static let iconSize: CGFloat = 16

    let note: NoteTasks
    let palette: NotePalette
    let isDark: Bool
    let isPinned: Bool
    let toggleAppearance: () -> Void
    let toggleCollapse: () -> Void
    let togglePin: () -> Void
    let close: () -> Void
    let reportDragFrame: (CGRect) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 6) {
            themeButton
            completedMenu
            if note.hasCompletedTasks {
                button("wand-sparkles", label: "Clear completed tasks", opacity: 0.75, action: note.clearCompleted)
            }
            Spacer()
                .frame(height: 24)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(TaskDrag.coordinateSpace)) }
                    action: { reportDragFrame($0) }
            button("chevron-up", label: "Collapse Note", action: toggleCollapse)
            button(isPinned ? "pin-filled" : "pin", label: isPinned ? "Unpin Note" : "Pin Note",
                   size: 15, action: togglePin)
            button("x", label: "Close", action: close)
        }
        .padding(.horizontal, NotePresentation.contentPadding)
        .environment(\.colorScheme, isDark ? .dark : .light)
    }

    private var themeButton: some View {
        let label = isDark ? "Switch to light mode" : "Switch to dark mode"
        return Button(action: toggleAppearance) {
            ZStack {
                themeIcon("sun", visible: !isDark, hiddenAngle: -90)
                themeIcon("moon", visible: isDark, hiddenAngle: 90)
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

    private var completedMenu: some View {
        Menu {
            Toggle("Hide completed", isOn: completedBinding(.hide))
            Toggle("Move completed to bottom", isOn: completedBinding(.moveToBottom))
        } label: {
            Image(nsImage: filterIcon)
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(ToolbarButtonStyle())
        .fixedSize()
        .accessibilityLabel("Completed tasks")
        .help("Completed tasks")
    }

    private var filterIcon: NSImage {
        let tint = NSColor(palette.accent)
        let size = Self.iconSize
        let configuration = NSImage.SymbolConfiguration(pointSize: size, weight: .medium)
        return NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            guard let source = NSImage(systemSymbolName: "line.horizontal.3.decrease.circle",
                                       accessibilityDescription: nil)?.withSymbolConfiguration(configuration)
            else { return false }
            source.draw(in: rect)
            tint.setFill()
            rect.fill(using: .sourceAtop)
            return true
        }
    }

    private func completedBinding(_ option: NoteTasks.CompletedOption) -> Binding<Bool> {
        Binding(
            get: { note.completedOption(option) },
            set: { note.setCompletedOption(option, enabled: $0) }
        )
    }

    private func toolbarIcon(_ name: String, size: CGFloat = Self.iconSize, opacity: Double = 1) -> some View {
        Image(name)
            .resizable()
            .renderingMode(.template)
            .foregroundStyle(palette.accent.opacity(opacity))
            .frame(width: size, height: size)
    }

    private func button(_ name: String, label: String, size: CGFloat = Self.iconSize, opacity: Double = 1,
                        action: @escaping () -> Void) -> some View {
        Button(action: action) {
            toolbarIcon(name, size: size, opacity: opacity)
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
        let tintOpacity = isPressed ? 0.58 : (isHovered ? 0.70 : 1)
        return content
            .opacity(tintOpacity)
            .frame(width: 24, height: 24)
            .contentShape(Rectangle())
            .onHover { isHovered = $0 }
    }
}
