// What a mouse button can do when it is bound to an action.

import AppKit

/// The Dock's own trigger for Mission Control, App Exposé and Show Desktop.
/// It is a private macOS function, so we look it up at run time and fall back if it is missing.
typealias CoreDockSendNotificationFn = @convention(c) (CFString, Int32) -> Void
let coreDockSend: CoreDockSendNotificationFn? = {
    guard let sym = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CoreDockSendNotification") else { return nil } // -2 = RTLD_DEFAULT
    return unsafeBitCast(sym, to: CoreDockSendNotificationFn.self)
}()

func dock(_ notification: String) -> Bool {
    guard let send = coreDockSend else { return false }
    send(notification as CFString, 0)
    return true
}

/// Presses a key with modifiers, for example ⌘[ for Back.
func pressKey(_ code: CGKeyCode, _ flags: CGEventFlags) {
    for down in [true, false] {
        guard let e = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down) else { continue }
        e.flags = flags
        e.post(tap: .cghidEventTap)
    }
}

func runButtonAction(_ action: ButtonAction) {
    switch action {
    case .none: break
    case .back: pressKey(33, .maskCommand)    // ⌘[
    case .forward: pressKey(30, .maskCommand) // ⌘]
    case .missionControl:
        if !dock("com.apple.expose.awake") {
            NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Mission Control.app"))
        }
    case .appWindows: _ = dock("com.apple.expose.front.awake")
    case .showDesktop: _ = dock("com.apple.showdesktop.awake")
    }
}
