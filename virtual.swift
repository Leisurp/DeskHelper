// Virtual displays and flexible HiDPI scaling.
//
// A virtual display is a display that only exists in macOS: it has a desktop, windows and
// resolutions like a real one. Use it for a headless Mac, for screen sharing at a size you pick,
// or to show it in a picture-in-picture window or stream it to a real display (stream.swift).
//
// Flexible HiDPI: a monitor that macOS only runs at its native, blurry-small or low-resolution
// sizes can get sharp HiDPI ("Retina") sizes. DeskHelper makes a HiDPI virtual display with the
// same shape and makes the real monitor mirror it. macOS then draws at twice the size and the
// monitor shows the result scaled down, which is how a Retina display works.
//
// Virtual displays belong to the DeskHelper process: if DeskHelper stops, they go away and the
// real displays return to normal. They are made again at the next start.

import AppKit

let virtualVendorID: UInt32 = 0x4448 // "DH"

struct VirtualSpec: Codable, Identifiable, Equatable {
    var id = UUID().uuidString
    var name: String
    var width: Int            // the largest "looks like" size, in points
    var height: Int
    var hiDPI = true
    var refresh: Double = 60
    var enabled = true
    var serial = UInt32.random(in: 1...0x7FFF_FFFF)
    /// For flexible HiDPI: the UUID of the real display that mirrors this one.
    var mirrorFor: String?
}

struct VirtualPreset: Hashable {
    let name: String, width: Int, height: Int
    static let all: [VirtualPreset] = [
        .init(name: "1080p (16:9)", width: 1920, height: 1080),
        .init(name: "1440p (16:9)", width: 2560, height: 1440),
        .init(name: "4K (16:9)", width: 3840, height: 2160),
        .init(name: "5K (16:9)", width: 5120, height: 2880),
        .init(name: "1200p (16:10)", width: 1920, height: 1200),
        .init(name: "1600p (16:10)", width: 2560, height: 1600),
        .init(name: "Ultrawide 1440p (21:9)", width: 3440, height: 1440),
        .init(name: "Super ultrawide (32:9)", width: 5120, height: 1440),
        .init(name: "iPad (4:3)", width: 2048, height: 1536),
        .init(name: "Portrait 1440p (9:16)", width: 1440, height: 2560),
    ]
}

@MainActor
final class VirtualDisplays {
    static let shared = VirtualDisplays()
    private(set) var specs: [VirtualSpec] = {
        guard let d = UserDefaults.standard.data(forKey: "virtualDisplays") else { return [] }
        return (try? JSONDecoder().decode([VirtualSpec].self, from: d)) ?? []
    }() {
        didSet { if let d = try? JSONEncoder().encode(specs) { UserDefaults.standard.set(d, forKey: "virtualDisplays") } }
    }
    private var live: [String: CGVirtualDisplay] = [:]

    func start() {
        for s in specs where s.enabled { create(s) }
        // Real displays mirror their HiDPI virtual display once both are online.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [self] in for s in specs where s.enabled && s.mirrorFor != nil { linkMirror(s) } }
    }

    func displayID(_ spec: VirtualSpec) -> CGDirectDisplayID? { live[spec.id].map { $0.displayID } }
    func name(of id: CGDirectDisplayID) -> String? {
        specs.first { live[$0.id]?.displayID == id }?.name
    }
    func isOn(_ spec: VirtualSpec) -> Bool { live[spec.id] != nil }

    // MARK: Create and remove

    @discardableResult
    private func create(_ s: VirtualSpec) -> Bool {
        guard live[s.id] == nil else { return true }
        let scale = s.hiDPI ? 2 : 1
        // Flexible HiDPI sizes go up to 1.5× the native size, so allow for that.
        let room = s.mirrorFor != nil ? 1.5 : 1.0
        let desc = CGVirtualDisplayDescriptor()
        desc.queue = DispatchQueue.main
        desc.name = s.name
        desc.maxPixelsWide = UInt32(Double(s.width * scale) * room)
        desc.maxPixelsHigh = UInt32(Double(s.height * scale) * room)
        // About 110 points per inch, so macOS picks sensible default sizes.
        desc.sizeInMillimeters = CGSize(width: Double(s.width) / 110 * 25.4, height: Double(s.height) / 110 * 25.4)
        desc.vendorID = virtualVendorID
        desc.productID = 0x1000 + s.id.utf8.reduce(UInt32(0)) { ($0 &* 31 &+ UInt32($1)) % 0xEFFF }
        desc.serialNum = s.serial
        desc.redPrimary = CGPoint(x: 0.680, y: 0.320)   // Display P3
        desc.greenPrimary = CGPoint(x: 0.265, y: 0.690)
        desc.bluePrimary = CGPoint(x: 0.150, y: 0.060)
        desc.whitePoint = CGPoint(x: 0.3127, y: 0.3290)
        desc.terminationHandler = { _, _ in log("Virtual display \(s.name) ended") }

        guard let display = CGVirtualDisplay(descriptor: desc) else {
            log("Virtual display \(s.name) could not be made")
            return false
        }
        let settings = CGVirtualDisplaySettings()
        settings.hiDPI = s.hiDPI ? 1 : 0
        settings.modes = modeSizes(s).map { CGVirtualDisplayMode(width: UInt32($0.0), height: UInt32($0.1), refreshRate: s.refresh) }
        guard display.apply(settings), display.displayID != 0 else {
            log("Virtual display \(s.name) could not be made")
            return false
        }
        live[s.id] = display
        log("Virtual display \(s.name) on (\(s.width)×\(s.height)\(s.hiDPI ? " HiDPI" : ""), id \(display.displayID))")
        Displays.shared.scheduleRefresh()
        return true
    }

