import AppKit
import CoreVideo
import Foundation

#if !PRACTICE_SIMULATION
@main
#endif
enum VisionChecks {
    struct Tile {
        let title: String
        var width: CGFloat = 95
        var color: NSColor = NSColor(srgbRed: 8/255, green: 100/255, blue: 199/255, alpha: 1)
        var expected: String? = nil
    }

    static let tiles: [Tile] = [
        Tile(title: "Send", expected: "Send"),
        Tile(title: "Don't send"),
        Tile(title: "Accept request", width: 144, expected: "Accept request"),
        Tile(title: "Accept"),
        Tile(title: "Send", color: .darkGray),
        Tile(title: "Send", color: .systemGreen),
        Tile(title: "Send later"),
        Tile(title: "send", color: .systemBlue, expected: "Send"),
        Tile(title: "Resend"),
        Tile(title: "Accept Request", width: 140, color: .systemBlue, expected: "Accept request"),
        Tile(title: "Send", color: NSColor(srgbRed: 0.57, green: 0.77, blue: 0.97, alpha: 1)),
        Tile(title: "Don’t send"),
        Tile(title: "Accept requests", width: 150),
        Tile(title: "Cancel"),
        Tile(title: "Send now"),
        Tile(title: "Do not send"),
        Tile(title: "Ready to send", width: 144),
        Tile(title: "SEND", expected: "Send"),
        Tile(title: "Accept request?", width: 150),
        Tile(title: "Send?"),
        Tile(title: "ACCEPT REQUEST", width: 165, expected: "Accept request"),
        Tile(title: "Sand"),
        Tile(title: "Sent"),
        Tile(title: "Accent request", width: 144),
        Tile(title: "Send!"),
        Tile(title: "Send…"),
        Tile(title: "Accept request.", width: 150),
        Tile(title: "Allow", expected: "Allow"),
        Tile(title: "allow", color: .systemBlue, expected: "Allow"),
        Tile(title: "ALLOW", expected: "Allow"),
        Tile(title: "Allow", color: .darkGray),
        Tile(title: "Don’t Allow", width: 144),
        Tile(title: "Don't allow", width: 144),
        Tile(title: "Allow once", width: 144, expected: "Allow"),
        Tile(title: "Always allow", width: 144, expected: "Allow"),
        Tile(title: "Allow access", width: 144),
        Tile(title: "Disallow"),
        Tile(title: "Allow?"),
        Tile(title: "Alloy"),
        Tile(title: "Yes", width: 52, expected: "Yes"),
        Tile(title: "YES", expected: "Yes"),
        Tile(title: "yes", color: .systemBlue, expected: "Yes"),
        Tile(title: "Approve", expected: "Approve"),
        Tile(title: "approve", color: .systemBlue, expected: "Approve"),
        Tile(title: "APPROVE", expected: "Approve"),
        Tile(title: "Yes", color: .darkGray),
        Tile(title: "Approve", color: .systemGreen),
        Tile(title: "Yesterday"),
        Tile(title: "Yes?"),
        Tile(title: "Approve all", width: 140),
        Tile(title: "Disapprove"),
        Tile(title: "Don't approve", width: 138),
        Tile(title: "Approved"),
        Tile(title: "No"),
    ]

    static func frame(_ index: Int, scale: CGFloat, source: [Tile] = tiles) -> CGRect {
        CGRect(x: 24 + (index % 3) * 180, y: 30 + (index / 3) * 92, width: Int(source[index].width), height: 30)
            .applying(CGAffineTransform(scaleX: scale, y: scale))
    }

    static func render(scale: CGFloat, dark: Bool, source: [Tile] = tiles, width: Int = 568, height: Int = 1720) -> CGImage {
        let context = CGContext(data: nil, width: Int(CGFloat(width)*scale), height: Int(CGFloat(height)*scale), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.scaleBy(x: scale, y: scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        (dark ? NSColor(white: 0.15, alpha: 1) : .white).setFill()
        CGRect(x: 0, y: 0, width: width, height: height).fill()
        let style: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13.5), .foregroundColor: NSColor.white]
        for (index, tile) in source.enumerated() {
            var r = frame(index, scale: 1, source: source)
            r.origin.y = CGFloat(height) - r.maxY
            tile.color.setFill()
            NSBezierPath(roundedRect: r, xRadius: 15, yRadius: 15).fill()
            let s = tile.title as NSString, size = s.size(withAttributes: style)
            s.draw(at: CGPoint(x: r.midX - size.width / 2, y: r.midY - size.height / 2), withAttributes: style)
        }
        NSGraphicsContext.restoreGraphicsState()
        return context.makeImage()!
    }

