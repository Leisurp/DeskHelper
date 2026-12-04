// FPS overlay: the true frame rate of whatever is on a display, with optional performance data.
//
// How the frame rate is measured: DeskHelper asks macOS's screen capture system (ScreenCaptureKit)
// for a small copy of the display at up to twice the display's refresh rate, and compares each
// copy with the one before (a checksum of the pixels). Only a copy that differs is a new picture.
// macOS marks each copy with the time it was shown. Counting the new pictures gives the number
// of new pictures the display showed each second, from
// any source: a game, a video, a virtual machine (Parallels, VMware, UTM), a remote desktop or
// a browser. It does not need anything inside the game or the VM.
//
// Notes:
// - The count can't be higher than the display's refresh rate, because that is the most new
//   pictures a display can show. A game that renders 300 frames on a 144 Hz display shows 144.
// - "Everything on the display" counts a change anywhere on that display. "Front window only"
//   counts only the window in front, so a clock or a chat window elsewhere does not add frames.
// - DeskHelper's own windows (this overlay too) are left out, so they never add frames.
// - When nothing on screen moves, macOS shows no new frames, so the overlay shows 0.
//
// The performance data comes from macOS itself: CPU load from the kernel, memory from the
// virtual memory statistics, and GPU load and GPU memory from the graphics driver
// (on Apple silicon the GPU shares the main memory, so "GPU memory" is the part the GPU uses).

import AppKit
import ScreenCaptureKit
import Metal

// MARK: - Frame counting

final class FrameCounter: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var times: [Double] = []        // display times of recent frames, in seconds
    private var startTime = 0.0
    private var total = 0
    private var lastSum: UInt64 = 0
    private var stream: SCStream?
    private let queue = DispatchQueue(label: "deskhelper.fps", qos: .userInteractive)
    private var timebase: Double = {
        var tb = mach_timebase_info_data_t(); mach_timebase_info(&tb)
        return Double(tb.numer) / Double(tb.denom) / 1e9
    }()

    var running: Bool { stream != nil }

    func start(display: CGDirectDisplayID, frontWindowOnly: Bool) {
        stop()
        Task {
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                guard let scd = content.displays.first(where: { $0.displayID == display }) else { return }
                let filter: SCContentFilter
                if frontWindowOnly, let w = frontWindow(in: content) {
                    filter = SCContentFilter(desktopIndependentWindow: w)
                } else {
                    let me = content.applications.filter { $0.processID == getpid() }
                    filter = SCContentFilter(display: scd, excludingApplications: me, exceptingWindows: [])
                }
                let cfg = SCStreamConfiguration()
                // A small picture is enough: we only need to know when the picture changes.
                cfg.width = 192
                cfg.height = 108
                let hz = max(CGDisplayCopyDisplayMode(display)?.refreshRate ?? 0, Double(NSScreen.screens.map(\.maximumFramesPerSecond).max() ?? 60))
                cfg.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(max(hz, 60) * 2))
                cfg.queueDepth = 8
                cfg.showsCursor = false
                cfg.pixelFormat = kCVPixelFormatType_32BGRA
                let s = SCStream(filter: filter, configuration: cfg, delegate: self)
                try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
                try await s.startCapture()
                resetAll()
                stream = s
            } catch {
                log("FPS overlay: capture failed: \(error.localizedDescription)")
            }
        }
    }

    /// For the probe's self-check: count the frames of one window.
    func startWindow(_ number: Int) {
        Task {
            guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true),
                  let w = content.windows.first(where: { $0.windowID == CGWindowID(number) }) else { return }
            let cfg = SCStreamConfiguration()
            cfg.width = 192; cfg.height = 108
            cfg.pixelFormat = kCVPixelFormatType_32BGRA
            cfg.minimumFrameInterval = CMTime(value: 1, timescale: 240)
            cfg.queueDepth = 8
            let s = SCStream(filter: SCContentFilter(desktopIndependentWindow: w), configuration: cfg, delegate: self)
            try? s.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
            try? await s.startCapture()
            resetAll()
            stream = s
        }
    }

    func stop() {
        let s = stream
        stream = nil
        Task { try? await s?.stopCapture() }
    }

    private func resetAll() { lock.lock(); times = []; total = 0; startTime = now(); lock.unlock() }

    func resetAverage() { lock.lock(); total = 0; startTime = now(); lock.unlock() }

    private func now() -> Double { Double(mach_absolute_time()) * timebase }

    func stream(_ stream: SCStream, didOutputSampleBuffer sb: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen,
              let a = CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let info = a.first, (info[.status] as? Int) == SCFrameStatus.complete.rawValue else { return }
        // macOS can send a "complete" frame (with "changed areas") even when nothing changed.
        // So compare the pictures: only a frame that differs from the one before is a new picture.
        guard let pb = sb.imageBuffer, let sum = checksum(pb), sum != lastSum else { return }
        lastSum = sum
        let t = (info[.displayTime] as? UInt64).map { Double($0) * timebase } ?? now()
        lock.lock()
        times.append(t)
        total += 1
        let cutoff = t - 10
        if let i = times.firstIndex(where: { $0 >= cutoff }), i > 0 { times.removeFirst(i) }
        lock.unlock()
    }

    /// A fast checksum (FNV-1a) of the frame's pixels.
    private func checksum(_ pb: CVPixelBuffer) -> UInt64? {
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pb) else { return nil }
        let rowBytes = CVPixelBufferGetBytesPerRow(pb), h = CVPixelBufferGetHeight(pb), w = CVPixelBufferGetWidth(pb)
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for y in 0..<h {
            let row = base.advanced(by: y * rowBytes).assumingMemoryBound(to: UInt64.self)
            for x in 0..<(w * 4 / 8) { hash = (hash ^ row[x]) &* 0x100_0000_01b3 }
        }
        return hash
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        log("FPS overlay: capture stopped: \(error.localizedDescription)")
        self.stream = nil
    }

    struct Stats { var fps = 0.0, average = 0.0, low1 = 0.0, frameTime = 0.0 }

    func stats() -> Stats {
        lock.lock(); defer { lock.unlock() }
        let n = now()
        var s = Stats()
        let lastSecond = times.filter { $0 > n - 1 }
        s.fps = Double(lastSecond.count)
        if lastSecond.count > 1 { s.frameTime = (lastSecond.last! - lastSecond.first!) / Double(lastSecond.count - 1) * 1000 }
        let elapsed = n - startTime
        s.average = elapsed > 0.5 ? Double(total) / elapsed : s.fps
        // 1% low: the frame rate of the slowest 1% of frames in the last 10 seconds.
        var gaps: [Double] = []
        for i in 1..<max(times.count, 1) { gaps.append(times[i] - times[i - 1]) }
        if gaps.count >= 20 {
            gaps.sort(by: >)
            let worst = gaps.prefix(max(1, gaps.count / 100))
            s.low1 = 1 / (worst.reduce(0, +) / Double(worst.count))
        }
        return s
    }
}

