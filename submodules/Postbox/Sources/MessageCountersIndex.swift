import Foundation

// The unread counters' index (mentions, reactions, poll votes): per key, the ids the server counts (members), id ranges
// of unknown membership (holes) and stats. The rules are the spec's
// (`docs/superpowers/specs/2026-11-10-unread-counters-design.md`, "Maintenance by the message table"); the message
// table and the `Transaction` API are the only writers. A key without stats ignores every event.

private let counterKeyPrefixLength = 8 + 8 + 1 + 4

private func writeCounterKeyPrefix(_ key: MessageCounterKey, to result: ValueBoxKey) {
    result.setInt64(0, value: key.peerId.toInt64())
    result.setInt64(8, value: key.threadId ?? 0)
    result.setUInt8(16, value: key.threadId == nil ? 0 : 1)
    result.setInt32(17, value: key.kind.rawValue)
}

private func readCounterKey(_ key: ValueBoxKey) -> MessageCounterKey {
    let threadId: Int64? = key.getUInt8(16) == 0 ? nil : key.getInt64(8)
    return MessageCounterKey(peerId: PeerId(key.getInt64(0)), threadId: threadId, kind: MessageCounterKind(rawValue: key.getInt32(17)))
}

private func counterPrefixKey(_ key: MessageCounterKey) -> ValueBoxKey {
    let result = ValueBoxKey(length: counterKeyPrefixLength)
    writeCounterKeyPrefix(key, to: result)
    return result
}

private func counterIdKey(_ key: MessageCounterKey, id: MessageId.Id) -> ValueBoxKey {
    let result = ValueBoxKey(length: counterKeyPrefixLength + 4)
    writeCounterKeyPrefix(key, to: result)
    result.setInt32(counterKeyPrefixLength, value: id)
    return result
}

/// Stats per key: `count | knownMembers | lowest (0 for none) | confirmed | version`. Cached; written before commit.
/// The version moves with every change of membership, count or holes, not with confirmation alone.
final class MessageCounterStatsTable: Table {
    static func tableSpec(_ id: Int32) -> ValueBoxTable {
        return ValueBoxTable(id: id, keyType: .binary, compactValuesOnCreation: true)
    }

    private final class CachedEntry {
        let stats: MessageCounterStats?
        let version: Int32

        init(stats: MessageCounterStats?, version: Int32) {
            self.stats = stats
            self.version = version
        }
    }

    private var cached: [MessageCounterKey: CachedEntry] = [:]
    private var updatedKeys = Set<MessageCounterKey>()
    private var keysByPeer: [PeerId: Set<MessageCounterKey>] = [:]

    private func entry(_ key: MessageCounterKey) -> CachedEntry {
        if let entry = self.cached[key] {
            return entry
        }
        var stats: MessageCounterStats?
        var version: Int32 = 0
        if let value = self.valueBox.get(self.table, key: counterPrefixKey(key)) {
            var count: Int32 = 0
            var knownMembers: Int32 = 0
            var lowest: Int32 = 0
            var confirmed: UInt8 = 0
            value.read(&count, offset: 0, length: 4)
            value.read(&knownMembers, offset: 0, length: 4)
            value.read(&lowest, offset: 0, length: 4)
            value.read(&confirmed, offset: 0, length: 1)
            value.read(&version, offset: 0, length: 4)
            stats = MessageCounterStats(count: count, knownMembers: knownMembers, lowest: lowest == 0 ? nil : lowest, confirmed: confirmed != 0)
        }
        let entry = CachedEntry(stats: stats, version: version)
        self.cached[key] = entry
        return entry
    }

    func get(_ key: MessageCounterKey) -> MessageCounterStats? {
        return self.entry(key).stats
    }

    func version(_ key: MessageCounterKey) -> Int32 {
        return self.entry(key).version
    }

    func set(_ key: MessageCounterKey, _ stats: MessageCounterStats, version: Int32) {
        let current = self.entry(key)
        if current.stats == stats && current.version == version {
            return
        }
        self.cached[key] = CachedEntry(stats: stats, version: version)
        self.updatedKeys.insert(key)
        if self.keysByPeer[key.peerId] != nil {
            self.keysByPeer[key.peerId]?.insert(key)
        }
    }