    static func paddedBuffer(_ image: CGImage) -> CVPixelBuffer {
        let attributes = [kCVPixelBufferBytesPerRowAlignmentKey as String: 512] as CFDictionary
        var storage: CVPixelBuffer?
        precondition(CVPixelBufferCreate(nil, image.width, image.height, kCVPixelFormatType_32BGRA,
                                         attributes, &storage) == kCVReturnSuccess)
        let buffer = storage!
        precondition(CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess)
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        precondition(stride > image.width * 4)
        let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: image.width, height: image.height,
                                bitsPerComponent: 8, bytesPerRow: stride, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        context.setBlendMode(.copy)
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return buffer
    }

    static func transitions() throws -> String {
        let send = Tile(title: "Send", expected: "Send")
        let allow = Tile(title: "Allow", expected: "Allow")
        let gray = Tile(title: "Send", color: .darkGray)
        let accept = Tile(title: "Accept request", width: 144, expected: "Accept request")
        // A button with no ink is still a blue candidate. A gray button, or a
        // frame with no buttons, must clear the last frame's candidates.
        let steps: [[Tile]] = [
            [send], [Tile(title: "Sent")], [Tile(title: "")], [], [gray, send],
            [gray, accept], [gray, Tile(title: "Accept requests", width: 144)],
            [accept], [gray], [send, send], [send, accept], [],
            [allow], [send], [allow], [Tile(title: "Alloy")], [allow, send], [],
            [Tile(title: "Yes", expected: "Yes")], [Tile(title: "Approve", expected: "Approve")],
            [accept, accept], [accept], [], [Tile(title: "Approved")]
        ]
        let frames = steps.map { paddedBuffer(render(scale: 2, dark: true, source: $0, width: 368, height: 112)) }
        let cache = ButtonVision.Cache()
        var times = [Double]()
        for cycle in 0...10 {
            for (index, frameBuffer) in frames.enumerated() {
                let step = steps[index]
                let start = ProcessInfo.processInfo.systemUptime
                let hits = try ButtonVision.find(in: frameBuffer, cache: cache)
                if cycle > 0 { times.append((ProcessInfo.processInfo.systemUptime - start) * 1000) }
                precondition(hits.count == step.compactMap(\.expected).count)
                precondition(cache.candidates.count == step.filter({ $0.color != .darkGray }).count)
                for (slot, tile) in step.enumerated() {
                    let r = frame(slot, scale: 2, source: step)
                    let matches = hits.filter { r.contains(CGPoint(x: $0.rect.midX, y: $0.rect.midY)) }
                    precondition(matches.map(\.label) == (tile.expected.map { [$0] } ?? []))
                }
            }
        }
        // Unsupported pixel formats must interrupt detection with no stale regions.
        _ = try ButtonVision.find(in: frames[0], cache: cache)
        precondition(!cache.candidates.isEmpty)
        var incompatible: CVPixelBuffer?
        precondition(CVPixelBufferCreate(nil, 128, 60, kCVPixelFormatType_OneComponent8,
                                         nil, &incompatible) == kCVReturnSuccess)
        do {
            _ = try ButtonVision.find(in: incompatible!, cache: cache)
            preconditionFailure("Accepted a non-BGRA pixel buffer")
        } catch { precondition(cache.candidates.isEmpty) }
        times.sort()
        return String(format: "%d transition frames, 736×224 BGRA. Warm detector p50 %.2f ms, p95 %.2f ms",
                      times.count + frames.count, times[times.count/2], times[times.count*95/100])
    }

