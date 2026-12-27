import Foundation
@testable import Postbox
import SwiftSignalKit

private let viewGapEvents = Atomic<[String: [Any]]>(value: [:])
private var viewGapSubscriptions: [String: Disposable] = [:]
private var viewGapWriter: Postbox?
private var viewGapHeld: [String: (CombinedMutableView, [PostboxViewKey])] = [:]

private func viewGapPeer(_ value: Any) -> PeerId {
    PeerId((value as! NSNumber).int64Value)
}

private func viewGapKey(_ spec: [Any]) -> PostboxViewKey {
    switch spec[0] as! String {
    case "prefix":
        return .preferencesPrefix(keyPrefix: key(spec[1] as! String))
    case "exact":
        return .preferences(keys: Set((spec[1] as! [String]).map(key)))
    case "history":
        let tag: HistoryViewInputTag?
        if let custom = spec[3] as? String {
            tag = .customTag(MemoryBuffer(data: bytes(custom)), nil)
        } else {
            tag = (spec[3] as? NSNumber).map { .tag(MessageTags(rawValue: $0.uint32Value)) }
        }
        return .historyView(.init(peerId: viewGapPeer(spec[1]), threadId: spec[2] as? Int64,
            clipHoles: false, trackHoles: true, anchor: .upperBound, tag: tag,
            appendMessagesFromTheSameGroup: false, namespaces: .just([0]), count: 15))
    default:
        fatalError("unknown combined view")
    }
}

private func viewGapPreferences(_ values: [ValueBoxKey: PreferencesEntry]) -> [String: String] {
    Dictionary(uniqueKeysWithValues: values.map { (hex($0.key.getData(0, length: $0.key.length)), hex($0.value.data)) })
}

private func viewGapHistory(_ view: MessageHistoryView) -> [[Any]] {
    view.entries.map { [$0.index.id.peerId.toInt64(), $0.index.id.id, $0.message.text] }
}

private func viewGapSnapshot(_ view: CombinedView, keys: [PostboxViewKey]) -> [Any] {
    keys.map { key -> Any in
        switch view.views[key]! {
        case let view as PreferencesPrefixView: return viewGapPreferences(view.values)
        case let view as PreferencesView: return viewGapPreferences(view.values)
        case let view as MessageHistoryView: return viewGapHistory(view)
        default: fatalError("unknown combined view result")
        }
    }
}

private func viewGapHoles(_ view: MessageHistoryHolesView) -> [[Any]] {
    let rows: [[Any]] = view.entries.map { entry in
        switch entry.hole {
        case let .peer(hole):
            let range: [Int32]
            switch entry.direction {
            case let .range(start, end): range = [start.id, end.id]
            case let .aroundId(id): range = [id.id]
            }
            let space: [Any]
            switch entry.space {
            case .everywhere: space = []
            case let .tag(tag): space = [tag.rawValue]
            case let .customTag(tag, regularTag): space = [hex(tag.makeData()), regularTag?.rawValue as Any]
            }
            return [hole.peerId.toInt64(), hole.threadId as Any, range, space]
        }
    }
    return rows.map { ($0, try! JSONSerialization.data(withJSONObject: $0)) }
        .sorted { $0.1.lexicographicallyPrecedes($1.1) }
        .map { $0.0 }
}

private func viewGapType(_ type: ViewUpdateType) -> String {
    switch type {
    case .Initial, .InitialUnread: return "initial"
    case .Generic: return "generic"
    case .FillHole: return "fill"
    case .UpdateVisible: return "visible"
    }
}

private func viewGapWatch(_ label: String, spec: [Any]) -> Disposable {
    func record(_ snapshot: Any) {
        _ = viewGapEvents.modify { current in
            var next = current
            next[label, default: []].append(snapshot)
            return next
        }
    }
    switch spec[0] as! String {
    case "combined":
        let keys = (spec[1] as! [[Any]]).map(viewGapKey)
        return box.combinedView(keys: keys).start(next: { record(viewGapSnapshot($0, keys: keys)) })
    case "holes":
        return box.messageHistoryHolesView().start(next: { record(viewGapHoles($0)) })
    case "history":
        return box.aroundMessageHistoryViewForLocation(.peer(peerId: viewGapPeer(spec[1]), threadId: nil),
            anchor: .upperBound, ignoreMessagesInTimestampRange: nil, ignoreMessageIds: [],
            count: 15, clipHoles: false, fixedCombinedReadStates: nil, topTaggedMessageIdNamespaces: [],
            tag: nil, appendMessagesFromTheSameGroup: false, namespaces: .just([0]), orderStatistics: [])
            .start(next: { view, type, _ in record([viewGapType(type), viewGapHistory(view)] as [Any]) })
    case "chat":
        return box.tailChatListView(groupId: .root, count: 15, summaryComponents: .init()).start(next: { view, type in
            let rows = view.entries.compactMap { entry -> [Any]? in
                guard case let .MessageEntry(row) = entry else { return nil }
                return [row.renderedPeer.peerId.toInt64(), row.messages.first?.text as Any]
            }
            record([viewGapType(type), rows] as [Any])
        })
    case "peer":
        let peer = viewGapPeer(spec[1])
        return box.peerView(id: peer).start(next: { record(($0.peers[peer] as? FixturePeer)?.title as Any) })
    case "sync":
        return box.synchronizePeerReadStatesView().start(next: { view in
            let operations = view.operations.sorted { $0.key < $1.key }.map { peer, operation -> [Any] in
                switch operation {
                case .Validate: return [peer.toInt64(), "validate"]
                case let .Push(state, thenSync): return [peer.toInt64(), "push", state?.count as Any, thenSync]
                }
            }
            record(operations)
        })
    default:
        fatalError("unknown view subscription")
    }
}

