import Foundation

/// The runtime extension's one memory budget and its deaths, for every widget it runs (M6; the design's "Limits inside
/// the extension" and "When the extension dies"). A state machine without I/O, under a lock: the transports, on their
/// widgets' queues, tell it what they saw and ask it what to do, and it never waits on anything. Times are seconds on one
/// clock (the core's media time).
final class MessageWidgetExtensionSupervisor {
    static let shared = MessageWidgetExtensionSupervisor()

    /// The footprint the app keeps the extension under (the process is ended at about 35 MB).
    static let budgetBytes: UInt64 = 28 << 20
    /// What a boot is taken to add until its widget's first report: a widget at its share's canvas holds about 7.5 MB and
    /// passes through about 12.5 MB while its first publish crosses XPC (measured in the extension).
    static let bootReserveBytes: UInt64 = 8 << 20
    /// The most a footprint the extension reports is taken to be (a forged one cannot overflow the budget's sums).
    static let maximumFootprint: UInt64 = 1 << 40
    /// Deaths while the app is active, this many within this window, stop every widget for the session.
    static let deathWindowSeconds: Double = 60.0
    static let deathsToStop = 3

    enum DeathVerdict: Equatable {
        /// Open again in the new process now, and replay the boot.
        case reboot
        /// A suspect behind another: it reboots when `settled` names it.
        case wait
        /// A suspect a second time: stopped for the session ("The widget stopped the widget runtime").
        case stop
        /// Every widget stops for the session (the pill), and nothing launches the extension again: three deaths in 60 s
        /// of activity, or an extension that ignored `.exit`.
        case stopAll
        /// The app is not active: nothing boots and no one is blamed until it is.
        case later
    }

    private struct Widget {
        var visible: Bool
        /// When it was last on screen (now, while it is).
        var seen: Double
        /// Admitted, and its reserve counts until its first report.
        var reserved = false
        /// Its extension widget runs (admitted or reporting, not closed, not dead): only such a widget can be evicted.
        var running = false
    }

    private let lock = NSLock()
    /// Whether the app is active (tests set their own).
    var activity: () -> Bool = { MessageWidgetApplicationState.isActiveOnAnyThread }
    /// The footprint the extension last reported.
    private var footprint: UInt64 = 0
    private var widgets: [UInt64: Widget] = [:]
    /// Widgets stopped for room: their extension widget closed, their tiles kept, booted again once on screen.
    private var evicted = Set<UInt64>()
    /// The eviction asked for and not yet closed: one at a time, so that a run of replies past the budget (each measured
    /// before the eviction freed anything) does not stop a row of widgets.
    private var pendingEviction: UInt64?
    /// Boots waiting for room, in order.
    private var held: [UInt64] = []

    /// The processes seen dead (by pid): each death is counted, and wakes the others, once.
    private var deadPids = Set<Int32>()
    /// When the deaths counted happened (while the app was active).
    private var deaths: [Double] = []
    /// Widgets that were a suspect at a death, for the session.
    private var suspected = Set<UInt64>()
    /// The suspect rebooting now, alone, until its first snapshot after the boot (`settled`): a later death meanwhile is
    /// its alone. `probationSince` is the death that made it a suspect, whose other suspects wait their turns.
    private var probation: UInt64?
    private var probationSince: Int32?
    /// Suspects waiting for their turn, in order.
    private var waiting: [UInt64] = []
    private var stopped = false
    /// When each process last answered, and when the app last became active: a process quiet since may have died while
    /// the app was not.
    private var lastHeard: [Int32: Double] = [:]
    /// Boots held (each hold once) and widgets evicted, so far: the release check reads them.
    private var holdCount = 0
    private var evictionCount = 0

    var statistics: (holds: Int, evictions: Int) {
        return self.locked {
            (self.holdCount, self.evictionCount)
        }
    }
    private var activatedAt: Double?

    var stoppedForSession: Bool {
        return self.locked {
            self.stopped
        }
    }

    private func locked<T>(_ body: () -> T) -> T {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        return body()
    }

    func register(_ widget: UInt64, visible: Bool, now: Double) {
        self.locked {
            self.widgets[widget] = Widget(visible: visible, seen: now)
        }
    }

    /// The widget is gone (destroyed or ended): it holds nothing and waits for nothing; an eviction pending on it is over,
    /// and a suspect's turn it held goes to the next (to wake).
    @discardableResult
    func unregister(_ widget: UInt64) -> [UInt64] {
        return self.locked {
            self.widgets.removeValue(forKey: widget)
            self.evicted.remove(widget)
            self.held.removeAll { $0 == widget }
            self.waiting.removeAll { $0 == widget }
            if self.pendingEviction == widget {
                self.pendingEviction = nil
            }
            if self.probation == widget {
                self.probation = nil
                return self.waiting.first.map { [$0] } ?? []
            }
            return []
        }
    }

