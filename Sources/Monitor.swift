import AppKit
import ServiceManagement
import UserNotifications

// A delivery decision has no side effects. One batch can produce at most one
// sound and one banner, even when several processes cross limits together.
struct Delivery {
    var playSound = false
    var banner: Alert?
    var additional = 0
}

struct AlertSession {
    var history: [Incident] = []
    private var lastSound: (time: Date, priority: Int)?

    mutating func record(_ reading: Reading, sound: Bool, banners: Bool, cooldown: TimeInterval) -> Delivery {
        record(reading.events, notify: reading.notify, at: reading.sample.timestamp,
               sound: sound, banners: banners, cooldown: cooldown)
    }

    mutating func record(_ events: [Alert], notify: [Alert], at now: Date,
                         sound: Bool, banners: Bool, cooldown: TimeInterval) -> Delivery {
        if !events.isEmpty {
            let recent = events.sorted { $0.priority > $1.priority }.prefix(30)
            let index = history.firstIndex { $0.date <= now } ?? history.endIndex
            history.insert(contentsOf: recent.map { Incident(date: now, alert: $0) }, at: index)
            if history.count > 30 { history.removeLast(history.count - 30) }
        }
        guard let first = notify.first else { return Delivery() }
        let allowSound = lastSound.map {
            first.priority > $0.priority || abs(now.timeIntervalSince($0.time)) >= min(120, cooldown)
        } ?? true
        if sound && allowSound { lastSound = (now, first.priority) }
        return Delivery(playSound: sound && allowSound, banner: banners ? first : nil, additional: notify.count - 1)
    }
}

@MainActor
final class Monitor {
    private(set) var reading: Reading?
    private(set) var alerts: [Alert] = []
    private var session = AlertSession()
    var history: [Incident] {
        get { session.history }
        set { session.history = newValue }
    }
    private(set) var samples: [Point] = []
    private(set) var failed = false
    var testing = false
    var note: String?
    var login = false
    private(set) var thresholds: Thresholds

    init(physicalMemory: UInt64 = ProcessInfo.processInfo.physicalMemory,
         thresholds: Thresholds = .load(), sound: Bool = !UserDefaults.standard.bool(forKey: "quiet"),
         banners: Bool = UserDefaults.standard.bool(forKey: "banners")) {
        detector = Detector(physicalMemory: physicalMemory)
        self.thresholds = thresholds
        self.sound = sound
        self.banners = banners
    }

    var options: Options { Options(cpu: cpu, writes: writes, thresholds: thresholds) }

    func apply(_ value: Thresholds) {
        guard value.valid, value != thresholds else { return }
        thresholds = value
        value.save()
        if timer != nil && !running { sample() }
    }
    var sound: Bool {
        didSet { UserDefaults.standard.set(!sound, forKey: "quiet") }
    }
    var banners: Bool {
        didSet { UserDefaults.standard.set(banners, forKey: "banners") }
    }
    var cpu = !UserDefaults.standard.bool(forKey: "skipCPU") {
        didSet { UserDefaults.standard.set(!cpu, forKey: "skipCPU") }
    }
    var writes = !UserDefaults.standard.bool(forKey: "skipWrites") {
        didSet { UserDefaults.standard.set(!writes, forKey: "skipWrites") }
    }

    var badgeChanged: (() -> Void)?
    private(set) var detector: Detector
    private var timer: Timer?
    private var running = false
    private var pressureEventDuringRead: Date?
    private var previewEnd: Timer?
    private var player: NSSound?
    private var generation = 0
    private var pressureSource: DispatchSourceMemoryPressure?
    private var lastAttempt = Date.distantPast
    var status: String {
        if testing { return "Test alert" }
        if alerting { return "Needs attention" }
        if failed { return "Check failed • Retrying" }
        if reading == nil { return "Checking…" }
        if detector.pressureLevel == 2 { return "Memory pressure rising" }
        return "All clear"
    }

    var alerting: Bool { testing || !alerts.isEmpty }
    var tooltip: String {
        if testing { return "Wisp • Test alert" }
        if let alert = alerts.first { return "Wisp • \(alert.message)" }
        if failed { return "Wisp • Unable to read processes. Retrying…" }
        return "Wisp • \(status)"
    }

