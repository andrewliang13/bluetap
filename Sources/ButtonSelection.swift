/// All enabled labels can be reviewed. Only the bundled practice window
/// runs its own sequence automatically.
struct ButtonSelection {
    var send = true
    var accept = true
    var allow = true
    var yes = true
    var approve = true
    var other = false

    var hasAny: Bool { send || accept || allow || yes || approve || other }

    func includes(_ label: String) -> Bool {
        switch Self.canonical(label) {
        case "Send": return send
        case "Accept request": return accept
        case "Allow": return allow
        case "Yes": return yes
        case "Approve": return approve
        default: return other && !label.isEmpty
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
