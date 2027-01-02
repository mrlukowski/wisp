import Foundation

extension DetectorTests {
    static func swapTests() -> Int {
        let tests = [
            swapGrowthExactWindow, swapGrowthWith21SecondInterval, swapGrowthWithTimerJitter,
            swapGrowthBelowThreshold, swapGrowthExactThreshold, swapGrowthSuddenSpike,
            swapGrowthWithTemporaryDecrease, swapGrowthOldMinimumExpired, swapGrowthAfterSleep,
            swapHistoryBounded, swapUnavailable, swapFollowUp, swapExtremeValues
        ]
        for test in tests { test() }
        return tests.count
    }

    private static func checkSwapTrend(_ times: [Int], rate: UInt64 = 18, first: Int?) {
        var detector = Detector()
        for t in times {
            let result = detector.update(sample(Double(t), swap: UInt64(t) * rate * MiB))
            let active = first.map { t >= $0 } ?? false
            expect(result, alerts: active ? ["swap"] : [], notify: t == first ? ["swap"] : [])
        }
    }

    private static func swapGrowthExactWindow() {
        checkSwapTrend(Array(stride(from: 0, through: 180, by: 20)), first: 120)
    }

    private static func swapGrowthWith21SecondInterval() {
        checkSwapTrend(Array(stride(from: 0, through: 189, by: 21)), first: 126)
    }

    private static func swapGrowthWithTimerJitter() {
        checkSwapTrend([0, 20, 41, 63, 86, 106, 127, 149, 172], first: 127)
    }

    private static func swapGrowthBelowThreshold() {
        // 126 seconds of growth would exceed the threshold. Only 2040 MiB fit in 120 seconds.
        checkSwapTrend(Array(stride(from: 0, through: 630, by: 21)), rate: 17, first: nil)
    }

    private static func swapGrowthExactThreshold() {
        var detector = Detector()
        expect(detector.update(sample(0, swap: 0)))
        expect(detector.update(sample(60, swap: GiB)))
        expect(detector.update(sample(120, swap: 2 * GiB)), alerts: ["swap"], notify: ["swap"])
        var window = SwapWindow()
        for i in 0...6 {
            // 22.5 s intervals put the boundary 15 s into the first interval.
            window.update(at: start.addingTimeInterval(Double(i) * 22.5), bytes: UInt64(i) * 384 * MiB)
        }
        check(window.estimated && window.growth == 2 * GiB, "Include the exact interpolated threshold")
    }

    private static func swapGrowthSuddenSpike() {
        var detector = Detector()
        expect(detector.update(sample(0, swap: 4 * GiB)))
        expect(detector.update(sample(20, swap: 6 * GiB + 1)), alerts: ["swap"], notify: ["swap"])
    }

    private static func swapGrowthWithTemporaryDecrease() {
        var detector = Detector()
        expect(detector.update(sample(0, swap: 4 * GiB)))
        expect(detector.update(sample(50, swap: 5 * GiB)))
        expect(detector.update(sample(100, swap: 3 * GiB)))
        expect(detector.update(sample(130, swap: 5 * GiB)), alerts: ["swap"], notify: ["swap"])
    }

    private static func swapGrowthOldMinimumExpired() {
        var detector = Detector()
        expect(detector.update(sample(0, swap: 0)))
        expect(detector.update(sample(20, swap: GiB)))
        expect(detector.update(sample(80, swap: GiB)))
        expect(detector.update(sample(130, swap: 2 * GiB)))
        expect(detector.update(sample(140, swap: 3 * GiB)), alerts: ["swap"], notify: ["swap"])
    }

    private static func swapGrowthAfterSleep() {
        var detector = Detector()
        expect(detector.update(sample(0, swap: 0)))
        expect(detector.update(sample(76, swap: 3 * GiB)))
        expect(detector.update(sample(60, swap: 6 * GiB)))
        check(detector.swapCount == 1 && !detector.needsFollowUp, "Discard history after a clock rollback")
    }

    private static func swapHistoryBounded() {
        var detector = Detector()
        for t in stride(from: 0, through: 86_400, by: 20) {
            expect(detector.update(sample(Double(t), swap: UInt64(t) * MiB)))
            check(detector.swapCount <= 7, "Keep at most two minutes at the normal follow-up cadence")
        }
        // A burst of manual checks or repeated timestamps must also stay bounded.
        var window = SwapWindow()
        for i in 0...1000 {
            window.update(at: start.addingTimeInterval(Double(i / 2) / 10), bytes: 0)
        }
        check(window.count <= 128, "Bound an unusually dense window")
    }

    private static func swapUnavailable() {
        var detector = Detector()
        expect(detector.update(sample(0)))
        expect(detector.update(sample(60, swap: 3 * GiB)))
        expect(detector.update(sample(80)))
        expect(detector.update(sample(120, swap: 5 * GiB)), alerts: ["swap"], notify: ["swap"])
        for t in [180, 240, 300] { expect(detector.update(sample(Double(t)))) }
        check(detector.swapCount == 0, "Expire a stale anchor after an empty window")
        expect(detector.update(sample(360, swap: 12 * GiB)))

        var intermittent = Detector()
        expect(intermittent.update(sample(0, swap: 0)))
        expect(intermittent.update(sample(60)))
        expect(intermittent.update(sample(100, swap: 1800 * MiB)))
        expect(intermittent.update(sample(130, swap: 2340 * MiB)), alerts: ["swap"], notify: ["swap"])
    }

    private static func swapFollowUp() {
        var detector = Detector()
        expect(detector.update(sample(0, swap: 0)))
        expect(detector.update(sample(20, swap: 512 * MiB - 1)))
        check(!detector.needsFollowUp, "Stay at rest below 512 MiB")
        expect(detector.update(sample(80, swap: 512 * MiB)))
        check(detector.needsFollowUp, "Follow up at 512 MiB")
        expect(detector.update(sample(130, swap: 512 * MiB)))
        check(!detector.needsFollowUp, "The raw pre-window low must not force follow-up")
        expect(detector.update(sample(140, swap: 1024 * MiB)))
        check(detector.needsFollowUp, "Include the observed low at exactly 120 seconds")
        var interpolated = Detector()
        expect(interpolated.update(sample(0, swap: 0)))
        expect(interpolated.update(sample(20, swap: 100 * MiB)))
        expect(interpolated.update(sample(80, swap: 400 * MiB)))
        expect(interpolated.update(sample(130, swap: 562 * MiB)))
        check(interpolated.needsFollowUp, "Include the interpolated low in follow-up")
    }

    private static func swapExtremeValues() {
        var window = SwapWindow()
        window.update(at: start, bytes: .max - 3 * GiB)
        window.update(at: start.addingTimeInterval(60), bytes: .max - GiB)
        window.update(at: start.addingTimeInterval(150), bytes: .max - 1)
        check(window.growth == 2 * GiB - 1 && window.estimated, "Preserve byte precision near UInt64.max")
        window.update(at: start.addingTimeInterval(160), bytes: 0)
        check(window.growth == 0 && !window.estimated, "A falling measurement cannot underflow")
        window.update(at: start.addingTimeInterval(180), bytes: .max)
        window.update(at: start.addingTimeInterval(290), bytes: .max)
        check(window.estimated && window.growth == UInt64.max / 2, "Interpolate a full-range jump safely")
    }
}
