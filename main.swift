// WinTab: Windows 11 style window switching and snapping for macOS.
//
// Cmd+Tab: hold Cmd and press Tab to see a live preview of every window. Keep pressing Tab
// (Shift+Tab goes back, arrow keys work too) and let go of Cmd to jump to the selected window.
// Esc cancels; you can also click a preview. A quick Cmd+Tab tap flips to the previous window.
//
// Snap layouts: drag a window to the top middle of the screen and a bar of layouts drops down.
// Drop the window on a zone to snap it there, then pick windows for the other zones (Snap Assist).
// Windows snapped together form a snap group, which Cmd+Tab shows and restores as one item.
//
// Idle cost is close to zero: no timers, no polling. It only looks at key and mouse events, and
// it only takes window screenshots while the switcher or Snap Assist is open.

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

// MARK: - Coordinates
// AppKit puts (0,0) at the bottom left of the main screen; window frames from Accessibility and
// the window list put it at the top left. These flip between the two.

@MainActor var primaryHeight: CGFloat { NSScreen.screens.first?.frame.height ?? 0 }
@MainActor func flip(_ r: CGRect) -> CGRect {
    CGRect(x: r.minX, y: primaryHeight - r.maxY, width: r.width, height: r.height)
}
@MainActor func flip(_ p: NSPoint) -> CGPoint { CGPoint(x: p.x, y: primaryHeight - p.y) }
@MainActor func screenUnderMouse() -> NSScreen {
    NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main!
}

// MARK: - Accessibility helpers

func axAttr(_ el: AXUIElement, _ name: String) -> CFTypeRef? {
    var v: CFTypeRef?
    return AXUIElementCopyAttributeValue(el, name as CFString, &v) == .success ? v : nil
}

func axFrame(_ el: AXUIElement) -> CGRect? {
    guard let p = axAttr(el, kAXPositionAttribute), let s = axAttr(el, kAXSizeAttribute) else { return nil }
    var pt = CGPoint.zero, sz = CGSize.zero
    AXValueGetValue(p as! AXValue, .cgPoint, &pt)
    AXValueGetValue(s as! AXValue, .cgSize, &sz)
    return CGRect(origin: pt, size: sz)
}

func setAXFrame(_ el: AXUIElement, _ r: CGRect) {
    var p = r.origin, s = r.size
    // Position, size, then position again: a window moving to a smaller spot may otherwise be
    // pushed back by the screen edge before it shrinks.
    if let v = AXValueCreate(.cgPoint, &p) { AXUIElementSetAttributeValue(el, kAXPositionAttribute as CFString, v) }
    if let v = AXValueCreate(.cgSize, &s) { AXUIElementSetAttributeValue(el, kAXSizeAttribute as CFString, v) }
    if let v = AXValueCreate(.cgPoint, &p) { AXUIElementSetAttributeValue(el, kAXPositionAttribute as CFString, v) }
}

func windowID(_ el: AXUIElement) -> CGWindowID? {
    var id: CGWindowID = 0
    return _AXUIElementGetWindow(el, &id) == .success && id != 0 ? id : nil
}

func axWindow(pid: pid_t, id: CGWindowID) -> AXUIElement? {
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, 0.3)
    guard let ws = axAttr(app, kAXWindowsAttribute) as? [AXUIElement] else { return nil }
    return ws.first { windowID($0) == id }
}

/// The normal app window at a screen point (top-left coordinates), if there is one.
func windowUnder(_ p: CGPoint) -> (AXUIElement, pid_t)? {
    let sys = AXUIElementCreateSystemWide()
    AXUIElementSetMessagingTimeout(sys, 0.1)
    var hit: AXUIElement?
    guard AXUIElementCopyElementAtPosition(sys, Float(p.x), Float(p.y), &hit) == .success, let hit else { return nil }
    var pid: pid_t = 0
    AXUIElementGetPid(hit, &pid)
    var win = hit
    if (axAttr(hit, kAXRoleAttribute) as? String) != kAXWindowRole {
        guard let w = axAttr(hit, kAXWindowAttribute) else { return nil }
        win = w as! AXUIElement
    }
    guard (axAttr(win, kAXSubroleAttribute) as? String) == kAXStandardWindowSubrole else { return nil }
    return (win, pid)
}

// MARK: - Windows

