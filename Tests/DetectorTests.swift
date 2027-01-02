import Foundation

// Deterministic fixtures only. No polling, sleeping, or artificial system load.
@main
struct DetectorTests {
    static let start = Date(timeIntervalSince1970: 1_700_000_000)

    static func check(_ condition: Bool, _ message: String,
                      file: StaticString = #fileID, line: UInt = #line) {
        if !condition { fatalError(message, file: file, line: line) }
    }

    static func process(_ bytes: UInt64, name: String = "mds_stores",
                        pid: Int = 497, cpu: Double? = nil) -> ProcessSample {
        ProcessSample(pid: pid, name: name, bytes: bytes, cpuSeconds: cpu)
    }

    static func sample(_ second: Double, _ processes: [ProcessSample] = [],
                       swap: UInt64? = nil, pressure: Int? = nil,
                       writes: [UInt64: UInt64]? = nil, cpu: [UInt64]? = nil) -> Sample {
        Sample(timestamp: start.addingTimeInterval(second), processes: processes,
               system: SystemMetrics(swap: swap, pressure: pressure, diskWrites: writes, cpu: cpu))
    }

    static func expect(_ reading: Reading, alerts: [String] = [], notify: [String] = [],
                       file: StaticString = #fileID, line: UInt = #line) {
        let actual = reading.alerts.map(\.id).sorted()
        let sent = reading.notify.map(\.id).sorted()
        check(actual == alerts.sorted(), "Expected alerts \(alerts), got \(actual)", file: file, line: line)
        check(sent == notify.sorted(), "Expected notifications \(notify), got \(sent)", file: file, line: line)
    }

    private static func parseTop() {
        let rows = Sampler.parse("""
            Processes: 834 total, 19 running, 815 sleeping, 4532 threads
            PID    MEM    TIME      COMMAND
            497    36M-   00:01.25  mds_stores
            482    149G+  01:02:03  mds_stores
            0      0B     91:02.30  kernel_task
            770    512K   N/A       Example Helper
            777    N/A    00:00.01  unknown
            -2     12M    00:00.01  invalid PID
            888    9M     00:00.00
            """)
        check(rows.count == 4, "Skip headers and malformed rows")
        check(rows[0].bytes == 36 * MiB && rows[0].cpuSeconds == 1.25, "Parse falling MEM and fractional TIME")
        check(rows[1].bytes == 149 * GiB && rows[1].cpuSeconds == 3723, "Parse rising MEM and hour TIME")
        check(rows[2].pid == 0 && rows[2].bytes == 0, "Keep kernel_task")
        check(rows[3].name == "Example Helper" && rows[3].bytes == 512 * 1024 && rows[3].cpuSeconds == nil,
              "Preserve spaces and usable memory when TIME is unavailable")
        check(Sampler.memory("1.5G") == 1536 * MiB && Sampler.memory("1T") == 1024 * GiB, "Memory units")
        check(Sampler.memory("-1G") == nil && Sampler.memory("nanM") == nil &&
              Sampler.memory("1e40T") == nil && Sampler.memory("99X") == nil, "Invalid memory values")
        check(Sampler.seconds("01:inf") == nil && Sampler.seconds("12:-1") == nil, "Invalid CPU time")
        let fixture = Sample(timestamp: start, processes: rows, system: .unavailable)
        check(fixture.stores?.pid == 482, "Display the largest Spotlight instance")
        var detector = Detector(physicalMemory: 64 * GiB)
        let result = detector.update(fixture)
        expect(result, alerts: ["ram/482/mds_stores"], notify: ["ram/482/mds_stores"])
        check(result.busy == nil && result.writes == nil, "Missing system metrics are not zero rates")
    }

    private static func spotlight() {
        var detector = Detector(physicalMemory: 64 * GiB)
        let id = "ram/497/mds_stores"
        let high = process(3 * GiB)
        expect(detector.update(sample(0, [high])))
        expect(detector.update(sample(30, [process(120 * MiB)])))
        expect(detector.update(sample(60, [high])))
        expect(detector.update(sample(119, [high])))
        let first = detector.update(sample(120, [high]))
        expect(first, alerts: [id], notify: [id])
        check(first.alerts.first?.since == start.addingTimeInterval(60), "Time starts after the last recovery")
        expect(detector.update(sample(150, [process(2500 * MiB)])), alerts: [id])
        expect(detector.update(sample(180, [process(2 * GiB)])))
        let restarted = process(5 * GiB, pid: 498)
        let newID = "ram/498/mds_stores"
        expect(detector.update(sample(210, [restarted])), alerts: [newID])
        for time in stride(from: 270, through: 750, by: 60) {
            expect(detector.update(sample(Double(time), [restarted])), alerts: [newID])
        }
        expect(detector.update(sample(780)))
        expect(detector.update(sample(810, [restarted])), alerts: [newID], notify: [newID])
        for name in ["mds", "mdworker", "mdworker_shared", "corespotlightd", "mdwrite"] {
            check(process(0, name: name).isSpotlight, "Recognize \(name)")
        }
        check(!process(0, name: "mds_stores_helper").isSpotlight, "Match exact process names")
    }

