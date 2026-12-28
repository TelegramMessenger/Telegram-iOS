#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private func x5SyncUser(_ id: Int64) -> PeerId {
    PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(id))
}

private func x5SyncNotify() -> Api.PeerNotifySettings {
    .peerNotifySettings(.init(flags: 0, showPreviews: nil, silent: nil, muteUntil: nil, iosSound: nil, androidSound: nil, otherSound: nil, storiesMuted: nil, storiesHideSender: nil, storiesIosSound: nil, storiesAndroidSound: nil, storiesOtherSound: nil))
}

private func x5SyncFolderDialog() -> Api.Dialog {
    .dialogFolder(.init(flags: 0, folder: .folder(.init(flags: 0, id: 1, title: "F", photo: nil)), peer: .peerUser(.init(userId: 7)), topMessage: 0, unreadMutedPeersCount: 0, unreadUnmutedPeersCount: 0, unreadMutedMessagesCount: 0, unreadUnmutedMessagesCount: 0))
}

private func x5SyncPeerDialogs() -> Api.messages.PeerDialogs {
    .peerDialogs(.init(flags: 0, topics: nil, dialogs: [x5SyncFolderDialog()], messages: [], chats: [], users: [], state: .state(.init(pts: 1, qts: 1, date: 1, seq: 1, unreadCount: 0))))
}

private func x5SyncState(_ transaction: Transaction, peerIds: Set<PeerId> = Set(), requireLocal: Set<PeerId> = Set()) -> AccountMutableState {
    initialStateWithPeerIds(transaction, peerIds: peerIds, activeChannelIds: Set(), referencedReplyMessageIds: ReferencedReplyMessageIds(), referencedGeneralMessageIds: Set(), peerIdsRequiringLocalChatState: requireLocal, locallyGeneratedMessageTimestamps: [:], storedStories: [:])!
}

private func x5SyncEphemeral() -> MessageAttribute {
    EphemeralOutgoingMessageAttribute(botPeerId: x5SyncUser(7), randomId: 1, state: EphemeralOutgoingMessageAttribute.State(rawValue: 0)!)
}

private func x5SyncWait<T, E>(_ signal: Signal<T, E>) {
    let done = DispatchSemaphore(value: 0)
    let subscription = signal.start(error: { _ in done.signal() }, completed: { done.signal() })
    let _ = done.wait(timeout: .now() + 10.0)
    subscription.dispose()
}

