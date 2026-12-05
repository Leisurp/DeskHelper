// All user settings, saved in ~/Library/Preferences/com.user.deskhelper.plist.
// The settings panel (main thread) writes them. The window and display features read them on the
// main thread; the mouse features read them on the scroll thread.
// Per-display settings and virtual displays are kept as JSON by displays.swift and virtual.swift.

import Foundation

/// The app was called WinTab before. On the first run as DeskHelper, copy the old settings across.
private let store: UserDefaults = {
    let s = UserDefaults.standard
    if Bundle.main.bundleIdentifier == "com.user.deskhelper", !s.bool(forKey: "migratedFromWinTab") {
        for (k, v) in s.persistentDomain(forName: "com.user.wintab") ?? [:] where s.object(forKey: k) == nil {
            s.set(v, forKey: k)
        }
        s.set(true, forKey: "migratedFromWinTab")
    }
    return s
}()

enum Smoothness: String, CaseIterable {
    case short, medium, long
    var title: String { rawValue.capitalized }
    /// Easing time constant in seconds. One wheel notch settles in about 4.5 × tau.
    var tau: Double {
        switch self { case .short: return 0.035; case .medium: return 0.065; case .long: return 0.11 }
    }
}

enum ScrollDistance: String, CaseIterable {
    case small, medium, large
    var title: String { rawValue.capitalized }
    /// Pixels moved for one wheel line (macOS speeds this up when the wheel spins fast).
    var pixelsPerLine: Double {
        switch self { case .small: return 25; case .medium: return 40; case .large: return 60 }
    }
}

enum FastSpeed: String, CaseIterable {
    case x2, x3, x5
    var title: String { "\(Int(multiplier))× faster" }
    var multiplier: Double {
        switch self { case .x2: return 2; case .x3: return 3; case .x5: return 5 }
    }
}

enum ButtonAction: String, CaseIterable {
    case none, back, forward, missionControl, appWindows, showDesktop
    var title: String {
        switch self {
        case .none: return "Normal (no change)"
        case .back: return "Back"
        case .forward: return "Forward"
        case .missionControl: return "Mission Control"
        case .appWindows: return "App windows (App Exposé)"
        case .showDesktop: return "Show desktop"
        }
    }
}

enum Corner: String, CaseIterable {
    case topLeft, topRight, bottomLeft, bottomRight
    var title: String {
        switch self {
        case .topLeft: return "Top left"
        case .topRight: return "Top right"
        case .bottomLeft: return "Bottom left"
        case .bottomRight: return "Bottom right"
        }
    }
}

enum FPSSource: String, CaseIterable {
    case display, frontWindow
    var title: String { self == .display ? "Everything on the display" : "Front window only" }
}

enum OverlaySize: String, CaseIterable {
    case small, medium, large
    var title: String { rawValue.capitalized }
    var points: Double {
        switch self { case .small: return 11; case .medium: return 14; case .large: return 18 }
    }
}

private func flag(_ key: String, _ fallback: Bool) -> Bool { store.object(forKey: key) as? Bool ?? fallback }
private func number(_ key: String, _ fallback: Double) -> Double { store.object(forKey: key) as? Double ?? fallback }
private func choice<T: RawRepresentable>(_ key: String, _ fallback: T) -> T where T.RawValue == String {
    store.string(forKey: key).flatMap(T.init(rawValue:)) ?? fallback
}

enum Settings {
    // Windows
    static var cmdTab = flag("cmdTab", true) { didSet { store.set(cmdTab, forKey: "cmdTab") } }
    static var showMinimised = flag("showMinimised", true) { didSet { store.set(showMinimised, forKey: "showMinimised") } }
    static var snapGroups = flag("snapGroups", true) { didSet { store.set(snapGroups, forKey: "snapGroups") } }
    static var snapLayouts = flag("snapLayouts", true) { didSet { store.set(snapLayouts, forKey: "snapLayouts") } }
    static var snapAssist = flag("snapAssist", true) { didSet { store.set(snapAssist, forKey: "snapAssist") } }

    // Headset
    static var headsetSwitch = flag("headsetSwitch", true) { didSet { store.set(headsetSwitch, forKey: "headsetSwitch") } }

    // Mouse wheel
    static var reverseVertical = flag("reverseVertical", true) { didSet { store.set(reverseVertical, forKey: "reverseVertical") } }
    static var reverseHorizontal = flag("reverseHorizontal", true) { didSet { store.set(reverseHorizontal, forKey: "reverseHorizontal") } }
    static var smoothVertical = flag("smoothVertical", true) { didSet { store.set(smoothVertical, forKey: "smoothVertical") } }
    static var smoothHorizontal = flag("smoothHorizontal", true) { didSet { store.set(smoothHorizontal, forKey: "smoothHorizontal") } }

    // Hold keys
    static var holdFast = flag("holdFast", true) { didSet { store.set(holdFast, forKey: "holdFast") } }
    static var holdSideways = flag("holdSideways", true) { didSet { store.set(holdSideways, forKey: "holdSideways") } }
    static var holdNoSmooth = flag("holdNoSmooth", true) { didSet { store.set(holdNoSmooth, forKey: "holdNoSmooth") } }

    // More
    static var smoothness = choice("smoothness", Smoothness.medium) { didSet { store.set(smoothness.rawValue, forKey: "smoothness") } }
    static var distance = choice("distance", ScrollDistance.medium) { didSet { store.set(distance.rawValue, forKey: "distance") } }
    static var fastSpeed = choice("fastSpeed", FastSpeed.x3) { didSet { store.set(fastSpeed.rawValue, forKey: "fastSpeed") } }
    static var simulateTrackpad = flag("simulateTrackpad", false) { didSet { store.set(simulateTrackpad, forKey: "simulateTrackpad") } }

