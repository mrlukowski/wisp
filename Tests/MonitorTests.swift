import Foundation

// Drive the same main-actor transitions as the dispatch source, without
// starting a timer, reading top, posting notifications or playing sounds.
extension DetectorTests {
    @MainActor static func monitorTests() -> Int {
        let cases: [@MainActor () -> Void] = [
            criticalPressureImmediatelyAfterSample, criticalPressureDuringSampling,
            criticalPressureWithFailedTop, criticalPressureWithUnavailableMetrics,
            criticalPressureDeduplication, criticalPressureRecovery, warningDoesNotTriggerCriticalAlert,
            criticalPressureAfterWake, failedSamplingDoesNotClearCriticalPressure,
            pressurePriority, pressureDuringMutedSession, dayOfMonitoring
        ]
        for test in cases { test() }
        return cases.count
    }

    @MainActor private static func monitor() -> Monitor {
        Monitor(physicalMemory: 16 * GiB, thresholds: .balanced, sound: true, banners: true)
    }

    @MainActor private static func checkPressure(_ m: Monitor, _ decision: Delivery, new: Bool,
                                                incidents: Int = 1, file: StaticString = #fileID, line: UInt = #line) {
        check(m.alerting && m.alerts.first?.id == "pressure" && m.status == "Needs attention",
              "Critical pressure must be visible", file: file, line: line)
        check(m.tooltip.contains("Critical memory pressure"), "Pressure tooltip", file: file, line: line)
        check(decision.playSound == new && decision.banner?.id == (new ? "pressure" : nil),
              "Unexpected pressure notification", file: file, line: line)
        check(m.history.filter { $0.alert.id == "pressure" }.count == incidents,
              "Unexpected pressure history", file: file, line: line)
    }

    @MainActor private static func criticalPressureImmediatelyAfterSample() {
        let m = monitor()
        let cycle = m.beginSampling(at: start)!
        check(m.finishSampling(sample(0, pressure: 1), cycle: cycle) != nil, "First sample")
        let now = start.addingTimeInterval(1)
        checkPressure(m, m.pressureChanged(.critical, at: now), new: true)
        check(m.beginSampling(at: now, expedited: true) == nil, "Throttle top only")
        check(m.samples.count == 1 && m.history.first?.date == now, "Do not fabricate an extra sample")
        check(m.detector.needsFollowUp, "Request diagnostics on the faster cadence")
    }

    @MainActor private static func criticalPressureDuringSampling() {
        let m = monitor()
        let cycle = m.beginSampling(at: start)!
        let now = start.addingTimeInterval(11)
        checkPressure(m, m.pressureChanged(.critical, at: now), new: true)
        check(m.beginSampling(at: now, expedited: true) == nil, "No concurrent top")
        let stale = sample(10, [process(5 * GiB)], pressure: 1)
        checkPressure(m, m.finishSampling(stale, cycle: cycle)!, new: false)
        check(m.history.map { $0.alert.id } == ["pressure", "ram/497/mds_stores"], "Keep newest incident first")
        check(m.alerts.count == 2, "Retain the process diagnostics")
    }

    @MainActor private static func criticalPressureWithFailedTop() {
        let m = monitor()
        m.consume(nil)
        checkPressure(m, m.pressureChanged(.critical, at: start), new: true)
        let report = m.report()
        let beforeHistory = report.components(separatedBy: "## Timeline")[0]
        check(m.failed && beforeHistory.contains("Sampling failed") && beforeHistory.contains("Critical memory pressure"),
              "Include live pressure when there is no process sample")
    }

    @MainActor private static func criticalPressureWithUnavailableMetrics() {
        let m = monitor()
        checkPressure(m, m.pressureChanged([.critical, .warning], at: start), new: true)
        checkPressure(m, m.consume(sample(20)), new: false)
        check(m.samples.first?.pressure == nil, "Do not invent a measured pressure level")
        checkPressure(m, m.consume(sample(40, pressure: 2)), new: false)
    }

    @MainActor private static func criticalPressureDeduplication() {
        for eventFirst in [true, false] {
            let m = monitor()
            let decision = eventFirst ? m.pressureChanged(.critical, at: start) : m.consume(sample(0, pressure: 4))
            checkPressure(m, decision, new: true)
            for second in stride(from: 20, through: 660, by: 20) {
                let t = Double(second)
                checkPressure(m, m.pressureChanged(.critical, at: start.addingTimeInterval(t)), new: false)
                checkPressure(m, m.consume(sample(t, pressure: 4)), new: false)
            }
        }
    }