/// The front window of the front app, as ScreenCaptureKit knows it.
private func frontWindow(in content: SCShareableContent) -> SCWindow? {
    guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier, pid != getpid() else { return nil }
    let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    guard let id = list.first(where: { ($0[kCGWindowOwnerPID as String] as? pid_t) == pid && ($0[kCGWindowLayer as String] as? Int) == 0 })?[kCGWindowNumber as String] as? CGWindowID
    else { return nil }
    return content.windows.first { $0.windowID == id }
}

// MARK: - System performance data

final class SystemStats {
    private var lastTicks: (busy: UInt64, total: UInt64)?
    private(set) var cpu = 0.0
    private(set) var ramUsed = 0.0, ramTotal = Double(ProcessInfo.processInfo.physicalMemory)
    private(set) var gpu = 0.0
    private(set) var gpuMemory = 0.0
    let gpuMemoryLimit = Double(MTLCreateSystemDefaultDevice()?.recommendedMaxWorkingSetSize ?? 0)

    func sample() {
        // CPU: the share of time not idle since the last sample, over all cores.
        var load = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.stride / MemoryLayout<integer_t>.stride)
        let r = withUnsafeMutablePointer(to: &load) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count) }
        }
        if r == KERN_SUCCESS {
            let user = UInt64(load.cpu_ticks.0), sys = UInt64(load.cpu_ticks.1), idle = UInt64(load.cpu_ticks.2), nice = UInt64(load.cpu_ticks.3)
            let busy = user + sys + nice, total = busy + idle
            if let l = lastTicks, total > l.total { cpu = Double(busy - l.busy) / Double(total - l.total) * 100 }
            lastTicks = (busy, total)
        }

        // RAM: "Memory Used" as Activity Monitor shows it (app memory + wired + compressed).
        var vm = vm_statistics64()
        var vmCount = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let vr = withUnsafeMutablePointer(to: &vm) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(vmCount)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &vmCount) }
        }
        if vr == KERN_SUCCESS {
            let page = Double(vm_kernel_page_size)
            let app = Double(vm.internal_page_count) - Double(vm.purgeable_count)
            ramUsed = (app + Double(vm.wire_count) + Double(vm.compressor_page_count)) * page
        }

        // GPU load and memory, from the graphics driver's statistics.
        var iter: io_iterator_t = 0
        if IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iter) == KERN_SUCCESS {
            while case let s = IOIteratorNext(iter), s != 0 {
                defer { IOObjectRelease(s) }
                guard let stats = IORegistryEntryCreateCFProperty(s, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0)?
                        .takeRetainedValue() as? [String: Any] else { continue }
                if let u = stats["Device Utilization %"] as? Int { gpu = Double(u) }
                if let m = (stats["In use system memory"] ?? stats["vramUsedBytes"]) as? Int { gpuMemory = Double(m) }
            }
            IOObjectRelease(iter)
        }
    }
}

