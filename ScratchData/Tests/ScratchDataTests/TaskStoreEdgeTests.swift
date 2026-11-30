import Foundation
import ScratchData
import Testing

struct TaskStoreEdgeTests {
    @Test func preservesUnusualTextAcrossDraftsEditsAndMoves() throws {
        let store = try TaskStore()
        let text = "👩🏽‍💻 👨‍👩‍👧‍👦 e\u{301} 日本語 العربية\n**bold** [literal](https://example.com)\u{0000}suffix"
        let draft = DraftKey(.newTask, 1)
        try store.saveDraft(text, for: draft)
        #expect(try store.drafts()[draft]?.utf8.elementsEqual(text.utf8) == true)

        let task = try store.addTask(text, to: 1, consumingDraft: true)
        try store.moveTask(task.id, to: 6)
        let moved = try #require(store.tasks(in: 6).first)
        #expect(moved.text.utf8.elementsEqual(text.utf8))
        #expect(try store.drafts().isEmpty)

        let longText = String(repeating: "🧪\tمرحبا\n", count: 10_000) + "end"
        try store.editTask(task.id, text: longText)
        #expect(try store.tasks(in: 6).first?.text.utf8.elementsEqual(longText.utf8) == true)
        #expect(throws: TaskStoreError.emptyText) { try store.addTask(" \t\r\n\u{3000}", to: 6) }
    }

    @Test(arguments: [UInt64(7), 393, 7136])
    func mixedOperationsKeepListsConsistentAfterReopening(seed: UInt64) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let path = folder.appendingPathComponent("test.sqlite").path

        var generator = SequenceGenerator(state: seed)
        var store = try TaskStore(path: path)
        let lists = try store.lists().map(\.id)
        for step in 0..<300 {
            let list = lists[generator.next(lists.count)]
            let tasks = try store.tasks(in: list)
            let parents = tasks.filter { $0.indentLevel == 0 }
            if tasks.isEmpty || generator.next(5) == 0 {
                try store.addTask("Task \(step)", to: list)
            } else {
                let chosen = tasks[generator.next(tasks.count)]
                switch generator.next(7) {
                case 0:
                    if let parent = parents.last { try store.addTask("Child \(step)", to: list, parentID: parent.id) }
                case 1:
                    try store.toggleTask(chosen.id)
                case 2:
                    try store.deleteTask(chosen.id)
                case 3:
                    let other = lists.filter { $0 != list }
                    try store.moveTask(chosen.id, to: other[generator.next(other.count)])
                case 4:
                    try store.editTask(chosen.id, text: "Edited \(step)")
                case 5:
                    try store.clearCompleted(in: list)
                default:
                    let key = DraftKey(.taskEdit, chosen.id)
                    try store.saveDraft("Draft \(step)", for: key)
                }
            }
            if step % 20 == 0 { store = try TaskStore(path: path) }
            var ids = Set<Int64>()
            for listID in lists {
                let rows = try store.tasks(in: listID)
                #expect(rows.map(\.position) == Array(rows.indices))
                #expect(rows.first?.indentLevel != 1)
                for (index, row) in rows.enumerated() {
                    #expect(row.listID == listID)
                    #expect(ids.insert(row.id).inserted)
                    if row.indentLevel == 0 {
                        let children = rows.dropFirst(index + 1).prefix { $0.indentLevel == 1 }
                        if !children.isEmpty {
                            #expect(row.isCompleted == children.allSatisfy(\.isCompleted))
                        }
                    }
                }
            }
            #expect(try store.drafts().keys.allSatisfy { ids.contains($0.targetID) })
        }
    }

    private struct SequenceGenerator {
        var state: UInt64

        mutating func next(_ count: Int) -> Int {
            state = state &* 6_364_136_223_846_793_005 &+ 1
            return Int((state >> 32) % UInt64(count))
        }
    }
}
