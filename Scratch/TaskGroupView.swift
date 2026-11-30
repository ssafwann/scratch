import ScratchData
import SwiftUI

private let rowVerticalPadding: CGFloat = 3

struct TaskGroupView: View {
    let group: NoteTasks.TaskGroup
    @ObservedObject var note: NoteTasks
    let palette: NotePalette
    let isFocused: Bool

    @Environment(TaskDrag.self) private var drag

    var body: some View {
        VStack(spacing: 0) {
            row(group.parent, hasCompletedSubtasks: group.hasCompletedSubtasks)
            ForEach(group.children) { child in
                row(child)
            }
            if isFocused, note.editingTaskID == group.id {
                AddSubtaskRow(palette: palette) { text in
                    note.add(text, parentID: group.id)
                }
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(TaskDrag.coordinateSpace)) } action: {
                    drag.subtaskComposerFrame = (group.id, $0)
                }
            }
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(TaskDrag.coordinateSpace)) } action: {
            drag.groupFrames[group.id] = $0
        }
        .overlay(alignment: .topLeading) {
            if let indicator = drag.indicator, indicator.groupID == group.id {
                Capsule()
                    .fill(palette.accent)
                    .frame(height: 2)
                    .padding(.leading, indicator.indent)
                    .offset(y: indicator.y - 1)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }

    private func row(_ task: NoteTask, hasCompletedSubtasks: Bool = false) -> some View {
        TaskRow(task: task, note: note, palette: palette, isFocused: isFocused,
                hasCompletedSubtasks: hasCompletedSubtasks)
            .padding(.vertical, rowVerticalPadding)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(TaskDrag.coordinateSpace)) } action: {
                drag.rowFrames[task.id] = $0
            }
    }
}

private struct AddSubtaskRow: View {
    private static let actionHeight: CGFloat = 20

    let palette: NotePalette
    let add: (String) -> Bool

    @State private var isAdding = false
    @State private var text = ""

    var body: some View {
        Group {
            if isAdding {
                HStack(alignment: .top, spacing: TaskActionIcon.textGap) {
                    addIcon
                        .frame(height: Self.actionHeight)
                    TaskTextField(placeholder: "Add subtask", text: $text, palette: palette,
                                  autofocus: true, cancel: close) {
                        if add(text) { close() }
                    }
                    .padding(.top, (Self.actionHeight - TaskTextField.minimumMultilineHeight) / 2)
                }
            } else {
                Button {
                    isAdding = true
                } label: {
                    HStack(spacing: TaskActionIcon.textGap) {
                        addIcon
                        Text("Add subtask")
                            .font(.system(size: 13))
                    }
                    .frame(minHeight: Self.actionHeight)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .foregroundStyle(palette.composerTint)
        .padding(.leading, TaskRow.subtaskIndent)
        .padding(.trailing, 22)
        .padding(.vertical, rowVerticalPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var addIcon: some View {
        TaskActionIcon(symbol: .add, palette: palette)
    }

    private func close() {
        text = ""
        isAdding = false
    }
}

struct TaskActionIcon: View {
    enum Symbol: String {
        case add = "add-subtask"
        case delete = "delete-task"
    }

    static let textGap: CGFloat = 8

    let symbol: Symbol
    let palette: NotePalette

    var body: some View {
        let size: CGFloat = symbol == .add ? TaskRow.checkboxSize : 14
        Image(symbol.rawValue)
            .resizable()
            .renderingMode(.template)
            .foregroundStyle(palette.accent.opacity(0.45))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}
