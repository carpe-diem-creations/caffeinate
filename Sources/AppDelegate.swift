import AppKit
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let menu = NSMenu()
    private let assertion = PowerAssertion()
    private let battery = BatteryMonitor()

    private var endDate: Date?
    private var expiryTimer: DispatchSourceTimer?
    private var note: String? // why it last turned off (shown in the menu)

    private let defaults = UserDefaults.standard
    private var keepDisplayAwake: Bool {
        get { defaults.bool(forKey: "keepDisplayAwake") }
        set { defaults.set(newValue, forKey: "keepDisplayAwake") }
    }
    /// 0 = never turn off for battery.
    private var batteryThreshold: Int {
        get { defaults.integer(forKey: "batteryThreshold") }
        set { defaults.set(newValue, forKey: "batteryThreshold") }
    }

    private static let durations = [15, 30, 60, 120, 240, 480] // minutes
    private static let thresholds = [5, 10, 15, 20, 25, 30, 40, 50]

    func applicationDidFinishLaunching(_ notification: Notification) {
        defaults.register(defaults: ["batteryThreshold": 15, "keepDisplayAwake": false])

        menu.delegate = self
        menu.autoenablesItems = false
        if let button = statusItem.button {
            button.target = self
            button.action = #selector(statusItemClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        battery.onChange = { [weak self] in
            MainActor.assumeIsolated { self?.checkBattery() }
        }
        updateIcon()
    }

    func applicationWillTerminate(_ notification: Notification) {
        assertion.release()
    }

    // MARK: - Status item

    /// Left click toggles; right-click (or ⌃/⌥-click) opens the menu.
    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        let wantsMenu = event?.type == .rightMouseUp
            || event?.modifierFlags.contains(.control) == true
            || event?.modifierFlags.contains(.option) == true
        if wantsMenu {
            statusItem.menu = menu
            sender.performClick(nil) // tracks the menu synchronously
            statusItem.menu = nil
        } else {
            assertion.isHeld ? turnOff() : turnOn(until: nil)
        }
    }

    private func updateIcon() {
        guard let button = statusItem.button else { return }
        let on = assertion.isHeld
        let image = NSImage(systemSymbolName: on ? "cup.and.saucer.fill" : "cup.and.saucer",
                            accessibilityDescription: on ? "Caffeinate on" : "Caffeinate off")?
            // Unconfigured symbols render at ~13pt, smaller than system menu bar icons.
            .withSymbolConfiguration(.init(pointSize: 16, weight: .regular))
        image?.isTemplate = true
        button.image = image
        if on {
            button.toolTip = endDate.map { "Awake until \(Self.timeFormatter.string(from: $0))" } ?? "Awake until turned off"
        } else {
            button.toolTip = "Caffeinate off — click to keep awake, right-click for options"
        }
    }

    // MARK: - On / off

    private func turnOn(until date: Date?) {
        if let reason = batteryBlockReason() {
            note = reason
            NSSound.beep()
            return
        }
        guard assertion.acquire(keepDisplayAwake: keepDisplayAwake) else {
            note = "Couldn't create power assertion"
            NSSound.beep()
            return
        }
        note = nil
        endDate = date
        scheduleExpiry(date)
        battery.start()
        updateIcon()
    }

    private func turnOff(note: String? = nil) {
        assertion.release()
        expiryTimer?.cancel()
        expiryTimer = nil
        endDate = nil
        battery.stop()
        self.note = note
        updateIcon()
    }

    /// Uses wall-clock time so the deadline still holds across sleep.
    private func scheduleExpiry(_ date: Date?) {
        expiryTimer?.cancel()
        expiryTimer = nil
        guard let date else { return }
        let secs = date.timeIntervalSince1970
        let deadline = DispatchWallTime(timespec: timespec(
            tv_sec: Int(secs),
            tv_nsec: Int((secs - secs.rounded(.down)) * 1_000_000_000)))
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(wallDeadline: deadline, leeway: .seconds(2))
        timer.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                self?.turnOff(note: "Timer ended at \(Self.timeFormatter.string(from: Date()))")
            }
        }
        timer.resume()
        expiryTimer = timer
    }

    // MARK: - Battery

    private func batteryBlockReason() -> String? {
        let threshold = batteryThreshold
        guard threshold > 0, let status = BatteryMonitor.current(),
              status.onBattery, status.percent < threshold else { return nil }
        return "Battery at \(status.percent)% (below \(threshold)%)"
    }

    private func checkBattery() {
        guard assertion.isHeld, let reason = batteryBlockReason() else { return }
        turnOff(note: "Turned off: \(reason)")
    }

    // MARK: - Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let on = assertion.isHeld

        menu.addItem(info(on ? "Caffeinate: On" : "Caffeinate: Off"))
        if on {
            if let endDate {
                let seconds = (max(0, endDate.timeIntervalSinceNow) / 60).rounded(.up) * 60
                let left = Self.remainingFormatter.string(from: seconds) ?? ""
                menu.addItem(info("Until \(Self.timeFormatter.string(from: endDate)) · \(left) left"))
            } else {
                menu.addItem(info("Until turned off"))
            }
        }
        if let note { menu.addItem(info(note)) }
        menu.addItem(.separator())

        menu.addItem(on ? action("Turn Off", #selector(turnOffClicked))
                        : action("Turn On", #selector(turnOnClicked)))

        let forItem = NSMenuItem(title: on ? "Keep Awake For" : "Turn On For", action: nil, keyEquivalent: "")
        let forMenu = NSMenu()
        for minutes in Self.durations {
            let item = action(Self.durationTitle(minutes), #selector(durationClicked(_:)))
            item.tag = minutes
            forMenu.addItem(item)
        }
        forMenu.addItem(.separator())
        forMenu.addItem(action("Custom…", #selector(customDurationClicked)))
        forItem.submenu = forMenu
        menu.addItem(forItem)

        menu.addItem(action(on ? "Keep Awake Until…" : "Turn On Until…", #selector(untilClicked)))
        menu.addItem(.separator())

        let display = action("Keep Display Awake", #selector(toggleDisplay))
        display.state = keepDisplayAwake ? .on : .off
        menu.addItem(display)

        let batteryItem = NSMenuItem(title: "Turn Off on Low Battery", action: nil, keyEquivalent: "")
        let batteryMenu = NSMenu()
        if let status = BatteryMonitor.current() {
            batteryMenu.addItem(info("Battery: \(status.percent)%\(status.onBattery ? "" : " (on power)")"))
        } else {
            batteryMenu.addItem(info("No battery detected"))
        }
        batteryMenu.addItem(.separator())
        let never = action("Never", #selector(thresholdClicked(_:)))
        never.tag = 0
        never.state = batteryThreshold == 0 ? .on : .off
        batteryMenu.addItem(never)
        for value in Self.thresholds {
            let item = action("Below \(value)%", #selector(thresholdClicked(_:)))
            item.tag = value
            item.state = batteryThreshold == value ? .on : .off
            batteryMenu.addItem(item)
        }
        batteryItem.submenu = batteryMenu
        menu.addItem(batteryItem)

        let login = action("Launch at Login", #selector(toggleLogin))
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)

        menu.addItem(.separator())
        menu.addItem(action("Quit Caffeinate", #selector(quit), key: "q"))
    }

    private func info(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    private func action(_ title: String, _ selector: Selector, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: selector, keyEquivalent: key)
        item.target = self
        return item
    }

    // MARK: - Menu actions

    @objc private func turnOnClicked() { turnOn(until: nil) }
    @objc private func turnOffClicked() { turnOff() }

    @objc private func durationClicked(_ sender: NSMenuItem) {
        turnOn(until: Date().addingTimeInterval(TimeInterval(sender.tag * 60)))
    }

    @objc private func customDurationClicked() {
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 220, height: 24))
        field.placeholderString = "e.g. 45m, 1h30m, 2.5h"
        let alert = NSAlert()
        alert.messageText = "Keep awake for…"
        alert.informativeText = "Enter a duration. A plain number means minutes."
        alert.accessoryView = field
        alert.addButton(withTitle: "Start")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        guard let seconds = Self.parseDuration(field.stringValue), seconds >= 60 else {
            NSSound.beep()
            return
        }
        turnOn(until: Date().addingTimeInterval(seconds))
    }

    @objc private func untilClicked() {
        let picker = NSDatePicker(frame: NSRect(x: 0, y: 0, width: 120, height: 28))
        picker.datePickerStyle = .textFieldAndStepper
        picker.datePickerElements = .hourMinute
        picker.dateValue = endDate ?? Date().addingTimeInterval(3600)
        picker.sizeToFit()
        let alert = NSAlert()
        alert.messageText = "Keep awake until…"
        alert.informativeText = "If the time has already passed today, it means tomorrow."
        alert.accessoryView = picker
        alert.addButton(withTitle: "Start")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let calendar = Calendar.current
        let parts = calendar.dateComponents([.hour, .minute], from: picker.dateValue)
        guard let target = calendar.nextDate(after: Date(), matching: parts, matchingPolicy: .nextTime) else { return }
        turnOn(until: target)
    }

    @objc private func toggleDisplay() {
        keepDisplayAwake.toggle()
        if assertion.isHeld { assertion.acquire(keepDisplayAwake: keepDisplayAwake) }
    }

    @objc private func thresholdClicked(_ sender: NSMenuItem) {
        batteryThreshold = sender.tag
        checkBattery()
    }

    @objc private func toggleLogin() {
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled { try service.unregister() } else { try service.register() }
        } catch {
            note = "Launch at Login failed: \(error.localizedDescription)"
        }
    }

    @objc private func quit() { NSApp.terminate(nil) }

    // MARK: - Formatting

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .none
        f.timeStyle = .short
        return f
    }()

    private static let remainingFormatter: DateComponentsFormatter = {
        let f = DateComponentsFormatter()
        f.allowedUnits = [.hour, .minute]
        f.unitsStyle = .abbreviated
        return f
    }()

    private static func durationTitle(_ minutes: Int) -> String {
        if minutes < 60 { return "\(minutes) Minutes" }
        let hours = minutes / 60
        return hours == 1 ? "1 Hour" : "\(hours) Hours"
    }

    /// "90" → 90 min, "1h30m" / "1h30" / "2.5h" / "45m". Returns seconds.
    static func parseDuration(_ input: String) -> TimeInterval? {
        let text = input.lowercased().filter { !$0.isWhitespace }
        guard !text.isEmpty else { return nil }
        if let minutes = Double(text) { return minutes * 60 }
        var total = 0.0
        var number = ""
        for ch in text {
            if ch.isNumber || ch == "." {
                number.append(ch)
                continue
            }
            guard let value = Double(number) else { return nil }
            switch ch {
            case "h": total += value * 3600
            case "m": total += value * 60
            default: return nil
            }
            number = ""
        }
        if !number.isEmpty { // trailing "30" in "1h30" = minutes
            guard let value = Double(number) else { return nil }
            total += value * 60
        }
        return total
    }
}
