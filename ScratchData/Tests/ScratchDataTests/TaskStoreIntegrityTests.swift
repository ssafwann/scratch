import Darwin
import Foundation
import GRDB
@testable import ScratchData
import Testing

struct TaskStoreIntegrityTests {
    @Test func historyReplayRollsBackPartialRestoreAndPartialDelete() throws {
        try withDatabase { path in
            let store = try TaskStore(path: path)
            let parent = try store.addTask("**Parent**", to: 1)
            let child = try store.addTask("Child", to: 1, parentID: parent.id)
            try store.addTask("Tail", to: 1)
            let before = try store.tasks(in: 1)
            let after = try store.mutate(.delete(id: parent.id), in: 1)
            let change = TaskChange(listID: 1, before: before, after: after)
            let fixture = try DatabaseQueue(path: path)
            try fixture.write { db in
                try db.execute(sql: """
                    CREATE TRIGGER rejectHistoryPosition BEFORE UPDATE OF position ON tasks
                    BEGIN SELECT RAISE(ABORT, 'injected position failure'); END;
                    """)
            }
            #expect(throws: DatabaseError.self) { try store.apply(change, redo: false) }
            #expect(try store.tasks(in: 1) == after)
            try fixture.write { try $0.execute(sql: "DROP TRIGGER rejectHistoryPosition") }
            #expect(try store.apply(change, redo: false) == before)

            let draft = DraftKey(.taskEdit, child.id)
            try store.saveDraft("Unsubmitted", for: draft)
            try fixture.write { db in
                try db.execute(sql: """
                    CREATE TRIGGER rejectHistoryPosition BEFORE UPDATE OF position ON tasks
                    BEGIN SELECT RAISE(ABORT, 'injected position failure'); END;
                    """)
            }
            #expect(throws: DatabaseError.self) { try store.apply(change, redo: true) }
            let reopened = try TaskStore(path: path)
            #expect(try reopened.tasks(in: 1) == before)
            #expect(try reopened.drafts()[draft] == "Unsubmitted")
        }
    }

    @Test func restoresAllDraftKindsAndConsumesThemWithTheirWrites() throws {
        try withDatabase { path in
            let store = try TaskStore(path: path)
            let parent = try store.addTask("Parent", to: 1)
            let task = try store.addTask("Original task", to: 1)
            let footer = DraftKey(.newTask, 1)
            let child = DraftKey(.newSubtask, parent.id)
            let edit = DraftKey(.taskEdit, task.id)
            let title = DraftKey(.listTitle, 1)
            let drafts = [footer: "**New task**\nNext line", child: "New child", edit: "Editing", title: "Work"]
            for (key, text) in drafts { try store.saveDraft(text, for: key) }

            let reopened = try TaskStore(path: path)
            #expect(try reopened.drafts() == drafts)
            try reopened.addTask(drafts[footer, default: ""], to: 1, consumingDraft: true)
            try reopened.addTask(drafts[child, default: ""], to: 1, parentID: parent.id, consumingDraft: true)
            try reopened.editTask(task.id, text: "Editing")
            try reopened.renameList(1, to: "Work")
            #expect(try store.drafts().isEmpty)
            #expect(try store.tasks(in: 1).map(\.text) == ["Parent", "New child", "Editing", "**New task**\nNext line"])
            #expect(try store.lists().first?.name == "Work")
        }
    }

