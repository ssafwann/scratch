import AppKit
import SwiftUI

struct NoteToolbar: View {
    private static let outlinedIconSize: CGFloat = 15

    @ObservedObject var note: NoteTasks
    let palette: NotePalette
    let isDark: Bool
    let isPinned: Bool
    let toggleAppearance: () -> Void
    let toggleCollapse: () -> Void
    let togglePin: () -> Void
    let close: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            button(isDark ? "sun" : "moon", label: isDark ? "Switch to light mode" : "Switch to dark mode",
                   action: toggleAppearance)
            completedMenu
            if note.hasCompletedTasks {
                button("wand-sparkles", label: "Clear completed tasks", opacity: 0.75, action: note.clearCompleted)
            }
            Spacer()
            button("chevron-up", label: "Collapse Note", size: 17, action: toggleCollapse)
            button(isPinned ? "pin-filled" : "pin", label: isPinned ? "Unpin Note" : "Pin Note",
                   size: isPinned ? 13 : Self.outlinedIconSize, action: togglePin)
            button("x", label: "Close", action: close)
        }
        .padding(.horizontal, NotePresentation.contentPadding)
        .environment(\.colorScheme, isDark ? .dark : .light)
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
        let size = Self.outlinedIconSize
        return NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            guard let source = NSImage(systemSymbolName: "line.horizontal.3.decrease.circle",
                                       accessibilityDescription: nil) else { return false }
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

    private func button(_ name: String, label: String, size: CGFloat = Self.outlinedIconSize, opacity: Double = 1,
                        action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(name)
                .resizable()
                .renderingMode(.template)
                .foregroundStyle(palette.accent.opacity(opacity))
                .frame(width: size, height: size)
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