    @MainActor private static func criticalPressureRecovery() {
        let m = monitor()
        checkPressure(m, m.pressureChanged(.critical, at: start), new: true)
        let clear = m.consume(sample(20, pressure: 1))
        check(!m.alerting && m.status == "All clear" && !clear.playSound && clear.banner == nil, "Measured recovery")
        checkPressure(m, m.consume(sample(40, pressure: 4)), new: false, incidents: 2)
        let cycle = m.beginSampling(at: start.addingTimeInterval(50))!
        let normal = m.pressureChanged(.normal, at: start.addingTimeInterval(52))
        check(!m.alerting && !normal.playSound && normal.banner == nil, "Dispatch recovery")
        _ = m.finishSampling(sample(51, pressure: 4), cycle: cycle)
        check(!m.alerting && m.history.count == 2, "A stale critical measurement cannot reopen the alert")
        checkPressure(m, m.pressureChanged(.critical, at: start.addingTimeInterval(600)), new: true, incidents: 3)
    }

    @MainActor private static func warningDoesNotTriggerCriticalAlert() {
        let m = monitor()
        m.consume(sample(0, pressure: 1))
        let warning = m.pressureChanged(.warning, at: start.addingTimeInterval(20))
        check(!m.alerting && m.status == "Memory pressure rising" && m.history.isEmpty, "Warning only")
        check(!warning.playSound && warning.banner == nil && m.detector.needsFollowUp, "Silent follow-up")
    }

    @MainActor private static func criticalPressureAfterWake() {
        let m = monitor()
        m.consume(sample(0))
        let cycle = m.beginSampling(at: start.addingTimeInterval(20))!
        m.resetAfterWake()
        let now = start.addingTimeInterval(1000)
        checkPressure(m, m.pressureChanged(.critical, at: now), new: true)
        check(m.beginSampling(at: now) == nil, "Wait for the pre-wake top")
        check(m.finishSampling(sample(21, pressure: 1), cycle: cycle) == nil, "Discard pre-wake results")
        check(m.samples.isEmpty && m.alerting, "Wake generation isolates diagnostics")
        let fresh = m.beginSampling(at: now)!
        checkPressure(m, m.finishSampling(sample(1002, pressure: 4), cycle: fresh)!, new: false)
    }

    @MainActor private static func failedSamplingDoesNotClearCriticalPressure() {
        let m = monitor()
        checkPressure(m, m.consume(sample(0, pressure: 4)), new: true)
        checkPressure(m, m.consume(nil), new: false)
        checkPressure(m, m.consume(sample(20)), new: false)
        checkPressure(m, m.consume(sample(40, pressure: 4)), new: false)
        checkPressure(m, m.consume(nil), new: false)
        _ = m.pressureChanged(.normal, at: start.addingTimeInterval(60))
        check(!m.alerting && m.failed && m.status.contains("Retrying"), "Keep the process read error visible")
    }

    @MainActor private static func pressurePriority() {
        let m = monitor()
        check(m.consume(sample(0, [process(8 * GiB)])).playSound, "Initial Emergency")
        let simultaneous = m.consume(sample(20, [process(8 * GiB, name: "mds", pid: 498)], pressure: 4))
        checkPressure(m, simultaneous, new: true)
        check(simultaneous.additional == 1 && m.history.count == 3, "One banner for both events")
    }

    @MainActor private static func pressureDuringMutedSession() {
        let m = Monitor(thresholds: .balanced, sound: false, banners: false)
        checkPressure(m, m.pressureChanged(.critical, at: start), new: false)
    }

    @MainActor private static func dayOfMonitoring() {
        let m = monitor()
        var sounds = 0, banners = 0, reads = 0
        // Every half-hour a new PID grows from 1 to 3 GiB, crosses both
        // immediate levels, recovers and exits. Background PIDs also turn over.
        for n in 0...4320 {
            let phase = n % 90
            let time = Double(n * 20)
            var rows = (1...128).map { process(64 * MiB, name: "Worker", pid: n * 128 + $0) }
            let sizes: [UInt64] = [1024, 1536, 2048, 3072, 8192, 8192, 12288, 12288, 1024]
            if phase < sizes.count {
                rows.append(process(sizes[phase] * MiB, name: "Editor", pid: 1_000_000 + n / 90))
            }
            let frame = sample(time, rows, swap: UInt64(phase) * MiB, pressure: 1)
            let cycle = m.beginSampling(at: frame.timestamp)!
            reads += 1
            let delivery = m.finishSampling(frame, cycle: cycle)!
            if delivery.playSound { sounds += 1 }
            if delivery.banner != nil { banners += 1 }
            let counts = m.detector.stateCounts
            check(counts.pending <= 1 && counts.rises <= 1 && counts.active <= 1 && counts.cooldowns <= 1,
                  "Only the current PID and its cooldown may remain")
            if phase >= sizes.count {
                check(counts.pending + counts.rises + counts.active == 0 && !m.detector.needsFollowUp,
                      "Discard stale process and escalation state")
            }
            if phase == 89 { check(counts.cooldowns == 0, "Expire the previous cooldown") }
            check(m.detector.swapCount <= 7 && m.samples.count <= 46 && m.history.count <= 30, "Bounded history")
        }
        check(m.samples.count == 46 && m.history.count == 30, "Keep the trailing timeline and incidents")
        check(reads == 4321 && sounds == 144 && banners == 144, "One decision per transition across 48 incidents")
    }
}
