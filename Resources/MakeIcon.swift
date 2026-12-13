import Foundation
import CoreGraphics
import ImageIO

let destination = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
func color(_ value: Int, alpha: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: rgb, components: [CGFloat((value >> 16) & 255)/255, CGFloat((value >> 8) & 255)/255, CGFloat(value & 255)/255, alpha])!
}
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = size * scale
        let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8,
                                bytesPerRow: 0, space: rgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let ratio = CGFloat(pixels)/1024
        context.scaleBy(x: ratio, y: ratio)
        let tile = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824),
                          cornerWidth: 191, cornerHeight: 191, transform: nil)
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -15*ratio), blur: 32*ratio, color: color(0x00174A, alpha: 0.32))
        context.addPath(tile)
        context.setFillColor(color(0x0C48CC))
        context.fillPath()
        context.restoreGState()
        context.addPath(tile)
        context.clip()
        let gradient = CGGradient(colorsSpace: rgb, colors: [color(0x32BDFF),color(0x0067EF),color(0x123CC1)] as CFArray, locations: [0, 0.60, 1])!
        context.drawLinearGradient(gradient, start: CGPoint(x: 234, y: 905), end: CGPoint(x: 790, y: 106), options: [.drawsBeforeStartLocation,.drawsAfterEndLocation])
        context.setStrokeColor(color(0xFFFFFF, alpha: 0.29))
        context.addPath(tile)
        context.setLineWidth(10)
        context.strokePath()
        context.setLineCap(.round)
        for (radius, alpha) in [(CGFloat(135),CGFloat(1)), (CGFloat(232),CGFloat(0.42))] {
            context.setStrokeColor(color(0xF1FCFF, alpha: alpha))
            context.setLineWidth(radius == 135 ? 44 : 35)
            context.addArc(center: CGPoint(x: 468, y: 563), radius: radius,
                           startAngle: -0.035, endAngle: .pi*1.49, clockwise: false)
            context.strokePath()
        }
        let arrow = CGMutablePath()
        arrow.move(to: CGPoint(x: 452, y: 580))
        for (x,y) in [(818,428),(672,394),(774,289),(712,227),(608,331),(569,189)] {
            arrow.addLine(to: CGPoint(x:x, y:y))
        }
        arrow.closeSubpath()
        context.setFillColor(color(0xFFFFFF))
        context.setStrokeColor(color(0xFFFFFF))
        context.setLineWidth(17)
        context.setLineJoin(.round)
        context.setShadow(offset: CGSize(width: 0, height: -10*ratio), blur: 18*ratio, color: color(0x053785, alpha: 0.45))
        context.addPath(arrow)
        context.drawPath(using: .fillStroke)
        let file = "icon_\(size)x\(size)" + (scale == 2 ? "@2x" : "") + ".png"
        let target = CGImageDestinationCreateWithURL(destination.appendingPathComponent(file) as CFURL, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(target, context.makeImage()!, nil)
        precondition(CGImageDestinationFinalize(target))
    }
}

// A modern ICNS container consists of typed entries containing lossless PNGs.
func record(_ type: String, _ payload: Data) -> Data {
    var size = UInt32(payload.count + 8).bigEndian
    var entry = Data(type.utf8)
    withUnsafeBytes(of: &size) { entry.append(contentsOf: $0) }
    entry.append(payload)
    return entry
}
var contents = Data()
for (size, code1, code2) in [(16,"icp4","ic11"), (32,"icp5","ic12"), (128,"ic07","ic13"),
                              (256,"ic08","ic14"), (512,"ic09","ic10")] {
    for (code, extra) in [(code1, ""), (code2, "@2x")] {
        let file = destination.appendingPathComponent("icon_\(size)x\(size)\(extra).png")
        contents.append(record(code, try Data(contentsOf: file)))
    }
}
try record("icns", contents).write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
