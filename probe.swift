// `DeskHelper --probe`: prints what DeskHelper finds on this Mac and changes nothing.
// `DeskHelper --probe --virtual` also makes a virtual display for three seconds.
// Use it to check displays, DDC, brightness, FPS counting and performance data.

import AppKit
import SwiftUI

@MainActor func runProbe() {
    // Like the running app: handle app events while waiting (display changes arrive as events).
    func wait(_ s: Double) {
        let end = Date().addingTimeInterval(s)
        while Date() < end {
            if let e = NSApp?.nextEvent(matching: .any, until: min(end, Date().addingTimeInterval(0.05)), inMode: .default, dequeue: true) {
                NSApp.sendEvent(e)
            } else if NSApp == nil {
                RunLoop.main.run(until: min(end, Date().addingTimeInterval(0.05)))
            }
        }
    }
    // `--snapshot <folder>`: draws each tab of the settings panel to a PNG file.
    if let i = CommandLine.arguments.firstIndex(of: "--snapshot"), i + 1 < CommandLine.arguments.count {
        let folder = URL(fileURLWithPath: CommandLine.arguments[i + 1])
        Displays.shared.refresh()
        wait(0.5)
        let m = UIModel.shared
        let pages: [(String, Tab, DisplayPage)] = [("keyboard", .keyboard, .one), ("mouse", .mouse, .one), ("headset", .headset, .one),
                                                   ("display", .display, .one), ("all", .display, .all), ("virtual", .display, .virtual), ("fps", .display, .fps)]
        let oldTab = m.tab
        for (name, tab, page) in pages {
            m.tab = tab; m.page = page
            let win = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 440, height: 640), styleMask: [.borderless], backing: .buffered, defer: false)
            let host = NSHostingView(rootView: RootView())
            host.frame = CGRect(x: 0, y: 0, width: 440, height: 640)
            win.contentView = host
            win.appearance = NSAppearance(named: .darkAqua)
            win.orderFrontRegardless()
            wait(1.2)
            if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                host.cacheDisplay(in: host.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent("\(name).png"))
            }
            win.orderOut(nil)
        }
        m.tab = oldTab
        return
    }

    if CommandLine.arguments.contains("--virtual") {
        let spec = VirtualSpec(name: "DeskHelper probe", width: 1280, height: 720, hiDPI: true, refresh: 60, enabled: false)
        VirtualDisplays.shared.add(spec)
        for i in 0..<10 {
            wait(0.5)
            guard let id = VirtualDisplays.shared.displayID(spec) else { print("Virtual display: not made"); break }
            let mode = CGDisplayCopyDisplayMode(id).map(Mode.init)
            print("Virtual display after \(Double(i + 1) * 0.5) s: id=\(id) online=\(CGDisplayIsOnline(id)) mode=\(mode?.title ?? "?") modes=\(allModes(id).map(\.0.title))")
            if mode != nil { break }
        }
        VirtualDisplays.shared.remove(spec)
        wait(1)
        if CommandLine.arguments.contains("--only") { return }
    }

    Displays.shared.refresh()
    wait(0.2)
    DDC.shared.rescan(displays: Displays.shared.list.map(\.id))
    print("Displays:")
    for d in Displays.shared.list {
        print("  \(d.name) id=\(d.id) builtIn=\(d.builtIn) main=\(d.main) mirrorOf=\(d.mirrorOf.map(String.init) ?? "-")")
        print("    mode: \(d.current?.title ?? "?") \(d.current?.refreshTitle ?? "") pixels \(d.current?.pixelWidth ?? 0)×\(d.current?.pixelHeight ?? 0)")
        print("    resolutions: \(Displays.shared.resolutions(d.id).count), refresh rates: \(Displays.shared.refreshRates(d.id).map(\.refreshTitle).joined(separator: ", "))")
        print("    rotate=\(d.canRotate) rotation=\(d.rotation) hdr=\(d.hasHDR)/\(d.hdrOn) notch=\(d.hasNotch) edr=\(d.edrPotential) xdrBoost=\(XDR.shared.supported(d.id))")
        print("    brightness method=\(Brightness.shared.method(d.id).rawValue) hardware=\(Brightness.shared.hardware(d.id).map { String(format: "%.2f", $0) } ?? "-")")
        if let p = Displays.shared.currentProfile(d.id) { print("    profile: \(p.lastPathComponent)") }
        if DDC.shared.service(d.id) != nil {
            for code in [VCP.brightness, .contrast, .volume, .input] {
                let v = DDC.shared.service(d.id)?.read(code.rawValue)
                print("    DDC \(code): \(v.map { "\($0.current)/\($0.max)" } ?? "no answer")")
            }
        }
    }
    print("Colour profiles: \(Displays.shared.profiles.count)")
    print("Disconnect available: \(Displays.shared.canDisconnect)")

    let stats = SystemStats()
    stats.sample(); wait(1); stats.sample()
    print(String(format: "CPU %.0f%%  RAM %.1f/%.0f GB  GPU %.0f%%  GPU memory %.2f GB (limit %.1f GB)",
                 stats.cpu, stats.ramUsed / 1e9, stats.ramTotal / 1e9, stats.gpu, stats.gpuMemory / 1e9, stats.gpuMemoryLimit / 1e9))

    let counter = FrameCounter()
    counter.start(display: CGMainDisplayID(), frontWindowOnly: false)
    wait(3)
    let s = counter.stats()
    print(String(format: "FPS on the main display (3 s): fps %.0f  average %.1f  1%% low %.0f  frame time %.1f ms  (running=%@)",
                 s.fps, s.average, s.low1, s.frameTime, counter.running ? "yes" : "no"))
    counter.stop()

    if CommandLine.arguments.contains("--fps-test") {
        // A window that changes colour at a known rate; front-window counting should match it.
        let w = NSWindow(contentRect: CGRect(x: 100, y: 100, width: 200, height: 120), styleMask: [.titled], backing: .buffered, defer: false)
        w.title = "DeskHelper FPS test"
        w.contentView?.wantsLayer = true
        w.orderFrontRegardless()
        wait(0.5)
        for rate in [0.0, 30, 60] {
            var flip = false
            let t = rate > 0 ? Timer.scheduledTimer(withTimeInterval: 1 / rate, repeats: true) { _ in
                flip.toggle()
                w.contentView?.layer?.backgroundColor = (flip ? NSColor.red : NSColor.blue).cgColor
            } : nil
            let c = FrameCounter()
            c.startWindow(w.windowNumber)
            wait(3)
            let st = c.stats()
            print(String(format: "FPS test window changing %.0f times a second: counted fps %.0f, average %.1f", rate, st.fps, st.average))
            c.stop(); t?.invalidate()
            wait(0.3)
        }
        w.orderOut(nil)
    }

}
