import Foundation
import Postbox
import SwiftSignalKit

private func identityPeerId(_ value: Any?) -> PeerId? {
    return (value as? NSNumber).map { PeerId($0.int64Value) }
}

private func identityOptional<T>(_ value: T?) -> Any {
    return value.map { $0 as Any } ?? NSNull()
}

private final class IdentityPeer: Peer {
    let id: PeerId
    let title: String
    let lastName: String?
    let aliases: [String]
    let phone: String?
    let associatedPeerId: PeerId?
    let associatedPeerOverridesIdentity: Bool
    let additionalAssociatedPeerId: PeerId?
    let containerPeerId: PeerId?
    let notificationSettingsPeerId: PeerId?
    var associatedMediaIds: [MediaId]? { return nil }
    var timeoutAttribute: UInt32? { return nil }

    init(_ fields: [String: Any]) {
        self.id = identityPeerId(fields["id"])!
        self.title = fields["title"] as! String
        self.lastName = fields["last"] as? String
        self.aliases = fields["aliases"] as? [String] ?? []
        self.phone = fields["phone"] as? String
        self.associatedPeerId = identityPeerId(fields["associated"])
        self.associatedPeerOverridesIdentity = fields["overrides"] as? Bool ?? false
        self.additionalAssociatedPeerId = identityPeerId(fields["additional"])
        self.containerPeerId = identityPeerId(fields["container"])
        self.notificationSettingsPeerId = identityPeerId(fields["notificationPeer"])
    }

    init(decoder: PostboxDecoder) {
        self.id = PeerId(decoder.decodeInt64ForKey("i", orElse: 0))
        self.title = decoder.decodeStringForKey("n", orElse: "")
        self.lastName = decoder.decodeOptionalStringForKey("l")
        self.aliases = decoder.decodeStringArrayForKey("a")
        self.phone = decoder.decodeOptionalStringForKey("p")
        self.associatedPeerId = decoder.decodeOptionalInt64ForKey("a1").map(PeerId.init)
        self.associatedPeerOverridesIdentity = decoder.decodeBoolForKey("o", orElse: false)
        self.additionalAssociatedPeerId = decoder.decodeOptionalInt64ForKey("a2").map(PeerId.init)
        self.containerPeerId = decoder.decodeOptionalInt64ForKey("c").map(PeerId.init)
        self.notificationSettingsPeerId = decoder.decodeOptionalInt64ForKey("s").map(PeerId.init)
    }

    func encode(_ encoder: PostboxEncoder) {
        encoder.encodeInt64(self.id.toInt64(), forKey: "i")
        encoder.encodeString(self.title, forKey: "n")
        encoder.encodeStringArray(self.aliases, forKey: "a")
        encoder.encodeBool(self.associatedPeerOverridesIdentity, forKey: "o")
        if let lastName { encoder.encodeString(lastName, forKey: "l") }
        if let phone { encoder.encodeString(phone, forKey: "p") }
        if let associatedPeerId { encoder.encodeInt64(associatedPeerId.toInt64(), forKey: "a1") }
        if let additionalAssociatedPeerId { encoder.encodeInt64(additionalAssociatedPeerId.toInt64(), forKey: "a2") }
        if let containerPeerId { encoder.encodeInt64(containerPeerId.toInt64(), forKey: "c") }
        if let notificationSettingsPeerId { encoder.encodeInt64(notificationSettingsPeerId.toInt64(), forKey: "s") }
    }

    var indexName: PeerIndexNameRepresentation {
        if let lastName {
            return .personName(first: self.title, last: lastName, addressNames: self.aliases, phoneNumber: self.phone)
        }
        return .title(title: self.title, addressNames: self.aliases)
    }

    func isEqual(_ other: Peer) -> Bool {
        guard let other = other as? IdentityPeer else { return false }
        return other.id == self.id && other.indexName == self.indexName
            && other.associatedPeerId == self.associatedPeerId && other.additionalAssociatedPeerId == self.additionalAssociatedPeerId
            && other.containerPeerId == self.containerPeerId && other.associatedPeerOverridesIdentity == self.associatedPeerOverridesIdentity
            && other.notificationSettingsPeerId == self.notificationSettingsPeerId
    }
}

