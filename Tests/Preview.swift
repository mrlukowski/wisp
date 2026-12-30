import AppKit

// Render with fixtures. No UI, real notifications or clipboard changes.
@main
@MainActor
struct Preview {
    static func main() throws {
        _ = NSApplication.shared
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let m = Monitor()
        func sample(_ size: UInt64) -> Sample {
            Sample(timestamp: now, processes: [
                ProcessSample(pid: 534, name: "mds_stores", bytes: size, cpuSeconds: 30)
            ], system: SystemMetrics(swap: 0, pressure: 1, diskWrites: nil, cpu: nil))
        }
        m.reading = Reading(sample: sample(120 * MiB), busy: 9, writes: 1.8 * Double(MiB),
                            alerts: [], notify: [])
        try render(StatusCard(monitor: m), name: "normal")
        precondition(!m.report().contains("mds_stores"))
        let event = Alert(id: "ram/534/mds_stores", title: "mds_stores",
                          detail: "5.8 GB  ·  PID 534", symbol: "memorychip", since: now)
        m.reading = Reading(sample: sample(5800 * MiB), busy: 13, writes: 100,
                            alerts: [event], notify: [])
        m.history = [Incident(date: now, alert: event)]
        try render(StatusCard(monitor: m), name: "alert")
        precondition(m.report().contains("mds_stores"))
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        precondition(pasteboard.setString(m.report(), forType: .string))
        precondition(pasteboard.string(forType: .string)?.contains("PID 534") == true)
        try checkSettings()
        // Simulate one day at the faster follow-up interval without sleeping or
        // generating real alerts. Only the last quarter hour should survive.
        let day = Monitor()
        for n in 0...4320 {
            day.consume(Sample(timestamp: now.addingTimeInterval(Double(n * 20)),
                               processes: sample(120 * MiB).processes, system: .unavailable))
            precondition(day.samples.count <= 46)
        }
        precondition(day.samples.count == 46 && day.history.isEmpty)
        precondition(day.samples.last!.date.timeIntervalSince(day.samples.first!.date) == 900)
        print("Header, settings controls, 24-hour timeline and private pasteboard checks passed.")
    }

    private static func checkSettings() throws {
        var saved: Thresholds?
        let panel = AlertSettingsView(options: Options()) { saved = $0 }
        try render(panel, name: "settings")
        try render(panel, name: "settings-dark", dark: true)
        func send(_ control: NSControl) {
            precondition(control.sendAction(control.action, to: control.target))
        }
        func click(_ name: String) {
            let button = panel.subviews.compactMap { $0 as? NSButton }.first { $0.title == name }!
            send(button)
        }
        let profiles = panel.subviews.compactMap { $0 as? NSSegmentedControl }.first!
        for (index, value) in Thresholds.presets.enumerated() {
            profiles.selectedSegment = index
            send(profiles)
            precondition(panel.draft == value)
        }
        let sliders = panel.subviews.compactMap { $0 as? NSSlider }.sorted { $0.tag < $1.tag }
        precondition(sliders.count == 6)
        let signals = panel.subviews.compactMap { $0 as? NSPopUpButton }.first!
        func change(_ index: Int, _ value: Double) {
            sliders[index].doubleValue = value
            send(sliders[index])
        }
        for (i, slider) in sliders.enumerated() { change(i, slider.minValue) }
        let low = panel.draft
        precondition(low.memoryPercent == 10 && low.growthGB == 0.5 && low.cpuPercent == 50)
        precondition(low.diskMBps == 10 && low.delays.memory == 20 && low.cooldownMinutes == 1)
        precondition(low.valid && low.profileName == "Custom")
        click("Cancel")
        precondition(saved == nil)
        for (i, slider) in sliders.enumerated() { change(i, slider.maxValue) }
        let high = panel.draft
        precondition(high.memoryPercent == 50 && high.growthGB == 8 && high.cpuPercent == 500)
        precondition(high.diskMBps == 500 && high.delays.memory == 300 && high.cooldownMinutes == 60)
        for (i, _) in Delays.Signal.allCases.enumerated() {
            signals.selectItem(at: i)
            send(signals)
            change(4, Double(i))
        }
        precondition(panel.draft.delays == Delays(memory: 20, growth: 30, indexing: 40, cpu: 50, disk: 60))
        click("Apply")
        precondition(saved == panel.draft)
        click("Reset to defaults")
        precondition(panel.draft == .balanced && saved != .balanced)
        click("Apply")
        precondition(saved == .balanced)
    }

    private static func render(_ host: NSView, name: String, dark: Bool = false) throws {
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)
        else { fatalError("Failed to prepare \(name)") }
        host.cacheDisplay(in: host.bounds, to: rep)
        guard let data = rep.representation(using: .png, properties: [:])
        else { fatalError("Failed to render \(name)") }
        try data.write(to: URL(fileURLWithPath: ".build/\(name).png"))
    }
}
