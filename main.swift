// WinTab: a Windows-style Cmd+Tab switcher for macOS that shows live previews of every window.
//
// Hold Cmd and press Tab to open it. Keep pressing Tab (Shift+Tab goes back, arrow keys work too)
// and let go of Cmd to jump to the selected window. Esc cancels; you can also click a preview.
// A quick Cmd+Tab tap switches to the previous window without showing anything, like Windows.
//
// Idle cost is close to zero: no timers, no polling. It only looks at key events, and it
// only takes window screenshots while the switcher is open.

import AppKit
import ApplicationServices
import ScreenCaptureKit

// Private but long-stable system calls (also used by AltTab and others).
@_silgen_name("CGSSetSymbolicHotKeyEnabled") @discardableResult
func CGSSetSymbolicHotKeyEnabled(_ hotKey: Int32, _ enabled: Bool) -> Int32
@_silgen_name("_AXUIElementGetWindow") @discardableResult
func _AXUIElementGetWindow(_ el: AXUIElement, _ id: UnsafeMutablePointer<CGWindowID>) -> AXError

let kCmdTab: Int32 = 1, kCmdShiftTab: Int32 = 2

func setNativeSwitcher(enabled: Bool) {
    CGSSetSymbolicHotKeyEnabled(kCmdTab, enabled)
    CGSSetSymbolicHotKeyEnabled(kCmdShiftTab, enabled)
}

// `wintab --restore` just turns the normal macOS Cmd+Tab back on (used by uninstall.sh).
if CommandLine.arguments.contains("--restore") { setNativeSwitcher(enabled: true); exit(0) }

func log(_ s: String) { print(s); fflush(stdout) }

// MARK: - Windows

struct Win: @unchecked Sendable {
    let id: CGWindowID
    let pid: pid_t
    let title: String
    let appName: String
    let icon: NSImage?
    let size: CGSize
    var minimized = false
}

struct AppInfo: @unchecked Sendable { let pid: pid_t; let name: String; let icon: NSImage? }

/// Minimised windows of the given apps, found through Accessibility (they aren't on screen,
/// so the normal window list skips them). Slow-ish, so call it off the main thread.
func minimizedWindows(of apps: [AppInfo]) -> [Win] {
    var out: [Win] = []
    for app in apps {
        let ax = AXUIElementCreateApplication(app.pid)
        AXUIElementSetMessagingTimeout(ax, 0.15)   // don't let a frozen app hold everything up
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(ax, kAXWindowsAttribute as CFString, &v) == .success,
              let axWins = v as? [AXUIElement] else { continue }
        for aw in axWins {
            var m: CFTypeRef?
            guard AXUIElementCopyAttributeValue(aw, kAXMinimizedAttribute as CFString, &m) == .success,
                  (m as? Bool) == true else { continue }
            var id: CGWindowID = 0
            guard _AXUIElementGetWindow(aw, &id) == .success, id != 0 else { continue }
            var t: CFTypeRef?, s: CFTypeRef?
            AXUIElementCopyAttributeValue(aw, kAXTitleAttribute as CFString, &t)
            var size = CGSize(width: 800, height: 600)
            if AXUIElementCopyAttributeValue(aw, kAXSizeAttribute as CFString, &s) == .success, let s {
                AXValueGetValue(s as! AXValue, .cgSize, &size)
            }
            let title = (t as? String) ?? ""
            out.append(Win(id: id, pid: app.pid, title: title.isEmpty ? app.name : title,
                           appName: app.name, icon: app.icon, size: size, minimized: true))
        }
    }
    return out
}

