import Foundation

struct Options: Equatable {
    var cpu = true
    var writes = true
    var thresholds = Thresholds.balanced
}

enum Severity: Int, Comparable {
    case warning, critical, emergency
    static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
    var title: String {
        switch self {
        case .warning: return "Warning"
        case .critical: return "Critical"
        case .emergency: return "Emergency"
        }
    }
}

struct Alert: Identifiable {
    let id: String
    let title: String
    let detail: String
    let symbol: String
    let since: Date
    var severity: Severity = .warning
    var priority: Int { id == "pressure" ? Severity.emergency.rawValue + 1 : severity.rawValue }
    var message: String { "\(title) · \(detail)" }
}

struct Reading {
    let sample: Sample
    let busy: Double?
    let writes: Double?
    let alerts: [Alert]
    let notify: [Alert]
    var events: [Alert] = []
}

struct Detector {
    let physicalMemory: UInt64
    init(physicalMemory: UInt64 = ProcessInfo.processInfo.physicalMemory) {
        self.physicalMemory = physicalMemory
    }

    private var applied = Options()
    var appLimit: UInt64 { applied.thresholds.memoryLimit(physicalMemory) }
    private var previous: Sample?
    private var swaps = SwapWindow()
    private var started: [String: Date] = [:]
    // Keep the high-water mark only for the lifetime of the incident.
    private var active: [String: Severity] = [:]
    private var notified: [String: (time: Date, severity: Severity)] = [:]
    private(set) var pressureAlert: Alert?
    private(set) var pressureLevel: Int?
    private var pressureNotified: Date?
    private struct Rise {
        let start: Date
        let baseline: UInt64
        var peak: UInt64
        var confirmed: Bool
        var steps = 0
    }
    private var rises: [Int: Rise] = [:]
    var swapCount: Int { swaps.count }
    var stateCounts: (pending: Int, active: Int, rises: Int, cooldowns: Int) {
        (started.count, active.count, rises.count, notified.count)
    }
    var needsFollowUp: Bool {
        pressureAlert != nil || pressureLevel == 2 || !started.isEmpty ||
            (swaps.growth ?? 0) >= 512 * MiB ||
            rises.values.contains { $0.peak - $0.baseline >= 512 * MiB }
    }

    // Both dispatch events and sampled metrics go through the same transition.
    // A failed process read or a missing counter cannot confirm recovery.
    mutating func updatePressure(_ level: Int?, at now: Date, cooldown: TimeInterval)
        -> (event: Alert, notify: Bool)? {
        guard let level else { return nil }
        pressureLevel = level
        if level == 1 { pressureAlert = nil }
        guard level == 4, pressureAlert == nil else { return nil }
        let alert = Alert(id: "pressure", title: "Critical memory pressure",
                          detail: "macOS is running short on memory", symbol: "memorychip",
                          since: now, severity: .critical)
        pressureAlert = alert
        let quiet = pressureNotified.map { (0..<cooldown).contains(now.timeIntervalSince($0)) } ?? false
        if !quiet { pressureNotified = now }
        return (alert, !quiet)
    }

    // A long gap can mean sleep. Do not count it as evidence of sustained load.
    mutating func resetWindow() {
        previous = nil
        started.removeAll()
        swaps = SwapWindow()
        active.removeAll()
        rises.removeAll()
    }