private func viewGapOpenWriter() -> Postbox {
    first(openPostbox(basePath: directory, seedConfiguration: seed,
        encryptionParameters: encryption.withForceEncryptionIfNoSet(false),
        timestampForAbsoluteTimeBasedOperations: 0, isMainProcess: false,
        isTemporary: false, isReadOnly: false, useCopy: false, useCaches: true, removeDatabaseOnError: false)
        |> mapToSignal { state -> Signal<Postbox, NoError> in
            switch state {
            case .error: fatalError("view gap writer could not open Postbox")
            case .upgrading: return .complete()
            case let .postbox(client):
                return combineLatest(client.mediaBox.storageBox.totalSize(), client.mediaBox.cacheStorageBox.totalSize()) |> map { _ in client }
            }
        })
}

private func viewGapWrite(_ tx: Transaction, action: [Any]) {
    switch action[0] as! String {
    case "pref":
        let value = (action[2] as? String).map { PreferencesEntry(data: bytes($0)) }
        tx.setPreferencesEntry(key: key(action[1] as! String), value: value)
    case "peer":
        let peer = FixturePeer(id: viewGapPeer(action[1]), title: action[2] as! String)
        tx.updatePeersInternal([peer]) { _, updated in updated }
    case "include":
        tx.updatePeerChatListInclusion(viewGapPeer(action[1]), inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: nil))
    case "message":
        let id = MessageId(peerId: viewGapPeer(action[1]), namespace: 0, id: action[2] as! Int32)
        let message = StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil,
            threadId: nil, timestamp: action[3] as! Int32, flags: [], tags: [], globalTags: [], localTags: [],
            forwardInfo: nil, authorId: nil, text: action[4] as! String, attributes: [], media: [])
        _ = tx.addMessages([message], location: .Random)
    case "migrate":
        let sourceId = (action[2] as? NSNumber).map { MessageId(peerId: PeerId($0.int64Value), namespace: 0, id: 1) }
        tx.updatePeerCachedData(peerIds: [viewGapPeer(action[1])]) { _, _ in
            FixtureCachedPeerData(peerIds: [], associatedHistoryMessageId: sourceId)
        }
    case "validate":
        tx.setNeedsIncomingReadStateSynchronization(viewGapPeer(action[1]))
    case "push":
        tx.setNeedsIncomingReadStatePush(viewGapPeer(action[1]), thenSync: action[2] as! Bool)
    case "synced":
        tx.confirmSynchronizedIncomingReadState(viewGapPeer(action[1]))
    case "hole", "close":
        let peer = viewGapPeer(action[1])
        let thread = action[2] as? Int64
        let space: MessageHistoryHoleOperationSpace
        if let custom = action[3] as? String {
            space = .customTag(MemoryBuffer(data: bytes(custom)), nil)
        } else {
            space = (action[3] as? NSNumber).map { .tag(MessageTags(rawValue: $0.uint32Value)) } ?? .everywhere
        }
        let range = (action[4] as! Int32)...(action[5] as! Int32)
        if action[0] as! String == "hole" {
            tx.addHole(peerId: peer, threadId: thread, namespace: 0, space: space, range: range)
        } else {
            tx.closeHistoryRange(peerId: peer, threadId: thread, namespace: 0, space: space, range: range)
        }
    default:
        fatalError("unknown view transaction action")
    }
}

func viewgapsProbe(_ op: [Any]) -> [Any] {
    var reads: [Any] = []
    switch op[1] as! String {
    case "writer":
        viewGapWriter = viewGapOpenWriter()
    case "watch":
        let label = op[2] as! String
        viewGapSubscriptions.removeValue(forKey: label)?.dispose()
        viewGapSubscriptions[label] = viewGapWatch(label, spec: op[3] as! [Any])
    case "stop":
        viewGapSubscriptions.removeValue(forKey: op[2] as! String)?.dispose()
    case "tx":
        let client = op[2] as! String == "writer" ? viewGapWriter! : box
        first(client.transaction { tx in
            for action in op.dropFirst(3) {
                viewGapWrite(tx, action: action as! [Any])
            }
        })
    case "hold":
        let keys = (op[3] as! [[Any]]).map(viewGapKey)
        let held = first(box.transaction { tx -> (CombinedMutableView, [Any]) in
            let impl = tx.postboxImpl!
            let views = Dictionary(uniqueKeysWithValues: keys.map { ($0, postboxViewForKey(postbox: impl, key: $0)) })
            let held = CombinedMutableView(views: views)
            return (held, viewGapSnapshot(held.immutableView(), keys: keys))
        })
        viewGapHeld[op[2] as! String] = (held.0, keys)
        reads = held.1
    case "refresh":
        let (held, keys) = viewGapHeld[op[2] as! String]!
        reads = first(box.transaction { tx -> [Any] in
            let changed = held.refreshDueToExternalTransaction(postbox: tx.postboxImpl!)
            return [changed, viewGapSnapshot(held.immutableView(), keys: keys)]
        })
    default:
        fatalError("unknown view gaps operation")
    }
    barrier()
    return [reads, viewGapEvents.swap([:])]
}
