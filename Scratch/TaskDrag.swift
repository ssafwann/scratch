import ScratchData
import SwiftUI

struct TaskDropPosition {
    let listID: Int64
    var parentID: Int64?
    var beforeTaskID: Int64?
}

struct TaskDropGap: Equatable {
    let source: CGRect
    let rowHeight: CGFloat
    let boundary: CGFloat

    var frame: CGRect {
        let y = insertionBoundary >= source.maxY ? insertionBoundary - source.height : insertionBoundary
        return CGRect(x: source.minX, y: y, width: source.width, height: rowHeight)
    }

    func offset(at y: CGFloat) -> CGFloat {
        guard y < source.minY || y > source.maxY else { return 0 }
        let removal = y > source.maxY ? -source.height : 0
        let insertion = y > insertionBoundary ? rowHeight : 0
        return removal + insertion
    }

    private var insertionBoundary: CGFloat {
        (source.minY...source.maxY).contains(boundary) ? source.minY : boundary
    }
}

@MainActor
@Observable
final class TaskDrag {
    nonisolated static let coordinateSpace = "task drag"
    nonisolated static let layoutSpace = "task drag layout"
    static let repositionAnimation = Animation.easeOut(duration: 0.14)

    struct Lift {
        let task: NoteTask
        let rowIDs: Set<Int64>
        let parentID: Int64?
        let subtaskCount: Int
        let frame: CGRect
        let sourceFrame: CGRect
        let grabOffset: CGPoint
        let restoreAnimation: Animation?

        var indent: CGFloat { task.indentLevel == 1 ? TaskRow.subtaskIndent : 0 }
        var collapsedHeight: CGFloat { sourceFrame.height - frame.height }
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

    func keepsEditing(at point: CGPoint, groupID: Int64, visibleGroups: [NoteTasks.TaskGroup]) -> Bool {
        guard viewport.contains(point) else { return false }
        let local = CGPoint(x: point.x - layoutOrigin.x, y: point.y - layoutOrigin.y)
        for group in visibleGroups {
            guard let frame = groupFrames[group.id], frame.contains(local) else { continue }
            if group.id == groupID { return true }
            // Checkboxes in other groups toggle without dismissing the editor.
            if checkboxContains(local, task: group.parent) { return true }
            return group.children.contains { checkboxContains(local, task: $0) }
        }
        return false
    }

    private func checkboxContains(_ point: CGPoint, task: NoteTask) -> Bool {
        guard let frame = rowFrames[task.id] else { return false }
        let indent = task.indentLevel == 1 ? TaskRow.subtaskIndent : 0
        return CGRect(x: frame.minX + indent, y: frame.minY + taskRowVerticalPadding,
                      width: TaskRow.leadingIconColumnWidth, height: TaskRow.checkboxHitHeight).contains(point)
    }

    func update(task: NoteTask, from start: CGPoint, at point: CGPoint, note: NoteTasks, reduceMotion: Bool) {
        if lift == nil { begin(task: task, from: start, note: note, reduceMotion: reduceMotion) }
        guard let lift, lift.task.id == task.id else { return }
        pointer = point
        retarget(lift, at: point, note: note)
    }

    func finish(taskID id: Int64, at point: CGPoint, note: NoteTasks) {
        guard let lift, lift.task.id == id else { return }
        withAnimation(lift.restoreAnimation) {
            defer { clear() }
            guard lift.task.listID == note.list.id,
                  let drop = destination(for: lift, at: point, note: note) else { return }
            if let boundary = drop.boundary, (lift.sourceFrame.minY...lift.sourceFrame.maxY).contains(boundary),
               drop.position.parentID == lift.parentID { return }
            note.moveTask(id, to: drop.position)
        }
    }

    func cancel() {
        guard let lift else { return }
        withAnimation(lift.restoreAnimation) { clear() }
    }

    private func clear() {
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

    private func begin(task: NoteTask, from start: CGPoint, note: NoteTasks, reduceMotion: Bool) {
        guard note.finishActiveEditor(),
              let first = rowFrames[task.id], !first.isEmpty,
              let group = note.visibleGroups.first(where: { $0.id == task.id || $0.children.contains { $0.id == task.id } })
        else { return }
        let isParent = group.id == task.id
        let rows = isParent ? [group.parent] + group.children : [task]
        let last = rows.last.flatMap { rowFrames[$0.id] } ?? first
        let indent = isParent ? 0 : TaskRow.subtaskIndent
        let frame = CGRect(x: first.minX + indent, y: first.minY,
                           width: first.width - indent, height: first.height)
        let sourceFrame = CGRect(x: frame.minX, y: frame.minY, width: frame.width,
                                 height: max(frame.height, last.maxY - first.minY))
        let childCount = isParent ? note.subtaskCount(for: task.id) : 0
        lift = Lift(task: task, rowIDs: Set(rows.map(\.id)), parentID: isParent ? nil : group.id,
                    subtaskCount: childCount, frame: frame, sourceFrame: sourceFrame,
                    grabOffset: CGPoint(x: start.x - layoutOrigin.x - frame.minX,
                                        y: start.y - layoutOrigin.y - frame.minY),
                    restoreAnimation: !reduceMotion && sourceFrame.height > frame.height ? Self.repositionAnimation : nil)
        gap = TaskDropGap(source: sourceFrame, rowHeight: frame.height, boundary: sourceFrame.minY)
        groupHitTest = nil
    }

    private func retarget(_ lift: Lift, at point: CGPoint, note: NoteTasks) {
        let drop = destination(for: lift, at: point, note: note)
        let nextGap = TaskDropGap(source: lift.sourceFrame, rowHeight: lift.frame.height,
                                  boundary: drop?.boundary ?? lift.sourceFrame.minY)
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