struct Win: @unchecked Sendable {
    let id: CGWindowID
    let pid: pid_t
    let title: String
    let appName: String
    let icon: NSImage?
    let frame: CGRect          // top-left coordinates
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
        guard let axWins = axAttr(ax, kAXWindowsAttribute) as? [AXUIElement] else { continue }
        for aw in axWins {
            guard (axAttr(aw, kAXMinimizedAttribute) as? Bool) == true, let id = windowID(aw) else { continue }
            let title = (axAttr(aw, kAXTitleAttribute) as? String) ?? ""
            let frame = axFrame(aw) ?? CGRect(x: 0, y: 0, width: 800, height: 600)
            out.append(Win(id: id, pid: app.pid, title: title.isEmpty ? app.name : title,
                           appName: app.name, icon: app.icon, frame: frame, minimized: true))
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
                       appName: appName, icon: app.icon, frame: r))
    }
    return out
}

/// Bring one specific window to the front (not just its app).
func focus(_ w: Win) {
    let axApp = AXUIElementCreateApplication(w.pid)
    if let aw = axWindow(pid: w.pid, id: w.id) {
        if w.minimized { AXUIElementSetAttributeValue(aw, kAXMinimizedAttribute as CFString, kCFBooleanFalse) }
        AXUIElementSetAttributeValue(aw, kAXMainAttribute as CFString, kCFBooleanTrue)
        AXUIElementPerformAction(aw, kAXRaiseAction as CFString)
    }
    AXUIElementSetAttributeValue(axApp, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
    NSRunningApplication(processIdentifier: w.pid)?.activate()
}

// MARK: - Recently used windows

/// The order you used windows in, most recent first, like Windows keeps for Alt+Tab.
/// The stacking order on screen isn't good enough: switching to an app brings all of its windows
/// forward, which would push the window you came from further down the list.
@MainActor
final class Recent {
    static let shared = Recent()
    private var order: [CGWindowID] = []

    func touch(_ id: CGWindowID) {
        order.removeAll { $0 == id }
        order.insert(id, at: 0)
        if order.count > 200 { order.removeLast(order.count - 200) }
    }

    /// Records the window that has the focus in an app (one quick Accessibility call).
    func touchFocused(of pid: pid_t) {
        guard pid != getpid() else { return }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.2)
        if let w = axAttr(app, kAXFocusedWindowAttribute), let id = windowID(w as! AXUIElement) { touch(id) }
    }

    func touchFrontmost() {
        if let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier { touchFocused(of: pid) }
    }

    /// Windows you have used come first, most recent first; the rest follow in stacking order.
    func sorted(_ wins: [Win]) -> [Win] {
        let rank = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        return wins.enumerated().sorted { a, b in
            let ra = rank[a.element.id] ?? Int.max, rb = rank[b.element.id] ?? Int.max
            return ra != rb ? ra < rb : a.offset < b.offset
        }.map(\.element)
    }

    /// Notes the focused window each time you switch apps, however you switch (click, Dock, etc.).
    func startWatching() {
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification,
                                                          object: nil, queue: .main) { n in
            guard let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            let pid = app.processIdentifier
            MainActor.assumeIsolated { Recent.shared.touchFocused(of: pid) }
        }
        touchFrontmost()
    }
}

// MARK: - Window previews

@MainActor
final class Previews {
    static let shared = Previews()
    private(set) var cache: [CGWindowID: CGImage] = [:]   // last preview of each window
    private var logged = Set<String>()
    func logOnce(_ s: String) { if logged.insert(s).inserted { log(s) } }

    /// Takes small screenshots of the given windows and calls `onImage` as each one arrives.
    func capture(_ wins: [Win], onImage: @escaping @MainActor (CGWindowID, CGImage) -> Void) {
        // macOS can't draw minimised windows, so those keep their last preview.
        let targets = wins.filter { !$0.minimized }
        guard !targets.isEmpty else { return }
        // No permission pre-check here: macOS caches that answer for the life of the process,
        // so a permission granted after launch would never be noticed. Just try.
        Task { @MainActor in
            let content: SCShareableContent
            do { content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true) }
            catch { self.logOnce("Preview capture unavailable: \(error.localizedDescription)"); return }
            let byID = Dictionary(content.windows.map { ($0.windowID, $0) }, uniquingKeysWith: { a, _ in a })
            let scale = NSScreen.main?.backingScaleFactor ?? 2
            for w in targets {
                guard let scw = byID[w.id] else { continue }
                Task { @MainActor in
                    let cfg = SCStreamConfiguration()
                    // Only grab as many pixels as a tile shows.
                    let k = min(1, 260 * scale / max(w.frame.width, w.frame.height))
                    cfg.width = max(1, Int(w.frame.width * k))
                    cfg.height = max(1, Int(w.frame.height * k))
                    cfg.showsCursor = false
                    cfg.ignoreShadowsSingleWindow = true
                    let filter = SCContentFilter(desktopIndependentWindow: scw)
                    let img: CGImage
                    do { img = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg) }
                    catch { self.logOnce("Capture failed for \(w.appName): \(error.localizedDescription)"); return }
                    self.cache[w.id] = img
                    onImage(w.id, img)
                }
            }
        }
    }

    /// Forget previews of windows that have been closed. Minimised windows are kept,
    /// since their last preview is the only one we'll get until they're restored.
    func pruneSoon() {
        DispatchQueue.main.async { [self] in
            let all = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? []
            let live = Set(all.compactMap { $0[kCGWindowNumber as String] as? CGWindowID })
            cache = cache.filter { live.contains($0.key) }
        }
    }
}

