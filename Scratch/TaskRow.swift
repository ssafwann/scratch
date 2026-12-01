import ScratchData
import SwiftUI

struct TaskRow: View {
    nonisolated static let subtaskIndent: CGFloat = 24
    static let checkboxSize: CGFloat = 15
    static let leadingIconColumnWidth = checkboxSize + TaskActionIcon.textGap
    private static let firstLineOpticalOffset: CGFloat = 1
    private static let parsedTextBudget = 512 * 1024
    private static let parsedText: NSCache<NSString, ParsedTaskText> = {
        let cache = NSCache<NSString, ParsedTaskText>()
        cache.countLimit = 512
        cache.totalCostLimit = parsedTextBudget
        return cache
    }()

    let task: NoteTask
    let note: NoteTasks
    let palette: NotePalette
    let isFocused: Bool
    var draggedSubtaskCount = 0
    var isDropPlaceholder = false

    @State private var isHovered = false
    @State private var isCheckboxHovered = false
    @GestureState private var isDragging = false
    @Environment(TaskDrag.self) private var drag
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var completionAnimation: Animation? {
        reduceMotion ? nil : .easeInOut(duration: 0.15)
    }

    private var isLifted: Bool { drag.lift?.rowIDs.contains(task.id) == true }

    private var markdown: AttributedString {
        let key = task.text as NSString
        if let cached = Self.parsedText.object(forKey: key) { return cached.value }
        var text = (try? AttributedString(
            markdown: task.text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        )) ?? AttributedString(task.text)
        let runs = Array(text.runs)
        for run in runs {
            if let intent = run.inlinePresentationIntent {
                if intent.contains(.code) { text[run.range].font = .system(size: 13, design: .monospaced) }
                if intent.contains(.strikethrough) { text[run.range].strikethroughStyle = .single }
            }
            if run.link != nil {
                text[run.range].underlineStyle = .single
            }
        }
        // Estimate the source and display strings plus per-run attributes.
        let cost = key.length * 4 + runs.count * 128
        if cost <= Self.parsedTextBudget {
            Self.parsedText.setObject(ParsedTaskText(text), forKey: key, cost: cost)
        }
        return text
    }

