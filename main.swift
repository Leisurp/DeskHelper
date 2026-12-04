// WinTab: one small menu bar app that makes a Mac desk feel like a Windows desk.
//   wintab.swift   - Windows 11 style Cmd+Tab with window previews, and snap layouts.
//   scroll.swift   - external mouse wheels: reversed, smooth, hold keys, button actions.
//   actions.swift  - what a mouse button can do.
//   headset.swift  - audio output follows a SteelSeries Arctis Nova 5 headset. The mic is never changed.
//   settings.swift - saved settings.
//   menu.swift     - the menu bar icon and its menu.
// install.sh builds ~/Applications/WinTab.app and a LaunchAgent that starts it at login and
// restarts it if it ever crashes. Idle cost is close to zero.

import AppKit

// `WinTab --restore` just turns the normal macOS Cmd+Tab back on (used by uninstall.sh).
if CommandLine.arguments.contains("--restore") { setNativeSwitcher(enabled: true); exit(0) }

func log(_ s: String) {
    let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd HH:mm:ss"
    print("\(df.string(from: Date()))  \(s)"); fflush(stdout)
}

// Always give the normal Cmd+Tab back when we stop, however we stop.
atexit { setNativeSwitcher(enabled: true) }
var signalSources: [DispatchSourceSignal] = []
let dumpSignal = DispatchSource.makeSignalSource(signal: SIGUSR1, queue: .main)
signal(SIGUSR1, SIG_IGN)
dumpSignal.setEventHandler { MainActor.assumeIsolated { Switcher.shared.dumpWindows() } } // debug: `kill -USR1 <pid>`
dumpSignal.resume()

for sig in [SIGTERM, SIGINT, SIGHUP] {
    signal(sig, SIG_IGN)
    let src = DispatchSource.makeSignalSource(signal: sig, queue: .main)
    src.setEventHandler { exit(0) }
    src.resume()
    signalSources.append(src)
}

// Only one copy should run. macOS's "Quit & Reopen" (after granting Screen Recording) can start a
// second copy next to the login agent, so the newest copy closes any older ones, and waits for
// them to finish so their exit can't switch the normal Cmd+Tab back on after we've taken over.
let others = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "com.user.wintab")
    .map(\.processIdentifier).filter { $0 != getpid() }
for pid in others { kill(pid, SIGTERM) }
let waitUntil = Date().addingTimeInterval(2)
while others.contains(where: { kill($0, 0) == 0 }) && Date() < waitUntil { usleep(50_000) }

let app = NSApplication.shared
app.setActivationPolicy(.accessory)   // menu bar icon only: no Dock icon, no app switcher entry

// Ask for permissions on first run. Accessibility is required; Screen Recording is for previews.
AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary)
if !CGPreflightScreenCaptureAccess() { CGRequestScreenCaptureAccess() }

// Window features (keyboard hook on the main thread).
if !MainActor.assumeIsolated({ installTap() }) {
    log("Window features waiting for Accessibility permission")
    // Check every few seconds until permission is granted, then stop checking.
    Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { t in
        MainActor.assumeIsolated { if installTap() { t.invalidate() } }
    }
}

// Mouse features (their own thread) and headset switching.
startMouseFeatures()
startHeadsetWatcher()

// One slow, shared timer: ask the headset dongle for its state and keep the mouse hook alive.
let pollTimer = Timer(timeInterval: 3, repeats: true) { _ in
    pollHeadset()
    checkScrollTap()
}
pollTimer.tolerance = 1 // let macOS batch wakeups to save power
RunLoop.main.add(pollTimer, forMode: .common)
pollTimer.fire()

let menuController = MainActor.assumeIsolated { MenuController() }
log("WinTab running")
app.run()
