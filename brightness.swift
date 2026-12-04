// Brightness and image adjustments for every display.
//
// One brightness slider per display uses the best hardware control there is:
//   - native (built-in and Apple displays, through Apple's DisplayServices)
//   - DDC/CI for other external monitors (ddc.swift)
// and, with "dim below the minimum", continues into software dimming at the bottom of the
// slider (colour table or a dark overlay), almost to black. Displays without hardware control
// (TVs without DDC, virtual displays, DisplayLink) use software dimming only.
//
// Software contrast, colour temperature and gamma use the display's colour table.
// Brightness sync makes the external displays follow the built-in display.
// The brightness and volume keys can control the display under the mouse pointer, with an
// on-screen display (OSD).

import AppKit
import CoreAudio
import AudioToolbox

// MARK: - DisplayServices (native brightness)

private let displayServicesLoaded = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_NOW) != nil
private typealias GetBrightnessFn = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
private typealias SetBrightnessFn = @convention(c) (CGDirectDisplayID, Float) -> Int32
private typealias CanBrightnessFn = @convention(c) (CGDirectDisplayID) -> Bool
private let dsGet = displayServicesLoaded ? privateSymbol("DisplayServicesGetBrightness", GetBrightnessFn.self) : nil
private let dsSet = displayServicesLoaded ? privateSymbol("DisplayServicesSetBrightness", SetBrightnessFn.self) : nil
private let dsCan = displayServicesLoaded ? privateSymbol("DisplayServicesCanChangeBrightness", CanBrightnessFn.self) : nil

/// The part of the combined slider that is software dimming.
private let softwarePart = 0.25
/// The lowest software brightness the slider goes to.
private let softwareFloor = 0.03

@MainActor
final class Brightness {
    static let shared = Brightness()
    private var originals: [CGDirectDisplayID: [[CGGammaValue]]] = [:]
    private var overlays: [CGDirectDisplayID: NSWindow] = [:]
    private var levels: [CGDirectDisplayID: Double] = [:]
    private var syncTimer: Timer?
    private var lastBuiltIn: Float = -1

    static func nativeSupported(_ id: CGDirectDisplayID) -> Bool {
        guard let can = dsCan, CGDisplayVendorNumber(id) != virtualVendorID else { return false }
        return can(id)
    }

    func start() {
        atexit { MainActor.assumeIsolated { if !Brightness.shared.originals.isEmpty { CGDisplayRestoreColorSyncSettings() } } }
        applySync()
    }

    enum Method: String { case native = "Native", ddc = "DDC", software = "Software" }

    /// Automatic: native, then DDC if the monitor reports its values, else software.
    /// A monitor that takes DDC commands without answering may ignore them, so it only uses
    /// DDC when the user picks "Hardware (DDC)".
    func method(_ id: CGDirectDisplayID) -> Method {
        let choice = Prefs[displayUUID(id)].control ?? .automatic
        if choice == .software { return .software }
        if Self.nativeSupported(id) { return .native }
        if DDC.shared.available(id) && (choice == .hardware || !DDC.shared.isWriteOnly(id)) { return .ddc }
        return .software
    }

    // MARK: Hardware brightness

    func hardware(_ id: CGDirectDisplayID) -> Double? {
        switch method(id) {
        case .native:
            var b: Float = 0
            return dsGet?(id, &b) == 0 ? Double(b) : nil
        case .ddc: return DDC.shared.fraction(id, .brightness)
        case .software: return nil
        }
    }

    private func setHardware(_ id: CGDirectDisplayID, _ v: Double) {
        switch method(id) {
        case .native: _ = dsSet?(id, Float(min(max(v, 0), 1)))
        case .ddc: DDC.shared.setFraction(id, .brightness, v)
        case .software: break
        }
    }

    // MARK: The brightness slider (0...1)

    func level(_ id: CGDirectDisplayID) -> Double {
        let p = Prefs[displayUUID(id)]
        if method(id) == .software { return p.software }
        if p.combined && p.software < 0.999 { return max(0, (p.software - softwareFloor) / (1 - softwareFloor)) * softwarePart }
        let h = hardware(id) ?? levels[id].map { p.combined ? max(0, ($0 - softwarePart) / (1 - softwarePart)) : $0 } ?? 1
        return p.combined ? softwarePart + h * (1 - softwarePart) : h
    }

