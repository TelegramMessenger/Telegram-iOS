#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private let x3HolesUser = PeerId(4000)

private func x3HolesRange(_ peerId: PeerId) -> MessageHistoryViewRelativeHoleDirection {
    let top = MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: Int32.max)
    return .range(start: top, end: top)
}

private func x3HolesRequest(_ account: Account, _ host: OfflineAccountCase, space: MessageHistoryHoleOperationSpace, peerInput: FetchMessageHistoryHoleThreadInput, direction: MessageHistoryViewRelativeHoleDirection, subPeer: Peer?) -> String {
    let build = historyFillRequest(accountPeerId: account.peerId, source: .network(account.network), peer: host.fixtureUser(4000), inputPeer: .inputPeerSelf, subPeer: subPeer, hash: 0, peerInput: peerInput, direction: direction, space: space, count: 10, coreBounds: nil)
    return String(describing: build?.minMaxRange)
}

func observeLinkedX3HolesTraps(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var output = ""
    try host.withAccount { account, _ in
        let range = x3HolesRange(x3HolesUser)
        let around = MessageHistoryViewRelativeHoleDirection.aroundId(MessageId(peerId: x3HolesUser, namespace: Namespaces.Message.Cloud, id: 5))
        let direct = FetchMessageHistoryHoleThreadInput.direct(peerId: x3HolesUser, threadId: nil)
        let item = input["item"] as! String
        switch item {
        case "replies":
            output = x3HolesRequest(account, host, space: .everywhere, peerInput: .threadFromChannel(channelMessageId: MessageId(peerId: x3HolesUser, namespace: Namespaces.Message.Cloud, id: 7)), direction: range, subPeer: nil)
        case "saved":
            output = x3HolesRequest(account, host, space: .everywhere, peerInput: .direct(peerId: account.peerId, threadId: PeerId(4001).toInt64()), direction: range, subPeer: host.fixtureUser(4001))
        case "history":
            output = x3HolesRequest(account, host, space: .everywhere, peerInput: direct, direction: range, subPeer: nil)
        case "tag":
            output = x3HolesRequest(account, host, space: .tag(.photo), peerInput: direct, direction: range, subPeer: nil)
        case "tag_without_filter":
            output = x3HolesRequest(account, host, space: .tag(MessageTags(rawValue: 1 << 30)), peerInput: direct, direction: around, subPeer: nil)
        case "reaction":
            output = x3HolesRequest(account, host, space: .customTag(ReactionsMessageAttribute.messageTag(reaction: .builtin("a")), nil), peerInput: direct, direction: range, subPeer: nil)
        case "reaction_unknown_tag":
            output = x3HolesRequest(account, host, space: .customTag(ReactionsMessageAttribute.messageTag(reaction: .builtin("a")), MessageTags(rawValue: 1 << 30)), peerInput: direct, direction: around, subPeer: nil)
        case "custom_not_reaction":
            output = x3HolesRequest(account, host, space: .customTag(MemoryBuffer(data: Data([9, 9, 9])), nil), peerInput: direct, direction: around, subPeer: nil)
        default:
            var page = fetchedFirstLaunchPage(root: .dialogs(.init(flags: 0, topics: nil, dialogs: [], messages: [], chats: [], users: [])), archive: nil, accountPeerId: account.peerId)
            if item == "page_chat" {
                page.chatPeerIds = [PeerId(4002)]
            } else {
                page.peerGroupIds = [PeerId(4003): Namespaces.PeerGroup.archive]
            }
            let fetched = page
            _ = try host.first(account.postbox.transaction { transaction -> Bool in
                writeFetchedChatListPage(transaction: transaction, accountPeerId: account.peerId, groupId: .root, hole: ChatListHole(index: MessageIndex.absoluteUpperBound()), fetchedChats: fetched, additionalPeers: AccumulatedPeers(), additionalMessages: [], fetchStartedAt: 0, folderChangeMark: 0, pinnedWriteMark: nil, writesChannelStates: false)
                return true
            })
            output = "written"
        }
    }
    return output
}
#endif
