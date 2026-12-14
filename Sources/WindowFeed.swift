import AppKit
import ScreenCaptureKit
import CoreVideo

struct TargetWindow {
    let id: CGWindowID
    let pid: pid_t
    let appName, title: String
    let size: CGSize
    let icon: NSImage?

    init?(_ filter: SCContentFilter) {
        guard filter.style == .window, filter.includedWindows.count == 1,
              let window = filter.includedWindows.first, let app = window.owningApplication,
              app.processID != getpid(), window.windowID != 0,
              window.frame.width > 0, window.frame.height > 0 else { return nil }
        id = window.windowID
        pid = app.processID
        appName = app.applicationName
        title = window.title ?? ""
        size = window.frame.size
        icon = NSRunningApplication(processIdentifier: app.processID)?.icon
    }
}

/// The system picker grants a single-window stream. No microphone, audio,
/// full-display capture or video file is requested.
final class WindowFeed: NSObject, SCStreamDelegate, SCStreamOutput {
    let target: TargetWindow
    private var stream: SCStream?
    private let scanner = FrameScanner()
    private var started = false
    var hasCurrentScan: Bool { started && hasFrame && scanner.hasCurrentScan }
    private var hasFrame = false
    var onResult: ((FrameScanner.Scan) -> Void)?
    var onInterrupted: ((String) -> Void)?
    var onEnd: ((String) -> Void)?
    private var began = ProcessInfo.processInfo.systemUptime

    init(target: TargetWindow) {
        self.target = target
        super.init()
        scanner.onResult = { [weak self] scan in
            guard let self, self.stream != nil, self.started else { return }
            self.onResult?(scan)
        }
        scanner.onFailure = { [weak self] count in
            if count >= 3 { self?.onEnd?("Couldn’t read the window. Try choosing it again.") }
            else { self?.onInterrupted?("Retrying text recognition…") }
        }
    }

    func start(_ filter: SCContentFilter) throws {
        let config = SCStreamConfiguration()
        let factor = min(2, 3200 / max(target.size.width, target.size.height))
        config.width = max(2, Int((target.size.width * factor).rounded()))
        config.height = max(2, Int((target.size.height * factor).rounded()))
        config.minimumFrameInterval = CMTime(value: 1, timescale: 24)
        config.queueDepth = 3
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.showsCursor = false
        config.capturesAudio = false
        config.captureMicrophone = false
        config.includeChildWindows = false
        config.ignoreShadowsSingleWindow = true
        config.ignoreGlobalClipSingleWindow = true
        config.scalesToFit = true
        config.preservesAspectRatio = false
        config.colorSpaceName = CGColorSpace.sRGB
        config.streamName = "BlueTap"
        let session = SCStream(filter: filter, configuration: config, delegate: self)
        stream = session
        try session.addStreamOutput(self, type: .screen, sampleHandlerQueue: .main)
        session.startCapture { [weak self] error in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.stream != nil else { return }
                if let error { self.onEnd?("Window sharing failed. " + error.localizedDescription) }
                else { self.started = true }
            }
        }
    }

    func stop() {
        let old = stream
        stream = nil
        scanner.interrupt()
        started = false
        hasFrame = false
        if let old {
            try? old.removeStreamOutput(self, type: .screen)
            old.stopCapture(completionHandler: { _ in })
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.stream === stream else { return }
            self.onEnd?("Window sharing ended. Choose a window to start again.")
        }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard self.stream === stream, type == .screen else { return }
        let info = (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false)
                    as? [[SCStreamFrameInfo: Any]])?.first
        let status = (info?[.status] as? Int).flatMap(SCFrameStatus.init(rawValue:))
        // Idle means the window has not changed. Keep the most recent frame.
        if status == .idle { return }
        guard sample.isValid, status == .complete, let pixels = sample.imageBuffer else {
            if hasFrame { began = ProcessInfo.processInfo.systemUptime }
            hasFrame = false
            scanner.interrupt()
            onInterrupted?("Waiting for a visible window.")
            return
        }
        hasFrame = true
        scanner.submit(pixels)
    }

    func tick() {
        guard stream != nil else { return }
        guard started, hasFrame else {
            if ProcessInfo.processInfo.systemUptime - began > 10 {
                onEnd?("No window image. Restore the window and choose it again.")
            }
            return
        }
        scanner.tick()
    }
}