    var body: some View {
        let rendered = markdown
        HStack(alignment: .top, spacing: 0) {
            checkbox(label: String(rendered.characters))
            if isFocused, note.editingTaskID == task.id {
                let key = DraftKey(.taskEdit, task.id)
                let text = Binding(get: { note.draft(for: key) ?? task.text }, set: {
                    if note.editingTaskID == task.id { note.saveDraft($0, for: key) }
                })
                TaskTextField(placeholder: "Task text", text: text, palette: palette,
                              autofocus: true, onEscape: {
                    if note.editingTaskID == task.id { note.leaveEditMode() }
                }, indentation: TaskEditorIndentation(
                    selection: Binding(get: { note.editingSelection }, set: {
                        if note.editingTaskID == task.id { note.editingSelection = $0 }
                    }),
                    change: { note.changeIndentation(of: task.id, $0) }
                )) {
                    if note.editingTaskID == task.id { note.finishEditing() }
                }
                .offset(y: Self.firstLineOpticalOffset)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(TaskDrag.coordinateSpace)) } action: {
                    drag.taskEditorFrame = (task.id, $0)
                }
            } else {
                TaskLabel(markdown: rendered, palette: palette, completion: task.isCompleted ? 1 : 0,
                          fitsHeight: draggedSubtaskCount > 0)
                    .animation(completionAnimation, value: task.isCompleted)
                    .opacity(isDropPlaceholder ? 0.55 : 1)
                    .padding(.top, 1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .offset(y: Self.firstLineOpticalOffset)
                    .simultaneousGesture(
                        DragGesture(minimumDistance: 6, coordinateSpace: .named(TaskDrag.coordinateSpace))
                            .updating($isDragging) { _, active, _ in active = true }
                            .onChanged { value in
                                guard isFocused else { return }
                                drag.update(task: task, from: value.startLocation, at: value.location,
                                            note: note, reduceMotion: reduceMotion)
                            }
                            .onEnded { value in
                                drag.finish(taskID: task.id, at: value.location, note: note)
                            }
                            .exclusively(before: TapGesture().onEnded { note.beginEditing(task) })
                    )
                    .accessibilityActions {
                        if isFocused {
                            Button("Edit task") { note.beginEditing(task) }
                            Button("Delete task") { note.delete(task) }
                        }
                    }
                    .accessibilityHidden(isLifted)
            }
            if draggedSubtaskCount > 0 {
                NoteCountBadge(title: Text("+\(draggedSubtaskCount.formatted())"), palette: palette)
                    .padding(.leading, TaskActionIcon.textGap)
                    .padding(.trailing, 4)
                    .frame(height: 20)
            } else {
                deleteButton
            }
        }
        .padding(.leading, task.indentLevel == 1 ? Self.subtaskIndent : 0)
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .onChange(of: isDragging) { _, active in
            guard !active, drag.taskID == task.id else { return }
            // A cancelled gesture has no onEnded callback. Give a normal drop
            // a chance to commit before clearing its presentation.
            Task { @MainActor in
                if !isDragging, drag.taskID == task.id { drag.cancel() }
            }
        }
    }

    private var deleteButton: some View {
        Color.clear
            .frame(width: 22, height: 20)
            .overlay {
                if isFocused, isHovered, drag.taskID == nil {
                    Button {
                        note.delete(task)
                    } label: {
                        TaskActionIcon(symbol: .delete, palette: palette)
                            .frame(width: 22, height: 20)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Delete task")
                }
            }
    }

    private func checkbox(label: String) -> some View {
        let isHighlighted = isFocused && isCheckboxHovered
        return Button {
            note.toggle(task)
        } label: {
            TaskCheckboxDrawing(palette: palette, isHighlighted: isHighlighted,
                                completion: task.isCompleted ? 1 : 0)
                .animation(completionAnimation, value: task.isCompleted)
                .frame(width: Self.checkboxSize, height: Self.checkboxSize)
                .frame(width: Self.leadingIconColumnWidth, height: 20, alignment: .leading)
                .contentShape(Rectangle())
                .onHover { isCheckboxHovered = $0 }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityValue(task.isCompleted ? "Completed" : "Uncompleted")
        .accessibilityHint(task.isCompleted ? "Mark uncompleted" : "Mark completed")
        .accessibilityHidden(isLifted)
    }
}

private struct TaskCheckboxDrawing: View, Animatable {
    let palette: NotePalette
    let isHighlighted: Bool
    nonisolated var completion: Double

    nonisolated var animatableData: Double {
        get { completion }
        set { completion = newValue }
    }

    var body: some View {
        Canvas { context, size in
            let bounds = CGRect(origin: .zero, size: size)
            let shape = RoundedRectangle(cornerRadius: 3)
            let fillOpacity = isHighlighted ? 0.12 + 0.74 * completion : completion
            if fillOpacity > 0 {
                context.fill(shape.path(in: bounds), with: .color(palette.accent.opacity(fillOpacity)))
            }
            if completion < 1 {
                context.stroke(shape.inset(by: 0.5).path(in: bounds),
                               with: .color(palette.accent.opacity(1 - completion)))
            }
            if completion > 0 {
                let stroke = StrokeStyle(lineWidth: 1.1, lineCap: .round, lineJoin: .round)
                let path = checkmark(scale: size.width / 13).trimmedPath(from: 0, to: completion)
                context.stroke(path, with: .color(palette.paper), style: stroke)
            }
        }
    }

    private func checkmark(scale: CGFloat) -> Path {
        let path = Path { path in
            path.move(to: CGPoint(x: 3, y: 6.5))
            path.addLine(to: CGPoint(x: 5.5, y: 9))
            path.addLine(to: CGPoint(x: 10, y: 4))
        }
        return path.applying(CGAffineTransform(scaleX: scale, y: scale))
    }
}

private final class ParsedTaskText {
    let value: AttributedString

    init(_ value: AttributedString) {
        self.value = value
    }
}

private struct TaskLabel: View, Animatable {
    let markdown: AttributedString
    let palette: NotePalette
    nonisolated var completion: Double
    let fitsHeight: Bool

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
            .strikethrough(completion >= 1, pattern: .solid, color: palette.ink.opacity(0.43))
            .fixedSize(horizontal: false, vertical: !fitsHeight)
            .overlay {
                if completion > 0, completion < 1 {
                    // Use Text's own strikethrough metrics, including on wrapped lines.
                    Text(strikeText)
                        .font(.system(size: 13))
                        .strikethrough(true, pattern: .solid, color: palette.ink.opacity(0.43))
                        .fixedSize(horizontal: false, vertical: !fitsHeight)
                        .mask(alignment: .leading) {
                            GeometryReader { geometry in
                                Rectangle().frame(width: geometry.size.width * completion)
                            }
                        }
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .transaction { $0.animation = nil }
    }
}