private final class IdentityCache: CachedPeerData {
    let peerIds: Set<PeerId>
    let messageIds: Set<MessageId>
    var associatedHistoryMessageId: MessageId? { return nil }

    init(peers: [PeerId], messages: [MessageId]) {
        self.peerIds = Set(peers)
        self.messageIds = Set(messages)
    }

    init(decoder: PostboxDecoder) {
        self.peerIds = Set(decoder.decodeInt64ArrayForKey("p").map(PeerId.init))
        let pairs = decoder.decodeInt64ArrayForKey("m")
        self.messageIds = Set(stride(from: 0, to: pairs.count, by: 2).map {
            MessageId(peerId: PeerId(pairs[$0]), namespace: 0, id: Int32(pairs[$0 + 1]))
        })
    }

    func encode(_ encoder: PostboxEncoder) {
        encoder.encodeInt64Array(self.peerIds.map { $0.toInt64() }.sorted(), forKey: "p")
        let pairs = self.messageIds.sorted().flatMap { [$0.peerId.toInt64(), Int64($0.id)] }
        encoder.encodeInt64Array(pairs, forKey: "m")
    }

    func isEqual(to other: CachedPeerData) -> Bool {
        return self.peerIds == other.peerIds && self.messageIds == other.messageIds
    }
}

private final class IdentitySettings: PeerNotificationSettings {
    let value: Int32

    init(_ value: Int32) { self.value = value }
    init(decoder: PostboxDecoder) { self.value = decoder.decodeInt32ForKey("i", orElse: 0) }
    func encode(_ encoder: PostboxEncoder) { encoder.encodeInt32(self.value, forKey: "i") }
    func isRemovedFromTotalUnreadCount(default defaultValue: Bool) -> Bool { self.value > 0 }
    var behavior: PeerNotificationSettingsBehavior { return .none }
    func isEqual(to other: PeerNotificationSettings) -> Bool { return (other as? IdentitySettings)?.value == self.value }
}

private final class IdentityPresence: PeerPresence {
    let value: Int32

    init(_ value: Int32) { self.value = value }
    init(decoder: PostboxDecoder) { self.value = decoder.decodeInt32ForKey("i", orElse: 0) }
    func encode(_ encoder: PostboxEncoder) { encoder.encodeInt32(self.value, forKey: "i") }
    func isEqual(to other: PeerPresence) -> Bool { return (other as? IdentityPresence)?.value == self.value }
}

private let identityRegister: Void = {
    declareEncodable(IdentityPeer.self, f: { IdentityPeer(decoder: $0) })
    declareEncodable(IdentityCache.self, f: { IdentityCache(decoder: $0) })
    declareEncodable(IdentitySettings.self, f: { IdentitySettings(decoder: $0) })
    declareEncodable(IdentityPresence.self, f: { IdentityPresence(decoder: $0) })
}()

private func identityMessageId(_ fields: [Any]) -> MessageId {
    return MessageId(peerId: identityPeerId(fields[0])!, namespace: 0, id: fields[1] as! Int32)
}

private func identitySettings(_ settings: PeerNotificationSettings?) -> Any {
    return identityOptional((settings as? IdentitySettings)?.value)
}

private func identityCached(_ cache: CachedPeerData?) -> Any {
    guard let cache else { return NSNull() }
    return [cache.peerIds.map { $0.toInt64() }.sorted(), cache.messageIds.sorted().map { [$0.peerId.toInt64(), Int64($0.id)] }] as [Any]
}

private func identityStats(_ stats: PeerStoryStats?) -> Any {
    guard let stats else { return NSNull() }
    return [stats.totalCount, stats.unseenCount, stats.hasUnseenCloseFriends, stats.hasLiveItems] as [Any]
}

private func identityMessages(_ messages: [MessageId: Message]) -> [String: String] {
    return Dictionary(uniqueKeysWithValues: messages.map { ("\($0.key.peerId.toInt64()):\($0.key.id)", $0.value.text) })
}

