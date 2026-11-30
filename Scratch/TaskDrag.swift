import ScratchData
import SwiftUI

struct TaskDropPosition {
    let listID: Int64
    var parentID: Int64?
    var beforeTaskID: Int64?
}

@MainActor
@Observable
final class TaskDrag {
    nonisolated static let coordinateSpace = "task drag"

    private struct Indicator {
        let groupID: Int64
        let y: CGFloat
        var indent: CGFloat = 0
    }

    private struct GroupHitTest {
        let checklistRevision: Int
        let thresholds: [(index: Int, maxY: CGFloat)]

        init(checklistRevision: Int, groups: [NoteTasks.TaskGroup], frames: [Int64: CGRect]) {
            self.checklistRevision = checklistRevision
            var thresholds: [(index: Int, maxY: CGFloat)] = []
            thresholds.reserveCapacity(groups.count)
            var highestY: CGFloat = -.infinity
            for (index, group) in groups.enumerated() {
                guard let end = frames[group.id]?.maxY, end > highestY else { continue }
                // The first frame crossing each height wins, even during a layout update.
                thresholds.append((index, end))
                highestY = end
            }
            self.thresholds = thresholds
        }

        func firstGroup(endingAfter y: CGFloat) -> Int? {
            var lower = 0
            var upper = thresholds.count
            while lower < upper {
                let middle = lower + (upper - lower) / 2
                if thresholds[middle].maxY > y {
                    upper = middle
                } else {
                    lower = middle + 1
                }
            }
            return lower < thresholds.count ? thresholds[lower].index : nil
        }
    }

    private(set) var taskID: Int64?
    private(set) var indicatorFrame: CGRect?
    private(set) var targetListID: Int64?

    @ObservationIgnored private var indicator: Indicator?
    @ObservationIgnored private var groupHitTest: GroupHitTest?
    @ObservationIgnored private var groupFrames: [Int64: CGRect] = [:]
    @ObservationIgnored var rowFrames: [Int64: CGRect] = [:]
    @ObservationIgnored var tabFrames: [Int64: CGRect] = [:]
    @ObservationIgnored var viewport = CGRect.zero {
        didSet { refreshIndicatorFrame() }
    }
    @ObservationIgnored var taskEditorFrame: (id: Int64, rect: CGRect)?
    @ObservationIgnored var subtaskComposerFrame: (id: Int64, rect: CGRect)?

    func setGroupFrame(_ frame: CGRect, for id: Int64) {
        guard groupFrames[id] != frame else { return }
        groupFrames[id] = frame
        groupHitTest = nil
        if indicator?.groupID == id { refreshIndicatorFrame() }
    }

    func containsEditingPoint(_ point: CGPoint, for id: Int64) -> Bool {
        guard viewport.contains(point) else { return false }
        return (taskEditorFrame?.id == id && taskEditorFrame?.rect.contains(point) == true)
            || (subtaskComposerFrame?.id == id && subtaskComposerFrame?.rect.contains(point) == true)
    }

    func update(task: NoteTask, at point: CGPoint, note: NoteTasks) {
        if taskID == nil {
            guard note.finishRenaming(), note.finishEditing() else { return }
            taskID = task.id
        }
        guard taskID == task.id else { return }
        let drop = destination(for: task, at: point, note: note)
        indicator = drop?.line
        refreshIndicatorFrame()
        let listID = drop?.position.listID
        let nextTarget = listID == note.list.id ? nil : listID
        if targetListID != nextTarget { targetListID = nextTarget }
    }

    func finish(at point: CGPoint, note: NoteTasks) {
        defer { cancel() }
        guard let id = taskID, let task = note.tasks.first(where: { $0.id == id }),
              let target = destination(for: task, at: point, note: note)
        else { return }
        note.moveTask(id, to: target.position)
    }

    func cancel() {
        taskID = nil
        indicator = nil
        indicatorFrame = nil
        targetListID = nil
    }

    func removeStaleFrames(keeping ids: Set<Int64>) {
        groupFrames = groupFrames.filter { ids.contains($0.key) }
        rowFrames = rowFrames.filter { ids.contains($0.key) }
        groupHitTest = nil
        refreshIndicatorFrame()
    }

    private func refreshIndicatorFrame() {
        let next: CGRect?
        if let indicator, let group = groupFrames[indicator.groupID] {
            next = CGRect(x: group.minX - viewport.minX + indicator.indent,
                          y: group.minY - viewport.minY + indicator.y - 1,
                          width: max(0, group.width - indicator.indent), height: 2)
        } else {
            next = nil
        }
        if indicatorFrame != next { indicatorFrame = next }
    }

    private func destination(
        for task: NoteTask, at point: CGPoint, note: NoteTasks
    ) -> (position: TaskDropPosition, line: Indicator?)? {
        if let tab = note.lists.first(where: { tabFrames[$0.id]?.contains(point) == true }) {
            guard tab.id != note.list.id else { return nil }
            return (TaskDropPosition(listID: tab.id), nil)
        }
        guard viewport.contains(point) else { return nil }

        let groups = note.visibleGroups
        if groupHitTest?.checklistRevision != note.checklistRevision {
            groupHitTest = GroupHitTest(checklistRevision: note.checklistRevision, groups: groups, frames: groupFrames)
        }
        let index = groupHitTest?.firstGroup(endingAfter: point.y)
            ?? groups.indices.last
        guard let index,
              let frame = groupFrames[groups[index].id], groups[index].id != task.id
        else { return nil }
        let group = groups[index]
        if task.indentLevel == 0 {
            let next = groups.dropFirst(index + 1).first { $0.id != task.id }
            let before = point.y < frame.midY
            return (
                TaskDropPosition(listID: note.list.id, beforeTaskID: before ? group.id : next?.id),
                Indicator(groupID: group.id, y: before ? 0 : frame.height)
            )
        }

        let children = group.children.filter { $0.id != task.id }
        let next = children.first { child in
            rowFrames[child.id].map { point.y < $0.midY } ?? false
        }
        let y = next.flatMap { rowFrames[$0.id]?.minY }
            ?? group.children.last.flatMap { rowFrames[$0.id]?.maxY }
            ?? rowFrames[group.id]?.maxY
            ?? frame.maxY
        return (
            TaskDropPosition(listID: note.list.id, parentID: group.id, beforeTaskID: next?.id),
            Indicator(groupID: group.id, y: y - frame.minY, indent: TaskRow.subtaskIndent)
        )
    }
}