func observeLinkedX5SyncTraps(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let item = input["item"] as! String
    try host.withAccount { account, engine in
        let channelId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(710))
        let channel = TelegramChannel(id: channelId, accessHash: .personal(101), title: "C", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: .broadcast(TelegramChannelBroadcastInfo(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
        let peerId = x5SyncUser(7)
        let users = [host.fixtureUser(1000), host.fixtureUser(7)]
        let state = try host.first(account.postbox.transaction { transaction -> AccountMutableState in
            transaction.setState(AuthorizedAccountState(isTestingEnvironment: false, masterDatacenterId: 2, peerId: account.peerId, state: AuthorizedAccountState.State(pts: 10, qts: 1, date: 100, seq: 1), invalidatedChannels: []))
            updatePeersCustom(transaction: transaction, peers: [channel] + users, update: { _, updated in updated })
            return x5SyncState(transaction, peerIds: Set([peerId]), requireLocal: Set([peerId]))
        })
        switch item {
        case "dialog_folder":
            x5SyncWait(applyPeerDialogs(accountPeerId: account.peerId, postbox: account.postbox, network: account.network, result: x5SyncPeerDialogs(), sentAt: 1, state: state))
        case "too_long_community", "too_long_folder":
            let dialog: Api.Dialog = item == "too_long_folder" ? x5SyncFolderDialog() : .dialogCommunity(.init(flags: 0, communityId: 9, notifySettings: x5SyncNotify()))
            x5SyncWait(applyChannelDifference(accountPeerId: account.peerId, postbox: account.postbox, network: account.network, peer: channel, difference: .channelDifferenceTooLong(.init(flags: 1, timeout: nil, topics: nil, dialog: dialog, messages: [], chats: [], users: [])), state: state))
        case "difference_too_long":
            x5SyncWait(finalStateWithDifference(accountPeerId: account.peerId, postbox: account.postbox, network: account.network, state: state, difference: .differenceTooLong(.init(pts: 5)), asyncResetChannels: nil))
        case "snapshot_too_long":
            x5SyncWait(initialStateWithDifference(postbox: account.postbox, difference: .differenceTooLong(.init(pts: 5))))
        case "resolve_folder":
            let buffer = Buffer()
            x5SyncPeerDialogs().serialize(buffer, true)
            engine.enqueue("messages.getPeerDialogs", [.value(buffer.makeData())])
            account.network.shouldKeepConnection.set(.single(true))
            x5SyncWait(resolveMissingPeerChatInfos(accountPeerId: account.peerId, network: account.network, state: state))
        case "reset_incoming_index":
            let base = URL(fileURLWithPath: ProcessInfo.processInfo.environment["TMPDIR"] ?? NSTemporaryDirectory(), isDirectory: true)
            let manager = AccountManager<TelegramAccountManagerTypes>(basePath: base.appendingPathComponent("x5-sync-\(UUID().uuidString)").path, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
            x5SyncWait(account.postbox.transaction { transaction in
                transaction.resetIncomingReadStates([peerId: [Namespaces.Message.Cloud: .indexBased(maxIncomingReadIndex: MessageIndex.lowerBound(peerId: peerId), maxOutgoingReadIndex: MessageIndex.lowerBound(peerId: peerId), count: 0, markedUnread: false)]])
                var mutable = x5SyncState(transaction)
                mutable.resetIncomingReadState(groupId: .root, peerId: peerId, namespace: Namespaces.Message.Cloud, maxIncomingReadId: 5, count: 0, pts: 10)
                _ = replayFinalState(accountManager: manager, postbox: account.postbox, accountPeerId: account.peerId, mediaBox: account.postbox.mediaBox, encryptionProvider: account.network.encryptionProvider, transaction: transaction, auxiliaryMethods: account.auxiliaryMethods, finalState: AccountFinalState(state: mutable, shouldPoll: false, incomplete: false, discard: false), removePossiblyDeliveredMessagesUniqueIds: [:], policy: .verified)
            })
        case "enqueue_ephemeral", "enqueue_reply_ephemeral", "enqueue_forward_ephemeral":
            let message: EnqueueMessage
            if item == "enqueue_forward_ephemeral" {
                message = .forward(source: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 1), threadId: nil, grouping: .none, attributes: [x5SyncEphemeral()], correlationId: nil)
            } else {
                let reply = item == "enqueue_reply_ephemeral" ? EngineMessageReplySubject(messageId: MessageId(peerId: peerId, namespace: Namespaces.Message.EphemeralLocal, id: 1), quote: nil, innerSubject: nil) : nil
                message = .message(text: "t", attributes: item == "enqueue_ephemeral" ? [x5SyncEphemeral()] : [], inlineStickers: [:], mediaReference: nil, threadId: nil, replyToMessageId: reply, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])
            }
            x5SyncWait(account.postbox.transaction { transaction in
                _ = transaction.addMessages([StoreMessage(id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 1), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 100, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: peerId, text: "s", attributes: [], media: [])], location: .UpperHistoryBlock)
                _ = enqueueMessages(transaction: transaction, account: account, peerId: peerId, messages: [(false, message)])
            })
        default:
            account.network.shouldKeepConnection.set(.single(true))
            let media: StandaloneMedia? = item == "standalone_media" ? .file(data: Data([1, 2, 3]), mimeType: "a/b", attributes: []) : nil
            engine.route("upload.saveFilePart") { _ in .value(wireWords(0x997275b5)) }
            x5SyncWait(standaloneSendMessage(account: account, peerId: peerId, text: "t", attributes: [], media: media, replyToMessageId: nil, threadId: 5))
        }
        Thread.sleep(forTimeInterval: 1.0)
    }
    return "returned"
}
#endif
