// Displays: the list of displays and everything you can change about each one.
//
// - Resolution (including HiDPI and low-resolution modes), refresh rate, rotation, HDR
// - Colour profile, main display, mirroring, arrangement protection
// - Disconnect and reconnect a display without unplugging it, keep displays awake
// - Hide the notch on MacBooks, display name overrides, display information and EDID export
//
// Brightness, contrast, volume and colour are in brightness.swift; virtual displays and HiDPI
// scaling in virtual.swift; picture in picture and streaming in stream.swift.
// Public CoreGraphics calls are used where they exist. Rotation and HDR use Apple's private
// MonitorPanel framework, and disconnect uses a private CoreGraphics call. Each one is looked
// up at run time, so a missing call only hides its control.

import AppKit
import ColorSync
import IOKit.pwr_mgt
import UniformTypeIdentifiers

// MARK: - Private calls, looked up at run time

func privateSymbol<T>(_ name: String, _ type: T.Type) -> T? {
    guard let p = dlsym(UnsafeMutableRawPointer(bitPattern: -2), name) else { return nil } // -2 = RTLD_DEFAULT
    return unsafeBitCast(p, to: type)
}

typealias ConfigureEnabledFn = @convention(c) (CGDisplayConfigRef?, CGDirectDisplayID, Bool) -> CGError
let configureDisplayEnabled: ConfigureEnabledFn? = {
    _ = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW)
    return privateSymbol("SLSConfigureDisplayEnabled", ConfigureEnabledFn.self)
        ?? privateSymbol("CGSConfigureDisplayEnabled", ConfigureEnabledFn.self)
}()

/// Small typed wrappers to call Objective-C methods that take or return plain C values.
enum ObjC {
    static func obj(_ o: NSObject, _ s: String, _ arg: Int32) -> NSObject? {
        let sel = NSSelectorFromString(s); guard o.responds(to: sel) else { return nil }
        typealias F = @convention(c) (NSObject, Selector, Int32) -> Unmanaged<NSObject>?
        return unsafeBitCast(o.method(for: sel), to: F.self)(o, sel, arg)?.takeUnretainedValue()
    }
    static func int(_ o: NSObject, _ s: String) -> Int32? {
        let sel = NSSelectorFromString(s); guard o.responds(to: sel) else { return nil }
        typealias F = @convention(c) (NSObject, Selector) -> Int32
        return unsafeBitCast(o.method(for: sel), to: F.self)(o, sel)
    }
    static func bool(_ o: NSObject, _ s: String) -> Bool? {
        let sel = NSSelectorFromString(s); guard o.responds(to: sel) else { return nil }
        typealias F = @convention(c) (NSObject, Selector) -> Bool
        return unsafeBitCast(o.method(for: sel), to: F.self)(o, sel)
    }
    static func setInt(_ o: NSObject, _ s: String, _ v: Int32) {
        let sel = NSSelectorFromString(s); guard o.responds(to: sel) else { return }
        typealias F = @convention(c) (NSObject, Selector, Int32) -> Void
        unsafeBitCast(o.method(for: sel), to: F.self)(o, sel, v)
    }
    static func setBool(_ o: NSObject, _ s: String, _ v: Bool) {
        let sel = NSSelectorFromString(s); guard o.responds(to: sel) else { return }
        typealias F = @convention(c) (NSObject, Selector, Bool) -> Void
        unsafeBitCast(o.method(for: sel), to: F.self)(o, sel, v)
    }
}

/// Apple's MonitorPanel framework (what System Settings > Displays uses): rotation and HDR.
@MainActor enum MonitorPanel {
    static let loaded = dlopen("/System/Library/PrivateFrameworks/MonitorPanel.framework/MonitorPanel", RTLD_NOW) != nil
    private static var manager: NSObject?
    static func reset() { manager = nil }
    static func display(_ id: CGDirectDisplayID) -> NSObject? {
        guard loaded else { return nil }
        if manager == nil { manager = (NSClassFromString("MPDisplayMgr") as? NSObject.Type)?.init() }
        guard let m = manager else { return nil }
        return ObjC.obj(m, "displayWithID:", Int32(bitPattern: id))
    }
}

