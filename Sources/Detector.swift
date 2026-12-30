import Foundation

struct Options {
    var cpu = true
    var writes = true
}

struct Alert: Identifiable {
    let id: String
    let title: String
    let detail: String
    let symbol: String
    let since: Date
    var message: String { "\(title) · \(detail)" }
}

struct Reading {
    let sample: Sample
    let busy: Double?
    let writes: Double?
    let alerts: [Alert]
    let notify: [Alert]
}

struct Detector {
    let physicalMemory: UInt64
    init(physicalMemory: UInt64 = ProcessInfo.processInfo.physicalMemory) {
        self.physicalMemory = physicalMemory
    }

    var appLimit: UInt64 { max(2 * GiB, physicalMemory / 4) }
    private var previous: Sample?
    private var swaps: [(time: Date, bytes: UInt64)] = []
    private var started: [String: Date] = [:]
    private var active: Set<String> = []
    private var notified: [String: Date] = [:]
    private struct Rise {
        let start: Date
        let baseline: UInt64
        var peak: UInt64
        var confirmed: Bool
        var steps = 0
    }
    private var rises: [Int: Rise] = [:]
    var needsFollowUp: Bool {
        if !started.isEmpty || rises.values.contains(where: { $0.peak - $0.baseline >= 512 * MiB }) {
            return true
        }
        if let latest = swaps.last?.bytes, let low = swaps.lazy.map(\.bytes).min() {
            return latest - low >= 512 * MiB
        }
        return false
    }

    // A long gap can mean sleep. Do not count it as evidence of sustained load.
    mutating func resetWindow() {
        previous = nil
        started.removeAll()
        swaps.removeAll()
        active.removeAll()
        rises.removeAll()
    }

