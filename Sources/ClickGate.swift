import Foundation
import CoreGraphics

/// Allow a new control quickly, but never repeat a press just because the
/// previous control has moved, the label was unreadable, or a timer elapsed.
struct ClickGate {
    enum Decision: Equatable { case none, ambiguous, settling, held, ready }
    static let settle: TimeInterval = 0.065
    static let minimumGap: TimeInterval = 0.125
    static let clearInterval: TimeInterval = 0.090
    private var candidate: ButtonHit?
    private var stableSince: TimeInterval = 0
    private var lastHit: ButtonHit?
    private var lastPress: TimeInterval = -.infinity
    private var emptySince: TimeInterval?

    mutating func interrupt() {
        candidate = nil
        emptySince = nil
    }

    /// A destroyed accessibility object can be replaced in place without
    /// even a single blank frame. Still require a new stability check.
    mutating func previousControlDestroyed() {
        lastHit = nil
        interrupt()
    }

    mutating func observe(_ hits: [ButtonHit], candidates: [CGRect] = [], at now: TimeInterval) -> Decision {
        if hits.isEmpty {
            candidate = nil
            guard let previous = lastHit else { return .none }
            // A blue shape still at the previous location could be the same
            // control with unreadable text, even if OCR keeps missing it.
            if candidates.contains(where: { $0.intersects(previous.rect) }) {
                emptySince = nil
                return .none
            }
            if let first = emptySince {
                if now - first >= Self.clearInterval { previousControlDestroyed() }
            } else { emptySince = now }
            return .none
        }
        emptySince = nil
        guard hits.count == 1, let hit = hits.first else {
            candidate = nil
            return .ambiguous
        }
        if lastHit?.label == hit.label {
            lastHit = hit
            candidate = nil
            return .held
        }
        guard let saved = candidate, saved.label == hit.label,
              abs(saved.rect.midX - hit.rect.midX) <= 3,
              abs(saved.rect.midY - hit.rect.midY) <= 3,
              abs(saved.rect.width - hit.rect.width) <= 5,
              abs(saved.rect.height - hit.rect.height) <= 5 else {
            candidate = hit
            stableSince = now
            return .settling
        }
        return now - stableSince >= Self.settle && now - lastPress >= Self.minimumGap ? .ready : .settling
    }

    mutating func didPress(_ hit: ButtonHit, at now: TimeInterval) {
        lastHit = hit
        lastPress = now
        interrupt()
    }
}

enum Mapping {
    static func center(of rect: CGRect, pixels: CGSize, bounds: CGRect) -> CGPoint? {
        guard pixels.width > 0, pixels.height > 0, bounds.width > 0, bounds.height > 0,
              rect.width > 0, rect.height > 0, CGRect(origin: .zero, size: pixels).contains(rect) else { return nil }
        return CGPoint(x: bounds.minX + rect.midX * bounds.width / pixels.width,
                       y: bounds.minY + rect.midY * bounds.height / pixels.height)
    }
}
