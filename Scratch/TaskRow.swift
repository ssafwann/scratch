import ScratchData
import SwiftUI

struct TaskRow: View {
    static let subtaskIndent: CGFloat = 24
    static let checkboxSize: CGFloat = 13
    static let checkboxGap: CGFloat = 8

    let task: NoteTask
    @ObservedObject var note: NoteTasks
    let palette: NotePalette
    let isFocused: Bool

    @State private var isHovered = false
    @Environment(TaskDrag.self) private var drag

    private var markdown: AttributedString {
        var text = (try? AttributedString(
            markdown: task.text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        )) ?? AttributedString(task.text)
        text.foregroundColor = task.isCompleted ? palette.ink.opacity(0.7) : palette.ink
        for run in Array(text.runs) {
            if let intent = run.inlinePresentationIntent {
                if intent.contains(.code) { text[run.range].font = .system(size: 13, design: .monospaced) }
                if intent.contains(.strikethrough) { text[run.range].strikethroughStyle = .single }
            }
            if run.link != nil {
                text[run.range].foregroundColor = task.isCompleted ? palette.composerTint : palette.accent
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
            } else {
                Text(rendered)
                    .font(.system(size: 13))
                    .strikethrough(task.isCompleted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 1)
                    .frame(maxWidth: .infinity, alignment: .leading)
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
                Image("delete-task")
                    .resizable()
                    .renderingMode(.template)
                    .frame(width: 14, height: 14)
                    .frame(width: 22, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(palette.accent.opacity(0.7))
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
        Button {
            note.toggle(task)
        } label: {
            RoundedRectangle(cornerRadius: 3)
                .strokeBorder(palette.accent, lineWidth: 1)
                .overlay {
                    if task.isCompleted {
                        Path { path in
                            path.move(to: CGPoint(x: 3, y: 6.5))
                            path.addLine(to: CGPoint(x: 5.5, y: 9))
                            path.addLine(to: CGPoint(x: 10, y: 4))
                        }
                        .stroke(palette.accent, style: StrokeStyle(lineWidth: 1.1, lineCap: .round, lineJoin: .round))
                    }
                }
                .frame(width: Self.checkboxSize, height: Self.checkboxSize)
                .frame(width: Self.checkboxSize + Self.checkboxGap, height: 20, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityValue(task.isCompleted ? "Completed" : "Uncompleted")
        .accessibilityHint(task.isCompleted ? "Mark uncompleted" : "Mark completed")
    }
}