    /// Every key of the peer that has stats.
    func keys(peerId: PeerId) -> Set<MessageCounterKey> {
        if let keys = self.keysByPeer[peerId] {
            return keys
        }
        var keys = Set<MessageCounterKey>()
        let start = ValueBoxKey(length: 8)
        start.setInt64(0, value: peerId.toInt64())
        self.valueBox.range(self.table, start: start, end: start.successor, keys: { key in
            keys.insert(readCounterKey(key))
            return true
        }, limit: 0)
        for key in self.updatedKeys where key.peerId == peerId {
            if self.cached[key]?.stats != nil {
                keys.insert(key)
            }
        }
        self.keysByPeer[peerId] = keys
        return keys
    }

    /// Every key that has stats, of every peer.
    func allKeys() -> Set<MessageCounterKey> {
        var keys = Set<MessageCounterKey>()
        self.valueBox.scan(self.table, keys: { key in
            keys.insert(readCounterKey(key))
            return true
        })
        for key in self.updatedKeys where self.cached[key]?.stats != nil {
            keys.insert(key)
        }
        return keys
    }

    override func clearMemoryCache() {
        self.cached.removeAll()
        self.keysByPeer.removeAll()
        assert(self.updatedKeys.isEmpty)
    }

    override func beforeCommit() {
        if !self.updatedKeys.isEmpty {
            let buffer = WriteBuffer()
            for key in self.updatedKeys {
                guard let cachedEntry = self.cached[key], let stats = cachedEntry.stats else {
                    self.valueBox.remove(self.table, key: counterPrefixKey(key), secure: false)
                    continue
                }
                var version = cachedEntry.version
                buffer.reset()
                var count = stats.count
                var knownMembers = stats.knownMembers
                var lowest: Int32 = stats.lowest ?? 0
                var confirmed: UInt8 = stats.confirmed ? 1 : 0
                buffer.write(&count, offset: 0, length: 4)
                buffer.write(&knownMembers, offset: 0, length: 4)
                buffer.write(&lowest, offset: 0, length: 4)
                buffer.write(&confirmed, offset: 0, length: 1)
                buffer.write(&version, offset: 0, length: 4)
                self.valueBox.set(self.table, key: counterPrefixKey(key), value: buffer)
            }
            self.updatedKeys.removeAll()
        }
        if !self.useCaches {
            self.cached.removeAll()
            self.keysByPeer.removeAll()
        }
    }
}

/// Ids per key: a member (1), or a known non-member inside a hole (0). Absence means a non-member outside every hole
/// and unknown inside one, whether the message is stored or not: a reset forgets what the key knew.
final class MessageCounterIdsTable: Table {
    enum Entry: UInt8 {
        case nonMember = 0
        case member = 1
    }

    static func tableSpec(_ id: Int32) -> ValueBoxTable {
        return ValueBoxTable(id: id, keyType: .binary, compactValuesOnCreation: true)
    }

    func get(_ key: MessageCounterKey, id: MessageId.Id) -> Entry? {
        guard let value = self.valueBox.get(self.table, key: counterIdKey(key, id: id)) else {
            return nil
        }
        var raw: UInt8 = 0
        value.read(&raw, offset: 0, length: 1)
        return Entry(rawValue: raw)
    }

    func set(_ key: MessageCounterKey, id: MessageId.Id, _ entry: Entry) {
        assert(id >= 1, "a message id is at least 1; the keys order ids big-endian signed")
        var raw = entry.rawValue
        let buffer = WriteBuffer()
        buffer.write(&raw, offset: 0, length: 1)
        self.valueBox.set(self.table, key: counterIdKey(key, id: id), value: buffer)
    }

    func remove(_ key: MessageCounterKey, id: MessageId.Id) {
        self.valueBox.remove(self.table, key: counterIdKey(key, id: id), secure: false)
    }

