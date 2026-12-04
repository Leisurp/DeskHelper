// Headset audio switching: moves the audio OUTPUT to the SteelSeries Arctis Nova 5
// when the headset powers on, and back to the built-in speakers when it powers off.
// The default INPUT (microphone) is never touched.
//
// The 2.4 GHz dongle stays plugged in, so macOS never sees the headset "disconnect".
// Instead, we ask the dongle every few seconds (one 64-byte HID packet) whether the
// headset is connected: reply byte[1] == 0x03 means on, 0x02 means off.

import Foundation
import IOKit.hid
import CoreAudio

let vendorID = 0x1038             // SteelSeries
let productIDs = [0x2232, 0x2253] // Arctis Nova 5 / Nova 5X dongle
let headsetName = "Arctis Nova 5"

// MARK: - CoreAudio helpers

func prop(_ sel: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(mSelector: sel, mScope: scope, mElement: kAudioObjectPropertyElementMain)
}

func allDevices() -> [AudioDeviceID] {
    var a = prop(kAudioHardwarePropertyDevices), size: UInt32 = 0
    AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size)
    var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
    AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size, &ids)
    return ids
}

func name(_ id: AudioDeviceID) -> String {
    var a = prop(kAudioObjectPropertyName), n: Unmanaged<CFString>?, size = UInt32(MemoryLayout<CFString?>.size)
    guard AudioObjectGetPropertyData(id, &a, 0, nil, &size, &n) == noErr, let s = n?.takeRetainedValue() else { return "" }
    return s as String
}

func hasOutput(_ id: AudioDeviceID) -> Bool {
    var a = prop(kAudioDevicePropertyStreams, kAudioObjectPropertyScopeOutput), size: UInt32 = 0
    AudioObjectGetPropertyDataSize(id, &a, 0, nil, &size)
    return size > 0
}

func isBuiltIn(_ id: AudioDeviceID) -> Bool {
    var a = prop(kAudioDevicePropertyTransportType), t: UInt32 = 0, size = UInt32(4)
    AudioObjectGetPropertyData(id, &a, 0, nil, &size, &t)
    return t == kAudioDeviceTransportTypeBuiltIn
}

func headsetDevice() -> AudioDeviceID? { allDevices().first { hasOutput($0) && name($0).contains(headsetName) } }
func speakerDevice() -> AudioDeviceID? { allDevices().first { hasOutput($0) && isBuiltIn($0) } }

func currentOutput() -> AudioDeviceID {
    var a = prop(kAudioHardwarePropertyDefaultOutputDevice), id: AudioDeviceID = 0, size = UInt32(4)
    AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size, &id)
    return id
}

@discardableResult
func setOutput(_ dev: AudioDeviceID) -> Bool {
    var id = dev, ok = true
    for sel in [kAudioHardwarePropertyDefaultOutputDevice, kAudioHardwarePropertyDefaultSystemOutputDevice] {
        var a = prop(sel)
        ok = AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, 4, &id) == noErr && ok
    }
    return ok
}

// MARK: - State

var headsetOn: Bool? = nil       // last applied state (nil = not yet known)
var missedPolls = 0              // polls sent since the last "headset on" reply
var onPending = false            // waiting out onDelay before switching to the headset
let onDelay: TimeInterval = 2

func apply(_ on: Bool) {
    guard Settings.headsetSwitch, on != headsetOn else { return }
    if on {
        guard let h = headsetDevice(), setOutput(h) else { return } // retry next tick
        log("Headset ON  -> output: \(name(h))")
    } else {
        // Only move away if we're actually on the headset (don't override a manual choice).
        if let h = headsetDevice(), currentOutput() == h {
            guard let s = speakerDevice(), setOutput(s) else { return }
            log("Headset OFF -> output: \(name(s))")
        }
    }
    headsetOn = on
}

// MARK: - HID

var dongle: IOHIDDevice?
let reportBuf = UnsafeMutablePointer<UInt8>.allocate(capacity: 64)
var hidManager: IOHIDManager?

let onReport: IOHIDReportCallback = { _, _, _, _, _, report, len in
    guard len >= 2, report[0] == 0xB0 else { return }
    if report[1] == 0x03 {
        missedPolls = 0
        // Give the headset time to finish powering up before switching to it.
        if headsetOn != true && !onPending {
            onPending = true
            DispatchQueue.main.asyncAfter(deadline: .now() + onDelay) {
                if onPending { onPending = false; apply(true) }
            }
        }
    } else if report[1] == 0x02 { onPending = false; apply(false) }
}

func startHeadsetWatcher() {
    let mgr = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
    IOHIDManagerSetDeviceMatchingMultiple(mgr, productIDs.map {
        [kIOHIDVendorIDKey: vendorID, kIOHIDProductIDKey: $0, kIOHIDPrimaryUsagePageKey: 0xFFC0] as CFDictionary
    } as CFArray)

    IOHIDManagerRegisterDeviceMatchingCallback(mgr, { _, _, _, dev in
        dongle = dev
        IOHIDDeviceRegisterInputReportCallback(dev, reportBuf, 64, onReport, nil)
        log("Dongle connected")
    }, nil)
    IOHIDManagerRegisterDeviceRemovalCallback(mgr, { _, _, _, dev in
        if dongle == dev { dongle = nil; log("Dongle removed"); apply(false) }
    }, nil)
    IOHIDManagerScheduleWithRunLoop(mgr, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue) // keeps working while the menu is open
    IOHIDManagerOpen(mgr, IOOptionBits(kIOHIDOptionsTypeNone))
    hidManager = mgr
}

/// Called from the main poll timer.
func pollHeadset() {
    guard let d = dongle else { return }
    // Two polls in a row with no "on" reply -> treat the headset as off.
    if missedPolls >= 2 { onPending = false; apply(false) }
    var pkt = [UInt8](repeating: 0, count: 64); pkt[0] = 0xB0
    if IOHIDDeviceSetReport(d, kIOHIDReportTypeOutput, 0, &pkt, pkt.count) == kIOReturnSuccess { missedPolls += 1 }
}