// MARK: - Tiles

/// One entry in the switcher or Snap Assist: a preview with an icon and title underneath.
/// A snap group shows each of its windows in its place, like a small copy of the layout.
final class Tile: NSView {
    let index: Int
    let iconView = NSImageView()
    let label = NSTextField(labelWithString: "")
    var onHover: ((Int) -> Void)?
    var onClick: ((Int) -> Void)?
    private var parts: [CGWindowID: (layer: CALayer, rect: CGRect, icon: NSImage?)] = [:]

    init(frame: CGRect, index: Int, title: String, members: [Win], images: [CGWindowID: CGImage]) {
        self.index = index
        let pad: CGFloat = 8, labelH: CGFloat = 22
        let thumbRect = CGRect(x: pad, y: pad + labelH + 4, width: frame.width - pad * 2,
                               height: frame.height - pad * 2 - labelH - 4)
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 10

        // Fit the windows' combined outline into the preview area, keeping their positions.
        let box = members.dropFirst().reduce(members[0].frame) { $0.union($1.frame) }
        let k = min(thumbRect.width / max(box.width, 1), thumbRect.height / max(box.height, 1))
        let ox = thumbRect.midX - box.width * k / 2, oy = thumbRect.midY - box.height * k / 2
        for m in members {
            var r = CGRect(x: ox + (m.frame.minX - box.minX) * k, y: oy + (box.maxY - m.frame.maxY) * k,
                           width: m.frame.width * k, height: m.frame.height * k)
            if members.count > 1 { r = r.insetBy(dx: 1.5, dy: 1.5) }
            let l = CALayer()
            l.contentsGravity = .resizeAspect
            l.minificationFilter = .trilinear
            layer?.addSublayer(l)
            parts[m.id] = (l, r, m.icon)
            setImage(images[m.id], for: m.id)
        }

        iconView.frame = CGRect(x: pad, y: pad, width: labelH, height: labelH)
        iconView.image = members[0].icon
        iconView.imageScaling = .scaleProportionallyUpOrDown
        addSubview(iconView)

        label.frame = CGRect(x: pad + labelH + 6, y: pad + 2, width: frame.width - pad * 2 - labelH - 6, height: 18)
        label.stringValue = title
        label.textColor = .white
        label.font = .systemFont(ofSize: 12, weight: .medium)
        label.lineBreakMode = .byTruncatingTail
        addSubview(label)

        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }
    required init?(coder: NSCoder) { fatalError() }

