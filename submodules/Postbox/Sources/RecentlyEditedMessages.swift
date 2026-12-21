import Foundation

/// The edits the update replay received in the last few minutes. In memory only: never persisted, empty at every
/// launch, one per Postbox and so per process (the app's and an extension's are separate).
///
/// A fetch that was asked before an edit and answered after it brings the message with its old content: the server's
/// answer predates the edit. Storing it would undo the edit, which the replay applied to the stored message or, with
/// none stored, had nothing to apply to. TelegramCore's fetches therefore store the recorded edit in place of an answer
/// message edited since their request went out (`Transaction.recentMessageEdit`; the edit counterpart of
/// RecentlyDeletedMessages, owner decision 2026-10-25).
///
/// It keeps each message's latest edit, as the edit carried it. An entry expires `lifetime` seconds after it was
/// recorded, by default the deletion record's: a fetch stores no answer older than that (TelegramCore's
/// `FetchedAnswerAge`), so it finds every edit its answer can predate. Past `capacity` messages the oldest are
/// dropped: for a dropped entry a fetch stores its answer, as before this record existed. Only the Postbox queue
/// touches it (inside transactions), so it takes no lock.
final class RecentlyEditedMessages {
    static let defaultCapacity: Int = 1000

    let lifetime: Double
    let capacity: Int

    private let edits: RecentRecord<MessageId, StoreMessage>
    /// The parts of a message an update other than an edit changed, each with its own record, keyed by the message and
    /// a part number its recorder chooses (TelegramCore's: a reaction update's reactions, a poll update's results), the
    /// value as the recorder keeps it. The message need not be stored: a fetch that went out before the update stores
    /// its answer with that part in place of its own (TelegramCore's `fetchedMessagesWithRecentEdits`), the rest as it
    /// came, since a whole stored copy could predate the answer in what the update did not touch.
    private let parts: RecentRecord<PartKey, Any>

    struct PartKey: Hashable {
        let id: MessageId
        let part: Int32
    }

    /// `now` is a monotonic clock in seconds, the system uptime by default, so a change of the wall clock neither
    /// keeps an entry alive nor drops one early.
    init(lifetime: Double = RecentlyDeletedMessages.defaultLifetime, capacity: Int = RecentlyEditedMessages.defaultCapacity, now: @escaping () -> Double = { ProcessInfo.processInfo.systemUptime }) {
        self.lifetime = lifetime
        self.capacity = max(1, capacity)
        self.edits = RecentRecord(lifetime: lifetime, capacity: self.capacity, now: now)
        self.parts = RecentRecord(lifetime: lifetime, capacity: self.capacity, now: now)
    }

    /// Records `message`, an edited message as its edit carried it, replacing an earlier edit of it. A message without
    /// an id (`.Partial`) is not recorded. The edit carries the whole message as the server had it, so it supersedes
    /// the parts recorded for it before.
    func add(_ message: StoreMessage) {
        guard case let .Id(id) = message.id else {
            return
        }
        self.edits.add(id, message)
        self.parts.removeAll(where: { $0.id == id })
    }

    /// The latest edit of `id`, when it was recorded at or after `since` (on this record's clock) and less than
    /// `lifetime` seconds ago. An edit recorded before a fetch went out is in the fetch's answer.
    func edit(of id: MessageId, since: Double) -> StoreMessage? {
        return self.edits.value(of: id, since: since)
    }

    /// Records `value` as part `part` of message `id` after an update that changed that part alone, replacing an
    /// earlier record of the part.
    func addPart(_ value: Any, part: Int32, of id: MessageId) {
        self.parts.add(PartKey(id: id, part: part), value)
    }

    /// Part `part` of `id` recorded at or after `since`, as `edit(of:since:)`.
    func part(_ part: Int32, of id: MessageId, since: Double) -> Any? {
        return self.parts.value(of: PartKey(id: id, part: part), since: since)
    }
}

/// One record of `RecentlyEditedMessages`: the latest value per key, each expiring `lifetime` seconds after it was
/// recorded, the oldest dropped past `capacity` keys.
final class RecentRecord<Key: Hashable, Value> {
    private struct Entry {
        let value: Value
        let time: Double
        let sequence: Int
    }

    let lifetime: Double
    let capacity: Int
    private let now: () -> Double

    private var entries: [Key: Entry] = [:]
    /// Every recording, oldest first, from `orderStart` on. A key recorded again has a newer recording; dropping the
    /// older one leaves it recorded (`sequence` tells them apart).
    private var order: [(key: Key, time: Double, sequence: Int)] = []
    private var orderStart: Int = 0
    private var nextSequence: Int = 0

    init(lifetime: Double, capacity: Int, now: @escaping () -> Double) {
        self.lifetime = lifetime
        self.capacity = max(1, capacity)
        self.now = now
    }

    func add(_ key: Key, _ value: Value) {
        let time = self.now()
        self.prune(at: time)
        let sequence = self.nextSequence
        self.nextSequence += 1
        self.entries[key] = Entry(value: value, time: time, sequence: sequence)
        self.order.append((key: key, time: time, sequence: sequence))
        while self.order.count - self.orderStart > self.capacity {
            self.dropOldest()
        }
        self.compact()
    }

    func value(of key: Key, since: Double) -> Value? {
        guard let entry = self.entries[key] else {
            return nil
        }
        if self.now() - entry.time >= self.lifetime || entry.time < since {
            return nil
        }
        return entry.value
    }

    /// Forgets `key`'s value; its recordings in `order` stay until dropped, matching no entry.
    func remove(_ key: Key) {
        self.entries.removeValue(forKey: key)
    }

    func removeAll(where predicate: (Key) -> Bool) {
        for key in self.entries.keys where predicate(key) {
            self.entries.removeValue(forKey: key)
        }
    }

    private func prune(at time: Double) {
        while self.orderStart < self.order.count && time - self.order[self.orderStart].time >= self.lifetime {
            self.dropOldest()
        }
        self.compact()
    }

    private func dropOldest() {
        let recording = self.order[self.orderStart]
        self.orderStart += 1
        if self.entries[recording.key]?.sequence == recording.sequence {
            self.entries.removeValue(forKey: recording.key)
        }
    }

    private func compact() {
        if self.orderStart > 0 && self.orderStart * 2 >= self.order.count {
            self.order.removeFirst(self.orderStart)
            self.orderStart = 0
        }
    }
}