    mutating func update(_ sample: Sample, options: Options = Options(), ignorePressure: Bool = false) -> Reading {
        let now = sample.timestamp
        let limits = options.thresholds.valid ? options.thresholds : .balanced
        let oldLimits = applied.thresholds
        // Discard evidence only for rules affected by an edit. Do not count
        // time measured below the new threshold, or lose pressure/swap history.
        let cpuChanged = applied.cpu != options.cpu || oldLimits.cpuPercent != limits.cpuPercent ||
                         oldLimits.delays.cpu != limits.delays.cpu
        let diskChanged = applied.writes != options.writes || oldLimits.diskMBps != limits.diskMBps ||
                          oldLimits.delays.disk != limits.delays.disk
        let growthChanged = oldLimits.growthGB != limits.growthGB || oldLimits.delays.growth != limits.delays.growth
        let memoryChanged = oldLimits.memoryPercent != limits.memoryPercent ||
                            oldLimits.delays.memory != limits.delays.memory ||
                            oldLimits.delays.indexing != limits.delays.indexing
        if cpuChanged || diskChanged || memoryChanged {
            func keep(_ key: String) -> Bool {
                !(cpuChanged && key.hasPrefix("cpu/") || diskChanged && key == "disk" ||
                  memoryChanged && key.hasPrefix("ram/") && active[key] == nil)
            }
            started = started.filter { keep($0.key) }
            active = active.filter { keep($0.key) }
        }
        if growthChanged {
            // A settings edit must not split an already confirmed incident
            // that still qualifies or carry an unconfirmed trend forward.
            rises = rises.filter { _, rise in
                rise.confirmed && rise.peak - rise.baseline >= limits.growthBytes &&
                    now.timeIntervalSince(rise.start) >= Double(limits.delays.growth)
            }
        }
        applied = Options(cpu: options.cpu, writes: options.writes, thresholds: limits)
        if let old = previous, !(0...75).contains(now.timeIntervalSince(old.timestamp)) {
            resetWindow()
        }
        let seconds = previous.map { now.timeIntervalSince($0.timestamp) } ?? 0
        // Elapsed time is bounded by the gap check above. Round down to a whole
        // byte so a constant rate can alternate between adjacent byte counts.
        let minimumGrowth = UInt64(Double(128 * MiB) * seconds / 60)
        let stats = sample.system
        let writes = Self.writeRate(previous?.system.diskWrites, stats.diskWrites, seconds)
        let busy = Self.busy(previous?.system.cpu, stats.cpu)
        let prior = Dictionary((previous?.processes ?? []).map { ($0.pid, $0) },
                               uniquingKeysWith: { first, _ in first })
        var observed: [String: Date] = [:]
        var nextActive: [String: Severity] = [:]
        var alerts: [Alert] = []
        var events: [Alert] = []
        var notify: [Alert] = []
        notified = notified.filter { (0..<limits.cooldown).contains(now.timeIntervalSince($0.value.time)) }
        var candidates: [(alert: Alert, bucket: String)] = []

        // Each candidate must appear in consecutive samples. Cooldown is per
        // signal and name, so a restarting service cannot produce a sound loop.
        func observe(_ id: String, _ bucket: String, _ title: String, _ detail: String,
                     _ symbol: String, after duration: Double, interval: Double = 0,
                     severity: Severity = .warning) {
            let since = started[id] ?? now.addingTimeInterval(-interval)
            observed[id] = since
            let peak = active[id]
            guard peak != nil || now.timeIntervalSince(since) >= duration else { return }
            let alert = Alert(id: id, title: title, detail: detail, symbol: symbol, since: since, severity: severity)
            alerts.append(alert)
            nextActive[id] = max(peak ?? severity, severity)
            if let peak, severity <= peak { return }
            events.append(alert)
            // Only an active escalation can bypass a lower same-name cooldown.
            if let recent = notified[bucket], peak == nil || recent.severity >= severity { return }
            candidates.append((alert, bucket))
        }

        if !ignorePressure, let change = updatePressure(stats.pressure, at: now, cooldown: limits.cooldown) {
            events.append(change.event)
            if change.notify { notify.append(change.event) }
        }
        if let pressureAlert { alerts.append(pressureAlert) }

        swaps.update(at: now, bytes: stats.swap)
        if let growth = swaps.growth, growth >= 2 * GiB {
            let prefix = swaps.estimated ? "Estimated " : ""
            observe("swap", "swap", "Swap is growing fast",
                    "\(prefix)+\(Units.memory(growth)) within 2 min", "arrow.up.right", after: 0)
        }

        var nextRises: [Int: Rise] = [:]
        let appThreshold = appLimit
        let indexThreshold = limits.indexingMemory
        let growthThreshold = limits.growthBytes
        let criticalLimit = max(2 * GiB, physicalMemory - physicalMemory / 2)
        let emergencyLimit = max(criticalLimit + 1, physicalMemory - physicalMemory / 4)
        var memoryPIDs = Set<Int>()
        for process in sample.processes {
            let special = process.isSpotlight
            let bytes = process.bytes
            let threshold = special ? indexThreshold : appThreshold
            let old = prior[process.pid]
            let restarted = (old?.cpuSeconds ?? 0) > (process.cpuSeconds ?? .infinity)
            // Track growth for any process. Keep a single baseline only while it grows.
            var growth: UInt64?
            if let old, old.name == process.name, !restarted {
                var rise = rises[process.pid] ?? Rise(start: now.addingTimeInterval(-seconds),
                    baseline: old.bytes, peak: old.bytes, confirmed: false)
                if rise.confirmed && bytes >= rise.peak - rise.peak / 5 && bytes > rise.baseline {
                    rise.peak = max(bytes, rise.peak)
                    nextRises[process.pid] = rise
                    growth = bytes - rise.baseline
                } else if !growthChanged, seconds >= 1, bytes > old.bytes, bytes > rise.baseline,
                          bytes - old.bytes >= minimumGrowth {
                    let delta = bytes - rise.baseline
                    rise.peak = bytes
                    rise.steps += 1
                    rise.confirmed = rise.steps >= 2 && bytes >= 3 * GiB && delta >= growthThreshold &&
                        now.timeIntervalSince(rise.start) >= Double(limits.delays.growth)
                    if rise.confirmed { growth = delta }
                    nextRises[process.pid] = rise
                }
            }
            if bytes >= threshold - threshold / 5 || growth != nil, memoryPIDs.insert(process.pid).inserted {
                let id = "ram/\(process.pid)/\(process.name)"
                if restarted {
                    active[id] = nil
                    started[id] = nil
                }
                if bytes >= threshold || active[id] != nil || growth != nil {
                    let severity: Severity = bytes >= (special ? 8 * GiB : emergencyLimit) ? .emergency
                        : bytes >= (special ? 5 * GiB : criticalLimit) ? .critical : .warning
                    let gain = growth.map { " (+\(Units.memory($0)))" } ?? ""
                    let delay = special ? limits.delays.indexing : limits.delays.memory
                    observe(id, "ram/\(process.name)", process.name,
                            "\(severity.title) · \(Units.memory(bytes))\(gain)  ·  PID \(process.pid)", "memorychip",
                            after: severity > .warning || growth != nil ? 0 : Double(delay), severity: severity)
                }
            }

            // TIME includes CPU time on all cores. One saturated core is 100%.
            if options.cpu, !cpuChanged, seconds >= 1, let old, old.name == process.name,
               let a = old.cpuSeconds, let b = process.cpuSeconds, b >= a {
                let usage = (b - a) * 100 / seconds
                let limit = special ? limits.indexingCPU : Double(limits.cpuPercent)
                guard usage >= limit * 0.8 else { continue }
                let cpuKey = "cpu/\(process.pid)/\(process.name)"
                if usage.isFinite, usage >= limit * (active[cpuKey] != nil ? 0.8 : 1) {
                    observe(cpuKey, "cpu/\(process.name)", process.name,
                            "\(String(format: "%.0f", usage))% CPU  ·  PID \(process.pid)", "cpu",
                            after: Double(limits.delays.cpu), interval: seconds)
                }
            }
        }
        if options.writes, !diskChanged, let rate = writes,
           rate >= Double(MiB) * Double(limits.diskMBps) * (active["disk"] != nil ? 0.8 : 1) {
            observe("disk", "disk", "Sustained disk writes",
                    "\(Units.rate(rate)) across all drives", "internaldrive", after: Double(limits.delays.disk), interval: seconds)
        }
        previous = sample
        rises = nextRises
        started = observed
        active = nextActive
        // Pick the strongest simultaneous alert for each name, independent of top order.
        for (alert, bucket) in candidates.sorted(by: { $0.alert.priority > $1.alert.priority }) {
            if let prior = notified[bucket], prior.time == now, prior.severity >= alert.severity { continue }
            notify.append(alert)
            notified[bucket] = (now, alert.severity)
        }
        alerts.sort { $0.priority > $1.priority }
        return Reading(sample: sample, busy: busy, writes: writes, alerts: alerts, notify: notify, events: events)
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
