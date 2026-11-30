import ScratchData
import SwiftUI

struct TaskRow: View {
    static let subtaskIndent: CGFloat = 24
    static let checkboxSize: CGFloat = 15
    static let leadingIconColumnWidth = checkboxSize + TaskActionIcon.textGap
    private static let firstLineOpticalOffset: CGFloat = 1

    let task: NoteTask
    @ObservedObject var note: NoteTasks
    let palette: NotePalette
    let isFocused: Bool
    let hasCompletedSubtasks: Bool

    @State private var isHovered = false
    @State private var isCheckboxHovered = false
    @Environment(TaskDrag.self) private var drag
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var completionAnimation: Animation? {
        reduceMotion ? nil : .easeInOut(duration: 0.15)
    }

    private var markdown: AttributedString {
        var text = (try? AttributedString(
            markdown: task.text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        )) ?? AttributedString(task.text)
        for run in Array(text.runs) {
            if let intent = run.inlinePresentationIntent {
                if intent.contains(.code) { text[run.range].font = .system(size: 13, design: .monospaced) }
                if intent.contains(.strikethrough) { text[run.range].strikethroughStyle = .single }
            }
            if run.link != nil {
                text[run.range].underlineStyle = .single
            }
        }
        return text
    }

    var body: some View {
        let rendered = markdown
        HStack(alignment: .top, spacing: 0) {
            checkbox(label: String(rendered.characters))
            if isFocused, note.editingTaskID == task.id {
                TaskTextField(placeholder: "Task text", text: $note.editedText, palette: palette,
                              autofocus: true, cancel: { note.cancelEditing() }) {
                    note.finishEditing()
                }
                .offset(y: Self.firstLineOpticalOffset)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(TaskDrag.coordinateSpace)) } action: {
                    drag.taskEditorFrame = (task.id, $0)
                }
            } else {
                TaskLabel(markdown: rendered, palette: palette, completion: task.isCompleted ? 1 : 0)
                    .animation(completionAnimation, value: task.isCompleted)
                    .padding(.top, 1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .offset(y: Self.firstLineOpticalOffset)
                    .onTapGesture { note.beginEditing(task) }
                    .simultaneousGesture(
                        DragGesture(minimumDistance: 6, coordinateSpace: .named(TaskDrag.coordinateSpace))
                            .onChanged { value in
                                guard isFocused else { return }
                                drag.update(task: task, at: value.location, note: note)
                            }
                            .onEnded { value in
                                drag.finish(at: value.location, note: note)
                            }
                    )
                    .accessibilityActions {
                        if isFocused {
                            Button("Edit task") { note.beginEditing(task) }
                            Button("Delete task") { note.delete(task) }
                        }
                    }
            }
            Button {
                note.delete(task)
            } label: {
                TaskActionIcon(symbol: .delete, palette: palette)
                    .frame(width: 22, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Delete task")
            .opacity(isFocused && isHovered && drag.taskID == nil ? 1 : 0)
            .allowsHitTesting(isFocused && isHovered && drag.taskID == nil)
            .accessibilityHidden(!isFocused || !isHovered || drag.taskID != nil)
        }
        .padding(.leading, task.indentLevel == 1 ? Self.subtaskIndent : 0)
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .opacity(drag.taskID == task.id ? 0.4 : 1)
    }

    private func checkbox(label: String) -> some View {
        let isFilled = task.isCompleted || hasCompletedSubtasks
        let isHighlighted = isFocused && isCheckboxHovered
        let shape = RoundedRectangle(cornerRadius: 3)
        return Button {
            note.toggle(task)
        } label: {
            ZStack {
                shape.fill(palette.accent.opacity(isFilled ? (isHighlighted ? 0.86 : 1) : (isHighlighted ? 0.12 : 0)))
                shape.strokeBorder(palette.accent, lineWidth: 1)
                    .opacity(isFilled ? 0 : 1)
                checkboxMark(isDash: true)
                    .stroke(palette.paper, style: Self.markStroke)
                    .opacity(hasCompletedSubtasks && !task.isCompleted ? 1 : 0)
                checkboxMark(isDash: false)
                    .trim(from: 0, to: task.isCompleted ? 1 : 0)
                    .stroke(palette.paper, style: Self.markStroke)
            }
            .animation(completionAnimation, value: hasCompletedSubtasks)
            .animation(completionAnimation, value: task.isCompleted)
            .frame(width: Self.checkboxSize, height: Self.checkboxSize)
            .frame(width: Self.leadingIconColumnWidth, height: 20, alignment: .leading)
            .contentShape(Rectangle())
            .onHover { isCheckboxHovered = $0 }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityValue(task.isCompleted ? "Completed" : hasCompletedSubtasks ? "Partially completed" : "Uncompleted")
        .accessibilityHint(task.isCompleted ? "Mark uncompleted" : "Mark completed")
    }

    private static let markStroke = StrokeStyle(lineWidth: 1.1, lineCap: .round, lineJoin: .round)

    private func checkboxMark(isDash: Bool) -> Path {
        let path = Path { path in
            path.move(to: CGPoint(x: 3, y: 6.5))
            if !isDash { path.addLine(to: CGPoint(x: 5.5, y: 9)) }
            path.addLine(to: CGPoint(x: 10, y: isDash ? 6.5 : 4))
        }
        let scale = Self.checkboxSize / 13
        return path.applying(CGAffineTransform(scaleX: scale, y: scale))
    }
}

private struct TaskLabel: View, Animatable {
    let markdown: AttributedString
    let palette: NotePalette
    nonisolated var completion: Double

    nonisolated var animatableData: Double {
        get { completion }
        set { completion = newValue }
    }

    private var coloredText: AttributedString {
        var text = markdown
        text.foregroundColor = palette.ink.opacity(1 - 0.335 * completion)
        for run in markdown.runs where run.link != nil {
            // Keep completed links readable against every note color.
            text[run.range].foregroundColor = palette.accent.opacity(1 - 0.24 * completion)
        }
        return text
    }

    private var strikeText: AttributedString {
        var text = markdown
        text.link = nil
        text.foregroundColor = .clear
        text.underlineStyle = nil
        text.strikethroughStyle = nil
        return text
    }

    var body: some View {
        Text(coloredText)
            .font(.system(size: 13))
            .fixedSize(horizontal: false, vertical: true)
            .overlay {
                // Use Text's own strikethrough metrics, including on wrapped lines.
                Text(strikeText)
                    .font(.system(size: 13))
                    .strikethrough(true, pattern: .solid, color: palette.ink.opacity(0.43))
                    .fixedSize(horizontal: false, vertical: true)
                    .mask(alignment: .leading) {
                        GeometryReader { geometry in
                            Rectangle().frame(width: geometry.size.width * completion)
                        }
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .transaction { $0.animation = nil }
    }
}