    /// Members with id >= `from`, ascending, at most `limit` (0: all). Ids are at least 1, so a bound at or below 0 reads
    /// from the first (keys order ids big-endian signed: a negative bound would sort above every positive id).
    func members(_ key: MessageCounterKey, from: MessageId.Id, limit: Int) -> [MessageId.Id] {
        var result: [MessageId.Id] = []
        let prefix = counterPrefixKey(key)
        let start = from <= 0 ? prefix : counterIdKey(key, id: from).predecessor
        self.valueBox.range(self.table, start: start, end: prefix.successor, values: { entryKey, value in
            var raw: UInt8 = 0
            value.read(&raw, offset: 0, length: 1)
            if raw == Entry.member.rawValue {
                result.append(entryKey.getInt32(counterKeyPrefixLength))
                if limit != 0 && result.count >= limit {
                    return false
                }
            }
            return true
        }, limit: 0)
        return result
    }

    /// Removes every entry with an id in `minId ... maxId` (or only the non-member ones), and returns how many
    /// members it removed. Ids are at least 1: a `minId` at or below 0 is the first, a `maxId` below 1 names none.
    @discardableResult
    func removeEntries(_ key: MessageCounterKey, minId: MessageId.Id, maxId: MessageId.Id, onlyNonMembers: Bool) -> Int32 {
        if maxId < 1 {
            return 0
        }
        var removed: [(MessageId.Id, Entry)] = []
        let prefix = counterPrefixKey(key)
        let start = minId <= 0 ? prefix : counterIdKey(key, id: minId).predecessor
        let end = maxId == Int32.max ? prefix.successor : counterIdKey(key, id: maxId).successor
        self.valueBox.range(self.table, start: start, end: end, values: { entryKey, value in
            var raw: UInt8 = 0
            value.read(&raw, offset: 0, length: 1)
            if let entry = Entry(rawValue: raw) {
                removed.append((entryKey.getInt32(counterKeyPrefixLength), entry))
            }
            return true
        }, limit: 0)
        var removedMembers: Int32 = 0
        for (id, entry) in removed {
            if onlyNonMembers && entry == .member {
                continue
            }
            if entry == .member {
                removedMembers += 1
            }
            self.remove(key, id: id)
        }
        return removedMembers
    }

    func removeAll(_ key: MessageCounterKey) {
        let prefix = counterPrefixKey(key)
        self.valueBox.removeRange(self.table, start: prefix, end: prefix.successor)
    }
}

/// Holes per key: `lowerBound` in the key, `upperBound` in the value; ascending and disjoint.
final class MessageCounterHolesTable: Table {
    static func tableSpec(_ id: Int32) -> ValueBoxTable {
        return ValueBoxTable(id: id, keyType: .binary, compactValuesOnCreation: true)
    }

    func holes(_ key: MessageCounterKey) -> [ClosedRange<MessageId.Id>] {
        var result: [ClosedRange<MessageId.Id>] = []
        let prefix = counterPrefixKey(key)
        self.valueBox.range(self.table, start: prefix, end: prefix.successor, values: { entryKey, value in
            var upperBound: Int32 = 0
            value.read(&upperBound, offset: 0, length: 4)
            result.append(entryKey.getInt32(counterKeyPrefixLength) ... upperBound)
            return true
        }, limit: 0)
        return result
    }

    func contains(_ key: MessageCounterKey, id: MessageId.Id) -> Bool {
        return self.holes(key).contains(where: { $0.contains(id) })
    }

    func replace(_ key: MessageCounterKey, with holes: [ClosedRange<MessageId.Id>]) {
        let prefix = counterPrefixKey(key)
        self.valueBox.removeRange(self.table, start: prefix, end: prefix.successor)
        for hole in holes {
            var upperBound = hole.upperBound
            let buffer = WriteBuffer()
            buffer.write(&upperBound, offset: 0, length: 4)
            self.valueBox.set(self.table, key: counterIdKey(key, id: hole.lowerBound), value: buffer)
        }
    }

    /// Removes `range` from the key's holes; true when a hole intersected it.
    func subtract(_ key: MessageCounterKey, _ range: ClosedRange<MessageId.Id>) -> Bool {
        let current = self.holes(key)
        var updated: [ClosedRange<MessageId.Id>] = []
        var intersected = false
        for hole in current {
            if !hole.overlaps(range) {
                updated.append(hole)
                continue
            }
            intersected = true
            if hole.lowerBound < range.lowerBound {
                updated.append(hole.lowerBound ... range.lowerBound - 1)
            }
            if hole.upperBound > range.upperBound {
                updated.append(range.upperBound + 1 ... hole.upperBound)
            }
        }
        if intersected {
            self.replace(key, with: updated)
        }
        return intersected
    }
}

