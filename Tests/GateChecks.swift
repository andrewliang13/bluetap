import Foundation

@main
struct GateChecks {
    static let send = ButtonHit(label: "Send", rect: CGRect(x: 55, y: 1195, width: 190, height: 60))
    static let accept = ButtonHit(label: "Accept request", rect: CGRect(x: 55, y: 1195, width: 280, height: 60))
    static let moved = ButtonHit(label: "Send", rect: send.rect.offsetBy(dx: 0, dy: 80))

    static func main() {
        let point = Mapping.center(of: send.rect, pixels: CGSize(width: 1136, height: 2048),
                                   bounds: CGRect(x: -800, y: 50, width: 568, height: 1024))
        precondition(point == CGPoint(x: -725, y: 662.5))
        precondition(Mapping.center(of: send.rect, pixels: CGSize(width: 1136, height: 1024),
                                    bounds: CGRect(x: 50, y: 50, width: 568, height: 512)) == nil)
        let allow = ButtonHit(label: "Allow", rect: send.rect)
        var selection = ButtonSelection()
        precondition(selection.other && selection.includes("Allow") && selection.includes("Send") && selection.includes("Allow once"))
        precondition(!selection.includes("Don’t allow") && !selection.includes("Cancel") && !selection.includes("Decline") && !selection.includes("Deny"))
        selection = ButtonSelection(send: false, accept: false, allow: true, yes: false, approve: false, other: false)
        precondition(selection.hasAny && selection.includes("Allow") && selection.includes("Allow once") && !selection.includes("Send"))
        precondition(!selection.includes("Accept request") && selection.includes("Always allow"))
        precondition(ButtonSelection.canonical("ALLOW") == "Allow" && ButtonSelection.canonical("Allow once") == "Allow")
        precondition(ButtonSelection.canonical("Allow once V") == "Allow" && ButtonSelection.canonical("Send?") == nil)
        precondition(ButtonSelection.canonical("Don’t allow") == nil && ButtonSelection.same("Allow once", "Allow"))
        precondition(!selection.includes("Yes") && !selection.includes("Approve"))
        selection.other = true
        precondition(!selection.includes("YES") && selection.includes("Next") && !selection.includes(""))
        precondition(!selection.includes("Don't accept") && !selection.includes("Stop"))
        precondition(ButtonSelection.canonical("APPROVE") == "Approve" && ButtonSelection.canonical("Yes") == "Yes")
        multiple()
        queuedAndMirroredAutoPress()
        simultaneousLabels()
        var gate = ClickGate()
        precondition(gate.observe([send, allow], at: 0) == .settling)
        precondition(gate.observe([allow], at: 0.1) == .settling)
        precondition(gate.observe([allow], at: 0.18) == .ready)
        gate.didPress(allow, at: 0.18)
        precondition(gate.observe([allow], at: 0.4) == .held)
        precondition(gate.observe([send], at: 1) == .settling)
        precondition(gate.observe([send], at: 1.064) == .settling)
        precondition(gate.observe([moved], at: 1.07) == .settling)
        precondition(gate.observe([send, accept], at: 2) == .settling)
        gate.interrupt()
        precondition(gate.observe([send], at: 2.1) == .settling)
        gate.interrupt()
        precondition(gate.observe([send], at: 3) == .settling)
        precondition(gate.observe([send], at: 3.07) == .ready)
        gate.didPress(send, at: 3.07)
        precondition(gate.observe([send], at: 4) == .held)
        precondition(gate.observe([], at: 4.1) == .none)
        precondition(gate.observe([], at: 4.18) == .none)
        precondition(gate.observe([send], at: 4.19) == .held)
        precondition(gate.observe([moved], at: 24.8) == .held)
        // Long OCR dropout over the moved button and a transient missing frame.
        precondition(gate.observe([], at: 25) == .none)
        precondition(gate.observe([], candidates: [moved.rect], at: 25.2) == .none)
        precondition(gate.observe([], candidates: [moved.rect], at: 26) == .none)
        precondition(gate.observe([moved], at: 26.1) == .held)
        precondition(gate.observe([accept], at: 26.2) == .settling)
        precondition(gate.observe([accept], at: 26.28) == .ready)
        gate.didPress(accept, at: 26.28)
        precondition(gate.observe([send], at: 26.29) == .settling)
        precondition(gate.observe([send], at: 26.4) == .settling)
        precondition(gate.observe([send], at: 26.41) == .ready)
        gate.didPress(send, at: 26.41)
        precondition(gate.observe([], at: 27) == .none)
        gate.interrupt()
        precondition(gate.observe([], at: 27.8) == .none)
        precondition(gate.observe([send], at: 28.1) == .held)
        precondition(gate.observe([], at: 28.2) == .none)
        precondition(gate.observe([], at: 28.30) == .none)
        precondition(gate.observe([send], at: 28.32) == .settling)
        precondition(gate.observe([send], at: 28.4) == .ready)
        gate.didPress(send, at: 28.4)
        precondition(gate.observe([send], at: 28.5) == .held)
        gate.previousControlDestroyed()
        precondition(gate.observe([send], at: 28.51) == .settling)
        precondition(gate.observe([send], at: 28.60) == .ready)
        print("Passed position, movement, duplicate, ordering, interruption, OCR, spacing and replacement checks.")
        stress()
    }

