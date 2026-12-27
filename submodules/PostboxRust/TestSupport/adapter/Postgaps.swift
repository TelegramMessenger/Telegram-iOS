import Foundation
import Postbox
import SwiftSignalKit

private final class PostgapsSettings: PeerNotificationSettings {
    let value: Int32
    let deadline: Int32?

    init(_ value: Int32, _ deadline: Int32? = nil) {
        self.value = value
        self.deadline = deadline
    }

    init(decoder: PostboxDecoder) {
        value = decoder.decodeInt32ForKey("v", orElse: 0)
        deadline = decoder.decodeOptionalInt32ForKey("d")
    }

    func encode(_ encoder: PostboxEncoder) {
        encoder.encodeInt32(value, forKey: "v")
        if let deadline { encoder.encodeInt32(deadline, forKey: "d") }
    }

    var behavior: PeerNotificationSettingsBehavior {
        deadline.map { .reset(atTimestamp: $0, toValue: PostgapsSettings(0)) } ?? .none
    }

    func isEqual(to other: PeerNotificationSettings) -> Bool {
        guard let other = other as? PostgapsSettings else { return false }
        return other.value == value && other.deadline == deadline
    }

    func isRemovedFromTotalUnreadCount(default defaultValue: Bool) -> Bool { value > 0 }
}

private let registerPostgaps: Void = {
    declareEncodable(PostgapsSettings.self, f: { PostgapsSettings(decoder: $0) })
}()

private func postgapsPeer(_ raw: Any) -> PeerId { PeerId(Int64(raw as! String)!) }
private func postgapsNumber(_ raw: Any) -> NSNumber { raw as! NSNumber }
private func postgapsOptional<T>(_ value: T?) -> Any { value.map { $0 as Any } ?? NSNull() }

private func postgapsId(_ raw: Any) -> MessageId {
    let parts = raw as! [Any]
    return MessageId(peerId: postgapsPeer(parts[0]), namespace: postgapsNumber(parts[1]).int32Value, id: postgapsNumber(parts[2]).int32Value)
}

private func postgapsIdFields(_ id: MessageId) -> [Any] {
    [String(id.peerId.toInt64()), id.namespace, id.id]
}

private func postgapsIndex(_ raw: Any, _ timestamp: Any) -> MessageIndex {
    MessageIndex(id: postgapsId(raw), timestamp: postgapsNumber(timestamp).int32Value)
}

private func postgapsSettingsFields(_ settings: PeerNotificationSettings?) -> Any {
    postgapsOptional((settings as? PostgapsSettings).map { [$0.value, postgapsOptional($0.deadline)] as [Any] })
}

private func postgapsTx(_ actions: ArraySlice<Any>) -> [Any] {
    first(box.transaction { tx -> [Any] in
        var reads: [Any] = []
        for item in actions {
            let a = item as! [Any]
            func n(_ i: Int) -> NSNumber { postgapsNumber(a[i]) }
            func peer(_ i: Int) -> PeerId { postgapsPeer(a[i]) }
            func attr(_ attributes: [MessageAttribute]) -> [String] {
                attributes.compactMap { ($0 as? FixtureTag).map { hex($0.tag.makeData()) } }
            }
            switch a[0] as! String {
            case "peers":
                tx.updatePeersInternal(a.dropFirst().map { raw in
                    let fields = raw as! [Any]
                    return FixturePeer(id: postgapsPeer(fields[0]), title: fields[0] as! String,
                        associatedPeerId: (fields[1] as? String).map { postgapsPeer($0) },
                        associatedPeerOverridesIdentity: fields[1] is String)
                }) { _, updated in updated }
            case "put":
                let id = postgapsId(a[1])
                let flags = StoreMessageFlags(rawValue: n(4).uint32Value)
                let message = StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil,
                    threadId: (a[3] as? NSNumber)?.int64Value, timestamp: n(2).int32Value, flags: flags, tags: [],
                    globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "history fixture",
                    attributes: (a[5] as! [String]).map(FixtureTag.init), media: [])
                _ = tx.addMessages([message], location: .Random)
            case "delete":
                tx.deleteMessages(a.dropFirst().map(postgapsId), forEachMedia: nil)
            case "settings", "pending":
                let updated = (a[2] as? NSNumber).map { PostgapsSettings($0.int32Value, (a[3] as? NSNumber)?.int32Value) }
                if a[0] as! String == "settings" {
                    tx.updateCurrentPeerNotificationSettings([peer(1): updated!])
                } else {
                    tx.updatePendingPeerNotificationSettings(peerId: peer(1), settings: updated)
                }
            case "get-settings":
                reads.append([postgapsSettingsFields(tx.getPeerNotificationSettings(id: peer(1))),
                    postgapsSettingsFields(tx.getPendingPeerNotificationSettings(peer(1)))])
            case "due-settings":
                reads.append(tx.getPeerIdsAndNotificationSettingsWithBehaviorTimestampLessThanOrEqualTo(n(1).int32Value).map {
                    [String($0.0.toInt64()), postgapsSettingsFields($0.1)]
                })
            case "interface":
                let pid = peer(1)
                let related = (a[3] as! [Any]).map(postgapsId)
                let state = StoredPeerChatInterfaceState(overrideChatTimestamp: nil, historyScrollMessageIndex: nil,
                    associatedMessageIds: related, data: bytes(a[4] as! String))
                if let threadId = (a[2] as? NSNumber)?.int64Value {
                    tx.setPeerChatThreadInterfaceState(pid, threadId: threadId, state: state)
                } else {
                    tx.setPeerChatInterfaceState(pid, state: state)
                }
            case "include":
                tx.updatePeerChatListInclusion(peer(1), inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: nil))
            case "related":
                let associated = postgapsId(a[2])
                tx.updatePeerCachedData(peerIds: [peer(1)]) { _, _ in
                    FixtureCachedPeerData(peerIds: [], associatedHistoryMessageId: associated)
                }
            case "index-read":
                let incoming = postgapsIndex(a[1], a[2])
                tx.resetIncomingReadStates([incoming.id.peerId: [incoming.id.namespace: .indexBased(maxIncomingReadIndex: incoming,
                    maxOutgoingReadIndex: incoming, count: n(3).int32Value, markedUnread: false)]])
            case "interactive":
                _ = tx.applyInteractiveReadMaxIndex(postgapsIndex(a[1], a[2]))
            case "unread":
                reads.append(postgapsOptional(tx.getCombinedPeerReadState(peer(1))?.count))
            case "scan":
                let pid = peer(1)
                let namespace = n(2).int32Value
                let limit = n(3).intValue
                var top: [Int32] = []
                var attributes: [[Any]] = []
                tx.scanTopMessages(peerId: pid, namespace: namespace, limit: limit) { top.append($0.id.id); return true }
                tx.scanMessageAttributes(peerId: pid, namespace: namespace, limit: limit) {
                    attributes.append([$0.id, attr($1)])
                    return true
                }
                reads.append([top, attributes] as [Any])
            default:
                fatalError("unknown Postbox gap transaction action")
            }
        }
        return reads
    })
}

