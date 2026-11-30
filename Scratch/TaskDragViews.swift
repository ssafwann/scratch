import SwiftUI

struct FloatingTaskPreview: View {
    let drag: TaskDrag
    let note: NoteTasks
    let palette: NotePalette

    var body: some View {
        GeometryReader { geometry in
            if let lift = drag.lift {
                let pointer = drag.pointer
                let shape = RoundedRectangle(cornerRadius: 6)
                let left = boundedOrigin(pointer.x - lift.grabOffset.x, space: geometry.size.width, length: lift.frame.width)
                let top = boundedOrigin(pointer.y - lift.grabOffset.y, space: geometry.size.height, length: lift.frame.height)
                TaskRow(task: lift.task, note: note, palette: palette, isFocused: false,
                        draggedSubtaskCount: lift.subtaskCount)
                .padding(.vertical, taskRowVerticalPadding)
                .padding(.leading, -lift.indent)
                .frame(width: lift.frame.width, height: lift.frame.height, alignment: .topLeading)
                .background {
                    shape.fill(palette.paper)
                        .overlay { shape.fill(palette.accent.opacity(0.08)) }
                        .shadow(color: .black.opacity(0.21), radius: 5, x: 0, y: 2)
                }
                .offset(x: left, y: top)
                .transition(.identity)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func boundedOrigin(_ proposed: CGFloat, space: CGFloat, length: CGFloat) -> CGFloat {
        let inset: CGFloat = 2
        return min(max(inset, proposed), max(inset, space - length - inset))
    }
}

struct TaskDropPlaceholder: View {
    let drag: TaskDrag
    let note: NoteTasks
    let palette: NotePalette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let frame = drag.gap?.frame, let lift = drag.lift {
            let shape = RoundedRectangle(cornerRadius: 6)
            shape.fill(palette.accent.opacity(0.06))
                .overlay(alignment: .topLeading) {
                    if lift.subtaskCount > 0 {
                        TaskRow(task: lift.task, note: note, palette: palette, isFocused: false,
                                draggedSubtaskCount: lift.subtaskCount, isDropPlaceholder: true)
                            .padding(.vertical, taskRowVerticalPadding)
                    }
                }
                .overlay {
                    shape.strokeBorder(palette.accent.opacity(0.46), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                }
                .frame(width: frame.width, height: frame.height)
                .offset(x: frame.minX, y: frame.minY)
                .animation(reduceMotion || drag.isEdgeScrolling ? nil : TaskDrag.repositionAnimation, value: frame)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .transition(.identity)
        }
    }
}
