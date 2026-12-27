import Foundation
@testable import Postbox
import SwiftSignalKit

private final class GapPresence: PeerPresence {
    let value: Int32

    init(_ value: Int32) { self.value = value }
    init(decoder: PostboxDecoder) { self.value = decoder.decodeInt32ForKey("v", orElse: 0) }
    func encode(_ encoder: PostboxEncoder) { encoder.encodeInt32(self.value, forKey: "v") }
    func isEqual(to other: PeerPresence) -> Bool { return (other as? GapPresence)?.value == self.value }
}

private final class GapSettings: PeerNotificationSettings {
    let value: Int32
    let timestamp: Int32?

    init(_ value: Int32, timestamp: Int32? = nil) {
        self.value = value
        self.timestamp = timestamp
    }

    init(decoder: PostboxDecoder) {
        self.value = decoder.decodeInt32ForKey("v", orElse: 0)
        self.timestamp = decoder.decodeOptionalInt32ForKey("t")
    }

    func encode(_ encoder: PostboxEncoder) {
        encoder.encodeInt32(self.value, forKey: "v")
        if let timestamp {
            encoder.encodeInt32(timestamp, forKey: "t")
        }
    }

    var behavior: PeerNotificationSettingsBehavior {
        return self.timestamp.map { .reset(atTimestamp: $0, toValue: GapSettings(0)) } ?? .none
    }

    func isRemovedFromTotalUnreadCount(default defaultValue: Bool) -> Bool {
        return self.value > 0
    }

    func isEqual(to other: PeerNotificationSettings) -> Bool {
        guard let other = other as? GapSettings else {
            return false
        }
        return self.value == other.value && self.timestamp == other.timestamp
    }
}

private let registerPeerGaps: Void = {
    declareEncodable(GapPresence.self, f: { GapPresence(decoder: $0) })
    declareEncodable(GapSettings.self, f: { GapSettings(decoder: $0) })
}()

private func gapPeerId(_ value: Any) -> PeerId {
    return PeerId(value as! Int64)
}

private func gapOptional<T>(_ value: T?) -> Any {
    return value.map { $0 as Any } ?? NSNull()
}

private func gapSettings(_ value: PeerNotificationSettings?) -> Any {
    guard let value = value as? GapSettings else { return NSNull() }
    return [value.value, gapOptional(value.timestamp)] as [Any]
}

private func gapPeerMap<T, V>(_ values: [PeerId: T], _ project: (T) -> V) -> [String: V] {
    return Dictionary(uniqueKeysWithValues: values.map { (String($0.key.toInt64()), project($0.value)) })
}

private func gapPeerTransaction(_ client: Postbox, _ actions: [[Any]]) -> [Any] {
    return first(client.transaction { tx -> [Any] in
        var output: [Any] = []
        for action in actions {
            switch action[0] as! String {
            case "peer":
                let associated = (action[3] as? Int64).map(PeerId.init)
                let peer = FixturePeer(id: gapPeerId(action[1]), title: action[2] as! String,
                                       associatedPeerId: associated, associatedPeerOverridesIdentity: associated != nil)
                tx.updatePeersInternal([peer]) { _, updated in updated }
            case "current":
                let value = GapSettings(action[2] as! Int32, timestamp: action[3] as? Int32)
                tx.updateCurrentPeerNotificationSettings([gapPeerId(action[1]): value])
            case "pending":
                let value = (action[2] as? Int32).map { GapSettings($0) }
                tx.updatePendingPeerNotificationSettings(peerId: gapPeerId(action[1]), settings: value)
            case "presence":
                let value = GapPresence(action[2] as! Int32)
                tx.updatePeerPresencesInternal(presences: [gapPeerId(action[1]): value]) { _, updated in updated }
            case "seq":
                output.append(tx.externalCommitSequence())
            case "read":
                let id = gapPeerId(action[1])
                output.append([
                    gapSettings(tx.getPeerNotificationSettings(id: id)),
                    gapSettings(tx.getPendingPeerNotificationSettings(id)),
                    gapOptional((tx.getPeerPresence(peerId: id) as? GapPresence)?.value),
                ])
            case "contacts":
                tx.replaceContactPeerIds(Set(action.dropFirst().map(gapPeerId)))
            case "group":
                let group = (action[2] as? Int32).map {
                    PeerChatListInclusion.ifHasMessagesOrOneOf(groupId: PeerGroupId(rawValue: $0), pinningIndex: nil, minTimestamp: 100)
                }
                tx.updatePeerChatListInclusion(gapPeerId(action[1]), inclusion: group ?? .notIncluded)
            case "search":
                output.append(tx.searchPeers(query: action[1] as! String, predicate: nil).map { $0.peerId.toInt64() })
            case "categorySearch":
                let impl = tx.postboxImpl!
                let name = action[1] as! String
                let categories = PeerNameIndexCategories(rawValue: action[2] as! Int32)
                let tokens = (regular: stringIndexTokens(name, transliteration: .none), transliterated: Optional<[ValueBoxKey]>.none)
                let matches = impl.peerNameIndexTable.matchingPeerIds(tokens: tokens, categories: categories,
                    chatListIndexTable: impl.chatListIndexTable, contactTable: impl.contactsTable)
                output.append([matches.chats.map { $0.toInt64() }, matches.contacts.map { $0.toInt64() }])
            default:
                fatalError("unknown peer gap action")
            }
        }
        return output
    })
}

