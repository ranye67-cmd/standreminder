import Foundation

/// Pure, time-based state for the reminder.
///
/// It deliberately has no access to the screen, keyboard contents, or any UI.
/// The app feeds it two system-provided numbers: seconds since the last input
/// and whether the screen is locked.
struct BreakReminderEngine {
    /// Time between reminders while the computer is actively being used.
    var interval: TimeInterval
    /// Fewer idle seconds than this counts as being at the computer.
    var activeThreshold: TimeInterval
    /// Once the user has been idle (or locked out) this long, the hour resets.
    var resetThreshold: TimeInterval

    private(set) var activeSeconds: TimeInterval = 0
    var paused = false
    private var lockedFor: TimeInterval = 0

    init(interval: TimeInterval = 3600,
         activeThreshold: TimeInterval = 120,
         resetThreshold: TimeInterval = 300) {
        self.interval = interval
        self.activeThreshold = activeThreshold
        self.resetThreshold = resetThreshold
    }

    var remaining: TimeInterval {
        max(0, interval - activeSeconds)
    }

    mutating func setInterval(_ newInterval: TimeInterval) {
        interval = max(60, newInterval)
        if activeSeconds > interval {
            activeSeconds = interval
        }
    }

    mutating func pause() { paused = true }
    mutating func resume() { paused = false }
    mutating func reset() {
        activeSeconds = 0
        lockedFor = 0
    }

    /// Give the user ten more minutes without dismissing the whole app.
    mutating func snooze(minutes: TimeInterval = 10) {
        activeSeconds = max(0, interval - minutes * 60)
        paused = false
        lockedFor = 0
    }

    /// Advance the state by one tick.
    ///
    /// - Returns: true when a reminder should be shown on this tick.
    mutating func tick(delta: TimeInterval, idle: TimeInterval, locked: Bool) -> Bool {
        guard !paused else { return false }
        let dt = max(0, delta)

        // A long gap means the Mac slept or the run loop stalled. Do not credit
        // that gap as active time. A gap of at least five minutes counts as a
        // real break and starts a fresh hour.
        if dt > 30 {
            if dt >= resetThreshold {
                activeSeconds = 0
            }
            return false
        }

        if locked {
            lockedFor += dt
            if lockedFor >= resetThreshold {
                activeSeconds = 0
            }
            return false
        }
        lockedFor = 0

        // Five minutes without input counts as getting up from the desk.
        if idle >= resetThreshold {
            activeSeconds = 0
            return false
        }

        // Looking away or reading for a couple of minutes pauses accumulation
        // but does not throw away the time already earned.
        if idle < activeThreshold {
            activeSeconds += dt
            if activeSeconds >= interval {
                activeSeconds = 0
                return true
            }
        }
        return false
    }
}

enum SelfTest {
    static func run() {
        var checks = 0
        func check(_ condition: @autoclosure () -> Bool, _ message: String) {
            checks += 1
            if !condition() {
                fputs("FAIL: \(message)\n", stderr)
                exit(1)
            }
        }

        // 60 minutes of active use produces one reminder, then resets.
        var e = BreakReminderEngine()
        var reminders = 0
        for _ in 0..<3600 {
            reminders += e.tick(delta: 1, idle: 0, locked: false) ? 1 : 0
        }
        check(reminders == 1, "one reminder after 60 minutes")
        check(e.activeSeconds == 0, "counter resets after reminder")
        check(!e.tick(delta: 1, idle: 0, locked: false), "no immediate repeat")

        // A short pause does not erase accumulated time; being idle for five
        // minutes does.
        e = BreakReminderEngine()
        for _ in 0..<100 { _ = e.tick(delta: 1, idle: 0, locked: false) }
        let beforeIdle = e.activeSeconds
        for _ in 0..<240 { _ = e.tick(delta: 1, idle: 180, locked: false) }
        check(e.activeSeconds == beforeIdle, "short idle pauses instead of resetting")
        check(!e.tick(delta: 1, idle: 300, locked: false), "no reminder at reset")
        check(e.activeSeconds == 0, "five minutes idle resets")

        // Locked-screen time uses the same five-minute reset.
        e = BreakReminderEngine()
        for _ in 0..<100 { _ = e.tick(delta: 1, idle: 0, locked: false) }
        for _ in 0..<299 { _ = e.tick(delta: 1, idle: 999, locked: true) }
        check(e.activeSeconds == 100, "locked under five minutes keeps accumulation")
        _ = e.tick(delta: 1, idle: 999, locked: true)
        check(e.activeSeconds == 0, "locked five minutes resets")

        // Paused state does not count.
        e = BreakReminderEngine()
        e.pause()
        for _ in 0..<4000 { _ = e.tick(delta: 1, idle: 0, locked: false) }
        check(e.activeSeconds == 0, "paused does not accumulate")
        e.resume()
        for _ in 0..<3599 { _ = e.tick(delta: 1, idle: 0, locked: false) }
        check(e.activeSeconds == 3599, "resumed counting")
        check(e.tick(delta: 1, idle: 0, locked: false), "fires after full hour")

        // Snoozing sets the next reminder to ten minutes later.
        e = BreakReminderEngine()
        e.snooze(minutes: 10)
        check(abs(e.remaining - 600) < 0.01, "snooze leaves ten minutes")
        for _ in 0..<599 { _ = e.tick(delta: 1, idle: 0, locked: false) }
        check(e.remaining > 0, "no reminder before snooze expires")
        check(e.tick(delta: 1, idle: 0, locked: false), "reminder after snooze expires")

        // A multi-minute gap is not credited as active time; a long one resets.
        e = BreakReminderEngine()
        for _ in 0..<100 { _ = e.tick(delta: 1, idle: 0, locked: false) }
        _ = e.tick(delta: 60, idle: 0, locked: false)
        check(e.activeSeconds == 100, "gap is not credited")
        _ = e.tick(delta: 300, idle: 0, locked: false)
        check(e.activeSeconds == 0, "long gap resets")

        // Interval changes persist into the next cycle.
        e = BreakReminderEngine()
        e.setInterval(30 * 60)
        for _ in 0..<1799 { _ = e.tick(delta: 1, idle: 0, locked: false) }
        check(e.remaining == 1, "custom interval takes effect")
        check(e.tick(delta: 1, idle: 0, locked: false), "custom interval reminder")

        print("All \(checks) self-tests passed.")
    }
}
