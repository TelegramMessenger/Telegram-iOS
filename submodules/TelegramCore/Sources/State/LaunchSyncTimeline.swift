import Foundation

/// A step toward a current chat list at launch, logged at its first occurrence only (`LaunchSyncTimelineRecord.mark`).
enum LaunchSyncMilestone: String, CaseIterable {
    /// The account's Postbox is open.
    case postboxOpened
    /// The account's network exists (its main session is paused until the account keeps its connection).
    case networkCreated
    /// The app handed the primary account's context to the chat list (a cold start with several accounts).
    case primaryReady
    /// The app published its accounts (`activeAccountContexts`), every one ready.
    case accountsPublished
    /// The wakeup manager first asked the account to keep its connection (`shouldBeServiceTaskMaster` `.always`).
    case masterAlways
    /// The account's Postbox first became the master client.
    case masterClient
    /// The main session was resumed ("Resume network connection").
    case connectionResumed
    /// The main session first reported a connection.
    case connected
    /// The chat list's title first showed the account online (`Account.networkState` `.online`).
    case titleCleared
    /// `isUpdating` first went false.
    case idle
}

/// What started a catch-up chain on the core path: the latest input that queues a poll before the chain's first read
/// (`syncCoreChainCause`), `restart` when none did.
enum LaunchSyncChainCause: String {
    case launch
    case sessionReset
    case pushGap
    case restart
}

/// One `updates.getDifference` of the main app: when it was started, and when its first answer or error came.
struct LaunchSyncPoll: Equatable {
    var queued: Double
    var answered: Double?
}

/// The launch sync timeline's state and the `[LaunchSync]` lines it makes (the formats are the launch-sync-time plan's
/// and `tools/launch_sync_timeline.py` parses them). Times are seconds since 1970; a line carries the milliseconds since
/// the process started (`+<ms>`) and the process start (`p=`, milliseconds since 1970), so the lines of one launch are
/// found again across log files.
struct LaunchSyncTimelineRecord {
    /// The latest entries each list keeps: the record lives as long as the process, a catch-up adding a few.
    static let keptEntries = 32

    let label: String
    let processStart: Double

    private(set) var marks: [LaunchSyncMilestone: Double] = [:]
    private(set) var polls: [LaunchSyncPoll] = []
    private(set) var networkStates: [String] = []
    private(set) var chatListUpdating: [Bool] = []
    private(set) var chainStarts: [LaunchSyncChainCause] = []

    private var path: String?
    private var countsRequests = false
    private var requestsBeforeTitle = 0
    private var methodsBeforeTitle: [String: Int] = [:]
    private var pollsBeforeTitle = 0
    /// Polls numbered so far (the lines number every one; `polls` keeps the latest).
    private var pollCount = 0

    init(label: String, processStart: Double) {
        self.label = label
        self.processStart = processStart
    }

    var processStartMilliseconds: Int {
        return Int((self.processStart * 1000.0 + 0.5).rounded(.down))
    }

    private var titleCleared: Bool {
        return self.marks[.titleCleared] != nil
    }

    private func milliseconds(_ time: Double) -> Int {
        return Int(((time - self.processStart) * 1000.0 + 0.5).rounded(.down))
    }

    private func line(_ text: String, at time: Double) -> String {
        return "\(self.label) \(text) +\(self.milliseconds(time)) p=\(self.processStartMilliseconds)"
    }

    /// The milestone's line the first time it is marked, nil after.
    mutating func mark(_ milestone: LaunchSyncMilestone, at time: Double) -> String? {
        if self.marks[milestone] != nil {
            return nil
        }
        self.marks[milestone] = time
        return self.line(milestone.rawValue, at: time)
    }

    /// A poll started: its line, numbered from 1.
    mutating func notePollQueued(at time: Double) -> String {
        LaunchSyncTimelineRecord.append(LaunchSyncPoll(queued: time, answered: nil), to: &self.polls)
        self.pollCount += 1
        if !self.titleCleared {
            self.pollsBeforeTitle += 1
        }
        return self.line("poll \(self.pollCount) queued", at: time)
    }

