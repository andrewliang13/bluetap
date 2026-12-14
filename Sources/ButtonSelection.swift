/// All enabled labels can be pressed automatically or reviewed manually.
struct ButtonSelection {
    var send = true
    var accept = true
    var allow = true
    var yes = true
    var approve = true
    var other = true

    private static let excludedOther: Set<String> = [
        "cancel", "decline", "deny", "reject", "no", "stop", "close", "dismiss",
        "disallow", "disapprove", "delete", "remove", "block", "report",
        "don't send", "don’t send", "do not send",
        "don't allow", "don’t allow", "do not allow",
        "don't accept", "don’t accept", "do not accept",
        "don't approve", "don’t approve", "do not approve",
        "not now", "never", "skip", "ignore", "back"
    ]

    var hasAny: Bool { send || accept || allow || yes || approve || other }

    func includes(_ label: String) -> Bool {
        let trimmed = label.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        guard !trimmed.isEmpty else { return false }
        switch Self.canonical(trimmed) {
        case "Send": return send
        case "Accept request": return accept
        case "Allow": return allow
        case "Yes": return yes
        case "Approve": return approve
        default: return other && !Self.excludedOther.contains(trimmed.lowercased())
        }
    }

    static func canonical(_ title: String) -> String? {
        switch title.lowercased() {
        case "send": return "Send"
        case "accept request": return "Accept request"
        case "allow": return "Allow"
        case "yes": return "Yes"
        case "approve": return "Approve"
        default: return nil
        }
    }
}