    func setImage(_ img: CGImage?, for id: CGWindowID) {
        guard let p = parts[id] else { return }
        if let img {
            p.layer.contents = img
            p.layer.frame = p.rect
        } else if let icon = p.icon {
            // No preview yet (or no Screen Recording permission): show a big app icon instead.
            let s = min(p.rect.width, p.rect.height, 96) * 0.6
            p.layer.frame = CGRect(x: p.rect.midX - s / 2, y: p.rect.midY - s / 2, width: s, height: s)
            p.layer.contents = icon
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

/// Lays `count` tiles out in rows, shrinking them until they fit in `maxW` x `maxH`.
func grid(count: Int, maxW: CGFloat, maxH: CGFloat, gap: CGFloat, startW: CGFloat = 250)
    -> (w: CGFloat, h: CGFloat, cols: Int, rows: Int) {
    var w = startW, cols = 1, rows = 1
    while true {
        let h = w * 0.62 + 38
        cols = max(1, min(count, Int((maxW + gap) / (w + gap))))
        rows = Int(ceil(Double(count) / Double(cols)))
        if CGFloat(rows) * (h + gap) - gap <= maxH || w < 110 { return (w, h, cols, rows) }
        w *= 0.9
    }
}

/// Builds the tiles for a grid inside `container`, centring a short last row like Windows does.
@MainActor func placeTiles(count: Int, in container: NSView, size: CGSize, pad: CGFloat, gap: CGFloat,
                           layout g: (w: CGFloat, h: CGFloat, cols: Int, rows: Int),
                           make: (Int, CGRect) -> Tile) -> [Tile] {
    let usedW = CGFloat(g.cols) * (g.w + gap) - gap
    let usedH = CGFloat(g.rows) * (g.h + gap) - gap
    let left = (size.width - usedW) / 2, top = size.height - (size.height - usedH) / 2
    return (0..<count).map { i in
        let r = i / g.cols, c = i % g.cols
        let inRow = (r == g.rows - 1) ? count - r * g.cols : g.cols
        let rowOffset = CGFloat(g.cols - inRow) * (g.w + gap) / 2
        let x = left + rowOffset + CGFloat(c) * (g.w + gap)
        let y = top - CGFloat(r + 1) * g.h - CGFloat(r) * gap
        let t = make(i, CGRect(x: x, y: y, width: g.w, height: g.h))
        container.addSubview(t)
        return t
    }
}

@MainActor func makeOverlayPanel(level: NSWindow.Level) -> NSPanel {
    let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
    p.level = level
    p.isOpaque = false
    p.backgroundColor = .clear
    p.hasShadow = true
    p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
    p.hidesOnDeactivate = false
    p.isReleasedWhenClosed = false
    return p
}

@MainActor func darkBackground(_ size: CGSize, radius: CGFloat) -> NSVisualEffectView {
    let bg = NSVisualEffectView(frame: CGRect(origin: .zero, size: size))
    bg.material = .hudWindow
    bg.blendingMode = .behindWindow
    bg.state = .active
    bg.appearance = NSAppearance(named: .darkAqua)
    bg.wantsLayer = true
    bg.layer?.cornerRadius = radius
    bg.layer?.masksToBounds = true
    return bg
}

// MARK: - Snap groups

/// Windows snapped together into one layout. Each window's snapped frame is kept, and the group
/// only counts while its windows are still in those places (move or resize one and it leaves).
struct SnapGroup { var members: [CGWindowID: CGRect] }

@MainActor
final class Groups {
    static let shared = Groups()
    private var groups: [SnapGroup] = []

    func add(_ members: [CGWindowID: CGRect]) {
        // A window can be in only one group: take the new members out of older groups.
        groups = groups.map { g in
            var g = g
            for id in members.keys { g.members[id] = nil }
            return g
        }.filter { $0.members.count >= 2 }
        if members.count >= 2 { groups.append(SnapGroup(members: members)) }
    }

    /// The groups that are still intact, given the windows on screen now. Drops broken ones.
    func current(onScreen: [CGWindowID: Win]) -> [SnapGroup] {
        func same(_ a: CGRect, _ b: CGRect) -> Bool {
            abs(a.minX - b.minX) <= 10 && abs(a.minY - b.minY) <= 10 &&
            abs(a.width - b.width) <= 10 && abs(a.height - b.height) <= 10
        }
        groups = groups.compactMap { g in
            var g = g
            g.members = g.members.filter { id, f in onScreen[id].map { same($0.frame, f) } ?? false }
            return g.members.count >= 2 ? g : nil
        }
        return groups
    }

    var count: Int { groups.count }
}

// MARK: - Cmd+Tab switcher

/// One entry in the switcher: a single window, or a snap group (front-most window first).
struct Item {
    let members: [Win]
    var title: String {
        if members.count == 1 { return members[0].title }
        var seen = Set<String>()
        return members.map(\.appName).filter { seen.insert($0).inserted }.joined(separator: " + ")
    }
}

@MainActor
final class Switcher {
    static let shared = Switcher()

    private(set) var active = false
    private var items: [Item] = []
    private var tileOf: [CGWindowID: Int] = [:]   // which item each window is in
    private var sel = 0
    private var tiles: [Tile] = []
    private var columns = 1
    private var session = 0
    private var panel: NSPanel?
    private var overlayDue = false
    // The mouse only picks a window once it has actually moved since Cmd+Tab was pressed,
    // so a cursor that just happens to be sitting where the switcher pops up does nothing.
    private var mouseAtOpen = NSPoint.zero
    private var mouseLive = false

    /// Debug: write what the switcher would show to the log (`kill -USR1 <pid>`).
    func dumpWindows() {
        Recent.shared.touchFrontmost()
        let onScreen = Recent.shared.sorted(currentWindows())
        let groups = Groups.shared.current(onScreen: Dictionary(onScreen.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }))
        let apps = otherApps()
        Task.detached {
            let mins = minimizedWindows(of: apps)
            await MainActor.run {
                log("On screen (\(onScreen.count)): " + onScreen.map { "\($0.appName) – \($0.title)" }.joined(separator: " | "))
                log("Minimised (\(mins.count)): " + mins.map { "\($0.appName) – \($0.title)" }.joined(separator: " | "))
                log("Snap groups (\(groups.count)): " + groups.map { g in
                    onScreen.filter { g.members[$0.id] != nil }.map(\.appName).joined(separator: " + ")
                }.joined(separator: " | "))
            }
        }
    }

    private func otherApps() -> [AppInfo] {
        let me = getpid()
        return NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.processIdentifier != me }
            .map { AppInfo(pid: $0.processIdentifier, name: $0.localizedName ?? "", icon: $0.icon) }
    }

    /// Windows front to back, with each intact snap group folded into one item where its
    /// front-most window is.
    private func buildItems(_ wins: [Win]) -> [Item] {
        let byID = Dictionary(wins.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let groups = Groups.shared.current(onScreen: byID)
        var groupOf: [CGWindowID: Int] = [:]
        for (gi, g) in groups.enumerated() { for id in g.members.keys { groupOf[id] = gi } }
        var done = Set<Int>(), out: [Item] = []
        for w in wins {
            if let gi = groupOf[w.id] {
                if done.insert(gi).inserted { out.append(Item(members: wins.filter { groups[gi].members[$0.id] != nil })) }
            } else {
                out.append(Item(members: [w]))
            }
        }
        return out
    }

    private func reindex() {
        tileOf = [:]
        for (i, it) in items.enumerated() { for m in it.members { tileOf[m.id] = i } }
    }

    func start(backwards: Bool) {
        // The window you're on now is the most recent one (this also catches a switch between
        // two windows of the same app, which doesn't count as an app switch).
        Recent.shared.touchFrontmost()
        let wins = Recent.shared.sorted(currentWindows())
        items = buildItems(wins)
        reindex()
        active = true
        overlayDue = false
        mouseAtOpen = NSEvent.mouseLocation
        mouseLive = false
        session += 1
        sel = items.count <= 1 ? 0 : (backwards ? items.count - 1 : 1)
        let s = session
        Previews.shared.capture(wins) { [self] id, img in
            if session == s, let i = tileOf[id], tiles.indices.contains(i) { tiles[i].setImage(img, for: id) }
        }
        // Minimised windows are found in the background and added to the end of the list.
        let apps = otherApps()
        Task.detached {
            let mins = minimizedWindows(of: apps)
            await MainActor.run { Switcher.shared.addMinimized(mins, session: s) }
        }
        // Like Windows: a quick Cmd+Tab tap just flips to the previous window, no overlay flash.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.13) { [self] in
            if active && session == s { overlayDue = true; if !items.isEmpty { show() } }
        }
    }

    private func addMinimized(_ mins: [Win], session s: Int) {
        guard active, session == s else { return }
        let new = mins.filter { tileOf[$0.id] == nil }
        guard !new.isEmpty else { return }
        items += new.map { Item(members: [$0]) }
        reindex()
        if overlayDue { show() }   // redraw with the extra windows (keeps the current selection)
    }

    func move(_ delta: Int) {
        guard active, !items.isEmpty else { return }
        select((sel + delta + items.count) % items.count)
    }

    func moveRow(_ dir: Int) {
        guard active, !items.isEmpty else { return }
        let n = sel + dir * columns
        if n >= 0 && n < items.count { select(n) }
    }

    func commit() {
        guard active else { return }
        let target = items.indices.contains(sel) ? items[sel] : nil
        close()
        guard let target else { return }
        // A snap group comes back as a whole: raise the windows at the back first, so the one
        // used last ends up in front with the focus.
        for (k, w) in target.members.reversed().enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(k) * 0.08) {
                focus(w)
                Recent.shared.touch(w.id)
            }
        }
    }

    func cancel() { close() }

    private func hover(_ i: Int) {
        if !mouseLive {
            let p = NSEvent.mouseLocation
            guard hypot(p.x - mouseAtOpen.x, p.y - mouseAtOpen.y) > 4 else { return }
            mouseLive = true
        }
        select(i)
    }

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
        items = []
        tileOf = [:]
        Previews.shared.pruneSoon()
    }

    private func show() {
        let vis = screenUnderMouse().visibleFrame
        let pad: CGFloat = 18, gap: CGFloat = 10
        let g = grid(count: items.count, maxW: vis.width * 0.9 - pad * 2, maxH: vis.height * 0.85 - pad * 2, gap: gap)
        columns = g.cols
        let size = CGSize(width: CGFloat(g.cols) * (g.w + gap) - gap + pad * 2,
                          height: CGFloat(g.rows) * (g.h + gap) - gap + pad * 2)
        let p = panel ?? makeOverlayPanel(level: .popUpMenu)
        panel = p
        let bg = darkBackground(size, radius: 16)
        let images = Previews.shared.cache
        tiles = placeTiles(count: items.count, in: bg, size: size, pad: pad, gap: gap, layout: g) { i, r in
            let t = Tile(frame: r, index: i, title: items[i].title, members: items[i].members, images: images)
            t.onHover = { [weak self] i in self?.hover(i) }
            t.onClick = { [weak self] i in self?.select(i); self?.commit() }
            return t
        }
        tiles[sel].selected = true
        p.contentView = bg
        p.setFrame(CGRect(x: vis.midX - size.width / 2, y: vis.midY - size.height / 2,
                          width: size.width, height: size.height), display: true)
        p.orderFrontRegardless()
    }
}

