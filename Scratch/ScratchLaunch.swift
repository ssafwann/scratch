import AppKit
import CoreServices

enum ScratchLaunch {
    case manual, login

    init(event: NSAppleEventDescriptor?) {
        if event?.eventClass == kCoreEventClass, event?.eventID == kAEOpenApplication,
           event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem {
            self = .login
        } else {
            self = .manual
        }
    }
}
