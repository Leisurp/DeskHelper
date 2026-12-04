// Picture in picture and streaming.
//
// Picture in picture: a live view of any display (real or virtual) in a small window that floats
// above other windows. Resize it, move it, or close it.
// Streaming: shows one display full screen on another display, for example a virtual display on
// a real one.
//
// Both use ScreenCaptureKit (Screen Recording permission). DeskHelper's own windows are left out
// of the picture, so a view never shows a copy of itself.

import AppKit
import AVFoundation
import ScreenCaptureKit

final class DisplayCapture: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    let source: CGDirectDisplayID
    let layer = AVSampleBufferDisplayLayer()
    private var stream: SCStream?
    private let queue = DispatchQueue(label: "deskhelper.capture", qos: .userInteractive)

    init(source: CGDirectDisplayID) {
        self.source = source
        super.init()
        layer.videoGravity = .resizeAspect
        layer.backgroundColor = NSColor.black.cgColor
    }

    func start(maxWidth: Int, fps: Int = 60) {
        Task {
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                guard let display = content.displays.first(where: { $0.displayID == source }) else { return }
                let me = content.applications.filter { $0.processID == getpid() }
                let filter = SCContentFilter(display: display, excludingApplications: me, exceptingWindows: [])
                let cfg = SCStreamConfiguration()
                let mode = CGDisplayCopyDisplayMode(source)
                let pw = mode?.pixelWidth ?? display.width, ph = mode?.pixelHeight ?? display.height
                let k = min(1, Double(maxWidth) / Double(pw))
                cfg.width = Int(Double(pw) * k)
                cfg.height = Int(Double(ph) * k)
                cfg.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(fps))
                cfg.queueDepth = 5
                cfg.showsCursor = true
                cfg.pixelFormat = kCVPixelFormatType_32BGRA
                let s = SCStream(filter: filter, configuration: cfg, delegate: self)
                try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
                try await s.startCapture()
                stream = s
            } catch {
                log("Capture of display \(source) failed: \(error.localizedDescription)")
            }
        }
    }

    func stop() {
        let s = stream
        stream = nil
        Task { try? await s?.stopCapture() }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sb: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sb.isValid, frameStatus(sb) == .complete else { return }
        if let a = CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: true), CFArrayGetCount(a) > 0 {
            let d = unsafeBitCast(CFArrayGetValueAtIndex(a, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(d, Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                                 Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
        }
        if layer.sampleBufferRenderer.status == .failed { layer.sampleBufferRenderer.flush() }
        layer.sampleBufferRenderer.enqueue(sb)
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        log("Capture of display \(source) stopped: \(error.localizedDescription)")
    }
}

/// The status of a captured frame: complete (new content), idle (nothing changed) and others.
func frameStatus(_ sb: CMSampleBuffer) -> SCFrameStatus? {
    guard let a = CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
          let raw = a.first?[.status] as? Int else { return nil }
    return SCFrameStatus(rawValue: raw)
}

final class CaptureView: NSView {
    init(_ capture: DisplayCapture) {
        super.init(frame: .zero)
        wantsLayer = true
        layer = CALayer()
        layer?.backgroundColor = NSColor.black.cgColor
        capture.layer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        layer?.addSublayer(capture.layer)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layout() { super.layout(); layer?.sublayers?.first?.frame = bounds }
}

@MainActor
final class PictureInPicture: NSObject, NSWindowDelegate {
    static let shared = PictureInPicture()
    private var open: [NSWindow: DisplayCapture] = [:]
    private var streams: [CGDirectDisplayID: (window: NSWindow, capture: DisplayCapture)] = [:] // target → stream

    // MARK: Picture in picture

    func show(_ source: CGDirectDisplayID) {
        let cap = DisplayCapture(source: source)
        let b = CGDisplayBounds(source)
        let aspect = b.width / max(b.height, 1)
        let w: CGFloat = 480, h = w / aspect
        let win = NSWindow(contentRect: CGRect(x: 0, y: 0, width: w, height: h),
                           styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
                           backing: .buffered, defer: false)
        win.title = "Picture in picture: \(Displays.shared.display(source)?.name ?? systemName(source))"
        win.titlebarAppearsTransparent = true
        win.titleVisibility = .hidden
        win.isMovableByWindowBackground = true
        win.level = .floating
        win.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        win.contentAspectRatio = CGSize(width: aspect, height: 1)
        win.contentView = CaptureView(cap)
        win.isReleasedWhenClosed = false
        win.delegate = self
        if let s = NSScreen.main { win.setFrameOrigin(CGPoint(x: s.visibleFrame.maxX - w - 24, y: s.visibleFrame.minY + 24)) }
        open[win] = cap
        cap.start(maxWidth: 1920)
        win.orderFrontRegardless()
    }

    func windowWillClose(_ n: Notification) {
        guard let w = n.object as? NSWindow else { return }
        open[w]?.stop()
        open[w] = nil
    }

    var pipCount: Int { open.count }
    func closeAll() { for w in open.keys { w.close() } }

    // MARK: Streaming

    func streamSource(to target: CGDirectDisplayID) -> CGDirectDisplayID? { streams[target]?.capture.source }

    func startStream(from source: CGDirectDisplayID, to target: CGDirectDisplayID) {
        stopStream(to: target)
        guard source != target, let scr = screen(for: target) else { return }
        let cap = DisplayCapture(source: source)
        let win = NSWindow(contentRect: scr.frame, styleMask: .borderless, backing: .buffered, defer: false)
        win.level = .screenSaver
        win.backgroundColor = .black
        win.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        win.contentView = CaptureView(cap)
        win.isReleasedWhenClosed = false
        win.setFrame(scr.frame, display: false)
        streams[target] = (win, cap)
        cap.start(maxWidth: Int(scr.frame.width * scr.backingScaleFactor), fps: Int(max(CGDisplayCopyDisplayMode(target)?.refreshRate ?? 60, 30)))
        win.orderFrontRegardless()
        log("Streaming display \(source) to display \(target)")
    }

    func stopStream(to target: CGDirectDisplayID) {
        guard let s = streams.removeValue(forKey: target) else { return }
        s.capture.stop()
        s.window.orderOut(nil)
    }
}