    func setLevel(_ id: CGDirectDisplayID, _ v: Double) {
        let v = min(max(v, 0), 1)
        levels[id] = v
        let uuid = displayUUID(id)
        var p = Prefs[uuid]
        if method(id) == .software {
            p.software = max(v, softwareFloor)
        } else if p.combined {
            if v >= softwarePart {
                setHardware(id, (v - softwarePart) / (1 - softwarePart))
                p.software = 1
            } else {
                setHardware(id, 0)
                p.software = softwareFloor + (1 - softwareFloor) * (v / softwarePart)
            }
        } else {
            setHardware(id, v)
            p.software = 1
        }
        Prefs[uuid] = p
        applySoftware(id)
    }

    // MARK: Software adjustments (colour table or overlay)

    func update(_ id: CGDirectDisplayID, _ change: (inout DisplayPrefs) -> Void) {
        let uuid = displayUUID(id)
        var p = Prefs[uuid]
        let oldMethod = p.dimMethod
        change(&p)
        Prefs[uuid] = p
        if oldMethod != p.dimMethod { restoreTable(id) }
        applySoftware(id)
    }

    func applySoftware(_ id: CGDirectDisplayID) {
        let p = Prefs[displayUUID(id)]
        let tableBrightness = p.dimMethod == .colorTable ? p.software : 1
        let overlayAlpha = p.dimMethod == .overlay ? 1 - p.software : 0
        setOverlay(id, alpha: overlayAlpha)
        if !usesTable(p) {
            restoreTable(id)
            return
        }
        guard let orig = original(id) else { return }
        let t = p.temperature
        // Warm takes away blue (and some green); cool takes away red.
        let gains = t >= 0 ? [1, 1 - 0.18 * t, 1 - 0.45 * t] : [1 + 0.4 * t, 1 + 0.1 * t, 1.0]
        var out = orig
        for c in 0..<3 {
            for i in 0..<orig[c].count {
                var v = Double(orig[c][i])
                v = (v - 0.5) * p.contrast + 0.5
                v = pow(min(max(v, 0), 1), p.gamma)
                v *= tableBrightness * gains[c]
                out[c][i] = CGGammaValue(min(max(v, 0), 1))
            }
        }
        let n = UInt32(out[0].count)
        CGSetDisplayTransferByTable(id, n, out[0], out[1], out[2])
    }

    private func usesTable(_ p: DisplayPrefs) -> Bool {
        (p.dimMethod == .colorTable && p.software < 0.999) || abs(p.contrast - 1) > 0.001 || abs(p.temperature) > 0.001 || abs(p.gamma - 1) > 0.001
    }

    private func original(_ id: CGDirectDisplayID) -> [[CGGammaValue]]? {
        if let o = originals[id] { return o }
        let cap = Int(max(CGDisplayGammaTableCapacity(id), 256))
        var r = [CGGammaValue](repeating: 0, count: cap), g = r, b = r
        var count: UInt32 = 0
        guard CGGetDisplayTransferByTable(id, UInt32(cap), &r, &g, &b, &count) == .success, count > 0 else { return nil }
        let o = [Array(r.prefix(Int(count))), Array(g.prefix(Int(count))), Array(b.prefix(Int(count)))]
        originals[id] = o
        return o
    }

    private func restoreTable(_ id: CGDirectDisplayID) {
        guard let o = originals[id] else { return }
        CGSetDisplayTransferByTable(id, UInt32(o[0].count), o[0], o[1], o[2])
    }

    /// Colour tables are reset by macOS when displays change, and the profile sets a new one.
    /// Start again from the system's own tables, then put our adjustments back.
    func recaptureTables() {
        // Leave the colour tables alone if DeskHelper never changed them (another app may own them).
        let needed = Displays.shared.list.contains { usesTable(Prefs[$0.uuid]) }
        guard needed || !originals.isEmpty else { return }
        CGDisplayRestoreColorSyncSettings()
        originals.removeAll()
        for d in Displays.shared.list { applySoftware(d.id) }
    }

    func displaysChanged() {
        let ids = Set(Displays.shared.list.map(\.id))
        for (id, w) in overlays where !ids.contains(id) { w.orderOut(nil); overlays[id] = nil }
        recaptureTables()
        XDR.shared.displaysChanged()
    }

