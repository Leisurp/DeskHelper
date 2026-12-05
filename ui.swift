// The menu bar icon and its settings panel.
//
// Click the icon to open the panel: a dark dashboard of cards (the parts are in theme.swift).
// The "Classic look" switch at the bottom changes to the standard macOS forms (classicui.swift).
// Tabs at the top: Keyboard, Mouse, Headset and Display. The Display tab has its own pages:
// one display, all displays, virtual displays, FPS overlay.
// Settings are plain static values (settings.swift), so every change calls UIModel.bump()
// and the panel draws itself again with the new values. The panel only refreshes while it is open.

import AppKit
import SwiftUI

// MARK: - Helpers

func appName(_ bundleID: String) -> String {
    guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return bundleID }
    return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
}

func openPrivacySettings(_ pane: String) {
    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!)
}

/// The menu bar icon: a mouse, a keyboard, a headset and a display side by side.
/// It is a template image, so macOS colours it for light and dark menu bars.
func statusIcon() -> NSImage {
    let config = NSImage.SymbolConfiguration(pointSize: 12.5, weight: .medium)
    let parts = ["computermouse", "keyboard", "headphones", "display"].compactMap {
        NSImage(systemSymbolName: $0, accessibilityDescription: nil)?.withSymbolConfiguration(config)
    }
    let gap: CGFloat = 3, height: CGFloat = 18
    let width = ceil(parts.reduce(0) { $0 + $1.size.width } + gap * CGFloat(max(parts.count - 1, 0)))
    let icon = NSImage(size: NSSize(width: width, height: height), flipped: false) { _ in
        var x: CGFloat = 0
        for p in parts {
            p.draw(in: NSRect(x: x, y: ((height - p.size.height) / 2).rounded(), width: p.size.width, height: p.size.height))
            x += p.size.width + gap
        }
        return true
    }
    icon.isTemplate = true
    icon.accessibilityDescription = "DeskHelper"
    return icon
}

enum Tab: String, CaseIterable, Identifiable {
    case keyboard, mouse, headset, display
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var symbol: String {
        switch self {
        case .keyboard: return "keyboard"
        case .mouse: return "computermouse"
        case .headset: return "headphones"
        case .display: return "display"
        }
    }
}

enum DisplayPage: String, CaseIterable, Identifiable {
    case one, all, virtual, fps
    var id: String { rawValue }
    var title: String {
        switch self {
        case .one: return "Display"
        case .all: return "All displays"
        case .virtual: return "Virtual"
        case .fps: return "FPS overlay"
        }
    }
}

@MainActor
final class UIModel: ObservableObject {
    static let shared = UIModel()
    let started = Date()
    @Published var version = 0
    @Published var tab = Tab(rawValue: UserDefaults.standard.string(forKey: "panelTab") ?? "") ?? .keyboard {
        didSet { UserDefaults.standard.set(tab.rawValue, forKey: "panelTab") }
    }
    @Published var page = DisplayPage.one
    @Published var selected: CGDirectDisplayID = CGMainDisplayID()
    func bump() { version &+= 1 }

    /// Every on/off setting, to count how many are on.
    var switches: [Bool] {
        [Settings.cmdTab, Settings.showMinimised, Settings.snapGroups, Settings.snapLayouts, Settings.snapAssist,
         Settings.headsetSwitch, Settings.reverseVertical, Settings.reverseHorizontal, Settings.smoothVertical,
         Settings.smoothHorizontal, Settings.holdFast, Settings.holdSideways, Settings.holdNoSmooth, Settings.simulateTrackpad,
         Settings.brightnessKeys, Settings.volumeKeys, Settings.showOSD, Settings.fpsHotkey,
         Settings.syncBrightness, Settings.keepAwake, Settings.fpsOverlay]
    }

    var uptime: String {
        let m = Int(Date().timeIntervalSince(started) / 60)
        let d = m / 1440, h = (m % 1440) / 60
        if d > 0 { return "up \(d) day\(d == 1 ? "" : "s"), \(h) hr\(h == 1 ? "" : "s")" }
        if h > 0 { return "up \(h) hr\(h == 1 ? "" : "s")" }
        return "up \(m) min"
    }

    var macOS: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "macOS \(v.majorVersion).\(v.minorVersion)" + (v.patchVersion > 0 ? ".\(v.patchVersion)" : "")
    }

    var appVersion: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev" }
}

/// A binding to a plain setting that redraws the panel after a change.
@MainActor func bind<T>(_ get: @escaping () -> T, _ set: @escaping (T) -> Void) -> Binding<T> {
    Binding(get: get, set: { set($0); UIModel.shared.bump() })
}

/// Runs a change and redraws the panel.
@MainActor func change(_ f: () -> Void) { f(); UIModel.shared.bump() }

/// "Both", "Vertical", "Horizontal" or "Off" for a pair of vertical / horizontal settings.
private func axes(_ v: Bool, _ h: Bool) -> String { v && h ? "Both" : v ? "Vertical" : h ? "Horizontal" : "Off" }

func displayLabel(_ d: DisplayInfo) -> String {
    var s = d.name
    if d.main { s += " (main)" }
    if d.mirrorOf != nil { s += " (mirror)" }
    return s
}

/// Two cards side by side with the same height.
func cardRow<A: View, B: View>(@ViewBuilder _ a: () -> A, @ViewBuilder _ b: () -> B) -> some View {
    HStack(alignment: .top, spacing: 10) { a(); b() }.fixedSize(horizontal: false, vertical: true)
}

/// A pill that runs an action once.
struct ActionPill: View {
    let title: String
    var icon: String? = nil
    var tint: Color = .white
    var prominent = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            if let icon { Label(title, systemImage: icon) } else { Text(title) }
        }
        .buttonStyle(PillStyle(selected: prominent, tint: tint))
    }
}

/// A grid of pills, two or three to a row.
struct PillGrid<Content: View>: View {
    var columns = 2
    @ViewBuilder var content: Content
    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: columns), spacing: 6) { content }
    }
}

// MARK: - Status item and panel

/// A borderless panel that can take key presses without making DeskHelper the active app.
final class DashboardPanel: NSPanel {
    var onEscape: () -> Void = {}
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onEscape() }
}

@MainActor
final class MenuController: NSObject {
    static let width: CGFloat = 420
    /// The one controller, so the "Classic look" switch in either panel can change the look.
    private(set) static weak var shared: MenuController?
    let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private var panel: DashboardPanel?
    private lazy var popover: NSPopover = {
        let p = NSPopover()
        p.behavior = .transient
        p.animates = false
        p.contentViewController = NSHostingController(rootView: ClassicRootView())
        p.contentSize = NSSize(width: 440, height: 640)
        return p
    }()
    private var contentHeight: CGFloat = 640
    private var clickMonitor: Any?
    private var refreshTimer: Timer?

    override init() {
        super.init()
        Self.shared = self
        statusItem.button?.image = statusIcon()
        statusItem.button?.toolTip = "DeskHelper"
        statusItem.button?.target = self
        statusItem.button?.action = #selector(toggle)
        statusItem.autosaveName = "DeskHelper"
        statusItem.behavior = [] // cannot be dragged off the menu bar by accident

        Displays.shared.onChange.append { UIModel.shared.bump() }

        // Track the frontmost app for "No smoothing in this app".
        let ws = NSWorkspace.shared
        frontAppID = ws.frontmostApplication?.bundleIdentifier
        updateFrontApp()
        ws.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { n in
            let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            guard let id = app?.bundleIdentifier, id != Bundle.main.bundleIdentifier else { return }
            MainActor.assumeIsolated {
                frontAppID = id
                updateFrontApp()
            }
        }
    }