/// Applies the counters' rules over the three tables.
final class MessageCountersIndex {
    private enum Prior {
        case member
        case knownNonMember
        case unknown
    }

    let statsTable: MessageCounterStatsTable
    let idsTable: MessageCounterIdsTable
    let holesTable: MessageCounterHolesTable
    /// Which keys changed since a page's request went out (`Transaction.messageCounterChanged(_:since:)`).
    let changes = MessageCounterChanges()

    /// The ids a reset's answer carried, by key, for this transaction only.
    private var answerMessageIds: [MessageCounterKey: Set<MessageId.Id>] = [:]
    /// A reset's answer ids, this transaction: one stored again after the reset learned its stale copy is the copy the
    /// count was taken with, so it moves the membership, not the count; the key's holes stay until the commit.
    private var resetAnswerIds: [MessageCounterKey: Set<MessageId.Id>] = [:]
    private var updatedStats: [MessageCounterKey: MessageCounterStats?] = [:]
    /// The clears of the last moments (a read-all's commit, a read's acknowledgement: the server changed the key without
    /// an update the client will see), each key's time and its version right after; in memory only, per Postbox, as
    /// `RecentlyDeletedMessages` (unread counters, "confirmed means exact").
    private var clears: [MessageCounterKey: (time: Double, version: Int32?)] = [:]
    /// Writes from an answer ahead of the store (a channel's answer above its stored pts), each key's version as the
    /// write's transaction committed and the answer's pts, until the store catches up; in memory only (unread counters,
    /// "confirmed means exact", D5). Noted in `pendingWritesAhead` until that commit: a reset's holes dropped at the
    /// commit (`finishTransaction`) move the version, which is part of the write, not a change after it.
    private var writesAhead: [MessageCounterKey: (version: Int32?, answerPts: Int32)] = [:]
    private var pendingWritesAhead: [MessageCounterKey: Int32] = [:]

    init(statsTable: MessageCounterStatsTable, idsTable: MessageCounterIdsTable, holesTable: MessageCounterHolesTable) {
        self.statsTable = statsTable
        self.idsTable = idsTable
        self.holesTable = holesTable
    }

    func stats(_ key: MessageCounterKey) -> MessageCounterStats? {
        return self.statsTable.get(key)
    }

    /// Moves with every change of the key's membership or count, not with confirmation; nil without stats.
    func version(_ key: MessageCounterKey) -> Int32? {
        return self.statsTable.get(key) == nil ? nil : self.statsTable.version(key)
    }

    /// A clear of `key` at `time`, its version as it is now (a clear noted again replaces the earlier one).
    func noteClear(_ key: MessageCounterKey, at time: Double) {
        self.clears[key] = (time, self.version(key))
    }

    /// A write of `key` from an answer at `answerPts`, ahead of the store; its version as this transaction commits (a newer
    /// note replaces an older one).
    func noteWriteAhead(_ key: MessageCounterKey, answerPts: Int32) {
        self.pendingWritesAhead[key] = answerPts
    }

    /// The key's write-ahead note dropped: a later write not ahead of the store superseded it.
    func dropWriteAhead(_ key: MessageCounterKey) {
        self.pendingWritesAhead.removeValue(forKey: key)
        self.writesAhead.removeValue(forKey: key)
    }

    /// The noted keys whose version moved since their write, taken; a note whose store `caughtUp` with its answer's pts
    /// (and did not move the key) is dropped.
    func takeKeysMovedBeforeCatchingUp(caughtUp: (MessageCounterKey, Int32) -> Bool) -> [MessageCounterKey] {
        var result: [MessageCounterKey] = []
        for (key, note) in self.writesAhead {
            if self.version(key) != note.version {
                self.writesAhead.removeValue(forKey: key)
                result.append(key)
            } else if caughtUp(key, note.answerPts) {
                self.writesAhead.removeValue(forKey: key)
            }
        }
        return result
    }

