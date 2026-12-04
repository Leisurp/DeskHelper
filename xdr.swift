// XDR / HDR extra brightness.
//
// XDR and HDR displays can go brighter than macOS allows for normal (SDR) content; that extra
// headroom is kept for HDR video. DeskHelper puts a see-through layer over the screen that
// contains HDR content and multiplies everything below it, so the whole desktop uses the
// headroom. The layer ignores the mouse and is left out of screenshots and recordings.
//
// More brightness uses more power and makes the display warmer; macOS lowers the headroom
// by itself if the display gets too hot.

import AppKit
import MetalKit

final class EDRView: MTKView {
    private lazy var commandQueue = device?.makeCommandQueue()
    var factor: Double = 1 { didSet { clearColor = MTLClearColor(red: factor, green: factor, blue: factor, alpha: 1); needsDisplay = true } }

    init(frame: CGRect, device: MTLDevice) {
        super.init(frame: frame, device: device)
        colorPixelFormat = .rgba16Float
        framebufferOnly = true
        isPaused = true
        enableSetNeedsDisplay = true
        autoResizeDrawable = true
        if let l = layer as? CAMetalLayer {
            l.wantsExtendedDynamicRangeContent = true
            l.colorspace = CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3)
            l.isOpaque = false
            l.compositingFilter = "multiplyBlendMode"
        }
    }
    required init(coder: NSCoder) { fatalError() }

    override func draw(_ rect: CGRect) {
        guard let pass = currentRenderPassDescriptor, let drawable = currentDrawable,
              let buf = commandQueue?.makeCommandBuffer(),
              let enc = buf.makeRenderCommandEncoder(descriptor: pass) else { return }
        enc.endEncoding()
        buf.present(drawable)
        buf.commit()
    }
}

@MainActor
final class XDR {
    static let shared = XDR()
    private var windows: [CGDirectDisplayID: (NSWindow, EDRView)] = [:]
    private var timer: Timer?
    private let device = MTLCreateSystemDefaultDevice()

    /// Extra brightness is possible on displays with more than 1.5× headroom.
    func supported(_ id: CGDirectDisplayID) -> Bool {
        (screen(for: id)?.maximumPotentialExtendedDynamicRangeColorComponentValue ?? 1) > 1.5 && device != nil
    }

    func set(_ id: CGDirectDisplayID, _ boost: Double) {
        Prefs[displayUUID(id)].xdrBoost = boost
        apply(id)
    }

    func apply(_ id: CGDirectDisplayID) {
        let boost = Prefs[displayUUID(id)].xdrBoost
        guard boost > 0.001, supported(id), let scr = screen(for: id), let device else {
            windows[id]?.0.orderOut(nil); windows[id] = nil; updateTimer(); return
        }
        // Up to twice the normal brightness, which XDR panels can hold full screen.
        let headroom = Double(scr.maximumPotentialExtendedDynamicRangeColorComponentValue)
        let factor = 1 + boost * min(headroom - 1, 1)
        let entry = windows[id] ?? {
            let w = NSWindow(contentRect: scr.frame, styleMask: .borderless, backing: .buffered, defer: false)
            w.isOpaque = false
            w.backgroundColor = .clear
            w.ignoresMouseEvents = true
            w.hasShadow = false
            w.level = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()))
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            w.sharingType = .none
            w.isReleasedWhenClosed = false
            let v = EDRView(frame: CGRect(origin: .zero, size: scr.frame.size), device: device)
            w.contentView = v
            windows[id] = (w, v)
            return (w, v)
        }()
        entry.0.setFrame(scr.frame, display: false)
        entry.1.factor = factor
        entry.0.orderFrontRegardless()
        updateTimer()
    }

    /// The headroom changes with the brightness level, so redraw now and then.
    private func updateTimer() {
        if windows.isEmpty { timer?.invalidate(); timer = nil; return }
        guard timer == nil else { return }
        let t = Timer(timeInterval: 2, repeats: true) { _ in
            MainActor.assumeIsolated { for id in XDR.shared.windows.keys { XDR.shared.apply(id) } }
        }
        t.tolerance = 1
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func displaysChanged() {
        for id in windows.keys where screen(for: id) == nil { windows[id]?.0.orderOut(nil); windows[id] = nil }
        for d in Displays.shared.list where Prefs[d.uuid].xdrBoost > 0 { apply(d.id) }
    }
}