    private func makePanel() -> DashboardPanel {
        let p = DashboardPanel(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: contentHeight),
                               styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        p.level = .popUpMenu
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.isReleasedWhenClosed = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        p.appearance = NSAppearance(named: .darkAqua)
        p.onEscape = { [weak self] in self?.close() }
        let host = NSHostingView(rootView: RootView { [weak self] h in
            guard let self, abs(h - self.contentHeight) > 0.5 else { return }
            self.contentHeight = h
            self.place()
        })
        host.sizingOptions = []
        p.contentView = host
        return p
    }

    /// Puts the panel just below the menu bar icon, as tall as its content or the screen allows.
    private func place() {
        guard let panel, let button = statusItem.button, let bw = button.window else { return }
        let anchor = bw.convertToScreen(button.convert(button.bounds, to: nil))
        let visible = (bw.screen ?? NSScreen.main)?.visibleFrame ?? .zero
        let height = min(contentHeight, visible.height - 16, 860)
        let x = min(max(anchor.midX - Self.width / 2, visible.minX + 8), visible.maxX - Self.width - 8)
        let top = min(anchor.minY, visible.maxY) - 6
        panel.setFrame(NSRect(x: x, y: top - height, width: Self.width, height: height), display: true)
    }

    @objc func toggle() {
        if panel?.isVisible == true || popover.isShown { close() } else { open() }
    }

    /// Switches between the dark dashboard and the classic look, and opens the new one.
    func setClassic(_ on: Bool) {
        guard on != Settings.classicPanel else { return }
        close()
        Settings.classicPanel = on
        DispatchQueue.main.async { self.open() } // after the old panel has gone
    }

    private func open() {
        let m = UIModel.shared
        if !Displays.shared.list.contains(where: { $0.id == m.selected }) { m.selected = CGMainDisplayID() }
        m.bump()
        if Settings.classicPanel {
            guard let b = statusItem.button else { return }
            popover.show(relativeTo: b.bounds, of: b, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
            return
        }
        if panel == nil { panel = makePanel() }
        place()
        panel?.makeKeyAndOrderFront(nil)
        statusItem.button?.highlight(true)

        // Close on a click anywhere outside DeskHelper.
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        }
        // Headset state, permissions and uptime can change while the panel is open.
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in
            MainActor.assumeIsolated { UIModel.shared.bump() }
        }
        refreshTimer?.tolerance = 0.5
    }

    private func close() {
        if popover.isShown { popover.performClose(nil) }
        panel?.orderOut(nil)
        statusItem.button?.highlight(false)
        if let m = clickMonitor { NSEvent.removeMonitor(m) }
        clickMonitor = nil
        refreshTimer?.invalidate()
        refreshTimer = nil
    }
}

private struct TopHeight: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

private struct BodyHeight: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

private func measure<K: PreferenceKey>(_ key: K.Type) -> some View where K.Value == CGFloat {
    GeometryReader { g in Color.clear.preference(key: key, value: g.size.height) }
}

struct RootView: View {
    @ObservedObject var m = UIModel.shared
    var onHeight: (CGFloat) -> Void = { _ in }
    @State private var top: CGFloat = 0
    @State private var content: CGFloat = 0

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 12) {
                Header()
                TabBar(tabs: Tab.allCases, selection: $m.tab, title: { $0.title }, icon: { $0.symbol })
            }
            .padding([.horizontal, .top], 12)
            .padding(.bottom, 10)
            .background(measure(TopHeight.self))

            ScrollView(.vertical) {
                VStack(spacing: 10) {
                    switch m.tab {
                    case .keyboard: KeyboardTab()
                    case .mouse: MouseTab()
                    case .headset: HeadsetTab()
                    case .display: DisplayTab()
                    }
                    Footer()
                }
                .padding([.horizontal, .bottom], 12)
                .background(measure(BodyHeight.self))
            }
            .scrollIndicators(.never)
        }
        .onPreferenceChange(TopHeight.self) { top = $0; onHeight(top + content) }
        .onPreferenceChange(BodyHeight.self) { content = $0; onHeight(top + content) }
        .frame(width: MenuController.width)
        .background(Theme.background)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Color.white.opacity(0.08), lineWidth: 1))
        .environment(\.colorScheme, .dark)
    }
}

// MARK: - Header and footer

struct Header: View {
    @ObservedObject var m = UIModel.shared
    var body: some View {
        let on = m.switches.filter { $0 }.count
        let (word, color, fix): (String, Color, String?) =
            !AXIsProcessTrusted() ? ("Needs access", Theme.orange, "Privacy_Accessibility")
            : Previews.shared.blocked ? ("No previews", Theme.yellow, "Privacy_ScreenCapture")
            : ("Ready", Theme.green, nil)
        let displays = Displays.shared.list.count
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "sun.max.fill").font(.system(size: 24, weight: .semibold)).foregroundStyle(color)
                    .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 4 }
                Text("\(on)").font(Theme.big(42)).foregroundStyle(Theme.text).contentTransition(.numericText())
                Text("of \(m.switches.count) on").font(Theme.unit).foregroundStyle(Theme.dim)
                Spacer(minLength: 0)
                if let fix {
                    Button { openPrivacySettings(fix) } label: {
                        HStack(spacing: 3) { Text(word); Image(systemName: "arrow.up.forward") }
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 18, weight: .semibold, design: .rounded)).foregroundStyle(color)
                    .help(fix == "Privacy_Accessibility" ? "Allow Accessibility to turn on DeskHelper"
                                                         : "Allow Screen Recording for previews, PiP and FPS")
                } else {
                    Text(word).font(.system(size: 18, weight: .semibold, design: .rounded)).foregroundStyle(Theme.text)
                }
            }
            HStack(spacing: 6) {
                Chip(text: "DeskHelper \(m.appVersion)")
                Chip(text: m.macOS)
                Chip(text: "\(displays) display\(displays == 1 ? "" : "s")")
                Chip(text: m.uptime)
            }
        }
        .padding(.horizontal, 2)
    }
}

struct Footer: View {
    @ObservedObject var m = UIModel.shared
    var body: some View {
        let ax = AXIsProcessTrusted(), rec = !Previews.shared.blocked
        Card {
            HStack(spacing: 14) {
                status("hand.raised", ax ? "Access" : "No access", ok: ax) { openPrivacySettings("Privacy_Accessibility") }
                    .help("Accessibility: catch Cmd+Tab, the brightness keys and mouse scrolling")
                status("rectangle.dashed.badge.record", rec ? "Screen" : "No screen", ok: rec) { openPrivacySettings("Privacy_ScreenCapture") }
                    .help("Screen Recording: window previews, picture in picture and the FPS overlay")
                Spacer(minLength: 0)
                status("doc.text", "Log", ok: true) {
                    NSWorkspace.shared.open(URL(fileURLWithPath: NSHomeDirectory() + "/Library/Logs/deskhelper.log"))
                }
            }
            .padding(.bottom, 6)
            HStack {
                StatTile(value: "\(Displays.shared.list.count)", label: "Displays")
                StatTile(value: "\(m.switches.filter { $0 }.count)", label: "Switched on")
                StatTile(value: "\(VirtualDisplays.shared.specs.filter { VirtualDisplays.shared.isOn($0) }.count)", label: "Virtual")
            }
            Divider().overlay(Theme.faint).padding(.vertical, 4)
            HStack {
                ToggleChip(text: "Classic look", isOn: Binding(get: { false }, set: { MenuController.shared?.setClassic($0) }), color: Theme.dim)
                    .help("Use the standard macOS look for this panel")
                Spacer()
                Button("Quit DeskHelper") { NSApp.terminate(nil) }
                    .buttonStyle(PillStyle(selected: false)).fixedSize()
                    .help("Stops DeskHelper until your next login. It starts again at login.")
            }
        }
    }

