import ScratchData
import SwiftUI

let taskRowVerticalPadding: CGFloat = 3

struct TaskGroupView: View {
    let group: NoteTasks.TaskGroup
    let note: NoteTasks
    let palette: NotePalette
    let isFocused: Bool

    @Environment(TaskDrag.self) private var drag

    var body: some View {
        VStack(spacing: 0) {
            row(group.parent)
            ForEach(group.children) { child in
                row(child)
            }
            if isFocused, note.editingTaskID == group.id {
                let key = DraftKey(.newSubtask, group.id)
                AddSubtaskRow(palette: palette,
                              text: Binding(get: { note.draft(for: key) ?? "" },
                                            set: { note.saveDraft($0.isEmpty ? nil : $0, for: key) }),
                              onEscape: {
                                  if note.editingTaskID == group.id { note.leaveEditMode() }
                              },
                              submit: { note.submitDraft(key) })
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(TaskDrag.coordinateSpace)) } action: {
                    drag.subtaskComposerFrame = (group.id, $0)
                }
            }
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(TaskDrag.layoutSpace)) } action: {
            drag.setGroupFrame($0, for: group.id)
        }
    }

    private func row(_ task: NoteTask) -> some View {
        TaskRow(task: task, note: note, palette: palette, isFocused: isFocused)
            .padding(.vertical, taskRowVerticalPadding)
            .modifier(TaskDragRowPlacement(drag: drag, id: task.id))
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(TaskDrag.layoutSpace)) } action: {
                drag.setRowFrame($0, for: task.id)
            }
    }
}

private struct TaskDragRowPlacement: ViewModifier {
    let drag: TaskDrag
    let id: Int64
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let offset = drag.rowOffset(for: id)
        let isLifted = drag.lift?.rowIDs.contains(id) == true
        let isDragging = drag.lift != nil
        content
            .opacity(isLifted ? 0 : 1)
            .modifier(TaskDragRowOffset(offset: offset, isDragging: isDragging))
            .transaction(value: offset) { transaction in
                if isDragging {
                    transaction.animation = reduceMotion || drag.isEdgeScrolling ? nil : TaskDrag.repositionAnimation
                }
            }
    }
}

private struct TaskDragRowOffset: ViewModifier, Animatable {
    nonisolated var offset: CGFloat
    let isDragging: Bool

    nonisolated var animatableData: CGFloat {
        get { offset }
        set { offset = newValue }
    }

    func body(content: Content) -> some View {
        // Move the whole row together, including text that suppresses its own animations.
        content.offset(y: offset).transaction {
            if isDragging || offset != 0 { $0.animation = nil }
        }
    }
}

private struct AddSubtaskRow: View {
    private static let actionHeight: CGFloat = 20

    let palette: NotePalette
    @Binding var text: String
    let onEscape: () -> Void
    let submit: () -> Bool

    @State private var isAdding = false

    var body: some View {
        Group {
            if isAdding || !text.isEmpty {
                HStack(alignment: .top, spacing: TaskActionIcon.textGap) {
                    addIcon
                        .frame(height: Self.actionHeight)
                    TaskTextField(placeholder: "Add subtask", text: $text, palette: palette,
                                  autofocus: isAdding, onEscape: onEscape) {
                        if submit() { isAdding = false }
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
        .padding(.vertical, taskRowVerticalPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var addIcon: some View {
        TaskActionIcon(symbol: .add, palette: palette)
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
