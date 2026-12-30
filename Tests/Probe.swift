import AppKit

// Manual integration check. Read two snapshots without listing private processes.
@main
struct Probe {
    static func main() throws {
        let start = Date()
        var detector = Detector()
        let first = try Sampler.read()
        let firstTime = Date().timeIntervalSince(start)
        _ = detector.update(first)
        Thread.sleep(forTimeInterval: 1)
        let sample = try Sampler.read()
        let result = detector.update(sample)
        print("First sample:", String(format: "%.2f s", firstTime))
        print("Process count:", sample.processes.count)
        print("Processes with CPU time:", sample.processes.filter { $0.cpuSeconds != nil }.count)
        print("mds_stores:", sample.stores.map { Units.memory($0.bytes) } ?? "unavailable")
        print("Swap:", sample.system.swap.map(Units.memory) ?? "unavailable")
        print("Pressure:", sample.system.pressure.map(String.init) ?? "unavailable")
        print("CPU:", result.busy.map { String(format: "%.1f%%", $0) } ?? "unavailable")
        print("Disk writes:", result.writes.map(Units.rate) ?? "unavailable")
        print("Alerts:", result.alerts.count)
        let tone = Signal.tone()
        guard let sound = NSSound(data: tone), abs(sound.duration - 0.38) < 0.01 else {
            fatalError("The test sound could not be decoded.")
        }
        try tone.write(to: URL(fileURLWithPath: ".build/alert.wav"))
        print("Alert tone:", sound.duration, "seconds")
    }
}
