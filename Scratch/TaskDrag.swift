import ScratchData
import SwiftUI

struct TaskDropPosition {
    let listID: Int64
    var parentID: Int64?
    var beforeTaskID: Int64?
}

struct TaskDropGap: Equatable {
    let source: CGRect
    let boundary: CGFloat

    var frame: CGRect {
        let y = boundary > source.maxY ? boundary - source.height : min(boundary, source.minY)
        return CGRect(x: source.minX, y: y, width: source.width, height: source.height)
    }

    func offset(at y: CGFloat) -> CGFloat {
        if boundary < source.minY, y > boundary, y < source.minY { return source.height }
        if boundary > source.maxY, y > source.maxY, y < boundary { return -source.height }
        return 0
    }
}

@MainActor
@Observable
final class TaskDrag {
    nonisolated static let coordinateSpace = "task drag"
    nonisolated static let layoutSpace = "task drag layout"

    struct Lift {
        let task: NoteTask
        let rows: [NoteTask]
        let rowIDs: Set<Int64>
        let parentID: Int64?
        let frame: CGRect
        let grabOffset: CGPoint

        var indent: CGFloat { task.indentLevel == 1 ? TaskRow.subtaskIndent : 0 }
    }

    private struct GroupHitTest {
        struct Entry {
            let group: NoteTasks.TaskGroup
            let frame: CGRect
        }

        let entries: [Entry]

        func first(after y: CGFloat, threshold: (Entry) -> CGFloat) -> Int {
            var lower = 0
            var upper = entries.count
            while lower < upper {
                let middle = lower + (upper - lower) / 2
                if threshold(entries[middle]) > y {
                    upper = middle
                } else {
                    lower = middle + 1
                }
            }
            return lower
        }
    }

    private(set) var lift: Lift?
    private(set) var gap: TaskDropGap?
    private(set) var pointer = CGPoint.zero
    private(set) var targetListID: Int64?
    private(set) var isEdgeScrolling = false
    var taskID: Int64? { lift?.task.id }

    @ObservationIgnored private var groupHitTest: GroupHitTest?
    @ObservationIgnored private var groupFrames: [Int64: CGRect] = [:]
    @ObservationIgnored private var rowFrames: [Int64: CGRect] = [:]
    @ObservationIgnored private var layoutOrigin = CGPoint.zero
    @ObservationIgnored var tabFrames: [Int64: CGRect] = [:]
    @ObservationIgnored var viewport = CGRect.zero
    @ObservationIgnored var taskEditorFrame: (id: Int64, rect: CGRect)?
    @ObservationIgnored var subtaskComposerFrame: (id: Int64, rect: CGRect)?
    @ObservationIgnored private(set) var edgeScrollStep: CGFloat = 0

    func setGroupFrame(_ frame: CGRect, for id: Int64) {
        guard groupFrames[id] != frame else { return }
        groupFrames[id] = frame
        groupHitTest = nil
    }

    func setRowFrame(_ frame: CGRect, for id: Int64) {
        rowFrames[id] = frame
    }

    func setLayoutOrigin(_ origin: CGPoint, note: NoteTasks) {
        guard layoutOrigin != origin else { return }
        layoutOrigin = origin
        if let lift { retarget(lift, at: pointer, note: note) }
    }

    func containsEditingPoint(_ point: CGPoint, for id: Int64) -> Bool {
        guard viewport.contains(point) else { return false }
        return (taskEditorFrame?.id == id && taskEditorFrame?.rect.contains(point) == true)
            || (subtaskComposerFrame?.id == id && subtaskComposerFrame?.rect.contains(point) == true)
    }

    func update(task: NoteTask, from start: CGPoint, at point: CGPoint, note: NoteTasks) {
        if lift == nil { begin(task: task, from: start, note: note) }
        guard let lift, lift.task.id == task.id else { return }
        pointer = point
        retarget(lift, at: point, note: note)
    }

    func finish(taskID id: Int64, at point: CGPoint, note: NoteTasks) {
        guard let lift, lift.task.id == id else { return }
        defer { cancel() }
        guard lift.task.listID == note.list.id,
              let drop = destination(for: lift, at: point, note: note) else { return }
        if let boundary = drop.boundary, boundary >= lift.frame.minY, boundary <= lift.frame.maxY,
           drop.position.parentID == lift.parentID { return }
        note.moveTask(id, to: drop.position)
    }

    func cancel() {
        lift = nil
        gap = nil
        targetListID = nil
        groupHitTest = nil
        edgeScrollStep = 0
        isEdgeScrolling = false
    }

    func removeStaleFrames(keeping ids: Set<Int64>) {
        groupFrames = groupFrames.filter { ids.contains($0.key) }
        rowFrames = rowFrames.filter { ids.contains($0.key) }
        groupHitTest = nil
        if let id = taskID, !ids.contains(id) { cancel() }
    }