    /// The keys cleared at or after `since` whose version moved since their clear, each taken once; clears before `since`
    /// are dropped.
    func takeKeysMovedAfterClear(since: Double) -> [MessageCounterKey] {
        var result: [MessageCounterKey] = []
        for (key, clear) in self.clears {
            if clear.time < since {
                self.clears.removeValue(forKey: key)
            } else if self.version(key) != clear.version {
                self.clears.removeValue(forKey: key)
                result.append(key)
            }
        }
        return result
    }

    func holes(_ key: MessageCounterKey) -> [ClosedRange<MessageId.Id>] {
        return self.holesTable.holes(key)
    }

    func members(_ key: MessageCounterKey, from: MessageId.Id, limit: Int) -> [MessageId.Id] {
        return self.idsTable.members(key, from: from, limit: limit)
    }

    /// The key holds an entry for the id (a member, or a recorded non-member).
    func hasEntry(_ key: MessageCounterKey, id: MessageId.Id) -> Bool {
        return self.idsTable.get(key, id: id) != nil
    }

    func keysWithStats(peerId: PeerId) -> [MessageCounterKey] {
        return Array(self.statsTable.keys(peerId: peerId))
    }

    /// Every key with stats, of every peer, that `filter` takes (a full scan, as `unconfirmAll`'s).
    func keysWithStats(where filter: (MessageCounterKey) -> Bool) -> [MessageCounterKey] {
        return self.statsTable.allKeys().filter(filter)
    }

    func takeUpdatedStats() -> [MessageCounterKey: MessageCounterStats?] {
        let result = self.updatedStats
        self.updatedStats.removeAll()
        return result
    }

    /// Before the commit: a key reset in this transaction drops its holes now if nothing uncounted is left in them (the
    /// drop waited while its answer's messages could still be stored again).
    func finishTransaction() {
        let keys = Array(self.resetAnswerIds.keys)
        self.resetAnswerIds.removeAll()
        for key in keys {
            if let stats = self.statsTable.get(key), stats.confirmed, stats.count == stats.knownMembers, !self.holesTable.holes(key).isEmpty {
                self.write(key, count: stats.count, knownMembers: stats.knownMembers, lowest: stats.lowest, confirmed: true, changesMembership: false, dropsHolesAtKnownMembers: true)
            }
        }
        for (key, answerPts) in self.pendingWritesAhead {
            self.writesAhead[key] = (self.version(key), answerPts)
        }
        self.pendingWritesAhead.removeAll()
    }

    func endTransaction() {
        self.changes.commit()
        self.answerMessageIds.removeAll()
        self.resetAnswerIds.removeAll()
        self.updatedStats.removeAll()
        self.pendingWritesAhead.removeAll()
    }

    func reset(_ key: MessageCounterKey, holeUpperBound: MessageId.Id, count: Int32, confirmed: Bool, answerMessageIds: [MessageId.Id]) {
        self.idsTable.removeAll(key)
        self.holesTable.replace(key, with: holeUpperBound >= 1 ? [1 ... holeUpperBound] : [])
        self.answerMessageIds[key] = Set(answerMessageIds)
        self.resetAnswerIds[key] = Set(answerMessageIds)
        self.write(key, count: count, knownMembers: 0, lowest: nil, confirmed: confirmed)
    }

    /// A change on the server's side the key learns without a count (a read here acknowledged): the version moves and the
    /// change is noted, the stats as they are, so an answer taken before it is raced.
    func touch(_ key: MessageCounterKey) {
        guard let stats = self.statsTable.get(key) else {
            return
        }
        self.write(key, count: stats.count, knownMembers: stats.knownMembers, lowest: stats.lowest, confirmed: stats.confirmed)
    }

    func setConfirmed(_ key: MessageCounterKey, _ confirmed: Bool) {
        guard let stats = self.statsTable.get(key) else {
            return
        }
        self.write(key, count: stats.count, knownMembers: stats.knownMembers, lowest: stats.lowest, confirmed: confirmed, changesMembership: false)
    }

    /// Every confirmed key but `keys` unconfirmed (an account reset's, which wrote `keys` and skipped a gap's updates of
    /// the rest); the versions stay, as for any confirmation alone.
    func unconfirmAll(except keys: Set<MessageCounterKey>) {
        for key in self.statsTable.allKeys() where !keys.contains(key) {
            if let stats = self.statsTable.get(key), stats.confirmed {
                self.setConfirmed(key, false)
            }
        }
    }