    private func setOverlay(_ id: CGDirectDisplayID, alpha: Double) {
        guard alpha > 0.001, let scr = screen(for: id) else {
            overlays[id]?.orderOut(nil); overlays[id] = nil; return
        }
        let w = overlays[id] ?? {
            let w = NSWindow(contentRect: scr.frame, styleMask: .borderless, backing: .buffered, defer: false)
            w.backgroundColor = .black
            w.isOpaque = false
            w.ignoresMouseEvents = true
            w.hasShadow = false
            w.level = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()))
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            w.sharingType = .none // not in screenshots or recordings
            w.isReleasedWhenClosed = false
            overlays[id] = w
            return w
        }()
        w.setFrame(scr.frame, display: false)
        w.alphaValue = alpha
        w.orderFrontRegardless()
    }

    // MARK: Brightness sync

    func applySync() {
        syncTimer?.invalidate(); syncTimer = nil
        guard Settings.syncBrightness else { return }
        let t = Timer(timeInterval: 0.5, repeats: true) { _ in MainActor.assumeIsolated { Brightness.shared.syncTick() } }
        t.tolerance = 0.2
        RunLoop.main.add(t, forMode: .common)
        syncTimer = t
    }

    private func syncTick() {
        var b: Float = 0
        guard let src = Displays.shared.list.first(where: { $0.builtIn })?.id, dsGet?(src, &b) == 0 else { return }
        guard abs(b - lastBuiltIn) > 0.004 else { return }
        lastBuiltIn = b
        for d in Displays.shared.list where d.id != src && Prefs[d.uuid].syncBrightness {
            let p = Prefs[d.uuid]
            setLevel(d.id, method(d.id) == .software || !p.combined ? Double(b) : softwarePart + Double(b) * (1 - softwarePart))
        }
        for f in Displays.shared.onChange { f() }
    }

    // MARK: Keys

    /// True if DeskHelper handles the brightness keys now. False lets macOS handle them
    /// (a native display under the pointer that is not dimmed in software).
    func handlesBrightnessKeys() -> Bool {
        if Settings.brightnessKeysAll { return true }
        guard let id = displayUnderPointer() else { return false }
        return !(method(id) == .native && Prefs[displayUUID(id)].software >= 0.999)
    }

    /// One brightness key press: the display under the pointer, or all displays.
    func brightnessKey(up: Bool, fine: Bool) -> Bool {
        guard handlesBrightnessKeys() else { return false }
        let targets = Settings.brightnessKeysAll
            ? Displays.shared.list.filter { $0.active && $0.mirrorOf == nil }.map(\.id)
            : displayUnderPointer().map { [$0] } ?? []
        let step = fine ? 1.0 / 64 : 1.0 / 16
        for id in targets {
            let v = level(id) + (up ? step : -step)
            setLevel(id, (v / step).rounded() * step)
            if Settings.showOSD { OSD.shared.show(symbol: "sun.max.fill", value: level(id), on: id) }
        }
        for f in Displays.shared.onChange { f() }
        return true
    }

    func displayUnderPointer() -> CGDirectDisplayID? {
        let p = NSEvent.mouseLocation
        let s = NSScreen.screens.first { NSMouseInRect(p, $0.frame, false) } ?? NSScreen.main
        return (s?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }
}

// MARK: - Display volume (DDC)

@MainActor
enum DisplayVolume {
    static var muted: [CGDirectDisplayID: Bool] = [:]

    /// The display whose speakers are the current sound output, if macOS can't set their volume.
    static func target() -> CGDirectDisplayID? {
        let dev = currentOutput()
        var a = prop(kAudioDevicePropertyTransportType), t: UInt32 = 0, size = UInt32(4)
        AudioObjectGetPropertyData(dev, &a, 0, nil, &size, &t)
        guard t == kAudioDeviceTransportTypeDisplayPort || t == kAudioDeviceTransportTypeHDMI else { return nil }
        var v = prop(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioObjectPropertyScopeOutput)
        var settable: DarwinBoolean = false
        if AudioObjectHasProperty(dev, &v), AudioObjectIsPropertySettable(dev, &v, &settable) == noErr, settable.boolValue { return nil }
        let devName = name(dev)
        let ddc = Displays.shared.list.filter { DDC.shared.available($0.id) }
        return ddc.first { devName.localizedCaseInsensitiveContains($0.name) || $0.name.localizedCaseInsensitiveContains(devName) }?.id
            ?? (ddc.count == 1 ? ddc[0].id : nil)
    }

    static func key(_ key: Int) -> Bool {
        guard let id = target() else { return false }
        let step = 1.0 / 16
        if key == NX_KEYTYPE_MUTE {
            let m = !(muted[id] ?? false)
            muted[id] = m
            DDC.shared.set(id, .mute, m ? 1 : 2)
            if Settings.showOSD { OSD.shared.show(symbol: m ? "speaker.slash.fill" : "speaker.wave.2.fill", value: m ? 0 : DDC.shared.fraction(id, .volume) ?? 0.5, on: id) }
            return true
        }
        let cur = DDC.shared.fraction(id, .volume) ?? 0.5
        let v = min(max(((cur + (key == NX_KEYTYPE_SOUND_UP ? step : -step)) / step).rounded() * step, 0), 1)
        if muted[id] == true { muted[id] = false; DDC.shared.set(id, .mute, 2) }
        DDC.shared.setFraction(id, .volume, v)
        if Settings.showOSD { OSD.shared.show(symbol: v == 0 ? "speaker.fill" : "speaker.wave.2.fill", value: v, on: id) }
        return true
    }
}

