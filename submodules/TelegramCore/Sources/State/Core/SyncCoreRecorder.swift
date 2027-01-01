import Foundation

// The host's input recorder (the M2b plan's decision 9, `docs/state-sync.md`, "The core path"): a ring of the last
// 4096 inputs a core stepped, each with the effects its step returned, kept as their structure only (tokens, spans,
// kinds, states, error codes) with every handle replaced by its number in the recording. No content is kept: no
// message, no name, no update, no answer. A recording can go into a bug report as JSON (`json()`), and replaying it
// into a fresh core (`replay()`) gives the effects again, since the core never reads a handle's content.

/// A handle as a recording holds it: a number, the same wherever the same object appeared.
final class SyncCoreRecordedHandle {
    let id: Int

    init(id: Int) {
        self.id = id
    }
}

final class SyncCoreRecorder {
    static let capacity = 4096
    static let minimumHandlePruneCount = 4096

    struct Entry {
        var input: SyncCoreInput
        var effects: [SyncCoreEffect]
    }

    private final class WeakObject {
        weak var value: AnyObject?

        init(_ value: AnyObject) {
            self.value = value
        }
    }

    let policy: SyncCorePolicy
    private var ring: [Entry] = []
    /// Where the oldest entry is once the ring is full.
    private var start = 0
    /// Every input recorded, those the ring no longer holds included.
    private(set) var recordedCount = 0
    /// The numbers handed out, by object; the weak reference tells an object from a later one at the same address.
    private var handles: [ObjectIdentifier: (id: Int, object: WeakObject)] = [:]
    private var nextHandleId = 0
    private var handlePruneCount = SyncCoreRecorder.minimumHandlePruneCount

    /// The handle table's size (its tests). At most twice the objects alive at the last prune, or the minimum: an
    /// allocator may not reuse a gone object's address, so its entry isn't left for the next object to take over.
    var handleCount: Int {
        return self.handles.count
    }

    init(policy: SyncCorePolicy) {
        self.policy = policy
        self.ring.reserveCapacity(SyncCoreRecorder.capacity)
    }

    /// The entries the ring holds, oldest first.
    var entries: [Entry] {
        return Array(self.ring[self.start...] + self.ring[..<self.start])
    }

    /// Records `input` before the core steps it, so that the input of a step that never returns is in the recording.
    func recordInput(_ input: SyncCoreInput) {
        let entry = Entry(input: self.recorded(input), effects: [])
        if self.ring.count < SyncCoreRecorder.capacity {
            self.ring.append(entry)
        } else {
            self.ring[self.start] = entry
            self.start = (self.start + 1) % SyncCoreRecorder.capacity
        }
        self.recordedCount += 1
    }

    /// The effects the step of the last input returned.
    func recordEffects(_ effects: [SyncCoreEffect]) {
        if effects.isEmpty || self.ring.isEmpty {
            return
        }
        let last = (self.start + self.ring.count - 1) % self.ring.count
        self.ring[last].effects = effects.map(self.recorded)
    }

    /// The effects a fresh core returns for the recorded inputs, in order: those of a deterministic core are the
    /// recorded ones. Nil once the ring has dropped inputs, which a fresh core cannot start without.
    func replay() -> [[SyncCoreEffect]]? {
        if self.recordedCount > self.ring.count {
            return nil
        }
        let core = syncCoreInitial(policy: self.policy)
        return self.entries.map { entry in
            return syncCoreStep(core, entry.input).map(self.recorded)
        }
    }

    /// The recording as JSON: the policy, how many inputs were recorded, and each entry the ring holds, oldest first.
    func json() -> Data? {
        let object: [String: Any] = [
            "policy": syncCoreRecordingValue(self.policy),
            "recorded": self.recordedCount,
            "entries": self.entries.map { entry -> Any in
                return ["input": syncCoreRecordingValue(entry.input), "effects": entry.effects.map(syncCoreRecordingValue)]
            }
        ]
        return try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    }

    // MARK: - Handles to numbers

    private func handle(_ object: AnyObject) -> AnyObject {
        if object is SyncCoreRecordedHandle {
            return object
        }
        let key = ObjectIdentifier(object)
        if let known = self.handles[key], known.object.value === object {
            return SyncCoreRecordedHandle(id: known.id)
        }
        if self.handles.count >= self.handlePruneCount {
            self.handles = self.handles.filter { $0.value.object.value != nil }
            self.handlePruneCount = max(SyncCoreRecorder.minimumHandlePruneCount, self.handles.count * 2)
        }
        let id = self.nextHandleId
        self.nextHandleId += 1
        self.handles[key] = (id, WeakObject(object))
        return SyncCoreRecordedHandle(id: id)
    }

    private func recorded(_ record: SyncCoreMessageRecord) -> SyncCoreMessageRecord {
        var record = record
        record.content = self.handle(record.content)
        return record
    }

    private func recorded(_ record: SyncCoreUpdateRecord) -> SyncCoreUpdateRecord {
        var record = record
        switch record.kind {
        case let .newMessage(message):
            record.kind = .newMessage(message: self.recorded(message))
        case let .edit(message):
            record.kind = .edit(message: self.recorded(message))
        case .delete, .webPage, .other:
            break
        }
        record.content = self.handle(record.content)
        return record
    }

