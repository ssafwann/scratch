import Foundation
import Observation
import ScratchData

enum TaskIndentation {
    case indent, unindent
}

@MainActor
@Observable
final class NoteTasks {
    enum CompletedOption: Int {
        case hide = 1
        case moveToBottom = 2
    }

    struct TaskGroup: Identifiable {
        let parent: NoteTask
        var children: [NoteTask] = []
        var id: Int64 { parent.id }
    }

    private static let completedOptionsKey = "completedTaskOptions"
    private static let selectedListKey = "selectedListID"

    private(set) var lists: [TaskList]
    private(set) var activeIndex: Int
    private(set) var isRenaming = false
    private(set) var editingTaskID: Int64?
    private(set) var footerParentID: Int64?
    private(set) var errorMessage: String?
    @ObservationIgnored var editingSelection: NSRange?
    private enum ContentChange {
        case tasks(TaskChange)
        case name(before: String, after: String)
    }

    private struct HistoryItem {
        let name: String
        let change: ContentChange

        var changesTasks: Bool {
            if case .tasks = change { return true }
            return false
        }
    }

    private struct History {
        var undo: [HistoryItem] = []
        var redo: [HistoryItem] = []
    }

    private static let historyLimit = 50
    @ObservationIgnored private var histories: [Int64: History] = [:]
    private var completedOptions: [String: Int]
    private var checklist: Checklist
    private var drafts: [DraftKey: String]
    private var unpersistedDrafts: Set<DraftKey> = []

    private let store: TaskStore
    private let defaults: UserDefaults
    var list: TaskList { lists[activeIndex] }
    var tasks: [NoteTask] { checklist.tasks }
    var taskIDs: [Int64] { checklist.ids }
    var visibleGroups: [TaskGroup] { checklist.groups }
    var editingGroupID: Int64? {
        guard let editingTaskID, let index = taskIDs.firstIndex(of: editingTaskID) else { return nil }
        return tasks[...index].last(where: { $0.indentLevel == 0 })?.id
    }
    var uncompletedCount: Int { checklist.uncompletedCount }
    var hasCompletedTasks: Bool { checklist.uncompletedCount != checklist.tasks.count }

    init(store: TaskStore, defaults: UserDefaults = .standard) throws {
        self.store = store
        self.defaults = defaults
        let options = defaults.dictionary(forKey: Self.completedOptionsKey) as? [String: Int] ?? [:]
        let lists = try store.lists()
        let savedID = Int64(defaults.integer(forKey: Self.selectedListKey))
        let initialIndex = lists.firstIndex { $0.id == savedID } ?? 0
        guard lists.indices.contains(initialIndex) else { throw TaskStoreError.listNotFound }
        let listID = lists[initialIndex].id
        self.lists = lists
        completedOptions = options
        activeIndex = initialIndex
        checklist = Checklist(try store.tasks(in: listID), options: options[String(listID), default: 0])
        drafts = try store.drafts()
        restoreEditor()
    }

    func draft(for key: DraftKey) -> String? { drafts[key] }

    func saveDraft(_ text: String?, for key: DraftKey) {
        guard drafts[key] != text || unpersistedDrafts.contains(key) else { return }
        drafts[key] = text
        do {
            try store.saveDraft(text, for: key)
            if unpersistedDrafts.remove(key) != nil && unpersistedDrafts.isEmpty {
                errorMessage = nil
            }
        } catch {
            unpersistedDrafts.insert(key)
            errorMessage = error.localizedDescription
        }
    }