    /// Appends `value`, keeping the latest `keptEntries`.
    private static func append<T>(_ value: T, to list: inout [T]) {
        list.append(value)
        if list.count > LaunchSyncTimelineRecord.keptEntries {
            list.removeFirst(list.count - LaunchSyncTimelineRecord.keptEntries)
        }
    }

    /// The latest poll's first answer or error: its line, nil when it already has one.
    mutating func notePollAnswered(at time: Double) -> String? {
        guard let last = self.polls.last, last.answered == nil else {
            return nil
        }
        self.polls[self.polls.count - 1].answered = time
        return self.line("poll \(self.pollCount) answered", at: time)
    }

    /// The title's state (`Account.networkState`'s case): its line when it changed, nil when it did not.
    mutating func noteNetworkState(_ state: String, at time: Double) -> String? {
        if self.networkStates.last == state {
            return nil
        }
        LaunchSyncTimelineRecord.append(state, to: &self.networkStates)
        return self.line("state \(state)", at: time)
    }

    /// `isUpdatingChatList`: its line when it changed, nil when it did not.
    mutating func noteChatListUpdating(_ on: Bool, at time: Double) -> String? {
        if self.chatListUpdating.last == on {
            return nil
        }
        LaunchSyncTimelineRecord.append(on, to: &self.chatListUpdating)
        return self.line("chatListUpdating \(on ? "on" : "off")", at: time)
    }

    mutating func noteChainStart(_ cause: LaunchSyncChainCause, at time: Double) -> String {
        LaunchSyncTimelineRecord.append(cause, to: &self.chainStarts)
        return self.line("chainStart \(cause.rawValue)", at: time)
    }

    mutating func setPath(_ path: String) {
        self.path = path
    }

    /// Requests are counted from here on, until the title clears (`LaunchRequestCountingNetworkEngine`).
    mutating func startCountingRequests() {
        self.countsRequests = true
    }

    mutating func noteRequest(method: String) {
        if !self.countsRequests || self.titleCleared {
            return
        }
        self.requestsBeforeTitle += 1
        self.methodsBeforeTitle[method, default: 0] += 1
    }

    /// What happened before the title cleared, with every milestone marked so far (lines logged before the app applies
    /// its logging settings are lost; the summary comes later).
    func summaryLine() -> String {
        let requests = self.countsRequests ? "\(self.requestsBeforeTitle)" : "-"
        let methods: String
        if self.countsRequests {
            methods = self.methodsBeforeTitle.sorted(by: { lhs, rhs in
                if lhs.value != rhs.value {
                    return lhs.value > rhs.value
                }
                return lhs.key < rhs.key
            }).map { "\($0.key):\($0.value)" }.joined(separator: ",")
        } else {
            methods = ""
        }
        let marks = LaunchSyncMilestone.allCases.compactMap { milestone -> String? in
            return self.marks[milestone].map { "\(milestone.rawValue):+\(self.milliseconds($0))" }
        }.joined(separator: ",")
        return "\(self.label) summary path=\(self.path ?? "-") polls=\(self.pollsBeforeTitle) requestsBeforeTitle=\(requests) methods=\(methods) marks=\(marks) p=\(self.processStartMilliseconds)"
    }
}

/// The app's steps the launch timeline marks (`launchSyncMark`).
public enum LaunchSyncAppMilestone {
    /// The primary account's context handed to the chat list before the other accounts are ready.
    case primaryReady
    /// Every account published.
    case accountsPublished
}

/// Marks an app step in the account's launch timeline (the main app's only; nothing elsewhere).
public func launchSyncMark(accountId: AccountRecordId, _ milestone: LaunchSyncAppMilestone) {
    guard LaunchSyncTimeline.applies(supplementary: false) else {
        return
    }
    let timeline = LaunchSyncTimeline.forAccount(id: accountId.int64)
    switch milestone {
    case .primaryReady:
        timeline.mark(.primaryReady)
    case .accountsPublished:
        timeline.mark(.accountsPublished)
    }
}