// MARK: - Snap layouts

/// The layouts in the bar, as zones on a 0–1 grid (x from the left, y from the top).
let snapLayouts: [[CGRect]] = [
    [CGRect(x: 0, y: 0, width: 0.5, height: 1), CGRect(x: 0.5, y: 0, width: 0.5, height: 1)],
    [CGRect(x: 0, y: 0, width: 2.0 / 3, height: 1), CGRect(x: 2.0 / 3, y: 0, width: 1.0 / 3, height: 1)],
    [CGRect(x: 0, y: 0, width: 1.0 / 3, height: 1), CGRect(x: 1.0 / 3, y: 0, width: 1.0 / 3, height: 1),
     CGRect(x: 2.0 / 3, y: 0, width: 1.0 / 3, height: 1)],
    [CGRect(x: 0, y: 0, width: 0.5, height: 1), CGRect(x: 0.5, y: 0, width: 0.5, height: 0.5),
     CGRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5)],
    [CGRect(x: 0, y: 0, width: 0.5, height: 0.5), CGRect(x: 0.5, y: 0, width: 0.5, height: 0.5),
     CGRect(x: 0, y: 0.5, width: 0.5, height: 0.5), CGRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5)],
]

/// Where a zone is on a screen, in top-left coordinates (the usable area, not under the
/// menu bar or Dock).
@MainActor func zoneFrame(layout l: Int, zone z: Int, on screen: NSScreen) -> CGRect {
    let vis = flip(screen.visibleFrame), u = snapLayouts[l][z]
    return CGRect(x: vis.minX + u.minX * vis.width, y: vis.minY + u.minY * vis.height,
                  width: u.width * vis.width, height: u.height * vis.height).integral
}