    /// `wasMember`: an update's previous stored version was a member of the key's kind. Such an update never makes a
    /// known non-member a member: the server said it is none since, and an unseen attribute can be stale (a read
    /// elsewhere never told) where a seen one cannot.
    func setMembership(_ key: MessageCounterKey, id: MessageId.Id, isMember: Bool, wasMember: Bool = false) {
        guard let stats = self.statsTable.get(key) else {
            return
        }
        var count = stats.count
        var knownMembers = stats.knownMembers
        var lowest = stats.lowest
        var confirmed = stats.confirmed
        let isResetAnswer = self.resetAnswerIds[key]?.contains(id) ?? false
        switch (self.prior(key, id: id), isMember) {
        case (.member, false) where isResetAnswer:
            // The answer's own copy, stored after the reset learned a stale one: the count was taken with this one.
            self.idsTable.set(key, id: id, .nonMember)
            knownMembers -= 1
            if lowest == id {
                lowest = self.idsTable.members(key, from: id, limit: 1).first
            }
        case (.knownNonMember, true) where isResetAnswer:
            self.idsTable.set(key, id: id, .member)
            knownMembers += 1
            count = max(count, knownMembers)
            lowest = min(lowest ?? id, id)
        case (.member, true):
            return
        case (.member, false):
            self.idsTable.remove(key, id: id)
            count -= 1
            knownMembers -= 1
            if lowest == id {
                lowest = self.idsTable.members(key, from: id, limit: 1).first
            }
        case (.knownNonMember, false):
            return
        case (.knownNonMember, true):
            if wasMember {
                return
            }
            self.idsTable.set(key, id: id, .member)
            count += 1
            knownMembers += 1
            lowest = min(lowest ?? id, id)
        case (.unknown, true):
            self.idsTable.set(key, id: id, .member)
            knownMembers += 1
            count = max(count, knownMembers)
            if !(self.answerMessageIds[key]?.contains(id) ?? false) {
                confirmed = false
            }
            lowest = min(lowest ?? id, id)
        case (.unknown, false):
            self.idsTable.set(key, id: id, .nonMember)
            // An id the reset's answer carried was counted by the same answer: not a member, it was not counted.
            if count > knownMembers && !(self.answerMessageIds[key]?.contains(id) ?? false) {
                confirmed = false
            }
        }
        self.write(key, count: count, knownMembers: knownMembers, lowest: lowest, confirmed: confirmed)
    }

    func delete(_ key: MessageCounterKey, id: MessageId.Id) {
        guard let stats = self.statsTable.get(key) else {
            return
        }
        var count = stats.count
        var knownMembers = stats.knownMembers
        var lowest = stats.lowest
        var confirmed = stats.confirmed
        switch self.idsTable.get(key, id: id) {
        case .member:
            self.idsTable.remove(key, id: id)
            count -= 1
            knownMembers -= 1
            if lowest == id {
                lowest = self.idsTable.members(key, from: id, limit: 1).first
            }
        case .nonMember:
            self.idsTable.remove(key, id: id)
            return
        case nil:
            if !self.holesTable.contains(key, id: id) {
                return
            }
            // An unknown id deleted: it unconfirms while the holes hold counted members; with nothing uncounted the
            // stats stay, but the write moves the version, so an answer taken before the delete (it counted the id) is
            // raced.
            if count > knownMembers {
                confirmed = false
            }
        }
        self.write(key, count: count, knownMembers: knownMembers, lowest: lowest, confirmed: confirmed)
    }

    func removeRange(_ key: MessageCounterKey, minId: MessageId.Id, maxId: MessageId.Id) {
        guard let stats = self.statsTable.get(key), minId <= maxId else {
            return
        }
        let removedMembers = self.idsTable.removeEntries(key, minId: minId, maxId: maxId, onlyNonMembers: false)
        let count = stats.count - removedMembers
        let knownMembers = stats.knownMembers - removedMembers
        var confirmed = stats.confirmed
        if self.holesTable.subtract(key, minId ... maxId) && count > knownMembers {
            confirmed = false
        }
        let lowest = self.idsTable.members(key, from: Int32.min, limit: 1).first
        self.write(key, count: count, knownMembers: knownMembers, lowest: lowest, confirmed: confirmed)
    }

