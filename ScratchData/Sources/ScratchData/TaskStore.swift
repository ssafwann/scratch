import Darwin
import Foundation
import GRDB

public enum TaskStoreError: LocalizedError, Equatable {
    case emptyText
    case listNotFound
    case taskNotFound
    case invalidDestination
    case invalidChecklist
    case newerDatabase
    case databaseInUse

    public var errorDescription: String? {
        switch self {
        case .emptyText: "Enter some text."
        case .listNotFound: "The list no longer exists."
        case .taskNotFound: "The task no longer exists."
        case .invalidDestination: "The task can’t be moved or added here."
        case .invalidChecklist: "Scratch found inconsistent task order or missing lists. The database was left in place."
        case .newerDatabase: "This database was opened by a newer version of Scratch."
        case .databaseInUse: "Another Scratch instance is using this database."
        }
    }
}

/// Tasks are stored in display order. Each parent is immediately followed by its subtasks.
public final class TaskStore: Sendable {
    private let database: DatabaseQueue
    private let instanceLock: FileHandle?

    public convenience init(path: String = ":memory:") throws {
        try self.init(path: path, instanceLock: nil)
    }

    private init(path: String, instanceLock: FileHandle?) throws {
        self.instanceLock = instanceLock
        var configuration = Configuration()
        configuration.busyMode = .timeout(0.5)
        database = try DatabaseQueue(path: path, configuration: configuration)
        try Self.prepareDatabase(database)
    }

    private static func prepareDatabase(_ database: DatabaseQueue) throws {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("createListsAndTasks") { db in
            try db.execute(sql: """
                CREATE TABLE lists (
                    id INTEGER PRIMARY KEY CHECK (id BETWEEN 1 AND 6),
                    name TEXT NOT NULL
                );

                INSERT INTO lists (id, name) VALUES
                    (1, 'Untitled'), (2, 'Untitled'), (3, 'Untitled'),
                    (4, 'Untitled'), (5, 'Untitled'), (6, 'Untitled');

                CREATE TABLE tasks (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    listID INTEGER NOT NULL REFERENCES lists(id),
                    text TEXT NOT NULL,
                    isCompleted BOOLEAN NOT NULL DEFAULT 0 CHECK (isCompleted IN (0, 1)),
                    position INTEGER NOT NULL CHECK (position >= 0),
                    indentLevel INTEGER NOT NULL DEFAULT 0 CHECK (indentLevel IN (0, 1))
                );

                CREATE INDEX taskOrder ON tasks (listID, position);
                """)
        }
        migrator.registerMigration("completeParentsWithCompletedSubtasks") { db in
            let parentIDs = try Int64.fetchAll(db, sql: """
                SELECT parent.id FROM tasks AS parent
                WHERE parent.indentLevel = 0 AND parent.isCompleted = 0 AND EXISTS (
                    SELECT 1 FROM tasks AS child
                    WHERE child.listID = parent.listID AND child.position = parent.position + 1
                        AND child.indentLevel = 1 AND child.isCompleted = 1
                )
                """)
            for id in parentIDs {
                try Self.updateParentCompletion(id, db: db)
            }
        }
        migrator.registerMigration("preserveDraftsAndReconcileCompletion") { db in
            try db.execute(sql: """
                CREATE TABLE drafts (
                    kind INTEGER NOT NULL CHECK (kind BETWEEN 0 AND 3),
                    targetID INTEGER NOT NULL,
                    text TEXT NOT NULL,
                    PRIMARY KEY (kind, targetID)
                );

                CREATE TRIGGER removeTaskDrafts AFTER DELETE ON tasks BEGIN
                    DELETE FROM drafts WHERE kind IN (1, 2) AND targetID = OLD.id;
                END;
                """)
            for listID in 1...6 {
                let tasks = try Self.taskOrder(in: Int64(listID), db: db)
                var index = tasks.startIndex
                while index < tasks.endIndex {
                    let group = Self.group(in: tasks, at: index)
                    let children = tasks[(index + 1)..<group.upperBound]
                    if !children.isEmpty {
                        let completed = children.allSatisfy(\.isCompleted)
                        if completed != tasks[index].isCompleted {
                            try Self.setCompletion(completed, of: tasks[index].id, db: db)
                        }
                    }
                    index = group.upperBound
                }
            }
        }
        try database.read { db in
            guard try String.fetchOne(db, sql: "PRAGMA quick_check(1)") == "ok"
            else { throw TaskStoreError.invalidChecklist }
            let applied = try migrator.appliedIdentifiers(db)
            guard applied.isSubset(of: migrator.migrations) else { throw TaskStoreError.newerDatabase }
            if applied.contains("createListsAndTasks") {
                guard try Int64.fetchAll(db, sql: "SELECT id FROM lists ORDER BY id") == [1, 2, 3, 4, 5, 6],
                      try Row.fetchOne(db, sql: "PRAGMA foreign_key_check") == nil
                else { throw TaskStoreError.invalidChecklist }
                for id in 1...6 { _ = try Self.taskOrder(in: Int64(id), db: db) }
            }
        }
        try migrator.migrate(database)
    }