struct ZoneRef: Equatable { let layout: Int; let zone: Int }

/// The bar of small layout pictures that drops down from the top of the screen.
final class LayoutBarView: NSView {
    static let cell = CGSize(width: 92, height: 58), gap: CGFloat = 12, pad: CGFloat = 12
    static var size: CGSize {
        let n = CGFloat(snapLayouts.count)
        return CGSize(width: pad * 2 + n * cell.width + (n - 1) * gap, height: pad * 2 + cell.height)
    }

    var hover: ZoneRef? { didSet { if hover != oldValue { needsDisplay = true } } }

    func zoneRect(_ l: Int, _ z: Int) -> CGRect {
        let c = CGRect(x: Self.pad + CGFloat(l) * (Self.cell.width + Self.gap), y: Self.pad,
                       width: Self.cell.width, height: Self.cell.height)
        let u = snapLayouts[l][z]
        return CGRect(x: c.minX + u.minX * c.width, y: c.maxY - u.maxY * c.height,
                      width: u.width * c.width, height: u.height * c.height).insetBy(dx: 2, dy: 2)
    }

    func hit(_ p: CGPoint) -> ZoneRef? {
        for l in snapLayouts.indices {
            for z in snapLayouts[l].indices where zoneRect(l, z).insetBy(dx: -2, dy: -2).contains(p) {
                return ZoneRef(layout: l, zone: z)
            }
        }
        return nil
    }

    override func draw(_ dirtyRect: NSRect) {
        for l in snapLayouts.indices {
            for z in snapLayouts[l].indices {
                let on = hover == ZoneRef(layout: l, zone: z)
                (on ? NSColor.controlAccentColor : NSColor.white.withAlphaComponent(0.28)).setFill()
                NSBezierPath(roundedRect: zoneRect(l, z), xRadius: 4, yRadius: 4).fill()
            }
        }
    }
}