    static func multiple() {
        let side = ButtonHit(label: "Accept request", rect: CGRect(x: 1093, y: 727, width: 134, height: 33))
        let chat = ButtonHit(label: side.label, rect: CGRect(x: 353, y: 1179, width: 135, height: 32))
        let yes = ButtonHit(label: "Yes", rect: CGRect(x: 100, y: 100, width: 60, height: 30))
        var gate = ClickGate()
        precondition(gate.observe([chat, side], at: 0) == .settling)
        precondition(gate.observe([yes, side, chat], at: 0.08) == .ready)
        precondition(gate.candidate?.rect == side.rect)
        gate.didPress(side, at: 0.08)
        gate.previousControlDestroyed()
        precondition(gate.observe([chat], at: 0.15) == .held)
        precondition(gate.observe([chat, yes], at: 0.21) == .settling)
        precondition(gate.observe([yes, chat], at: 0.30) == .ready)
        precondition(gate.candidate?.label == "Yes")
        gate.didPress(yes, at: 0.30)
        precondition(gate.observe([yes, chat], at: 0.51) == .held)
        precondition(gate.observe([chat], at: 0.75) == .held)
        precondition(gate.observe([], at: 0.80) == .none)
        precondition(gate.observe([], at: 0.91) == .none)
        precondition(gate.observe([chat], at: 0.95) == .settling)
        precondition(gate.observe([side, chat], at: 1.05) == .ready)
        precondition(gate.candidate?.rect == chat.rect)
        precondition(gate.observe([side, chat], skipping: [chat], at: 1.1) == .settling)
        precondition(gate.candidate?.rect == side.rect)
        var order = ButtonOrder()
        let left = ButtonHit(label: "Approve", rect: side.rect.offsetBy(dx: -200, dy: 0))
        precondition(order.update([side, left]).first?.label == "Approve")
        // Preserve arrival order when switching from preview to watching.
        var fromPreview = ClickGate(order: order)
        precondition(fromPreview.observe([yes, side, left], at: 0) == .settling)
        precondition(fromPreview.candidate?.label == "Approve")
    }