private func identityObservation(_ view: PostboxView) -> Any {
    switch view {
    case let view as PeerView:
        return [
            "peers": Dictionary(uniqueKeysWithValues: view.peers.map { (String($0.key.toInt64()), ($0.value as! IdentityPeer).title) }),
            "presence": Dictionary(uniqueKeysWithValues: view.peerPresences.map { (String($0.key.toInt64()), ($0.value as! IdentityPresence).value) }),
            "cached": identityCached(view.cachedData),
            "associated": Dictionary(uniqueKeysWithValues: view.associatedCachedData.map { (String($0.key.toInt64()), identityCached($0.value)) }),
            "messages": identityMessages(view.messages),
            "contact": view.peerIsContact,
            "group": identityOptional(view.groupId?.rawValue),
            "settings": identitySettings(view.notificationSettings),
            "stories": identityStats(view.storyStats),
            "memberStories": Dictionary(uniqueKeysWithValues: view.memberStoryStats.map { (String($0.key.toInt64()), identityStats($0.value)) }),
        ] as [String: Any]
    case let view as CachedPeerDataView:
        return [identityCached(view.cachedPeerData), identityMessages(view.associatedMessages)] as [Any]
    case let view as BasicPeerView:
        return [view.isContact, identityOptional(view.groupId?.rawValue), identitySettings(view.notificationSettings)] as [Any]
    default:
        fatalError("unknown peer identity view")
    }
}

private func identityRows(_ rendered: [RenderedPeer]) -> [[Any]] {
    return rendered.map { peer in
        [peer.peerId.toInt64(), peer.peers.map { $0.0.toInt64() }.sorted()] as [Any]
    }
}

private func identityPredicate(_ options: [String: Any]?) -> ChatListFilterPredicate? {
    guard let options else { return nil }
    let include = Set((options["include"] as? [Int64] ?? []).map(PeerId.init))
    let exclude = Set((options["exclude"] as? [Int64] ?? []).map(PeerId.init))
    let pinned = (options["pinned"] as? [Int64] ?? []).map(PeerId.init)
    let groups = (options["groups"] as? [Int32] ?? []).map(PeerGroupId.init(rawValue:))
    return ChatListFilterPredicate(includePeerIds: include, excludePeerIds: exclude, pinnedPeerIds: pinned,
                                   messageCounterKind: nil, includeAdditionalPeerGroupIds: groups) { _, muted, unread, contact, _ in
        (!((options["unmuted"] as? Bool) ?? false) || !muted)
            && (!((options["unread"] as? Bool) ?? false) || unread)
            && (!((options["contact"] as? Bool) ?? false) || contact)
    }
}

