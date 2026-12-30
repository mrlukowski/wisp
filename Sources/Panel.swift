import AppKit

// One lightweight header, created only when the menu is opened.
@MainActor
final class StatusCard: NSView {
    private let title: String
    private let stamp: String
    private let metrics: [(String, String)]
    private let warning: Bool
    private let alert: Bool
    private let first: Alert?

    init(monitor: Monitor) {
        let reading = monitor.reading
        title = monitor.status
        first = reading?.alerts.first
        alert = monitor.alerting
        warning = monitor.failed || reading?.sample.system.pressure == 2
        stamp = reading?.sample.timestamp.formatted(date: .omitted, time: .shortened) ?? ""
        metrics = [
            ("CPU", reading?.busy.map { "\(Int($0.rounded()))%" } ?? "—"),
            ("Swap", reading?.sample.system.swap.map(Units.memory) ?? "—"),
            ("Writes", reading?.writes.map(Units.rate) ?? "—")
        ]
        super.init(frame: NSRect(x: 0, y: 0, width: 292, height: 100))
        autoresizingMask = [.width]
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        let context = first?.message ?? metrics.map { "\($0.0) \($0.1)" }.joined(separator: ", ")
        setAccessibilityLabel("\(title), \(stamp), \(context)")
    }
    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: 5, dy: 3)
        let card = NSBezierPath(roundedRect: rect, xRadius: 12, yRadius: 12)
        let navy = NSColor(srgbRed: 0.035, green: 0.08, blue: 0.15, alpha: 1)
        let start = alert ? NSColor(srgbRed: 0.32, green: 0.085, blue: 0.13, alpha: 1)
                          : NSColor(srgbRed: 0.06, green: 0.22, blue: 0.26, alpha: 1)
        NSGradient(starting: start, ending: navy)?.draw(in: card, angle: 12)
        let tint = alert ? NSColor(srgbRed: 1, green: 0.39, blue: 0.36, alpha: 1)
            : warning ? NSColor.systemOrange : NSColor(srgbRed: 0.36, green: 0.98, blue: 0.83, alpha: 1)
        let muted = NSColor.white.withAlphaComponent(0.75)
        func label(_ value: String, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat,
                   _ size: CGFloat, _ color: NSColor, bold: Bool = false, right: Bool = false) {
            let style = NSMutableParagraphStyle()
            style.lineBreakMode = .byTruncatingTail
            style.alignment = right ? .right : .left
            let font = NSFont.systemFont(ofSize: size, weight: bold ? .semibold : .regular)
            (value as NSString).draw(in: NSRect(x: x, y: y, width: width, height: 21),
                                    withAttributes: [.font: font, .foregroundColor: color, .paragraphStyle: style])
        }
        let x = rect.minX + 14
        let width = rect.width - 28
        tint.setFill()
        NSBezierPath(ovalIn: NSRect(x: x, y: 21, width: 8, height: 8)).fill()
        label(title, x + 15, 15, width - 83, 15, .white, bold: true)
        label(stamp, x + width - 67, 18, 67, 11, muted, right: true)
        if let first {
            label(first.title, x, 45, width, 14, tint, bold: true)
            label(first.detail, x, 65, width, 12, .white)
        } else {
            for (index, metric) in metrics.enumerated() {
                let col = [0.0, 0.275, 0.60][index]
                let slot = [0.275, 0.325, 0.40][index] * width
                label(metric.0, x + col * width, 45, slot, 11, muted)
                label(metric.1, x + col * width, 61, slot, 13, tint, bold: true)
            }
        }
    }
}