    static func queuedAndMirroredAutoPress() {
        let side = ButtonHit(label: "Accept request", rect: CGRect(x: 1093, y: 727, width: 134, height: 33))
        let chat = ButtonHit(label: side.label, rect: CGRect(x: 353, y: 1179, width: 135, height: 32))
        // Mirrored copy: holds briefly so a true mirror can disappear, then
        // releases after mirrorGrace if the pressed control was destroyed and a copy remains.
        var mirrorGate = ClickGate(mirrorGrace: 0.70, repressInterval: 1.25)
        precondition(mirrorGate.observe([chat, side], at: 0) == .settling)
        precondition(mirrorGate.observe([chat, side], at: 0.08) == .ready)
        mirrorGate.didPress(side, at: 0.08)
        mirrorGate.previousControlDestroyed()
        precondition(mirrorGate.observe([chat], at: 0.30) == .held)
        precondition(mirrorGate.observe([chat], at: 0.77) == .held)
        precondition(mirrorGate.observe([chat], at: 0.79) == .settling)
        precondition(mirrorGate.observe([chat], at: 0.87) == .ready)
        precondition(mirrorGate.candidate?.rect == chat.rect)

        // Persistent / reused DOM button in a queue: re-presses after repressInterval.
        var queueGate = ClickGate(mirrorGrace: 0.70, repressInterval: 1.25)
        precondition(queueGate.observe([side], at: 0) == .settling)
        precondition(queueGate.observe([side], at: 0.08) == .ready)
        queueGate.didPress(side, at: 0.08)
        precondition(queueGate.observe([side], at: 1.00) == .held)
        precondition(queueGate.observe([side], at: 1.32) == .held)
        precondition(queueGate.observe([side], at: 1.34) == .settling)
        precondition(queueGate.observe([side], at: 1.42) == .ready)
        print("Passed mirrored-grace and queued-button auto-press checks.")
    }

    // All five controls stay in place while new observations arrive in
    // varying order. Only the next distinct label may qualify.
    static func simultaneousLabels() {
        let labels = ["Send", "Accept request", "Allow", "Yes", "Approve"]
        let batch = labels.enumerated().map { index, label in
            ButtonHit(label: label, rect: CGRect(x: 24, y: 36 + index * 50, width: 140, height: 32))
        }
        var gate = ClickGate()
        var received = [String]()
        for i in 0..<100 {
            let time = Double(i) * 0.02
            let hits = i.isMultiple(of: 2) ? Array(batch.reversed()) : batch
            if gate.observe(hits, candidates: hits.map(\.rect), at: time) == .ready {
                let candidate = gate.candidate!
                received.append(candidate.label)
                gate.didPress(candidate, at: time)
            }
        }
        precondition(received == labels)
        print("Five simultaneous labels each became ready once in visual order.")
    }

    // Deterministic virtual clock. Vary render/timer phase, jitter, spacing,
    // label reuse and duplicate frames. Every target must get exactly one action.
    static func stress() {
        var gate = ClickGate()
        var clock = 0.0, last = -1.0, seed: UInt64 = 217
        var latencies: [Int] = []
        func random(_ limit: Int) -> Int {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Int((seed >> 32) % UInt64(limit))
        }
        func tick() { clock += Double(18 + random(5)) / 1000 }
        var button = send
        for id in 0..<10_000 {
            if id > 0 {
                switch id % 4 {
                case 0:
                    // In-place replacement with the same label and a destroyed AX object.
                    gate.previousControlDestroyed()
                case 1:
                    // Same label after a 140–176 ms blank.
                    for _ in 0..<8 {
                        precondition(gate.observe([], at: clock) == .none)
                        tick()
                    }
                default:
                    button = button.label == "Send" ? accept : send
                }
            }
            let start = clock
            var presses = 0
            for _ in 0..<(10 + random(16)) {
                let jittered = ButtonHit(label: button.label, rect: button.rect.offsetBy(dx: CGFloat(random(3)-1), dy: 0))
                let decision = gate.observe([jittered], at: clock)
                if decision == .ready {
                    precondition(clock - last >= ClickGate.minimumGap && clock - start >= ClickGate.settle)
                    last = clock
                    presses += 1
                    latencies.append(Int(((clock - start)*1000).rounded()))
                    gate.didPress(jittered, at: clock)
                }
                tick()
            }
            precondition(presses == 1)
            tick()
            precondition(gate.observe([button], at: clock) == .held)
            tick()
        }
        latencies.sort()
        print("10,000 simulated appearances, \(latencies.count) actions, 0 misses, 0 duplicates. Simulated recognition-to-ready p50 \(latencies[5000]) ms, p95 \(latencies[9500]) ms.")
    }
}
