import Foundation

extension DetectorTests {
    static func severityTests() -> Int {
        let cases: [() -> Void] = [
            spotlightMemoryEscalation, applicationMemoryEscalation, directEmergencyJump,
            escalationDuringCooldown, escalationThresholdOscillation, escalationAfterRecovery,
            simultaneousMemoryAlerts, sameNameProcessRestart, criticalMemoryAfterDiskAlert,
            mutedCriticalAlert, escalationHistory, growthToCriticalEscalation,
            escalationAfterSettingsEdit, activeGrowthAfterSettingsEdit, duplicatePID, sameNameAlertPriority, smallMemoryLimits,
            relaxed16GiB, balanced16GiB, sensitive16GiB, custom16GiB
        ]
        for test in cases { test() }
        return cases.count
    }

    // Fixtures with one process should show at most one RAM alert, even when
    // growth and the absolute limit are both breached.
    private static func expectRAM(_ reading: Reading, _ severity: Severity, new: Bool = true,
                                  file: StaticString = #fileID, line: UInt = #line) {
        let row = reading.sample.processes[0]
        let id = "ram/\(row.pid)/\(row.name)"
        expect(reading, alerts: [id], notify: new ? [id] : [], file: file, line: line)
        check(reading.alerts.first?.severity == severity, "Unexpected RAM level", file: file, line: line)
        check(reading.events.map(\.id) == (new ? [id] : []), "Unexpected incident", file: file, line: line)
        if new {
            check(reading.notify.first?.severity == severity && reading.events.first?.severity == severity,
                  "Notification and history must match the visible level", file: file, line: line)
        }
    }

    private static func spotlightMemoryEscalation() {
        var detector = Detector(physicalMemory: 16 * GiB)
        let high = process(32 * GiB / 10)
        expect(detector.update(sample(0, [high])))
        expectRAM(detector.update(sample(60, [high])), .warning)
        expectRAM(detector.update(sample(80, [process(5 * GiB)])), .critical)
        expectRAM(detector.update(sample(100, [process(6 * GiB)])), .critical, new: false)
        expectRAM(detector.update(sample(120, [process(8 * GiB)])), .emergency)
        expectRAM(detector.update(sample(140, [process(12 * GiB)])), .emergency, new: false)
    }

    private static func applicationMemoryEscalation() {
        var detector = Detector(physicalMemory: 16 * GiB)
        func step(_ t: Double, _ bytes: UInt64) -> Reading {
            detector.update(sample(t, [process(bytes, name: "Editor")]))
        }
        expect(step(0, 4 * GiB))
        expect(step(60, 4 * GiB))
        expectRAM(step(90, 4 * GiB), .warning)
        expectRAM(step(110, 8 * GiB - 1), .warning, new: false)
        expectRAM(step(130, 8 * GiB), .critical)
        expectRAM(step(150, 12 * GiB - 1), .critical, new: false)
        expectRAM(step(170, 12 * GiB), .emergency)
    }

    private static func directEmergencyJump() {
        var detector = Detector(physicalMemory: 16 * GiB)
        expect(detector.update(sample(0, [process(GiB)])))
        expectRAM(detector.update(sample(60, [process(8 * GiB)])), .emergency)
        expectRAM(detector.update(sample(80, [process(50 * GiB)])), .emergency, new: false)
    }

    private static func escalationDuringCooldown() {
        var detector = Detector(physicalMemory: 16 * GiB)
        var session = AlertSession()
        let cooldown = Thresholds.balanced.cooldown
        expect(detector.update(sample(0, [process(3 * GiB)])))
        let steps: [(Double, UInt64, Severity)] = [(60, 3, .warning), (80, 5, .critical), (100, 8, .emergency)]
        for (t, size, level) in steps {
            let reading = detector.update(sample(t, [process(size * GiB)]))
            expectRAM(reading, level)
            let delivery = session.record(reading, sound: true, banners: true, cooldown: cooldown)
            check(delivery.playSound && delivery.banner?.severity == level, "Escalation must break through")
        }
    }

