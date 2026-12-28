import AppKit
import CoreGraphics
import CoreVideo
import Foundation
import Vision

struct ButtonHit {
    let label: String
    /// Full button bounds in image pixels, with the origin at the top left.
    let rect: CGRect
    /// Horizontal press location as a fraction of `rect.width`. Defaults to
    /// the center; split buttons shift left so a trailing chevron is missed.
    var pressX: CGFloat = 0.5
}

enum ButtonVision {
    private enum DetectionError: Error { case invalidFrame }

    /// Owned by a single window's serial scan queue. Keep at most 1.5 MiB of
    /// normalized label pixels. Never reuse a position or whole-frame result.
    final class Cache {
        fileprivate struct Entry {
            let width: Int
            let ink: CGRect
            let text: [UInt8]
            let label: String?
            let expires: TimeInterval
        }
        fileprivate var entries: [Entry] = []
        /// All button-shaped regions, even if the label was unreadable.
        fileprivate(set) var candidates: [CGRect] = []
    }

    /// Call off the main thread. Vision receives only small, contrast-adjusted button crops.
    static func find(in image: CGImage) throws -> [ButtonHit] {
        try find(in: image, cache: Cache())
    }

    static func find(in image: CGImage, cache: Cache) throws -> [ButtonHit] {
        cache.candidates = []
        let width = image.width, height = image.height
        guard width >= 32, height >= 14 else { return [] }
        guard width <= 32768, height <= 32768, width * height <= 48_000_000,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
              let data = context.data else { throw DetectionError.invalidFrame }
        context.setBlendMode(.copy)
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        defer { withExtendedLifetime(context) {} }
        return try scan(data.assumingMemoryBound(to: UInt8.self), width: width, height: height,
                        rowBytes: context.bytesPerRow, cache: cache)
    }

    /// ScreenCaptureKit supplies sRGB BGRA. Read its actual row stride directly,
    /// avoiding a conversion and a full window copy for every changed frame.
    static func find(in buffer: CVPixelBuffer, cache: Cache) throws -> [ButtonHit] {
        cache.candidates = []
        let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
        guard CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA,
              !CVPixelBufferIsPlanar(buffer), width <= 32768, height <= 32768,
              width * height <= 48_000_000, CVPixelBufferGetBytesPerRow(buffer) >= width * 4,
              CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess
        else { throw DetectionError.invalidFrame }
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let data = CVPixelBufferGetBaseAddress(buffer) else { throw DetectionError.invalidFrame }
        guard width >= 32, height >= 14 else { return [] }
        return try scan(data.assumingMemoryBound(to: UInt8.self), width: width, height: height,
                        rowBytes: CVPixelBufferGetBytesPerRow(buffer), cache: cache)
    }

    private enum Fill { case blue, light }

    private static func scan(_ pixels: UnsafePointer<UInt8>, width: Int, height: Int,
                             rowBytes: Int, cache: Cache) throws -> [ButtonHit] {
        var candidates: [CGRect] = []
        collect(pixels, width: width, height: height, rowBytes: rowBytes, fill: .blue, into: &candidates)
        collect(pixels, width: width, height: height, rowBytes: rowBytes, fill: .light, into: &candidates)

        cache.candidates = candidates
        var hits: [ButtonHit] = []
        var visionAvailable = true
        for rect in candidates {
            let light = isLight(rect, pixels: pixels, rowBytes: rowBytes)
            if let label = try recognize(in: rect, pixels: pixels, rowBytes: rowBytes, cache: cache,
                                         light: light, visionAvailable: &visionAvailable) {
                hits.append(ButtonHit(label: label, rect: rect, pressX: light ? 0.38 : 0.5))
            }
        }
        return hits
    }