    private static func applications() {
        var detector = Detector(physicalMemory: 64 * GiB)
        check(detector.appLimit == 16 * GiB, "General threshold is one quarter of installed RAM")
        check(Detector(physicalMemory: 4 * GiB).appLimit == 2 * GiB, "Minimum general threshold")
        let app = process(16 * GiB, name: "Editor", pid: 100)
        expect(detector.update(sample(0, [app])))
        expect(detector.update(sample(60, [app])))
        expect(detector.update(sample(89, [app])))
        let id = "ram/100/Editor"
        expect(detector.update(sample(90, [app])), alerts: [id], notify: [id])
        let helpers = [110, 111].map { process(32 * GiB, name: "Helper", pid: $0) }
        let simultaneous = detector.update(sample(120, helpers))
        check(simultaneous.alerts.count == 2 && simultaneous.notify.count == 1,
              "Two runaway helpers of the same name share a notification")
    }

    private static func swapAndPressure() {
        var detector = Detector()
        expect(detector.update(sample(0, swap: 6 * GiB, pressure: 2)))
        expect(detector.update(sample(60, swap: 8 * GiB - 1)))
        expect(detector.update(sample(120, swap: 8 * GiB, pressure: 4)),
               alerts: ["pressure", "swap"], notify: ["pressure", "swap"])
        expect(detector.update(sample(121, swap: 8 * GiB, pressure: 4)), alerts: ["pressure"])
        expect(detector.update(sample(150, swap: 8 * GiB, pressure: 1)))
        expect(detector.update(sample(180, swap: 1 * GiB)))
        expect(detector.update(sample(210, swap: 3 * GiB)), alerts: ["swap"])
        expect(detector.update(sample(240)))
    }

    private static func disks() {
        var detector = Detector()
        let first = detector.update(sample(0, writes: [1: GiB, 2: 100 * GiB]))
        check(first.writes == nil, "No rate on the first reading")
        let replacement = detector.update(sample(30, writes: [1: GiB + 30 * MiB, 3: 500 * GiB]))
        check(replacement.writes == Double(MiB), "Ignore detached and newly attached devices")
        let reset = detector.update(sample(60, writes: [1: 0, 2: 999 * GiB]))
        check(reset.writes == nil, "Ignore reset and reattached counters")
        expect(reset)

        func writing(_ seconds: UInt64) -> Sample {
            sample(Double(seconds + 60), writes: [1: seconds * 20 * MiB, 2: 999 * GiB + seconds * 30 * MiB])
        }
        let sustained = detector.update(writing(60))
        check(sustained.writes == Double(50 * MiB), "Sum deltas of matching drives")
        expect(sustained)
        expect(detector.update(writing(119)))
        let diskAlert = detector.update(writing(120))
        expect(diskAlert, alerts: ["disk"], notify: ["disk"])
        let report = Report.text(diskAlert, points: [], history: [], options: Options(), failed: false)
        check(report.contains("50 MB/s across all drives"), "Preserve rates in disk reports")
        expect(detector.update(sample(210, writes: [1: 3600 * MiB])), alerts: ["disk"])
        expect(detector.update(sample(240, writes: [1: 3601 * MiB])))
    }

    private static func cpuAndOptions() {
        var detector = Detector()
        var muted = Detector()
        let options = Options(cpu: false, writes: false)
        for t in stride(from: 0, through: 300, by: 60) {
            let frame = sample(Double(t), [
                process(0, cpu: Double(t) * 0.9),
                process(0, name: "Compiler", pid: 123, cpu: Double(t * 2))
            ], writes: [1: UInt64(t) * 50 * MiB])
            let result = detector.update(frame)
            if t < 120 { expect(result) }
            else if t < 300 { expect(result, alerts: ["disk"], notify: t == 120 ? ["disk"] : []) }
            else {
                let ids = ["cpu/497/mds_stores", "cpu/123/Compiler"]
                expect(result, alerts: ids + ["disk"], notify: ids)
            }
            let disabled = muted.update(frame, options: options)
            expect(disabled)
            if t > 0 { check(disabled.writes == Double(50 * MiB), "Muted disk alerts preserve metrics") }
        }
        expect(detector.update(sample(360, [process(0, cpu: 1), process(0, name: "Other", pid: 123, cpu: 900)])))
        expect(muted.update(sample(360, [process(5 * GiB)]), options: options),
               alerts: ["ram/497/mds_stores"], notify: ["ram/497/mds_stores"])

        var ticks = Detector()
        let almostWrapped = UInt64(UInt32.max) - 4
        let first = ticks.update(sample(0, cpu: [almostWrapped, 20, 0, 100]))
        check(first.busy == nil, "CPU needs a baseline")
        let second = ticks.update(sample(30, cpu: [5, 25, 10, 175]))
        check(second.busy == 25, "Count nice ticks as busy and handle 32-bit wraparound")
        check(ticks.update(sample(60, cpu: [5, 25, 10, 175])).busy == nil, "No ticks, no rate")
    }