    @Test func footerSubtaskConsumesOnlyItsOwnDraft() throws {
        try withDatabase { path in
            let store = try TaskStore(path: path)
            let parent = try store.addTask("Parent", to: 1)
            let footer = DraftKey(.newTask, 1)
            let inline = DraftKey(.newSubtask, parent.id)
            try store.saveDraft("Footer child", for: footer)
            try store.saveDraft("Inline draft", for: inline)

            #expect(throws: TaskStoreError.invalidDestination) {
                try store.addTask("Wrong note", to: 2, parentID: nil, consuming: footer)
            }
            let child = try store.addTask("Footer child", to: 1, parentID: parent.id, consuming: footer)
            #expect(child.indentLevel == 1)
            #expect(try store.tasks(in: 1).map(\.id) == [parent.id, child.id])
            #expect(try store.drafts() == [inline: "Inline draft"])
        }
    }

    @Test func rollsBackTaskAndDraftConsumptionTogether() throws {
        try withDatabase { path in
            let store = try TaskStore(path: path)
            let key = DraftKey(.newTask, 1)
            try store.saveDraft("Unsubmitted", for: key)
            let fixture = try DatabaseQueue(path: path)
            try fixture.write { db in
                try db.execute(sql: """
                    CREATE TRIGGER rejectDraftConsumption BEFORE DELETE ON drafts
                    BEGIN SELECT RAISE(ABORT, 'injected write failure'); END;
                    """)
            }
            #expect(throws: DatabaseError.self) {
                try store.addTask("Unsubmitted", to: 1, consumingDraft: true)
            }
            #expect(try store.tasks(in: 1).isEmpty)
            #expect(try store.drafts()[key] == "Unsubmitted")
        }
    }

    @Test func rollsBackCrossListMoveAfterDestinationWasUpdated() throws {
        try withDatabase { path in
            let store = try TaskStore(path: path)
            let parent = try store.addTask("Parent", to: 1)
            try store.addTask("Child", to: 1, parentID: parent.id)
            let tail = try store.addTask("Tail", to: 1)
            try store.addTask("Destination", to: 2)
            let source = try store.tasks(in: 1)
            let destination = try store.tasks(in: 2)
            let fixture = try DatabaseQueue(path: path)
            try fixture.write { db in
                try db.execute(sql: """
                    CREATE TRIGGER rejectSourceReorder BEFORE UPDATE OF position ON tasks
                    WHEN OLD.id = \(tail.id)
                    BEGIN SELECT RAISE(ABORT, 'injected write failure'); END;
                    """)
            }
            #expect(throws: DatabaseError.self) { try store.moveTask(parent.id, to: 2) }
            #expect(try store.tasks(in: 1) == source)
            #expect(try store.tasks(in: 2) == destination)
        }
    }

    @Test func clearCompletedPreservesOpenChildrenEvenWithAnInconsistentParent() throws {
        try withDatabase { path in
            let store = try TaskStore(path: path)
            let parent = try store.addTask("Parent", to: 1)
            let child = try store.addTask("Open child", to: 1, parentID: parent.id)
            let checked = try store.addTask("Completed child", to: 1, parentID: parent.id)
            try store.toggleTask(checked.id)
            let fixture = try DatabaseQueue(path: path)
            try fixture.write { db in
                try db.execute(sql: "UPDATE tasks SET isCompleted = 1 WHERE id = ?", arguments: [parent.id])
            }
            try store.clearCompleted(in: 1)
            let remaining = try store.tasks(in: 1)
            #expect(remaining.map(\.id) == [parent.id, child.id])
            #expect(remaining.allSatisfy { !$0.isCompleted })
        }
    }

    @Test func migratesLegacyCompletionWithoutDroppingOpenChildren() throws {
        try withDatabase { path in
            let fixture = try DatabaseQueue(path: path)
            let parent = try TaskStore(path: path).addTask("Parent", to: 1)
            try fixture.write { db in
                try db.execute(sql: """
                    DROP TRIGGER removeTaskDrafts;
                    DROP TABLE drafts;
                    DELETE FROM grdb_migrations WHERE identifier = 'preserveDraftsAndReconcileCompletion';
                    UPDATE tasks SET isCompleted = 1;
                    INSERT INTO tasks (listID, text, position, indentLevel) VALUES (1, 'Open child', 1, 1);
                    """)
            }
            let store = try TaskStore(path: path)
            let rows = try store.tasks(in: 1)
            #expect(rows.first?.id == parent.id)
            #expect(rows.map(\.text) == ["Parent", "Open child"])
            #expect(rows.allSatisfy { !$0.isCompleted })
            #expect(try store.drafts().isEmpty)
        }
    }

    @Test func interruptedMigrationLeavesTheOldSchemaAndRowsIntact() throws {
        try withDatabase { path in
            let store = try TaskStore(path: path)
            let parent = try store.addTask("Parent", to: 1)
            try store.addTask("Child", to: 1, parentID: parent.id)
            let fixture = try DatabaseQueue(path: path)
            try fixture.write { db in
                try db.execute(sql: """
                    DROP TRIGGER removeTaskDrafts;
                    DROP TABLE drafts;
                    DELETE FROM grdb_migrations WHERE identifier = 'preserveDraftsAndReconcileCompletion';
                    UPDATE tasks SET isCompleted = 1 WHERE indentLevel = 0;
                    CREATE TRIGGER rejectRepair BEFORE UPDATE OF isCompleted ON tasks
                    BEGIN SELECT RAISE(ABORT, 'injected migration failure'); END;
                    """)
            }
            #expect(throws: DatabaseError.self) { try TaskStore(path: path) }
            let (completed, hasDrafts, migrationCount) = try fixture.read { db in
                (try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM tasks WHERE isCompleted = 1"),
                 try db.tableExists("drafts"),
                 try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM grdb_migrations"))
            }
            #expect(completed == 1)
            #expect(!hasDrafts)
            #expect(migrationCount == 2)
            try fixture.write { db in try db.execute(sql: "DROP TRIGGER rejectRepair") }
            let reopened = try TaskStore(path: path)
            #expect(try reopened.tasks(in: 1).map(\.isCompleted) == [false, false])
        }
    }

    @Test func rejectsGapsAndNewerDatabasesWithoutRewritingTasks() throws {
        try withDatabase { path in
            let store = try TaskStore(path: path)
            let task = try store.addTask("Keep this task", to: 1)
            let fixture = try DatabaseQueue(path: path)
            try fixture.write { db in
                try db.execute(sql: "UPDATE tasks SET position = 9")
            }
            #expect(throws: TaskStoreError.invalidChecklist) { try store.moveTask(task.id, to: 2) }
            #expect(throws: TaskStoreError.invalidChecklist) { try TaskStore(path: path) }
            try fixture.write { db in
                try db.execute(sql: "INSERT INTO grdb_migrations VALUES ('futureMigration')")
            }
            #expect(throws: TaskStoreError.newerDatabase) { try TaskStore(path: path) }
            #expect(try store.tasks(in: 1).map(\.text) == ["Keep this task"])
            #expect(try store.tasks(in: 1).map(\.position) == [9])
        }
    }

    @Test func appDatabaseAllowsOnlyOneOwnerUntilItCloses() throws {
        try withDatabase { path in
            let directory = URL(fileURLWithPath: path).deletingLastPathComponent()
            do {
                let store = try TaskStore.open(in: directory)
                try store.addTask("Keep this task", to: 1)
                withExtendedLifetime(store) { () -> Void in
                    #expect(throws: TaskStoreError.databaseInUse) { try TaskStore.open(in: directory) }
                }
            }
            let reopened = try TaskStore.open(in: directory)
            #expect(try reopened.tasks(in: 1).map(\.text) == ["Keep this task"])
        }
    }

    @Test func sqliteRecoversOriginalTasksAfterWriterIsKilled() throws {
        try withDatabase { path in
            do {
                let store = try TaskStore(path: path)
                try store.addTask("Committed task", to: 1)
                try store.saveDraft("Committed draft", for: DraftKey(.newTask, 1))
            }

            let writer = Process()
            writer.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
            writer.arguments = ["-batch", "-noheader", path]
            let input = Pipe()
            let output = Pipe()
            writer.standardInput = input
            writer.standardOutput = output
            try writer.run()
            defer {
                if writer.isRunning { kill(writer.processIdentifier, SIGKILL) }
                writer.waitUntilExit()
            }
            try input.fileHandleForWriting.write(contentsOf: Data("""
                PRAGMA cache_size = 2;
                BEGIN IMMEDIATE;
                UPDATE tasks SET text = hex(randomblob(65536));
                DELETE FROM drafts;
                SELECT 'ready';
                """.appending("\n").utf8))
            let reader = output.fileHandleForReading
            var pollState = pollfd(fd: reader.fileDescriptor, events: Int16(POLLIN), revents: 0)
            let readiness = poll(&pollState, 1, 5000)
            guard readiness == 1,
                  String(decoding: reader.availableData, as: UTF8.self).contains("ready")
            else {
                Issue.record("SQLite did not reach the open transaction")
                return
            }
            let killed = Darwin.kill(writer.processIdentifier, SIGKILL)
            guard killed == 0 else {
                Issue.record("Could not interrupt the fixture writer")
                return
            }
            writer.waitUntilExit()
            let recovered = try TaskStore(path: path)
            #expect(try recovered.tasks(in: 1).map(\.text) == ["Committed task"])
            #expect(try recovered.drafts()[DraftKey(.newTask, 1)] == "Committed draft")
            let fixture = try DatabaseQueue(path: path)
            #expect(try fixture.read { try String.fetchOne($0, sql: "PRAGMA integrity_check") } == "ok")
        }
    }

    @Test func retainsDraftsThroughBulkClearAndRemovesThemOnExplicitDelete() throws {
        let store = try TaskStore()
        let parent = try store.addTask("Parent", to: 1)
        let other = try store.addTask("Other", to: 1)
        let draft = DraftKey(.newSubtask, parent.id)
        try store.saveDraft("Unsubmitted child", for: draft)
        try store.toggleTask(parent.id)
        try store.toggleTask(other.id)
        #expect(throws: TaskStoreError.invalidDestination) {
            try store.moveTask(parent.id, to: 1, parentID: other.id)
        }
        try store.clearCompleted(in: 1)
        #expect(try store.tasks(in: 1).map(\.id) == [parent.id])
        #expect(try store.drafts()[draft] == "Unsubmitted child")
        try store.moveTask(parent.id, to: 2)
        #expect(try store.drafts()[draft] == "Unsubmitted child")
        try store.deleteTask(parent.id)
        #expect(try store.drafts().isEmpty)
    }

    @Test func concurrentConnectionsAppendWithoutOverwritingOrRepeatingPositions() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("test.sqlite").path
        let first = try TaskStore(path: path)
        let second = try TaskStore(path: path)
        try await withThrowingTaskGroup(of: Void.self) { group in
            for (index, store) in [first, second].enumerated() {
                group.addTask {
                    for item in 0..<25 { try store.addTask("Writer \(index), task \(item)", to: 1) }
                }
            }
            try await group.waitForAll()
        }
        let tasks = try first.tasks(in: 1)
        #expect(tasks.map(\.position) == Array(0..<50))
        #expect(Set(tasks.map(\.text)).count == 50)
    }

    private func withDatabase(_ test: (String) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try test(directory.appendingPathComponent("test.sqlite").path)
    }
}
