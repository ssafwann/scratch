import AppKit
import CoreServices

extension NoteWindowController {
    func runLaunchAudit() async {
        func result(_ name: String, _ ok: Bool) {
            print("LAUNCH \(ok ? "PASS" : "FAIL") \(name)")
        }
        func until(_ condition: () -> Bool) async -> Bool {
            for _ in 0..<100 {
                if condition() { return true }
                try? await Task.sleep(for: .milliseconds(20))
            }
            return false
        }
        let event = NSAppleEventDescriptor(eventClass: kCoreEventClass, eventID: kAEOpenApplication,
                                           targetDescriptor: nil, returnID: AEReturnID(kAutoGenerateReturnID),
                                           transactionID: AETransactionID(kAnyTransactionID))
        let manual = ScratchLaunch(event: event)
        event.setParam(NSAppleEventDescriptor(enumCode: keyAELaunchedAsLogInItem), forKeyword: keyAEPropData)
        let login = ScratchLaunch(event: event)
        result("only the login-marked launch event selects quiet startup",
               manual == .manual && login == .login && ScratchLaunch(event: nil) == .manual)

        let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first
        finder?.activate()
        let finderActivated = await until { finder?.isActive == true && !NSApp.isActive }
        window?.orderOut(nil)

        let suite = "ScratchEdgeTests.Login.\(UUID().uuidString)"
        if let defaults = UserDefaults(suiteName: suite), let screen = NSScreen.main {
            defer { defaults.removePersistentDomain(forName: suite) }
            let frame = CGRect(x: screen.visibleFrame.minX + 30, y: screen.visibleFrame.minY + 30,
                               width: 320, height: 280)
            defaults.set(NSStringFromRect(frame), forKey: "noteFrame")

            for pinned in [false, true] {
                defaults.set(pinned, forKey: "notePinned")
                let quiet = NoteWindowController(note: edgeNote, defaults: defaults) {}
                quiet.showInitialWindow(launch: login)
                try? await Task.sleep(for: .milliseconds(100))
                let panel = quiet.window as? NotePanel
                result("login restores the \(pinned ? "pinned" : "unpinned") note without taking focus",
                       finderActivated && finder?.isActive == true && panel?.isVisible == true
                       && panel?.isKeyWindow == false && panel?.frame == frame
                       && panel?.level == (pinned ? .floating : .normal) && !quiet.edgePresentation.showsEdges)
                if pinned {
                    panel?.focusFromClick()
                    let focused = await until {
                        NSApp.isActive && panel?.isKeyWindow == true && quiet.edgePresentation.showsEdges
                    }
                    result("an intentional click activates the login-restored note", focused)
                }
                panel?.orderOut(nil)
            }
            finder?.activate()
            let returnedToFinder = await until { finder?.isActive == true && !NSApp.isActive }
            let foreground = NoteWindowController(note: edgeNote, defaults: defaults) {}
            foreground.showInitialWindow(launch: manual)
            let activated = await until {
                NSApp.isActive && foreground.window?.isKeyWindow == true && foreground.edgePresentation.showsEdges
            }
            result("a manual launch activates Scratch and focuses the note", returnedToFinder && activated)
            foreground.window?.orderOut(nil)
        }
    }
}