    mutating func update(_ sample: Sample, options: Options = Options()) -> Reading {
        let now = sample.timestamp
        if let old = previous, !(0...75).contains(now.timeIntervalSince(old.timestamp)) {
            resetWindow()
        }
        let seconds = previous.map { now.timeIntervalSince($0.timestamp) } ?? 0
        let stats = sample.system
        let writes = Self.writeRate(previous?.system.diskWrites, stats.diskWrites, seconds)
        let busy = Self.busy(previous?.system.cpu, stats.cpu)
        let prior = Dictionary((previous?.processes ?? []).map { ($0.pid, $0) },
                               uniquingKeysWith: { first, _ in first })
        var observed: [String: Date] = [:]
        var alerts: [Alert] = []
        var notify: [Alert] = []
        notified = notified.filter { (0..<600).contains(now.timeIntervalSince($0.value)) }

        // Each candidate must appear in consecutive samples. Cooldown is per
        // signal and name, so a restarting service cannot produce a sound loop.
        func observe(_ id: String, _ bucket: String, _ title: String, _ detail: String,
                     _ symbol: String, after duration: Double, interval: Double = 0) {
            let since = started[id] ?? now.addingTimeInterval(-interval)
            observed[id] = since
            guard active.contains(id) || now.timeIntervalSince(since) >= duration else { return }
            let alert = Alert(id: id, title: title, detail: detail, symbol: symbol, since: since)
            alerts.append(alert)
            if !active.contains(id), notified[bucket] == nil {
                notify.append(alert)
                notified[bucket] = now
            }
        }

        if stats.pressure == 4 {
            observe("pressure", "pressure", "Critical memory pressure",
                    "macOS is running short on memory", "memorychip", after: 0)
        }

        // Compare with the smallest swap reading in the last two minutes.
        swaps.removeAll { now.timeIntervalSince($0.time) > 120 }
        if let used = stats.swap {
            if let low = swaps.map(\.bytes).min(), used > low, used - low >= 2 * GiB {
                observe("swap", "swap", "Swap is growing fast",
                        "+\(Units.memory(used - low)) within 2 min", "arrow.up.right", after: 0)
            }
            swaps.append((now, used))
        }

        var nextRises: [Int: Rise] = [:]
        for process in sample.processes {
            let special = process.isSpotlight
            let bytes = process.bytes
            let threshold = special ? 3 * GiB : appLimit
            let emergency = special ? 5 * GiB : appLimit * 2
            let old = prior[process.pid]
            // Track growth for any process. Keep a single baseline only while it grows.
            var growth: UInt64?
            if let old, old.name == process.name, seconds >= 1,
               (old.cpuSeconds ?? 0) <= (process.cpuSeconds ?? .infinity) {
                var rise = rises[process.pid] ?? Rise(start: now.addingTimeInterval(-seconds),
                    baseline: old.bytes, peak: old.bytes, confirmed: false)
                if rise.confirmed && bytes >= rise.peak - rise.peak / 5 && bytes > rise.baseline {
                    rise.peak = max(bytes, rise.peak)
                    nextRises[process.pid] = rise
                    growth = bytes - rise.baseline
                } else if bytes > old.bytes && bytes - old.bytes >= 128 * MiB {
                    let delta = bytes - rise.baseline
                    rise.peak = bytes
                    rise.steps += 1
                    rise.confirmed = rise.steps >= 2 && bytes >= 3 * GiB && delta >= 2 * GiB &&
                        now.timeIntervalSince(rise.start) >= 60
                    if rise.confirmed { growth = delta }
                    nextRises[process.pid] = rise
                }
            }
            if bytes >= threshold - threshold / 5 || growth != nil {
                let id = "ram/\(process.pid)/\(process.name)"
                if bytes >= threshold || active.contains(id) || growth != nil {
                    let gain = growth.map { " (+\(Units.memory($0)))" } ?? ""
                    observe(id, "ram/\(process.name)", process.name,
                            "\(Units.memory(bytes))\(gain)  ·  PID \(process.pid)", "memorychip",
                            after: bytes >= emergency || growth != nil ? 0 : (special ? 60 : 90))
                }
            }

            // TIME includes CPU time on all cores. One saturated core is 100%.
            if options.cpu, seconds >= 1, let old, old.name == process.name,
               let a = old.cpuSeconds, let b = process.cpuSeconds, b >= a {
                let usage = (b - a) * 100 / seconds
                let limit: Double = special ? 90 : 200
                guard usage >= limit * 0.8 else { continue }
                let cpuKey = "cpu/\(process.pid)/\(process.name)"
                if usage.isFinite, usage >= limit * (active.contains(cpuKey) ? 0.8 : 1) {
                    observe(cpuKey, "cpu/\(process.name)", process.name,
                            "\(String(format: "%.0f", usage))% CPU  ·  PID \(process.pid)", "cpu",
                            after: 300, interval: seconds)
                }
            }
        }
        if options.writes, let rate = writes,
           rate >= Double(MiB) * (active.contains("disk") ? 40 : 50) {
            observe("disk", "disk", "Sustained disk writes",
                    "\(Units.rate(rate)) across all drives", "internaldrive", after: 120, interval: seconds)
        }
        previous = sample
        rises = nextRises
        started = observed
        active = Set(alerts.map(\.id))
        return Reading(sample: sample, busy: busy, writes: writes, alerts: alerts, notify: notify)
    }

    private static func writeRate(_ old: [UInt64: UInt64]?, _ new: [UInt64: UInt64]?,
                                  _ seconds: Double) -> Double? {
        guard let old, let new, seconds > 0 else { return nil }
        // Only compare counters for the same devices across the two reads.
        let deltas = new.compactMap { id, value -> Double? in
            guard let start = old[id], value >= start else { return nil }
            return Double(value - start)
        }
        return deltas.isEmpty ? nil : deltas.reduce(0, +) / seconds
    }

    private static func busy(_ old: [UInt64]?, _ new: [UInt64]?) -> Double? {
        guard let old, let new, old.count == 4, new.count == 4 else { return nil }
        let delta = zip(old, new).map { Double(UInt32(truncatingIfNeeded: $1) &- UInt32(truncatingIfNeeded: $0)) }
        let total = delta.reduce(0, +)
        return total > 0 ? 100 * (1 - delta[3] / total) : nil
    }
}