    private static func escalationThresholdOscillation() {
        var detector = Detector(physicalMemory: 16 * GiB)
        var session = AlertSession()
        for (index, tenths) in [49, 51, 49, 51, 49, 51, 79, 81, 79, 81].enumerated() {
            let row = process(UInt64(tenths) * GiB / 10)
            let reading = detector.update(sample(Double(index * 20), [row]))
            let shouldNotify = index == 1 || index == 7
            let delivery = session.record(reading, sound: true, banners: true, cooldown: 60)
            check(delivery.playSound == shouldNotify && (delivery.banner != nil) == shouldNotify,
                  "Threshold fluctuations must not replay alerts")
            check(reading.alerts.count == (index == 0 ? 0 : 1), "Continuous incident must remain visible")
        }
        check(session.history.map { $0.alert.severity } == [.emergency, .critical], "Only true escalations")
    }

    private static func escalationAfterRecovery() {
        var detector = Detector(physicalMemory: 16 * GiB)
        var limits = Thresholds.balanced
        limits.cooldownMinutes = 1
        func step(_ t: Double, _ size: UInt64) -> Reading {
            detector.update(sample(t, [process(size * GiB)]), options: Options(thresholds: limits))
        }
        expectRAM(step(0, 8), .emergency)
        expect(step(20, 1))
        let early = step(40, 8)
        expect(early, alerts: ["ram/497/mds_stores"])
        check(early.events.count == 1, "Cooldown must not hide a new incident from history")
        expect(step(60, 1))
        expectRAM(step(80, 5), .critical)
        expectRAM(step(100, 8), .emergency)
    }

    private static func simultaneousMemoryAlerts() {
        let warning = process(3 * GiB)
        let critical = process(8 * GiB, name: "Editor", pid: 122)
        let emergency = process(8 * GiB, name: "mds", pid: 123)
        for rows in [[warning, critical, emergency], [emergency, critical, warning]] {
            var detector = Detector(physicalMemory: 16 * GiB)
            var session = AlertSession()
            expect(detector.update(sample(0, [warning])))
            let reading = detector.update(sample(60, rows))
            check(reading.alerts.count == 3 && reading.notify.first?.id == "ram/123/mds", "Prioritize Emergency")
            let delivery = session.record(reading, sound: true, banners: true, cooldown: 600)
            check(delivery.playSound && delivery.banner?.id == "ram/123/mds", "One delivery for the highest level")
            check(session.history.count == 3, "All simultaneous incidents must remain in history")
        }
    }

    private static func sameNameProcessRestart() {
        var detector = Detector(physicalMemory: 16 * GiB)
        expectRAM(detector.update(sample(0, [process(5 * GiB)])), .critical)
        for pid in 1...8 {
            let reading = detector.update(sample(Double(pid * 20), [process(5 * GiB, pid: pid)]))
            expect(reading, alerts: ["ram/\(pid)/mds_stores"])
            check(reading.events.count == 1, "Track the new PID without repeating its notification")
        }
    }

    private static func criticalMemoryAfterDiskAlert() {
        var detector = Detector(physicalMemory: 16 * GiB)
        var session = AlertSession()
        let high = process(3 * GiB)
        expect(detector.update(sample(0, writes: [1: 0])))
        expect(detector.update(sample(60, writes: [1: 3000 * MiB])))
        expect(detector.update(sample(80, [high], writes: [1: 4000 * MiB])))
        let disk = detector.update(sample(120, [high], writes: [1: 6000 * MiB]))
        expect(disk, alerts: ["disk"], notify: ["disk"])
        check(session.record(disk, sound: true, banners: true, cooldown: 600).playSound, "Initial disk sound")
        let warning = detector.update(sample(140, [high]))
        expectRAM(warning, .warning)
        check(!session.record(warning, sound: true, banners: true, cooldown: 600).playSound, "Throttle warnings")
        let critical = detector.update(sample(160, [process(5 * GiB)]))
        expectRAM(critical, .critical)
        check(session.record(critical, sound: true, banners: true, cooldown: 600).playSound, "Never mute Critical after disk")
    }

