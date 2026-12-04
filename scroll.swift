// Mouse features: wheel reversal, smooth scrolling, hold keys and button actions for external mice.
// Trackpads keep plain macOS behaviour (Natural scrolling, no smoothing).
//
// Telling a mouse wheel from a trackpad: trackpads (and the Magic Mouse touch surface)
// always tag their scroll events with a gesture phase or momentum phase; a mouse wheel
// never does. So: no phase + no momentum = a wheel. This works for every mouse brand
// and connection (USB, Bluetooth, 2.4 GHz) without any device list.
//
// The event tap only wakes for scroll events and the extra mouse buttons, and the
// smoothing timer runs only while a scroll is moving. It costs nothing while idle.
// It needs Accessibility permission (System Settings > Privacy & Security).

import Foundation
import ApplicationServices

/// Marks events that we post ourselves, so the tap lets them through untouched.
let syntheticMarker: Int64 = 0x4448_5350 // "DHSP"

/// Mirrors the system setting. We reverse wheels only while Natural scrolling is on,
/// so the wheel is always the opposite of the trackpad.
var naturalScrolling = true
var scrollTap: CFMachPort?

func refreshNaturalScrolling() {
    CFPreferencesAppSynchronize(kCFPreferencesAnyApplication)
    let v = CFPreferencesCopyAppValue("com.apple.swipescrolldirection" as CFString, kCFPreferencesAnyApplication)
    naturalScrolling = (v as? Bool) ?? true // macOS default (key absent) is Natural
}

/// True for a mouse-wheel event, false for trackpad / Magic Mouse gestures.
func isWheelEvent(_ e: CGEvent) -> Bool {
    e.getIntegerValueField(.scrollWheelEventScrollPhase) == 0 &&
    e.getIntegerValueField(.scrollWheelEventMomentumPhase) == 0
}

// MARK: - Rewriting an event in place (used when smoothing is off)

struct AxisDelta {
    var line: Int64, fixed: Double, point: Int64
    var isZero: Bool { line == 0 && fixed == 0 && point == 0 }
    static let zero = AxisDelta(line: 0, fixed: 0, point: 0)
    func scaled(_ m: Double) -> AxisDelta {
        AxisDelta(line: Int64((Double(line) * m).rounded()), fixed: fixed * m, point: Int64((Double(point) * m).rounded()))
    }
}

private let axis1Fields: (CGEventField, CGEventField, CGEventField) =
    (.scrollWheelEventDeltaAxis1, .scrollWheelEventFixedPtDeltaAxis1, .scrollWheelEventPointDeltaAxis1)
private let axis2Fields: (CGEventField, CGEventField, CGEventField) =
    (.scrollWheelEventDeltaAxis2, .scrollWheelEventFixedPtDeltaAxis2, .scrollWheelEventPointDeltaAxis2)

func readAxis(_ e: CGEvent, _ f: (CGEventField, CGEventField, CGEventField)) -> AxisDelta {
    AxisDelta(line: e.getIntegerValueField(f.0), fixed: e.getDoubleValueField(f.1), point: e.getIntegerValueField(f.2))
}
func writeAxis(_ e: CGEvent, _ f: (CGEventField, CGEventField, CGEventField), _ d: AxisDelta) {
    // Order matters: writing the line field can recalculate the other two.
    e.setIntegerValueField(f.0, value: d.line)
    e.setDoubleValueField(f.1, value: d.fixed)
    e.setIntegerValueField(f.2, value: d.point)
}

/// Multiplies each axis (reverse = -1, fast = 3, ...) and can move vertical scrolling to horizontal.
func rewriteScroll(_ e: CGEvent, vertical vm: Double, horizontal hm: Double, sideways: Bool) {
    var v = readAxis(e, axis1Fields).scaled(vm)
    var h = readAxis(e, axis2Fields).scaled(hm)
    if sideways && h.isZero { h = v; v = .zero }
    writeAxis(e, axis1Fields, v)
    writeAxis(e, axis2Fields, h)
}

/// Kept for the self-test: plain reversal of both axes.
func reverseScroll(_ e: CGEvent) { rewriteScroll(e, vertical: -1, horizontal: -1, sideways: false) }