    private func status(_ icon: String, _ text: String, ok: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 15, weight: .medium))
                Text(text).font(.system(size: 14, weight: .semibold, design: .rounded))
            }
            .foregroundStyle(ok ? Theme.text : Theme.orange)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Keyboard

struct KeyboardTab: View {
    @ObservedObject var m = UIModel.shared
    var body: some View {
        cardRow { cmdTab } _: { shortcut }
        keys
    }

    private var cmdTab: some View {
        let options = [Settings.cmdTab, Settings.showMinimised, Settings.snapGroups].filter { $0 }.count
        return Card(tint: Theme.green) {
            CardHeader(icon: "rectangle.on.rectangle", title: "Cmd+Tab", color: Theme.green) {
                ToggleChip(text: Settings.cmdTab ? "On" : "Off", isOn: bind({ Settings.cmdTab }, { Settings.cmdTab = $0; applyCmdTabSetting() }))
            }
            BigValue(value: Settings.cmdTab ? "Previews" : "Off")
            DashBar(filled: Settings.cmdTab ? options * 10 / 3 : 0, total: 10, color: Theme.green)
            Text("Windows style switcher").font(Theme.small).foregroundStyle(Theme.dim)
            HStack(spacing: 6) {
                PillToggle(title: "Minimised", isOn: bind({ Settings.showMinimised }, { Settings.showMinimised = $0 }), tint: Theme.green)
                    .help("Show minimised windows")
                PillToggle(title: "Groups", isOn: bind({ Settings.snapGroups }, { Settings.snapGroups = $0 }), tint: Theme.green)
                    .help("Show snapped windows as one group")
            }
        }
    }

    private var shortcut: some View {
        Card(tint: Theme.cyan) {
            CardHeader(icon: "speedometer", title: "Shortcut", color: Theme.cyan) {
                ToggleChip(text: Settings.fpsHotkey ? "On" : "Off", isOn: bind({ Settings.fpsHotkey }, { Settings.fpsHotkey = $0 }), color: Theme.cyan)
            }
            BigValue(value: "⌃⌥⌘F")
            DashBar(filled: Settings.fpsHotkey ? 10 : 0, total: 10, color: Theme.cyan)
            Text("Shows or hides the FPS overlay").font(Theme.small).foregroundStyle(Theme.dim)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            ActionPill(title: Settings.fpsOverlay ? "Hide overlay" : "Show overlay", tint: Theme.cyan) {
                change { Settings.fpsOverlay.toggle(); FPSOverlay.shared.apply() }
            }
        }
    }

    private var keys: some View {
        let on = [Settings.brightnessKeys, Settings.volumeKeys, Settings.showOSD].filter { $0 }.count
        return Card(tint: Theme.yellow) {
            CardHeader(icon: "sun.max", title: "Brightness and volume keys", color: Theme.yellow) { Chip(text: "Hold ⇧⌥ for small steps") }
            BigValue(value: "\(on)", unit: "of 3 on")
            DashBar(filled: on * 10 / 3, total: 10, color: Theme.yellow)
            PillGrid {
                PillToggle(title: "Brightness keys", isOn: bind({ Settings.brightnessKeys }, { Settings.brightnessKeys = $0 }), tint: Theme.yellow)
                    .help("Brightness keys change the display under the pointer")
                PillToggle(title: "All displays", isOn: bind({ Settings.brightnessKeysAll }, { Settings.brightnessKeysAll = $0 }), tint: Theme.yellow)
                    .help("Brightness keys change all displays together")
                    .disabled(!Settings.brightnessKeys).opacity(Settings.brightnessKeys ? 1 : 0.4)
                PillToggle(title: "Monitor volume", isOn: bind({ Settings.volumeKeys }, { Settings.volumeKeys = $0 }), tint: Theme.yellow)
                    .help("Volume keys change monitor speakers (DDC)")
                PillToggle(title: "On-screen display", isOn: bind({ Settings.showOSD }, { Settings.showOSD = $0 }), tint: Theme.yellow)
                    .help("Show the new level on screen")
            }
            Note("The built-in display keeps the normal macOS brightness keys. Volume keys only go to a monitor when it is the sound output and macOS can't change its volume.")
        }
    }
}

// MARK: - Mouse

struct MouseTab: View {
    @ObservedObject var m = UIModel.shared
    var body: some View {
        cardRow { reverse } _: { smooth }
        cardRow { glide } _: { distance }
        cardRow { hold } _: { speed }
        snap
        buttons
        apps
    }

    private var reverse: some View {
        let v = Settings.reverseVertical, h = Settings.reverseHorizontal
        return Card(tint: Theme.cyan) {
            CardHeader(icon: "arrow.up.arrow.down", title: "Reverse", color: Theme.cyan) { Chip(text: "Wheel") }
            BigValue(value: axes(v, h))
            MeterBar(value: Double([v, h].filter { $0 }.count) / 2, color: Theme.cyan)
            Text(naturalScrolling ? "Trackpad stays natural" : "Natural scrolling is off").font(Theme.small).foregroundStyle(Theme.dim)
            HStack(spacing: 6) {
                PillToggle(title: "Vertical", isOn: bind({ Settings.reverseVertical }, { Settings.reverseVertical = $0 }), tint: Theme.cyan)
                PillToggle(title: "Horizontal", isOn: bind({ Settings.reverseHorizontal }, { Settings.reverseHorizontal = $0 }), tint: Theme.cyan)
            }
        }
    }

    private var smooth: some View {
        let tau = Settings.smoothness.tau
        // One wheel notch easing in, then the next one: the shape changes with the smoothness.
        let curve = (0..<40).map { i -> Double in
            let t = Double(i) / 39 * 0.6
            let first = 1 - exp(-t / tau), second = t > 0.3 ? 1 - exp(-(t - 0.3) / tau) : 0
            return 0.15 + 0.35 * first + 0.35 * second
        }
        return Card(tint: Theme.purple) {
            CardHeader(icon: "water.waves", title: "Smooth", color: Theme.purple) {
                ToggleChip(text: "Bounce", isOn: bind({ Settings.simulateTrackpad }, { Settings.simulateTrackpad = $0 }), color: Theme.purple)
                    .help("Act like a trackpad: bounce at the edges")
            }
            BigValue(value: axes(Settings.smoothVertical, Settings.smoothHorizontal))
            LineGraph(points: curve, color: Theme.purple)
            HStack(spacing: 6) {
                PillToggle(title: "Vertical", isOn: bind({ Settings.smoothVertical }, { Settings.smoothVertical = $0 }), tint: Theme.purple)
                PillToggle(title: "Horizontal", isOn: bind({ Settings.smoothHorizontal }, { Settings.smoothHorizontal = $0 }), tint: Theme.purple)
            }
        }
    }

    private var glide: some View {
        let s = Settings.smoothness
        return Card(tint: Theme.yellow) {
            CardHeader(icon: "timer", title: "Glide", color: Theme.yellow) { Chip(text: s.title) }
            BigValue(value: "\(Int(s.tau * 4.5 * 1000))", unit: "ms")
            MeterBar(value: s.tau / Smoothness.long.tau, color: Theme.yellow)
            Text("Settle time per notch").font(Theme.small).foregroundStyle(Theme.dim)
            PillPicker(options: Smoothness.allCases, selection: bind({ Settings.smoothness }, { Settings.smoothness = $0 }), tint: Theme.yellow) { $0.title }
        }
    }