/// This process's start as the kernel recorded it, in seconds since 1970.
func launchSyncProcessStartTime() -> Double? {
    var info = kinfo_proc()
    var size = MemoryLayout<kinfo_proc>.stride
    var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
    let result = mib.withUnsafeMutableBufferPointer { mib -> Int32 in
        return sysctl(mib.baseAddress, 4, &info, &size, nil, 0)
    }
    if result != 0 || size == 0 {
        return nil
    }
    let start = info.kp_proc.p_starttime
    return Double(start.tv_sec) + Double(start.tv_usec) / 1_000_000.0
}

/// An account's launch timeline (`LaunchSyncTimelineRecord`), fed from any thread, logging each line it makes as
/// `[LaunchSync]`. The first `online` title marks `titleCleared`, after which the summary is logged.
final class LaunchSyncTimeline {
    private static let registryLock = NSLock()
    private static var registry: [Int64: LaunchSyncTimeline] = [:]

    /// The main app's timeline of an account, one per process: `accountWithId` marks its Postbox open on it before the
    /// account's network, which keeps it, exists.
    static func forAccount(id: Int64) -> LaunchSyncTimeline {
        LaunchSyncTimeline.registryLock.lock()
        defer {
            LaunchSyncTimeline.registryLock.unlock()
        }
        if let timeline = LaunchSyncTimeline.registry[id] {
            return timeline
        }
        let timeline = LaunchSyncTimeline(label: "\(id)")
        LaunchSyncTimeline.registry[id] = timeline
        return timeline
    }

    /// Only the main app's account networks keep a timeline: not a supplementary one, not an extension's.
    static func applies(supplementary: Bool) -> Bool {
        return !supplementary && !Bundle.main.bundlePath.hasSuffix(".appex")
    }

    private let lock = NSLock()
    private var current: LaunchSyncTimelineRecord

    init(label: String) {
        self.current = LaunchSyncTimelineRecord(label: label, processStart: launchSyncProcessStartTime() ?? Date().timeIntervalSince1970)
    }

    var record: LaunchSyncTimelineRecord {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        return self.current
    }

    private func update(_ f: (inout LaunchSyncTimelineRecord, Double) -> [String]) {
        let time = Date().timeIntervalSince1970
        self.lock.lock()
        let lines = f(&self.current, time)
        self.lock.unlock()
        for line in lines {
            Logger.shared.log("LaunchSync", line)
        }
    }

    private static func marking(_ record: inout LaunchSyncTimelineRecord, _ milestone: LaunchSyncMilestone, at time: Double) -> [String] {
        guard let line = record.mark(milestone, at: time) else {
            return []
        }
        if milestone == .titleCleared {
            return [line, record.summaryLine()]
        }
        return [line]
    }

    func mark(_ milestone: LaunchSyncMilestone) {
        self.update { record, time in
            return LaunchSyncTimeline.marking(&record, milestone, at: time)
        }
    }

    func notePollQueued() {
        self.update { record, time in
            return [record.notePollQueued(at: time)]
        }
    }

    func notePollAnswered() {
        self.update { record, time in
            return record.notePollAnswered(at: time).map { [$0] } ?? []
        }
    }

    func noteNetworkState(_ state: String) {
        self.update { record, time in
            var lines: [String] = []
            if let line = record.noteNetworkState(state, at: time) {
                lines.append(line)
            }
            if state == "online" {
                lines.append(contentsOf: LaunchSyncTimeline.marking(&record, .titleCleared, at: time))
            }
            return lines
        }
    }

    func noteChatListUpdating(_ on: Bool) {
        self.update { record, time in
            return record.noteChatListUpdating(on, at: time).map { [$0] } ?? []
        }
    }

    func noteChainStart(_ cause: LaunchSyncChainCause) {
        self.update { record, time in
            return [record.noteChainStart(cause, at: time)]
        }
    }

    func setPath(_ path: String) {
        self.update { record, _ in
            record.setPath(path)
            return []
        }
    }

    func startCountingRequests() {
        self.update { record, _ in
            record.startCountingRequests()
            return []
        }
    }

    func noteRequest(method: String) {
        self.update { record, _ in
            record.noteRequest(method: method)
            return []
        }
    }
}