    private func recorded(_ group: SyncCoreUpdateGroup) -> SyncCoreUpdateGroup {
        switch group {
        case let .withPts(updates, peers):
            return .withPts(updates: updates.map(self.recorded), peers: self.handle(peers))
        case let .withQts(updates, peers):
            return .withQts(updates: updates.map(self.recorded), peers: self.handle(peers))
        case let .withSeq(updates, span, date, peers):
            return .withSeq(updates: updates.map(self.recorded), span: span, date: date, peers: self.handle(peers))
        case let .withDate(updates, date, peers):
            return .withDate(updates: updates.map(self.recorded), date: date, peers: self.handle(peers))
        case .reset:
            return .reset
        case .coveredReset:
            return .coveredReset
        case let .updatePts(span, peers):
            return .updatePts(span: span, peers: self.handle(peers))
        }
    }

    private func recorded(_ answer: SyncCoreAnswer) -> SyncCoreAnswer {
        switch answer {
        case .firstPage, .differenceTooLong, .failed:
            return answer
        case let .differenceEmpty(date, seq, content):
            return .differenceEmpty(date: date, seq: seq, content: self.handle(content))
        case let .difference(messages, updates, state, content):
            return .difference(messages: messages.map(self.recorded), updates: updates.map(self.recorded), state: state, content: self.handle(content))
        case let .differenceSlice(messages, updates, state, content):
            return .differenceSlice(messages: messages.map(self.recorded), updates: updates.map(self.recorded), state: state, content: self.handle(content))
        }
    }

    private func recorded(_ input: SyncCoreInput) -> SyncCoreInput {
        switch input {
        case .launched, .storeChanged, .pollInputs, .timerFired, .resetDone, .chainEnded, .customAdded, .customDone,
            .barrierAdded, .barrierRemoved, .probed:
            return input
        case let .pushed(groups, source):
            return .pushed(groups: groups.map(self.recorded), source: self.handle(source))
        case let .answered(token, answer):
            return .answered(token: token, answer: self.recorded(answer))
        case let .committed(token, result):
            switch result {
            case let .applied(events, forcesPoll):
                return .committed(token: token, result: .applied(events: events.map(self.handle), forcesPoll: forcesPoll))
            case .rejected, .discarded:
                return input
            }
        case let .dispatched(token, incoming):
            return .dispatched(token: token, incoming: incoming.map(self.handle))
        case let .channelResetsEnded(events):
            return .channelResetsEnded(events: events.map(self.handle))
        case let .prebuiltAdded(finalState):
            return .prebuiltAdded(finalState: self.handle(finalState))
        }
    }

    private func recorded(_ effect: SyncCoreEffect) -> SyncCoreEffect {
        switch effect {
        case .readPollInputs, .send, .startTimer, .waitBeforeReset, .resetAccount, .firstLaunchCommit, .runCustom, .probe,
            .status:
            return effect
        case let .commit(token, plan):
            var plan = plan
            plan.sources = plan.sources.map(self.handle)
            plan.merges = plan.merges.map(self.handle)
            plan.messages = plan.messages.map(self.recorded)
            plan.updates = plan.updates.map(self.recorded)
            return .commit(token: token, plan: plan)
        case let .replayPrebuilt(token, finalState):
            return .replayPrebuilt(token: token, finalState: self.handle(finalState))
        case let .dispatch(token, events):
            return .dispatch(token: token, events: events.map(self.handle))
        case let .endChain(token, events):
            return .endChain(token: token, events: events.map(self.handle))
        case let .barrierPassed(subscribers, incoming):
            return .barrierPassed(subscribers: subscribers, incoming: incoming.map(self.handle))
        }
    }
}

/// A recorded value as JSON: an enum case as its name (with its associated values under it), a struct or tuple as its
/// fields, a recorded handle as `{"handle": n}`. Only for recorded values: any other object would be written as its
/// type's name, never its content.
func syncCoreRecordingValue(_ value: Any) -> Any {
    if let handle = value as? SyncCoreRecordedHandle {
        return ["handle": handle.id]
    }
    switch value {
    case let value as Bool:
        return value
    case let value as UInt64:
        return NSNumber(value: value)
    case let value as UInt8:
        return NSNumber(value: value)
    case let value as Int:
        return value
    case let value as String:
        return value
    default:
        break
    }
    let mirror = Mirror(reflecting: value)
    switch mirror.displayStyle {
    case .optional:
        if let wrapped = mirror.children.first {
            return syncCoreRecordingValue(wrapped.value)
        }
        return NSNull()
    case .collection:
        return mirror.children.map { syncCoreRecordingValue($0.value) }
    case .enum:
        guard let payload = mirror.children.first, let name = payload.label else {
            return "\(value)"
        }
        return [name: syncCoreRecordingValue(payload.value)]
    case .struct, .tuple:
        var fields: [String: Any] = [:]
        for (index, child) in mirror.children.enumerated() {
            fields[child.label ?? "\(index)"] = syncCoreRecordingValue(child.value)
        }
        return fields
    case .class:
        return "\(type(of: value))"
    default:
        return "\(value)"
    }
}