    /// Every widget registered (to wake when the extension is stopped for the session).
    func registered() -> [UInt64] {
        return self.locked {
            self.widgets.keys.sorted()
        }
    }

    func setVisible(_ widget: UInt64, _ visible: Bool, now: Double) {
        self.locked {
            guard var entry = self.widgets[widget] else {
                return
            }
            entry.visible = visible
            entry.seen = now
            self.widgets[widget] = entry
        }
    }

    /// The footprint with the reserves of admitted boots whose widgets have not reported yet.
    private var estimate: UInt64 {
        return self.footprint + UInt64(self.widgets.values.filter(\.reserved).count) * MessageWidgetExtensionSupervisor.bootReserveBytes
    }

    /// The off-screen widget seen longest ago, now the pending eviction; nil when one is pending or none is off screen.
    private func evictOne(sparing spared: UInt64? = nil) -> UInt64? {
        guard self.pendingEviction == nil else {
            return nil
        }
        let candidates = self.widgets.filter { $0.value.running && !$0.value.visible && $0.key != spared && !self.evicted.contains($0.key) && !self.held.contains($0.key) }
        guard let oldest = candidates.min(by: { ($0.value.seen, $0.key) < ($1.value.seen, $1.key) })?.key else {
            return nil
        }
        self.evicted.insert(oldest)
        self.pendingEviction = oldest
        self.evictionCount += 1
        return oldest
    }

    /// Whether `widget`'s boot may go now (its reserve then counts). One that may not is held, and tries again when
    /// `closed` names it; `evict` is an off-screen widget to stop for room meanwhile, never one on screen.
    func admitBoot(_ widget: UInt64) -> (admitted: Bool, evict: UInt64?) {
        return self.locked {
            // With no other widget running in the extension nothing could be evicted or closed to make room: what the
            // footprint holds then is the process's own, and holding the boot would hold it for good.
            let alone = !self.widgets.contains { $0.key != widget && $0.value.running }
            if alone || self.estimate + MessageWidgetExtensionSupervisor.bootReserveBytes <= MessageWidgetExtensionSupervisor.budgetBytes {
                self.held.removeAll { $0 == widget }
                self.evicted.remove(widget)
                if var entry = self.widgets[widget] {
                    entry.reserved = true
                    entry.running = true
                    self.widgets[widget] = entry
                }
                return (true, nil)
            }
            if !self.held.contains(widget) {
                self.held.append(widget)
                self.holdCount += 1
            }
            return (false, self.evictOne(sparing: widget))
        }
    }

    /// The footprint a reply of `widget` carried (its reserve ends); past the budget, the widget to evict.
    func reported(_ widget: UInt64, footprint: UInt64) -> UInt64? {
        return self.locked {
            self.footprint = min(footprint, MessageWidgetExtensionSupervisor.maximumFootprint)
            if var entry = self.widgets[widget] {
                entry.reserved = false
                entry.running = true
                self.widgets[widget] = entry
            }
            guard self.estimate > MessageWidgetExtensionSupervisor.budgetBytes else {
                return nil
            }
            return self.evictOne()
        }
    }

    /// `widget`'s extension widget closed (evicted, or the widget gone), leaving `footprint` when the extension said: the
    /// held boots that may try again, oldest first.
    func closed(_ widget: UInt64, footprint: UInt64?) -> [UInt64] {
        return self.locked {
            if let footprint {
                self.footprint = min(footprint, MessageWidgetExtensionSupervisor.maximumFootprint)
            }
            if self.pendingEviction == widget {
                self.pendingEviction = nil
            }
            if var entry = self.widgets[widget] {
                entry.reserved = false
                entry.running = false
                self.widgets[widget] = entry
            }
            return self.held
        }
    }

    /// The held boots, when the footprint now leaves room for one (a report showed memory fall without a close).
    func heldThatFit() -> [UInt64] {
        return self.locked {
            guard !self.held.isEmpty, self.estimate + MessageWidgetExtensionSupervisor.bootReserveBytes <= MessageWidgetExtensionSupervisor.budgetBytes else {
                return []
            }
            return self.held
        }
    }

    func isEvicted(_ widget: UInt64) -> Bool {
        return self.locked {
            self.evicted.contains(widget)
        }
    }

    // MARK: deaths