// MARK: - Display modes

struct Mode: Hashable {
    let width: Int, height: Int          // points (what the desktop "looks like")
    let pixelWidth: Int, pixelHeight: Int
    let refresh: Double
    let usable: Bool
    let id: Int32
    var hiDPI: Bool { pixelWidth > width }
    var key: String { "\(width)x\(height)\(hiDPI ? "@2x" : "")" }
    var title: String { "\(width) × \(height)\(hiDPI ? " (HiDPI)" : "")" }
    var refreshTitle: String { refresh == 0 ? "Default" : String(format: refresh.rounded() == refresh ? "%.0f Hz" : "%.2f Hz", refresh) }
    init(_ m: CGDisplayMode) {
        width = m.width; height = m.height; pixelWidth = m.pixelWidth; pixelHeight = m.pixelHeight
        refresh = m.refreshRate; usable = m.isUsableForDesktopGUI(); id = m.ioDisplayModeID
    }
}

/// What a display's mode should be, saved for configuration protection.
struct ModeSpec: Codable, Equatable {
    var width: Int, height: Int, hiDPI: Bool, refresh: Double
    init(_ m: Mode) { width = m.width; height = m.height; hiDPI = m.hiDPI; refresh = m.refresh }
    func matches(_ m: Mode) -> Bool { m.width == width && m.height == height && m.hiDPI == hiDPI && abs(m.refresh - refresh) < 0.5 }
}

func allModes(_ id: CGDirectDisplayID) -> [(Mode, CGDisplayMode)] {
    let opts = [kCGDisplayShowDuplicateLowResolutionModes: kCFBooleanTrue] as CFDictionary
    let list = (CGDisplayCopyAllDisplayModes(id, opts) as? [CGDisplayMode]) ?? []
    return list.map { (Mode($0), $0) }
}

// MARK: - Per-display settings

enum BrightnessControl: String, Codable, CaseIterable {
    case automatic, hardware, software
    var title: String {
        switch self {
        case .automatic: return "Automatic"
        case .hardware: return "Hardware (DDC or native)"
        case .software: return "Software"
        }
    }
}

enum DimMethod: String, Codable, CaseIterable {
    case colorTable, overlay
    var title: String { self == .colorTable ? "Colour table (gamma)" : "Overlay (dark layer)" }
}

struct DisplayPrefs: Codable, Equatable {
    var name: String?
    var software: Double = 1          // software brightness, 0...1
    var contrast: Double = 1          // software contrast, 0.5...1.5
    var temperature: Double = 0       // -1 (cool) ... +1 (warm)
    var gamma: Double = 1             // 0.5...2
    var dimMethod: DimMethod = .colorTable
    var combined = true               // the brightness slider goes below the hardware minimum
    var xdrBoost: Double = 0          // 0...1 of the extra XDR/HDR brightness
    var syncBrightness = true         // follows the built-in display when brightness sync is on
    var protectMode: ModeSpec?
    var protectRotation: Int?
    var flexibleHiDPI = false
    var control: BrightnessControl?   // nil = automatic (optional, so older saved settings still load)
    var neutral: Bool { software >= 0.999 && abs(contrast - 1) < 0.001 && abs(temperature) < 0.001 && abs(gamma - 1) < 0.001 }
}

@MainActor enum Prefs {
    private static var all: [String: DisplayPrefs] = {
        guard let d = UserDefaults.standard.data(forKey: "displayPrefs") else { return [:] }
        return (try? JSONDecoder().decode([String: DisplayPrefs].self, from: d)) ?? [:]
    }()
    static subscript(_ uuid: String) -> DisplayPrefs {
        get { all[uuid] ?? DisplayPrefs() }
        set {
            all[uuid] = newValue
            if let d = try? JSONEncoder().encode(all) { UserDefaults.standard.set(d, forKey: "displayPrefs") }
        }
    }
}

