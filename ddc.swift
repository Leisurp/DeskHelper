// DDC/CI: hardware control of external monitors over the display cable (brightness, contrast,
// volume, mute, input source, colour gains, power). Apple Silicon only: each external display
// port has an IOAVService that can send I2C messages to the monitor.
//
// DDC is slow (each message takes tens of milliseconds) and some monitors drop messages,
// so all traffic runs on one background queue, and slider moves are merged so only the
// latest value is sent.

import Foundation
import IOKit
import CoreGraphics

@_silgen_name("IOAVServiceCreateWithService")
func IOAVServiceCreateWithService(_ allocator: CFAllocator?, _ service: io_service_t) -> Unmanaged<CFTypeRef>?
@_silgen_name("IOAVServiceReadI2C")
func IOAVServiceReadI2C(_ service: CFTypeRef, _ chip: UInt32, _ offset: UInt32, _ buffer: UnsafeMutableRawPointer, _ size: UInt32) -> IOReturn
@_silgen_name("IOAVServiceWriteI2C")
func IOAVServiceWriteI2C(_ service: CFTypeRef, _ chip: UInt32, _ dataAddress: UInt32, _ buffer: UnsafeMutableRawPointer, _ size: UInt32) -> IOReturn
@_silgen_name("IOAVServiceCopyEDID")
func IOAVServiceCopyEDID(_ service: CFTypeRef, _ edid: UnsafeMutablePointer<Unmanaged<CFData>?>) -> IOReturn

/// The standard VCP codes that DeskHelper uses.
enum VCP: UInt8 {
    case brightness = 0x10, contrast = 0x12, redGain = 0x16, greenGain = 0x18, blueGain = 0x1A
    case input = 0x60, volume = 0x62, mute = 0x8D, power = 0xD6
}

/// Common DDC input source values. Monitors differ, so the user can also send a custom value.
let ddcInputs: [(name: String, value: UInt16)] = [
    ("DisplayPort 1", 0x0F), ("DisplayPort 2", 0x10), ("HDMI 1", 0x11), ("HDMI 2", 0x12),
    ("USB-C", 0x1B), ("DVI 1", 0x03), ("DVI 2", 0x04), ("VGA", 0x01),
]

/// The parts of an EDID that identify a monitor.
struct EDIDID: Equatable {
    let vendor: UInt32, product: UInt32, serial: UInt32
    init?(_ d: Data) {
        guard d.count >= 16, d[0] == 0, d[1] == 0xFF else { return nil }
        vendor = UInt32(d[8]) << 8 | UInt32(d[9])
        product = UInt32(d[10]) | UInt32(d[11]) << 8
        serial = UInt32(d[12]) | UInt32(d[13]) << 8 | UInt32(d[14]) << 16 | UInt32(d[15]) << 24
    }
}

final class DDCService: @unchecked Sendable {
    let service: CFTypeRef
    let edid: Data?
    init(_ s: CFTypeRef, edid: Data?) { service = s; self.edid = edid }

    private static let chip: UInt32 = 0x37, host: UInt32 = 0x51

    /// Sends one DDC message. `body` starts with the opcode (0x01 read, 0x03 write).
    private func send(_ body: [UInt8]) -> Bool {
        var packet: [UInt8] = [0x80 | UInt8(body.count)] + body
        let seed: UInt8 = body.first == 0x03 ? 0x6E ^ 0x51 : 0x6E
        packet.append(packet.reduce(seed, ^))
        return packet.withUnsafeMutableBytes { IOAVServiceWriteI2C(service, Self.chip, Self.host, $0.baseAddress!, UInt32($0.count)) } == kIOReturnSuccess
    }

    /// Writes a VCP value. Sent twice, because some monitors miss the first message.
    @discardableResult
    func write(_ code: UInt8, _ value: UInt16) -> Bool {
        var ok = false
        for _ in 0..<2 {
            ok = send([0x03, code, UInt8(value >> 8), UInt8(value & 0xFF)]) || ok
            usleep(10_000)
        }
        return ok
    }

    enum ReadResult { case value(current: UInt16, max: UInt16), noReply, noWrite }

