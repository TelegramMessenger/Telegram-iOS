#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias SpoolFields = [String: Any]

private func spoolRequire<T>(_ value: T?) throws -> T {
    guard let value else { throw CocoaError(.fileReadCorruptFile) }
    return value
}

private func spoolField<T>(_ input: SpoolFields, _ key: String) throws -> T {
    try spoolRequire(input[key] as? T)
}

private func spoolNull<T>(_ value: T?) -> Any {
    value.map { $0 as Any } ?? NSNull()
}

private func spoolPeer(_ input: SpoolFields) throws -> PeerId {
    PeerId(try spoolField(input, "peer") as Int64)
}

private func spoolWait(_ ready: () -> Bool) {
    let deadline = Date().addingTimeInterval(20)
    while !ready() && Date() < deadline {
        RunLoop.current.run(until: Date().addingTimeInterval(0.02))
    }
}

private func spoolChannel(_ id: PeerId) -> TelegramChannel {
    TelegramChannel(id: id, accessHash: .personal(77), title: "C", username: nil, photo: [], creationDate: 1, version: 1,
        participationStatus: .member, info: .group(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil,
        bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil,
        profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil,
        verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
}

private func spoolRead(_ state: MessageHistoryViewReadState?, _ peer: PeerId) -> Any {
    guard case let .peer(states) = state, let combined = states[peer] else { return NSNull() }
    for (namespace, read) in combined.states where namespace == Namespaces.Message.Cloud {
        if case let .idBased(incoming, outgoing, known, count, marked) = read {
            return [incoming, outgoing, known, count, marked ? 1 : 0] as [Any]
        }
    }
    return NSNull()
}

private func spoolSnapshot(_ view: MessageHistoryView, _ peer: PeerId) -> SpoolFields {
    let anchor: Any
    switch view.anchorIndex {
    case .lowerBound: anchor = "lower"
    case .upperBound: anchor = "upper"
    case let .message(index): anchor = index.id.id
    }
    return ["anchor": anchor, "ids": view.entries.map { $0.message.id.id }, "fixed": spoolRead(view.fixedReadStates, peer),
        "transient": spoolRead(view.transientReadStates, peer)]
}

private func spoolIncoming(_ values: [Int32]) throws -> PeerReadState {
    guard values.count == 4 else { throw CocoaError(.fileReadCorruptFile) }
    return .idBased(maxIncomingReadId: values[0], maxOutgoingReadId: values[1], maxKnownId: values[2], count: values[3],
        markedUnread: false)
}

func observeLinkedViewmoreThreads(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let steps: [SpoolFields] = try spoolField(input, "steps")
    let methods: [String] = try spoolField(input, "methods")
    var result: SpoolFields = [:]
    try host.withAccount { account, engine in
        let tracker = try spoolRequire(account.viewTracker)
        var subscriptions: [String: Disposable] = [:]
        var latest: [String: Atomic<SpoolFields?>] = [:]
        defer {
            for subscription in subscriptions.values {
                subscription.dispose()
            }
        }
        let transaction: (@escaping (Transaction) throws -> Any) throws -> Any = { body in
            let wrapped: Signal<Result<Any, Error>, NoError> = account.postbox.transaction { transaction in
                Result { try body(transaction) }
            }
            return try host.first(wrapped).get()
        }
        let watch: (SpoolFields, Signal<(MessageHistoryView, ViewUpdateType, InitialMessageHistoryData?), NoError>) throws -> Any = { step, signal in
            let name: String = try spoolField(step, "name")
            let peer = try spoolPeer(step)
            let box = Atomic<SpoolFields?>(value: nil)
            latest[name] = box
            subscriptions[name] = signal.start(next: { view, _, _ in
                if !view.isLoading {
                    _ = box.swap(spoolSnapshot(view, peer))
                }
            })
            return NSNull()
        }
        let trace: [Any] = try steps.map { step -> Any in
            let operation: String = try spoolField(step, "op")
            switch operation {
            case "peers":
                let users: [Int64] = step["users"] as? [Int64] ?? []
                let channels: [Int64] = step["channels"] as? [Int64] ?? []
                let groups: [Int64] = step["groups"] as? [Int64] ?? []
                let added = users.map { host.fixtureUser($0) as Peer }
                    + channels.map { spoolChannel(PeerId($0)) as Peer }
                    + groups.map { id in
                        TelegramGroup(id: PeerId(id), title: "G", photo: [], participantCount: 2, role: .member, membership: .Member,
                            flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 1) as Peer
                    }
                return try transaction { transaction in
                    updatePeersCustom(transaction: transaction, peers: added, update: { _, updated in updated })
                    return NSNull()
                }
            case "list":
                let peer = try spoolPeer(step)
                return try transaction { transaction in
                    transaction.updatePeerChatListInclusion(peer, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: 1))
                    return NSNull()
                }
            case "seed":
                let peer = try spoolPeer(step)
                let thread: Int64 = try spoolField(step, "thread")
                let ids: [Int32] = try spoolField(step, "ids")
                let pts = step["pts"] as? Int32
                let messages = ids.map { id -> StoreMessage in
                    var attributes: [MessageAttribute] = []
                    if let pts {
                        attributes.append(ChannelMessageStateVersionAttribute(pts: pts))
                    }
                    return StoreMessage(id: MessageId(peerId: peer, namespace: Namespaces.Message.Cloud, id: id), customStableId: nil,
                        globallyUniqueId: nil, groupingKey: nil, threadId: thread, timestamp: 1000 + id, flags: [.Incoming], tags: [],
                        globalTags: [], localTags: [], forwardInfo: nil, authorId: peer, text: "m", attributes: attributes, media: [])
                }
                return try transaction { transaction in
                    _ = transaction.addMessages(messages, location: .UpperHistoryBlock)
                    for scope in [thread, nil] as [Int64?] {
                        transaction.closeHistoryRange(peerId: peer, threadId: scope, namespace: Namespaces.Message.Cloud,
                            space: .everywhere, range: 1 ... Int32.max - 1)
                    }
                    return NSNull()
                }
            case "thread":
                let peer = try spoolPeer(step)
                let thread: Int64 = try spoolField(step, "thread")
                let read: [Int32] = try spoolField(step, "read")
                guard read.count == 4 else { throw CocoaError(.fileReadCorruptFile) }
                let data = MessageHistoryThreadData(creationDate: 1, isOwnedByMe: false, author: peer,
                    info: .init(title: "T", icon: nil, iconColor: 0), incomingUnreadCount: read[3], isMarkedUnread: false,
                    maxIncomingReadId: read[0], maxKnownMessageId: read[2], maxOutgoingReadId: read[1], isClosed: false,
                    isHidden: false, notificationSettings: TelegramPeerNotificationSettings.defaultSettings,
                    isMessageFeeRemoved: false)
                return try transaction { transaction in
                    transaction.setMessageHistoryThreadInfo(peerId: peer, threadId: thread, info: try spoolRequire(StoredMessageHistoryThreadInfo(data)))
                    return NSNull()
                }
            case "scroll":
                let peer = try spoolPeer(step)
                let thread: Int64 = try spoolField(step, "thread")
                let id: Int32 = try spoolField(step, "id")
                return try transaction { transaction in
                    let index = MessageIndex(id: MessageId(peerId: peer, namespace: Namespaces.Message.Cloud, id: id), timestamp: 1000 + id)
                    transaction.setPeerChatThreadInterfaceState(peer, threadId: thread,
                        state: StoredPeerChatInterfaceState(overrideChatTimestamp: nil, historyScrollMessageIndex: index,
                            associatedMessageIds: [], data: nil))
                    return NSNull()
                }
            case "channelState":
                let peer = try spoolPeer(step)
                let pts: Int32 = try spoolField(step, "pts")
                let invalidated: Int32 = try spoolField(step, "invalidated")
                return try transaction { transaction in
                    transaction.setPeerChatState(peer, state: ChannelState(pts: pts, invalidatedPts: invalidated, synchronizedUntilMessageId: nil))
                    return NSNull()
                }
            case "interest":
                let location = ChatLocationInput.peer(peerId: try spoolPeer(step), threadId: try spoolField(step, "thread") as Int64)
                return try watch(step, tracker.aroundMessageOfInterestHistoryViewForLocation(location, count: try spoolField(step, "count")))
            case "pinned":
                let peer = try spoolPeer(step)
                let fixed: [Int32] = try spoolField(step, "fixed")
                let location = ChatLocationInput.peer(peerId: peer, threadId: try spoolField(step, "thread") as Int64)
                let state = MessageHistoryViewReadState.peer([peer: CombinedPeerReadState(states: [(Namespaces.Message.Cloud, try spoolIncoming(fixed))])])
                return try watch(step, tracker.aroundMessageHistoryViewForLocation(location, index: .upperBound, anchorIndex: .upperBound,
                    count: try spoolField(step, "count"), fixedCombinedReadStates: state))
            case "external":
                let peer = try spoolPeer(step)
                let thread: Int64 = try spoolField(step, "thread")
                let data = MessageHistoryViewExternalInput(content: .thread(peerId: peer, id: thread, holes: [:]),
                    maxReadIncomingMessageId: nil, maxReadOutgoingMessageId: nil)
                let location = ChatLocationInput.thread(peerId: peer, threadId: thread, data: .single(data))
                return try watch(step, tracker.aroundMessageHistoryViewForLocation(location, index: .upperBound, anchorIndex: .upperBound,
                    count: try spoolField(step, "count"), fixedCombinedReadStates: nil))
            case "custom", "finished":
                let location: ChatLocationInput = operation == "custom" ? .customChatContents
                    : .peer(peerId: try spoolPeer(step), threadId: nil)
                let ids: [Int32] = try spoolField(step, "ids")
                let peer = PeerId(try spoolField(step, "author") as Int64)
                let entries = ids.map { id in
                    MessageHistoryEntry(message: Message(stableId: UInt32(id), stableVersion: 0,
                        id: MessageId(peerId: peer, namespace: Namespaces.Message.Cloud, id: id), globallyUniqueId: nil, groupingKey: nil,
                        groupInfo: nil, threadId: nil, timestamp: 1000 + id, flags: [], tags: [], globalTags: [], localTags: [],
                        customTags: [], forwardInfo: nil, author: nil, text: "m", attributes: [], media: [], peers: SimpleDictionary(),
                        associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil,
                        associatedStories: [:]), isRead: false, location: nil, monthLocation: nil,
                        attributes: MutableMessageHistoryEntryAttributes(authorIsContact: false))
                }
                let view = MessageHistoryView(tag: nil, namespaces: .all, entries: entries, holeEarlier: false, holeLater: false,
                    isLoading: false)
                let source: Signal<(MessageHistoryView, ViewUpdateType, InitialMessageHistoryData?), NoError> = .single((view, .Generic, nil))
                let shown = Atomic<[[Int32]]>(value: [])
                let completed = Atomic<Bool>(value: false)
                let disposable = tracker.wrappedMessageHistorySignal(chatLocation: location, signal: source, fixedCombinedReadStates: nil,
                    addHoleIfNeeded: false).start(next: { view, _, _ in
                        _ = shown.modify { $0 + [view.entries.map { $0.message.id.id }] }
                    }, completed: {
                        _ = completed.swap(true)
                    })
                spoolWait { completed.with { $0 } }
                disposable.dispose()
                RunLoop.current.run(until: Date().addingTimeInterval(0.3))
                return [shown.with { $0 }, completed.with { $0 }] as [Any]
            case "view":
                let name: String = try spoolField(step, "name")
                let box = try spoolRequire(latest[name])
                let expected: SpoolFields = try spoolField(step, "until")
                spoolWait { box.with { $0.map { NSDictionary(dictionary: $0).isEqual(to: expected) } ?? false } }
                return spoolNull(box.with { $0 })
            case "await":
                let method: String = try spoolField(step, "method")
                spoolWait { !engine.payloads(method).isEmpty }
                return engine.payloads(method).count
            case "dispose":
                subscriptions.removeValue(forKey: try spoolField(step, "name"))?.dispose()
                RunLoop.current.run(until: Date().addingTimeInterval(0.3))
                return NSNull()
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
        result["trace"] = trace
        result["requests"] = Dictionary(uniqueKeysWithValues: methods.map { ($0, engine.payloads($0).map { [UInt8]($0) } as Any) })
    }
    return result
}
#endif
