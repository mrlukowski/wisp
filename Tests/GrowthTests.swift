import Foundation

extension DetectorTests {
    static func growthTests() -> Int {
        let tests = [adaptiveGrowth300MiBPerMinute, fixedFastGrowth300, fixedNormalGrowth300,
                     growthWithTimerJitter, growthRateBoundary, singleLargeAllocation,
                     growthAfterProcessRestart, growthAfterSleep]
        for test in tests { test() }
        return tests.count
    }

    private static let editorID = "ram/497/Editor"

    private static func checkGrowth300(at expected: Int = 420, _ interval: (Int, Bool) -> Int) {
        var detector = Detector(physicalMemory: 16 * GiB)
        var second = 0
        var step = 0
        while second < expected {
            let bytes = GiB + UInt64(second) * 5 * MiB
            expect(detector.update(sample(Double(second), [process(bytes, name: "Editor")])))
            check(detector.needsFollowUp == (bytes - GiB >= 512 * MiB), "Unexpected follow-up at \(second) s")
            second += interval(step, detector.needsFollowUp)
            step += 1
        }
        check(second == expected, "Expected a reading at \(expected) s")
        let bytes = GiB + UInt64(second) * 5 * MiB
        check(bytes >= 3 * GiB && bytes < detector.appLimit, "Only growth can trigger this alert")
        expect(detector.update(sample(Double(second), [process(bytes, name: "Editor")])),
               alerts: [editorID], notify: [editorID])
    }

    private static func adaptiveGrowth300MiBPerMinute() {
        checkGrowth300 { _, followUp in followUp ? 20 : 60 }
    }

    private static func fixedFastGrowth300() {
        checkGrowth300 { _, _ in 20 }
    }

    private static func fixedNormalGrowth300() {
        checkGrowth300 { _, _ in 60 }
    }

    private static func growthWithTimerJitter() {
        let intervals = [19, 20, 21, 22, 23]
        // After two ordinary reads, 390 s is too early and 412 s is the first eligible sample.
        checkGrowth300(at: 412) { step, _ in step < 2 ? 60 : intervals[(step - 2) % intervals.count] }
    }

    private static func growthRateBoundary() {
        // A byte below the rate must still be rejected after the total gain exceeds 2 GiB.
        let steps: [(Double, UInt64)] = [(60, 128 * MiB), (30, 64 * MiB), (22.5, 48 * MiB)]
        for (interval, exact) in steps {
            for increment in [exact - 1, exact, exact + 1] {
                var detector = Detector(physicalMemory: 16 * GiB)
                for n in 0...Int(2 * GiB / exact + 1) {
                    let gain = UInt64(n) * increment
                    let reading = detector.update(sample(Double(n) * interval, [process(GiB + gain, name: "Editor")]))
                    if increment >= exact && gain >= 2 * GiB {
                        expect(reading, alerts: [editorID], notify: [editorID])
                        break
                    }
                    expect(reading)
                }
            }
        }

        // Absolute footprints at the exact rate alternate between rounded byte deltas.
        for interval in [10, 20] {
            var detector = Detector(physicalMemory: 16 * GiB)
            for second in stride(from: 0, through: 960, by: interval) {
                let bytes = GiB + UInt64(second) * 128 * MiB / 60
                let result = detector.update(sample(Double(second), [process(bytes, name: "Editor")]))
                let ids = second == 960 ? [editorID] : []
                expect(result, alerts: ids, notify: ids)
            }
        }
    }

    private static func singleLargeAllocation() {
        var detector = Detector(physicalMemory: 16 * GiB)
        expect(detector.update(sample(0, [process(GiB, name: "Editor")])))
        for second in stride(from: 60, through: 240, by: 20) {
            expect(detector.update(sample(Double(second), [process(3584 * MiB, name: "Editor")])))
        }
        check(!detector.needsFollowUp, "A single allocation must not keep follow-up active")
    }

    private static func growthAfterProcessRestart() {
        for replacement in [process(3 * GiB, name: "Editor", pid: 498, cpu: 11),
                            process(3 * GiB, name: "Other", cpu: 11),
                            process(3 * GiB, name: "Editor", cpu: 1)] {
            var detector = Detector(physicalMemory: 16 * GiB)
            expect(detector.update(sample(0, [process(GiB, name: "Editor", cpu: 9)])))
            expect(detector.update(sample(60, [process(2 * GiB, name: "Editor", cpu: 10)])))
            check(detector.needsFollowUp, "Expected an initial rise")
            expect(detector.update(sample(120, [replacement])))
            check(!detector.needsFollowUp, "A replacement process inherited a rise")
        }

        // A reused PID must also release a confirmed alert inside the 80% recovery band.
        var detector = Detector(physicalMemory: 16 * GiB)
        expect(detector.update(sample(0, [process(GiB, name: "Editor", cpu: 9)])))
        expect(detector.update(sample(60, [process(2 * GiB, name: "Editor", cpu: 10)])))
        expect(detector.update(sample(80, [process(3584 * MiB, name: "Editor", cpu: 11)])),
               alerts: [editorID], notify: [editorID])
        expect(detector.update(sample(100, [process(3584 * MiB, name: "Editor", cpu: 1)])))
        check(!detector.needsFollowUp, "A replacement process inherited the confirmed RAM alert")
    }

    private static func growthAfterSleep() {
        var detector = Detector(physicalMemory: 16 * GiB)
        expect(detector.update(sample(0, [process(GiB, name: "Editor")])))
        expect(detector.update(sample(60, [process(2 * GiB, name: "Editor")])))
        expect(detector.update(sample(136, [process(3 * GiB, name: "Editor")])))
        check(!detector.needsFollowUp, "A 76 s gap must discard the previous rise")
    }
}