// MARK: - Media key hook

let NX_KEYTYPE_SOUND_UP = 0, NX_KEYTYPE_SOUND_DOWN = 1, NX_KEYTYPE_BRIGHTNESS_UP = 2, NX_KEYTYPE_BRIGHTNESS_DOWN = 3, NX_KEYTYPE_MUTE = 7
var mediaTap: CFMachPort?

/// Listens for the brightness and volume keys (macOS sends them as "system defined" events).
@MainActor func installMediaKeyTap() -> Bool {
    if mediaTap != nil { return true }
    let mask = CGEventMask(1 << 14) // NX_SYSDEFINED
    guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                    eventsOfInterest: mask, callback: { _, type, event, _ in
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let mediaTap { CGEvent.tapEnable(tap: mediaTap, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        guard type.rawValue == 14, let ns = NSEvent(cgEvent: event), ns.subtype.rawValue == 8 else { return Unmanaged.passUnretained(event) }
        let key = (ns.data1 & 0xFFFF0000) >> 16
        let down = ((ns.data1 & 0xFF00) >> 8) == 0xA
        let fine = ns.modifierFlags.contains(.option) && ns.modifierFlags.contains(.shift)
        let handled = MainActor.assumeIsolated { () -> Bool in
            switch key {
            case NX_KEYTYPE_BRIGHTNESS_UP, NX_KEYTYPE_BRIGHTNESS_DOWN:
                guard Settings.brightnessKeys else { return false }
                if !down { return Brightness.shared.handlesBrightnessKeys() }
                return Brightness.shared.brightnessKey(up: key == NX_KEYTYPE_BRIGHTNESS_UP, fine: fine)
            case NX_KEYTYPE_SOUND_UP, NX_KEYTYPE_SOUND_DOWN, NX_KEYTYPE_MUTE:
                guard Settings.volumeKeys else { return false }
                if !down { return DisplayVolume.target() != nil }
                return DisplayVolume.key(key)
            default:
                return false
            }
        }
        return handled ? nil : Unmanaged.passUnretained(event)
    }, userInfo: nil) else { return false }
    mediaTap = t
    CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, t, 0), .commonModes)
    CGEvent.tapEnable(tap: t, enable: true)
    return true
}

// MARK: - On-screen display

@MainActor
final class OSD {
    static let shared = OSD()
    private var panel: NSPanel?
    private var icon = NSImageView()
    private var bar = NSView()
    private var fill = NSView()
    private var hide: DispatchWorkItem?

    func show(symbol: String, value: Double, on id: CGDirectDisplayID) {
        guard let scr = screen(for: id) ?? NSScreen.main else { return }
        let size = CGSize(width: 240, height: 54)
        let p = panel ?? build(size)
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 18, weight: .semibold))
        fill.frame = CGRect(x: 0, y: 0, width: bar.bounds.width * min(max(value, 0), 1), height: bar.bounds.height)
        let f = scr.visibleFrame
        p.setFrameOrigin(CGPoint(x: f.midX - size.width / 2, y: f.minY + 90))
        p.alphaValue = 1
        p.orderFrontRegardless()
        hide?.cancel()
        let w = DispatchWorkItem { NSAnimationContext.runAnimationGroup { $0.duration = 0.3; p.animator().alphaValue = 0 } }
        hide = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.3, execute: w)
    }

    private func build(_ size: CGSize) -> NSPanel {
        let p = makeOverlayPanel(level: .screenSaver)
        p.ignoresMouseEvents = true
        p.setContentSize(size)
        let bg = darkBackground(size, radius: 14)
        p.contentView = bg
        icon.frame = CGRect(x: 14, y: 13, width: 28, height: 28)
        icon.contentTintColor = .white
        bg.addSubview(icon)
        bar.frame = CGRect(x: 54, y: 23, width: size.width - 72, height: 8)
        bar.wantsLayer = true
        bar.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.25).cgColor
        bar.layer?.cornerRadius = 4
        fill.wantsLayer = true
        fill.layer?.backgroundColor = NSColor.white.cgColor
        fill.layer?.cornerRadius = 4
        bar.addSubview(fill)
        bg.addSubview(bar)
        panel = p
        return p
    }
}
