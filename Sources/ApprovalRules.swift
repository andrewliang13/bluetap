import CoreGraphics
import Foundation

/// One Accessibility element, reduced to what the approval rules need.
struct ApprovalNode {
    enum Kind { case button, text }
    let kind: Kind
    let names: [String]
    let frame: CGRect
    var enabled = true
    var pressable = true
}

struct ApprovalPick: Equatable {
    /// Index of the button in the scanned nodes.
    let index: Int
    let label: String
    /// Text of the card around the button. Tells a queued request that reuses
    /// the same button apart from one which ignored the last press.
    let context: String
}

/// Decides which buttons answer a permission request. Pure, so that every
/// rule can be tested without another app.
enum ApprovalRules {
    private static let refusals: Set<String> = [
        "deny", "decline", "reject", "refuse", "no", "not now", "disallow", "block"
    ]
    private static let refusalPrefixes = ["don't ", "do not ", "deny ", "decline ", "reject ", "never "]

    static func normalized(_ name: String) -> String {
        ButtonSelection.cleaned(name).replacingOccurrences(of: "’", with: "'").lowercased()
    }

    static func isRefusal(_ name: String) -> Bool {
        let text = normalized(name)
        return refusals.contains(text) || refusalPrefixes.contains { text.hasPrefix($0) }
    }

    /// `needsRefusal` marks labels that also appear outside permission cards,
    /// such as the Send button beside a chat box.
    private static func grant(_ name: String, _ selection: ButtonSelection) -> (rank: Int, needsRefusal: Bool)? {
        let text = normalized(name)
        switch text {
        case "allow", "allow once": return selection.allow ? (1, false) : nil
        case "approve", "approve once": return selection.approve ? (1, false) : nil
        case "accept request": return selection.accept ? (1, false) : nil
        case "accept": return selection.accept ? (1, true) : nil
        case "send": return selection.send ? (1, true) : nil
        case "yes": return selection.yes ? (1, true) : nil
        default:
            if text == "always allow" || text.hasPrefix("always allow ") { return selection.allow ? (0, true) : nil }
            if text.hasPrefix("allow for this ") { return selection.allow ? (1, true) : nil }
            return nil
        }
    }

    /// Buttons to press, best first: “Always allow” ahead of a single grant,
    /// then top to bottom.
    static func picks(_ nodes: [ApprovalNode], selection: ButtonSelection) -> [ApprovalPick] {
        let refusalFrames = nodes.filter { $0.kind == .button && $0.names.contains(where: isRefusal) }.map(\.frame)
        var found: [(rank: Int, frame: CGRect, pick: ApprovalPick)] = []
        for (index, node) in nodes.enumerated() {
            guard node.kind == .button, node.enabled, node.pressable,
                  node.frame.width >= 16, node.frame.height >= 12,
                  !node.names.contains(where: isRefusal) else { continue }
            guard let (name, rule) = node.names.lazy.compactMap({ name in
                grant(name, selection).map { (name, $0) }
            }).first else { continue }
            if rule.needsRefusal && !refusalFrames.contains(where: { isPaired(node.frame, $0) }) { continue }
            found.append((rule.rank, node.frame, ApprovalPick(index: index, label: ButtonSelection.cleaned(name),
                                                              context: context(of: node.frame, in: nodes))))
        }
        return found.sorted {
            if $0.rank != $1.rank { return $0.rank < $1.rank }
            if $0.frame.minY != $1.frame.minY { return $0.frame.minY < $1.frame.minY }
            return $0.frame.minX < $1.frame.minX
        }.map(\.pick)
    }

    /// Allow and Deny sit side by side, or are stacked in the same column.
    private static func isPaired(_ a: CGRect, _ b: CGRect) -> Bool {
        let gapX = max(a.minX, b.minX) - min(a.maxX, b.maxX)
        let gapY = max(a.minY, b.minY) - min(a.maxY, b.maxY)
        return (abs(a.midY - b.midY) <= 12 && gapX <= 240) || (gapX < 0 && gapY <= 28)
    }

    private static func context(of button: CGRect, in nodes: [ApprovalNode]) -> String {
        // The closest few lines above the button, wherever the card is on screen.
        func distance(_ frame: CGRect) -> CGFloat? {
            let up = button.midY - frame.midY
            let across = max(0, frame.minX - button.maxX, button.minX - frame.maxX)
            return up >= -4 && up <= 260 && across <= 300 && frame.height > 0 ? up + across : nil
        }
        return nodes.compactMap { node in
            node.kind == .text ? distance(node.frame).map { (node, $0) } : nil
        }.sorted { $0.1 < $1.1 }.prefix(6).sorted { $0.0.frame.minY < $1.0.frame.minY }
            .map { $0.0.names[0] }.joined(separator: " · ")
    }
}

/// Limits repeats on a button that does not respond, without delaying the
/// next queued request.
struct ApprovalPacer<ID: Equatable> {
    static var retryAfter: TimeInterval { 2.5 }
    static var backoff: TimeInterval { 30 }
    /// Changing text near a button must not turn into rapid pressing.
    static var minimumGap: TimeInterval { 0.8 }
    static var maximumTries: Int { 3 }
    private struct Attempt { let id: ID; let context: String; var tries: Int; var last: TimeInterval }
    private var attempts: [Attempt] = []

    func allows(_ id: ID, context: String, at now: TimeInterval) -> Bool {
        if attempts.contains(where: { $0.id == id && now - $0.last < Self.minimumGap }) { return false }
        guard let old = attempts.last(where: { $0.id == id && $0.context == context }) else { return true }
        return now - old.last >= (old.tries < Self.maximumTries ? Self.retryAfter : Self.backoff)
    }

    /// True once a request has ignored every quick retry.
    func isStuck(_ id: ID, context: String) -> Bool {
        attempts.contains { $0.id == id && $0.context == context && $0.tries >= Self.maximumTries }
    }

    mutating func record(_ id: ID, context: String, at now: TimeInterval) {
        if let i = attempts.firstIndex(where: { $0.id == id && $0.context == context }) {
            attempts[i].tries += 1
            attempts[i].last = now
        } else {
            attempts.append(Attempt(id: id, context: context, tries: 1, last: now))
        }
        attempts.removeAll { now - $0.last > 120 }
    }
}