private func postgapsHistory(_ op: [Any]) -> [Any] {
    let peer = postgapsPeer(op[2])
    let thread = (op[3] as? NSNumber)?.int64Value
    let location = ChatLocationInput.peer(peerId: peer, threadId: thread)
    let initialRoot = postgapsNumber(op[4]).boolValue
    let (view, _, initial) = first(box.aroundMessageOfInterestHistoryViewForChatLocation(location,
        ignoreMessagesInTimestampRange: nil, ignoreMessageIds: [], count: 10, trackHoles: false,
        topTaggedMessageIdNamespaces: [0], tag: nil, appendMessagesFromTheSameGroup: false, namespaces: .just([0]),
        orderStatistics: [], customUnreadMessageId: nil,
        additionalData: [.peerNotificationSettings(peer), .totalUnreadState], useRootInterfaceStateForThread: initialRoot))
    let anchor: Any
    switch view.anchorIndex {
    case .upperBound: anchor = "upper"
    case .lowerBound: anchor = "lower"
    case let .message(index): anchor = postgapsIdFields(index.id) + [index.timestamp]
    }
    let data: String? = initial.flatMap { $0.storedInterfaceState?.data }.map(hex)
    let related = initial?.associatedMessages.keys.sorted().map(postgapsIdFields) ?? []
    let settings = view.additionalData.compactMap { entry -> Any? in
        if case let .peerNotificationSettings(value) = entry { return postgapsSettingsFields(value) }
        return nil
    }
    return [anchor, view.topTaggedMessages.map { postgapsIdFields($0.id) }, postgapsOptional(data), related, settings]
}

private func postgapsSignal() -> [Any] {
    let events = Atomic<[String]>(value: [])
    let committed = DispatchSemaphore(value: 0)
    func record(_ event: String) { _ = events.modify { $0 + [event] } }
    let preferenceKey = key("c0")
    let signal: Signal<String, NoError> = box.transactionSignal(userInteractive: true) { subscriber, tx in
        record("body")
        tx.setPreferencesEntry(key: preferenceKey, value: PreferencesEntry(data: bytes("a0")))
        tx.afterCommit {
            record("after commit")
            committed.signal()
        }
        subscriber.putNext(observed(tx.getPreferencesEntry(key: preferenceKey)) as! String)
        subscriber.putCompletion()
        return EmptyDisposable
    }
    let subscription = signal.start(next: { record($0) }, completed: { record("completed") })
    defer { subscription.dispose() }
    guard committed.wait(timeout: .now() + 10) == .success else { fatalError("signal transaction did not commit") }
    let persisted = first(box.transaction { observed($0.getPreferencesEntry(key: preferenceKey)) })
    return [events.swap([]), persisted]
}

func postgapsProbe(_ op: [Any]) -> [Any] {
    _ = registerPostgaps
    switch op[1] as! String {
    case "tx":
        return postgapsTx(op.dropFirst(2))
    case "history":
        return postgapsHistory(op)
    case "signal":
        return postgapsSignal()
    case "load-missing":
        let peer = postgapsPeer(op[2])
        let results = Atomic<[String]>(value: [])
        let subscription = box.loadedPeerWithId(peer).start(next: { loaded in
            _ = results.modify { $0 + [String(loaded.id.toInt64())] }
        })
        defer { subscription.dispose() }
        barrier()
        let before = results.swap([])
        _ = postgapsTx(op.dropFirst(3))
        barrier()
        let after = results.swap([])
        let fresh = first(box.loadedPeerWithId(peer))
        return [before, after, String(fresh.id.toInt64())]
    default:
        fatalError("unknown Postbox gap request")
    }
}