    @discardableResult
    private func discardDraft(_ key: DraftKey) -> Bool {
        guard drafts[key] != nil || unpersistedDrafts.contains(key) else { return true }
        do {
            try store.saveDraft(nil, for: key)
            forgetDraft(key)
            if unpersistedDrafts.isEmpty { errorMessage = nil }
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    private func forgetDraft(_ key: DraftKey) {
        drafts.removeValue(forKey: key)
        unpersistedDrafts.remove(key)
    }

    private func restoreEditor() {
        editingSelection = nil
        isRenaming = draft(for: DraftKey(.listTitle, list.id)) != nil
        editingTaskID = isRenaming ? nil : visibleGroups.lazy
            .flatMap { [$0.parent] + $0.children }
            .first { draft(for: DraftKey(.taskEdit, $0.id)) != nil }?.id
    }

    private func flushPendingDrafts() -> Bool {
        for key in Array(unpersistedDrafts) { saveDraft(drafts[key], for: key) }
        return unpersistedDrafts.isEmpty
    }

    func prepareToClose() -> Bool {
        flushPendingDrafts() && finishActiveEditor()
    }

    func finishActiveEditor() -> Bool {
        finishRenaming() && finishEditing()
    }

    func completedOption(_ option: CompletedOption) -> Bool {
        (completedOptions[String(list.id), default: 0] & option.rawValue) != 0
    }

    func setCompletedOption(_ option: CompletedOption, enabled: Bool) {
        guard finishActiveEditor() else { return }
        let key = String(list.id)
        let value = completedOptions[key, default: 0]
        let updated = enabled ? value | option.rawValue : value & ~option.rawValue
        guard updated != value else { return }
        completedOptions[key] = updated
        checklist = Checklist(tasks, options: updated)
        defaults.set(completedOptions, forKey: Self.completedOptionsKey)
    }

    private struct Checklist {
        let tasks: [NoteTask]
        let ids: [Int64]
        let groups: [TaskGroup]
        let uncompletedCount: Int

        init(_ tasks: [NoteTask], options: Int) {
            self.tasks = tasks
            let hide = options & CompletedOption.hide.rawValue != 0
            let moveToBottom = options & CompletedOption.moveToBottom.rawValue != 0
            var ids: [Int64] = []
            ids.reserveCapacity(tasks.count)
            var groups: [TaskGroup] = []
            var uncompletedCount = 0
            for task in tasks {
                ids.append(task.id)
                if !task.isCompleted { uncompletedCount += 1 }
                if task.indentLevel == 0 || groups.isEmpty {
                    groups.append(TaskGroup(parent: task))
                } else {
                    let index = groups.count - 1
                    groups[index].children.append(task)
                }
            }

            if hide {
                groups.removeAll { $0.parent.isCompleted }
                for index in groups.indices {
                    groups[index].children.removeAll(where: \.isCompleted)
                }
            } else if moveToBottom {
                // Parent completion already tracks all its subtasks. Keep the group intact.
                groups = groups.filter { !$0.parent.isCompleted } + groups.filter { $0.parent.isCompleted }
            }
            self.ids = ids
            self.groups = groups
            self.uncompletedCount = uncompletedCount
        }
    }

    func subtaskCount(for parentID: Int64) -> Int {
        guard let index = tasks.firstIndex(where: { $0.id == parentID }) else { return 0 }
        return tasks.dropFirst(index + 1).prefix { $0.indentLevel == 1 }.count
    }

    @discardableResult
    func moveTask(_ id: Int64, to destination: TaskDropPosition, actionName: String = "Move Task") -> Bool {
        guard flushPendingDrafts() else { return false }
        let sourceID = list.id
        let mutation = TaskMutation.move(id: id, destination: destination.listID, parentID: destination.parentID,
                                         beforeTaskID: destination.beforeTaskID)
        if destination.listID == sourceID {
            return update(mutation, name: actionName)
        }

        // A transfer changes two notes. Note-scoped history cannot reverse it without touching both.
        do {
            setTasks(try store.mutate(mutation, in: sourceID))
            discardTaskHistory(in: sourceID)
            discardTaskHistory(in: destination.listID)
            if unpersistedDrafts.isEmpty { errorMessage = nil }
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func changeIndentation(of id: Int64, _ direction: TaskIndentation) {
        guard editingTaskID == id, let index = tasks.firstIndex(where: { $0.id == id }) else { return }
        let depth = tasks[index].indentLevel
        let following = tasks.dropFirst(index + 1)
        var destination = TaskDropPosition(listID: list.id)
        switch direction {
        case .indent:
            guard depth == 0, following.first?.indentLevel != 1,
                  draft(for: DraftKey(.newSubtask, id)) == nil,
                  let groupIndex = visibleGroups.firstIndex(where: { $0.id == id }), groupIndex > 0
            else { return }
            destination.parentID = visibleGroups[groupIndex - 1].id
        case .unindent:
            guard depth == 1 else { return }
            // The promoted task follows the entire group. Later siblings keep their parent.
            destination.beforeTaskID = following.first(where: { $0.indentLevel == 0 })?.id
        }
        moveTask(id, to: destination, actionName: direction == .indent ? "Indent Task" : "Unindent Task")
    }

    func clearCompleted() {
        guard finishActiveEditor(), flushPendingDrafts() else { return }
        update(.clearCompleted, name: "Clear Completed")
    }

    func selectList(at index: Int) {
        guard lists.indices.contains(index), index != activeIndex,
              finishActiveEditor() else { return }
        do {
            let listID = lists[index].id
            let selectedTasks = try store.tasks(in: listID)
            activeIndex = index
            footerParentID = nil
            checklist = Checklist(selectedTasks, options: completedOptions[String(listID), default: 0])
            defaults.set(listID, forKey: Self.selectedListKey)
            restoreEditor()
            if unpersistedDrafts.isEmpty { errorMessage = nil }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func beginRenaming() {
        guard !isRenaming, finishEditing() else { return }
        isRenaming = true
    }

    @discardableResult
    func finishRenaming() -> Bool {
        guard isRenaming else { return true }
        let key = DraftKey(.listTitle, list.id)
        let name = (draft(for: key) ?? list.name).split(whereSeparator: \.isNewline).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty, name != list.name {
            do {
                let previous = list.name
                lists[activeIndex] = try store.renameList(list.id, to: name)
                record("Rename Note", change: .name(before: previous, after: name))
                forgetDraft(key)
                if unpersistedDrafts.isEmpty { errorMessage = nil }
            } catch {
                errorMessage = error.localizedDescription
                return false
            }
        }
        cancelRenaming()
        return !isRenaming
    }

    private func cancelRenaming() {
        let key = DraftKey(.listTitle, list.id)
        if discardDraft(key) { isRenaming = false }
    }

    func leaveEditMode() {
        editingSelection = nil
        isRenaming = false
        editingTaskID = nil
    }

    /// Submits the draft owned by the editor that initiated the action.
    func submitDraft(_ key: DraftKey) -> Bool {
        let parentID: Int64?
        switch key.kind {
        case .newTask:
            // A native editor can submit before SwiftUI updates it for the next tab.
            guard key.targetID == list.id, finishActiveEditor() else { return false }
            parentID = nil
        case .newSubtask:
            parentID = key.targetID
        case .taskEdit, .listTitle:
            return false
        }
        return submitCreationDraft(key, parentID: parentID)
    }

    func setFooterSubtaskMode(_ enabled: Bool, in listID: Int64) {
        guard listID == list.id else { return }
        if enabled {
            if footerParentID == nil {
                footerParentID = tasks.last(where: { $0.indentLevel == 0 })?.id
            }
        } else {
            footerParentID = nil
        }
    }

    func submitFooterDraft(in listID: Int64) {
        guard listID == list.id, finishActiveEditor() else { return }
        let parentID = footerParentID
        // Keep the draft if the chosen parent was removed, moved or indented.
        if let parentID, !tasks.contains(where: { $0.id == parentID && $0.indentLevel == 0 }) { return }
        _ = submitCreationDraft(DraftKey(.newTask, listID), parentID: parentID)
    }

    private func submitCreationDraft(_ key: DraftKey, parentID: Int64?) -> Bool {
        guard let text = draft(for: key), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              update(.create(text: text, parentID: parentID, draft: key), name: parentID == nil ? "Create Task" : "Create Subtask")
        else { return false }
        forgetDraft(key)
        return true
    }

    func toggle(_ task: NoteTask) {
        let isCompleted = tasks.first(where: { $0.id == task.id })?.isCompleted ?? task.isCompleted
        update(.toggle(id: task.id), name: isCompleted ? "Uncheck Task" : "Check Task")
    }

    func delete(_ task: NoteTask) {
        update(.delete(id: task.id), name: task.indentLevel == 0 ? "Delete Task" : "Delete Subtask")
    }

    func beginEditing(_ task: NoteTask) {
        guard task.listID == list.id, editingTaskID != task.id,
              finishActiveEditor() else { return }
        editingSelection = nil
        editingTaskID = task.id
    }

    @discardableResult
    func finishEditing() -> Bool {
        guard let id = editingTaskID else { return true }
        let key = DraftKey(.taskEdit, id)
        if let text = draft(for: key)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !text.isEmpty, text != tasks.first(where: { $0.id == id })?.text {
            let name = tasks.first(where: { $0.id == id })?.indentLevel == 1 ? "Edit Subtask" : "Edit Task"
            guard update(.edit(id: id, text: text), name: name) else { return false }
            forgetDraft(key)
        }
        cancelEditing()
        return editingTaskID == nil
    }

    private func cancelEditing() {
        guard let id = editingTaskID else { return }
        let key = DraftKey(.taskEdit, id)
        if discardDraft(key) { editingTaskID = nil }
    }

    private func setTasks(_ tasks: [NoteTask]) {
        checklist = Checklist(tasks, options: completedOptions[String(list.id), default: 0])
    }

    private func forgetDeletedDrafts(from before: [NoteTask], after: [NoteTask]) {
        guard after.count < before.count else { return }
        for id in Set(before.map(\.id)).subtracting(after.map(\.id)) {
            forgetDraft(DraftKey(.taskEdit, id))
            forgetDraft(DraftKey(.newSubtask, id))
            if editingTaskID == id { leaveEditMode() }
        }
    }

    @discardableResult
    private func update(_ mutation: TaskMutation, name: String) -> Bool {
        let before = tasks
        do {
            let after = try store.mutate(mutation, in: list.id)
            let change = TaskChange(listID: list.id, before: before, after: after)
            if !change.isEmpty {
                setTasks(after)
                forgetDeletedDrafts(from: before, after: after)
                record(name, change: .tasks(change))
            }
            if unpersistedDrafts.isEmpty { errorMessage = nil }
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    private func record(_ name: String, change: ContentChange) {
        var history = histories[list.id] ?? History()
        history.redo.removeAll()
        history.undo.append(HistoryItem(name: name, change: change))
        if history.undo.count > Self.historyLimit { history.undo.removeFirst() }
        histories[list.id] = history
    }

    private func discardTaskHistory(in listID: Int64) {
        guard var history = histories[listID] else { return }
        history.undo.removeAll { $0.changesTasks }
        history.redo.removeAll { $0.changesTasks }
        histories[listID] = history
    }

    func historyActionName(redo: Bool) -> String? {
        guard let history = histories[list.id] else { return nil }
        return (redo ? history.redo.last : history.undo.last)?.name
    }

    @discardableResult
    func applyHistory(redo: Bool) -> Bool {
        let listID = list.id
        guard var history = histories[listID],
              let item = redo ? history.redo.last : history.undo.last,
              flushPendingDrafts() else { return false }
        do {
            switch item.change {
            case .tasks(let change):
                let before = tasks
                let after = try store.apply(change, redo: redo)
                setTasks(after)
                forgetDeletedDrafts(from: before, after: after)
            case .name(let before, let after):
                lists[activeIndex] = try store.restoreListName(listID, from: redo ? before : after,
                                                             to: redo ? after : before)
            }
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
        if redo {
            history.redo.removeLast()
            history.undo.append(item)
        } else {
            history.undo.removeLast()
            history.redo.append(item)
        }
        histories[listID] = history
        errorMessage = nil
        return true
    }
}
