import CoreVideo
import Foundation

/// Only the main loop touches scheduling state. Keep one image in flight and
/// at most one waiting. Results from superseded images can never cause a press.
final class FrameScanner {
    struct Scan {
        let hits: [ButtonHit]
        let candidates: [CGRect]
        let size: CGSize
    }

    private let work = DispatchQueue(label: "BlueTap.Vision", qos: .userInitiated)
    private let cache = ButtonVision.Cache()
    private var generation: UInt64 = 0
    private var pending: CVPixelBuffer?
    private var scanning = false
    private var lastResult: Scan?
    var hasCurrentScan: Bool { lastResult != nil }
    private var misses = 0
    var onResult: ((Scan) -> Void)?
    var onFailure: ((_ consecutiveFailures: Int) -> Void)?

    func interrupt() {
        generation &+= 1
        pending = nil
        lastResult = nil
        misses = 0
    }

    func submit(_ pixels: CVPixelBuffer) {
        generation &+= 1
        lastResult = nil
        pending = pixels
        scanNext()
    }

    /// ScreenCaptureKit sends no new pixels for idle windows. Reuse the
    /// observation only until the first changed or interrupted frame arrives.
    func tick() {
        if let lastResult { onResult?(lastResult) }
        else { scanNext() }
    }

    private func scanNext() {
        guard !scanning, let pixels = pending else { return }
        pending = nil
        let stamp = generation
        scanning = true
        work.async { [weak self, cache] in
            let result: Result<Scan, Error> = autoreleasepool {
                Result {
                    let hits = try ButtonVision.find(in: pixels, cache: cache)
                    return Scan(hits: hits, candidates: cache.candidates,
                                size: CGSize(width: CVPixelBufferGetWidth(pixels),
                                             height: CVPixelBufferGetHeight(pixels)))
                }
            }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.scanning = false
                guard self.generation == stamp else {
                    self.scanNext()
                    return
                }
                switch result {
                case .success(let scan):
                    self.lastResult = scan
                    self.misses = 0
                    self.onResult?(scan)
                case .failure:
                    self.misses += 1
                    if self.misses < 3 { self.pending = pixels }
                    self.onFailure?(self.misses)
                }
            }
        }
    }
}