/// Watches window drags. Only a few Accessibility calls are made per drag, to find out whether
/// a window (not text, not a file) is being moved; after that it's just maths on the mouse position.
@MainActor
final class Snapper {
    static let shared = Snapper()
    private enum Drag { case idle, pending, checking, moving, ignore }
    private var state = Drag.idle
    private var dragEl: AXUIElement?
    private var startMouse = NSPoint.zero
    private var startFrame = CGRect.zero
    private var bar: NSPanel?
    private let barView = LayoutBarView(frame: CGRect(origin: .zero, size: LayoutBarView.size))
    private var barScreen: NSScreen?
    private var preview: NSPanel?
    private var monitors: [Any] = []

    func install() {
        guard monitors.isEmpty else { return }
        let add = { (mask: NSEvent.EventTypeMask, f: @escaping @MainActor () -> Void) in
            if let m = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { _ in MainActor.assumeIsolated { f() } }) {
                self.monitors.append(m)
            }
        }
        add(.leftMouseDown) { Snapper.shared.mouseDown() }
        add(.leftMouseDragged) { Snapper.shared.dragged() }
        add(.leftMouseUp) { Snapper.shared.mouseUp() }
    }

    private func mouseDown() {
        // A click anywhere else closes Snap Assist (clicks on its own panel don't reach here).
        SnapAssist.shared.cancel()
        state = .pending
        dragEl = nil
    }

    private func dragged() {
        let m = NSEvent.mouseLocation
        switch state {
        case .idle, .ignore:
            return
        case .pending:
            guard let (el, pid) = windowUnder(flip(m)), pid != getpid(), let f = axFrame(el) else { state = .ignore; return }
            dragEl = el
            startFrame = f
            startMouse = m
            state = .checking
        case .checking:
            let dist = hypot(m.x - startMouse.x, m.y - startMouse.y)
            guard dist > 6, let el = dragEl, let f = axFrame(el) else { return }
            if f.size == startFrame.size && f.origin != startFrame.origin {
                state = .moving   // the window follows the mouse: it's a window drag
                track(m)
            } else if dist > 40 {
                state = .ignore   // the mouse moved but the window didn't: text selection etc.
            }
        case .moving:
            track(m)
        }
    }

    private func track(_ m: NSPoint) {
        let screen = NSScreen.screens.first { NSMouseInRect(m, $0.frame, false) } ?? NSScreen.main!
        let vis = screen.visibleFrame
        if let bar, bar.isVisible {
            if screen != barScreen || m.y < bar.frame.minY - 90 || abs(m.x - bar.frame.midX) > bar.frame.width / 2 + 160 {
                hideBar()
                return
            }
            let h = barView.hit(CGPoint(x: m.x - bar.frame.minX, y: m.y - bar.frame.minY))
            if h != barView.hover {
                barView.hover = h
                showPreview(h, on: screen)
            }
        } else if m.y >= vis.maxY - 40 && abs(m.x - vis.midX) < max(vis.width * 0.2, LayoutBarView.size.width / 2 + 40) {
            showBar(on: screen)
        }
    }

    private func mouseUp() {
        defer { state = .idle; dragEl = nil }
        guard state == .moving else { return }
        let target = barView.hover, screen = barScreen, el = dragEl
        hideBar()
        guard let target, let screen, let el else { return }
        // Let macOS finish the drag before moving the window into its zone.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
            let f = zoneFrame(layout: target.layout, zone: target.zone, on: screen)
            setAXFrame(el, f)
            guard let id = windowID(el) else { return }
            SnapAssist.shared.begin(layout: target.layout, zone: target.zone, screen: screen,
                                    window: id, frame: axFrame(el) ?? f)
        }
    }

    private func showBar(on screen: NSScreen) {
        let b = bar ?? {
            let p = makeOverlayPanel(level: .popUpMenu)
            p.ignoresMouseEvents = true
            let bg = darkBackground(LayoutBarView.size, radius: 14)
            bg.addSubview(barView)
            p.contentView = bg
            return p
        }()
        bar = b
        barScreen = screen
        barView.hover = nil
        let vis = screen.visibleFrame, s = LayoutBarView.size
        b.setFrame(CGRect(x: vis.midX - s.width / 2, y: vis.maxY - s.height - 6, width: s.width, height: s.height), display: true)
        b.orderFrontRegardless()
    }

    private func hideBar() {
        bar?.orderOut(nil)
        barView.hover = nil
        preview?.orderOut(nil)
    }

    /// The see-through outline of where the window will go.
    private func showPreview(_ z: ZoneRef?, on screen: NSScreen) {
        guard let z else { preview?.orderOut(nil); return }
        let p = preview ?? {
            let p = makeOverlayPanel(level: .floating)
            p.ignoresMouseEvents = true
            p.hasShadow = false
            let v = NSView()
            v.wantsLayer = true
            v.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.22).cgColor
            v.layer?.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.8).cgColor
            v.layer?.borderWidth = 2
            v.layer?.cornerRadius = 10
            p.contentView = v
            return p
        }()
        preview = p
        p.setFrame(flip(zoneFrame(layout: z.layout, zone: z.zone, on: screen)).insetBy(dx: 6, dy: 6), display: true)
        p.orderFrontRegardless()
    }
}

