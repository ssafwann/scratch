import ScratchData
import SwiftUI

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
        var hasCompletedSubtasks = false
        var id: Int64 { parent.id }
    }

    private static let completedOptionsKey = "completedTaskOptions"
    private static let selectedListKey = "selectedListID"

    private(set) var lists: [TaskList]
    private(set) var activeIndex: Int
    private(set) var isRenaming = false
    var renamedTitle = ""
    private(set) var editingTaskID: Int64?
    var editedText = ""
    private(set) var errorMessage: String?
    private var completedOptions: [String: Int]
    private var checklist: Checklist {
        didSet { checklistRevision &+= 1 }
    }
    @ObservationIgnored private(set) var checklistRevision = 0

    private let store: TaskStore
    private let defaults: UserDefaults
    var list: TaskList { lists[activeIndex] }
    var tasks: [NoteTask] { checklist.tasks }
    var taskIDs: [Int64] { checklist.ids }
    var visibleGroups: [TaskGroup] { checklist.groups }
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
    }

    func completedOption(_ option: CompletedOption) -> Bool {
        (completedOptions[String(list.id), default: 0] & option.rawValue) != 0
    }

    func setCompletedOption(_ option: CompletedOption, enabled: Bool) {
        guard finishEditing(), finishRenaming() else { return }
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
                    if task.isCompleted { groups[index].hasCompletedSubtasks = true }
                }
            }

            func arranged<T>(_ items: [T], isCompleted: (T) -> Bool) -> [T] {
                guard hide || moveToBottom else { return items }
                let open = items.filter { !isCompleted($0) }
                return hide ? open : open + items.filter(isCompleted)
            }

            if hide || moveToBottom {
                groups = arranged(groups) { $0.parent.isCompleted }
                for index in groups.indices {
                    groups[index].children = arranged(groups[index].children, isCompleted: \.isCompleted)
                }
            }
            self.ids = ids
            self.groups = groups
            self.uncompletedCount = uncompletedCount
        }
    }

    func moveTask(_ id: Int64, to destination: TaskDropPosition) {
        update {
            try store.moveTask(id, to: destination.listID, parentID: destination.parentID,
                               beforeTaskID: destination.beforeTaskID)
        }
    }

    func clearCompleted() {
        guard finishEditing(), finishRenaming() else { return }
        update { try store.clearCompleted(in: list.id) }
    }

    func selectList(at index: Int) {
        guard lists.indices.contains(index), index != activeIndex,
              finishRenaming(), finishEditing() else { return }
        do {
            let listID = lists[index].id
            let selectedTasks = try store.tasks(in: listID)
            activeIndex = index
            checklist = Checklist(selectedTasks, options: completedOptions[String(listID), default: 0])
            defaults.set(listID, forKey: Self.selectedListKey)
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func beginRenaming() {
        guard !isRenaming, finishEditing() else { return }
        renamedTitle = list.name
        isRenaming = true
    }

    @discardableResult
    func finishRenaming() -> Bool {
        guard isRenaming else { return true }
        let name = renamedTitle.split(whereSeparator: \.isNewline).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty, name != list.name {
            do {
                try store.renameList(list.id, to: name)
                lists = try store.lists()
                errorMessage = nil
            } catch {
                errorMessage = error.localizedDescription
                return false
            }
        }
        cancelRenaming()
        return true
    }

    func cancelRenaming() {
        isRenaming = false
        renamedTitle = ""
    }

    func add(_ text: String, parentID: Int64? = nil) -> Bool {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        return update { try store.addTask(text, to: list.id, parentID: parentID) }
    }

    func toggle(_ task: NoteTask) {
        update { try store.toggleTask(task.id) }
    }

    func delete(_ task: NoteTask) {
        if editingTaskID == task.id { cancelEditing() }
        update { try store.deleteTask(task.id) }
    }

    func beginEditing(_ task: NoteTask) {
        guard editingTaskID != task.id, finishRenaming(), finishEditing() else { return }
        editedText = task.text
        editingTaskID = task.id
    }

    @discardableResult
    func finishEditing() -> Bool {
        guard let id = editingTaskID else { return true }
        let text = editedText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty, text != tasks.first(where: { $0.id == id })?.text {
            guard update({ try store.editTask(id, text: text) }) else { return false }
        }
        cancelEditing()
        return true
    }

    func cancelEditing() {
        editingTaskID = nil
        editedText = ""
    }

    @discardableResult
    private func update(_ change: () throws -> Void) -> Bool {
        do {
            try change()
            let listID = list.id
            checklist = Checklist(try store.tasks(in: listID), options: completedOptions[String(listID), default: 0])
            errorMessage = nil
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }
}