// MARK: - The overlay

final class FPSView: NSView {
    var lines: [(label: String, value: String, color: NSColor)] = []
    var graph: [Double] = []
    var graphMax = 60.0
    var showGraph = false
    var fontSize: CGFloat = 14
    var opacity: CGFloat = 0.55

    static let graphHeight: CGFloat = 40

    func neededSize() -> CGSize {
        let f = NSFont.monospacedDigitSystemFont(ofSize: fontSize, weight: .semibold)
        let width = lines.map { ($0.label + "  " + $0.value as NSString).size(withAttributes: [.font: f]).width }.max() ?? 40
        let lineH = ceil(f.ascender - f.descender + 2)
        return CGSize(width: max(ceil(width) + 20, showGraph ? 150 : 0),
                      height: CGFloat(lines.count) * lineH + 14 + (showGraph ? Self.graphHeight + 6 : 0))
    }

    override func draw(_ dirty: CGRect) {
        NSColor.black.withAlphaComponent(opacity).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8).fill()
        let f = NSFont.monospacedDigitSystemFont(ofSize: fontSize, weight: .semibold)
        let lineH = ceil(f.ascender - f.descender + 2)
        var y = bounds.height - 7 - lineH
        for l in lines {
            let label = NSAttributedString(string: l.label, attributes: [.font: f, .foregroundColor: NSColor.white.withAlphaComponent(0.65)])
            label.draw(at: CGPoint(x: 10, y: y))
            let value = NSAttributedString(string: l.value, attributes: [.font: f, .foregroundColor: l.color])
            value.draw(at: CGPoint(x: bounds.width - 10 - value.size().width, y: y))
            y -= lineH
        }
        guard showGraph, graph.count > 1 else { return }
        let r = CGRect(x: 10, y: 7, width: bounds.width - 20, height: Self.graphHeight)
        NSColor.white.withAlphaComponent(0.12).setFill()
        NSBezierPath(rect: r).fill()
        let path = NSBezierPath()
        for (i, v) in graph.enumerated() {
            let p = CGPoint(x: r.minX + r.width * CGFloat(i) / CGFloat(graph.count - 1),
                            y: r.minY + r.height * CGFloat(min(v / max(graphMax, 1), 1)))
            i == 0 ? path.move(to: p) : path.line(to: p)
        }
        NSColor.systemGreen.setStroke()
        path.lineWidth = 1.5
        path.stroke()
    }
}

@MainActor
final class FPSOverlay {
    static let shared = FPSOverlay()
    private let counter = FrameCounter()
    private let system = SystemStats()
    private var panel: NSPanel?
    private let view = FPSView()
    private var timer: Timer?
    private var ticks = 0
    private var history: [Double] = []
    private var display: CGDirectDisplayID = CGMainDisplayID()
    private var appObserver: NSObjectProtocol?

