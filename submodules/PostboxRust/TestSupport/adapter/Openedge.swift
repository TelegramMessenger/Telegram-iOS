import Foundation
@testable import Postbox
import SwiftSignalKit

private final class OpenedgeMedia: Media {
    let keepsPending: Bool
    var id: MediaId? { nil }
    var peerIds: [PeerId] { [] }

    init(_ keepsPending: Bool) { self.keepsPending = keepsPending }
    init(decoder: PostboxDecoder) { keepsPending = decoder.decodeBoolForKey("p", orElse: false) }
    func encode(_ encoder: PostboxEncoder) { encoder.encodeBool(keepsPending, forKey: "p") }
    func preventsAutomaticMessageSendingFailure() -> Bool { keepsPending }
    func isEqual(to other: Media) -> Bool { (other as? OpenedgeMedia)?.keepsPending == keepsPending }
    func isSemanticallyEqual(to other: Media) -> Bool { isEqual(to: other) }
}

private let registerOpenedge: Void = {
    declareEncodable(OpenedgeMedia.self, f: { OpenedgeMedia(decoder: $0) })
}()

private let openedgeSeed = SeedConfiguration(
    globalMessageIdsPeerIdNamespaces: [], initializeChatListWithHole: (nil, nil),
    messageHoles: [:], upgradedMessageHoles: [:], messageThreadHoles: { _, _ in nil },
    existingMessageTags: [], messageTagsWithSummary: [], existingGlobalMessageTags: [],
    peerNamespacesRequiringMessageTextIndex: [], peerSummaryCounterTags: { _, _ in PeerSummaryCounterTags(rawValue: 1) },
    peerSummaryIsThreadBased: { _, _ in (false, false) }, additionalChatListIndexNamespace: nil,
    messageNamespacesRequiringGroupStatsValidation: [], defaultMessageNamespaceReadStates: [:],
    chatMessagesNamespaces: [0], getGlobalNotificationSettings: { _ in nil },
    defaultGlobalNotificationSettings: PostboxGlobalNotificationSettings(defaultIncludePeer: { _ in true }),
    mergeMessageAttributes: { _, _, _, _ in }, decodeMessageThreadInfo: { _ in nil },
    decodeAutoremoveTimeout: { _ in nil }, decodeDisplayPeerAsRegularChat: { _ in false },
    isPeerUpgradeMessage: { _ in false }, automaticThreadIndexInfo: { _, _ in nil },
    customTagsFromAttributes: { _ in [] }, displaySavedMessagesAsTopicListPreferencesKey: ValueBoxKey("topics")
)

private let openedgeQueue = Queue(name: "PostboxConformance.OpenedgeFixture")
private var openedgeClient: Postbox?
private let openedgeTag = PeerSummaryCounterTags(rawValue: 1)
private var openedgePath: String { directory + "/openedge" }

private func openedgeInt(_ value: Any) -> Int32 { (value as! NSNumber).int32Value }
private func openedgeOptional<T>(_ value: T?) -> Any { value.map { $0 as Any } ?? NSNull() }
private func openedgeMessage(_ number: Int32) -> MessageId { MessageId(peerId: PeerId(42), namespace: 0, id: number) }

private func openedgeConnect(clock: Int32, temporary: Bool, useCaches: Bool) {
    precondition(openedgeClient == nil)
    openedgeClient = first(openPostbox(basePath: openedgePath, seedConfiguration: openedgeSeed,
        encryptionParameters: encryption, timestampForAbsoluteTimeBasedOperations: clock,
        isMainProcess: true, isTemporary: temporary, isReadOnly: false, useCopy: false,
        useCaches: useCaches, removeDatabaseOnError: !temporary)
        |> mapToSignal { update -> Signal<Postbox, NoError> in
            switch update {
            case .error: fatalError("synthetic startup fixture did not open")
            case .upgrading: return .complete()
            case let .postbox(postbox):
                return combineLatest(postbox.mediaBox.storageBox.totalSize(), postbox.mediaBox.cacheStorageBox.totalSize())
                    |> map { _ in postbox }
            }
        })
    first(openedgeClient!.transaction { _ in () })
}

private func openedgeForwardFields(_ info: MessageForwardInfo) -> [Any] {
    [openedgeOptional(info.author?.id.toInt64()), openedgeOptional(info.source?.id.toInt64()),
        openedgeOptional(info.sourceMessageId?.id), info.date, openedgeOptional(info.authorSignature),
        openedgeOptional(info.psaType), info.flags.rawValue]
}

private func openedgeMessageFields(_ message: Message) -> [Any] {
    [message.timestamp, message.flags.contains(.Unsent), message.flags.contains(.Sending), message.flags.contains(.Failed),
        openedgeOptional(message.author?.id.toInt64()), openedgeOptional(message.forwardInfo.map(openedgeForwardFields)),
        message.media.map { ($0 as! OpenedgeMedia).keepsPending }]
}

private func openedgeBadge(_ state: ChatListTotalUnreadState) -> [Int32] {
    [state.count(for: .raw, in: .messages, with: openedgeTag), state.count(for: .raw, in: .chats, with: openedgeTag),
        state.count(for: .filtered, in: .messages, with: openedgeTag), state.count(for: .filtered, in: .chats, with: openedgeTag)]
}

