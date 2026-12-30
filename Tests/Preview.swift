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
        print("Header and private pasteboard checks passed.")
    }

    private static func render(_ host: NSView, name: String) throws {
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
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