    private static func sleepGap() {
        var detector = Detector()
        let high = process(3 * GiB)
        expect(detector.update(sample(0, [high], swap: 0, writes: [1: 0], cpu: [0, 0, 0, 0])))
        let afterSleep = detector.update(sample(76, [high], swap: 8 * GiB, writes: [1: 100 * GiB], cpu: [1, 0, 0, 0]))
        expect(afterSleep)
        check(afterSleep.busy == nil && afterSleep.writes == nil, "A long gap resets all rate baselines")
        expect(detector.update(sample(135, [high])))
        expect(detector.update(sample(100, [high])))
        expect(detector.update(sample(150, [high])))
        detector.resetWindow()
        expect(detector.update(sample(175, [high])))
    }

    private static func growthAndCopy() {
        var detector = Detector(physicalMemory: 64 * GiB)
        func frame(_ second: Double, _ value: UInt64) -> Sample {
            sample(second, [process(value, name: "Example", pid: 89), process(30 * MiB)])
        }
        let initial = detector.update(frame(0, 1 * GiB))
        let text = Report.text(initial, points: [Point(initial)], history: [],
                               options: Options(), failed: false, now: start)
        check(!text.contains("mds_stores") && !text.contains("Example"), "Only alerting processes are named")
        expect(detector.update(frame(60, 4 * GiB)))
        check(detector.needsFollowUp, "Switch to shorter samples during growth")
        expect(detector.update(frame(80, 4 * GiB)))
        check(!detector.needsFollowUp, "A single memory allocation is not sustained growth")
        expect(detector.update(frame(140, 5 * GiB)))
        let rising = detector.update(frame(160, 6 * GiB))
        let id = "ram/89/Example"
        expect(rising, alerts: [id], notify: [id])
        let history = [Incident(date: start, alert: Alert(id: "example", title: "/private/path",
                            detail: "sample", symbol: "cpu", since: start))]
        let report = Report.text(rising, points: [Point(rising)], history: history,
                                 options: Options(), failed: false, now: rising.sample.timestamp)
        check(report.contains("Example") && report.contains("PID 89") &&
              !report.contains("/private/path") && !report.contains("mds_stores"), "Report redaction")
        expect(detector.update(frame(180, 6 * GiB)), alerts: [id])
        expect(detector.update(frame(200, 3 * GiB)))
        check(!detector.needsFollowUp, "Returning below 80% of peak clears the growth alert")
        let offline = Report.text(nil, points: [], history: [], options: Options(), failed: true)
        check(offline.contains("Sampling failed"), "Unavailable readings are explicit")
    }

    private static func profilesAndStorage() {
        let suite = "WispTests.\(UUID().uuidString)"
        guard let preferences = UserDefaults(suiteName: suite) else { fatalError("Missing test suite") }
        defer { preferences.removePersistentDomain(forName: suite) }
        let initial = Thresholds.load(from: preferences)
        check(initial == .balanced && Options().thresholds == initial, "First launch preserves Balanced")
        check(initial.memoryPercent == 25 && initial.growthGB == 2 && initial.cpuPercent == 200 &&
              initial.diskMBps == 50 && initial.cooldownMinutes == 10, "Balanced thresholds")
        check(initial.delays.memory == 90 && initial.delays.growth == 60 &&
              initial.delays.indexing == 60 && initial.delays.cpu == 300 &&
              initial.delays.disk == 120, "Balanced timing")
        var custom = initial
        custom.memoryPercent = 20
        custom.growthGB = 1.5
        custom.cpuPercent = 250
        custom.diskMBps = 70
        custom.cooldownMinutes = 13
        custom.delays.growth = 40
        custom.delays.cpu = 100
        custom.delays.indexing = 120
        custom.delays.memory = 150
        custom.delays.disk = 80
        for (profile, name) in [(Thresholds.relaxed, "Relaxed"), (.sensitive, "Sensitive"),
                                (custom, "Custom"), (.balanced, "Balanced")] {
            check(profile.profileName == name, "Expected \(name) profile")
            profile.save(to: preferences)
            check(Thresholds.load(from: preferences) == profile, "\(name) persistence or reset failed")
        }
        var invalid = custom
        invalid.delays.cpu = 0
        invalid.save(to: preferences)
        check(Thresholds.load(from: preferences) == .balanced, "Invalid values must not overwrite saved settings")
        custom.save(to: preferences)
        for key in (preferences.persistentDomain(forName: suite) ?? [:]).keys {
            preferences.set(Data("broken".utf8), forKey: key)
        }
        check(Thresholds.load(from: preferences) == .balanced, "Malformed preferences fall back to Balanced")
    }

