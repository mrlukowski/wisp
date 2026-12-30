import AppKit
import UserNotifications

@main
@MainActor
final class Wisp: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate, NSMenuDelegate, NSWindowDelegate {
    private let monitor = Monitor()
    private var item: NSStatusItem!
    private let normal = Signal.icon(alert: false)
    private let alert = Signal.icon(alert: true)
    private let unavailable = Signal.icon(alert: false, unavailable: true)
    private let menu = NSMenu(title: "Wisp")
    private var settingsWindow: NSWindow?
    private var copiedUntil = Date.distantPast

    static func main() {
        let app = NSApplication.shared
        let delegate = Wisp()
        app.setActivationPolicy(.accessory)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let id = Bundle.main.bundleIdentifier,
           NSRunningApplication.runningApplications(withBundleIdentifier: id).contains(where: {
               $0.processIdentifier != ProcessInfo.processInfo.processIdentifier && !$0.isTerminated
           }) {
            NSApp.terminate(nil)
            return
        }
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        menu.delegate = self
        menu.autoenablesItems = false
        item.menu = menu
        item.button?.setAccessibilityLabel("Wisp")
        UNUserNotificationCenter.current().delegate = self
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(wake),
            name: NSWorkspace.didWakeNotification, object: nil)
        monitor.badgeChanged = { [weak self] in self?.update() }
        update()
        monitor.start()
    }

    @objc private func wake() { monitor.wake() }

    private func update() {
        let copied = copiedUntil > Date()
        if monitor.alerting { item.button?.image = alert }
        else if monitor.failed { item.button?.image = unavailable }
        else if copied { item.button?.image = NSImage(systemSymbolName: "checkmark", accessibilityDescription: "Copied") }
        else { item.button?.image = normal }
        item.button?.toolTip = copied ? "Report copied" : monitor.tooltip
        item.button?.setAccessibilityValue(monitor.tooltip)
        if let header = menu.items.first, header.view is StatusCard {
            header.view = StatusCard(monitor: monitor)
        }
    }

    @discardableResult
    private func add(_ name: String, _ symbol: String? = nil, _ action: Selector? = nil,
                     to parent: NSMenu? = nil, checked: Bool? = nil) -> NSMenuItem {
        let row = NSMenuItem(title: name, action: action, keyEquivalent: "")
        row.target = self
        if let symbol { row.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
        if let checked { row.state = checked ? .on : .off }
        row.isEnabled = action != nil
        (parent ?? menu).addItem(row)
        return row
    }

    private func submenu(_ name: String, _ symbol: String, to parent: NSMenu? = nil) -> NSMenu {
        let row = add(name, symbol, to: parent)
        let list = NSMenu(title: name)
        list.autoenablesItems = false
        row.submenu = list
        row.isEnabled = true
        return list
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        monitor.refreshLogin()
        add("Wisp").view = StatusCard(monitor: monitor)
        if let alerts = monitor.reading?.alerts, !alerts.isEmpty {
            for event in alerts.dropFirst() { add(event.message, event.symbol) }
            if alerts.count == 1, let alert = alerts.first {
                let hint = alert.id == "disk" ? "Check Bytes Written in the Disk tab."
                    : alert.id.hasPrefix("cpu/") ? "Sort by % CPU in the CPU tab."
                    : "Check pressure in the Memory tab."
                add(hint)
            }
        }
        if let note = monitor.note { add(note) }
        let copied = copiedUntil > Date()
        add(copied ? "Report copied" : "Copy report", copied ? "checkmark" : "doc.on.doc",
            #selector(copyReport)).toolTip = "Copy diagnostics for a chat. Includes names and PIDs only for alerts."
        add("Activity Monitor", "waveform.path.ecg", #selector(inspect))
        if !monitor.history.isEmpty {
            let recent = submenu("Recent alerts (\(monitor.history.count))", "clock.arrow.circlepath")
            for event in monitor.history {
                let stamp = event.date.formatted(date: .omitted, time: .shortened)
                add("\(stamp)   \(event.alert.message)", event.alert.symbol, to: recent)
            }
            recent.addItem(.separator())
            add("Clear history", "trash", #selector(clear), to: recent)
        }
        menu.addItem(.separator())
        let settings = submenu("Settings", "gearshape")
        let sensitivity = submenu("Sensitivity · \(monitor.thresholds.profileName)", "slider.horizontal.3", to: settings)
        for (index, profile) in Thresholds.presets.enumerated() {
            let row = add(profile.profileName, nil, #selector(usePreset(_:)), to: sensitivity,
                          checked: monitor.thresholds == profile)
            row.tag = index
        }
        add("Advanced settings…", "switch.2", #selector(openSettings), to: settings)
        add("Test alert", "bell", #selector(test), to: settings)
        settings.addItem(.separator())
        add("Alert sound", nil, #selector(sound), to: settings, checked: monitor.sound)
        add("Notification banners", nil, #selector(banners), to: settings, checked: monitor.banners)
        add("Start at login", nil, #selector(login), to: settings, checked: monitor.login)
        settings.addItem(.separator())
        add("Sustained CPU usage", nil, #selector(cpu), to: settings, checked: monitor.cpu)
        add("Heavy disk writes", nil, #selector(writes), to: settings, checked: monitor.writes)
        add("Memory and swap alerts are always on.", to: settings)
        add("Quit Wisp", "power", #selector(quit)).keyEquivalent = "q"
    }

    func menuDidClose(_ menu: NSMenu) {
        // Leave the selected action intact until AppKit has dispatched it.
        DispatchQueue.main.async { [weak menu] in
            guard let menu, menu.highlightedItem == nil else { return }
            menu.removeAllItems()
        }
    }

    @objc private func usePreset(_ sender: NSMenuItem) {
        guard Thresholds.presets.indices.contains(sender.tag) else { return }
        let profile = Thresholds.presets[sender.tag]
        monitor.apply(profile)
        (settingsWindow?.contentView as? AlertSettingsView)?.display(profile)
    }

    @objc private func openSettings() {
        NSApp.activate()
        if let existing = settingsWindow {
            existing.makeKeyAndOrderFront(nil)
            return
        }
        let panel = NSWindow(contentRect: NSRect(origin: .zero, size: AlertSettingsView.size),
                             styleMask: [.titled, .closable], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.title = "Wisp"
        panel.delegate = self
        panel.contentView = AlertSettingsView(options: monitor.options) { [weak self] value in
            self?.monitor.apply(value)
        }
        settingsWindow = panel
        panel.center()
        panel.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        if let window = notification.object as? NSWindow, window === settingsWindow {
            settingsWindow = nil
        }
    }

    @objc private func test() { monitor.test() }
    @objc private func clear() { monitor.history.removeAll() }
    @objc private func sound() { monitor.sound.toggle() }
    @objc private func cpu() { monitor.cpu.toggle() }
    @objc private func writes() { monitor.writes.toggle() }
    @objc private func banners() { monitor.configureBanners(!monitor.banners) }
    @objc private func login() { monitor.setLogin(!monitor.login) }
    @objc private func quit() { NSApp.terminate(nil) }

    @objc private func copyReport() {
        let text = monitor.report()
        let clipboard = NSPasteboard.general
        clipboard.clearContents()
        if clipboard.setString(text, forType: .string) {
            monitor.note = nil
            copiedUntil = Date().addingTimeInterval(2)
            update()
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.1) { [weak self] in self?.update() }
        } else {
            monitor.note = "Could not copy. Please try again."
        }
    }

    @objc private func inspect() {
        let workspace = NSWorkspace.shared
        if let url = workspace.urlForApplication(withBundleIdentifier: "com.apple.ActivityMonitor") {
            workspace.openApplication(at: url, configuration: .init())
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completion: @escaping (UNNotificationPresentationOptions) -> Void) {
        completion([.banner])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse, withCompletionHandler completion: @escaping () -> Void) {
        Task { @MainActor in
            self.item.button?.performClick(nil)
            completion()
        }
    }
}