private func identityTransactions(_ actions: [[Any]]) -> [Any] {
    return first(box.transaction { tx -> [Any] in
        var reads: [Any] = []
        for a in actions {
            switch a[0] as! String {
            case "peer":
                tx.updatePeersInternal([IdentityPeer(a[1] as! [String: Any])]) { _, incoming in incoming }
            case "contacts":
                tx.replaceContactPeerIds(Set(a.dropFirst().map { identityPeerId($0)! }))
            case "presence":
                let data = IdentityPresence(a[2] as! Int32)
                tx.updatePeerPresencesInternal(presences: [identityPeerId(a[1])!: data]) { _, incoming in incoming }
            case "group":
                let group = (a[2] as? Int32).map { PeerChatListInclusion.ifHasMessagesOrOneOf(groupId: PeerGroupId(rawValue: $0), pinningIndex: nil, minTimestamp: a[3] as? Int32) }
                tx.updatePeerChatListInclusion(identityPeerId(a[1])!, inclusion: group ?? .notIncluded)
            case "cached":
                let cache = IdentityCache(peers: (a[2] as! [Any]).map { identityPeerId($0)! },
                                          messages: (a[3] as! [[Any]]).map(identityMessageId))
                tx.updatePeerCachedData(peerIds: [identityPeerId(a[1])!]) { _, _ in cache }
            case "message":
                let id = identityMessageId(Array(a[1...2]))
                let message = StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil,
                    threadId: a.count > 4 ? a[4] as? Int64 : nil, timestamp: 100 + id.id, flags: [], tags: [],
                    globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: a[3] as! String, attributes: [], media: [])
                _ = tx.addMessages([message], location: .Random)
            case "delete":
                tx.deleteMessages([identityMessageId(Array(a[1...2]))], forEachMedia: nil)
            case "current":
                tx.updateCurrentPeerNotificationSettings([identityPeerId(a[1])!: IdentitySettings(a[2] as! Int32)])
            case "pending":
                tx.updatePendingPeerNotificationSettings(peerId: identityPeerId(a[1])!, settings: (a[2] as? Int32).map(IdentitySettings.init))
            case "resetSettings":
                tx.resetAllPeerNotificationSettings(IdentitySettings(a[1] as! Int32))
            case "settings":
                let id = identityPeerId(a[1])!
                reads.append([identitySettings(tx.getPeerNotificationSettings(id: id)), identitySettings(tx.getPendingPeerNotificationSettings(id))])
            case "unread":
                let state = PeerReadState.idBased(maxIncomingReadId: 0, maxOutgoingReadId: 0, maxKnownId: 0, count: a[2] as! Int32, markedUnread: false)
                tx.resetIncomingReadStates([identityPeerId(a[1])!: [0: state]])
            case "inexactStory":
                tx.setStoryItemsInexactMaxId(peerId: identityPeerId(a[1])!, id: a[2] as! Int32, hasLiveItems: a[3] as! Bool)
            case "clearStory":
                tx.clearStoryItemsInexactMaxId(peerId: identityPeerId(a[1])!)
            case "seenStory":
                let state = (a[2] as? Int32).map { StoredStoryPeerState(entry: CodableEntry(data: Data([0])), maxSeenId: $0) }
                tx.setPeerStoryState(peerId: identityPeerId(a[1])!, state: state)
            case "search":
                let rows = tx.searchPeers(query: a[1] as! String, predicate: identityPredicate(a[2] as? [String: Any]))
                reads.append(identityRows(rows))
            case "topic":
                let owner = identityPeerId(a[1])!
                let thread = a[2] as! Int64
                tx.setMessageHistoryThreadInfo(peerId: owner, threadId: thread, info: StoredMessageHistoryThreadInfo(
                    data: CodableEntry(data: Data([0])), summary: .init(totalUnreadCount: 0, isMarkedUnread: false, mutedUntil: nil, maxOutgoingReadId: 0)))
            case "searchSub":
                var names: [PeerId: [PeerIndexNameRepresentation]] = [:]
                for (id, titles) in a[3] as! [String: [String]] {
                    names[PeerId(Int64(id)!)] = titles.map { .title(title: $0, addressNames: []) }
                }
                reads.append(tx.searchSubPeers(peerId: identityPeerId(a[1])!, query: a[2] as! String, indexNameMapping: names).map { $0.id.toInt64() })
            default:
                fatalError("unknown identity transaction")
            }
        }
        return reads
    })
}

func identityProbe(_ op: [Any]) -> [Any] {
    _ = identityRegister
    switch op[1] as! String {
    case "tx":
        return identityTransactions(op.dropFirst(2).map { $0 as! [Any] })
    case "watch":
        let selectors = op[2] as! [[Any]]
        let keys: [PostboxViewKey] = selectors.map {
            let id = identityPeerId($0[1])!
            switch $0[0] as! String {
            case "peer": return .peer(peerId: id, components: .all)
            case "cache": return .cachedPeerData(peerId: id)
            case "cacheMessages": return .cachedPeerDataWithMessages(peerId: id)
            case "basic": return .basicPeer(id)
            default: fatalError("unknown identity selector")
            }
        }
        let updates = Atomic<[[Any]]>(value: [])
        let subscription = box.combinedView(keys: keys).start(next: { view in
            let rows = keys.map { identityObservation(view.views[$0]!) }
            _ = updates.modify { $0 + [rows] }
        })
        defer { subscription.dispose() }
        barrier()
        var output: [Any] = [updates.swap([])]
        for transaction in op.dropFirst(3) {
            let reads = identityTransactions(transaction as! [[Any]])
            barrier()
            output.append([reads, updates.swap([])])
        }
        return output
    default:
        fatalError("unknown identity operation")
    }
}
