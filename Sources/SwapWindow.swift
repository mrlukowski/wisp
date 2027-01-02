import Foundation

// Detector resets this window on wake, clock rollback and long sampling gaps.
struct SwapWindow {
    private var readings: [(time: Date, bytes: UInt64)] = []
    private(set) var growth: UInt64?
    private(set) var estimated = false
    var count: Int { readings.count }

    mutating func update(at now: Date, bytes: UInt64?) {
        let boundary = now.addingTimeInterval(-120)
        // Keep one preceding observation only when useful for interpolation.
        while readings.count > 1, readings[1].time <= boundary { readings.removeFirst() }
        estimated = false
        guard let bytes else {
            if let last = readings.last, last.time < boundary { readings.removeAll() }
            growth = nil
            return
        }

        if readings.last?.time == now { readings.removeLast() }
        // Allow even one reading per second, but bound bursts of manual checks.
        if readings.count >= 128 { readings.removeFirst() }
        readings.append((now, bytes))

        let before = readings[0]
        let inside = readings.dropFirst(before.time < boundary ? 1 : 0)
        let low = inside.lazy.map(\.bytes).min() ?? bytes
        growth = bytes - low

        // Only a rising segment can give a lower estimate than every measured
        // value inside the window. Work on deltas to preserve byte precision.
        guard before.time < boundary, before.bytes < low, let after = inside.first else { return }
        let elapsed = boundary.timeIntervalSince(before.time)
        let span = after.time.timeIntervalSince(before.time)
        let delta = (Double(after.bytes - before.bytes) * elapsed / span).rounded(.up)
        if delta < Double(low - before.bytes) {
            growth = bytes - before.bytes - UInt64(delta)
            estimated = true
        }
    }
}
