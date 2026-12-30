import AppKit

// This view only lives while the settings window is open. Dragging edits a
// local value. A single Apply writes the profile and requests one fresh read.
@MainActor
final class AlertSettingsView: NSView {
    override var isFlipped: Bool { true }
    static let size = NSSize(width: 458, height: 596)

    enum Field: Int, CaseIterable {
        case memory, growth, cpu, writes, delay, cooldown

        var spec: (label: String, min: Double, max: Double, step: Double) {
            switch self {
            case .memory:   return ("Memory usage", 10, 50, 1)
            case .growth:   return ("Memory growth", 0.5, 8, 0.5)
            case .cpu:      return ("CPU usage", 50, 500, 5)
            case .writes:   return ("Disk writes", 10, 500, 5)
            case .delay:    return ("Alert delay", 20, 300, 10)
            case .cooldown: return ("Alert cooldown", 1, 60, 1)
            }
        }
    }

    private(set) var draft: Thresholds
    private let commit: (Thresholds) -> Void
    private let preset = NSSegmentedControl(labels: Thresholds.presets.map(\.profileName),
                                            trackingMode: .selectOne, target: nil, action: nil)
    private let signal = NSPopUpButton()
    private let heading = ProfileHeading()
    private var sliders: [NSSlider] = []
    private var descriptions: [NSTextField] = []
    private var amounts: [NSTextField] = []
    private let cpuEnabled: Bool
    private let diskEnabled: Bool

