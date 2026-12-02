public enum TaskMutation {
    case create(text: String, parentID: Int64?, draft: DraftKey)
    case edit(id: Int64, text: String)
    case toggle(id: Int64)
    case delete(id: Int64)
    case clearCompleted
    case move(id: Int64, destination: Int64, parentID: Int64?, beforeTaskID: Int64?)

    var taskID: Int64? {
        switch self {
        case .edit(let id, _), .toggle(let id), .delete(let id), .move(let id, _, _, _): id
        case .create, .clearCompleted: nil
        }
    }
}

public struct TaskChange {
    struct Position {
        let id: Int64
        let before: Int
        let after: Int
    }

    struct Record {
        let before: NoteTask
        let after: NoteTask
    }

    public let listID: Int64
    let inserted: [NoteTask]
    let removed: [NoteTask]
    let positions: [Position]
    let records: [Record]

    public var isEmpty: Bool { inserted.isEmpty && removed.isEmpty && positions.isEmpty && records.isEmpty }

    public init(listID: Int64, before: [NoteTask], after: [NoteTask]) {
        self.listID = listID
        var old = Dictionary(uniqueKeysWithValues: before.map { ($0.id, $0) })
        var inserted: [NoteTask] = []
        var positions: [Position] = []
        var records: [Record] = []
        for task in after {
            guard let prior = old.removeValue(forKey: task.id) else {
                inserted.append(task)
                continue
            }
            if prior.indentLevel != task.indentLevel || prior.isCompleted != task.isCompleted || prior.text != task.text {
                records.append(Record(before: prior, after: task))
            } else if prior.position != task.position {
                positions.append(Position(id: task.id, before: prior.position, after: task.position))
            }
        }
        self.inserted = inserted
        removed = Array(old.values)
        self.positions = positions
        self.records = records
    }
}