    private var distance: some View {
        let d = Settings.distance
        return Card(tint: Theme.blue) {
            CardHeader(icon: "ruler", title: "Distance", color: Theme.blue) { Chip(text: d.title) }
            BigValue(value: "\(Int(d.pixelsPerLine))", unit: "px")
            MeterBar(value: d.pixelsPerLine / ScrollDistance.large.pixelsPerLine, color: Theme.blue)
            Text("Moved for each wheel line").font(Theme.small).foregroundStyle(Theme.dim)
            PillPicker(options: ScrollDistance.allCases, selection: bind({ Settings.distance }, { Settings.distance = $0 }), tint: Theme.blue) { $0.title }
        }
    }

    private var hold: some View {
        let on = [Settings.holdFast, Settings.holdSideways, Settings.holdNoSmooth].filter { $0 }.count
        return Card(tint: Theme.pink) {
            CardHeader(icon: "keyboard", title: "Hold keys", color: Theme.pink)
            BigValue(value: "\(on)", unit: "of 3 on")
            Text("⌥ faster · ⇧ sideways\n⌘ no smoothing").font(Theme.small).foregroundStyle(Theme.dim)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                PillToggle(title: "⌥", isOn: bind({ Settings.holdFast }, { Settings.holdFast = $0 }), tint: Theme.pink).help("Option: scroll faster")
                PillToggle(title: "⇧", isOn: bind({ Settings.holdSideways }, { Settings.holdSideways = $0 }), tint: Theme.pink).help("Shift: scroll sideways")
                PillToggle(title: "⌘", isOn: bind({ Settings.holdNoSmooth }, { Settings.holdNoSmooth = $0 }), tint: Theme.pink).help("Command: no smoothing")
            }
        }
    }

    private var speed: some View {
        let s = Settings.fastSpeed
        return Card(tint: Theme.green) {
            CardHeader(icon: "hare", title: "Speed", color: Theme.green) { Chip(text: "Hold ⌥") }
            BigValue(value: "\(Int(s.multiplier))×", unit: "faster")
            Text(Settings.holdFast ? "While ⌥ Option is held" : "⌥ Option key is off").font(Theme.small).foregroundStyle(Theme.dim)
            Spacer(minLength: 0)
            PillPicker(options: FastSpeed.allCases, selection: bind({ Settings.fastSpeed }, { Settings.fastSpeed = $0 }), tint: Theme.green) { "\(Int($0.multiplier))×" }
                .disabled(!Settings.holdFast).opacity(Settings.holdFast ? 1 : 0.4)
        }
    }

    private var snap: some View {
        Card(tint: Theme.orange) {
            CardHeader(icon: "rectangle.split.2x1", title: "Snap layouts", color: Theme.orange) {
                ToggleChip(text: Settings.snapLayouts ? "On" : "Off", isOn: bind({ Settings.snapLayouts }, { Settings.snapLayouts = $0 }), color: Theme.orange)
            }
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 4) {
                    BigValue(value: Settings.snapLayouts ? "Layouts" : "Off")
                    Text("Drag a window to the top of the screen").font(Theme.small).foregroundStyle(Theme.dim)
                }
                Spacer(minLength: 8)
                StatusRing(icon: "rectangle.split.2x1", on: Settings.snapLayouts, color: Theme.orange)
                StatusRing(icon: "rectangle.split.3x1", on: Settings.snapLayouts && Settings.snapAssist, color: Theme.orange)
            }
            PillToggle(title: "Snap Assist: fill the other spots", isOn: bind({ Settings.snapAssist }, { Settings.snapAssist = $0 }), tint: Theme.orange)
        }
    }

    private var buttons: some View {
        let list: [(String, () -> ButtonAction, (ButtonAction) -> Void)] = [
            ("Middle button", { Settings.buttonMiddle }, { Settings.buttonMiddle = $0 }),
            ("Button 4 (side, back)", { Settings.button4 }, { Settings.button4 = $0 }),
            ("Button 5 (side, front)", { Settings.button5 }, { Settings.button5 = $0 }),
        ]
        return Card {
            TableHeader(title: "Mouse buttons", column: "Action")
            ForEach(list, id: \.0) { name, get, set in
                TableRow(name: name, value: get() == .none ? "Normal" : get() == .appWindows ? "App windows" : get().title) {
                    DotsMenu { ButtonAction.allCases.map { a in MenuChoice(title: a.title, on: a == get()) { change { set(a) } } } }
                }
            }
        }
    }

    private var apps: some View {
        let list = Settings.noSmoothApps
        return Card {
            TableHeader(title: "No smoothing in", column: "Smooth")
            if list.isEmpty { Note("Every app scrolls smoothly.").padding(.vertical, 4) }
            ForEach(list, id: \.self) { id in
                TableRow(name: appName(id), value: "Off") {
                    DotsMenu { [MenuChoice(title: "Turn smoothing on again") { change { Settings.noSmoothApps.removeAll { $0 == id } } }] }
                }
            }
            if let id = frontAppID, !list.contains(id) {
                ActionPill(title: "Turn off smoothing in \(appName(id))", icon: "plus") { change { Settings.noSmoothApps.append(id) } }
                    .padding(.top, 4)
            }
        }
    }
}

struct TableHeader: View {
    let title: String
    let column: String
    var body: some View {
        HStack {
            Text(title).font(Theme.label).foregroundStyle(Theme.dim)
            Spacer()
            Text(column).font(Theme.label).foregroundStyle(Theme.dim).padding(.trailing, 26)
        }
        .padding(.bottom, 2)
    }
}

struct TableRow<Trailing: View>: View {
    let name: String
    var detail: String? = nil
    let value: String
    @ViewBuilder var trailing: Trailing
    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(name).font(.system(size: 14, weight: .semibold, design: .rounded)).foregroundStyle(Theme.text).lineLimit(1)
                if let detail { Text(detail).font(.system(size: 11, weight: .medium, design: .rounded)).foregroundStyle(Theme.dim).lineLimit(1) }
            }
            Spacer(minLength: 8)
            Text(value).font(.system(size: 14, weight: .semibold, design: .rounded)).foregroundStyle(Theme.text.opacity(0.85))
                .lineLimit(1).monospacedDigit()
            trailing
        }
        .padding(.vertical, 5)
    }
}

// MARK: - Headset

struct HeadsetTab: View {
    @ObservedObject var m = UIModel.shared
    var body: some View {
        let switching = Settings.headsetSwitch
        let value = !switching ? "Off" : dongle == nil ? "No dongle" : headsetOn == true ? "Headset" : "Speakers"
        Card(tint: Theme.green) {
            HStack(spacing: 6) {
                Image(systemName: "headphones").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.green)
                Text("Headset").font(Theme.label).foregroundStyle(Theme.text)
                Chip(text: "Arctis Nova 5")
                Spacer(minLength: 4)
                ToggleChip(text: switching ? "Switching" : "Off", isOn: bind({ Settings.headsetSwitch }, { Settings.headsetSwitch = $0 }))
                    .help("Switch sound to the headset when it turns on")
            }
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 4) {
                    BigValue(value: value, size: 30)
                    Text(dongle == nil ? "Dongle not connected" : headsetOn == true ? "Headset is on" : "Headset is off")
                        .font(Theme.small).foregroundStyle(Theme.dim)
                }
                Spacer(minLength: 8)
                StatusRing(icon: "cable.connector", on: dongle != nil).help(dongle == nil ? "Dongle not connected" : "Dongle connected")
                StatusRing(icon: "headphones", on: dongle != nil && headsetOn == true).help(headsetOn == true ? "Headset is on" : "Headset is off")
            }
        }
        Card(tint: Theme.blue) {
            CardHeader(icon: "speaker.wave.2", title: "Sound output", color: Theme.blue)
            BigValue(value: name(currentOutput()), size: 24)
            Note("When the headset turns off, sound goes back to the Mac speakers, unless you picked another output yourself. The microphone is never changed.")
        }
    }
}