    /// Reads a VCP value. Asking is harmless: it never changes the monitor.
    /// `.noReply`: the monitor takes commands but does not answer (write-only DDC).
    /// `.noWrite`: the monitor does not take DDC commands at all.
    func query(_ code: UInt8) -> ReadResult {
        var wrote = false
        for _ in 0..<3 {
            var ok = false
            for _ in 0..<2 { ok = send([0x01, code]) || ok; usleep(10_000) }
            guard ok else { usleep(20_000); continue }
            wrote = true
            usleep(50_000)
            var reply = [UInt8](repeating: 0, count: 12)
            let r = reply.withUnsafeMutableBytes { IOAVServiceReadI2C(service, Self.chip, Self.host, $0.baseAddress!, UInt32($0.count)) }
            // Reply: [source, length, 0x02, result, code, type, max hi, max lo, cur hi, cur lo, checksum]
            if r == kIOReturnSuccess, reply[2] == 0x02, reply[3] == 0, reply[4] == code {
                return .value(current: UInt16(reply[8]) << 8 | UInt16(reply[9]), max: UInt16(reply[6]) << 8 | UInt16(reply[7]))
            }
            usleep(30_000)
        }
        return wrote ? .noReply : .noWrite
    }

    func read(_ code: UInt8) -> (current: UInt16, max: UInt16)? {
        if case let .value(c, m) = query(code) { return (c, m) }
        return nil
    }
}

/// Finds the DDC service of each external display and keeps the latest values it read or wrote.
final class DDC: @unchecked Sendable {
    static let shared = DDC()
    let queue = DispatchQueue(label: "deskhelper.ddc", qos: .userInitiated)
    private let lock = NSLock()
    private var services: [CGDirectDisplayID: DDCService] = [:]
    private var values: [CGDirectDisplayID: [UInt8: (current: UInt16, max: UInt16)]] = [:]
    private var pending: [String: UInt16] = [:]
    private var failed: Set<CGDirectDisplayID> = []
    private var writeOnly: Set<CGDirectDisplayID> = []
    private var uuids: [CGDirectDisplayID: String] = [:]

    /// Matches every external IOAVService to a display by the EDID's vendor, product and serial.
    func rescan(displays: [CGDirectDisplayID]) {
        #if arch(arm64)
        var found: [DDCService] = []
        var iter: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("DCPAVServiceProxy"), &iter) == KERN_SUCCESS else { return }
        while case let s = IOIteratorNext(iter), s != 0 {
            defer { IOObjectRelease(s) }
            let loc = IORegistryEntryCreateCFProperty(s, "Location" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String
            guard loc == "External", let av = IOAVServiceCreateWithService(kCFAllocatorDefault, s)?.takeRetainedValue() else { continue }
            var edid: Unmanaged<CFData>?
            let data = IOAVServiceCopyEDID(av, &edid) == kIOReturnSuccess ? edid?.takeRetainedValue() as Data? : nil
            found.append(DDCService(av, edid: data))
        }
        IOObjectRelease(iter)

        var map: [CGDirectDisplayID: DDCService] = [:]
        var left = found
        let externals = displays.filter { CGDisplayIsBuiltin($0) == 0 && CGDisplayVendorNumber($0) != virtualVendorID }
        for d in externals {
            let want = (CGDisplayVendorNumber(d), CGDisplayModelNumber(d), CGDisplaySerialNumber(d))
            if let i = left.firstIndex(where: { s in
                guard let e = s.edid.flatMap(EDIDID.init) else { return false }
                return e.vendor == want.0 && e.product == want.1 && (e.serial == want.2 || want.2 == 0 || e.serial == 0)
            }) {
                map[d] = left.remove(at: i)
            }
        }
        // A service without a readable EDID goes to the one display that is still unmatched.
        let unmatched = externals.filter { map[$0] == nil && CGDisplayVendorNumber($0) != 0x0610 }
        if unmatched.count == 1, left.count == 1 { map[unmatched[0]] = left[0] }
        lock.lock()
        services = map; failed = []; writeOnly = []
        uuids = Dictionary(uniqueKeysWithValues: map.keys.map { ($0, displayUUID($0)) })
        lock.unlock()

        // Find out what each monitor supports (harmless: it only asks for the brightness).
        for (d, s) in map {
            switch s.query(VCP.brightness.rawValue) {
            case let .value(c, m):
                lock.lock(); values[d, default: [:]][VCP.brightness.rawValue] = (c, m); lock.unlock()
            case .noReply:
                lock.lock(); writeOnly.insert(d); lock.unlock()
                restoreLast(d)
            case .noWrite:
                lock.lock(); failed.insert(d); lock.unlock()
            }
            log("DDC: display \(d) \(failed.contains(d) ? "does not take DDC commands" : writeOnly.contains(d) ? "takes DDC commands but does not answer" : "DDC ready")")
        }
        DispatchQueue.main.async { MainActor.assumeIsolated { for f in Displays.shared.onChange { f() } } }
        #endif
    }