    /// A page listing every member in `range` (`getUnreadMentions` and its kin): the listed ids are members, counted by
    /// the page's count, whether their messages are stored before, after or not at all; a member held in the range that
    /// the page does not list is not one any more. Then the range stops being a hole.
    func fillHole(_ key: MessageCounterKey, range: ClosedRange<MessageId.Id>, memberIds: [MessageId.Id], count serverCount: Int32?) {
        guard self.statsTable.get(key) != nil else {
            return
        }
        let pageMembers = Set(memberIds.filter { range.contains($0) })
        self.answerMessageIds[key, default: Set()].formUnion(pageMembers)
        for id in self.idsTable.members(key, from: range.lowerBound, limit: 0) where id <= range.upperBound && !pageMembers.contains(id) {
            self.setMembership(key, id: id, isMember: false)
        }
        for id in pageMembers.sorted() {
            self.setMembership(key, id: id, isMember: true)
        }
        guard let stats = self.statsTable.get(key) else {
            return
        }
        let _ = self.holesTable.subtract(key, range)
        self.idsTable.removeEntries(key, minId: range.lowerBound, maxId: range.upperBound, onlyNonMembers: true)
        var count = stats.count
        var confirmed = stats.confirmed
        if let serverCount {
            if self.holesTable.holes(key).isEmpty {
                // No hole left: the count is the known members; the server's count agrees or our members are stale.
                confirmed = serverCount == stats.knownMembers
            } else if serverCount >= stats.knownMembers {
                count = serverCount
                confirmed = true
            } else {
                confirmed = false
            }
        }
        self.write(key, count: count, knownMembers: stats.knownMembers, lowest: stats.lowest, confirmed: confirmed)
    }

    private func prior(_ key: MessageCounterKey, id: MessageId.Id) -> Prior {
        switch self.idsTable.get(key, id: id) {
        case .member:
            return .member
        case .nonMember:
            return .knownNonMember
        case nil:
            // A stored message inside a hole is unknown too: the key forgot it at its last reset.
            return self.holesTable.contains(key, id: id) ? .unknown : .knownNonMember
        }
    }

    /// Writes the stats, with the count equal to the known members when no hole remains. A confirmed key that counts
    /// nothing has nothing uncounted in its holes, so it keeps none (and no non-member records). One whose count is its
    /// known members keeps them (unread counters plan 5): those members were learned at other times than the count, and a
    /// stale one among them (read elsewhere, its update lost) would hide a counted one in a hole; only a reset whose own
    /// answer's members make up its count drops them (`finishTransaction`, `dropsHolesAtKnownMembers`). Dropping them
    /// makes their ids known non-members, so the version moves and the change is noted as for a change of membership: an
    /// answer taken before, which may have counted one of them (a delete of it now changes nothing), is raced.
    private func write(_ key: MessageCounterKey, count: Int32, knownMembers: Int32, lowest: MessageId.Id?, confirmed: Bool, changesMembership: Bool = true, dropsHolesAtKnownMembers: Bool = false) {
        var count = max(count, knownMembers)
        var changesMembership = changesMembership
        let holes = self.holesTable.holes(key)
        if holes.isEmpty {
            count = knownMembers
        } else if confirmed && (count == 0 || (dropsHolesAtKnownMembers && count == knownMembers)) && self.resetAnswerIds[key] == nil {
            self.holesTable.replace(key, with: [])
            self.idsTable.removeEntries(key, minId: Int32.min, maxId: Int32.max, onlyNonMembers: true)
            changesMembership = true
        }
        let stats = MessageCounterStats(count: count, knownMembers: knownMembers, lowest: lowest, confirmed: confirmed)
        let version = self.statsTable.version(key) &+ (changesMembership ? 1 : 0)
        if changesMembership {
            self.changes.note(key)
        }
        let previous = self.statsTable.get(key)
        self.statsTable.set(key, stats, version: version)
        if previous != stats {
            self.updatedStats[key] = stats
        }
    }
}