private func gapOpen(_ path: String, create: Bool) -> Postbox {
    return first(openPostbox(basePath: path, seedConfiguration: seed, encryptionParameters: encryption,
        timestampForAbsoluteTimeBasedOperations: 0, isMainProcess: create, isTemporary: !create, isReadOnly: false,
        useCopy: false, useCaches: !create, removeDatabaseOnError: create)
        |> mapToSignal { state -> Signal<Postbox, NoError> in
            switch state {
            case .error: fatalError(create ? "peer-gap fixture writer could not open" : "peer-gap fixture reader could not open")
            case .upgrading: return .complete()
            case let .postbox(client):
                return combineLatest(client.mediaBox.storageBox.totalSize(), client.mediaBox.cacheStorageBox.totalSize()) |> map { _ in client }
            }
        })
}

private final class GapPeerWatch {
    let signal: Signal<[Any], NoError>
    let events = Atomic<[[Any]]>(value: [])

    init(_ client: Postbox, ids: Set<PeerId>) {
        let settingsKey = PostboxViewKey.peerNotificationSettings(peerIds: ids)
        let presenceKey = PostboxViewKey.peerPresences(peerIds: ids)
        let pendingKey = PostboxViewKey.pendingPeerNotificationSettings
        let behaviorKey = PostboxViewKey.peerNotificationSettingsBehaviorTimestampView
        self.signal = client.combinedView(keys: [settingsKey, presenceKey, pendingKey, behaviorKey]) |> map { combined -> [Any] in
            let settings = combined.views[settingsKey] as! PeerNotificationSettingsView
            let presence = combined.views[presenceKey] as! PeerPresencesView
            let pending = combined.views[pendingKey] as! PendingPeerNotificationSettingsView
            let behavior = combined.views[behaviorKey] as! PeerNotificationSettingsBehaviorTimestampView
            return [
                settings.peerIds.map { $0.toInt64() }.sorted(),
                gapPeerMap(settings.notificationSettings) { gapSettings($0) },
                gapPeerMap(presence.presences) { ($0 as! GapPresence).value },
                gapPeerMap(pending.entries) { gapSettings($0) },
                gapOptional(behavior.earliestTimestamp),
            ]
        }
    }

    func start() -> Disposable {
        return self.signal.start(next: { sample in _ = self.events.modify { $0 + [sample] } })
    }
}

private func gapSharedViews(_ op: [Any]) -> [Any] {
    let path = directory + "/peer-gap-shared"
    precondition(!FileManager.default.fileExists(atPath: path))
    let writer = gapOpen(path, create: true)
    _ = gapPeerTransaction(writer, op[0] as! [[Any]])
    let reader = gapOpen(path, create: false)
    let ids = Set((op[1] as! [Any]).map(gapPeerId))
    let watch = GapPeerWatch(reader, ids: ids)
    let mutableViews = first(reader.transaction { tx -> [MutablePostboxView] in
        let impl = tx.postboxImpl!
        return [
            MutablePeerNotificationSettingsView(postbox: impl, peerIds: ids),
            MutablePeerPresencesView(postbox: impl, ids: ids),
            MutablePendingPeerNotificationSettingsView(postbox: impl),
            MutablePeerNotificationSettingsBehaviorTimestampView(postbox: impl),
        ]
    })
    let subscription = watch.start()
    defer { subscription.dispose() }
    _ = gapPeerTransaction(reader, [])
    var output: [Any] = [watch.events.swap([])]
    for actions in op.dropFirst(2) {
        let step = actions as! [Any]
        switch step[0] as! String {
        case "writer":
            output.append(gapPeerTransaction(writer, step[1] as! [[Any]]))
        case "reader":
            let reads = gapPeerTransaction(reader, step[1] as! [[Any]])
            _ = gapPeerTransaction(reader, [])
            output.append([reads, watch.events.swap([])] as [Any])
        case "refresh":
            output.append(first(reader.transaction { tx in
                mutableViews.map { $0.refreshDueToExternalTransaction(postbox: tx.postboxImpl!) }
            }))
        case "fresh":
            output.append(first(watch.signal))
        default:
            fatalError("unknown shared peer step")
        }
    }
    return output
}

private func gapName(_ fields: [Any]) -> PeerIndexNameRepresentation {
    switch fields[0] as! String {
    case "title":
        return .title(title: fields[1] as! String, addressNames: fields[2] as! [String])
    case "person":
        return .personName(first: fields[1] as! String, last: fields[2] as! String,
                           addressNames: fields[3] as! [String], phoneNumber: fields[4] as? String)
    default:
        fatalError("unknown peer name shape")
    }
}

private func gapNameSample(_ query: [Any]) -> [Any] {
    let name = gapName(query[0] as! [Any])
    let text = query[1] as! String
    let tokens = stringIndexTokens(text, transliteration: .none)
    return [name.isEmpty, name.indexName(.firstNameFirst), name.indexName(.lastNameFirst),
            name.matchesByTokens(text), name.matchesByTokens(tokens), matchStringIndexTokens(name.indexTokens, with: tokens)]
}

func peergapsProbe(_ op: [Any]) -> [Any] {
    _ = registerPeerGaps
    switch op[1] as! String {
    case "names":
        return op.dropFirst(2).map { gapNameSample($0 as! [Any]) }
    case "tx":
        return gapPeerTransaction(box, op.dropFirst(2).map { $0 as! [Any] })
    case "shared":
        return gapSharedViews(Array(op.dropFirst(2)))
    default:
        fatalError("unknown peer gaps operation")
    }
}
