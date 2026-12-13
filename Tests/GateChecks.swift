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
        var gate = ClickGate()
        precondition(gate.observe([send], at: 1) == .settling)
        precondition(gate.observe([send], at: 1.064) == .settling)
        precondition(gate.observe([moved], at: 1.07) == .settling)
        precondition(gate.observe([send, accept], at: 2) == .ambiguous)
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
        print("Passed position, movement, duplicate, ambiguity, interruption, OCR, spacing and replacement checks.")
        stress()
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
            precondition(gate.observe([send, accept], at: clock) == .ambiguous)
            tick()
            precondition(gate.observe([button], at: clock) == .held)
            tick()
        }
        latencies.sort()
        print("10,000 simulated appearances, \(latencies.count) actions, 0 misses, 0 duplicates. Simulated recognition-to-ready p50 \(latencies[5000]) ms, p95 \(latencies[9500]) ms.")
    }
}