/// On-screen app windows, front to back (most recently used first).
func currentWindows() -> [Win] {
    guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
    else { return [] }
    let me = getpid()
    var apps: [pid_t: NSRunningApplication] = [:]
    var out: [Win] = []
    for w in list {
        guard (w[kCGWindowLayer as String] as? Int) == 0,
              let id = w[kCGWindowNumber as String] as? CGWindowID,
              let pid = w[kCGWindowOwnerPID as String] as? pid_t, pid != me,
              (w[kCGWindowAlpha as String] as? Double ?? 1) > 0,
              let b = w[kCGWindowBounds as String] as? [String: Any],
              let r = CGRect(dictionaryRepresentation: b as CFDictionary),
              r.width >= 80, r.height >= 60
        else { continue }
        let app = apps[pid] ?? NSRunningApplication(processIdentifier: pid)
        apps[pid] = app
        guard let app, app.activationPolicy == .regular else { continue }
        let appName = app.localizedName ?? (w[kCGWindowOwnerName as String] as? String ?? "")
        let title = (w[kCGWindowName as String] as? String) ?? ""
        out.append(Win(id: id, pid: pid, title: title.isEmpty ? appName : title,
                       appName: appName, icon: app.icon, size: r.size))
    }
    return out
}

/// Bring one specific window to the front (not just its app).
func focus(_ w: Win) {
    let axApp = AXUIElementCreateApplication(w.pid)
    var value: CFTypeRef?
    if AXUIElementCopyAttributeValue(axApp, kAXWindowsAttribute as CFString, &value) == .success,
       let axWins = value as? [AXUIElement] {
        for aw in axWins {
            var wid: CGWindowID = 0
            if _AXUIElementGetWindow(aw, &wid) == .success, wid == w.id {
                if w.minimized { AXUIElementSetAttributeValue(aw, kAXMinimizedAttribute as CFString, kCFBooleanFalse) }
                AXUIElementSetAttributeValue(aw, kAXMainAttribute as CFString, kCFBooleanTrue)
                AXUIElementPerformAction(aw, kAXRaiseAction as CFString)
                break
            }
        }
    }
    AXUIElementSetAttributeValue(axApp, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
    NSRunningApplication(processIdentifier: w.pid)?.activate()
}

// MARK: - UI

final class Tile: NSView {
    let index: Int
    let thumb = CALayer()
    let iconView = NSImageView()
    let label = NSTextField(labelWithString: "")
    var onHover: ((Int) -> Void)?
    var onClick: ((Int) -> Void)?
    let thumbRect: CGRect

    init(frame: CGRect, index: Int, win: Win, image: CGImage?) {
        self.index = index
        let pad: CGFloat = 8, labelH: CGFloat = 22
        thumbRect = CGRect(x: pad, y: pad + labelH + 4, width: frame.width - pad * 2,
                           height: frame.height - pad * 2 - labelH - 4)
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 10

        thumb.frame = thumbRect
        thumb.contentsGravity = .resizeAspect
        thumb.minificationFilter = .trilinear
        layer?.addSublayer(thumb)

        iconView.frame = CGRect(x: pad, y: pad, width: labelH, height: labelH)
        iconView.image = win.icon
        iconView.imageScaling = .scaleProportionallyUpOrDown
        addSubview(iconView)

        label.frame = CGRect(x: pad + labelH + 6, y: pad + 2, width: frame.width - pad * 2 - labelH - 6, height: 18)
        label.stringValue = win.title
        label.textColor = .white
        label.font = .systemFont(ofSize: 12, weight: .medium)
        label.lineBreakMode = .byTruncatingTail
        addSubview(label)

        setImage(image, fallback: win.icon)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }
    required init?(coder: NSCoder) { fatalError() }

    func setImage(_ img: CGImage?, fallback: NSImage?) {
        if let img {
            thumb.contents = img
            thumb.frame = thumbRect
        } else if let fallback {
            // No preview yet (or no Screen Recording permission): show a big app icon instead.
            let s = min(thumbRect.width, thumbRect.height) * 0.55
            thumb.frame = CGRect(x: thumbRect.midX - s / 2, y: thumbRect.midY - s / 2, width: s, height: s)
            thumb.contents = fallback
        }
    }

    var selected = false {
        didSet {
            layer?.backgroundColor = selected ? NSColor.white.withAlphaComponent(0.18).cgColor : nil
            layer?.borderWidth = selected ? 2 : 0
            layer?.borderColor = NSColor.controlAccentColor.cgColor
        }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseEntered(with event: NSEvent) { onHover?(index) }
    override func mouseMoved(with event: NSEvent) { onHover?(index) }
    override func mouseDown(with event: NSEvent) { onClick?(index) }
}

@MainActor
final class Switcher {
    static let shared = Switcher()

    private(set) var active = false
    private var wins: [Win] = []
    private var sel = 0
    private var tiles: [Tile] = []
    private var columns = 1
    private var session = 0
    private var cache: [CGWindowID: CGImage] = [:]   // last preview of each window, so reopening is instant
    private var panel: NSPanel?

    // MARK: keys

    private var overlayDue = false
    // The mouse only picks a window once it has actually moved since Cmd+Tab was pressed,
    // so a cursor that just happens to be sitting where the switcher pops up does nothing.
    private var mouseAtOpen = NSPoint.zero
    private var mouseLive = false

    private func hover(_ i: Int) {
        if !mouseLive {
            let p = NSEvent.mouseLocation
            guard hypot(p.x - mouseAtOpen.x, p.y - mouseAtOpen.y) > 4 else { return }
            mouseLive = true
        }
        select(i)
    }

    /// Debug: write what the switcher would show to the log (`kill -USR1 <pid>`).
    func dumpWindows() {
        let onScreen = currentWindows()
        let me = getpid()
        let apps = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.processIdentifier != me }
            .map { AppInfo(pid: $0.processIdentifier, name: $0.localizedName ?? "", icon: nil) }
        Task.detached {
            let mins = minimizedWindows(of: apps)
            await MainActor.run {
                log("On screen (\(onScreen.count)): " + onScreen.map { "\($0.appName) – \($0.title)" }.joined(separator: " | "))
                log("Minimised (\(mins.count)): " + mins.map { "\($0.appName) – \($0.title)" }.joined(separator: " | "))
            }
        }
    }

    func start(backwards: Bool) {
        wins = currentWindows()
        active = true
        overlayDue = false
        mouseAtOpen = NSEvent.mouseLocation
        mouseLive = false
        session += 1
        sel = wins.count <= 1 ? 0 : (backwards ? wins.count - 1 : 1)
        let s = session
        captureAll(session: s)
        // Minimised windows are found in the background and added to the end of the list.
        let me = getpid()
        let apps = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.processIdentifier != me }
            .map { AppInfo(pid: $0.processIdentifier, name: $0.localizedName ?? "", icon: $0.icon) }
        Task.detached {
            let mins = minimizedWindows(of: apps)
            await MainActor.run { Switcher.shared.addMinimized(mins, session: s) }
        }
        // Like Windows: a quick Cmd+Tab tap just flips to the previous window, no overlay flash.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.13) { [self] in
            if active && session == s { overlayDue = true; if !wins.isEmpty { show() } }
        }
    }

    private func addMinimized(_ mins: [Win], session s: Int) {
        guard active, session == s else { return }
        let have = Set(wins.map(\.id))
        let new = mins.filter { !have.contains($0.id) }
        guard !new.isEmpty else { return }
        wins += new
        if overlayDue { show() }   // redraw with the extra windows (keeps the current selection)
    }

    func move(_ delta: Int) {
        guard active, !wins.isEmpty else { return }
        select((sel + delta + wins.count) % wins.count)
    }

    func moveRow(_ dir: Int) {
        guard active, !wins.isEmpty else { return }
        let n = sel + dir * columns
        if n >= 0 && n < wins.count { select(n) }
    }

    func commit() {
        guard active else { return }
        let target = wins.indices.contains(sel) ? wins[sel] : nil
        close()
        if let target { focus(target) }
    }

    func cancel() { close() }

    private func select(_ i: Int) {
        if tiles.indices.contains(sel) { tiles[sel].selected = false }
        sel = i
        if tiles.indices.contains(sel) { tiles[sel].selected = true }
    }

    private func close() {
        active = false
        session += 1
        panel?.orderOut(nil)
        panel?.contentView = nil
        tiles = []
        wins = []
        // Afterwards, forget previews of windows that have been closed. Minimised windows are
        // kept, since their last preview is the only one we'll get until they're restored.
        DispatchQueue.main.async { [self] in
            let all = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? []
            let live = Set(all.compactMap { $0[kCGWindowNumber as String] as? CGWindowID })
            cache = cache.filter { live.contains($0.key) }
        }
    }

    // MARK: overlay

    private func show() {
        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main!
        let vis = screen.visibleFrame
        let pad: CGFloat = 18, gap: CGFloat = 10
        var tileW: CGFloat = 250
        var tileH: CGFloat { tileW * 0.62 + 38 }
        let maxW = vis.width * 0.9 - pad * 2, maxH = vis.height * 0.85 - pad * 2
        var cols = 1, rows = 1
        while true {
            cols = max(1, min(wins.count, Int((maxW + gap) / (tileW + gap))))
            rows = Int(ceil(Double(wins.count) / Double(cols)))
            if CGFloat(rows) * (tileH + gap) - gap <= maxH || tileW < 110 { break }
            tileW *= 0.9
        }
        columns = cols
        let width = CGFloat(cols) * (tileW + gap) - gap + pad * 2
        let height = CGFloat(rows) * (tileH + gap) - gap + pad * 2

        let p = panel ?? makePanel()
        panel = p
        let bg = NSVisualEffectView(frame: CGRect(x: 0, y: 0, width: width, height: height))
        bg.material = .hudWindow
        bg.blendingMode = .behindWindow
        bg.state = .active
        bg.appearance = NSAppearance(named: .darkAqua)
        bg.wantsLayer = true
        bg.layer?.cornerRadius = 16
        bg.layer?.masksToBounds = true

        tiles = wins.enumerated().map { i, w in
            let r = i / cols, c = i % cols
            // Center a short last row, like Windows does.
            let inRow = (r == rows - 1) ? wins.count - r * cols : cols
            let rowOffset = CGFloat(cols - inRow) * (tileW + gap) / 2
            let x = pad + rowOffset + CGFloat(c) * (tileW + gap)
            let y = height - pad - CGFloat(r + 1) * tileH - CGFloat(r) * gap
            let t = Tile(frame: CGRect(x: x, y: y, width: tileW, height: tileH), index: i, win: w, image: cache[w.id])
            t.onHover = { [weak self] i in self?.hover(i) }
            t.onClick = { [weak self] i in self?.select(i); self?.commit() }
            bg.addSubview(t)
            return t
        }
        tiles[sel].selected = true
        p.contentView = bg
        p.setFrame(CGRect(x: vis.midX - width / 2, y: vis.midY - height / 2, width: width, height: height), display: true)
        p.orderFrontRegardless()
    }

    private func makePanel() -> NSPanel {
        let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        p.level = .popUpMenu
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        return p
    }

    // MARK: previews

    private var logged = Set<String>()
    private func logOnce(_ s: String) { if logged.insert(s).inserted { log(s) } }

    private func captureAll(session s: Int) {
        // No permission pre-check here: macOS caches that answer for the life of the process,
        // so a permission granted after launch would never be noticed. Just try.
        let targets = wins
        Task { @MainActor in
            let content: SCShareableContent
            do { content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true) }
            catch { self.logOnce("Preview capture unavailable: \(error.localizedDescription)"); return }
            let byID = Dictionary(content.windows.map { ($0.windowID, $0) }, uniquingKeysWith: { a, _ in a })
            let scale = NSScreen.main?.backingScaleFactor ?? 2
            for (i, w) in targets.enumerated() {
                guard let scw = byID[w.id] else { continue }
                Task { @MainActor in
                    let cfg = SCStreamConfiguration()
                    // Only grab as many pixels as the tile shows.
                    let k = min(1, 260 * scale / max(w.size.width, w.size.height))
                    cfg.width = max(1, Int(w.size.width * k))
                    cfg.height = max(1, Int(w.size.height * k))
                    cfg.showsCursor = false
                    cfg.ignoreShadowsSingleWindow = true
                    let filter = SCContentFilter(desktopIndependentWindow: scw)
                    let img: CGImage
                    do { img = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg) }
                    catch { self.logOnce("Capture failed for \(w.appName): \(error.localizedDescription)"); return }
                    self.cache[w.id] = img
                    if self.session == s, self.tiles.indices.contains(i) {
                        self.tiles[i].setImage(img, fallback: nil)
                    }
                }
            }
        }
    }
}

