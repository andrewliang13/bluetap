import Foundation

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

    private static let trailingJunk = CharacterSet(charactersIn: "⌄˅∨▾▼﹀˄▲")

    var hasAny: Bool { send || accept || allow || yes || approve || other }

    func includes(_ label: String) -> Bool {
        let trimmed = Self.cleaned(label)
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

    static func cleaned(_ title: String) -> String {
        var text = title.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        while let last = text.unicodeScalars.last, trailingJunk.contains(last) {
            text.removeLast()
            text = text.trimmingCharacters(in: .whitespaces)
        }
        return text
    }

    static func canonical(_ title: String) -> String? {
        let text = cleaned(title)
        if let label = exact(text) { return label }
        let parts = text.split(separator: " ")
        guard parts.count >= 2, isChevronToken(String(parts.last!)) else { return nil }
        return exact(parts.dropLast().joined(separator: " "))
    }

    private static func exact(_ title: String) -> String? {
        switch title.lowercased() {
        case "send": return "Send"
        case "accept request": return "Accept request"
        case "allow", "allow once", "always allow": return "Allow"
        case "yes": return "Yes"
        case "approve": return "Approve"
        default: return nil
        }
    }

    private static func isChevronToken(_ token: String) -> Bool {
        let value = token.lowercased()
        return value == "v" || trailingJunk.contains(value.unicodeScalars.first!) && value.count == 1
    }

    static func same(_ a: String, _ b: String) -> Bool {
        if a.caseInsensitiveCompare(b) == .orderedSame { return true }
        let left = canonical(a) ?? cleaned(a)
        let right = canonical(b) ?? cleaned(b)
        return left.caseInsensitiveCompare(right) == .orderedSame
    }
}
