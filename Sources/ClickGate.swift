import Foundation
import CoreGraphics

extension ButtonHit {
    /// Image-pixel point used for the Accessibility hit test. Split buttons
    /// such as “Allow once” keep the point on the label, left of a chevron.
    var pressPoint: CGPoint {
        CGPoint(x: rect.minX + rect.width * pressX, y: rect.midY)
    }

    func matches(_ other: ButtonHit) -> Bool {
        label == other.label &&
        abs(rect.midX - other.rect.midX) <= 3 && abs(rect.midY - other.rect.midY) <= 3 &&
        abs(rect.width - other.rect.width) <= 5 && abs(rect.height - other.rect.height) <= 5
    }
}

/// Keep earlier arrivals ahead of later ones, even if a new button appears
/// higher on screen. Simultaneous arrivals use visual reading order.
struct ButtonOrder {
    private var order: [ButtonHit] = []

    mutating func update(_ hits: [ButtonHit]) -> [ButtonHit] {
        var new = hits
        let continuing = order.compactMap { old -> ButtonHit? in
            guard let i = new.firstIndex(where: { old.matches($0) }) else { return nil }
            return new.remove(at: i)
        }
        order = continuing + new.sorted {
            if $0.rect.minY != $1.rect.minY { return $0.rect.minY < $1.rect.minY }
            return $0.rect.minX < $1.rect.minX
        }
        return order
    }
}

struct ClickGate {
    enum Decision: Equatable { case none, settling, held, ready }
    static let settle: TimeInterval = 0.065
    static let minimumGap: TimeInterval = 0.125
    static let clearInterval: TimeInterval = 0.090

    private struct Hold {
        var positions: [CGRect]
        var mirrored: Bool
        var pressedAt: TimeInterval
        var controlDestroyed: Bool = false
        var emptySince: TimeInterval?
    }
    private var holds: [String: Hold] = [:]
    private var lastLabel: String?
    private var order: ButtonOrder
    private let mirrorGrace: TimeInterval?
    private let repressInterval: TimeInterval?
    init(order: ButtonOrder = ButtonOrder(),
         mirrorGrace: TimeInterval? = nil,
         repressInterval: TimeInterval? = nil) {
        self.order = order
        self.mirrorGrace = mirrorGrace
        self.repressInterval = repressInterval
    }
    private var visible: [ButtonHit] = []
    private(set) var candidate: ButtonHit?
    private var stableSince: TimeInterval = 0
    private var lastPress: TimeInterval = -.infinity

    mutating func interrupt() {
        candidate = nil
        for key in holds.keys { holds[key]?.emptySince = nil }
    }

    /// If two views mirrored the same action, wait for mirrorGrace before
    /// assuming a remaining same-label button is a distinct or queued request.
    mutating func previousControlDestroyed() {
        guard let lastLabel, var hold = holds[lastLabel] else { return }
        if !hold.mirrored {
            holds[lastLabel] = nil
            self.lastLabel = nil
            candidate = nil
        } else {
            hold.controlDestroyed = true
            holds[lastLabel] = hold
        }
    }

    mutating func observe(_ hits: [ButtonHit], candidates: [CGRect] = [],
                          skipping: [ButtonHit] = [], at now: TimeInterval) -> Decision {
        visible = order.update(hits)
        for (label, var hold) in holds {
            let copies = hits.filter { $0.label == label }.map(\.rect)
            if !copies.isEmpty {
                if hold.mirrored, hold.controlDestroyed,
                   let grace = mirrorGrace, now - hold.pressedAt >= grace {
                    holds[label] = nil
                    continue
                }
                if let repeatAfter = repressInterval, now - hold.pressedAt >= repeatAfter {
                    holds[label] = nil
                    continue
                }
                hold.positions = copies
                hold.mirrored = hold.mirrored || copies.count > 1
                hold.emptySince = nil
            } else if candidates.contains(where: { rect in
                hold.positions.contains(where: { $0.intersects(rect) }) &&
                    !hits.contains(where: { $0.rect == rect })
            }) {
                // An unreadable blue region is not proof of removal.
                hold.emptySince = nil
            } else if let first = hold.emptySince, now - first >= Self.clearInterval {
                holds[label] = nil
                continue
            } else if hold.emptySince == nil {
                hold.emptySince = now
            }
            holds[label] = hold
        }
        guard let hit = visible.first(where: { item in
            holds[item.label] == nil && !skipping.contains(where: { $0.matches(item) })
        }) else {
            candidate = nil
            return hits.isEmpty ? .none : .held
        }
        guard let saved = candidate, saved.matches(hit) else {
            candidate = hit
            stableSince = now
            return .settling
        }
        return now - stableSince >= Self.settle && now - lastPress >= Self.minimumGap ? .ready : .settling
    }

    mutating func didPress(_ hit: ButtonHit, at now: TimeInterval) {
        // A different, verified action can replace a single missing button.
        // Retain all simultaneous or mirrored matches.
        holds = holds.filter { $0.value.mirrored || $0.value.emptySince == nil }
        let copies = visible.filter { $0.label == hit.label }.map(\.rect)
        holds[hit.label] = Hold(positions: copies, mirrored: copies.count > 1, pressedAt: now)
        lastLabel = hit.label
        lastPress = now
        candidate = nil
    }
}

enum Mapping {
    static func center(of rect: CGRect, pixels: CGSize, bounds: CGRect) -> CGPoint? {
        guard pixels.width > 0, pixels.height > 0, bounds.width > 0, bounds.height > 0,
              rect.width > 0, rect.height > 0, CGRect(origin: .zero, size: pixels).contains(rect) else { return nil }
        return CGPoint(x: bounds.minX + rect.midX * bounds.width / pixels.width,
                       y: bounds.minY + rect.midY * bounds.height / pixels.height)
    }

    static func press(of hit: ButtonHit, pixels: CGSize, bounds: CGRect) -> CGPoint? {
        guard pixels.width > 0, pixels.height > 0, bounds.width > 0, bounds.height > 0,
              hit.rect.width > 0, hit.rect.height > 0,
              CGRect(origin: .zero, size: pixels).contains(hit.rect) else { return nil }
        let point = hit.pressPoint
        return CGPoint(x: bounds.minX + point.x * bounds.width / pixels.width,
                       y: bounds.minY + point.y * bounds.height / pixels.height)
    }
}