private func openedgeRaw(_ poison: Bool) -> [Any] {
    precondition(openedgeClient == nil)
    var rows: [Any] = []
    openedgeQueue.sync {
        let db = SqliteValueBox(basePath: openedgePath + "/db", queue: openedgeQueue,
            isTemporary: false, isReadOnly: false, useCaches: false, removeDatabaseOnError: false,
            encryptionParameters: encryption, upgradeProgress: { _ in })!
        defer { db.internalClose() }
        let metadata = MessageHistoryMetadataTable(valueBox: db, table: MessageHistoryMetadataTable.tableSpec(10), useCaches: false)
        let summaries = GroupMessageStatsTable(valueBox: db, table: GroupMessageStatsTable.tableSpec(58), useCaches: false)
        db.begin()
        if poison {
            metadata.setShouldReindexUnreadCounts(value: true)
            for (group, count) in [(PeerGroupId.root, Int32(80)), (PeerGroupId.group(1), Int32(90))] {
                let badge = ChatListTotalUnreadCounters(messageCount: count, chatCount: 8)
                metadata.setTotalUnreadState(groupId: group, state: ChatListTotalUnreadState(
                    absoluteCounters: [openedgeTag: badge], filteredCounters: [openedgeTag: badge]))
                summaries.set(groupId: group, summary: PeerGroupUnreadCountersCombinedSummary(
                    namespaces: [0: .init(all: .init(messageCount: count, chatCount: 8))]))
            }
            metadata.beforeCommit()
            summaries.beforeCommit()
        } else {
            rows.append(metadata.shouldReindexUnreadCounts())
            for group in [PeerGroupId.root, .group(1)] {
                let summary = summaries.get(groupId: group).namespaces[0]?.all
                rows.append([openedgeBadge(metadata.getTotalUnreadState(groupId: group)),
                    [summary?.messageCount ?? 0, summary?.chatCount ?? 0]])
            }
        }
        db.commit()
    }
    return rows
}

private func openedgeTransaction(_ actions: ArraySlice<Any>) -> [Any] {
    first(openedgeClient!.transaction { tx -> [Any] in
        var result: [Any] = []
        for raw in actions {
            let a = raw as! [Any]
            switch a[0] as! String {
            case "peers":
                tx.updatePeersInternal(a.dropFirst().map {
                    let id = openedgeInt($0)
                    return FixturePeer(id: PeerId(Int64(id)), title: String(id))
                }) { _, new in new }
            case "pending":
                let forward: StoreMessageForwardInfo?
                if (a[3] as! NSNumber).boolValue {
                    forward = StoreMessageForwardInfo(authorId: PeerId(51), sourceId: PeerId(52),
                        sourceMessageId: MessageId(peerId: PeerId(52), namespace: 0, id: 900), date: 7,
                        authorSignature: "fixture signature", psaType: "fixture PSA", flags: [.isImported])
                } else {
                    forward = nil
                }
                let media = (a[4] as! [Bool]).map(OpenedgeMedia.init)
                let message = StoreMessage(id: openedgeMessage(openedgeInt(a[1])), customStableId: nil, globallyUniqueId: nil,
                    groupingKey: nil, threadId: nil, timestamp: openedgeInt(a[2]), flags: [.Unsent, .Sending], tags: [],
                    globalTags: [], localTags: [], forwardInfo: forward, authorId: PeerId(53),
                    text: "pending fixture", attributes: [], media: media)
                _ = tx.addMessages([message], location: .Random)
            case "message":
                result.append(openedgeOptional(tx.getMessage(openedgeMessage(openedgeInt(a[1]))).map(openedgeMessageFields)))
            case "unread-chat":
                let peer = PeerId(Int64(openedgeInt(a[1])))
                let group = PeerGroupId(rawValue: openedgeInt(a[2]))
                let message = StoreMessage(id: MessageId(peerId: peer, namespace: 0, id: 1), customStableId: nil,
                    globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 10, flags: [], tags: [],
                    globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "badge fixture", attributes: [], media: [])
                _ = tx.addMessages([message], location: .Random)
                tx.updatePeerChatListInclusion(peer, inclusion: .ifHasMessagesOrOneOf(groupId: group, pinningIndex: nil, minTimestamp: nil))
                tx.resetIncomingReadStates([peer: [0: .idBased(maxIncomingReadId: 0, maxOutgoingReadId: 0,
                    maxKnownId: 1, count: openedgeInt(a[3]), markedUnread: false)]])
            case "clear-badge":
                tx.postboxImpl!.messageHistoryMetadataTable.setTotalUnreadState(groupId: PeerGroupId(rawValue: openedgeInt(a[1])),
                    state: .init(absoluteCounters: [:], filteredCounters: [:]))
            case "mark-read":
                tx.resetIncomingReadStates([PeerId(Int64(openedgeInt(a[1]))): [0: .idBased(maxIncomingReadId: 1,
                    maxOutgoingReadId: 0, maxKnownId: 1, count: 0, markedUnread: false)]])
            case "badge":
                result.append(openedgeBadge(tx.getTotalUnreadState(groupId: PeerGroupId(rawValue: openedgeInt(a[1])))))
            default:
                fatalError("unknown synthetic startup action")
            }
        }
        return result
    })
}

func openedgeProbe(_ op: [Any]) -> [Any] {
    _ = registerOpenedge
    switch op[1] as! String {
    case "connect":
        openedgeConnect(clock: openedgeInt(op[2]), temporary: op[3] as! Bool, useCaches: op[4] as! Bool)
        return []
    case "disconnect":
        openedgeClient = nil
        Postbox.sharedQueue.sync {}
        return []
    case "reindex-fixture":
        return openedgeRaw(true)
    case "reindex-state":
        return openedgeRaw(false)
    case "tx":
        return openedgeTransaction(op.dropFirst(2))
    default:
        fatalError("unknown startup fixture request")
    }
}
