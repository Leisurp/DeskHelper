// All user settings, saved in ~/Library/Preferences/com.user.wintab.plist.
// The menu (main thread) writes them. The window features read them on the main thread;
// the mouse features read them on the scroll thread.

import Foundation

private let store = UserDefaults.standard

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

private func flag(_ key: String, _ fallback: Bool) -> Bool { store.object(forKey: key) as? Bool ?? fallback }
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

    // Apps where smoothing is off (bundle IDs). Main thread only.
    static var noSmoothApps: [String] = store.stringArray(forKey: "noSmoothApps") ?? [] {
        didSet { store.set(noSmoothApps, forKey: "noSmoothApps"); updateFrontApp() }
    }
}

/// The frontmost app's bundle ID (main thread only) and whether smoothing is off for it (read by the scroll thread).
var frontAppID: String?
var frontAppNoSmooth = false
func updateFrontApp() { frontAppNoSmooth = frontAppID.map { Settings.noSmoothApps.contains($0) } ?? false }
