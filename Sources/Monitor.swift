import AppKit
import ServiceManagement
import UserNotifications

@MainActor
final class Monitor {
    var reading: Reading?
    var history: [Incident] = []
    var samples: [Point] = []
    var failed = false
    var testing = false
    var note: String?
    var login = false
    private(set) var thresholds = Thresholds.load()
    var options: Options { Options(cpu: cpu, writes: writes, thresholds: thresholds) }

    func apply(_ value: Thresholds) {
        guard value.valid, value != thresholds else { return }
        thresholds = value
        value.save()
        if timer != nil && !running { sample() }
    }
    var sound = !UserDefaults.standard.bool(forKey: "quiet") {
        didSet { UserDefaults.standard.set(!sound, forKey: "quiet") }
    }
    var banners = UserDefaults.standard.bool(forKey: "banners") {
        didSet { UserDefaults.standard.set(banners, forKey: "banners") }
    }
    var cpu = !UserDefaults.standard.bool(forKey: "skipCPU") {
        didSet { UserDefaults.standard.set(!cpu, forKey: "skipCPU") }
    }
    var writes = !UserDefaults.standard.bool(forKey: "skipWrites") {
        didSet { UserDefaults.standard.set(!writes, forKey: "skipWrites") }
    }

    var badgeChanged: (() -> Void)?
    private var detector = Detector()
    private var timer: Timer?
    private var running = false
    private var lastSound: Date?
    private var previewEnd: Timer?
    private var player: NSSound?
    private var generation = 0
    private var pressureSource: DispatchSourceMemoryPressure?
    private var lastAttempt = Date.distantPast
    var status: String {
        if testing { return "Test alert" }
        if failed { return "Check failed • Retrying" }
        if reading == nil { return "Checking…" }
        if alerting { return "Needs attention" }
        if reading?.sample.system.pressure == 2 { return "Memory pressure rising" }
        return "All clear"
    }

    var alerting: Bool { testing || !(reading?.alerts.isEmpty ?? true) }
    var tooltip: String {
        if testing { return "Wisp • Test alert" }
        if failed { return "Wisp • Unable to read processes. Retrying…" }
        if let alert = reading?.alerts.first { return "Wisp • \(alert.message)" }
        return "Wisp • \(status)"
    }

    func start() {
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        source.setEventHandler { [weak self] in
            guard let self, abs(self.lastAttempt.timeIntervalSinceNow) > 10 else { return }
            self.sample()
        }
        pressureSource = source
        source.resume()
        sample()
    }

    private func schedule() {
        timer?.invalidate()
        let fast = failed || detector.needsFollowUp || (reading?.sample.system.pressure ?? 1) > 1
        let timer = Timer(timeInterval: fast ? 20 : 60, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.sample() }
        }
        timer.tolerance = 1
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func wake() {
        generation += 1
        detector.resetWindow()
        samples.removeAll()
        reading = nil
        badgeChanged?()
        sample()
    }

    private func sample() {
        guard !running else { return }
        lastAttempt = Date()
        running = true
        let cycle = generation
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let sample = autoreleasepool { try? Sampler.read() }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.running = false
                if cycle == self.generation { self.consume(sample); self.schedule() }
                else { self.sample() }
            }
        }
    }

    func consume(_ sample: Sample?) {
        defer { badgeChanged?() }
        guard let sample else {
            detector.resetWindow()
            failed = true
            reading = nil
            samples.removeAll()
            return
        }
        failed = false
        let result = detector.update(sample, options: options)
        let activeBefore = Set(reading?.alerts.map(\.id) ?? [])
        reading = result
        samples.removeAll { sample.timestamp.timeIntervalSince($0.date) > 900 }
        if samples.count >= 46 { samples.removeFirst() }
        samples.append(Point(result))
        for alert in result.alerts where !activeBefore.contains(alert.id) {
            history.insert(Incident(date: sample.timestamp, alert: alert), at: 0)
        }
        if history.count > 30 { history.removeLast(history.count - 30) }
        guard let first = result.notify.first else { return }
        let soundInterval = min(120, thresholds.cooldown)
        if sound, lastSound.map({ abs(sample.timestamp.timeIntervalSince($0)) >= soundInterval }) ?? true {
            play()
            lastSound = sample.timestamp
        }
        if banners {
            let suffix = result.notify.count > 1 ? " (+\(result.notify.count - 1) more)" : ""
            post(title: first.title + suffix, body: first.detail)
        }
    }

    func report() -> String {
        Report.text(reading, points: samples, history: history,
                    options: options, failed: failed)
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
