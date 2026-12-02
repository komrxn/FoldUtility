import AppKit

struct DisplayCandidate {
    let id: CGDirectDisplayID
    let builtIn: Bool
    let active: Bool
}

enum DisplaySelector {
    static func select(_ candidates: [DisplayCandidate]) -> CGDirectDisplayID? {
        candidates.first { $0.builtIn && $0.active }?.id
    }
    @MainActor static var builtInScreen: NSScreen? {
        NSScreen.screens.first { screen in
            guard let id = screen.displayID else { return false }
            return CGDisplayIsBuiltin(id) != 0 && CGDisplayIsActive(id) != 0 && CGDisplayIsAsleep(id) == 0
        }
    }
}
extension NSScreen {
    var displayID: CGDirectDisplayID? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }
}

enum CaptureFilterPolicy {
    static func excludedWindowIDs(available: Set<CGWindowID>, overlayIDs: Set<CGWindowID>) -> Set<CGWindowID>
    {
        available.intersection(overlayIDs)
    }
}