    init(options: Options, commit: @escaping (Thresholds) -> Void) {
        draft = options.thresholds
        cpuEnabled = options.cpu
        diskEnabled = options.writes
        self.commit = commit
        super.init(frame: NSRect(origin: .zero, size: Self.size))
        heading.frame = NSRect(x: 18, y: 12, width: 422, height: 69)
        addSubview(heading)
        preset.frame = NSRect(x: 17, y: 92, width: 424, height: 28)
        preset.segmentDistribution = .fillEqually
        preset.target = self
        preset.action = #selector(selectPreset)
        preset.setAccessibilityLabel("Sensitivity profile")
        addSubview(preset)

        for field in Field.allCases { makeRow(field) }
        let separator = NSBox(frame: NSRect(x: 20, y: 532, width: 418, height: 1))
        separator.boxType = .separator
        addSubview(separator)
        makeButton("Reset to defaults", x: 12, width: 151, action: #selector(reset))
        makeButton("Cancel", x: 260, width: 87, action: #selector(cancel), key: "\u{1B}")
        makeButton("Apply", x: 350, width: 96, action: #selector(save), key: "\r")
        refresh()
    }

    required init?(coder: NSCoder) { nil }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        dirtyRect.fill()
    }

    private func makeButton(_ title: String, x: CGFloat, width: CGFloat,
                            action: Selector, key: String = "") {
        let button = NSButton(title: title, target: self, action: action)
        button.bezelStyle = .rounded
        button.keyEquivalent = key
        button.frame = NSRect(x: x, y: 545, width: width, height: 33)
        addSubview(button)
    }

    private func makeRow(_ field: Field) {
        let y = 138 + CGFloat(field.rawValue) * 65
        let config = field.spec
        let label = NSTextField(labelWithString: config.label)
        label.frame = NSRect(x: 20, y: y, width: 122, height: 19)
        label.font = .systemFont(ofSize: 13, weight: .semibold)
        addSubview(label)
        let hint = NSTextField(labelWithString: "")
        hint.frame = NSRect(x: 143, y: y + 1, width: 209, height: 17)
        hint.textColor = .secondaryLabelColor
        hint.font = .systemFont(ofSize: 11)
        hint.lineBreakMode = .byTruncatingTail
        addSubview(hint)
        descriptions.append(hint)
        if field == .delay {
            signal.addItems(withTitles: Delays.Signal.allCases.map(\.title))
            signal.controlSize = .small
            signal.frame = NSRect(x: 142, y: y - 3, width: 164, height: 24)
            signal.target = self
            signal.action = #selector(selectSignal)
            signal.setAccessibilityLabel("Choose which alert to delay")
            addSubview(signal)
        }
        let amount = NSTextField(labelWithString: "")
        amount.frame = NSRect(x: 346, y: y, width: 92, height: 19)
        amount.alignment = .right
        amount.font = .monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
        amount.textColor = NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? NSColor(srgbRed: 0.34, green: 0.93, blue: 0.80, alpha: 1)
                : NSColor(srgbRed: 0.01, green: 0.39, blue: 0.36, alpha: 1)
        }
        addSubview(amount)
        amounts.append(amount)
        let slider = StepSlider(value: 0, minValue: 0, maxValue: (config.max - config.min) / config.step,
                                target: self, action: #selector(change(_:)))
        slider.frame = NSRect(x: 19, y: y + 22, width: 420, height: 24)
        slider.trackFillColor = NSColor(srgbRed: 0.05, green: 0.65, blue: 0.59, alpha: 1)
        slider.tag = field.rawValue
        slider.isContinuous = true
        slider.setAccessibilityLabel(config.label)
        addSubview(slider)
        sliders.append(slider)
    }

    private var selectedDelay: Delays.Signal {
        Delays.Signal(rawValue: signal.indexOfSelectedItem) ?? .memory
    }

    func display(_ value: Thresholds) {
        draft = value
        refresh()
    }

    private func refresh() {
        let t = draft
        let ram = ProcessInfo.processInfo.physicalMemory
        let index = Units.memory(t.indexingMemory)
        preset.selectedSegment = Thresholds.presets.firstIndex(of: t) ?? -1
        heading.profile = t.profileName
        for field in Field.allCases {
            let value: Double
            let text: String
            let hint: String
            switch field {
            case .memory:
                value = Double(t.memoryPercent)
                text = "\(t.memoryPercent)%"
                hint = "\(Units.memory(t.memoryLimit(ram)))  ·  Indexing \(index)"
            case .growth:
                value = t.growthGB
                text = String(format: "%.1f GB", value)
                hint = "Increase across multiple samples"
            case .cpu:
                value = Double(t.cpuPercent)
                text = "\(t.cpuPercent)%"
                hint = cpuEnabled ? "Per process  ·  Indexing \(t.indexingCPUText)%" : "CPU alerts are off in Settings"
            case .writes:
                value = Double(t.diskMBps)
                text = "\(t.diskMBps) MB/s"
                hint = diskEnabled ? "Across all drives" : "Disk alerts are off in Settings"
            case .delay:
                let duration = t.delays[keyPath: selectedDelay.key]
                value = Double(duration)
                text = "\(duration) s"
                hint = ""
            case .cooldown:
                value = Double(t.cooldownMinutes)
                text = "\(t.cooldownMinutes) min"
                hint = "Before the same alert can repeat"
            }
            let i = field.rawValue
            amounts[i].stringValue = text
            descriptions[i].stringValue = hint
            sliders[i].doubleValue = ((value - field.spec.min) / field.spec.step).rounded()
            sliders[i].setAccessibilityValueDescription(text)
            sliders[i].toolTip = field == .delay
                ? "How long \(selectedDelay.title.lowercased()) must stay high. Detection follows the sample schedule."
                : "\(field.spec.label) · \(text)"
        }
    }

    @objc private func change(_ sender: NSSlider) {
        guard let field = Field(rawValue: sender.tag) else { return }
        let value = field.spec.min + sender.doubleValue.rounded() * field.spec.step
        switch field {
        case .memory: draft.memoryPercent = Int(value)
        case .growth: draft.growthGB = value
        case .cpu: draft.cpuPercent = Int(value)
        case .writes: draft.diskMBps = Int(value)
        case .delay: draft.delays[keyPath: selectedDelay.key] = Int(value)
        case .cooldown: draft.cooldownMinutes = Int(value)
        }
        refresh()
    }

    @objc private func selectSignal() { refresh() }
    @objc private func selectPreset() {
        guard Thresholds.presets.indices.contains(preset.selectedSegment) else { return }
        display(Thresholds.presets[preset.selectedSegment])
    }
    @objc private func reset() { display(.balanced) }
    @objc private func save() { commit(draft); window?.close() }
    @objc private func cancel() { window?.close() }
}

private final class StepSlider: NSSlider {
    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 123, 125: doubleValue = max(minValue, doubleValue.rounded() - 1)
        case 124, 126: doubleValue = min(maxValue, doubleValue.rounded() + 1)
        default: super.keyDown(with: event); return
        }
        sendAction(action, to: target)
    }
}

private final class ProfileHeading: NSView {
    var profile = "" {
        didSet {
            if oldValue != profile { needsDisplay = true }
            setAccessibilityLabel("Alert sensitivity. \(profile). Critical memory alerts always stay on.")
        }
    }
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        let bg = NSBezierPath(roundedRect: bounds, xRadius: 13, yRadius: 13)
        let start = NSColor(srgbRed: 0.06, green: 0.22, blue: 0.26, alpha: 1)
        let end = NSColor(srgbRed: 0.035, green: 0.08, blue: 0.15, alpha: 1)
        NSGradient(starting: start, ending: end)?.draw(in: bg, angle: 12)
        let mint = NSColor(srgbRed: 0.36, green: 0.98, blue: 0.83, alpha: 1)
        func text(_ title: String, _ size: CGFloat, _ weight: NSFont.Weight,
                  _ color: NSColor, y: CGFloat, right: Bool = false) {
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color]
            let x = right ? bounds.width - 16 - (title as NSString).size(withAttributes: attrs).width : 16
            (title as NSString).draw(at: NSPoint(x: x, y: y), withAttributes: attrs)
        }
        text("Alert sensitivity", 17, .semibold, .white, y: 11)
        text(profile, 13, .semibold, mint, y: 14, right: true)
        text("Critical memory alerts always stay on.", 12, .regular, .white.withAlphaComponent(0.82), y: 37)
    }
}
