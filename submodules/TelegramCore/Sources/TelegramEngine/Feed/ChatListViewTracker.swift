import Foundation

/// The chat list's `list_view` events: a channel row with an unread post, whole on screen while the list stands still
/// for at least 2 s, is reported once per (channel, post) per app session, with the standstill as its duration and the
/// standstill's start as its time, and per account (reads.md §6). Never a read.
public final class ChatListViewTracker {
    public static let minimumStandstill: Double = 2.0
    private static var reported = Set<Reported>()
    private struct Reported: Hashable {
        let accountId: Int64
        let messageId: EngineMessage.Id
    }

    private let accountId: Int64
    private let report: (_ messageId: EngineMessage.Id, _ durationMs: Int32, _ eventTime: Int32) -> Void
    private var standstill: (rows: Set<EngineMessage.Id>, start: Double, eventTime: Int32)?

    /// `accountId`: the account's `AccountRecordId.int64`.
    public init(accountId: Int64, report: @escaping (_ messageId: EngineMessage.Id, _ durationMs: Int32, _ eventTime: Int32) -> Void) {
        self.accountId = accountId
        self.report = report
    }

    /// `rows`: the previewed posts of such rows while the list stands still on screen; nil while it moves or is off
    /// screen. Another set ends the standstill and starts the next. `now` is a monotonic clock in seconds.
    public func update(rows: Set<EngineMessage.Id>?, now: Double) {
        assert(Thread.isMainThread)
        if let standstill = self.standstill, standstill.rows == rows {
            return
        }
        if let standstill = self.standstill, now - standstill.start >= ChatListViewTracker.minimumStandstill {
            for messageId in standstill.rows where ChatListViewTracker.reported.insert(Reported(accountId: self.accountId, messageId: messageId)).inserted {
                self.report(messageId, Int32(clamping: Int64((now - standstill.start) * 1000.0)), standstill.eventTime)
            }
        }
        self.standstill = rows.flatMap { $0.isEmpty ? nil : ($0, now, Int32(Date().timeIntervalSince1970)) }
    }
}
