import AppKit
import CoreVideo

/// Exercises the actual worker queue and main-loop delivery with local pixels.
/// No screen capture, events, permissions, or external windows are involved.
@main
enum FrameChecks {
    static let width = 1138, height = 2048

    static func frame(_ title: String?, format: OSType = kCVPixelFormatType_32BGRA) -> CVPixelBuffer {
        let attributes = [kCVPixelBufferBytesPerRowAlignmentKey as String: 256] as CFDictionary
        var storage: CVPixelBuffer?
        precondition(CVPixelBufferCreate(nil, width, height, format, attributes, &storage) == kCVReturnSuccess)
        let buffer = storage!
        guard format == kCVPixelFormatType_32BGRA else { return buffer }
        precondition(CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess)
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        precondition(stride > width * 4)
        let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: width, height: height,
                                bitsPerComponent: 8, bytesPerRow: stride, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        context.setFillColor(gray: 0.15, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        guard let title else { return buffer }
        context.scaleBy(x: 2, y: 2)
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        let rect = CGRect(x: 40, y: 75, width: title == "Accept request" ? 144 : 95, height: 30)
        NSColor(srgbRed: 8/255, green: 100/255, blue: 199/255, alpha: 1).setFill()
        NSBezierPath(roundedRect: rect, xRadius: 15, yRadius: 15).fill()
        let line = NSAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: 13.5), .foregroundColor: NSColor.white
        ])
        line.draw(at: CGPoint(x: rect.midX - line.size().width/2, y: rect.midY - line.size().height/2))
        return buffer
    }

    static func main() {
        let send = frame("Send"), accept = frame("Accept request")
        let unreadable = frame(""), empty = frame(nil)
        let invalid = frame(nil, format: kCVPixelFormatType_OneComponent8)
        let scanner = FrameScanner()
        var scan: FrameScanner.Scan?
        var failure: Int?
        var waiting = false
        func received() {
            precondition(Thread.isMainThread && scan == nil && failure == nil)
            if waiting { CFRunLoopStop(CFRunLoopGetMain()) }
        }
        scanner.onResult = { received(); scan = $0 }
        scanner.onFailure = { received(); failure = $0 }
        func waitForCallback() {
            let deadline = ProcessInfo.processInfo.systemUptime + 10
            waiting = true
            defer { waiting = false }
            while scan == nil && failure == nil {
                let remaining = deadline - ProcessInfo.processInfo.systemUptime
                precondition(remaining > 0, "FrameScanner did not deliver a result")
                CFRunLoopRunInMode(.defaultMode, remaining, false)
            }
        }
        func expect(_ label: String?, regions: Int = 1) -> FrameScanner.Scan {
            waitForCallback()
            precondition(scanner.hasCurrentScan)
            guard let result = scan else { fatalError("Unexpected scanner failure") }
            scan = nil
            precondition(result.size == CGSize(width: width, height: height))
            precondition(result.hits.map(\.label) == (label.map { [$0] } ?? []))
            precondition(result.candidates.count == regions)
            if let hit = result.hits.first {
                precondition(result.candidates == [hit.rect] && abs(hit.rect.midY - 1868) <= 1)
            }
            return result
        }
        func expectFailure(_ count: Int) {
            waitForCallback()
            precondition(scan == nil && failure == count)
            failure = nil
        }
        func noReplay() {
            precondition(!scanner.hasCurrentScan)
            scanner.tick()
            precondition(scan == nil && failure == nil)
        }

        // Complete all submits in one main-loop turn. Even if the worker is
        // fast, the superseded result cannot arrive before the final submit.
        noReplay()
        scanner.submit(send)
        for _ in 0..<50 {
            scanner.submit(invalid)
            scanner.submit(empty)
        }
        scanner.submit(accept)
        noReplay()
        _ = expect("Accept request")
        scanner.tick()
        precondition(scan != nil) // Idle delivery is synchronous.
        _ = expect("Accept request")
        scanner.interrupt()
        noReplay()
        scanner.submit(send)
        scanner.submit(accept)
        scanner.interrupt()
        noReplay()
        scanner.submit(empty)
        _ = expect(nil, regions: 0)

        // A stale failure does not leak into the new scan or increment retries.
        scanner.submit(invalid)
        noReplay()
        scanner.submit(send)
        _ = expect("Send")
        scanner.submit(invalid)
        noReplay()
        expectFailure(1)
        scanner.interrupt()
        noReplay()
        scanner.submit(invalid)
        expectFailure(1)
        scanner.tick()
        expectFailure(2)
        scanner.tick()
        expectFailure(3)
        scanner.submit(accept)
        _ = expect("Accept request")
        scanner.submit(invalid)
        expectFailure(1)

        // Advance the gate's clock deterministically. The only effects here
        // are local state changes, even for decisions that would allow a press.
        var gate = ClickGate()
        func observe(_ result: FrameScanner.Scan, _ time: TimeInterval, _ decision: ClickGate.Decision) {
            let actual = gate.observe(result.hits, candidates: result.candidates, at: time)
            precondition(actual == decision)
            if actual == .ready { gate.didPress(result.hits[0], at: time) }
        }
        scanner.submit(send)
        observe(expect("Send"), 0, .settling)
        scanner.tick()
        observe(expect("Send"), 0.1, .ready)
        scanner.submit(unreadable)
        observe(expect(nil), 0.2, .none)
        scanner.tick()
        observe(expect(nil), 1.2, .none)
        scanner.submit(send)
        observe(expect("Send"), 1.3, .held)
        scanner.submit(empty)
        observe(expect(nil, regions: 0), 1.4, .none)
        scanner.tick()
        observe(expect(nil, regions: 0), 1.6, .none)

        var times = [Double]()
        for i in 0..<60 {
            let first = i.isMultiple(of: 2)
            let label = first ? "Send" : "Accept request"
            let time = 2 + Double(i) * 0.2
            let start = ProcessInfo.processInfo.systemUptime
            scanner.submit(first ? send : accept)
            noReplay()
            let result = expect(label)
            times.append(1000 * (ProcessInfo.processInfo.systemUptime - start))
            observe(result, time, .settling)
            scanner.tick()
            observe(expect(label), time + 0.08, .ready)
            scanner.tick()
            observe(expect(label), time + 0.1, .held)
        }
        times.sort()
        print("Passed frame coalescing, interruptions, retries, idle replay and duplicate suppression.")
        print(String(format: "%d alternating 1138×2048 BGRA frames. Warm submit-to-result p50 %.2f ms, p95 %.2f ms",
                     times.count, times[times.count/2], times[times.count*95/100]))
    }
}
