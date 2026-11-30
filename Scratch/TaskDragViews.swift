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
                VStack(spacing: 0) {
                    ForEach(lift.rows) { task in
                        TaskRow(task: task, note: note, palette: palette, isFocused: false)
                            .padding(.vertical, taskRowVerticalPadding)
                    }
                }
                .padding(.leading, -lift.indent)
                .frame(width: lift.frame.width, height: lift.frame.height, alignment: .topLeading)
                .background {
                    shape.fill(palette.paper)
                        .overlay { shape.fill(palette.accent.opacity(0.08)) }
                        .shadow(color: .black.opacity(0.21), radius: 5, x: 0, y: 2)
                }
                .offset(x: left, y: top)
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
    let accent: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let frame = drag.gap?.frame {
            let shape = RoundedRectangle(cornerRadius: 6)
            shape.fill(accent.opacity(0.06))
                .overlay {
                    shape.strokeBorder(accent.opacity(0.46), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                }
                .frame(width: frame.width, height: frame.height)
                .offset(x: frame.minX, y: frame.minY)
                .animation(reduceMotion || drag.isEdgeScrolling ? nil : .easeOut(duration: 0.14), value: frame)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}