    private static func collect(_ pixels: UnsafePointer<UInt8>, width: Int, height: Int,
                                rowBytes: Int, fill: Fill, into candidates: inout [CGRect]) {
        // A one-pixel empty border allows a four-way fill with no row wrapping.
        let stride = width + 2
        var mask = [UInt8](repeating: 0, count: stride * (height + 2))
        for row in 0..<height {
            let start = (row + 1) * stride + 1
            var bgra = pixels + row * rowBytes
            for column in 0..<width {
                if matches(bgra, fill: fill) { mask[start + column] = 1 }
                bgra += 4
            }
        }

        var queue = [Int]()
        for seed in mask.indices where mask[seed] != 0 {
            queue.removeAll(keepingCapacity: true)
            queue.append(seed)
            mask[seed] = 0
            var count = 0, head = 0, x0 = width, x1 = 0, y0 = height, y1 = 0
            while head < queue.count {
                let i = queue[head]
                head += 1
                count += 1
                let x = i % stride - 1, y = i / stride - 1
                x0 = min(x0, x); x1 = max(x1, x)
                y0 = min(y0, y); y1 = max(y1, y)
                if mask[i-1] != 0 { mask[i-1] = 0; queue.append(i-1) }
                if mask[i+1] != 0 { mask[i+1] = 0; queue.append(i+1) }
                if mask[i-stride] != 0 { mask[i-stride] = 0; queue.append(i-stride) }
                if mask[i+stride] != 0 { mask[i+stride] = 0; queue.append(i+stride) }
                // Bound memory when a large photo or wallpaper is mostly one color.
                if head >= 65536 { queue.removeFirst(head); head = 0 }
            }
            let w = x1 - x0 + 1, h = y1 - y0 + 1
            guard h >= 14, h <= 300, w >= 32, w * 10 >= h * 13, w <= h * 14,
                  count >= 3 * w * h / 5, x0 > 0, y0 > 0, x1 < width-1, y1 < height-1 else { continue }
            let rect = CGRect(x: x0, y: y0, width: w, height: h)
            if fill == .light && !darkerSurround(rect, pixels: pixels, rowBytes: rowBytes,
                                                 width: width, height: height) { continue }
            if candidates.contains(where: { $0.intersects(rect) }) { continue }
            candidates.append(rect)
        }
    }

    private static func matches(_ bgra: UnsafePointer<UInt8>, fill: Fill) -> Bool {
        let r = Int(bgra[2]), g = Int(bgra[1]), b = Int(bgra[0])
        guard bgra[3] >= 230 else { return false }
        switch fill {
        case .blue:
            return b >= 150 && r <= 100 && g <= 178 && g - r >= 15 && b - g >= 34 && b - r >= 95
        case .light:
            return r >= 210 && g >= 210 && b >= 210 && abs(r - g) <= 18 && abs(g - b) <= 18
        }
    }

    private static func isLight(_ rect: CGRect, pixels: UnsafePointer<UInt8>, rowBytes: Int) -> Bool {
        let x = Int(rect.minX) + 2, y = Int(rect.midY)
        let bgra = pixels + y * rowBytes + x * 4
        return Int(bgra[2]) >= 200 && Int(bgra[1]) >= 200 && Int(bgra[0]) >= 200
    }

    /// Light pills must sit on a darker field so a white window is not treated
    /// as one giant button.
    private static func darkerSurround(_ rect: CGRect, pixels: UnsafePointer<UInt8>, rowBytes: Int,
                                       width: Int, height: Int) -> Bool {
        let x0 = Int(rect.minX), y0 = Int(rect.minY), x1 = Int(rect.maxX) - 1, y1 = Int(rect.maxY) - 1
        var dark = 0, total = 0
        func sample(_ x: Int, _ y: Int) {
            guard x >= 0, y >= 0, x < width, y < height else { return }
            let bgra = pixels + y * rowBytes + x * 4
            let lum = (Int(bgra[2]) + Int(bgra[1]) + Int(bgra[0])) / 3
            total += 1
            if lum <= 170 { dark += 1 }
        }
        for x in x0...x1 {
            sample(x, y0 - 2); sample(x, y1 + 2)
        }
        for y in y0...y1 {
            sample(x0 - 2, y); sample(x1 + 2, y)
        }
        return total >= 8 && dark * 2 >= total
    }