// MARK: - Smooth scrolling

/// One axis of the smoothing animation. Each frame moves a fixed fraction of the
/// distance still to go (exponential ease-out), and carries pixel fractions forward.
struct SmoothAxis {
    var remaining = 0.0
    var carry = 0.0
    var idle: Bool { remaining == 0 }

    mutating func add(_ px: Double) {
        guard px != 0 else { return }
        if remaining != 0 && (px > 0) != (remaining > 0) { remaining = 0; carry = 0 } // direction changed: stop at once
        remaining += px
    }

    /// Pixels to post this frame.
    mutating func next(alpha: Double) -> Int32 {
        guard remaining != 0 else { return 0 }
        if abs(remaining) < 0.5 {
            let out = (remaining + carry).rounded()
            remaining = 0; carry = 0
            return Int32(out)
        }
        let move = remaining * alpha
        remaining -= move
        let total = move + carry
        let out = total.rounded(.towardZero)
        carry = total - out
        return Int32(out)
    }
}

/// Fraction of the remaining distance to move in one frame.
func smoothingAlpha(tau: Double, dt: Double) -> Double { 1 - exp(-dt / tau) }

let frameInterval = 1.0 / 120
var smoothY = SmoothAxis(), smoothX = SmoothAxis()
var smoothTimer: CFRunLoopTimer?
var smoothFlags: CGEventFlags = []
var smoothFrames = 0

/// Starts the frame timer on the current (tap) thread. It stops itself when the scroll settles.
func startSmoothing() {
    guard smoothTimer == nil else { return }
    smoothFrames = 0
    let t = CFRunLoopTimerCreateWithHandler(kCFAllocatorDefault, CFAbsoluteTimeGetCurrent(), frameInterval, 0, 0) { _ in
        smoothingFrame()
    }
    CFRunLoopAddTimer(CFRunLoopGetCurrent(), t, .commonModes)
    smoothTimer = t
}

func smoothingFrame() {
    let a = smoothingAlpha(tau: Settings.smoothness.tau, dt: frameInterval)
    let dy = smoothY.next(alpha: a), dx = smoothX.next(alpha: a)
    let gesture = Settings.simulateTrackpad
    if dy != 0 || dx != 0 {
        postScroll(dy: dy, dx: dx, phase: gesture ? (smoothFrames == 0 ? 1 : 2) : 0) // 1 = began, 2 = changed
        smoothFrames += 1
    }
    if smoothY.idle && smoothX.idle {
        if gesture && smoothFrames > 0 { postScroll(dy: 0, dx: 0, phase: 4) } // 4 = ended
        if let t = smoothTimer { CFRunLoopTimerInvalidate(t) }
        smoothTimer = nil
    }
}

func postScroll(dy: Int32, dx: Int32, phase: Int64) {
    guard let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: dy, wheel2: dx, wheel3: 0) else { return }
    e.flags = smoothFlags
    if let here = CGEvent(source: nil)?.location { e.location = here } // scroll the window under the pointer now
    e.setIntegerValueField(.eventSourceUserData, value: syntheticMarker)
    if phase != 0 { e.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase) }
    e.post(tap: .cgSessionEventTap)
}

// MARK: - Event handling

/// Uses the fractional (accelerated) line delta when there is one, else the whole-line delta.
func wheelLines(_ d: AxisDelta) -> Double { d.fixed != 0 ? d.fixed : Double(d.line) }