/// After a window snaps into a zone, shows the other windows in the next empty zone so you can
/// pick one to go there, zone by zone. Esc or a click elsewhere stops it.
@MainActor
final class SnapAssist {
    static let shared = SnapAssist()
    private(set) var active = false
    private var layout = 0, zone = 0
    private var screen: NSScreen?
    private var filled: [Int: (id: CGWindowID, frame: CGRect)] = [:]
    private var candidates: [Win] = []
    private var tiles: [Tile] = []
    private var panel: NSPanel?
    private var session = 0

    func begin(layout l: Int, zone z: Int, screen s: NSScreen, window id: CGWindowID, frame: CGRect) {
        hide()
        layout = l
        screen = s
        filled = [z: (id, frame)]
        active = true
        nextZone()
    }

    func cancel() {
        guard active else { return }
        finish()
    }

    private func nextZone() {
        guard let screen, let z = snapLayouts[layout].indices.first(where: { filled[$0] == nil }) else { finish(); return }
        let used = Set(filled.values.map(\.id))
        candidates = currentWindows().filter { !used.contains($0.id) }
        guard !candidates.isEmpty else { finish(); return }
        zone = z
        show(in: flip(zoneFrame(layout: layout, zone: z, on: screen)).insetBy(dx: 8, dy: 8))
    }

    private func pick(_ i: Int) {
        guard active, candidates.indices.contains(i), let screen else { return }
        let w = candidates[i]
        guard let el = axWindow(pid: w.pid, id: w.id) else { return }
        let f = zoneFrame(layout: layout, zone: zone, on: screen)
        setAXFrame(el, f)
        focus(w)
        filled[zone] = (w.id, axFrame(el) ?? f)
        nextZone()
    }

    private func finish() {
        hide()
        active = false
        if filled.count >= 2 {
            Groups.shared.add(Dictionary(filled.values.map { ($0.id, $0.frame) }, uniquingKeysWith: { a, _ in a }))
        }
        filled = [:]
    }

    private func hide() {
        session += 1
        panel?.orderOut(nil)
        panel?.contentView = nil
        tiles = []
    }

    private func show(in rect: CGRect) {
        session += 1
        let s = session
        let pad: CGFloat = 16, gap: CGFloat = 10
        let g = grid(count: candidates.count, maxW: rect.width - pad * 2, maxH: rect.height - pad * 2, gap: gap, startW: 220)
        let p = panel ?? makeOverlayPanel(level: .floating)
        panel = p
        let bg = darkBackground(rect.size, radius: 12)
        let images = Previews.shared.cache
        tiles = placeTiles(count: candidates.count, in: bg, size: rect.size, pad: pad, gap: gap, layout: g) { i, r in
            let t = Tile(frame: r, index: i, title: candidates[i].title, members: [candidates[i]], images: images)
            t.onHover = { [weak self] i in self?.highlight(i) }
            t.onClick = { [weak self] i in self?.pick(i) }
            return t
        }
        p.contentView = bg
        p.setFrame(rect, display: true)
        p.orderFrontRegardless()
        let index = Dictionary(candidates.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        Previews.shared.capture(candidates) { [self] id, img in
            if session == s, let i = index[id], tiles.indices.contains(i) { tiles[i].setImage(img, for: id) }
        }
    }

    private func highlight(_ i: Int) {
        for (k, t) in tiles.enumerated() { t.selected = (k == i) }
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
        if key == kEsc && SnapAssist.shared.active { SnapAssist.shared.cancel(); return true }
        let cmdOnly = flags.contains(.maskCommand) && !flags.contains(.maskControl) && !flags.contains(.maskAlternate)
        if key == kTab && cmdOnly {
            SnapAssist.shared.cancel()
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
    Snapper.shared.install()
    Recent.shared.startWatching()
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

// Ask for permissions on first run. Accessibility is required; Screen Recording is for previews.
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