// MARK: - Display

struct DisplayTab: View {
    @ObservedObject var m = UIModel.shared
    var body: some View {
        PillPicker(options: DisplayPage.allCases, selection: $m.page) { $0.title }
        switch m.page {
        case .one: OneDisplayPage()
        case .all: AllDisplaysPage()
        case .virtual: VirtualPage()
        case .fps: FPSPage()
        }
    }
}

struct OneDisplayPage: View {
    @ObservedObject var m = UIModel.shared
    var body: some View {
        let list = Displays.shared.list
        if list.count > 1 {
            if list.count <= 3 {
                PillPicker(options: list.map(\.id), selection: $m.selected, tint: Theme.blue) { id in list.first { $0.id == id }?.name ?? "" }
            } else {
                HStack {
                    Text("Display").font(Theme.label).foregroundStyle(Theme.dim)
                    Spacer()
                    ChipMenu(text: list.first { $0.id == m.selected }.map(displayLabel) ?? "Display", icon: "display") {
                        list.map { d in MenuChoice(title: displayLabel(d), on: d.id == m.selected) { m.selected = d.id } }
                    }
                }
            }
        }
        if let d = list.first(where: { $0.id == m.selected }) ?? list.first {
            SummaryCard(d: d)
            BrightnessCard(d: d)
            if DDC.shared.available(d.id) { MonitorCard(d: d) }
            ImageCard(d: d)
            ResolutionCard(d: d)
            ArrangementCard(d: d)
            AboutCard(d: d)
        } else {
            Card { Note("No displays found.") }
        }
    }
}

struct SummaryCard: View {
    let d: DisplayInfo
    var body: some View {
        Card(tint: Theme.blue) {
            HStack(spacing: 6) {
                Image(systemName: d.builtIn ? "laptopcomputer" : d.virtual ? "rectangle.dashed" : "display")
                    .font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.blue)
                Text(d.name).font(Theme.label).foregroundStyle(Theme.text).lineLimit(1)
                Spacer(minLength: 4)
                if d.main { Chip(text: "Main") }
                Chip(text: d.builtIn ? "Built-in" : d.virtual ? "Virtual" : "External")
                if d.mirrorOf != nil { Chip(text: "Mirror") }
                if d.hdrOn { Chip(text: "HDR", color: Theme.yellow) }
            }
            if let c = d.current {
                BigValue(value: "\(c.width) × \(c.height)", unit: c.refreshTitle, size: 32)
                Text(verbatim: "\(c.pixelWidth) × \(c.pixelHeight) pixels\(c.hiDPI ? " · HiDPI" : "")\(d.rotation != 0 ? " · \(d.rotation)°" : "")")
                    .font(Theme.small).foregroundStyle(Theme.dim)
            } else {
                BigValue(value: d.active ? "Unknown" : "Off", size: 32)
            }
        }
    }
}

struct BrightnessCard: View {
    let d: DisplayInfo
    @ObservedObject var m = UIModel.shared
    var body: some View {
        let b = Brightness.shared
        let method = b.method(d.id)
        let p = Prefs[d.uuid]
        Card(tint: Theme.yellow) {
            CardHeader(icon: "sun.max.fill", title: "Brightness", color: Theme.yellow) { Chip(text: method.rawValue) }
            BigValue(value: "\(Int((b.level(d.id) * 100).rounded()))", unit: "%")
            HStack(spacing: 8) {
                Image(systemName: "sun.min").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.dim)
                DashSlider(value: bind({ b.level(d.id) }, { b.setLevel(d.id, $0) }), color: Theme.yellow)
                Image(systemName: "sun.max.fill").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.dim)
            }
            if p.combined && method != .software { Note("Software dimming takes over at the bottom of the slider.") }
            if XDR.shared.supported(d.id) {
                SliderRow(label: "Extra brightness (XDR/HDR)", value: bind({ Prefs[d.uuid].xdrBoost }, { XDR.shared.set(d.id, $0) }), color: Theme.orange)
                Note("Uses the display's HDR headroom for everything on screen. Uses more power.")
            }
            Row("Control") {
                ChipMenu(text: (p.control ?? .automatic).title) {
                    BrightnessControl.allCases.map { c in
                        MenuChoice(title: c.title, on: c == (p.control ?? .automatic)) {
                            change { Brightness.shared.update(d.id) { $0.control = c == .automatic ? nil : c; $0.software = 1 } }
                        }
                    }
                }
            }
            Row("Software dimming") {
                ChipMenu(text: p.dimMethod.title) {
                    DimMethod.allCases.map { v in
                        MenuChoice(title: v.title, on: v == p.dimMethod) { change { Brightness.shared.update(d.id) { $0.dimMethod = v } } }
                    }
                }
            }
            if DDC.shared.isWriteOnly(d.id) {
                Note("This monitor takes DDC commands but does not report its values, so Automatic uses software brightness. Pick Hardware if the monitor obeys DDC.")
            }
            HStack(spacing: 6) {
                PillToggle(title: "Dim below minimum", isOn: bind({ Prefs[d.uuid].combined }, { v in Brightness.shared.update(d.id) { $0.combined = v } }), tint: Theme.yellow)
                    .disabled(method == .software).opacity(method == .software ? 0.4 : 1)
                    .help("Dim below the hardware minimum")
                if Settings.syncBrightness && !d.builtIn {
                    PillToggle(title: "Follow built-in", isOn: bind({ Prefs[d.uuid].syncBrightness }, { v in Brightness.shared.update(d.id) { $0.syncBrightness = v } }), tint: Theme.yellow)
                        .help("Follow the built-in display (brightness sync)")
                }
            }
        }
        .task(id: d.id) {
            DDC.shared.load(d.id, [.brightness, .contrast, .volume, .mute, .input, .redGain, .greenGain, .blueGain]) { MainActor.assumeIsolated { UIModel.shared.bump() } }
        }
    }
}

struct MonitorCard: View {
    let d: DisplayInfo
    @ObservedObject var m = UIModel.shared
    var body: some View {
        let ddc = DDC.shared
        let current = ddc.cached(d.id, .input).map { $0.current & 0xFF }
        let options = ddcInputs + (current.map { c in ddcInputs.contains { $0.value == c } ? [] : [("Input 0x" + String(c, radix: 16), c)] } ?? [])
        let inputName = current.flatMap { c in options.first { $0.value == c }?.name } ?? "Unknown"
        let muted = ddc.cached(d.id, .mute)?.current == 1
        Card(tint: Theme.cyan) {
            CardHeader(icon: "slider.horizontal.3", title: "Monitor (DDC)", color: Theme.cyan) {
                ChipMenu(text: inputName, icon: "cable.connector") {
                    options.map { o in MenuChoice(title: o.name, on: o.value == current) { change { ddc.set(d.id, .input, o.value) } } }
                }
                .help("Input")
            }
            SliderRow(label: "Contrast", value: bind({ ddc.fraction(d.id, .contrast) ?? 0.5 }, { ddc.setFraction(d.id, .contrast, $0) }), color: Theme.cyan)
            HStack(alignment: .bottom, spacing: 8) {
                SliderRow(label: "Volume", value: bind({ ddc.fraction(d.id, .volume) ?? 0.5 }, { ddc.setFraction(d.id, .volume, $0) }), color: Theme.cyan)
                PillToggle(title: "Mute", isOn: bind({ muted }, { ddc.set(d.id, .mute, $0 ? 1 : 2); DisplayVolume.muted[d.id] = $0 }), tint: Theme.cyan)
                    .frame(width: 70)
            }
            Expander(title: "Colour gains") {
                ForEach([("Red", VCP.redGain, Color.red), ("Green", VCP.greenGain, Color.green), ("Blue", VCP.blueGain, Color.blue)], id: \.0) { item in
                    SliderRow(label: item.0, value: bind({ ddc.fraction(d.id, item.1) ?? 0.5 }, { ddc.setFraction(d.id, item.1, $0) }), color: item.2)
                }
            }
            if ddc.isWriteOnly(d.id) {
                Note("This monitor takes DDC commands but does not report its values, so the sliders start from the last values DeskHelper set.")
            }
            Note("Some monitors don't answer every DDC command. A switch to another input can't be undone from here if that input has no signal.")
        }
    }
}