    static func main() throws {
        var failures = 0
        let cache = ButtonVision.Cache()
        for scale in [2.0, 1.0, 1.5] {
            for dark in [true, false] {
                let shot = render(scale: scale, dark: dark)
                let start = Date()
                let hits = try ButtonVision.find(in: shot)
                print("scale=\(scale) dark=\(dark) hits=\(hits.count) time=\(Int(-1000*start.timeIntervalSinceNow))ms")
                let buffer = paddedBuffer(shot)
                let streamed = try ButtonVision.find(in: buffer, cache: cache)
                precondition(streamed.map(\.label) == hits.map(\.label) && streamed.map(\.rect) == hits.map(\.rect))
                for (index, tile) in tiles.enumerated() {
                    let r = frame(index, scale: scale)
                    let matches = hits.filter {r.contains(CGPoint(x: $0.rect.midX, y: $0.rect.midY))}
                    if matches.map(\.label) != (tile.expected.map { [$0] } ?? []) || matches.contains(where: { abs($0.rect.width - r.width) > 4 || abs($0.rect.height - r.height) > 4 }) {
                        print("FAIL \(tile.title) at \(r) received \(matches)")
                        failures += 1
                    }
                }
                if hits.count != tiles.filter({$0.expected != nil}).count {
                    failures += 1
                }
            }
        }
        print(try transitions())
        print(try lightAllowOnce())
        print(try grokAllowOnceCrop())
        print("\(failures) failures")
        if failures > 0 { exit(1) }
    }

    /// Grok Bot-style permission cards use white “Allow once” pills on a dark field.
    static func lightAllowOnce() throws -> String {
        let width = 420, height = 160
        let context = CGContext(data: nil, width: width * 2, height: height * 2, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.scaleBy(x: 2, y: 2)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        NSColor(white: 0.12, alpha: 1).setFill()
        CGRect(x: 0, y: 0, width: width, height: height).fill()
        func pill(_ title: String, x: CGFloat, fill: NSColor, text: NSColor, width: CGFloat) {
            let rect = CGRect(x: x, y: 64, width: width, height: 32)
            fill.setFill()
            NSBezierPath(roundedRect: rect, xRadius: 16, yRadius: 16).fill()
            let style: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13.5), .foregroundColor: text]
            let size = (title as NSString).size(withAttributes: style)
            (title as NSString).draw(at: CGPoint(x: rect.midX - size.width/2 - (title == "Allow once" ? 8 : 0),
                                                 y: rect.midY - size.height/2), withAttributes: style)
            if title == "Allow once" {
                let chevron = NSBezierPath()
                chevron.move(to: CGPoint(x: rect.maxX - 22, y: rect.midY + 3))
                chevron.line(to: CGPoint(x: rect.maxX - 16, y: rect.midY - 3))
                chevron.line(to: CGPoint(x: rect.maxX - 10, y: rect.midY + 3))
                text.setStroke()
                chevron.lineWidth = 1.4
                chevron.stroke()
            }
        }
        pill("Deny", x: 36, fill: NSColor(white: 0.22, alpha: 1), text: .white, width: 72)
        pill("Allow once", x: 120, fill: .white, text: .black, width: 128)
        NSGraphicsContext.restoreGraphicsState()
        let image = context.makeImage()!
        let hits = try ButtonVision.find(in: image)
        precondition(hits.map(\.label) == ["Allow"], "Light Allow once was not recognized: \(hits)")
        precondition(hits[0].pressX < 0.5)
        precondition(hits[0].rect.midX > 200)
        return "Light Allow once on a dark Grok-style card recognized; Deny ignored."
    }

    /// Real Grok Bot crop: Vision may read the trailing chevron as its own "V" line.
    static func grokAllowOnceCrop() throws -> String {
        let url = URL(fileURLWithPath: "Tests/Fixtures/grok-allow-once.jpg")
        guard let image = NSImage(contentsOf: url),
              let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            preconditionFailure("Missing Grok Allow once fixture at \(url.path)")
        }
        let hits = try ButtonVision.find(in: cg)
        precondition(hits.map(\.label) == ["Allow"], "Grok Allow once crop was not recognized: \(hits)")
        precondition(hits[0].pressX < 0.5)
        return "Real Grok Allow once crop recognized; Deny ignored."
    }
}