    private static func recognize(in rect: CGRect, pixels: UnsafePointer<UInt8>, rowBytes: Int,
                                  cache: Cache, light: Bool, visionAvailable: inout Bool) throws -> String? {
        let w = Int(rect.width), h = Int(rect.height)
        let origin = pixels + Int(rect.minY) * rowBytes + Int(rect.minX) * 4
        var left = w, top = h, right = 0, bottom = 0, ink = 0
        let margin = max(1, h/10)
        // Include the complete label, ignoring contrasting window backgrounds outside rounded corners.
        var text = [UInt8](repeating: 255, count: w*h)
        let outside = light ? backgroundMask(origin, w: w, h: h, rowBytes: rowBytes) : []
        for y in margin..<(h - margin) {
            let row = origin + y * rowBytes
            var start = 0, end = w - 1
            if light {
                while start < end && (outside[y*w + start] || luma(row + start*4) < 180) { start += 1 }
                while start < end && (outside[y*w + end] || luma(row + end*4) < 180) { end -= 1 }
            } else {
                while start < end && row[start*4 + 2] > 100 { start += 1 }
                while start < end && row[end*4 + 2] > 100 { end -= 1 }
            }
            guard end > start + 2 else { continue }
            for x in (start+1)..<end {
                let bgr = row + x*4
                if light {
                    // Dark glyphs sit inside the light fill. Border-connected
                    // dark pixels are the window showing through rounded corners.
                    guard !outside[y*w + x] else { continue }
                    let value = luma(bgr)
                    guard value < 170 else { continue }
                    text[y*w + x] = UInt8(clamping: value)
                    if value < 90 {
                        left = min(x, left); right = max(x, right)
                        top = min(top, y); bottom = max(y, bottom)
                        ink += 1
                    }
                } else {
                    // Blue backgrounds have little red. The red channel retains glyph antialiasing.
                    let red = Int(bgr[2])
                    guard red > 70, bgr[1] > 90, bgr[0] > 145 else { continue }
                    text[y*w + x] = UInt8(clamping: 255 - (red - 70) * 255 / 155)
                    if red > 163, bgr[1] >= 170, bgr[0] >= 185 {
                        left = min(x, left); right = max(x, right)
                        top = min(top, y); bottom = max(y, bottom)
                        ink += 1
                    }
                }
            }
        }
        let tw = right - left + 1, th = bottom - top + 1
        let centered = light ? abs(left + right - w) <= w/3 : abs(left + right - w) <= w/4
        guard ink >= max(12, w*h/200), ink < w*h/3,
              th >= 6, th*6 >= h, th*4 <= 3*h, tw*10 >= 14*th, tw <= 11*th,
              centered, abs(top + bottom - h) <= h/3 else { return nil }
        // Only identical inputs to the recognizer qualify. Width and byte
        // count also fix the height. A same-sized replacement still gets read.
        let bounds = CGRect(x: left, y: top, width: tw, height: th)
        if let index = cache.entries.lastIndex(where: { $0.width == w && $0.ink == bounds && $0.text == text }) {
            let entry = cache.entries[index]
            if entry.expires > ProcessInfo.processInfo.systemUptime { return entry.label }
            cache.entries.remove(at: index)
        }
        let label = try readLabel(text, w: w, h: h, left: left, top: top, tw: tw, th: th,
                                  visionAvailable: &visionAvailable)
        // Back off briefly on an identical failed crop when Vision is down.
        // New labels can always try immediately. A failure never produces a hit.
        if text.count <= 65_536 {
            if cache.entries.count >= 24 { cache.entries.removeFirst() }
            let expires = !visionAvailable && label == nil ? ProcessInfo.processInfo.systemUptime + 0.4 : .infinity
            cache.entries.append(.init(width: w, ink: bounds, text: text, label: label, expires: expires))
        }
        return label
    }