// MARK: - Keyboard hook

let kTab: Int64 = 48, kEsc: Int64 = 53, kLeft: Int64 = 123, kRight: Int64 = 124, kDown: Int64 = 125, kUp: Int64 = 126
var tap: CFMachPort?

@MainActor func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {   // true = swallow the event
    let sw = Switcher.shared
    let flags = event.flags
    let key = event.getIntegerValueField(.keyboardEventKeycode)
    switch type {
    case .keyDown:
        let cmdOnly = flags.contains(.maskCommand) && !flags.contains(.maskControl) && !flags.contains(.maskAlternate)
        if key == kTab && cmdOnly {
            let back = flags.contains(.maskShift)
            if sw.active { sw.move(back ? -1 : 1) } else { sw.start(backwards: back) }
            return true
        }
        guard sw.active else { return false }
        switch key {
        case kEsc: sw.cancel()
        case kLeft: sw.move(-1)
        case kRight: sw.move(1)
        case kUp: sw.moveRow(-1)
        case kDown: sw.moveRow(1)
        default: break
        }
        return true   // while the switcher is open, keys don't leak into the app behind it
    case .keyUp:
        return sw.active || (key == kTab && flags.contains(.maskCommand))
    case .flagsChanged:
        if sw.active && !flags.contains(.maskCommand) { sw.commit() }
        return false
    default:
        return false
    }
}