struct ImageCard: View {
    let d: DisplayInfo
    @ObservedObject var m = UIModel.shared
    var body: some View {
        let p = Prefs[d.uuid]
        let profile = Displays.shared.currentProfile(d.id)
        Card(tint: Theme.purple) {
            CardHeader(icon: "camera.filters", title: "Image (software)", color: Theme.purple) {
                if !p.neutral || p.software < 0.999 {
                    Button("Reset") { change { Brightness.shared.update(d.id) { $0.contrast = 1; $0.temperature = 0; $0.gamma = 1; $0.software = 1 } } }
                        .buttonStyle(PillStyle(selected: false)).fixedSize()
                        .help("Reset image adjustments")
                }
            }
            SliderRow(label: "Contrast", value: bind({ Prefs[d.uuid].contrast }, { v in Brightness.shared.update(d.id) { $0.contrast = v } }),
                      range: 0.5...1.5, color: Theme.purple, format: { "\(Int(($0 * 100).rounded())) %" })
            SliderRow(label: "Colour temperature", value: bind({ Prefs[d.uuid].temperature }, { v in Brightness.shared.update(d.id) { $0.temperature = v } }),
                      range: -1...1, color: Theme.orange, left: "Cool", right: "Warm",
                      format: { abs($0) < 0.02 ? "Neutral" : "\($0 < 0 ? "Cool" : "Warm") \(Int((abs($0) * 100).rounded()))" })
            SliderRow(label: "Gamma", value: bind({ Prefs[d.uuid].gamma }, { v in Brightness.shared.update(d.id) { $0.gamma = v } }),
                      range: 0.5...2, color: Theme.purple, format: { String(format: "%.2f", $0) })
            Row("Colour profile") {
                ChipMenu(text: Displays.shared.profiles.first { $0.url == profile }?.name ?? "Unknown") {
                    Displays.shared.profiles.map { pr in MenuChoice(title: pr.name, on: pr.url == profile) { change { Displays.shared.setProfile(d.id, pr.url) } } }
                }
            }
        }
    }
}

struct ResolutionCard: View {
    let d: DisplayInfo
    @ObservedObject var m = UIModel.shared
    @State private var sliderIndex: Double = -1

    var body: some View {
        let dm = Displays.shared
        let res = dm.resolutions(d.id)
        let curKey = d.current?.key ?? ""
        let curIndex = Double(res.firstIndex { $0.key == curKey } ?? 0)
        let rates = dm.refreshRates(d.id)
        let curRate = Int((d.current?.refresh ?? 0) * 100)
        Card(tint: Theme.green) {
            CardHeader(icon: "arrow.up.left.and.arrow.down.right", title: "Resolution", color: Theme.green) {
                ChipMenu(text: d.current?.title ?? "Unknown") {
                    res.map { r in MenuChoice(title: r.title, on: r.key == curKey) { dm.setMode(d.id, r) } }
                }
                .help("Looks like")
            }
            if res.count > 1 {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("More space").font(Theme.small).foregroundStyle(Theme.dim)
                        Spacer()
                        if sliderIndex >= 0 { Text("Let go to use \(res[Int(sliderIndex)].title)").font(Theme.small).foregroundStyle(Theme.green) }
                        Spacer()
                        Text("Larger text").font(Theme.small).foregroundStyle(Theme.dim)
                    }
                    DashSlider(value: Binding(get: { sliderIndex < 0 ? curIndex : sliderIndex }, set: { sliderIndex = $0 }),
                               range: 0...Double(res.count - 1), step: 1, color: Theme.green) {
                        if sliderIndex >= 0 {
                            let r = res[Int(sliderIndex)]
                            sliderIndex = -1
                            if r.key != curKey { dm.setMode(d.id, r) }
                        }
                    }
                }
            }
            if rates.count > 1 {
                Row("Refresh rate") {
                    if rates.count <= 4 {
                        PillPicker(options: rates.map { Int($0.refresh * 100) },
                                   selection: bind({ curRate }, { v in if let r = rates.first(where: { Int($0.refresh * 100) == v }) { dm.setMode(d.id, r) } }),
                                   tint: Theme.green) { v in rates.first { Int($0.refresh * 100) == v }?.refreshTitle ?? "" }
                            .frame(maxWidth: 240)
                    } else {
                        ChipMenu(text: d.current?.refreshTitle ?? "Unknown") {
                            rates.map { r in MenuChoice(title: r.refreshTitle, on: Int(r.refresh * 100) == curRate) { dm.setMode(d.id, r) } }
                        }
                    }
                }
            }
            if d.canRotate {
                Row("Rotation") {
                    PillPicker(options: [0, 90, 180, 270], selection: bind({ d.rotation }, { dm.setRotation(d.id, $0) }), tint: Theme.green) {
                        $0 == 0 ? "Standard" : "\($0)°"
                    }
                    .frame(maxWidth: 250)
                }
            }
            PillGrid {
                if d.hasHDR {
                    PillToggle(title: "HDR", isOn: bind({ d.hdrOn }, { dm.setHDR(d.id, $0) }), tint: Theme.green).help("High dynamic range")
                }
                if d.hasNotch {
                    PillToggle(title: "Hide the notch", isOn: bind({ dm.notchHidden(d.id) }, { dm.setNotchHidden(d.id, $0) }), tint: Theme.green)
                }
                if !d.builtIn && !d.virtual {
                    PillToggle(title: "Flexible HiDPI", isOn: bind({ VirtualDisplays.shared.hiDPISpec(for: d.uuid) != nil }, { VirtualDisplays.shared.setFlexibleHiDPI(d.id, $0) }), tint: Theme.green)
                        .help("Gives this monitor sharp HiDPI sizes through a virtual display that it mirrors. Turn it off to go back.")
                }
                PillToggle(title: "Keep this mode", isOn: bind({ Prefs[d.uuid].protectMode != nil }, { dm.setProtect(d.id, $0) }), tint: Theme.green)
                    .help("Keep this resolution and rotation")
                PillToggle(title: "Show all modes", isOn: bind({ Settings.showAllModes }, { Settings.showAllModes = $0 }), tint: Theme.green)
            }
        }
    }
}