    private static func readLabel(_ text: [UInt8], w: Int, h: Int, left: Int, top: Int,
                                  tw: Int, th: Int, visionAvailable: inout Bool) throws -> String? {
        // A near-exact full glyph raster avoids the OCR service's cold start.
        // Keep the less stringent fallback exclusive to a service failure.
        let match = SystemLabels.match(text, stride: w, x: left, y: top, w: tw, h: th)
        if match.score <= 10 { return match.title }
        let fallback = match.score <= 42 ? match.title : nil
        guard visionAvailable else { return fallback }
        let gray = CGColorSpaceCreateDeviceGray()
        let factor = max(1, min(6, (38 + th - 1) / th))
        let outputW = w * factor, outputH = h * factor
        guard let provider = CGDataProvider(data: Data(text) as CFData),
              let source = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: w,
                                   space: gray, bitmapInfo: [], provider: provider, decode: nil,
                                   shouldInterpolate: true, intent: .defaultIntent),
              let scaled = CGContext(data: nil, width: outputW, height: outputH, bitsPerComponent: 8,
                                     bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw DetectionError.invalidFrame }
        scaled.interpolationQuality = .high
        scaled.draw(source, in: CGRect(x: 0, y: 0, width: outputW, height: outputH))
        guard let image = scaled.makeImage() else { throw DetectionError.invalidFrame }

        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["en-US"]
        request.usesLanguageCorrection = false
        do {
            try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        } catch {
            // At most one failed Vision request per frame.
            visionAvailable = false
            return fallback
        }
        // Grok Bot's "Allow once" chevron is sometimes its own OCR line ("V").
        guard let lines = request.results, (1...2).contains(lines.count) else { return nil }
        let ordered = lines.sorted { $0.boundingBox.minX < $1.boundingBox.minX }
        var parts: [String] = []
        var union = CGRect.null
        for line in ordered {
            guard let best = line.topCandidates(1).first, best.confidence >= 0.65 else { return nil }
            parts.append(best.string)
            union = union.union(line.boundingBox)
        }
        guard union.width * CGFloat(w) >= CGFloat(tw) * 0.90 else { return nil }
        let title = ButtonSelection.cleaned(parts.joined(separator: " "))
        // Also validate total ink width so that a partial recognition of "Don't send" cannot pass.
        let aspect = Double(tw)/Double(th)
        guard let label = ButtonSelection.canonical(title) else { return nil }
        let range: ClosedRange<Double>
        switch label {
        case "Accept request": range = 4.5...10.8
        case "Allow": range = 1.4...11.0
        default: range = 1.4...5.8
        }
        return range.contains(aspect) ? label : nil
    }

    private static func luma(_ bgra: UnsafePointer<UInt8>) -> Int {
        (Int(bgra[2]) + Int(bgra[1]) + Int(bgra[0])) / 3
    }

    /// Dark pixels connected to the crop border are outside the rounded pill.
    private static func backgroundMask(_ origin: UnsafePointer<UInt8>, w: Int, h: Int, rowBytes: Int) -> [Bool] {
        var outside = [Bool](repeating: false, count: w * h)
        var queue = [Int]()
        func enqueue(_ x: Int, _ y: Int) {
            guard x >= 0, y >= 0, x < w, y < h else { return }
            let i = y * w + x
            guard !outside[i], luma(origin + y * rowBytes + x * 4) < 180 else { return }
            outside[i] = true
            queue.append(i)
        }
        for x in 0..<w { enqueue(x, 0); enqueue(x, h - 1) }
        for y in 0..<h { enqueue(0, y); enqueue(w - 1, y) }
        var head = 0
        while head < queue.count {
            let i = queue[head]
            head += 1
            let x = i % w, y = i / w
            enqueue(x - 1, y); enqueue(x + 1, y); enqueue(x, y - 1); enqueue(x, y + 1)
        }
        return outside
    }

    // Compare the complete label rendered in the macOS system font. No
    // partial word or substring matches.
    private enum SystemLabels {
        struct Pattern {
            let title: String
            let width: Int
            let height: Int
            let pixels: [UInt8]
        }

        // Most common size first. Initialize the full font set only if needed.
        private static let standard = render(weights: [.regular], sizes: [13.5])
            + render(weights: [.regular], sizes: [13.5], backgroundRed: 0)
        private static let variants = render(weights: [.regular, .medium, .semibold],
                                             sizes: [12, 13, 13.5, 14, 15, 16], skipStandard: true)

        private static func render(weights: [NSFont.Weight], sizes: [CGFloat],
                                   skipStandard: Bool = false, backgroundRed: CGFloat = 8/255) -> [Pattern] {
            var result: [Pattern] = []
            guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
                  let canvas = CGContext(data: nil, width: 360, height: 64, bitsPerComponent: 8, bytesPerRow: 360*4,
                                         space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
                  let storage = canvas.data else { return [] }
            let raster = storage.assumingMemoryBound(to: UInt8.self)
            for title in ["Send", "send", "SEND", "Allow", "allow", "ALLOW",
                          "Allow once", "allow once", "ALLOW ONCE",
                          "Always allow", "always allow",
                          "Yes", "yes", "YES", "Approve", "approve", "APPROVE",
                          "Accept request", "Accept Request", "accept request", "ACCEPT REQUEST"] {
                guard let key = ButtonSelection.canonical(title) else { continue }
                for weight in weights {
                    for size in sizes {
                        if skipStandard && weight == .regular && size == 13.5 { continue }
                        let line = NSAttributedString(string: title, attributes: [
                            .font: NSFont.systemFont(ofSize: size, weight: weight),
                            .foregroundColor: NSColor.white
                        ])
                        for scale: CGFloat in [1, 1.5, 2] {
                            for offset: CGFloat in [0, 0.25, 0.5, 0.75] {
                                canvas.setFillColor(red: backgroundRed, green: 100/255, blue: 199/255, alpha: 1)
                                canvas.fill(CGRect(x: 0, y: 0, width: 360, height: 64))
                                canvas.saveGState()
                                canvas.scaleBy(x: scale, y: scale)
                                NSGraphicsContext.saveGraphicsState()
                                NSGraphicsContext.current = NSGraphicsContext(cgContext: canvas, flipped: false)
                                line.draw(at: CGPoint(x: (168 + offset)/scale - line.size().width/2, y: 6))
                                NSGraphicsContext.restoreGraphicsState()
                                canvas.restoreGState()
                                var x0 = 360, y0 = 64, x1 = 0, y1 = 0
                                for i in 0..<(360*64) where raster[i*4] > 163 {
                                    x0 = min(x0, i % 360); x1 = max(x1, i % 360)
                                    y0 = min(y0, i / 360); y1 = max(y1, i / 360)
                                }
                                guard x0 < x1, y0 < y1 else { continue }
                                var pixels: [UInt8] = []
                                for y in y0...y1 {
                                    for x in x0...x1 {
                                        let red = Int(raster[(y*360+x)*4])
                                        pixels.append(UInt8(clamping: 255 - (red - 70)*255/155))
                                    }
                                }
                                result.append(Pattern(title: key, width: x1-x0+1, height: y1-y0+1, pixels: pixels))
                            }
                        }
                    }
                }
            }
            return result
        }

        static func match(_ raster: [UInt8], stride: Int, x: Int, y: Int,
                          w: Int, h: Int) -> (title: String, score: Int) {
            // Identify the title by the full raster, including short labels.
            var best = (title: "", score: Int.max)
            func compare(_ references: [Pattern]) {
                for pattern in references where pattern.height == h && pattern.width == w {
                    var worst = 0, mean = 0
                    for col in 0..<w {
                        var delta = 0
                        for row in 0..<h {
                            delta += abs(Int(raster[(y+row)*stride+x+col]) - Int(pattern.pixels[row*w+col]))
                        }
                        mean += delta
                        worst = max(worst, delta)
                    }
                    // A bad single column can be a changed letter even when the mean is small.
                    let score = (worst + mean * 3/w) / h
                    if score < best.score { best = (pattern.title, score) }
                }
            }
            compare(standard)
            if best.score > 10 { compare(variants) }
            return best
        }
    }
}