@MainActor func installTap() -> Bool {
    let mask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue) | (1 << CGEventType.flagsChanged.rawValue)
    guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                    eventsOfInterest: CGEventMask(mask),
                                    callback: { _, type, event, _ in
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        let swallow = MainActor.assumeIsolated { handle(type, event) }
        return swallow ? nil : Unmanaged.passUnretained(event)
    }, userInfo: nil) else { return false }
    tap = t
    CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, t, 0), .commonModes)
    CGEvent.tapEnable(tap: t, enable: true)
    // Our tap now owns Cmd+Tab, so switch off the built-in icon-only switcher.
    setNativeSwitcher(enabled: false)
    log("WinTab running")
    return true
}

// MARK: - Startup

// Always give the normal Cmd+Tab back when we stop, however we stop.
atexit { setNativeSwitcher(enabled: true) }
var signalSources: [DispatchSourceSignal] = []
let dumpSignal = DispatchSource.makeSignalSource(signal: SIGUSR1, queue: .main)
signal(SIGUSR1, SIG_IGN)
dumpSignal.setEventHandler { MainActor.assumeIsolated { Switcher.shared.dumpWindows() } }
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
app.setActivationPolicy(.accessory)   // no Dock icon, no menu bar

// Ask for permissions on first run. Keyboard access is required; Screen Recording is for previews.
AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary)
if !CGPreflightScreenCaptureAccess() { CGRequestScreenCaptureAccess() }

if !MainActor.assumeIsolated({ installTap() }) {
    log("Waiting for Accessibility permission…")
    // Check every few seconds until permission is granted, then stop checking.
    Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { t in
        MainActor.assumeIsolated { if installTap() { t.invalidate() } }
    }
}

app.run()
