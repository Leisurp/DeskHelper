// Checks the scroll logic on synthetic events. Run: ./selftest/run.sh
import Foundation
import CoreGraphics

func log(_ s: String) { print(s) }  // main.swift has the real one
var failures = 0
func check(_ ok: Bool, _ msg: String) { print(ok ? "PASS  \(msg)" : "FAIL  \(msg)"); if !ok { failures += 1 } }

func makeEvent(lines: Int32, pixels: Bool, phase: Int64 = 0, momentum: Int64 = 0) -> CGEvent {
    let e = CGEvent(scrollWheelEvent2Source: nil, units: pixels ? .pixel : .line,
                    wheelCount: 2, wheel1: lines, wheel2: lines * 2, wheel3: 0)!
    e.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
    e.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentum)
    return e
}

// 1. A classic notched wheel (line units, no phase) is a wheel and gets reversed.
let wheel = makeEvent(lines: 3, pixels: false)
let before = (wheel.getIntegerValueField(.scrollWheelEventDeltaAxis1),
              wheel.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1),
              wheel.getIntegerValueField(.scrollWheelEventPointDeltaAxis1),
              wheel.getIntegerValueField(.scrollWheelEventDeltaAxis2))
check(isWheelEvent(wheel), "line wheel event is detected as a wheel")
reverseScroll(wheel)
check(wheel.getIntegerValueField(.scrollWheelEventDeltaAxis1) == -before.0, "line delta axis1 \(before.0) -> \(wheel.getIntegerValueField(.scrollWheelEventDeltaAxis1))")
check(wheel.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1) == -before.1, "fixed delta axis1 \(before.1) -> \(wheel.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1))")
check(wheel.getIntegerValueField(.scrollWheelEventPointDeltaAxis1) == -before.2, "pixel delta axis1 \(before.2) -> \(wheel.getIntegerValueField(.scrollWheelEventPointDeltaAxis1))")
check(wheel.getIntegerValueField(.scrollWheelEventDeltaAxis2) == -before.3, "line delta axis2 (horizontal) \(before.3) -> \(wheel.getIntegerValueField(.scrollWheelEventDeltaAxis2))")
reverseScroll(wheel)
check(wheel.getIntegerValueField(.scrollWheelEventDeltaAxis1) == before.0 &&
      wheel.getIntegerValueField(.scrollWheelEventPointDeltaAxis1) == before.2, "reversing twice restores the original")

// 2. A smooth-scrolling mouse (pixel units, no phase) is also a wheel.
check(isWheelEvent(makeEvent(lines: 12, pixels: true)), "smooth (pixel) mouse wheel is detected as a wheel")

// 3. Trackpad / Magic Mouse gestures carry a phase and are left alone.
for (p, m, label) in [(Int64(1), Int64(0), "trackpad began"), (2, 0, "trackpad changed"), (4, 0, "trackpad ended"),
                      (128, 0, "trackpad may-begin"), (0, 1, "momentum begin"), (0, 2, "momentum continue"), (0, 3, "momentum end")] {
    check(!isWheelEvent(makeEvent(lines: 5, pixels: true, phase: p, momentum: m)), "\(label) is NOT treated as a wheel")
}

// 4. Hold keys: fast (x3) and sideways (vertical moves to horizontal), in place.
let f = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: 2, wheel2: 0, wheel3: 0)! // vertical only
let fy = f.getIntegerValueField(.scrollWheelEventPointDeltaAxis1)
rewriteScroll(f, vertical: -3, horizontal: -3, sideways: true)
check(f.getIntegerValueField(.scrollWheelEventDeltaAxis1) == 0 &&
      f.getIntegerValueField(.scrollWheelEventPointDeltaAxis2) == -3 * fy, "reverse + fast + sideways: \(fy) px vertical -> \(f.getIntegerValueField(.scrollWheelEventPointDeltaAxis2)) px horizontal")

// 5. Smoothing: one 40 px notch is posted in full, eased, and settles in time for each setting.
for s in Smoothness.allCases {
    var a = SmoothAxis(); a.add(40)
    let alpha = smoothingAlpha(tau: s.tau, dt: frameInterval)
    var sum = 0, frames = 0, first = 0
    while !a.idle && frames < 1000 { let d = Int(a.next(alpha: alpha)); if frames == 0 { first = d }; sum += d; frames += 1 }
    check(abs(sum - 40) <= 1 && first > 40 / frames, "\(s.title): 40 px -> \(sum) px in \(frames) frames (\(Int(Double(frames) * frameInterval * 1000)) ms), first frame \(first) px")
}
var neg = SmoothAxis(); neg.add(-40)
var negSum = 0; while !neg.idle { negSum += Int(neg.next(alpha: 0.2)) }
check(negSum == -40, "negative direction: -40 px -> \(negSum) px")
var turn = SmoothAxis(); turn.add(40); _ = turn.next(alpha: 0.2); turn.add(-10)
check(turn.remaining == -10, "direction change stops the old scroll at once")

// 6. Posted smooth events are pixel (continuous) events with our marker, so the tap skips them.
let posted = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 5, wheel2: 0, wheel3: 0)!
check(posted.getIntegerValueField(.scrollWheelEventIsContinuous) == 1, "posted pixel events are continuous")
posted.setIntegerValueField(.eventSourceUserData, value: syntheticMarker)
check(handleScroll(posted) != nil && posted.getIntegerValueField(.scrollWheelEventPointDeltaAxis1) == 5, "own events pass through the tap unchanged")

// 7. Full handler: wheel is swallowed for smoothing; trackpad is untouched.
Settings.smoothVertical = true
let w = makeEvent(lines: 1, pixels: false)
check(handleScroll(w) == nil && smoothY.remaining != 0, "wheel notch is smoothed (event swallowed, \(smoothY.remaining) px queued)")
let tp = makeEvent(lines: 5, pixels: true, phase: 2)
let tpBefore = tp.getIntegerValueField(.scrollWheelEventPointDeltaAxis1)
check(handleScroll(tp) != nil && tp.getIntegerValueField(.scrollWheelEventPointDeltaAxis1) == tpBefore, "trackpad event passes through unchanged")

// 8. Mouse button actions can reach the Dock.
check(coreDockSend != nil, "Mission Control / App Exposé / Show desktop trigger found")
check(buttonAction(for: 0) == .none && buttonAction(for: 1) == .none, "left and right buttons are never bound")

// 9. The real system setting can be read.
refreshNaturalScrolling()
print("info  natural scrolling is \(naturalScrolling ? "ON" : "OFF") on this Mac")

print(failures == 0 ? "\nAll checks passed." : "\n\(failures) check(s) failed.")
exit(failures == 0 ? 0 : 1)
