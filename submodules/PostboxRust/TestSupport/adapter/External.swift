import Foundation
import Postbox
import SwiftSignalKit

private struct ExternalWatch {
    let handle: String
    let values: Atomic<[Any]>
    var subscription: Disposable?
}

private var externalHandles: [String: Postbox] = [:]
private var externalWatches: [String: ExternalWatch] = [:]

private func externalOpen() -> Postbox {
    first(openPostbox(basePath: directory + "/external", seedConfiguration: seed,
                      encryptionParameters: encryption.withForceEncryptionIfNoSet(false),
                      timestampForAbsoluteTimeBasedOperations: 0, isMainProcess: false,
                      isTemporary: true, isReadOnly: false, useCopy: false, useCaches: true,
                      removeDatabaseOnError: false)
          |> mapToSignal { state -> Signal<Postbox, NoError> in
        switch state {
        case .error: fatalError("external Postbox open failed")
        case .upgrading: return .complete()
        case let .postbox(client):
            return combineLatest(client.mediaBox.storageBox.totalSize(), client.mediaBox.cacheStorageBox.totalSize()) |> map { _ in client }
        }
    })
}

private func externalNoticeKey(_ namespace: Any, _ name: Any) -> NoticeEntryKey {
    NoticeEntryKey(namespace: key(namespace as! String), key: key(name as! String))
}

private func externalMessageId(_ fields: Any) -> MessageId {
    let values = fields as! [Any]
    return MessageId(peerId: PeerId(Int64(values[0] as! String)!),
                     namespace: (values[1] as! NSNumber).int32Value, id: (values[2] as! NSNumber).int32Value)
}

private func externalMessageIds(_ ids: [MessageId]) -> [[Any]] {
    ids.sorted().map { [String($0.peerId.toInt64()), $0.namespace, $0.id] }
}

private func externalPreferenceValues(_ view: PreferencesView) -> [String: String] {
    Dictionary(uniqueKeysWithValues: view.values.map { ($0.key.description, hex($0.value.data)) })
}

private func monitoredCounter(_ raw: Any) -> MessageCounterKey {
    MessageCounterKey(peerId: PeerId((raw as! NSNumber).int64Value), threadId: nil, kind: MessageCounterKind(rawValue: 1))
}

private func externalWatch(_ name: String, on handle: String, config: [Any]) {
    externalWatches[name]?.subscription?.dispose()
    let client = externalHandles[handle]!
    let values = Atomic<[Any]>(value: [])
    func record(_ sample: Any) {
        _ = values.modify { $0 + [sample] }
    }
    let subscription: Disposable
    switch config[0] as! String {
    case "counter":
        let counter = monitoredCounter(config[1])
        let key = PostboxViewKey.messageCounterStats(keys: [counter])
        subscription = client.combinedView(keys: [key]).start(next: { view in
            let stats = (view.views[key] as! MessageCounterStatsView).stats[counter]
            if let stats { record([stats.count, stats.knownMembers, stats.confirmed] as [Any]) }
            else { record(NSNull()) }
        })
    case "timeout":
        let key = PostboxViewKey.peerTimeoutAttributes
        subscription = client.combinedView(keys: [key]).start(next: { view in
            let value = (view.views[key] as! PeerTimeoutAttributesView).minValue
            if let value { record([String(value.peerId.toInt64()),value.timestamp] as [Any]) }
            else { record(NSNull()) }
        })
    case "unsent":
        subscription = client.unsentMessageIdsView().start(next: { view in
            record(externalMessageIds(Array(view.ids)))
        })
    case "preferences":
        let keys = (config[1] as! [String]).map(key)
        subscription = client.preferencesView(keys: keys).start(next: { record(externalPreferenceValues($0)) })
    case "combined":
        let preferences = PostboxViewKey.preferences(keys: Set((config[1] as! [String]).map(key)))
        let notice = PostboxViewKey.notice(key: externalNoticeKey(config[2], config[3]))
        subscription = client.combinedView(keys: [preferences, notice]).start(next: { view in
            let values = externalPreferenceValues(view.views[preferences] as! PreferencesView)
            let entry = (view.views[notice] as! LocalNoticeEntryView).value
            record([values, entry.map { hex($0.data) as Any } ?? NSNull()] as [Any])
        })
    default: fatalError("unknown external Postbox view")
    }
    externalWatches[name] = ExternalWatch(handle: handle, values: values, subscription: subscription)
    first(client.transaction { _ in () })
}

