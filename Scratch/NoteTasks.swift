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
    @ObservationIgnored private var indentationHistories: [Int64: UndoManager] = [:]
    private var completedOptions: [String: Int]
    private var checklist: Checklist
    private var drafts: [DraftKey: String]
    private var unpersistedDrafts: Set<DraftKey> = []
    private var needsRefresh = false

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
            if unpersistedDrafts.remove(key) != nil && unpersistedDrafts.isEmpty && !needsRefresh {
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
            if unpersistedDrafts.isEmpty && !needsRefresh { errorMessage = nil }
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
    func moveTask(
        _ id: Int64, to destination: TaskDropPosition, emptySourceParentCompletion: Bool? = nil
    ) -> Bool {
        guard flushPendingDrafts() else { return false }
        return update {
            try store.moveTask(id, to: destination.listID, parentID: destination.parentID,
                               beforeTaskID: destination.beforeTaskID,
                               emptySourceParentCompletion: emptySourceParentCompletion)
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
        moveIndentation(of: id, to: destination)
    }

    func undoIndentation(redo: Bool) -> Bool {
        guard let history = indentationHistories[list.id] else { return false }
        if redo, history.canRedo {
            history.redo()
        } else if !redo, history.canUndo {
            history.undo()
        } else {
            return false
        }
        return true
    }

    private func moveIndentation(
        of id: Int64, to destination: TaskDropPosition, emptySourceParentCompletion: Bool? = nil
    ) {
        guard destination.listID == list.id,
              let index = tasks.firstIndex(where: { $0.id == id }) else { return }
        let task = tasks[index]
        let following = tasks.dropFirst(index + 1)
        let parentID = task.indentLevel == 1 ? tasks.prefix(index).last(where: { $0.indentLevel == 0 })?.id : nil
        let nextSiblingID = task.indentLevel == 0
            ? following.first(where: { $0.indentLevel == 0 })?.id
            : following.prefix { $0.indentLevel == 1 }.first?.id
        let origin = TaskDropPosition(listID: list.id, parentID: parentID, beforeTaskID: nextSiblingID)
        let previousCompletion: Bool? = destination.parentID.flatMap { parentID in
            guard subtaskCount(for: parentID) == 0,
                  let parent = tasks.first(where: { $0.id == parentID }),
                  parent.isCompleted != task.isCompleted else { return nil }
            return parent.isCompleted
        }
        guard moveTask(id, to: destination, emptySourceParentCompletion: emptySourceParentCompletion)
        else { return }

        let history = indentationHistories[destination.listID] ?? UndoManager()
        history.groupsByEvent = false
        indentationHistories[destination.listID] = history
        let startsGroup = !history.isUndoing && !history.isRedoing
        if startsGroup { history.beginUndoGrouping() }
        history.registerUndo(withTarget: self) { note in
            MainActor.assumeIsolated {
                note.moveIndentation(of: id, to: origin, emptySourceParentCompletion: previousCompletion)
            }
        }
        if startsGroup { history.endUndoGrouping() }
    }

    func clearCompleted() {
        guard finishActiveEditor(), flushPendingDrafts() else { return }
        let before = taskIDs
        if update({ try store.clearCompleted(in: list.id) }) { forgetDeletedDrafts(from: before) }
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
            needsRefresh = false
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
                lists[activeIndex] = try store.renameList(list.id, to: name)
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
              update({ try store.addTask(text, to: list.id, parentID: parentID, consuming: key) })
        else { return false }
        forgetDraft(key)
        return true
    }

    func toggle(_ task: NoteTask) {
        update { try store.toggleTask(task.id) }
    }

    func delete(_ task: NoteTask) {
        let before = taskIDs
        if update({ try store.deleteTask(task.id) }) { forgetDeletedDrafts(from: before) }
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
            guard update({ try store.editTask(id, text: text) }) else { return false }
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

    private func forgetDeletedDrafts(from previousIDs: [Int64]) {
        guard !needsRefresh else { return }
        for id in Set(previousIDs).subtracting(taskIDs) {
            forgetDraft(DraftKey(.taskEdit, id))
            forgetDraft(DraftKey(.newSubtask, id))
            if editingTaskID == id { editingTaskID = nil }
        }
    }

    private func refreshChecklist() throws {
        let listID = list.id
        checklist = Checklist(try store.tasks(in: listID), options: completedOptions[String(listID), default: 0])
        needsRefresh = false
    }

    @discardableResult
    private func update(_ change: () throws -> Void) -> Bool {
        do {
            if needsRefresh { try refreshChecklist() }
            try change()
        } catch {
            errorMessage = error.localizedDescription
            return false
        }

        // A failed refresh cannot turn a successful write into a retryable write.
        do {
            try refreshChecklist()
            if unpersistedDrafts.isEmpty { errorMessage = nil }
        } catch {
            needsRefresh = true
            errorMessage = "Saved, but couldn’t refresh this list. " + error.localizedDescription
        }
        return true
    }
}