    /// The sizes the virtual display offers, in pixels: the full size and smaller steps of the
    /// same shape. For a HiDPI display macOS adds the half-size HiDPI ("looks like") modes itself.
    private func modeSizes(_ s: VirtualSpec) -> [(Int, Int)] {
        let scale = s.hiDPI ? 2.0 : 1.0
        let factors: [Double] = s.mirrorFor != nil
            ? [1.5, 1.4, 1.3, 1.25, 1.2, 1.1, 1.0, 0.9, 0.8, 0.75, 0.7, 0.6, 0.5]
            : [1.0, 0.9, 0.8, 0.75, 0.7, 0.6667, 0.6, 0.5]
        var seen = Set<String>()
        return factors.compactMap { f in
            let w = Int((Double(s.width) * f * scale / 8).rounded()) * 8, h = Int((Double(s.height) * f * scale / 8).rounded()) * 8
            return seen.insert("\(w)x\(h)").inserted ? (w, h) : nil
        }
    }

    func add(_ s: VirtualSpec) {
        specs.append(s)
        create(s)
    }

    func setOn(_ s: VirtualSpec, _ on: Bool) {
        guard let i = specs.firstIndex(where: { $0.id == s.id }) else { return }
        specs[i].enabled = on
        if on { create(specs[i]); if s.mirrorFor != nil { DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self.linkMirror(self.specs[i]) } } }
        else { destroy(s) }
    }

    func remove(_ s: VirtualSpec) {
        destroy(s)
        specs.removeAll { $0.id == s.id }
    }

    private func destroy(_ s: VirtualSpec) {
        if s.mirrorFor != nil, let real = realDisplay(for: s) { Displays.shared.mirror(real, of: nil) }
        live[s.id] = nil  // releasing the object removes the display
        Displays.shared.scheduleRefresh()
        log("Virtual display \(s.name) off")
    }

    // MARK: Flexible HiDPI

    private func realDisplay(for s: VirtualSpec) -> CGDirectDisplayID? {
        guard let uuid = s.mirrorFor else { return nil }
        var ids = [CGDirectDisplayID](repeating: 0, count: 32), n: UInt32 = 0
        CGGetOnlineDisplayList(32, &ids, &n)
        return ids.prefix(Int(n)).first { displayUUID($0) == uuid }
    }

    func hiDPISpec(for uuid: String) -> VirtualSpec? { specs.first { $0.mirrorFor == uuid } }

    func setFlexibleHiDPI(_ id: CGDirectDisplayID, _ on: Bool) {
        let uuid = displayUUID(id)
        if let s = hiDPISpec(for: uuid) { remove(s) }
        Prefs[uuid].flexibleHiDPI = on
        guard on else { return }
        // The panel's native pixel size is the largest mode it offers.
        let modes = allModes(id).map(\.0).filter { !$0.hiDPI }
        guard let native = modes.max(by: { $0.pixelWidth * $0.pixelHeight < $1.pixelWidth * $1.pixelHeight }) else { return }
        let refresh = CGDisplayCopyDisplayMode(id)?.refreshRate ?? 60
        let s = VirtualSpec(name: "\(systemName(id)) (HiDPI)", width: native.pixelWidth, height: native.pixelHeight,
                            hiDPI: true, refresh: refresh > 0 ? refresh : 60, mirrorFor: uuid)
        add(s)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self.linkMirror(s) }
    }

    /// Makes the real display mirror its HiDPI virtual display, at "looks like native".
    private func linkMirror(_ s: VirtualSpec) {
        guard let v = displayID(s), let real = realDisplay(for: s) else { return }
        let wasMain = CGDisplayIsMain(real) != 0
        Displays.shared.mirror(real, of: v)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            Displays.shared.setMode(v, width: s.width, height: s.height, hiDPI: true, refresh: nil, remember: false)
            if wasMain { Displays.shared.setMain(v) }
        }
    }
}
