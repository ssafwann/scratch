import AppKit
import SwiftUI

struct NoteToolbar: View {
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
            button(isPinned ? "pin-filled" : "pin", label: isPinned ? "Unpin Note" : "Pin Note", action: togglePin)
            button("x", label: "Close", action: close)
        }
        .padding(.horizontal, NotePresentation.contentPadding - 2)
        .environment(\.colorScheme, isDark ? .dark : .light)
    }

    private var completedMenu: some View {
        Menu {
            Toggle("Hide completed", isOn: completedBinding(.hide))
            Toggle("Move completed to bottom", isOn: completedBinding(.moveToBottom))
        } label: {
            Image(nsImage: filterIcon)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .modifier(ToolbarHitArea(accent: palette.accent))
        .accessibilityLabel("Completed tasks")
        .help("Completed tasks")
    }

    private var filterIcon: NSImage {
        let tint = NSColor(palette.accent)
        return NSImage(size: NSSize(width: 14, height: 14), flipped: false) { rect in
            guard let source = NSImage(named: "list-filter") else { return false }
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

    private func button(_ name: String, label: String, size: CGFloat = 14, opacity: Double = 1,
                        action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(name)
                .resizable()
                .renderingMode(.template)
                .foregroundStyle(palette.accent.opacity(opacity))
                .frame(width: size, height: size)
                .modifier(ToolbarHitArea(accent: palette.accent))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .help(label)
    }
}

private struct ToolbarHitArea: ViewModifier {
    let accent: Color
    @State private var isHovered = false

    func body(content: Content) -> some View {
        content
            .frame(width: 24, height: 24)
            .background(accent.opacity(isHovered ? 0.1 : 0), in: RoundedRectangle(cornerRadius: 5))
            .contentShape(Rectangle())
            .onHover { isHovered = $0 }
    }
}