    private static func customMemoryTiming() {
        var detector = Detector(physicalMemory: 64 * GiB)
        let high = process(16 * GiB, name: "Editor", pid: 210)
        expect(detector.update(sample(0, [high])))
        expect(detector.update(sample(40, [high])))
        var custom = Thresholds.balanced
        custom.memoryPercent = 20
        custom.delays.memory = 20
        custom.delays.indexing = 40
        let options = Options(thresholds: custom)
        // The new rule must not inherit 60 seconds accumulated under the old rule.
        expect(detector.update(sample(60, [high]), options: options))
        let rows = [process(13 * GiB, name: "Editor", pid: 210), process(2560 * MiB)]
        expect(detector.update(sample(79, rows), options: options))
        let app = "ram/210/Editor"
        let indexing = "ram/497/mds_stores"
        expect(detector.update(sample(80, rows), options: options), alerts: [app], notify: [app])
        expect(detector.update(sample(118, rows), options: options), alerts: [app])
        expect(detector.update(sample(119, rows), options: options), alerts: [app, indexing], notify: [indexing])

        var growth = Detector(physicalMemory: 64 * GiB)
        custom.growthGB = 0.5
        custom.delays.growth = 20
        let fast = Options(thresholds: custom)
        func step(_ t: Double, _ addedMB: UInt64) -> Reading {
            growth.update(sample(t, [process(4 * GiB + addedMB * MiB, name: "Editor", pid: 210)]),
                          options: fast)
        }
        expect(step(0, 0))
        expect(step(10, 256))
        expect(step(20, 512), alerts: [app], notify: [app])
    }

    private static func customRatesAndReport() {
        var detector = Detector(physicalMemory: 64 * GiB)
        var custom = Thresholds.balanced
        custom.cpuPercent = 50
        custom.diskMBps = 10
        custom.delays.cpu = 20
        custom.delays.disk = 40
        let options = Options(thresholds: custom)
        func step(_ t: UInt64) -> Reading {
            let editor = process(100 * MiB, name: "Editor", pid: 210, cpu: Double(t) / 2)
            return detector.update(sample(Double(t), [editor], writes: [1: t * 10 * MiB]), options: options)
        }
        let cpu = "cpu/210/Editor"
        expect(step(0))
        expect(step(19))
        expect(step(20), alerts: [cpu], notify: [cpu])
        expect(step(39), alerts: [cpu])
        expect(step(40), alerts: [cpu, "disk"], notify: ["disk"])
        // A report with no readings must still describe the user's actual settings.
        let report = Report.text(nil, points: [], history: [], options: options, failed: false)
        check(report.contains("50%") && report.contains("10 MB/s"), "Report reflects custom CPU and disk limits")
    }

    private static func cooldownAndEmergencies() {
        var detector = Detector(physicalMemory: 64 * GiB)
        var custom = Thresholds.relaxed
        custom.memoryPercent = 50
        custom.cooldownMinutes = 1
        custom.delays.memory = 300
        custom.delays.indexing = 300
        let options = Options(cpu: false, writes: false, thresholds: custom)
        let emergency = [process(5 * GiB), process(32 * GiB, name: "Editor", pid: 210)]
        let ids = ["ram/497/mds_stores", "ram/210/Editor", "pressure", "swap"]
        expect(detector.update(sample(0, swap: 0), options: options))
        expect(detector.update(sample(1, emergency, swap: 2 * GiB, pressure: 4), options: options),
               alerts: ids, notify: ids)
        let ram = "ram/497/mds_stores"
        let peak = [process(5 * GiB)]
        // A missing metric cannot confirm that critical pressure has cleared.
        expect(detector.update(sample(20, pressure: 1), options: options))
        expect(detector.update(sample(59, peak), options: options), alerts: [ram])
        expect(detector.update(sample(60), options: options))
        expect(detector.update(sample(61, peak), options: options), alerts: [ram], notify: [ram])
        expect(detector.update(sample(121, peak), options: options), alerts: [ram])
    }

    @MainActor static func main() {
        parseTop()
        spotlight()
        applications()
        swapAndPressure()
        disks()
        cpuAndOptions()
        sleepGap()
        growthAndCopy()
        profilesAndStorage()
        customMemoryTiming()
        customRatesAndReport()
        cooldownAndEmergencies()
        let added = growthTests() + swapTests() + severityTests() + monitorTests() + updateTests()
        print("All \(12 + added) Wisp regression groups passed (12 original, \(added) new).")
    }
}