    /// `widget` saw the extension process `pid` die: `suspect` when its own request was in flight then (while a suspect is
    /// on probation, a death is that suspect's alone), `active` whether the app was. Its verdict, and, for a death not seen
    /// before, the other widgets to wake: each finds its process gone and reboots at once.
    func died(_ widget: UInt64, pid: Int32, suspect: Bool, now: Double, active: Bool) -> (verdict: DeathVerdict, wake: [UInt64]) {
        return self.locked {
            if self.stopped {
                return (.stopAll, [])
            }
            let new = self.deadPids.insert(pid).inserted
            let others = new ? self.widgets.keys.filter { $0 != widget }.sorted() : []
            self.widgets[widget]?.running = false
            if new {
                // The next process starts empty: the dead one's footprint, reserves and eviction are gone with it.
                self.footprint = 0
                self.pendingEviction = nil
                for key in self.widgets.keys {
                    self.widgets[key]?.reserved = false
                    self.widgets[key]?.running = false
                }
            }
            // A process last heard from before the app became active may have died while it was not (suspended, the
            // system's memory pressure): found only now, it is counted for nothing and blames no one.
            let quiet = self.activatedAt.map { (self.lastHeard[pid] ?? .infinity) < $0 } ?? false
            guard active && !quiet else {
                if active {
                    return (.reboot, others)
                }
                // No blame and no count: the system ends a backgrounded extension for memory, whatever its widgets do.
                return (.later, [])
            }
            if new {
                self.deaths.append(now)
                self.deaths.removeAll { now - $0 > MessageWidgetExtensionSupervisor.deathWindowSeconds }
                if self.deaths.count >= MessageWidgetExtensionSupervisor.deathsToStop {
                    self.stopped = true
                    return (.stopAll, others)
                }
            }
            if let onProbation = self.probation, pid != self.probationSince {
                if onProbation == widget {
                    self.probation = nil
                    self.suspected.insert(widget)
                    return (.stop, others)
                }
                return (.reboot, others)
            }
            guard suspect else {
                return (.reboot, others)
            }
            if !self.suspected.insert(widget).inserted {
                return (.stop, others)
            }
            return (self.takeTurn(widget, since: pid), others)
        }
    }

    /// A widget parked by a death asks again (the app active again, its boot wake, a task).
    func mayReboot(_ widget: UInt64, active: Bool) -> DeathVerdict {
        return self.locked {
            if self.stopped {
                return .stopAll
            }
            guard active else {
                return .later
            }
            // Only a suspect waiting for its turn waits; any other widget reboots at once.
            guard self.waiting.contains(widget) else {
                return .reboot
            }
            return self.takeTurn(widget, since: nil)
        }
    }

    private func takeTurn(_ widget: UInt64, since pid: Int32?) -> DeathVerdict {
        if self.probation == nil || self.probation == widget {
            self.probation = widget
            self.probationSince = pid
            self.waiting.removeAll { $0 == widget }
            return .reboot
        }
        if !self.waiting.contains(widget) {
            self.waiting.append(widget)
        }
        return .wait
    }

    /// `widget` answered its first task after a reboot: a suspect's probation ends, and the next suspect (to wake) may go.
    func settled(_ widget: UInt64) -> [UInt64] {
        return self.locked {
            guard self.probation == widget else {
                return []
            }
            self.probation = nil
            return self.waiting.first.map { [$0] } ?? []
        }
    }

    /// Tests only: a fresh supervisor's state (the harness's tests share the app's).
    func resetForTesting() {
        self.locked {
            self.footprint = 0
            self.widgets.removeAll()
            self.evicted.removeAll()
            self.pendingEviction = nil
            self.held.removeAll()
            self.deadPids.removeAll()
            self.deaths.removeAll()
            self.suspected.removeAll()
            self.probation = nil
            self.probationSince = nil
            self.waiting.removeAll()
            self.stopped = false
            self.lastHeard.removeAll()
            self.activatedAt = nil
        }
    }

    /// A launch of the extension failed (the open of a widget could not reach a process that answers): counted toward
    /// the stop as a death is, so an extension that cannot start ends in the pill, never in a loop of launches.
    func launchFailed(_ widget: UInt64, now: Double, active: Bool) -> DeathVerdict {
        return self.locked {
            if self.stopped {
                return .stopAll
            }
            self.widgets[widget]?.running = false
            guard active else {
                return .later
            }
            self.deaths.append(now)
            self.deaths.removeAll { now - $0 > MessageWidgetExtensionSupervisor.deathWindowSeconds }
            if self.deaths.count >= MessageWidgetExtensionSupervisor.deathsToStop {
                self.stopped = true
                return .stopAll
            }
            return .reboot
        }
    }

    /// The process `pid` answered.
    func heard(pid: Int32, now: Double) {
        self.locked {
            self.lastHeard[pid] = now
        }
    }

    /// The app became active.
    func noteActivated(now: Double) {
        self.locked {
            self.activatedAt = now
        }
    }

    func isDead(_ pid: Int32) -> Bool {
        return self.locked {
            self.deadPids.contains(pid)
        }
    }

    /// The extension ignored `.exit`: nothing launches it again this session; every widget (to wake) shows the pill.
    func extensionUnusable() -> [UInt64] {
        return self.locked {
            self.stopped = true
            return self.widgets.keys.sorted()
        }
    }
}