// MARK: - Display information

func displayUUID(_ id: CGDirectDisplayID) -> String {
    guard let u = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else { return "id-\(id)" }
    return CFUUIDCreateString(nil, u) as String
}

@MainActor func screen(for id: CGDirectDisplayID) -> NSScreen? {
    NSScreen.screens.first { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == id }
}

@MainActor func systemName(_ id: CGDirectDisplayID) -> String {
    if let v = VirtualDisplays.shared.name(of: id) { return v }
    if let s = screen(for: id) { return s.localizedName }
    return CGDisplayIsBuiltin(id) != 0 ? "Built-in Display" : "Display \(id)"
}

struct DisplayInfo: Identifiable {
    let id: CGDirectDisplayID
    let uuid: String
    let name: String
    let builtIn: Bool
    let virtual: Bool
    let main: Bool
    let active: Bool
    let mirrorOf: CGDirectDisplayID?   // this display shows a copy of that one
    let current: Mode?
    let rotation: Int
    let canRotate: Bool
    let hasHDR: Bool
    let hdrOn: Bool
    let hasNotch: Bool
    let edrPotential: Double
    let appleBrightness: Bool          // native brightness (built-in and Apple displays)
}

// MARK: - The display manager

@MainActor
final class Displays {
    static let shared = Displays()
    private(set) var list: [DisplayInfo] = []
    /// Called after the list changes (the settings panel refreshes).
    var onChange: [() -> Void] = []
    private var pending = false
    private var protectWork: DispatchWorkItem?
    private var awakeAssertion: IOPMAssertionID = 0
    /// Displays that DeskHelper disconnected: id → name. They are not in the online list any more.
    private(set) var disconnected: [CGDirectDisplayID: String] = [:]
    private var autoDisconnected = false

    func start() {
        CGDisplayRegisterReconfigurationCallback({ _, flags, _ in
            if flags.contains(.beginConfigurationFlag) { return }
            DispatchQueue.main.async { MainActor.assumeIsolated { Displays.shared.scheduleRefresh() } }
        }, nil)
        refresh()
        applyKeepAwake()
        atexit { MainActor.assumeIsolated { Displays.shared.reconnectAll() } }
    }