    func rowOffset(for id: Int64) -> CGFloat {
        guard let gap, let frame = rowFrames[id] else { return 0 }
        return gap.offset(at: frame.midY)
    }

    private func begin(task: NoteTask, from start: CGPoint, note: NoteTasks) {
        guard note.finishRenaming(), note.finishEditing(),
              let first = rowFrames[task.id], !first.isEmpty,
              let group = note.visibleGroups.first(where: { $0.id == task.id || $0.children.contains { $0.id == task.id } })
        else { return }
        let isParent = group.id == task.id
        let rows = isParent ? [group.parent] + group.children : [task]
        let last = rows.last.flatMap { rowFrames[$0.id] } ?? first
        let indent = isParent ? 0 : TaskRow.subtaskIndent
        let frame = CGRect(x: first.minX + indent, y: first.minY,
                           width: first.width - indent, height: last.maxY - first.minY)
        lift = Lift(task: task, rows: rows, rowIDs: Set(rows.map(\.id)),
                    parentID: isParent ? nil : group.id, frame: frame,
                    grabOffset: CGPoint(x: start.x - layoutOrigin.x - frame.minX,
                                        y: start.y - layoutOrigin.y - frame.minY))
        groupHitTest = nil
    }

    private func retarget(_ lift: Lift, at point: CGPoint, note: NoteTasks) {
        let drop = destination(for: lift, at: point, note: note)
        let nextGap = TaskDropGap(source: lift.frame, boundary: drop?.boundary ?? lift.frame.minY)
        if gap != nextGap { gap = nextGap }

        let target = drop?.position.listID
        let nextTarget = target == note.list.id ? nil : target
        if targetListID != nextTarget { targetListID = nextTarget }

        let step = scrollStep(at: point)
        edgeScrollStep = step
        if isEdgeScrolling != (step != 0) { isEdgeScrolling = step != 0 }
    }

    private func scrollStep(at point: CGPoint) -> CGFloat {
        guard viewport.contains(point) else { return 0 }
        let edge = min(30, viewport.height / 3)
        let top = point.y - viewport.minY
        let bottom = viewport.maxY - point.y
        if top < edge { return -8 * (1 - top / edge) }
        if bottom < edge { return 8 * (1 - bottom / edge) }
        return 0
    }

    private func destination(
        for lift: Lift, at point: CGPoint, note: NoteTasks
    ) -> (position: TaskDropPosition, boundary: CGFloat?)? {
        if let tab = note.lists.first(where: { tabFrames[$0.id]?.contains(point) == true }) {
            guard tab.id != note.list.id else { return nil }
            return (TaskDropPosition(listID: tab.id), nil)
        }
        guard viewport.contains(point) else { return nil }

        if groupHitTest == nil {
            let entries = note.visibleGroups.compactMap { group -> GroupHitTest.Entry? in
                guard group.id != lift.task.id, let frame = groupFrames[group.id] else { return nil }
                return GroupHitTest.Entry(group: group, frame: frame)
            }
            groupHitTest = GroupHitTest(entries: entries)
        }
        guard let hitTest = groupHitTest, let last = hitTest.entries.last else { return nil }

        let y = point.y - layoutOrigin.y
        if lift.parentID == nil {
            // Compare to the projected positions after opening the current gap.
            // Rows can move out of the way without changing the measured layout.
            let index = hitTest.first(after: y) {
                $0.frame.midY + (gap?.offset(at: $0.frame.midY) ?? 0)
            }
            let next = hitTest.entries.indices.contains(index) ? hitTest.entries[index] : nil
            return (TaskDropPosition(listID: note.list.id, beforeTaskID: next?.group.id),
                    next?.frame.minY ?? last.frame.maxY)
        }

        let nextGroup = hitTest.first(after: y) { entry in
            guard let parent = rowFrames[entry.group.id] else { return entry.frame.minY }
            return parent.minY + (gap?.offset(at: parent.midY) ?? 0)
        }
        let entry = hitTest.entries[max(0, nextGroup - 1)]
        let children = entry.group.children.compactMap { child -> (id: Int64, frame: CGRect)? in
            guard !lift.rowIDs.contains(child.id), let frame = rowFrames[child.id] else { return nil }
            return (child.id, frame)
        }
        let next = children.first {
            y < $0.frame.midY + (gap?.offset(at: $0.frame.midY) ?? 0)
        }
        let boundary = next?.frame.minY ?? children.last?.frame.maxY ?? rowFrames[entry.group.id]?.maxY
        return (TaskDropPosition(listID: note.list.id, parentID: entry.group.id, beforeTaskID: next?.id),
                boundary ?? entry.frame.maxY)
    }
}