private func externalTransaction(_ client: Postbox, _ actions: [[Any]]) -> [Any] {
    first(client.transaction { tx -> [Any] in
        var reads: [Any] = []
        for action in actions {
            switch action[0] as! String {
            case "counter":
                tx.resetMessageCounter(monitoredCounter(action[1]), holeUpperBound: 50, count: (action[2] as! NSNumber).int32Value, confirmed: action[3] as! Bool, answerMessageIds: [])
            case "timeout":
                _ = registerTimingFixtures
                let peer = TimingPeer(id: PeerId((action[1] as! NSNumber).int64Value), timeout: (action[2] as? NSNumber)?.uint32Value)
                tx.updatePeersInternal([peer], update: { _, updated in updated })
            case "sequence": reads.append(String(tx.externalCommitSequence()))
            case "put":
                let entry = (action[2] as? String).map { PreferencesEntry(data: bytes($0)) }
                tx.setPreferencesEntry(key: key(action[1] as! String), value: entry)
            case "get": reads.append(observed(tx.getPreferencesEntry(key: key(action[1] as! String))))
            case "keychain":
                reads.append(tx.keychainEntryForKey(action[1] as! String).map { hex($0) as Any } ?? NSNull())
            case "putKeychain": tx.setKeychainEntry(bytes(action[2] as! String), forKey: action[1] as! String)
            case "putNotice":
                let entry = (action[3] as? String).map { CodableEntry(data: bytes($0)) }
                tx.setNoticeEntry(key: externalNoticeKey(action[1], action[2]), value: entry)
            case "notices":
                reads.append(Dictionary(uniqueKeysWithValues: tx.getAllNoticeEntries().map { ($0.key.description, hex($0.value.data)) }))
            case "addMessage":
                let id = externalMessageId(action[1])
                let flags: StoreMessageFlags = action[2] as! Bool ? [.Unsent] : []
                let message = StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil,
                                           threadId: nil, timestamp: 1000 + id.id, flags: flags, tags: [],
                                           globalTags: [], localTags: [], forwardInfo: nil, authorId: nil,
                                           text: "external fixture", attributes: [], media: [])
                _ = tx.addMessages([message], location: .Random)
            case "deleteMessage": tx.deleteMessages([externalMessageId(action[1])], forEachMedia: nil)
            case "messageExists": reads.append(tx.messageExists(id: externalMessageId(action[1])))
            case "recentlyDeleted": reads.append(tx.wasMessageDeletedRecently(externalMessageId(action[1])))
            case "outbox": reads.append(externalMessageIds(tx.getAllUnsentAndFailedMessageIds()))
            default: fatalError("unknown external Postbox transaction action")
            }
        }
        return reads
    })
}

func externalProbe(_ op: [Any]) -> [Any] {
    switch op[1] as! String {
    case "open":
        let handle = op[2] as! String
        precondition(externalHandles[handle] == nil)
        externalHandles[handle] = externalOpen()
    case "close":
        let handle = op[2] as! String
        for name in externalWatches.keys.filter({ externalWatches[$0]?.handle == handle }) {
            externalWatches[name]?.subscription?.dispose()
            externalWatches[name]?.subscription = nil
        }
        let client = externalHandles.removeValue(forKey: handle)!
        first(client.transaction { _ in () })
    case "watch":
        externalWatch(op[2] as! String, on: op[3] as! String, config: op[4] as! [Any])
    case "unwatch":
        let name = op[2] as! String
        let watch = externalWatches[name]!
        watch.subscription?.dispose()
        externalWatches[name]?.subscription = nil
        first(externalHandles[watch.handle]!.transaction { _ in () })
    case "drain":
        return op.dropFirst(2).map { externalWatches[$0 as! String]!.values.swap([]) }
    case "tx":
        return externalTransaction(externalHandles[op[2] as! String]!, op.dropFirst(3).map { $0 as! [Any] })
    default: fatalError("unknown external Postbox operation")
    }
    return []
}