    deinit {
        guard let instanceLock else { return }
        // A duplicated descriptor can retain the lock after this handle closes.
        while flock(instanceLock.fileDescriptor, LOCK_UN) == -1, errno == EINTR {}
        try? instanceLock.close()
    }

    public static func openDefault() throws -> TaskStore {
        let support = try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        )
        let directory = support.appendingPathComponent("Scratch", isDirectory: true)
        return try open(in: directory)
    }

    static func open(in directory: URL) throws -> TaskStore {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let lockPath = directory.appendingPathComponent("Scratch.lock").path
        let descriptor = openLockFile(lockPath)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let lock = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        // Keep the lock file in place so every process locks the same inode.
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
            if errno == EWOULDBLOCK { throw TaskStoreError.databaseInUse }
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        return try TaskStore(path: directory.appendingPathComponent("Scratch.sqlite").path, instanceLock: lock)
    }

    private static func openLockFile(_ path: String) -> Int32 {
        Darwin.open(path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
    }

    public func drafts() throws -> [DraftKey: String] {
        try database.read { db in
            var drafts: [DraftKey: String] = [:]
            for row in try Row.fetchAll(db, sql: "SELECT kind, targetID, text FROM drafts") {
                let rawKind: Int = try row.decode(atIndex: 0)
                guard let kind = DraftKey.Kind(rawValue: rawKind) else { throw TaskStoreError.invalidChecklist }
                drafts[DraftKey(kind, try row.decode(atIndex: 1))] = try row.decode(atIndex: 2)
            }
            return drafts
        }
    }

    public func saveDraft(_ text: String?, for key: DraftKey) throws {
        try database.write { db in
            guard let text else {
                try Self.removeDraft(key, db: db)
                return
            }
            switch key.kind {
            case .newTask, .listTitle:
                try Self.requireList(key.targetID, db: db)
            case .taskEdit:
                _ = try Self.task(key.targetID, db: db)
            case .newSubtask:
                guard try Self.task(key.targetID, db: db).indentLevel == 0
                else { throw TaskStoreError.invalidDestination }
            }
            try db.execute(sql: """
                INSERT INTO drafts (kind, targetID, text) VALUES (?, ?, ?)
                ON CONFLICT (kind, targetID) DO UPDATE SET text = excluded.text
                """, arguments: [key.kind.rawValue, key.targetID, text])
        }
    }

    private static func removeDraft(_ key: DraftKey, db: Database) throws {
        try db.execute(sql: "DELETE FROM drafts WHERE kind = ? AND targetID = ?",
                       arguments: [key.kind.rawValue, key.targetID])
    }

    public func lists() throws -> [TaskList] {
        try database.read { db in
            try TaskList.fetchAll(db, sql: "SELECT id, name FROM lists ORDER BY id")
        }
    }

    public func tasks(in listID: Int64) throws -> [NoteTask] {
        try database.read { db in try Self.tasks(in: listID, db: db) }
    }

    /// Fetch the new checklist inside the write so a failed read rolls back the action too.
    public func mutate(_ mutation: TaskMutation, in listID: Int64) throws -> [NoteTask] {
        try database.write { db in
            if let id = mutation.taskID, try Self.task(id, db: db).listID != listID {
                throw TaskStoreError.invalidDestination
            }
            switch mutation {
            case .create(let text, let parentID, let draft):
                _ = try Self.addTask(text, to: listID, parentID: parentID, consuming: draft, db: db)
            case .edit(let id, let text):
                try Self.editTask(id, text: text, db: db)
            case .toggle(let id):
                try Self.toggleTask(id, db: db)
            case .delete(let id):
                try Self.deleteTask(id, db: db)
            case .clearCompleted:
                try Self.clearCompleted(in: listID, db: db)
            case .move(let id, let destination, let parentID, let beforeTaskID):
                try Self.moveTask(id, to: destination, parentID: parentID, beforeTaskID: beforeTaskID,
                                  emptySourceParentCompletion: nil, db: db)
            }
            return try Self.tasks(in: listID, db: db)
        }
    }

    public func apply(_ change: TaskChange, redo: Bool) throws -> [NoteTask] {
        try database.write { db in
            let listID = change.listID
            for task in redo ? change.removed : change.inserted {
                guard task.listID == listID, try Self.task(task.id, db: db) == task
                else { throw TaskStoreError.invalidChecklist }
                try db.execute(sql: "DELETE FROM tasks WHERE id = ?", arguments: [task.id])
            }
            for task in redo ? change.inserted : change.removed {
                guard task.listID == listID else { throw TaskStoreError.invalidChecklist }
                try db.execute(sql: """
                    INSERT INTO tasks (id, listID, text, isCompleted, position, indentLevel) VALUES (?, ?, ?, ?, ?, ?)
                    """, arguments: [task.id, listID, task.text, task.isCompleted, task.position, task.indentLevel])
            }
            for position in change.positions {
                try db.execute(sql: "UPDATE tasks SET position = ? WHERE listID = ? AND id = ? AND position = ?",
                               arguments: [redo ? position.after : position.before, listID, position.id,
                                           redo ? position.before : position.after])
                guard db.changesCount == 1 else { throw TaskStoreError.invalidChecklist }
            }
            for record in change.records {
                let expected = redo ? record.before : record.after
                let target = redo ? record.after : record.before
                guard expected.listID == listID, target.listID == listID,
                      try Self.task(expected.id, db: db) == expected
                else { throw TaskStoreError.invalidChecklist }
                try db.execute(sql: """
                    UPDATE tasks SET text = ?, isCompleted = ?, position = ?, indentLevel = ? WHERE id = ?
                    """, arguments: [target.text, target.isCompleted, target.position, target.indentLevel, target.id])
            }
            let tasks = try Self.tasks(in: listID, db: db)
            guard tasks.first?.indentLevel != 1,
                  tasks.enumerated().allSatisfy({ $0.offset == $0.element.position })
            else { throw TaskStoreError.invalidChecklist }
            return tasks
        }
    }

    /// History changes committed content without consuming the current title draft.
    public func restoreListName(_ listID: Int64, from expected: String, to name: String) throws -> TaskList {
        try database.write { db in
            try db.execute(sql: "UPDATE lists SET name = ? WHERE id = ? AND name = ?",
                           arguments: [name, listID, expected])
            guard db.changesCount == 1 else { throw TaskStoreError.invalidChecklist }
            return TaskList(id: listID, name: name)
        }
    }

    @discardableResult
    public func renameList(_ listID: Int64, to name: String) throws -> TaskList {
        let name = try Self.validatedText(name)
        return try database.write { db in
            try db.execute(sql: "UPDATE lists SET name = ? WHERE id = ?", arguments: [name, listID])
            guard db.changesCount > 0 else { throw TaskStoreError.listNotFound }
            try Self.removeDraft(DraftKey(.listTitle, listID), db: db)
            return TaskList(id: listID, name: name)
        }
    }

    @discardableResult
    public func addTask(_ text: String, to listID: Int64, parentID: Int64? = nil, consumingDraft: Bool = false) throws -> NoteTask {
        let key = parentID.map { DraftKey(.newSubtask, $0) } ?? DraftKey(.newTask, listID)
        return try addTask(text, to: listID, parentID: parentID, consuming: consumingDraft ? key : nil)
    }

    @discardableResult
    public func addTask(_ text: String, to listID: Int64, parentID: Int64?, consuming key: DraftKey?) throws -> NoteTask {
        try database.write { db in
            try Self.addTask(text, to: listID, parentID: parentID, consuming: key, db: db)
        }
    }

    private static func addTask(_ text: String, to listID: Int64, parentID: Int64?, consuming key: DraftKey?, db: Database) throws -> NoteTask {
        if let key, key != DraftKey(.newTask, listID), key != parentID.map({ DraftKey(.newSubtask, $0) }) {
            throw TaskStoreError.invalidDestination
        }
        let text = try Self.validatedText(text)
        try Self.requireList(listID, db: db)
        var position = try Self.endOfList(listID, db: db)
        if let parentID {
            guard let parent = try NoteTask.fetchOne(db, key: parentID),
                  parent.listID == listID, parent.indentLevel == 0
            else { throw TaskStoreError.invalidDestination }
            if let nextParent = try Self.nextParentPosition(after: parent, db: db) {
                position = nextParent
                try db.execute(
                    sql: "UPDATE tasks SET position = position + 1 WHERE listID = ? AND position >= ?",
                    arguments: [listID, position]
                )
            }
            if parent.isCompleted { try Self.setCompletion(false, of: parentID, db: db) }
        }
        try db.execute(
            sql: "INSERT INTO tasks (listID, text, position, indentLevel) VALUES (?, ?, ?, ?)",
            arguments: [listID, text, position, parentID == nil ? 0 : 1]
        )
        let task = try Self.task(db.lastInsertedRowID, db: db)
        if let key {
            try Self.removeDraft(key, db: db)
        }
        return task
    }

    public func editTask(_ id: Int64, text: String) throws {
        try database.write { db in
            try Self.editTask(id, text: text, db: db)
        }
    }

    private static func editTask(_ id: Int64, text: String, db: Database) throws {
        let text = try Self.validatedText(text)
        try db.execute(sql: "UPDATE tasks SET text = ? WHERE id = ?", arguments: [text, id])
        guard db.changesCount > 0 else { throw TaskStoreError.taskNotFound }
        try Self.removeDraft(DraftKey(.taskEdit, id), db: db)
    }

    public func toggleTask(_ id: Int64) throws {
        try database.write { db in
            try Self.toggleTask(id, db: db)
        }
    }

    private static func toggleTask(_ id: Int64, db: Database) throws {
        let task = try Self.task(id, db: db)
        let completed = !task.isCompleted
        if task.indentLevel == 0 {
            let end = try Self.lastGroupPosition(for: task, db: db)
            try db.execute(sql: """
                UPDATE tasks SET isCompleted = ?
                WHERE listID = ? AND position BETWEEN ? AND ? AND isCompleted != ?
                """, arguments: [completed, task.listID, task.position, end, completed])
        } else {
            try Self.setCompletion(completed, of: id, db: db)
            try Self.updateParentCompletion(Self.parentID(of: task, db: db), db: db)
        }
    }

    public func deleteTask(_ id: Int64) throws {
        try database.write { db in
            try Self.deleteTask(id, db: db)
        }
    }

    private static func deleteTask(_ id: Int64, db: Database) throws {
        let task = try Self.task(id, db: db)
        let parentID = try Self.parentID(of: task, db: db)
        let end = try Self.lastGroupPosition(for: task, db: db)
        try db.execute(
            sql: "DELETE FROM tasks WHERE listID = ? AND position BETWEEN ? AND ?",
            arguments: [task.listID, task.position, end]
        )
        let removed = db.changesCount
        try db.execute(
            sql: "UPDATE tasks SET position = position - ? WHERE listID = ? AND position > ?",
            arguments: [removed, task.listID, end]
        )
        try Self.updateParentCompletion(parentID, db: db)
    }

    public func clearCompleted(in listID: Int64) throws {
        try database.write { db in
            try Self.clearCompleted(in: listID, db: db)
        }
    }

    private static func clearCompleted(in listID: Int64, db: Database) throws {
        let tasks = try Self.taskOrder(in: listID, db: db)
        let draftedTasks = try Set(Int64.fetchAll(db, sql: """
            SELECT targetID FROM drafts WHERE kind IN (?, ?)
            """, arguments: [DraftKey.Kind.newSubtask.rawValue, DraftKey.Kind.taskEdit.rawValue]))
        var removed: [Int64] = []
        var remaining: [TaskOrderEntry] = []
        var index = tasks.startIndex
        while index < tasks.endIndex {
            let group = Self.group(in: tasks, at: index)
            let parent = tasks[index]
            let children = tasks[(index + 1)..<group.upperBound]
            if parent.isCompleted, children.allSatisfy(\.isCompleted) {
                if tasks[group].contains(where: { draftedTasks.contains($0.id) }) {
                    remaining.append(contentsOf: tasks[group])
                } else {
                    removed.append(contentsOf: tasks[group].map(\.id))
                }
            } else {
                remaining.append(parent)
                for child in children {
                    if child.isCompleted, !draftedTasks.contains(child.id) { removed.append(child.id) }
                    else { remaining.append(child) }
                }
                if parent.isCompleted { try Self.setCompletion(false, of: parent.id, db: db) }
            }
            index = group.upperBound
        }
        guard !removed.isEmpty else { return }
        try Self.delete(removed, db: db)
        try Self.saveOrder(remaining, listID: listID, db: db)
    }

    /// A nil parent places the task at the top level. A nil anchor appends it among its siblings.
    /// The optional completion override applies when the source parent loses its last subtask.
    public func moveTask(
        _ id: Int64, to listID: Int64, parentID: Int64? = nil, beforeTaskID: Int64? = nil,
        emptySourceParentCompletion: Bool? = nil
    ) throws {
        try database.write { db in
            try Self.moveTask(id, to: listID, parentID: parentID, beforeTaskID: beforeTaskID, emptySourceParentCompletion: emptySourceParentCompletion, db: db)
        }
    }

    private static func moveTask(_ id: Int64, to listID: Int64, parentID: Int64?, beforeTaskID: Int64?, emptySourceParentCompletion: Bool?, db: Database) throws {
        guard let task = try TaskOrderEntry.fetchOne(db, sql: """
            SELECT id, listID, isCompleted, position, indentLevel FROM tasks WHERE id = ?
            """, arguments: [id])
        else { throw TaskStoreError.taskNotFound }
        var source = try Self.taskOrder(in: task.listID, db: db)
        let sourceParentID = task.indentLevel == 1
            ? source[..<task.position].last { $0.indentLevel == 0 }?.id
            : nil
        let range = Self.group(in: source, at: task.position)
        var moved = Array(source[range])
        if parentID != nil {
            guard moved.count == 1,
                  try Bool.fetchOne(db, sql: "SELECT EXISTS (SELECT 1 FROM drafts WHERE kind = ? AND targetID = ?)",
                                    arguments: [DraftKey.Kind.newSubtask.rawValue, id]) == false
            else { throw TaskStoreError.invalidDestination }
        }
        source.removeSubrange(range)

        let sameList = task.listID == listID
        var destination = sameList ? source : try Self.taskOrder(in: listID, db: db)
        let index = try Self.insertionIndex(in: destination, parentID: parentID, beforeTaskID: beforeTaskID)
        moved[0].indentLevel = parentID == nil ? 0 : 1
        destination.insert(contentsOf: moved, at: index)
        let changedIndent = task.indentLevel == moved[0].indentLevel ? nil : id
        try Self.saveOrder(destination, listID: listID, changedIndent: changedIndent, db: db)
        if !sameList {
            try Self.saveOrder(source, listID: task.listID, db: db)
        }
        if sourceParentID != parentID {
            try Self.updateParentCompletion(sourceParentID, whenEmpty: emptySourceParentCompletion, db: db)
            try Self.updateParentCompletion(parentID, db: db)
        }
    }

    private static func validatedText(_ text: String) throws -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw TaskStoreError.emptyText }
        return trimmed
    }

    private static func tasks(in listID: Int64, db: Database) throws -> [NoteTask] {
        try requireList(listID, db: db)
        let statement = try db.cachedStatement(sql: """
            SELECT id, listID, text, isCompleted, position, indentLevel
            FROM tasks WHERE listID = ? ORDER BY position
            """)
        let rows = try Row.fetchCursor(statement, arguments: [listID])
        var tasks: [NoteTask] = []
        while let row = try rows.next() {
            tasks.append(try NoteTask(orderedRow: row))
        }
        return tasks
    }

    private struct TaskOrderEntry: FetchableRecord {
        let id: Int64
        let listID: Int64
        let isCompleted: Bool
        let position: Int
        var indentLevel: Int

        init(row: Row) throws {
            id = try row.decode(atIndex: 0)
            listID = try row.decode(atIndex: 1)
            isCompleted = try row.decode(atIndex: 2)
            position = try row.decode(atIndex: 3)
            indentLevel = try row.decode(atIndex: 4)
        }
    }

    private static func taskOrder(in listID: Int64, db: Database) throws -> [TaskOrderEntry] {
        try requireList(listID, db: db)
        let statement = try db.cachedStatement(sql: """
            SELECT id, listID, isCompleted, position, indentLevel
            FROM tasks WHERE listID = ? ORDER BY position
            """)
        let entries = try TaskOrderEntry.fetchAll(statement, arguments: [listID])
        guard entries.first?.indentLevel != 1,
              entries.enumerated().allSatisfy({ $0.offset == $0.element.position })
        else { throw TaskStoreError.invalidChecklist }
        return entries
    }

    private static func requireList(_ listID: Int64, db: Database) throws {
        guard try Bool.fetchOne(db, sql: "SELECT EXISTS(SELECT 1 FROM lists WHERE id = ?)", arguments: [listID])
                == true else { throw TaskStoreError.listNotFound }
    }

    private static func endOfList(_ listID: Int64, db: Database) throws -> Int {
        try Int.fetchOne(db, sql: "SELECT COALESCE(MAX(position) + 1, 0) FROM tasks WHERE listID = ?",
                         arguments: [listID]) ?? 0
    }

    private static func nextParentPosition(after task: NoteTask, db: Database) throws -> Int? {
        try Int.fetchOne(db, sql: """
            SELECT position FROM tasks WHERE listID = ? AND position > ? AND indentLevel = 0
            ORDER BY position LIMIT 1
            """, arguments: [task.listID, task.position])
    }

    private static func lastGroupPosition(for task: NoteTask, db: Database) throws -> Int {
        guard task.indentLevel == 0 else { return task.position }
        return try nextParentPosition(after: task, db: db).map { $0 - 1 } ?? Int.max
    }

    private static func task(_ id: Int64, db: Database) throws -> NoteTask {
        guard let task = try NoteTask.fetchOne(db, key: id) else { throw TaskStoreError.taskNotFound }
        return task
    }

    private static func group(in tasks: [TaskOrderEntry], at index: Int) -> Range<Int> {
        let next = index + 1
        guard tasks[index].indentLevel == 0 else { return index..<next }
        let end = tasks[next...].firstIndex { $0.indentLevel == 0 } ?? tasks.endIndex
        return index..<end
    }

    private static func insertionIndex(
        in tasks: [TaskOrderEntry], parentID: Int64?, beforeTaskID: Int64?
    ) throws -> Int {
        let candidates: Range<Int>
        let depth: Int
        if let parentID {
            guard let index = tasks.firstIndex(where: { $0.id == parentID && $0.indentLevel == 0 })
            else { throw TaskStoreError.invalidDestination }
            candidates = (index + 1)..<group(in: tasks, at: index).upperBound
            depth = 1
        } else {
            candidates = tasks.indices
            depth = 0
        }
        guard let beforeTaskID else { return candidates.upperBound }
        guard let index = candidates.first(where: {
            tasks[$0].id == beforeTaskID && tasks[$0].indentLevel == depth
        }) else { throw TaskStoreError.invalidDestination }
        return index
    }

    private static func parentID(of task: NoteTask, db: Database) throws -> Int64? {
        guard task.indentLevel == 1 else { return nil }
        return try Int64.fetchOne(db, sql: """
            SELECT id FROM tasks WHERE listID = ? AND position < ? AND indentLevel = 0
            ORDER BY position DESC LIMIT 1
            """, arguments: [task.listID, task.position])
    }

    private static func updateParentCompletion(_ parentID: Int64?, whenEmpty: Bool? = nil, db: Database) throws {
        guard let parentID else { return }
        let parent = try task(parentID, db: db)
        let end = try lastGroupPosition(for: parent, db: db)
        let completed = try Bool.fetchOne(db, sql: """
            SELECT MIN(isCompleted) FROM tasks
            WHERE listID = ? AND position > ? AND position <= ? AND indentLevel = 1
            """, arguments: [parent.listID, parent.position, end])
        // Undo can restore the state a childless parent had before receiving a subtask.
        if let completed = completed ?? whenEmpty, completed != parent.isCompleted {
            try setCompletion(completed, of: parentID, db: db)
        }
    }

    private static func setCompletion(_ completed: Bool, of id: Int64, db: Database) throws {
        try db.execute(sql: "UPDATE tasks SET isCompleted = ? WHERE id = ?", arguments: [completed, id])
    }

    private static func delete(_ ids: [Int64], db: Database) throws {
        // Bind a bounded number of parameters even on SQLite builds with low variable limits.
        let batchSize = 500
        for start in stride(from: 0, to: ids.count, by: batchSize) {
            let batch = ids[start..<min(start + batchSize, ids.count)]
            try NoteTask.filter(batch.contains(Column("id"))).deleteAll(db)
        }
    }

    private static func saveOrder(
        _ tasks: [TaskOrderEntry], listID: Int64, changedIndent: Int64? = nil, db: Database
    ) throws {
        let statement = try db.cachedStatement(
            sql: "UPDATE tasks SET listID = ?, position = ?, indentLevel = ? WHERE id = ?"
        )
        for (position, task) in tasks.enumerated()
        where task.listID != listID || task.position != position || task.id == changedIndent {
            try statement.execute(arguments: [listID, position, task.indentLevel, task.id])
        }
    }
}