    /// Turns the overlay on or off, and applies changed settings.
    func apply() {
        guard Settings.fpsOverlay else { stop(); return }
        let target = Displays.shared.list.first { $0.uuid == Settings.fpsDisplay && $0.active }?.id ?? CGMainDisplayID()
        if target != display || !counter.running { display = target; restartCounter() }
        if panel == nil { panel = build() }
        if timer == nil {
            let t = Timer(timeInterval: 0.25, repeats: true) { _ in MainActor.assumeIsolated { FPSOverlay.shared.tick() } }
            t.tolerance = 0.05
            RunLoop.main.add(t, forMode: .common)
            timer = t
        }
        if appObserver == nil {
            appObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated {
                    if Settings.fpsSource == .frontWindow { FPSOverlay.shared.restartCounter() }
                }
            }
        }
        tick()
    }

    func restartCounter() {
        history = []
        counter.start(display: display, frontWindowOnly: Settings.fpsSource == .frontWindow)
    }

    func resetAverage() { counter.resetAverage() }

    func toggle() {
        Settings.fpsOverlay.toggle()
        apply()
        for f in Displays.shared.onChange { f() }
    }

    private func stop() {
        counter.stop()
        timer?.invalidate(); timer = nil
        panel?.orderOut(nil); panel = nil
        if let o = appObserver { NSWorkspace.shared.notificationCenter.removeObserver(o); appObserver = nil }
    }

    private func build() -> NSPanel {
        let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = .screenSaver
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.ignoresMouseEvents = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.contentView = view
        return p
    }

    private func tick() {
        ticks += 1
        let needSystem = Settings.fpsShowCPU || Settings.fpsShowGPU || Settings.fpsShowVRAM || Settings.fpsShowRAM
        if needSystem && ticks % 4 == 1 { system.sample() }
        let s = counter.stats()
        let hz = CGDisplayCopyDisplayMode(display)?.refreshRate ?? 0
        let refresh = hz > 0 ? hz : Double(screen(for: display)?.maximumFramesPerSecond ?? 60)
        history.append(s.fps)
        if history.count > 120 { history.removeFirst(history.count - 120) } // 30 seconds

        var lines: [(String, String, NSColor)] = []
        let fpsColor: NSColor = s.fps >= refresh * 0.9 ? .systemGreen : s.fps >= min(refresh, 60) * 0.5 ? .systemYellow : .systemRed
        if Settings.fpsShowFPS { lines.append(("FPS", String(format: "%.0f", s.fps), fpsColor)) }
        if Settings.fpsShowAverage { lines.append(("Average", String(format: "%.1f", s.average), .white)) }
        if Settings.fpsShowLows { lines.append(("1% low", s.low1 > 0 ? String(format: "%.0f", s.low1) : "–", .white)) }
        if Settings.fpsShowFrameTime { lines.append(("Frame time", s.frameTime > 0 ? String(format: "%.1f ms", s.frameTime) : "–", .white)) }
        if Settings.fpsShowRefresh { lines.append(("Refresh", String(format: "%.0f Hz", refresh), .white)) }
        if Settings.fpsShowCPU { lines.append(("CPU", String(format: "%.0f%%", system.cpu), .white)) }
        if Settings.fpsShowGPU { lines.append(("GPU", String(format: "%.0f%%", system.gpu), .white)) }
        if Settings.fpsShowVRAM {
            let limit = system.gpuMemoryLimit > 0 ? String(format: " / %.1f", system.gpuMemoryLimit / 1e9) : ""
            lines.append(("GPU memory", String(format: "%.1f%@ GB", system.gpuMemory / 1e9, limit), .white))
        }
        if Settings.fpsShowRAM { lines.append(("RAM", String(format: "%.1f / %.0f GB", system.ramUsed / 1e9, system.ramTotal / 1e9), .white)) }
        if lines.isEmpty && !Settings.fpsShowGraph { lines.append(("FPS", String(format: "%.0f", s.fps), fpsColor)) }

        view.lines = lines
        view.showGraph = Settings.fpsShowGraph
        view.graph = history
        view.graphMax = max(refresh, history.max() ?? 0)
        view.fontSize = Settings.fpsSize.points
        view.opacity = Settings.fpsOpacity
        let size = view.neededSize()
        guard let p = panel, let scr = screen(for: display) ?? NSScreen.main else { return }
        let f = scr.frame, v = scr.visibleFrame, m: CGFloat = 10
        let top = v.maxY - m, bottom = f.minY + m
        let origin: CGPoint
        switch Settings.fpsPosition {
        case .topLeft: origin = CGPoint(x: f.minX + m, y: top - size.height)
        case .topRight: origin = CGPoint(x: f.maxX - m - size.width, y: top - size.height)
        case .bottomLeft: origin = CGPoint(x: f.minX + m, y: bottom)
        case .bottomRight: origin = CGPoint(x: f.maxX - m - size.width, y: bottom)
        }
        p.setFrame(CGRect(origin: origin, size: size), display: false)
        view.frame = CGRect(origin: .zero, size: size)
        view.needsDisplay = true
        if !p.isVisible { p.orderFrontRegardless() }
    }
}