struct ArrangementCard: View {
    let d: DisplayInfo
    @ObservedObject var m = UIModel.shared
    var body: some View {
        let dm = Displays.shared
        let pip = PictureInPicture.shared
        let others = dm.list.filter { $0.id != d.id && $0.active }
        let mirrorName = d.mirrorOf.flatMap { id in dm.list.first { $0.id == id }?.name }
        Card(tint: Theme.orange) {
            CardHeader(icon: "rectangle.3.group", title: "Arrangement", color: Theme.orange) {
                if d.main { Chip(text: "Main display") }
            }
            Row("Mirror") {
                ChipMenu(text: mirrorName.map { "Copy of \($0)" } ?? "Off (extended)") {
                    [MenuChoice(title: "Off (extended desktop)", on: d.mirrorOf == nil) { dm.mirror(d.id, of: nil) }]
                        + others.filter { $0.mirrorOf == nil }.map { o in
                            MenuChoice(title: "Show a copy of \(o.name)", on: d.mirrorOf == o.id) { dm.mirror(d.id, of: o.id) }
                        }
                }
            }
            PillGrid {
                ActionPill(title: d.main ? "Main display" : "Make main", icon: "menubar.rectangle", tint: Theme.orange, prominent: d.main) { dm.setMain(d.id) }
                    .disabled(d.main || d.mirrorOf != nil)
                ActionPill(title: "Picture in picture", icon: "pip") { pip.show(d.id) }
                if !others.isEmpty {
                    Button {
                        let menu = NSMenu()
                        for t in others { menu.addItem(ClosureItem(t.name, on: pip.streamSource(to: t.id) == d.id) { pip.startStream(from: d.id, to: t.id); UIModel.shared.bump() }) }
                        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
                    } label: { Label("Stream to…", systemImage: "dot.radiowaves.right") }
                        .buttonStyle(PillStyle(selected: false))
                }
                if dm.canDisconnect {
                    ActionPill(title: "Disconnect", icon: "eject", tint: Theme.pink) { dm.setConnected(d.id, false) }
                        .disabled(dm.list.filter { $0.active && $0.mirrorOf == nil }.count < 2)
                }
            }
            ForEach(others.filter { pip.streamSource(to: $0.id) == d.id }) { t in
                ActionPill(title: "Stop streaming to \(t.name)", icon: "stop.fill", tint: Theme.orange, prominent: true) { change { pip.stopStream(to: t.id) } }
            }
            ForEach(dm.list.filter { pip.streamSource(to: d.id) == $0.id }) { s in
                ActionPill(title: "Stop showing \(s.name) here", icon: "stop.fill", tint: Theme.orange, prominent: true) { change { pip.stopStream(to: d.id) } }
            }
        }
    }
}

struct AboutCard: View {
    let d: DisplayInfo
    @ObservedObject var m = UIModel.shared
    @State private var name = ""
    var body: some View {
        Card {
            CardHeader(icon: "info.circle", title: "About", color: Theme.dim)
            HStack(spacing: 6) {
                DashField(placeholder: systemName(d.id), text: $name) { saveName() }
                Button("Save") { saveName() }.buttonStyle(PillStyle(selected: false)).fixedSize()
            }
            Expander(title: "Display information") {
                VStack(spacing: 4) {
                    ForEach(Displays.shared.details(d.id), id: \.0) { row in
                        HStack(alignment: .firstTextBaseline) {
                            Text(row.0).font(Theme.small).foregroundStyle(Theme.dim)
                            Spacer(minLength: 8)
                            Text(row.1).font(Theme.small).foregroundStyle(Theme.text).multilineTextAlignment(.trailing).textSelection(.enabled)
                        }
                    }
                }
                if DDC.shared.edid(d.id) != nil {
                    ActionPill(title: "Export EDID…", icon: "square.and.arrow.up") { Displays.shared.exportEDID(d.id) }
                }
            }
        }
        .onAppear { name = Prefs[d.uuid].name ?? "" }
        .onChange(of: d.id) { _, _ in name = Prefs[d.uuid].name ?? "" }
    }
    private func saveName() {
        Prefs[d.uuid].name = name.trimmingCharacters(in: .whitespaces).isEmpty ? nil : name
        Displays.shared.refresh()
    }
}

struct AllDisplaysPage: View {
    @ObservedObject var m = UIModel.shared
    var body: some View {
        let dm = Displays.shared
        cardRow {
            Card(tint: Theme.yellow) {
                CardHeader(icon: "sun.max.fill", title: "Sync", color: Theme.yellow) {
                    ToggleChip(text: Settings.syncBrightness ? "On" : "Off",
                               isOn: bind({ Settings.syncBrightness }, { Settings.syncBrightness = $0; Brightness.shared.applySync() }), color: Theme.yellow)
                }
                BigValue(value: Settings.syncBrightness ? "Synced" : "Separate")
                Note("External displays follow the built-in display's brightness, also when the light sensor changes it.")
                Spacer(minLength: 0)
                ActionPill(title: "Reset all images", tint: Theme.yellow) {
                    change { for d in dm.list { Brightness.shared.update(d.id) { $0.contrast = 1; $0.temperature = 0; $0.gamma = 1; $0.software = 1 } } }
                }
                .help("Reset image adjustments on all displays")
            }
        } _: {
            Card(tint: Theme.green) {
                CardHeader(icon: "bolt.fill", title: "Power", color: Theme.green) {
                    ToggleChip(text: "Awake", isOn: bind({ Settings.keepAwake }, { Settings.keepAwake = $0; dm.applyKeepAwake() }))
                        .help("Keep displays awake")
                }
                BigValue(value: Settings.keepAwake ? "Awake" : "Normal")
                Note("Displays that DeskHelper disconnects come back when it quits or the Mac restarts.")
                Spacer(minLength: 0)
                if dm.canDisconnect {
                    PillToggle(title: "Built-in off", isOn: bind({ Settings.autoDisconnectBuiltIn }, { Settings.autoDisconnectBuiltIn = $0; dm.applyAutoDisconnect() }), tint: Theme.green)
                        .help("Turn off the built-in display while an external display is connected")
                }
            }
        }
        if !dm.disconnected.isEmpty {
            Card {
                TableHeader(title: "Disconnected", column: "")
                ForEach(dm.disconnected.sorted { $0.key < $1.key }, id: \.key) { item in
                    TableRow(name: item.value, value: "") {
                        Button("Reconnect") { dm.setConnected(item.key, true) }.buttonStyle(PillStyle(selected: false, tint: Theme.green)).fixedSize()
                    }
                }
            }
        }
        Card {
            TableHeader(title: "Displays", column: "Mode")
            ForEach(dm.list) { d in
                TableRow(name: d.name,
                         detail: [d.main ? "Main" : nil, d.builtIn ? "Built-in" : d.virtual ? "Virtual" : "External", d.mirrorOf != nil ? "Mirror" : nil]
                            .compactMap { $0 }.joined(separator: " · "),
                         value: d.current.map { "\($0.width)×\($0.height) · \($0.refreshTitle)" } ?? "") {
                    DotsMenu { [MenuChoice(title: "Open \(d.name)") { m.selected = d.id; m.page = .one }] }
                }
            }
        }
    }
}

struct VirtualPage: View {
    @ObservedObject var m = UIModel.shared
    @State private var preset = VirtualPreset.all[1]
    @State private var hiDPI = true
    @State private var refresh = 60.0
    @State private var name = ""

