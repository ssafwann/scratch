import AppKit
import ScratchData
import SwiftUI

@main
@MainActor
enum EdgeTestApp {
    static func main() throws {
        guard let path = ProcessInfo.processInfo.environment["SCRATCH_EDGE_DATABASE"],
              let defaults = UserDefaults(suiteName: "ScratchEdgeTests.\(UUID().uuidString)") else {
            throw CocoaError(.fileNoSuchFile)
        }

        let note = try NoteTasks(store: TaskStore(path: path), defaults: defaults)
        let application = NSApplication.shared
        let delegate = EdgeTestDelegate(note: note, defaults: defaults)
        application.delegate = delegate
        withExtendedLifetime(delegate) { application.run() }
    }
}

@MainActor
private final class EdgeTestDelegate: NSObject, NSApplicationDelegate {
    private let controller: NoteWindowController

    init(note: NoteTasks, defaults: UserDefaults) {
        controller = NoteWindowController(note: note, defaults: defaults,
                                          shouldReduceMotion: { EdgeWindowGeometry.reduceMotion }) {
            NSApp.terminate(nil)
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.activate()
        controller.showInitialWindow()
        Task { @MainActor in await controller.runEdgeAudit() }
    }

    func applicationDidResignActive(_ notification: Notification) {
        controller.applicationDidResignActive()
    }
}

@MainActor
enum EdgeEditorProbe {
    static weak var footer: NSTextView?
}

private struct EdgeCapturesFooterKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var edgeCapturesFooter: Bool {
        get { self[EdgeCapturesFooterKey.self] }
        set { self[EdgeCapturesFooterKey.self] = newValue }
    }
}