    private static func mutedCriticalAlert() {
        var detector = Detector(physicalMemory: 16 * GiB)
        let reading = detector.update(sample(0, [process(5 * GiB)]))
        expectRAM(reading, .critical)
        for (sound, banners) in [(false, true), (true, false), (false, false)] {
            var session = AlertSession()
            let delivery = session.record(reading, sound: sound, banners: banners, cooldown: 600)
            check(delivery.playSound == sound && (delivery.banner != nil) == banners, "Respect both user toggles")
            check(session.history.count == 1, "Muted alerts must remain in history")
        }
    }

    private static func escalationHistory() {
        var detector = Detector(physicalMemory: 16 * GiB)
        var session = AlertSession()
        let path = "/private/Editor"
        var latest: Reading?
        for (index, size) in [4, 4, 4, 8, 8, 12, 12].enumerated() {
            let row = process(UInt64(size) * GiB, name: path)
            let reading = detector.update(sample(Double(index * 60), [row]))
            let delivery = session.record(reading, sound: true, banners: true, cooldown: 600)
            if let banner = delivery.banner {
                check(banner.detail == reading.alerts.first?.detail, "Include severity in the banner")
            }
            latest = reading
        }
        let history = session.history
        check(history.map { $0.alert.severity } == [.emergency, .critical, .warning], "No repeated levels")
        check(history.map { $0.date.timeIntervalSince(start) } == [300, 180, 120], "Use transition timestamps")
        let report = Report.text(latest, points: [], history: history, options: Options(), failed: false)
        check(!report.contains(path), "Omit paths from active and historical alerts")
        for (entry, label) in zip(history, ["Emergency", "Critical", "Warning"]) {
            check(entry.alert.detail.hasPrefix(label) && report.contains(entry.alert.detail), "Report each level")
        }
    }

    private static func growthToCriticalEscalation() {
        var detector = Detector(physicalMemory: 16 * GiB)
        func step(_ t: Double, _ size: UInt64) -> Reading {
            detector.update(sample(t, [process(size * GiB, name: "Editor")]))
        }
        expect(step(0, 1))
        expect(step(60, 2))
        expectRAM(step(80, 3), .warning)
        expectRAM(step(100, 8), .critical)
        expectRAM(step(120, 12), .emergency)
    }

    private static func escalationAfterSettingsEdit() {
        var detector = Detector(physicalMemory: 16 * GiB)
        let high = process(5 * GiB)
        expectRAM(detector.update(sample(0, [high])), .critical)
        for t in stride(from: 60, through: 600, by: 60) {
            let options = Options(thresholds: t == 600 ? .sensitive : .balanced)
            expectRAM(detector.update(sample(Double(t), [high]), options: options), .critical, new: false)
        }
        expectRAM(detector.update(sample(620, [process(8 * GiB)]), options: Options(thresholds: .sensitive)), .emergency)
    }

    private static func sameNameAlertPriority() {
        let critical = process(5 * GiB)
        let emergency = process(8 * GiB, pid: 498)
        for rows in [[critical, emergency], [emergency, critical]] {
            var detector = Detector(physicalMemory: 16 * GiB)
            let reading = detector.update(sample(0, rows))
            expect(reading, alerts: ["ram/497/mds_stores", "ram/498/mds_stores"], notify: ["ram/498/mds_stores"])
            check(reading.events.count == 2, "Keep both incidents when same-name processes share a notification")
        }
    }

    private static func activeGrowthAfterSettingsEdit() {
        var detector = Detector(physicalMemory: 16 * GiB)
        var options = Options()
        func step(_ t: Double, _ size: UInt64) -> Reading {
            detector.update(sample(t, [process(size * GiB, name: "Editor")]), options: options)
        }
        expect(step(0, 1))
        expect(step(60, 2))
        expectRAM(step(80, 3), .warning)
        options.thresholds.growthGB = 1
        expectRAM(step(80.5, 3), .warning, new: false)
        expectRAM(step(100, 8), .critical)
    }