    var body: some View {
        let vd = VirtualDisplays.shared
        Card {
            TableHeader(title: "Virtual displays", column: "")
            if vd.specs.isEmpty { Note("No virtual displays yet.").padding(.vertical, 4) }
            ForEach(vd.specs) { s in
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(s.name).font(.system(size: 14, weight: .semibold, design: .rounded)).foregroundStyle(Theme.text).lineLimit(1)
                        Text(verbatim: "\(s.width) × \(s.height)\(s.hiDPI ? " HiDPI" : "") · \(Int(s.refresh)) Hz\(s.mirrorFor != nil ? " · flexible HiDPI" : "")")
                            .font(.system(size: 11, weight: .medium, design: .rounded)).foregroundStyle(Theme.dim).lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    ToggleChip(text: vd.isOn(s) ? "On" : "Off", isOn: bind({ vd.isOn(s) }, { vd.setOn(s, $0) }), color: Theme.purple)
                    DotsMenu {
                        var c: [MenuChoice] = []
                        if let id = vd.displayID(s) { c.append(MenuChoice(title: "Open picture in picture") { PictureInPicture.shared.show(id) }) }
                        c.append(MenuChoice(title: "Remove") { change { vd.remove(s) } })
                        return c
                    }
                }
                .padding(.vertical, 4)
            }
        }
        Card(tint: Theme.purple) {
            CardHeader(icon: "plus.rectangle.on.rectangle", title: "New virtual display", color: Theme.purple)
            BigValue(value: "\(preset.width) × \(preset.height)", unit: "\(Int(refresh)) Hz")
            DashField(placeholder: "Virtual \(preset.name)", text: $name)
            Row("Size") {
                ChipMenu(text: preset.name) {
                    VirtualPreset.all.map { p in MenuChoice(title: "\(p.name) · \(p.width)×\(p.height)", on: p == preset) { preset = p } }
                }
            }
            Row("Refresh rate") {
                PillPicker(options: [30.0, 60, 75, 120, 144], selection: $refresh, tint: Theme.purple) { "\(Int($0))" }
                    .frame(maxWidth: 240)
            }
            HStack(spacing: 6) {
                PillToggle(title: "HiDPI (sharp)", isOn: $hiDPI, tint: Theme.purple)
                ActionPill(title: "Create", icon: "plus", tint: Theme.purple, prominent: true) {
                    let n = name.trimmingCharacters(in: .whitespaces)
                    vd.add(VirtualSpec(name: n.isEmpty ? "Virtual \(preset.name)" : n, width: preset.width, height: preset.height, hiDPI: hiDPI, refresh: refresh))
                    name = ""
                    m.bump()
                }
            }
            Note("A virtual display acts like a real one: use it for screen sharing, a Mac without a monitor, or show it in picture in picture. It goes away while DeskHelper is not running.")
        }
    }
}

struct FPSPage: View {
    @ObservedObject var m = UIModel.shared
    var body: some View {
        let apply: () -> Void = { FPSOverlay.shared.apply() }
        let displayName = Displays.shared.list.first { $0.uuid == Settings.fpsDisplay }?.name ?? "Main display"
        let shown = [Settings.fpsShowFPS, Settings.fpsShowAverage, Settings.fpsShowLows, Settings.fpsShowFrameTime, Settings.fpsShowGraph,
                     Settings.fpsShowRefresh, Settings.fpsShowCPU, Settings.fpsShowGPU, Settings.fpsShowVRAM, Settings.fpsShowRAM].filter { $0 }.count
        Card(tint: Theme.green) {
            CardHeader(icon: "speedometer", title: "FPS overlay", color: Theme.green) {
                ToggleChip(text: Settings.fpsOverlay ? "On" : "Off", isOn: bind({ Settings.fpsOverlay }, { Settings.fpsOverlay = $0; apply() }))
            }
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 4) {
                    BigValue(value: Settings.fpsOverlay ? "On" : "Off", size: 30)
                    Text(Settings.fpsHotkey ? "⌃⌥⌘F shows or hides it" : "Shortcut is off").font(Theme.small).foregroundStyle(Theme.dim)
                }
                Spacer()
                StatusRing(icon: "speedometer", on: Settings.fpsOverlay)
            }
            Row("Display") {
                ChipMenu(text: displayName, icon: "display") {
                    [MenuChoice(title: "Main display", on: Settings.fpsDisplay.isEmpty) { change { Settings.fpsDisplay = ""; apply() } }]
                        + Displays.shared.list.map { d in MenuChoice(title: d.name, on: d.uuid == Settings.fpsDisplay) { change { Settings.fpsDisplay = d.uuid; apply() } } }
                }
            }
            Row("Count frames from") {
                PillPicker(options: FPSSource.allCases, selection: bind({ Settings.fpsSource }, { Settings.fpsSource = $0; FPSOverlay.shared.restartCounter() }),
                           tint: Theme.green) { $0 == .display ? "Display" : "Front window" }
                    .frame(maxWidth: 200)
            }
            Note("Counts the new frames that the display really shows, from any app, game or virtual machine. It can't go above the refresh rate. Needs Screen Recording permission.")
        }
        Card(tint: Theme.cyan) {
            CardHeader(icon: "list.bullet.rectangle", title: "Show", color: Theme.cyan) {
                Button("Reset average") { FPSOverlay.shared.resetAverage() }.buttonStyle(PillStyle(selected: false)).fixedSize()
            }
            BigValue(value: "\(shown)", unit: "of 10 shown")
            DashBar(filled: shown, total: 10, color: Theme.cyan)
            PillGrid(columns: 3) {
                PillToggle(title: "FPS", isOn: bind({ Settings.fpsShowFPS }, { Settings.fpsShowFPS = $0; apply() }), tint: Theme.cyan)
                PillToggle(title: "Average", isOn: bind({ Settings.fpsShowAverage }, { Settings.fpsShowAverage = $0; apply() }), tint: Theme.cyan)
                PillToggle(title: "1% low", isOn: bind({ Settings.fpsShowLows }, { Settings.fpsShowLows = $0; apply() }), tint: Theme.cyan)
                PillToggle(title: "Frame time", isOn: bind({ Settings.fpsShowFrameTime }, { Settings.fpsShowFrameTime = $0; apply() }), tint: Theme.cyan)
                PillToggle(title: "Graph", isOn: bind({ Settings.fpsShowGraph }, { Settings.fpsShowGraph = $0; apply() }), tint: Theme.cyan)
                PillToggle(title: "Refresh", isOn: bind({ Settings.fpsShowRefresh }, { Settings.fpsShowRefresh = $0; apply() }), tint: Theme.cyan)
                PillToggle(title: "CPU", isOn: bind({ Settings.fpsShowCPU }, { Settings.fpsShowCPU = $0; apply() }), tint: Theme.cyan)
                PillToggle(title: "GPU", isOn: bind({ Settings.fpsShowGPU }, { Settings.fpsShowGPU = $0; apply() }), tint: Theme.cyan)
                PillToggle(title: "VRAM", isOn: bind({ Settings.fpsShowVRAM }, { Settings.fpsShowVRAM = $0; apply() }), tint: Theme.cyan)
                PillToggle(title: "RAM", isOn: bind({ Settings.fpsShowRAM }, { Settings.fpsShowRAM = $0; apply() }), tint: Theme.cyan)
            }
        }
        Card(tint: Theme.purple) {
            CardHeader(icon: "paintpalette", title: "Look", color: Theme.purple) { Chip(text: Settings.fpsPosition.title) }
            PillGrid(columns: 4) {
                ForEach(Corner.allCases, id: \.self) { c in
                    Button(c.title) { change { Settings.fpsPosition = c; apply() } }
                        .buttonStyle(PillStyle(selected: Settings.fpsPosition == c, tint: Theme.purple))
                }
            }
            Row("Text size") {
                PillPicker(options: OverlaySize.allCases, selection: bind({ Settings.fpsSize }, { Settings.fpsSize = $0; apply() }), tint: Theme.purple) { $0.title }
                    .frame(maxWidth: 220)
            }
            SliderRow(label: "Background", value: bind({ Settings.fpsOpacity }, { Settings.fpsOpacity = $0; apply() }), color: Theme.purple)
        }
    }
}
