import Foundation
import GRDB

public enum TaskStoreError: Error, Equatable {
    case emptyText
    case listNotFound
    case taskNotFound
    case invalidDestination
}

/// Tasks are stored in display order. Each parent is immediately followed by its subtasks.
public final class TaskStore: Sendable {
    private let database: DatabaseQueue

    public init(path: String = ":memory:") throws {
        database = try DatabaseQueue(path: path)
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
        try migrator.migrate(database)
    }

    public static func openDefault() throws -> TaskStore {
        let support = try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        )
        let directory = support.appendingPathComponent("Scratch", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return try TaskStore(path: directory.appendingPathComponent("Scratch.sqlite").path)
    }

    public func lists() throws -> [TaskList] {
        try database.read { db in
            try TaskList.fetchAll(db, sql: "SELECT id, name FROM lists ORDER BY id")
        }
    }

    public func tasks(in listID: Int64) throws -> [NoteTask] {
        try database.read { db in try Self.tasks(in: listID, db: db) }
    }

    public func renameList(_ listID: Int64, to name: String) throws {
        let name = try Self.validatedText(name)
        try database.write { db in
            try db.execute(sql: "UPDATE lists SET name = ? WHERE id = ?", arguments: [name, listID])
            guard db.changesCount > 0 else { throw TaskStoreError.listNotFound }
        }
    }

    @discardableResult
    public func addTask(_ text: String, to listID: Int64, parentID: Int64? = nil) throws -> NoteTask {
        let text = try Self.validatedText(text)
        return try database.write { db in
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
            return try Self.task(db.lastInsertedRowID, db: db)
        }
    }

    public func editTask(_ id: Int64, text: String) throws {
        let text = try Self.validatedText(text)
        try database.write { db in
            try db.execute(sql: "UPDATE tasks SET text = ? WHERE id = ?", arguments: [text, id])
            guard db.changesCount > 0 else { throw TaskStoreError.taskNotFound }
        }
    }

    public func toggleTask(_ id: Int64) throws {
        try database.write { db in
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
    }

    public func deleteTask(_ id: Int64) throws {
        try database.write { db in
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
    }

    public func clearCompleted(in listID: Int64) throws {
        try database.write { db in
            let tasks = try Self.taskOrder(in: listID, db: db)
            var removed: [Int64] = []
            var remaining: [TaskOrderEntry] = []
            var parentCompleted = false
            for task in tasks {
                if task.indentLevel == 0 { parentCompleted = task.isCompleted }
                if task.isCompleted || parentCompleted {
                    removed.append(task.id)
                } else {
                    remaining.append(task)
                }
            }
            guard !removed.isEmpty else { return }
            try Self.delete(removed, db: db)
            try Self.saveOrder(remaining, listID: listID, db: db)
        }
    }

    /// A nil parent places the task at the top level. A nil anchor appends it among its siblings.
    public func moveTask(
        _ id: Int64, to listID: Int64, parentID: Int64? = nil, beforeTaskID: Int64? = nil
    ) throws {
        try database.write { db in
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
            guard parentID == nil || moved.count == 1 else { throw TaskStoreError.invalidDestination }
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
                try Self.updateParentCompletion(sourceParentID, db: db)
                try Self.updateParentCompletion(parentID, db: db)
            }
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
        return try TaskOrderEntry.fetchAll(statement, arguments: [listID])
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

    private static func updateParentCompletion(_ parentID: Int64?, db: Database) throws {
        guard let parentID else { return }
        let parent = try task(parentID, db: db)
        let end = try lastGroupPosition(for: parent, db: db)
        let completed = try Bool.fetchOne(db, sql: """
            SELECT MIN(isCompleted) FROM tasks
            WHERE listID = ? AND position > ? AND position <= ? AND indentLevel = 1
            """, arguments: [parent.listID, parent.position, end])
        // Without subtasks, the parent keeps the completion state it already had.
        if let completed, completed != parent.isCompleted {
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