    private static func duplicatePID() {
        var detector = Detector(physicalMemory: .max)
        check(detector.appLimit == UInt64.max / 4, "RAM percentage must not overflow")
        let high = process(5 * GiB)
        expectRAM(detector.update(sample(0, [high, high])), .critical)
        expect(detector.update(sample(20, [process(GiB)])))
        expect(detector.update(sample(40, [process(0), process(2 * GiB)])))
        expect(detector.update(sample(60, [process(512 * MiB)])))
    }

    private static func smallMemoryLimits() {
        var detector = Detector(physicalMemory: 2 * GiB)
        expect(detector.update(sample(0, [process(2 * GiB - 1, name: "Editor")])))
        expectRAM(detector.update(sample(60, [process(2 * GiB, name: "Editor")])), .critical)
        expectRAM(detector.update(sample(80, [process(3 * GiB, name: "Editor")])), .emergency)
    }

    // Synthetic 16 GiB Mac mini scenarios. Check both the configured warning
    // and fixed higher levels without relying on the test machine's RAM.
    private static func profile16GiB(_ limits: Thresholds, percent: UInt64, memoryDelay: Int, indexDelay: Int) {
        let options = Options(thresholds: limits)
        for indexing in [false, true] {
            var detector = Detector(physicalMemory: 16 * GiB)
            let warning = (indexing ? 12 : 16) * GiB * percent / 100
            let delay = indexing ? indexDelay : memoryDelay
            let critical = (indexing ? 5 : 8) * GiB
            let emergency = (indexing ? 8 : 12) * GiB
            func step(_ t: Int, _ bytes: UInt64) -> Reading {
                let row = process(bytes, name: indexing ? "mds_stores" : "Editor")
                return detector.update(sample(Double(t), [row]), options: options)
            }
            expect(step(0, warning - 1))
            check(!detector.needsFollowUp, "Do not start a timer below the warning threshold")
            for t in stride(from: 20, to: delay + 20, by: 60) { expect(step(t, warning)) }
            expect(step(delay + 19, warning))
            expectRAM(step(delay + 20, warning), .warning)
            expectRAM(step(delay + 40, critical - 1), .warning, new: false)
            expectRAM(step(delay + 60, critical), .critical)
            expectRAM(step(delay + 80, emergency - 1), .critical, new: false)
            expectRAM(step(delay + 100, emergency), .emergency)
        }
    }

    private static func relaxed16GiB() {
        profile16GiB(.relaxed, percent: 35, memoryDelay: 180, indexDelay: 120)
    }

    private static func balanced16GiB() {
        profile16GiB(.balanced, percent: 25, memoryDelay: 90, indexDelay: 60)
    }

    private static func sensitive16GiB() {
        profile16GiB(.sensitive, percent: 15, memoryDelay: 40, indexDelay: 40)
    }

    private static func custom16GiB() {
        let custom = Thresholds(memoryPercent: 18, growthGB: 1, cpuPercent: 200, diskMBps: 50, cooldownMinutes: 3,
            delays: Delays(memory: 60, growth: 40, indexing: 40, cpu: 180, disk: 120))
        check(custom.valid && custom.profileName == "Custom" && custom.cooldown == 180, "Valid custom profile")
        profile16GiB(custom, percent: 18, memoryDelay: 60, indexDelay: 40)
        var detector = Detector(physicalMemory: 16 * GiB)
        let options = Options(thresholds: custom)
        for t in stride(from: 0, through: 180, by: 20) {
            let bytes = 2 * GiB + min(2, UInt64(t / 20)) * 512 * MiB
            let row = process(bytes, name: "Editor", cpu: Double(t * 2))
            let reading = detector.update(sample(Double(t), [row], writes: [1: UInt64(t) * 50 * MiB]), options: options)
            let triggers = [(40, "ram/497/Editor"), (120, "disk"), (180, "cpu/497/Editor")]
            expect(reading, alerts: triggers.filter { $0.0 <= t }.map(\.1), notify: triggers.filter { $0.0 == t }.map(\.1))
        }
    }
}
