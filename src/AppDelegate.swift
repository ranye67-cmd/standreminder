import AppKit
import CoreGraphics
import UserNotifications

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, UNUserNotificationCenterDelegate {
    private var statusItem: NSStatusItem!
    private var timer: Timer?
    private var engine = BreakReminderEngine()
    private var lastTick = Date()
    private var lastIdle: TimeInterval = 0
    private var lastLocked = false
    private var lastMode = ""
    private var didRequestAuth = false

    private let intervalDefaultsKey = "intervalMinutes"
    private let notificationCategoryID = "BREAK_REMINDER"
    private let snoozeActionID = "SNOOZE_10"
    private let logURL = URL(fileURLWithPath: NSHomeDirectory())
        .appendingPathComponent("Library/Logs/StandReminder.log")

    // MARK: - Lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard acquireSingleInstance() else { return }

        let defaults = UserDefaults.standard
        if defaults.object(forKey: intervalDefaultsKey) != nil {
            let minutes = defaults.integer(forKey: intervalDefaultsKey)
            if minutes > 0 {
                engine.setInterval(TimeInterval(minutes * 60))
            }
        }

        setupStatusItem()
        setupNotifications()

        lastTick = Date()
        let t = Timer(timeInterval: 1.0, target: self, selector: #selector(onTick),
                      userInfo: nil, repeats: true)
        RunLoop.main.add(t, forMode: .common)
        timer = t

        log("launched pid=\(getpid()) interval=\(Int(engine.interval / 60))m")
        onTick()
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
            guard let self = self, let button = self.statusItem?.button else { return }
            let windowFrame = button.window?.frame ?? .zero
            let screen = NSScreen.main?.frame ?? .zero
            self.log("status item visible=\(self.statusItem.isVisible) buttonFrame=\(NSStringFromRect(button.frame)) windowFrame=\(NSStringFromRect(windowFrame)) screen=\(NSStringFromRect(screen))")
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        log("terminating")
    }

    private func acquireSingleInstance() -> Bool {
        let me = ProcessInfo.processInfo.processIdentifier
        let bundleID = Bundle.main.bundleIdentifier ?? "com.ranye.standup-reminder"
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .filter { $0.processIdentifier != me }
        if !others.isEmpty {
            log("another instance is already running; exiting pid=\(me)")
            NSApp.terminate(nil)
            return false
        }
        return true
    }

    // MARK: - Status item

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.autosaveName = "com.ranye.standup-reminder.status-item"
        item.isVisible = true
        if let button = item.button {
            button.imagePosition = .imageLeading
            button.image = templateSymbol("figure.stand")
            button.title = ""
            button.toolTip = "久坐提醒"
        }
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        statusItem = item
        updateStatusItem()
    }

    private func templateSymbol(_ name: String) -> NSImage? {
        let image = NSImage(systemSymbolName: name, accessibilityDescription: "久坐提醒")
        image?.isTemplate = true
        return image
    }

    private func updateStatusItem() {
        guard let button = statusItem?.button else { return }

        let mode: String
        if engine.paused {
            mode = "paused"
            button.title = ""
            button.image = templateSymbol("pause.circle")
        } else if lastLocked || lastIdle >= engine.resetThreshold {
            mode = "idle"
            button.title = ""
            button.image = templateSymbol("moon.zzz")
        } else if lastIdle >= engine.activeThreshold {
            mode = "away-short"
            button.title = ""
            button.image = templateSymbol("pause.circle")
        } else {
            mode = "active"
            button.title = ""
            button.image = templateSymbol("figure.stand")
        }

        let left = Int(ceil(engine.remaining))
        let leftText = String(format: "%d:%02d", left / 60, left % 60)
        button.toolTip = engine.paused
            ? "久坐提醒：已暂停（剩余 \(leftText)）"
            : "久坐提醒：距离下次提醒 \(leftText)"

        if mode != lastMode {
            lastMode = mode
            log("mode=\(mode) active=\(Int(engine.activeSeconds))s idle=\(String(format: "%.1f", lastIdle))s")
        }
    }

    // MARK: - Timer and system state

    @objc private func onTick() {
        let now = Date()
        let delta = now.timeIntervalSince(lastTick)
        lastTick = now

        lastIdle = systemIdleSeconds()
        lastLocked = screenIsLocked()
        let shouldNotify = engine.tick(delta: delta, idle: lastIdle, locked: lastLocked)
        if shouldNotify {
            sendBreakReminder()
        }
        updateStatusItem()
    }

    /// Seconds since the most recent user input, across keyboard, mouse,
    /// trackpad, and tablet. We only read this number, never the input itself.
    private func systemIdleSeconds() -> TimeInterval {
        guard let anyInput = CGEventType(rawValue: UInt32.max) else { return 0 }
        return CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput)
    }

    private func screenIsLocked() -> Bool {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        if let value = session["CGSSessionScreenIsLocked"] as? Bool { return value }
        if let number = session["CGSSessionScreenIsLocked"] as? NSNumber { return number.boolValue }
        return false
    }

    // MARK: - Notifications

    private func setupNotifications() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        // Clear banners left from an earlier run so a fresh launch starts clean.
        center.removeAllDeliveredNotifications()

        let snooze = UNNotificationAction(identifier: snoozeActionID,
                                          title: "稍后 10 分钟",
                                          options: [])
        let category = UNNotificationCategory(identifier: notificationCategoryID,
                                               actions: [snooze],
                                               intentIdentifiers: [],
                                               options: [])
        center.setNotificationCategories([category])

        center.getNotificationSettings { [weak self] settings in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.log("notification authorization status=\(settings.authorizationStatus.rawValue)")
                if settings.authorizationStatus == .notDetermined {
                    self.requestNotificationAuthorization()
                } else if settings.authorizationStatus == .authorized
                            || settings.authorizationStatus == .provisional {
                    self.log("notification permission available")
                } else {
                    self.log("notification permission unavailable (denied)")
                }
            }
        }
    }

    private func requestNotificationAuthorization() {
        guard !didRequestAuth else { return }
        didRequestAuth = true
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) {
            [weak self] granted, error in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.log("requestAuthorization granted=\(granted) error=\(String(describing: error))")
                if granted {
                    self.sendWelcomeNotification()
                }
                self.updateStatusItem()
            }
        }
    }

    private func sendWelcomeNotification() {
        let content = UNMutableNotificationContent()
        content.title = "久坐提醒已启动"
        content.body = "活跃使用 60 分钟会提醒一次；离开 5 分钟则重新计时。菜单栏可随时暂停或延后。"
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 1.5, repeats: false)
        let request = UNNotificationRequest(identifier: "welcome-\(UUID().uuidString)",
                                            content: content, trigger: trigger)
        UNUserNotificationCenter.current().add(request) { [weak self] error in
            self?.log("welcome notification added error=\(String(describing: error))")
        }
    }

    private func sendBreakReminder() {
        let content = UNMutableNotificationContent()
        content.title = "该起身活动一下了"
        content.body = "你已经活跃使用电脑 \(Int(engine.interval / 60)) 分钟了。站起来走走、看看远处，活动两三分钟再回来。"
        content.sound = .default
        content.categoryIdentifier = notificationCategoryID
        let request = UNNotificationRequest(identifier: "break-\(UUID().uuidString)",
                                            content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { [weak self] error in
            self?.log("break notification added error=\(String(describing: error))")
        }
        log("BREAK REMINDER fired")
        logDeliveredNotifications(after: 2.0)
    }

    @objc private func testNotification() {
        let content = UNMutableNotificationContent()
        content.title = "久坐提醒 · 测试"
        content.body = "通知正常。到点后我会这样提醒你。"
        content.sound = .default
        content.categoryIdentifier = notificationCategoryID
        let request = UNNotificationRequest(identifier: "test-\(UUID().uuidString)",
                                            content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { [weak self] error in
            self?.log("test notification added error=\(String(describing: error))")
        }
        logDeliveredNotifications(after: 2.0)
    }

    private func logDeliveredNotifications(after delay: TimeInterval) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            UNUserNotificationCenter.current().getDeliveredNotifications { notes in
                let ids = notes.map { $0.request.identifier }.joined(separator: ",")
                DispatchQueue.main.async {
                    self?.log("delivered notifications count=\(notes.count) ids=\(ids)")
                }
            }
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler completionHandler:
                                    @escaping (UNNotificationPresentationOptions) -> Void) {
        log("willPresent notification id=\(notification.request.identifier)")
        completionHandler([.banner, .sound])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        if response.actionIdentifier == snoozeActionID {
            DispatchQueue.main.async { [weak self] in
                self?.engine.snooze(minutes: 10)
                self?.lastTick = Date()
                self?.log("snooze 10m from notification")
                self?.updateStatusItem()
            }
        }
        completionHandler()
    }

    // MARK: - Menu

    func menuWillOpen(_ menu: NSMenu) {
        menu.removeAllItems()

        let heading = NSMenuItem(title: "久坐提醒", action: nil, keyEquivalent: "")
        heading.isEnabled = false
        menu.addItem(heading)

        let activeMinutes = Int(engine.activeSeconds) / 60
        let left = max(0, Int(ceil(engine.remaining)))
        let leftText = String(format: "%d:%02d", left / 60, left % 60)
        let currentMinutes = Int(engine.interval / 60)

        var detail: String
        if engine.paused {
            detail = "已暂停计时"
        } else if lastLocked || lastIdle >= engine.resetThreshold {
            detail = "待机中：离开 5 分钟后重新开始计 1 小时"
        } else if lastIdle >= engine.activeThreshold {
            detail = "未检测到键鼠输入，累计计时暂时暂停"
        } else {
            detail = "已活跃使用 \(activeMinutes) 分钟 · 距下次提醒 \(leftText)"
        }
        let detailItem = NSMenuItem(title: detail, action: nil, keyEquivalent: "")
        detailItem.isEnabled = false
        menu.addItem(detailItem)

        let ruleItem = NSMenuItem(title: "每 \(currentMinutes) 分钟提醒一次 · 离开 5 分钟重置",
                                   action: nil, keyEquivalent: "")
        ruleItem.isEnabled = false
        menu.addItem(ruleItem)

        menu.addItem(.separator())

        let pauseItem = NSMenuItem(title: engine.paused ? "继续计时" : "暂停计时",
                                    action: #selector(togglePause), keyEquivalent: "")
        pauseItem.target = self
        menu.addItem(pauseItem)

        let resetItem = NSMenuItem(title: "重新开始计时", action: #selector(resetTimer),
                                    keyEquivalent: "")
        resetItem.target = self
        menu.addItem(resetItem)

        let snoozeItem = NSMenuItem(title: "稍后 10 分钟提醒", action: #selector(snoozeFromMenu),
                                     keyEquivalent: "")
        snoozeItem.target = self
        menu.addItem(snoozeItem)

        menu.addItem(.separator())

        let intervals = [30, 45, 60, 90]
        let intervalMenu = NSMenu()
        for minutes in intervals {
            let item = NSMenuItem(title: "每 \(minutes) 分钟",
                                   action: #selector(changeInterval(_:)), keyEquivalent: "")
            item.target = self
            item.tag = minutes
            item.state = minutes == currentMinutes ? .on : .off
            intervalMenu.addItem(item)
        }
        let intervalItem = NSMenuItem(title: "提醒间隔", action: nil, keyEquivalent: "")
        intervalItem.submenu = intervalMenu
        menu.addItem(intervalItem)

        let testItem = NSMenuItem(title: "测试提醒", action: #selector(testNotification),
                                   keyEquivalent: "")
        testItem.target = self
        menu.addItem(testItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "退出久坐提醒", action: #selector(quitApp),
                                   keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
    }

    @objc private func togglePause() {
        if engine.paused {
            engine.resume()
            log("resumed by menu")
        } else {
            engine.pause()
            log("paused by menu")
        }
        lastTick = Date()
        updateStatusItem()
    }

    @objc private func resetTimer() {
        engine.reset()
        lastTick = Date()
        log("manual reset by menu")
        updateStatusItem()
    }

    @objc private func snoozeFromMenu() {
        engine.snooze(minutes: 10)
        lastTick = Date()
        log("snoozed 10m from menu")
        updateStatusItem()
    }

    @objc private func changeInterval(_ sender: NSMenuItem) {
        let minutes = max(1, sender.tag)
        engine.setInterval(TimeInterval(minutes * 60))
        UserDefaults.standard.set(minutes, forKey: intervalDefaultsKey)
        log("interval changed to \(minutes)m by menu")
        lastTick = Date()
        updateStatusItem()
    }

    @objc private func quitApp() {
        log("quit requested by menu")
        NSApp.terminate(nil)
    }

    // MARK: - Logging

    private func log(_ message: String) {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let line = "\(formatter.string(from: Date())) \(message)\n"
        guard let data = line.data(using: .utf8) else { return }
        let fm = FileManager.default
        if !fm.fileExists(atPath: logURL.path) {
            fm.createFile(atPath: logURL.path, contents: data)
        } else if let handle = try? FileHandle(forWritingTo: logURL) {
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
            try? handle.close()
        }
    }
}
