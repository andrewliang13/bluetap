import CoreGraphics
import Foundation

@main
struct ApprovalChecks {
    static func button(_ name: String, _ x: CGFloat, _ y: CGFloat, enabled: Bool = true, pressable: Bool = true) -> ApprovalNode {
        ApprovalNode(kind: .button, names: [name], frame: CGRect(x: x, y: y, width: 100, height: 32),
                     enabled: enabled, pressable: pressable)
    }
    static func text(_ value: String, _ x: CGFloat, _ y: CGFloat) -> ApprovalNode {
        ApprovalNode(kind: .text, names: [value], frame: CGRect(x: x, y: y, width: 300, height: 18))
    }
    static func labels(_ nodes: [ApprovalNode], _ selection: ButtonSelection = ButtonSelection()) -> [String] {
        ApprovalRules.picks(nodes, selection: selection).map(\.label)
    }

    static func main() {
        // Muse and Grok Bot cards.
        precondition(labels([button("Accept request", 0, 100), button("Don't accept", 110, 100)]) == ["Accept request"])
        precondition(labels([button("Deny", 0, 100), button("Allow once", 110, 100)]) == ["Allow once"])
        precondition(labels([button("Send", 0, 100), button("Don’t send", 110, 100)]) == ["Send"])
        precondition(labels([button("Yes", 0, 100), button("No", 0, 140)]) == ["Yes"])
        precondition(labels([button("Allow once", 0, 50), button("Deny", 110, 50), button("Always allow in this chat", 220, 50)])
                     == ["Always allow in this chat", "Allow once"])

        // Everything else stays alone, even with “Other” enabled.
        precondition(labels([button("Send", 600, 700)]) == [], "chat box")
        precondition(labels([button("Send", 600, 700), button("Deny", 600, 300)]) == [], "chat box below a card")
        let chrome = ["New Bot", "Update", "Search", "Share", "Call", "Invite", "Start voice input", "Delete", "Continue",
                      "Allow access to Mail", "Allowed once", "Deny", "Don't allow", "Do not allow", "Cancel", "Always allow"]
        for name in chrome { precondition(labels([button(name, 0, 0)]) == [], name) }
        precondition(labels([button("Allow", 0, 0, enabled: false), button("Allow", 0, 80, pressable: false)]) == [])
        precondition(labels([ApprovalNode(kind: .button, names: ["Don't allow", "Allow"], frame: CGRect(x: 0, y: 0, width: 90, height: 30))]) == [])

        // Per-label switches.
        var off = ButtonSelection()
        off.allow = false
        precondition(labels([button("Allow once", 0, 0), button("Deny", 110, 0), button("Approve", 0, 90)], off) == ["Approve"])

        // Same button, next request.
        let first = ApprovalRules.picks([text("Send to a@x.com", 0, 60), button("Allow once", 0, 100)], selection: .init())[0]
        let second = ApprovalRules.picks([text("Send to b@x.com", 0, 60), button("Allow once", 0, 100)], selection: .init())[0]
        precondition(first.context == "Send to a@x.com" && first.context != second.context)
        var pacer = ApprovalPacer<Int>()
        precondition(pacer.allows(1, context: "a", at: 0))
        pacer.record(1, context: "a", at: 0)
        precondition(!pacer.allows(1, context: "b", at: 0.5), "minimum gap")
        precondition(!pacer.allows(1, context: "a", at: 1) && pacer.allows(1, context: "b", at: 1) && pacer.allows(2, context: "a", at: 1))
        precondition(pacer.allows(1, context: "a", at: 2.6))
        pacer.record(1, context: "a", at: 2.6)
        pacer.record(1, context: "a", at: 5.2)
        precondition(pacer.isStuck(1, context: "a") && !pacer.allows(1, context: "a", at: 10) && pacer.allows(1, context: "a", at: 36))
        print("Passed approval label, chat box, pairing, priority, queue and retry checks.")
    }
}
