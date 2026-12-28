#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private func z3aHolePeerId(_ value: [Any]) -> PeerId {
    let rawNs = (value[0] as! NSNumber).int32Value
    let rawId = (value[1] as! NSNumber).int64Value
    return PeerId(namespace: ._internalFromInt32Value(rawNs), id: ._internalFromInt64Value(rawId))
}

private func z3aDescribeApiPeer(_ peer: Api.Peer) -> [Any] {
    switch peer {
    case let .peerUser(data):
        return ["user", data.userId]
    case let .peerChat(data):
        return ["chat", data.chatId]
    case let .peerChannel(data):
        return ["channel", data.channelId]
    }
}

func observeLinkedZ3aHoles(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let kind = input["kind"] as! String
    switch kind {
    case "groupBoundaryPeer":
        let accountPeerId = z3aHolePeerId(input["accountPeer"] as! [Any])
        let peers = (input["peers"] as! [[Any]]).map(z3aHolePeerId)
        return peers.map { z3aDescribeApiPeer(groupBoundaryPeer($0, accountPeerId: accountPeerId)) }
    case "writeFetchedChatListPageTtl":
        var result: [String: Any] = [:]
        try host.withAccount { account, _ in
            let secretId = z3aHolePeerId(input["secretPeer"] as! [Any])
            let userId = z3aHolePeerId(input["userPeer"] as! [Any])
            let hole = ChatListHole(index: MessageIndex(id: MessageId(peerId: PeerId(0), namespace: 0, id: 1), timestamp: 100))
            let fetched = FetchedChatList(
                chatPeerIds: [],
                peers: AccumulatedPeers(),
                notificationSettings: [:],
                ttlPeriods: [
                    secretId: .known(.init(peerValue: 60)),
                    userId: .known(.init(peerValue: 120))
                ],
                viewForumAsMessages: [:],
                readStates: [:],
                mentionTagSummaries: [:],
                reactionTagSummaries: [:],
                pollVoteTagSummaries: [:],
                channelStates: [:],
                storeMessages: [],
                topMessageIds: [:],
                lowerNonPinnedIndex: nil,
                pinnedItemIds: nil,
                folderSummaries: [:],
                peerGroupIds: [:],
                threadInfos: [:],
                threadInputStates: [],
                inputStates: []
            )
            let observed = try host.first(account.postbox.transaction { tx -> [String: Any] in
                tx.updatePeerCachedData(peerIds: Set([secretId]), update: { _, _ in
                    CachedSecretChatData(peerStatusSettings: PeerStatusSettings(flags: [.canReport], requestChatTitle: "keep", botInviterId: nil))
                })
                writeFetchedChatListPage(
                    transaction: tx,
                    accountPeerId: account.peerId,
                    groupId: .root,
                    hole: hole,
                    fetchedChats: fetched,
                    additionalPeers: AccumulatedPeers(),
                    additionalMessages: [],
                    fetchStartedAt: FetchedAnswerAge.now(),
                    folderChangeMark: 0,
                    pinnedWriteMark: nil,
                    writesChannelStates: false
                )
                let secretCached = tx.getPeerCachedData(peerId: secretId) as? CachedSecretChatData
                let userCached = tx.getPeerCachedData(peerId: userId) as? CachedUserData
                let secretTitle = secretCached?.peerStatusSettings?.requestChatTitle
                let userTtl: Int32?
                if case let .known(val) = userCached?.autoremoveTimeout {
                    userTtl = val?.effectiveValue
                } else {
                    userTtl = nil
                }
                return [
                    "secretTitle": secretTitle as Any,
                    "userTtl": userTtl as Any
                ]
            })
            result = observed
        }
        return result
    case "managedHolesLog":
        var result: [String: Any] = [:]
        try host.withAccount { account, engine in
            let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(41))
            let user = TelegramUser(id: peerId, accessHash: .personal(1041), firstName: "User", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
            let replyBytes = Data((input["historyReply"] as! [NSNumber]).map { $0.uint8Value })
            engine.enqueue("messages.getHistory", [.value(replyBytes)])
            _ = try host.first(account.postbox.transaction { tx -> Bool in
                tx.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: account.peerId, state: nil, invalidatedChannels: []))
                updatePeersCustom(transaction: tx, peers: [user], update: { _, updated in updated })
                tx.addHole(peerId: peerId, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... 10)
                return true
            })
            let tapped = Atomic<[String]>(value: [])
            let prevTags = Logger.shared.tapTags
            let prevTap = Logger.shared.tap
            Logger.shared.tapTags = ["ManagedMessageHistoryHoles"]
            Logger.shared.tap = { _, line in
                let _ = tapped.modify { list in
                    var next = list
                    next.append(line)
                    return next
                }
            }
            defer {
                Logger.shared.tapTags = prevTags
                Logger.shared.tap = prevTap
            }
            let viewDisposable = account.postbox.aroundMessageHistoryViewForLocation(
                .peer(peerId: peerId, threadId: nil),
                anchor: .upperBound,
                ignoreMessagesInTimestampRange: nil,
                ignoreMessageIds: Set(),
                count: 20,
                fixedCombinedReadStates: nil,
                topTaggedMessageIdNamespaces: Set(),
                tag: nil,
                appendMessagesFromTheSameGroup: false,
                namespaces: .all,
                orderStatistics: []
            ).start()
            defer { viewDisposable.dispose() }
            let (_, managerDisposable) = managedMessageHistoryHoles(
                accountPeerId: account.peerId,
                network: account.network,
                postbox: account.postbox,
                pendingReferences: account.viewTracker.pendingMessageReferences
            )
            defer { managerDisposable.dispose() }
            let deadline = Date().addingTimeInterval(20.0)
            while Date() < deadline {
                let done = try host.first(account.postbox.transaction { tx -> Bool in
                    tx.getPeer(peerId) != nil && engine.payloads("messages.getHistory").count >= 1
                })
                let lines = tapped.with { $0 }
                if done && lines.contains(where: { $0.hasPrefix("Adding pending entry entry: ") }) {
                    let holesEmpty = try host.first(account.postbox.messageHistoryHolesView()).entries.isEmpty
                    if holesEmpty {
                        break
                    }
                }
                Thread.sleep(forTimeInterval: 0.01)
            }
            let lines = tapped.with { $0 }
            let sawAdding = lines.contains(where: { $0.hasPrefix("Adding pending entry entry: ") })
            let requests = engine.payloads("messages.getHistory").count
            result = ["sawAdding": sawAdding, "requests": requests]
        }
        return result
    default:
        throw CocoaError(.featureUnsupported)
    }
}
#endif