/// Returns nil when the event is swallowed (smoothing posts its own events instead).
func handleScroll(_ e: CGEvent) -> Unmanaged<CGEvent>? {
    let pass = Unmanaged.passUnretained(e)
    if e.getIntegerValueField(.eventSourceUserData) == syntheticMarker { return pass }
    guard isWheelEvent(e) else { return pass } // trackpad: leave alone

    let flags = e.flags
    let fast = Settings.holdFast && flags.contains(.maskAlternate)
    let sideways = Settings.holdSideways && flags.contains(.maskShift)
    let noSmooth = Settings.holdNoSmooth && flags.contains(.maskCommand)
    let scale = fast ? Settings.fastSpeed.multiplier : 1
    let vm = (Settings.reverseVertical && naturalScrolling ? -1.0 : 1.0) * scale
    let hm = (Settings.reverseHorizontal && naturalScrolling ? -1.0 : 1.0) * scale

    var y = wheelLines(readAxis(e, axis1Fields)) * vm
    var x = wheelLines(readAxis(e, axis2Fields)) * hm
    if sideways && x == 0 { x = y; y = 0 }

    // Mice with free-spin / hi-res wheels already send smooth (continuous) events: don't smooth twice.
    let continuous = e.getIntegerValueField(.scrollWheelEventIsContinuous) != 0
    let horizontalOnly = x != 0 && y == 0
    let smooth = !continuous && !noSmooth && !frontAppNoSmooth &&
        (horizontalOnly ? Settings.smoothHorizontal : Settings.smoothVertical)

    if smooth {
        let px = Settings.distance.pixelsPerLine
        smoothY.add(y * px)
        smoothX.add(x * px)
        smoothFlags = fast ? flags.subtracting(.maskAlternate) : flags
        startSmoothing()
        return nil
    }
    rewriteScroll(e, vertical: vm, horizontal: hm, sideways: sideways)
    return pass
}

func buttonAction(for button: Int64) -> ButtonAction {
    switch button {
    case 2: return Settings.buttonMiddle
    case 3: return Settings.button4
    case 4: return Settings.button5
    default: return .none
    }
}

func handleButton(_ type: CGEventType, _ e: CGEvent) -> Unmanaged<CGEvent>? {
    let action = buttonAction(for: e.getIntegerValueField(.mouseEventButtonNumber))
    guard action != .none else { return Unmanaged.passUnretained(e) }
    if type == .otherMouseDown { DispatchQueue.main.async { runButtonAction(action) } }
    return nil // the app under the pointer never sees a bound button
}

let tapCallback: CGEventTapCallBack = { _, type, event, _ in
    switch type {
    case .tapDisabledByTimeout, .tapDisabledByUserInput:
        // macOS turns a tap off if it is ever slow. Turn it straight back on.
        if let t = scrollTap { CGEvent.tapEnable(tap: t, enable: true) }
        return Unmanaged.passUnretained(event)
    case .scrollWheel:
        return handleScroll(event)
    case .otherMouseDown, .otherMouseUp:
        return handleButton(type, event)
    default:
        return Unmanaged.passUnretained(event)
    }
}

/// Runs the event tap on its own thread, so audio or menu work on the main thread can never delay a scroll.
func startMouseFeatures() {
    refreshNaturalScrolling()
    let thread = Thread {
        var waiting = false
        let mask = [CGEventType.scrollWheel, .otherMouseDown, .otherMouseUp]
            .reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << CGEventMask($1.rawValue)) }
        while true {
            guard AXIsProcessTrusted() else { // main.swift asks for the permission
                if !waiting { waiting = true; log("Mouse features waiting for Accessibility permission") }
                Thread.sleep(forTimeInterval: 5)
                continue
            }
            waiting = false
            guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                                              options: .defaultTap, eventsOfInterest: mask,
                                              callback: tapCallback, userInfo: nil) else {
                Thread.sleep(forTimeInterval: 5)
                continue
            }
            scrollTap = tap
            let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
            CFRunLoopAddSource(CFRunLoopGetCurrent(), src, .commonModes)
            CGEvent.tapEnable(tap: tap, enable: true)
            log("Mouse features active (external wheels reversed + smoothed, trackpad untouched)")
            CFRunLoopRun() // returns only if the tap is invalidated
            scrollTap = nil
            log("Mouse tap stopped, restarting it")
            Thread.sleep(forTimeInterval: 5)
        }
    }
    thread.qualityOfService = .userInteractive
    thread.start()
}

/// Called from the main poll timer: follow the system setting and keep the tap alive.
func checkScrollTap() {
    refreshNaturalScrolling()
    guard let t = scrollTap, !CGEvent.tapIsEnabled(tap: t) else { return }
    if AXIsProcessTrusted() {
        CGEvent.tapEnable(tap: t, enable: true)
    } else {
        CFMachPortInvalidate(t) // permission was removed: the tap thread goes back to waiting
    }
}