    // Write-only monitors can't tell us their values, so remember what we last set.
    private func lastKey(_ d: CGDirectDisplayID, _ code: UInt8) -> String { "\(uuids[d] ?? "\(d)")-\(code)" }

    private func restoreLast(_ d: CGDirectDisplayID) {
        let saved = UserDefaults.standard.dictionary(forKey: "ddcLast") as? [String: Int] ?? [:]
        lock.lock()
        for code in [VCP.brightness, .contrast, .volume, .redGain, .greenGain, .blueGain] {
            if let v = saved[lastKey(d, code.rawValue)] { values[d, default: [:]][code.rawValue] = (UInt16(v), 100) }
        }
        lock.unlock()
    }

    func isWriteOnly(_ d: CGDirectDisplayID) -> Bool { lock.lock(); defer { lock.unlock() }; return writeOnly.contains(d) }

    func service(_ d: CGDirectDisplayID) -> DDCService? { lock.lock(); defer { lock.unlock() }; return services[d] }
    func available(_ d: CGDirectDisplayID) -> Bool { lock.lock(); defer { lock.unlock() }; return services[d] != nil && !failed.contains(d) }
    func edid(_ d: CGDirectDisplayID) -> Data? { service(d)?.edid }

    func cached(_ d: CGDirectDisplayID, _ code: VCP) -> (current: UInt16, max: UInt16)? {
        lock.lock(); defer { lock.unlock() }; return values[d]?[code.rawValue]
    }

    /// Reads a set of values in the background, then calls `done` on the main thread.
    func load(_ d: CGDirectDisplayID, _ codes: [VCP], done: @escaping @Sendable () -> Void) {
        guard let s = service(d), available(d), !isWriteOnly(d) else { return }
        queue.async { [self] in
            for c in codes {
                if let v = s.read(c.rawValue) {
                    lock.lock(); values[d, default: [:]][c.rawValue] = v; lock.unlock()
                }
            }
            DispatchQueue.main.async(execute: done)
        }
    }

    /// Sets a value. Fast repeated calls (a slider drag) are merged, so only the latest is sent.
    func set(_ d: CGDirectDisplayID, _ code: VCP, _ value: UInt16) {
        guard let s = service(d) else { return }
        let key = "\(d)-\(code.rawValue)"
        lock.lock()
        let maxV = values[d]?[code.rawValue]?.max ?? 100
        values[d, default: [:]][code.rawValue] = (value, maxV)
        let queued = pending[key] != nil
        pending[key] = value
        let remember = writeOnly.contains(d) ? lastKey(d, code.rawValue) : nil
        lock.unlock()
        if let remember {
            var saved = UserDefaults.standard.dictionary(forKey: "ddcLast") as? [String: Int] ?? [:]
            saved[remember] = Int(value)
            UserDefaults.standard.set(saved, forKey: "ddcLast")
        }
        if queued { return }
        queue.async { [self] in
            lock.lock(); let v = pending.removeValue(forKey: key); lock.unlock()
            if let v { s.write(code.rawValue, v) }
        }
    }

    /// Sets a value as a fraction (0...1) of the monitor's maximum.
    func setFraction(_ d: CGDirectDisplayID, _ code: VCP, _ f: Double) {
        let maxV = Double(cached(d, code)?.max ?? 100)
        set(d, code, UInt16((min(max(f, 0), 1) * maxV).rounded()))
    }

    func fraction(_ d: CGDirectDisplayID, _ code: VCP) -> Double? {
        guard let v = cached(d, code), v.max > 0 else { return nil }
        return Double(v.current) / Double(v.max)
    }
}
