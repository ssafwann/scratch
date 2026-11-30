import GRDB

public struct TaskList: Identifiable, Decodable, FetchableRecord, Equatable, Sendable {
    public let id: Int64
    public let name: String
}

public struct NoteTask: Identifiable, Decodable, FetchableRecord, TableRecord, Equatable, Sendable {
    public static let databaseTableName = "tasks"

    public let id: Int64
    public let listID: Int64
    public let text: String
    public let isCompleted: Bool
    public let position: Int
    public internal(set) var indentLevel: Int
}

extension NoteTask {
    // The matching projection in TaskStore keeps the full-list read on GRDB's fast column path.
    init(orderedRow row: Row) throws {
        self.init(id: try row.decode(atIndex: 0),
                  listID: try row.decode(atIndex: 1),
                  text: try row.decode(atIndex: 2),
                  isCompleted: try row.decode(atIndex: 3),
                  position: try row.decode(atIndex: 4),
                  indentLevel: try row.decode(atIndex: 5))
    }
}

public struct DraftKey: Hashable, Sendable {
    public enum Kind: Int, Sendable {
        case newTask = 0
        case newSubtask = 1
        case taskEdit = 2
        case listTitle = 3
    }

    public let kind: Kind
    public let targetID: Int64

    public init(_ kind: Kind, _ targetID: Int64) {
        self.kind = kind
        self.targetID = targetID
    }
}