    // Mouse buttons (macOS numbers them 2 = middle, 3 = button 4, 4 = button 5)
    static var buttonMiddle = choice("buttonMiddle", ButtonAction.none) { didSet { store.set(buttonMiddle.rawValue, forKey: "buttonMiddle") } }
    static var button4 = choice("button4", ButtonAction.none) { didSet { store.set(button4.rawValue, forKey: "button4") } }
    static var button5 = choice("button5", ButtonAction.none) { didSet { store.set(button5.rawValue, forKey: "button5") } }

    // Keyboard keys for displays
    static var brightnessKeys = flag("brightnessKeys", true) { didSet { store.set(brightnessKeys, forKey: "brightnessKeys") } }
    static var brightnessKeysAll = flag("brightnessKeysAll", false) { didSet { store.set(brightnessKeysAll, forKey: "brightnessKeysAll") } }
    static var volumeKeys = flag("volumeKeys", true) { didSet { store.set(volumeKeys, forKey: "volumeKeys") } }
    static var showOSD = flag("showOSD", true) { didSet { store.set(showOSD, forKey: "showOSD") } }
    static var fpsHotkey = flag("fpsHotkey", true) { didSet { store.set(fpsHotkey, forKey: "fpsHotkey") } }

    // Displays (all displays)
    static var syncBrightness = flag("syncBrightness", false) { didSet { store.set(syncBrightness, forKey: "syncBrightness") } }
    static var keepAwake = flag("keepAwake", false) { didSet { store.set(keepAwake, forKey: "keepAwake") } }
    static var autoDisconnectBuiltIn = flag("autoDisconnectBuiltIn", false) { didSet { store.set(autoDisconnectBuiltIn, forKey: "autoDisconnectBuiltIn") } }
    static var showAllModes = flag("showAllModes", false) { didSet { store.set(showAllModes, forKey: "showAllModes") } }

    // FPS overlay
    static var fpsOverlay = flag("fpsOverlay", false) { didSet { store.set(fpsOverlay, forKey: "fpsOverlay") } }
    static var fpsShowFPS = flag("fpsShowFPS", true) { didSet { store.set(fpsShowFPS, forKey: "fpsShowFPS") } }
    static var fpsShowAverage = flag("fpsShowAverage", false) { didSet { store.set(fpsShowAverage, forKey: "fpsShowAverage") } }
    static var fpsShowLows = flag("fpsShowLows", false) { didSet { store.set(fpsShowLows, forKey: "fpsShowLows") } }
    static var fpsShowFrameTime = flag("fpsShowFrameTime", false) { didSet { store.set(fpsShowFrameTime, forKey: "fpsShowFrameTime") } }
    static var fpsShowGraph = flag("fpsShowGraph", false) { didSet { store.set(fpsShowGraph, forKey: "fpsShowGraph") } }
    static var fpsShowRefresh = flag("fpsShowRefresh", false) { didSet { store.set(fpsShowRefresh, forKey: "fpsShowRefresh") } }
    static var fpsShowCPU = flag("fpsShowCPU", false) { didSet { store.set(fpsShowCPU, forKey: "fpsShowCPU") } }
    static var fpsShowGPU = flag("fpsShowGPU", false) { didSet { store.set(fpsShowGPU, forKey: "fpsShowGPU") } }
    static var fpsShowVRAM = flag("fpsShowVRAM", false) { didSet { store.set(fpsShowVRAM, forKey: "fpsShowVRAM") } }
    static var fpsShowRAM = flag("fpsShowRAM", false) { didSet { store.set(fpsShowRAM, forKey: "fpsShowRAM") } }
    static var fpsPosition = choice("fpsPosition", Corner.topRight) { didSet { store.set(fpsPosition.rawValue, forKey: "fpsPosition") } }
    static var fpsSource = choice("fpsSource", FPSSource.display) { didSet { store.set(fpsSource.rawValue, forKey: "fpsSource") } }
    static var fpsSize = choice("fpsSize", OverlaySize.medium) { didSet { store.set(fpsSize.rawValue, forKey: "fpsSize") } }
    static var fpsOpacity = number("fpsOpacity", 0.55) { didSet { store.set(fpsOpacity, forKey: "fpsOpacity") } }
    /// UUID of the display the overlay measures and sits on. Empty = the main display.
    static var fpsDisplay = store.string(forKey: "fpsDisplay") ?? "" { didSet { store.set(fpsDisplay, forKey: "fpsDisplay") } }

    // Settings panel: false = the dark dashboard (the default), true = the classic macOS forms.
    static var classicPanel = flag("classicPanel", false) { didSet { store.set(classicPanel, forKey: "classicPanel") } }

    // Apps where smoothing is off (bundle IDs). Main thread only.
    static var noSmoothApps: [String] = store.stringArray(forKey: "noSmoothApps") ?? [] {
        didSet { store.set(noSmoothApps, forKey: "noSmoothApps"); updateFrontApp() }
    }
}

/// The frontmost app's bundle ID (main thread only) and whether smoothing is off for it (read by the scroll thread).
var frontAppID: String?
var frontAppNoSmooth = false
func updateFrontApp() { frontAppNoSmooth = frontAppID.map { Settings.noSmoothApps.contains($0) } ?? false }