    func start() {
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.normal, .warning, .critical], queue: .main)
        source.setEventHandler { [weak self] in
            guard let self, let event = self.pressureSource?.data else { return }
            let now = Date()
            self.deliver(self.pressureChanged(event, at: now))
            if !event.isDisjoint(with: [.warning, .critical]) {
                self.sample(at: now, expedited: true)
            }
        }
        pressureSource = source
        source.resume()
        sample()
    }

    func pressureChanged(_ event: DispatchSource.MemoryPressureEvent, at now: Date) -> Delivery {
        // Dispatch can coalesce flags. Always surface the most serious event.
        let level: Int
        if event.contains(.critical) { level = 4 }
        else if event.contains(.warning) { level = 2 }
        else if event.contains(.normal) { level = 1 }
        else { return Delivery() }
        if running { pressureEventDuringRead = now }
        let change = detector.updatePressure(level, at: now, cooldown: thresholds.cooldown)
        if level == 1 { alerts.removeAll { $0.id == "pressure" } }
        if let change { alerts.insert(change.event, at: 0) }
        defer { badgeChanged?() }
        guard let change else { return Delivery() }
        return session.record([change.event], notify: change.notify ? [change.event] : [], at: now,
                              sound: sound, banners: banners, cooldown: thresholds.cooldown)
    }

    private func schedule() {
        timer?.invalidate()
        let fast = failed || detector.needsFollowUp
        let timer = Timer(timeInterval: fast ? 20 : 60, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.sample() }
        }
        timer.tolerance = 1
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func wake() {
        resetAfterWake()
        sample()
    }

    func resetAfterWake() {
        generation += 1
        resetReadings()
        failed = false
        badgeChanged?()
    }

    private func resetReadings() {
        detector.resetWindow()
        samples.removeAll()
        reading = nil
        alerts = detector.pressureAlert.map { [$0] } ?? []
    }

    func beginSampling(at now: Date, expedited: Bool = false) -> Int? {
        guard !running else { return nil }
        if expedited && (0...10).contains(now.timeIntervalSince(lastAttempt)) {
            if let timer, timer.fireDate.timeIntervalSince(now) > 20 {
                timer.fireDate = now.addingTimeInterval(20)
            }
            return nil
        }
        lastAttempt = now
        running = true
        pressureEventDuringRead = nil
        return generation
    }

    private func sample(at now: Date = Date(), expedited: Bool = false) {
        guard let cycle = beginSampling(at: now, expedited: expedited) else { return }
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let sample = autoreleasepool { try? Sampler.read() }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if let delivery = self.finishSampling(sample, cycle: cycle) {
                    self.deliver(delivery)
                    self.schedule()
                } else {
                    self.sample()
                }
            }
        }
    }

    func finishSampling(_ sample: Sample?, cycle: Int) -> Delivery? {
        running = false
        guard cycle == generation else { return nil }
        return consume(sample)
    }

    @discardableResult
    func consume(_ sample: Sample?) -> Delivery {
        defer { badgeChanged?() }
        guard let sample else {
            resetReadings()
            failed = true
            return Delivery()
        }
        failed = false
        // A sample queued on the main thread may predate a newer dispatch event.
        let stale = pressureEventDuringRead.map { sample.timestamp <= $0 } ?? false
        pressureEventDuringRead = nil
        let result = detector.update(sample, options: options, ignorePressure: stale)
        reading = result
        alerts = result.alerts
        samples.removeAll { !(0...900).contains(sample.timestamp.timeIntervalSince($0.date)) }
        if samples.count >= 46 { samples.removeFirst() }
        samples.append(Point(result))
        // Keep late diagnostics without replacing a newer pressure notification.
        let superseded = stale && detector.pressureAlert != nil
        return session.record(result, sound: sound && !superseded, banners: banners && !superseded,
                              cooldown: thresholds.cooldown)
    }

    private func deliver(_ decision: Delivery) {
        if decision.playSound { play() }
        if let first = decision.banner {
            let suffix = decision.additional > 0 ? " (+\(decision.additional) more)" : ""
            post(title: first.title + suffix, body: first.detail)
        }
    }

    func report() -> String {
        Report.text(reading, points: samples, history: history,
                    options: options, failed: failed, active: alerts)
    }

    private func play() {
        player = NSSound(data: Signal.tone())
        player?.play()
    }

    func test() {
        testing = true
        badgeChanged?()
        if sound { play() }
        if banners { post(title: "Test alert", body: "Wisp is ready. This was only a test.") }
        previewEnd?.invalidate()
        let timer = Timer(timeInterval: 4, repeats: false) { [weak self] _ in
            Task { @MainActor in
                self?.testing = false
                self?.badgeChanged?()
            }
        }
        previewEnd = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func post(title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        let request = UNNotificationRequest(identifier: "wisp-current", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { error in
            if error != nil {
                Task { @MainActor in self.note = "Check Wisp in System Settings → Notifications." }
            }
        }
    }

    func configureBanners(_ enabled: Bool) {
        note = nil
        guard enabled else { banners = false; return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) { granted, _ in
            Task { @MainActor in
                self.banners = granted
                if !granted { self.note = "Allow Wisp in System Settings → Notifications." }
            }
        }
    }

    func refreshLogin() {
        let status = SMAppService.mainApp.status
        login = status == .enabled || status == .requiresApproval
        if status == .requiresApproval { note = "Allow Wisp in System Settings → General → Login Items." }
    }

    func setLogin(_ enabled: Bool) {
        note = nil
        do {
            if enabled { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
        } catch {
            note = "Could not change login settings. Check General → Login Items in System Settings."
        }
        refreshLogin()
    }
}