    func scheduleRefresh() {
        guard !pending else { return }
        pending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [self] in pending = false; refresh() }
    }

    func refresh() {
        MonitorPanel.reset()
        var ids = [CGDirectDisplayID](repeating: 0, count: 32), count: UInt32 = 0
        CGGetOnlineDisplayList(32, &ids, &count)
        ids = Array(ids.prefix(Int(count)))
        for id in ids { disconnected[id] = nil }
        list = ids.map(info)
        DDC.shared.queue.async { DDC.shared.rescan(displays: ids) }
        Brightness.shared.displaysChanged()
        handleAutoDisconnect()
        scheduleProtection()
        onChange.forEach { $0() }
    }

    private func info(_ id: CGDirectDisplayID) -> DisplayInfo {
        let uuid = displayUUID(id)
        let mp = MonitorPanel.display(id)
        let mirror = CGDisplayMirrorsDisplay(id)
        let scr = screen(for: id)
        let builtIn = CGDisplayIsBuiltin(id) != 0
        return DisplayInfo(
            id: id, uuid: uuid,
            name: Prefs[uuid].name ?? systemName(id),
            builtIn: builtIn,
            virtual: CGDisplayVendorNumber(id) == virtualVendorID,
            main: CGDisplayIsMain(id) != 0,
            active: CGDisplayIsActive(id) != 0,
            mirrorOf: mirror == kCGNullDirectDisplay ? nil : mirror,
            current: CGDisplayCopyDisplayMode(id).map(Mode.init),
            rotation: Int(CGDisplayRotation(id)),
            canRotate: mp.flatMap { ObjC.bool($0, "canChangeOrientation") } ?? false,
            hasHDR: mp.flatMap { ObjC.bool($0, "hasHDRModes") } ?? false,
            hdrOn: mp.flatMap { ObjC.bool($0, "preferHDRModes") } ?? false,
            hasNotch: builtIn && (scr?.safeAreaInsets.top ?? 0) > 0 || notchFreeMode(id) != nil,
            edrPotential: Double(scr?.maximumPotentialExtendedDynamicRangeColorComponentValue ?? 1),
            appleBrightness: Brightness.nativeSupported(id))
    }

    func display(_ id: CGDirectDisplayID) -> DisplayInfo? { list.first { $0.id == id } }

    // MARK: Modes

    /// Resolutions for the picker: one entry per size, HiDPI first, biggest first.
    func resolutions(_ id: CGDirectDisplayID) -> [Mode] {
        let modes = allModes(id).map(\.0)
        let cur = CGDisplayCopyDisplayMode(id).map(Mode.init)
        var seen = Set<String>(), out: [Mode] = []
        let hiDPISizes = Set(modes.filter(\.hiDPI).map { "\($0.width)x\($0.height)" })
        for m in modes.sorted(by: { ($0.width, $0.height, $0.hiDPI ? 1 : 0) > ($1.width, $1.height, $1.hiDPI ? 1 : 0) }) {
            if !Settings.showAllModes {
                if !m.usable { continue }
                if !m.hiDPI && hiDPISizes.contains("\(m.width)x\(m.height)") && cur?.key != m.key { continue }
            }
            if seen.insert(m.key).inserted {
                // Prefer the entry that matches the current refresh rate.
                let same = modes.filter { $0.key == m.key }
                out.append(same.first { abs($0.refresh - (cur?.refresh ?? 0)) < 0.5 } ?? m)
            }
        }
        return out
    }

    func refreshRates(_ id: CGDirectDisplayID) -> [Mode] {
        guard let cur = CGDisplayCopyDisplayMode(id).map(Mode.init) else { return [] }
        var seen = Set<Int>()
        return allModes(id).map(\.0)
            .filter { $0.key == cur.key && $0.pixelWidth == cur.pixelWidth && seen.insert(Int($0.refresh * 100)).inserted }
            .sorted { $0.refresh > $1.refresh }
    }

    @discardableResult
    func setMode(_ id: CGDirectDisplayID, width: Int, height: Int, hiDPI: Bool, refresh: Double?, remember: Bool = true) -> Bool {
        let candidates = allModes(id).filter { $0.0.width == width && $0.0.height == height && $0.0.hiDPI == hiDPI }
        let cur = CGDisplayCopyDisplayMode(id).map(Mode.init)
        let want = refresh ?? cur?.refresh ?? 0
        guard let pick = candidates.min(by: { abs($0.0.refresh - want) < abs($1.0.refresh - want) }) else { return false }
        var config: CGDisplayConfigRef?
        CGBeginDisplayConfiguration(&config)
        CGConfigureDisplayWithDisplayMode(config, id, pick.1, nil)
        let ok = CGCompleteDisplayConfiguration(config, .permanently) == .success
        if ok && remember {
            let uuid = displayUUID(id)
            if Prefs[uuid].protectMode != nil { Prefs[uuid].protectMode = ModeSpec(pick.0) }
        }
        log("Display \(systemName(id)): mode \(pick.0.title) \(pick.0.refreshTitle) \(ok ? "set" : "failed")")
        scheduleRefresh()
        return ok
    }

    func setMode(_ id: CGDirectDisplayID, _ m: Mode) { setMode(id, width: m.width, height: m.height, hiDPI: m.hiDPI, refresh: m.refresh) }

    // MARK: Notch

    /// On a MacBook with a notch: the mode of the same width that stops below the notch (16:10).
    func notchFreeMode(_ id: CGDirectDisplayID) -> Mode? {
        guard CGDisplayIsBuiltin(id) != 0, let cur = CGDisplayCopyDisplayMode(id).map(Mode.init) else { return nil }
        let modes = allModes(id).map(\.0).filter { $0.width == cur.width && $0.hiDPI == cur.hiDPI }
        guard modes.contains(where: { abs(Double($0.height) - Double($0.width) / 1.6) > 2 }) else { return nil }
        return modes.first { abs(Double($0.height) - Double($0.width) / 1.6) <= 2 }
    }

    func notchHidden(_ id: CGDirectDisplayID) -> Bool {
        guard let cur = CGDisplayCopyDisplayMode(id).map(Mode.init) else { return false }
        return CGDisplayIsBuiltin(id) != 0 && abs(Double(cur.height) - Double(cur.width) / 1.6) <= 2
    }

    func setNotchHidden(_ id: CGDirectDisplayID, _ hide: Bool) {
        guard let cur = CGDisplayCopyDisplayMode(id).map(Mode.init) else { return }
        let modes = allModes(id).map(\.0).filter { $0.width == cur.width && $0.hiDPI == cur.hiDPI }
        let target = hide ? modes.first { abs(Double($0.height) - Double($0.width) / 1.6) <= 2 }
                          : modes.filter { abs(Double($0.height) - Double($0.width) / 1.6) > 2 }.max { $0.height < $1.height }
        if let t = target { setMode(id, width: t.width, height: t.height, hiDPI: t.hiDPI, refresh: cur.refresh) }
    }

    // MARK: Rotation and HDR

    func setRotation(_ id: CGDirectDisplayID, _ degrees: Int) {
        guard let mp = MonitorPanel.display(id) else { return }
        ObjC.setInt(mp, "setOrientation:", Int32(degrees))
        let uuid = displayUUID(id)
        if Prefs[uuid].protectRotation != nil { Prefs[uuid].protectRotation = degrees }
        log("Display \(systemName(id)): rotation \(degrees)°")
        scheduleRefresh()
    }

    func setHDR(_ id: CGDirectDisplayID, _ on: Bool) {
        guard let mp = MonitorPanel.display(id) else { return }
        ObjC.setBool(mp, "setPreferHDRModes:", on)
        log("Display \(systemName(id)): HDR \(on ? "on" : "off")")
        scheduleRefresh()
    }

    // MARK: Arrangement, mirroring and connection

    func setMain(_ id: CGDirectDisplayID) {
        let origin = CGDisplayBounds(id).origin
        var config: CGDisplayConfigRef?
        CGBeginDisplayConfiguration(&config)
        for d in list where d.active && d.mirrorOf == nil {
            let b = CGDisplayBounds(d.id).origin
            CGConfigureDisplayOrigin(config, d.id, Int32(b.x - origin.x), Int32(b.y - origin.y))
        }
        CGCompleteDisplayConfiguration(config, .permanently)
        scheduleRefresh()
    }

    /// Makes `id` show a copy of `master`, or stops mirroring when `master` is nil.
    func mirror(_ id: CGDirectDisplayID, of master: CGDirectDisplayID?) {
        var config: CGDisplayConfigRef?
        CGBeginDisplayConfiguration(&config)
        CGConfigureDisplayMirrorOfDisplay(config, id, master ?? kCGNullDirectDisplay)
        let r = CGCompleteDisplayConfiguration(config, .permanently)
        log("Display \(systemName(id)): mirror of \(master.map(systemName) ?? "nothing") (\(r == .success ? "ok" : "failed \(r.rawValue)"))")
        scheduleRefresh()
    }

    var canDisconnect: Bool { configureDisplayEnabled != nil }

    @discardableResult
    func setConnected(_ id: CGDirectDisplayID, _ on: Bool) -> Bool {
        guard let fn = configureDisplayEnabled else { return false }
        if !on {
            // Never switch off the last display that shows a desktop.
            let others = list.filter { $0.id != id && $0.active && $0.mirrorOf == nil }
            guard !others.isEmpty else { return false }
            disconnected[id] = display(id)?.name ?? systemName(id)
        }
        var config: CGDisplayConfigRef?
        CGBeginDisplayConfiguration(&config)
        let r = fn(config, id, on)
        let done = CGCompleteDisplayConfiguration(config, .forSession)
        if on { disconnected[id] = nil }
        log("Display \(id): \(on ? "connect" : "disconnect") (\(r == .success && done == .success ? "ok" : "failed"))")
        scheduleRefresh()
        return r == .success
    }

    func reconnectAll() { for id in disconnected.keys { setConnected(id, true) } }

    /// "Disconnect the built-in display while an external display is connected."
    private func handleAutoDisconnect() {
        let builtIn = list.first { $0.builtIn }?.id ?? disconnected.keys.first { CGDisplayIsBuiltin($0) != 0 }
        guard let b = builtIn else { return }
        let externals = list.filter { !$0.builtIn && !$0.virtual && $0.active }
        if Settings.autoDisconnectBuiltIn && !externals.isEmpty && disconnected[b] == nil && list.contains(where: { $0.id == b }) {
            autoDisconnected = setConnected(b, false)
        } else if autoDisconnected && (externals.isEmpty || !Settings.autoDisconnectBuiltIn) && disconnected[b] != nil {
            autoDisconnected = false
            setConnected(b, true)
        }
    }

    func applyAutoDisconnect() { handleAutoDisconnect() }

    // MARK: Keep awake

    func applyKeepAwake() {
        if Settings.keepAwake && awakeAssertion == 0 {
            IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                                        IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                        "DeskHelper keeps the displays awake" as CFString, &awakeAssertion)
        } else if !Settings.keepAwake && awakeAssertion != 0 {
            IOPMAssertionRelease(awakeAssertion); awakeAssertion = 0
        }
    }

    // MARK: Configuration protection

    func setProtect(_ id: CGDirectDisplayID, _ on: Bool) {
        let uuid = displayUUID(id)
        Prefs[uuid].protectMode = on ? CGDisplayCopyDisplayMode(id).map { ModeSpec(Mode($0)) } : nil
        Prefs[uuid].protectRotation = on ? Int(CGDisplayRotation(id)) : nil
    }

    /// If macOS changed a protected display's mode or rotation, put it back (after things settle).
    private func scheduleProtection() {
        protectWork?.cancel()
        let w = DispatchWorkItem { [self] in
            for d in list where d.active {
                let p = Prefs[d.uuid]
                if let spec = p.protectMode, let cur = d.current, !spec.matches(cur) {
                    log("Protection: restoring \(spec.width)×\(spec.height) on \(d.name)")
                    setMode(d.id, width: spec.width, height: spec.height, hiDPI: spec.hiDPI, refresh: spec.refresh, remember: false)
                }
                if let r = p.protectRotation, r != d.rotation, d.canRotate {
                    log("Protection: restoring rotation \(r)° on \(d.name)")
                    setRotation(d.id, r)
                }
            }
        }
        protectWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: w)
    }

    // MARK: Colour profiles

    struct Profile: Hashable { let name: String; let url: URL }
    private(set) lazy var profiles: [Profile] = loadProfiles()

    private func loadProfiles() -> [Profile] {
        final class Box { var list: [Profile] = [] }
        let box = Box()
        let ptr = Unmanaged.passUnretained(box).toOpaque()
        let options = [kColorSyncWaitForCacheReply.takeUnretainedValue(): kCFBooleanTrue] as CFDictionary
        ColorSyncIterateInstalledProfilesWithOptions({ info, user in
            guard let info = info as? [String: Any], let user else { return true }
            let cls = info[kColorSyncProfileClass.takeUnretainedValue() as String] as? String
            guard cls == (kColorSyncSigDisplayClass.takeUnretainedValue() as String),
                  let url = info[kColorSyncProfileURL.takeUnretainedValue() as String] as? URL else { return true }
            let name = info[kColorSyncProfileDescription.takeUnretainedValue() as String] as? String ?? url.deletingPathExtension().lastPathComponent
            Unmanaged<Box>.fromOpaque(user).takeUnretainedValue().list.append(Profile(name: name, url: url))
            return true
        }, nil, ptr, options, nil)
        var seen = Set<String>()
        return box.list.filter { seen.insert($0.name).inserted }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func currentProfile(_ id: CGDirectDisplayID) -> URL? {
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue(),
              let info = ColorSyncDeviceCopyDeviceInfo(kColorSyncDisplayDeviceClass.takeUnretainedValue(), uuid)?.takeRetainedValue() as? [String: Any]
        else { return nil }
        let defaultID = info[kColorSyncDeviceDefaultProfileID.takeUnretainedValue() as String] as? String ?? "1"
        if let custom = info[kColorSyncCustomProfiles.takeUnretainedValue() as String] as? [String: Any], let u = custom[defaultID] as? URL { return u }
        if let factory = info[kColorSyncFactoryProfiles.takeUnretainedValue() as String] as? [String: Any],
           let entry = factory[defaultID] as? [String: Any] {
            return entry[kColorSyncDeviceProfileURL.takeUnretainedValue() as String] as? URL
        }
        return nil
    }

    func setProfile(_ id: CGDirectDisplayID, _ url: URL) {
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else { return }
        let info: [CFString: Any] = [
            kColorSyncDeviceDefaultProfileID.takeUnretainedValue(): url as CFURL,
            kColorSyncProfileUserScope.takeUnretainedValue(): kCFPreferencesCurrentUser,
        ]
        let ok = ColorSyncDeviceSetCustomProfiles(kColorSyncDisplayDeviceClass.takeUnretainedValue(), uuid, info as CFDictionary)
        log("Display \(systemName(id)): colour profile \(url.lastPathComponent) \(ok ? "set" : "failed")")
        // The new profile brings a new colour table, so software adjustments are applied again.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { Brightness.shared.recaptureTables() }
    }

    // MARK: Information

    func details(_ id: CGDirectDisplayID) -> [(String, String)] {
        let size = CGDisplayScreenSize(id)
        let mode = CGDisplayCopyDisplayMode(id).map(Mode.init)
        var rows: [(String, String)] = [
            ("Name", systemName(id)),
            ("Display ID", "\(id)"),
            ("UUID", displayUUID(id)),
            ("Vendor / model / serial", "\(CGDisplayVendorNumber(id)) / \(CGDisplayModelNumber(id)) / \(CGDisplaySerialNumber(id))"),
            ("Type", CGDisplayIsBuiltin(id) != 0 ? "Built-in" : CGDisplayVendorNumber(id) == virtualVendorID ? "Virtual (DeskHelper)" : "External"),
            ("Physical size", size.width > 0 ? String(format: "%.0f × %.0f mm (%.1f\")", size.width, size.height, hypot(size.width, size.height) / 25.4) : "Unknown"),
        ]
        if let m = mode {
            rows.append(("Looks like", "\(m.width) × \(m.height) at \(m.refreshTitle)"))
            rows.append(("Pixels", "\(m.pixelWidth) × \(m.pixelHeight)\(m.hiDPI ? " (HiDPI)" : "")"))
        }
        rows.append(("DDC control", DDC.shared.available(id) ? "Yes" : "No"))
        if let e = DDC.shared.edid(id) { rows.append(("EDID", "\(e.count) bytes")) }
        return rows
    }

    func exportEDID(_ id: CGDirectDisplayID) {
        guard let edid = DDC.shared.edid(id) else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(systemName(id)) EDID.bin"
        panel.allowedContentTypes = [.data]
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url { try? edid.write(to: url) }
    }
}
