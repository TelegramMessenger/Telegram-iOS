#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private func z2RMData(_ hex: String) -> Data {
    var data = Data()
    var index = hex.startIndex
    while index < hex.endIndex {
        let next = hex.index(index, offsetBy: 2)
        data.append(UInt8(hex[index ..< next], radix: 16)!)
        index = next
    }
    return data
}

private func z2RMParse<T>(_ value: Any?) throws -> T {
    let parsed = Api.parse(TelegramApi.Buffer(data: z2RMData(value as! String)))
    guard let typed = parsed as? T else {
        throw CocoaError(.fileReadCorruptFile)
    }
    return typed
}

private func z2RMTempDir(_ prefix: String) -> URL {
    let root = ProcessInfo.processInfo.environment["TMPDIR"].map { URL(fileURLWithPath: $0, isDirectory: true) } ?? FileManager.default.temporaryDirectory
    return root.appendingPathComponent("\(prefix)-\(UUID().uuidString)")
}

private func z2RMInitialState(_ transaction: Transaction, peerIds: Set<PeerId> = Set()) -> AccountMutableState {
    initialStateWithPeerIds(transaction, peerIds: peerIds, activeChannelIds: Set(), referencedReplyMessageIds: ReferencedReplyMessageIds(), referencedGeneralMessageIds: Set(), peerIdsRequiringLocalChatState: Set(), locallyGeneratedMessageTimestamps: [:], storedStories: [:])!
}

func observeLinkedZ2ReplayMessages(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let kind = input["case"] as! String
    var output: [String: Any] = [:]
    try host.withAccount { account, _ in
        let accountPeerId = account.peerId
        let dir = z2RMTempDir("z2-replay-messages")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let manager = AccountManager<TelegramAccountManagerTypes>(basePath: dir.appendingPathComponent("accounts").path, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
        defer { host.drainManager(manager) }

        switch kind {
        case "messages_actions_and_threads":
            let users: [Api.User] = try (input["users"] as! [String]).map(z2RMParse)
            let chats: [Api.Chat] = try (input["chats"] as! [String]).map(z2RMParse)
            let docMsgApi: Api.Message = try z2RMParse(input["docMsg"])
            let forumId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(400))
            let noFwdChanId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(401))
            let u201 = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(201))
            let u202 = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(202))
            let u203 = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(203))
            let g301 = PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(301))
            let s601 = PeerId(namespace: Namespaces.Peer.SecretChat, id: PeerId.Id._internalFromInt64Value(601))
            let secretPeer = TelegramSecretChat(id: s601, creationDate: 100, regularPeerId: u201, accessHash: 1, role: .participant, embeddedState: .active, messageAutoremoveTimeout: nil)

            let res = try host.first(account.postbox.transaction { transaction -> [String: Any] in
                transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: accountPeerId, state: AuthorizedAccountState.State(pts: 10, qts: 0, date: 1000, seq: 0), invalidatedChannels: []))
                updatePeers(transaction: transaction, accountPeerId: accountPeerId, peers: AccumulatedPeers(transaction: transaction, chats: chats, users: users))
                updatePeersCustom(transaction: transaction, peers: [secretPeer], update: { _, updated in updated })
                transaction.resetIncomingReadStates([forumId: [Namespaces.Message.Cloud: .idBased(maxIncomingReadId: 5, maxOutgoingReadId: 5, maxKnownId: 10, count: 0, markedUnread: false)]])
                let threadData = MessageHistoryThreadData(creationDate: 100, isOwnedByMe: false, author: u201, info: EngineMessageHistoryThread.Info(title: "T", icon: nil, iconColor: 0), incomingUnreadCount: 0, isMarkedUnread: false, maxIncomingReadId: 0, maxKnownMessageId: 10, maxOutgoingReadId: 0, isClosed: false, isHidden: false, notificationSettings: .defaultSettings, isMessageFeeRemoved: false)
                transaction.setMessageHistoryThreadInfo(peerId: forumId, threadId: 10, info: StoredMessageHistoryThreadInfo(threadData)!)

                var mutable = z2RMInitialState(transaction, peerIds: Set([forumId, noFwdChanId, u201, u202, u203, g301, s601]))
                let forumMsg = StoreMessage(id: MessageId(peerId: forumId, namespace: Namespaces.Message.Cloud, id: 20), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: 10, timestamp: 1500, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: u201, text: "thread-in", attributes: [], media: [])
                let editedMsg = StoreMessage(id: MessageId(peerId: u201, namespace: Namespaces.Message.Cloud, id: 30), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 1505, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: u201, text: "edited-in", attributes: [EditedMessageAttribute(date: 1600, isHidden: false)], media: [])
                let themeActionMsg = StoreMessage(id: MessageId(peerId: s601, namespace: Namespaces.Message.SecretIncoming, id: 31), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 1506, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: u201, text: "", attributes: [], media: [TelegramMediaAction(action: .setChatTheme(chatTheme: .emoticon("❤️")))])
                let wpUserMsg = StoreMessage(id: MessageId(peerId: u202, namespace: Namespaces.Message.Cloud, id: 32), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 1507, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: accountPeerId, text: "", attributes: [], media: [TelegramMediaAction(action: .setChatWallpaper(wallpaper: .builtin(WallpaperSettings()), forBoth: false))])
                let wpGroupMsg = StoreMessage(id: MessageId(peerId: g301, namespace: Namespaces.Message.Cloud, id: 33), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 1508, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: accountPeerId, text: "", attributes: [], media: [TelegramMediaAction(action: .setChatWallpaper(wallpaper: .builtin(WallpaperSettings()), forBoth: false))])
                let copyProtToggleMsg = StoreMessage(id: MessageId(peerId: u203, namespace: Namespaces.Message.Cloud, id: 34), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 1509, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: u203, text: "", attributes: [], media: [TelegramMediaAction(action: .copyProtectionToggle(previousValue: false, newValue: true))])
                let noFwdOutMsg = StoreMessage(id: MessageId(peerId: noFwdChanId, namespace: Namespaces.Message.Cloud, id: 35), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 1510, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: accountPeerId, text: "out-nofwd", attributes: [], media: [])
                let docOutMsg = StoreMessage(apiMessage: docMsgApi, accountPeerId: accountPeerId, peerIsForum: false)!

                let u201Loc = PeerAndThreadId(peerId: u201, threadId: nil)
                mutable.addPeerLiveTypingDraftUpdate(peerAndThreadId: u201Loc, id: 800, timestamp: 1501, peerId: u201, canStop: false, keepOnStop: false, content: .plain(text: "draft", entities: []))
                mutable.addPeerLiveTypingDraftStop(peerAndThreadId: u201Loc, randomId: 801, timestamp: 1502)
                mutable.addMessages([forumMsg, editedMsg, themeActionMsg, wpUserMsg, wpGroupMsg, copyProtToggleMsg, noFwdOutMsg, docOutMsg], location: .InOrder)

                let finalState = AccountFinalState(state: mutable, shouldPoll: false, incomplete: false, discard: false)
                _ = replayFinalState(accountManager: manager, postbox: account.postbox, accountPeerId: accountPeerId, mediaBox: account.postbox.mediaBox, encryptionProvider: account.network.encryptionProvider, transaction: transaction, auxiliaryMethods: account.auxiliaryMethods, finalState: finalState, removePossiblyDeliveredMessagesUniqueIds: [:], policy: .verified)

                let updatedThread = transaction.getMessageHistoryThreadInfo(peerId: forumId, threadId: 10)?.data.get(MessageHistoryThreadData.self)
                let u202HasWp = (transaction.getPeerCachedData(peerId: u202) as? CachedUserData)?.wallpaper != nil
                let g301HasCached = transaction.getPeerCachedData(peerId: g301) != nil
                let u203HasCached = transaction.getPeerCachedData(peerId: u203) != nil
                let s601HasCached = transaction.getPeerCachedData(peerId: s601) != nil
                let draftEnded = transaction.isTypingDraftFinished(location: PeerAndThreadId(peerId: u201, threadId: nil), id: 801, timestamp: 1502)
                return [
                    "threadMaxKnown": updatedThread?.maxKnownMessageId ?? -1,
                    "threadUnread": updatedThread?.incomingUnreadCount ?? -1,
                    "u202HasWp": u202HasWp,
                    "g301HasCached": g301HasCached,
                    "u203HasCached": u203HasCached,
                    "s601HasCached": s601HasCached,
                    "draftEnded": draftEnded,
                ]
            })
            output = res

        case "poll_reactions_extended_pending":
            let users: [Api.User] = try (input["users"] as! [String]).map(z2RMParse)
            let pollResultsApi: Api.PollResults = try z2RMParse(input["pollResults"])
            let reactionsApi: Api.MessageReactions = try z2RMParse(input["reactions"])
            let extendedApi: Api.MessageExtendedMedia = try z2RMParse(input["extended"])
            let u201 = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(201))
            let pollId = MediaId(namespace: Namespaces.Media.CloudPoll, id: 777)
            let pollMsgId = MessageId(peerId: u201, namespace: Namespaces.Message.Cloud, id: 40)
            let reactExistingId = MessageId(peerId: u201, namespace: Namespaces.Message.Cloud, id: 41)
            let reactNewId = MessageId(peerId: u201, namespace: Namespaces.Message.Cloud, id: 42)
            let invoiceMsgId = MessageId(peerId: u201, namespace: Namespaces.Message.Cloud, id: 43)

            let res = try host.first(account.postbox.transaction { transaction -> [String: Any] in
                transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: accountPeerId, state: AuthorizedAccountState.State(pts: 10, qts: 0, date: 1000, seq: 0), invalidatedChannels: []))
                updatePeers(transaction: transaction, accountPeerId: accountPeerId, peers: AccumulatedPeers(transaction: transaction, chats: [], users: users))
                let poll = TelegramMediaPoll(pollId: pollId, publicity: .anonymous, kind: .poll(multipleAnswers: false), text: "Q", textEntities: [], options: [TelegramMediaPollOption(text: "A", entities: [], opaqueIdentifier: Data([1]), date: nil, addedBy: nil)], correctAnswers: nil, results: TelegramMediaPollResults(voters: nil, totalVoters: 0, recentVoters: [], solution: nil, hasUnseenVotes: false, canViewStats: false), isClosed: false, deadlineTimeout: nil, deadlineDate: nil, pollHash: 1)
                let invoice = TelegramMediaInvoice(title: "Inv", description: "D", photo: nil, receiptMessageId: nil, currency: "XTR", totalAmount: 10, startParam: "p", extendedMedia: .preview(dimensions: nil, immediateThumbnailData: nil, videoDuration: nil), subscriptionPeriod: nil, flags: [], version: 1)
                let fwd = StoreMessageForwardInfo(authorId: u201, sourceId: nil, sourceMessageId: nil, date: 1400, authorSignature: "sig", psaType: nil, flags: [])
                let existingReactAttr = ReactionsMessageAttribute(canViewList: true, isTags: false, reactions: [MessageReaction(value: .builtin("👍"), count: 1, chosenOrder: nil)], recentPeers: [], topPeers: [])
                _ = transaction.addMessages([
                    StoreMessage(id: pollMsgId, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 1500, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: accountPeerId, text: "", attributes: [], media: [poll]),
                    StoreMessage(id: reactExistingId, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 1501, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: accountPeerId, text: "r1", attributes: [existingReactAttr], media: []),
                    StoreMessage(id: reactNewId, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 1502, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: accountPeerId, text: "r2", attributes: [], media: []),
                    StoreMessage(id: invoiceMsgId, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 1503, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: fwd, authorId: u201, text: "", attributes: [], media: [invoice]),
                ], location: .UpperHistoryBlock)
                transaction.setPendingMessageAction(type: .readReactionOrPollVote, id: pollMsgId, action: ReadReactionAction())
                transaction.setPendingMessageAction(type: .readReactionOrPollVote, id: reactExistingId, action: ReadReactionAction())
                transaction.setPendingMessageAction(type: .readReactionOrPollVote, id: reactNewId, action: ReadReactionAction())

                var mutable = z2RMInitialState(transaction, peerIds: Set([u201]))
                mutable.updateMessagePoll(pollId, poll: nil, results: pollResultsApi, messageId: pollMsgId, threadId: nil)
                mutable.updateMessageReactions(reactExistingId, threadId: nil, reactions: reactionsApi, eventTimestamp: 1520)
                mutable.updateMessageReactions(reactNewId, threadId: nil, reactions: reactionsApi, eventTimestamp: 1520)
                mutable.updateExtendedMedia(invoiceMsgId, extendedMedia: [extendedApi])
                let finalState = AccountFinalState(state: mutable, shouldPoll: false, incomplete: false, discard: false)
                _ = replayFinalState(accountManager: manager, postbox: account.postbox, accountPeerId: accountPeerId, mediaBox: account.postbox.mediaBox, encryptionProvider: account.network.encryptionProvider, transaction: transaction, auxiliaryMethods: account.auxiliaryMethods, finalState: finalState, removePossiblyDeliveredMessagesUniqueIds: [:], policy: .verified)

                let updatedPoll = transaction.getMessage(pollMsgId)?.media.first as? TelegramMediaPoll
                let r1 = transaction.getMessage(reactExistingId)?.attributes.first(where: { $0 is ReactionsMessageAttribute }) as? ReactionsMessageAttribute
                let r2 = transaction.getMessage(reactNewId)?.attributes.first(where: { $0 is ReactionsMessageAttribute }) as? ReactionsMessageAttribute
                let updatedInv = transaction.getMessage(invoiceMsgId)
                return [
                    "pollHasUnseen": updatedPoll?.results.hasUnseenVotes ?? true,
                    "r1HasUnseen": r1?.hasUnseen ?? true,
                    "r2HasUnseen": r2?.hasUnseen ?? true,
                    "invFwdSig": updatedInv?.forwardInfo?.authorSignature ?? "",
                    "invMediaCount": updatedInv?.media.count ?? 0,
                ]
            })
            output = res

        case "secret_wallet_drafts_typing_stories":
            let users: [Api.User] = try (input["users"] as! [String]).map(z2RMParse)
            let decryptedPayload = z2RMData(input["decryptedPayload"] as! String)
            let reactionApi: Api.Reaction = try z2RMParse(input["reaction"])
            let u200 = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(200))
            let u204 = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(204))
            let u205 = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(205))
            let secretChatId: Int32 = 600
            let s600 = PeerId(namespace: Namespaces.Peer.SecretChat, id: PeerId.Id._internalFromInt64Value(Int64(secretChatId)))
            let secretPeer = TelegramSecretChat(id: s600, creationDate: 100, regularPeerId: u200, accessHash: 1, role: .participant, embeddedState: .active, messageAutoremoveTimeout: nil)
            let key = SecretChatKey(fingerprint: 777, key: MemoryBuffer(data: Data((0 ... 255).map { UInt8($0) })), validity: .indefinite, useCount: 0)
            let secretState = SecretChatState(role: .participant, embeddedState: .basicLayer, keychain: SecretChatKeychain(keys: [key]), keyFingerprint: nil, messageAutoremoveTimeout: nil)
            let encryptedBytes = encryptedMessageContents(parameters: SecretChatEncryptionParameters(key: key, mode: .v1), data: MemoryBuffer(data: decryptedPayload))
            let apiEncMsg = Api.EncryptedMessage.encryptedMessage(.init(randomId: 9001, chatId: secretChatId, date: 1550, bytes: TelegramApi.Buffer(data: encryptedBytes), file: .encryptedFileEmpty))
            let storyContext = StoryReactionContext()
            let storyId = StoryId(peerId: u200, id: 9)
            let storyReq = StoryReactionContext.Request(storyId: storyId, reaction: .builtin("🔥"))
            storyContext.begin(storyReq, previousReaction: .some(nil))

            let res = try host.first(account.postbox.transaction { transaction -> [String: Any] in
                transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: accountPeerId, state: AuthorizedAccountState.State(pts: 10, qts: 0, date: 1000, seq: 0), invalidatedChannels: []))
                updatePeers(transaction: transaction, accountPeerId: accountPeerId, peers: AccumulatedPeers(transaction: transaction, chats: [], users: users))
                updatePeersCustom(transaction: transaction, peers: [secretPeer], update: { _, updated in updated })
                transaction.setPeerChatState(s600, state: secretState)
                transaction.updatePeerChatListInclusion(s600, inclusion: .ifHasMessagesOrOneOf(groupId: Namespaces.PeerGroup.archive, pinningIndex: nil, minTimestamp: 100))
                transaction.updateCurrentPeerNotificationSettings([u200: TelegramPeerNotificationSettings(muteState: .unmuted, messageSound: .default, displayPreviews: .default, storySettings: .default)])
                updateGlobalPrivacySettings(transaction: transaction, { settings in
                    var updated = settings
                    updated.keepArchivedUnmuted = false
                    return updated
                })

                let walletRef = createPendingWalletTransferMessage(transaction: transaction, accountPeerId: accountPeerId, peerId: u200, operationId: "op1", randomId: 7777, amount: 100, address: "EQtest", comment: nil, commentEncrypted: false, timestamp: 1500)
                let serverWalletId = MessageId(peerId: u200, namespace: Namespaces.Message.Cloud, id: 55)
                _ = transaction.addMessages([StoreMessage(id: serverWalletId, customStableId: nil, globallyUniqueId: 7777, groupingKey: nil, threadId: nil, timestamp: 1501, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: accountPeerId, text: "tx", attributes: [], media: [])], location: .UpperHistoryBlock)

                var mutable = z2RMInitialState(transaction, peerIds: Set([u200, u204, u205, s600]))
                let secretSpace = PeerActivitySpace(peerId: s600, category: .global)
                mutable.addPeerInputActivity(chatPeerId: secretSpace, peerId: u200, activity: .uploadingPhoto(progress: 0))
                mutable.addPeerInputActivity(chatPeerId: secretSpace, peerId: nil, activity: nil)
                mutable.addSecretMessages([apiEncMsg])
                let u205Space = PeerActivitySpace(peerId: u205, category: .global)
                mutable.addPeerInputActivity(chatPeerId: u205Space, peerId: u205, activity: .typingText)
                mutable.addPeerInputActivity(chatPeerId: u205Space, peerId: u205, activity: .recordingVoice)
                let u204Loc = PeerAndThreadId(peerId: u204, threadId: nil)
                mutable.addPeerLiveTypingDraftUpdate(peerAndThreadId: u204Loc, id: 500, timestamp: 100, peerId: u204, canStop: false, keepOnStop: false, content: .plain(text: "v1", entities: []))
                mutable.addPeerLiveTypingDraftUpdate(peerAndThreadId: u204Loc, id: 500, timestamp: 105, peerId: u204, canStop: false, keepOnStop: false, content: .plain(text: "v2", entities: []))
                mutable.addPeerLiveTypingDraftStop(peerAndThreadId: u204Loc, randomId: 501, timestamp: 101)
                mutable.addPeerLiveTypingDraftStop(peerAndThreadId: u204Loc, randomId: 502, timestamp: 106)
                mutable.updateStorySentReaction(peerId: u200, id: 9, reaction: reactionApi)
                mutable.updatedOutgoingUniqueMessageIds[7777] = 55

                let finalState = AccountFinalState(state: mutable, shouldPoll: false, incomplete: false, discard: false)
                let replayed = replayFinalState(accountManager: manager, postbox: account.postbox, accountPeerId: accountPeerId, mediaBox: account.postbox.mediaBox, encryptionProvider: account.network.encryptionProvider, transaction: transaction, auxiliaryMethods: account.auxiliaryMethods, finalState: finalState, removePossiblyDeliveredMessagesUniqueIds: [:], policy: .verified, storyReactionContext: storyContext)!
                let finishRes = storyContext.finish(storyReq, success: true)
                let secretGroup = transaction.getPeerChatListInclusion(s600).groupId?.rawValue ?? -99
                let secretTypingEntry = replayed.updatedTypingActivities[secretSpace]?[u200]
                let secretTypingCleared: Bool
                if case .some(nil) = secretTypingEntry { secretTypingCleared = true } else { secretTypingCleared = false }
                let u205Activity = String(describing: replayed.updatedTypingActivities[u205Space]?[u205] ?? nil)
                let draft = transaction.getCurrentTypingDraft(location: PeerAndThreadId(peerId: u204, threadId: nil))
                let storyReaction = replayed.storyUpdates.first.map { String(describing: $0) } ?? ""
                return [
                    "walletCreated": walletRef != nil,
                    "secretGroup": secretGroup,
                    "secretAddedCount": replayed.addedIncomingMessageIds.count,
                    "secretTypingCleared": secretTypingCleared,
                    "u205Recording": u205Activity.contains("recordingVoice"),
                    "draftText": draft?.text ?? "",
                    "storyNeedsRefresh": finishRes?.needsRefresh ?? false,
                    "storyKeptPending": storyReaction.contains("🔥"),
                ]
            })
            output = res

        default:
            throw CocoaError(.featureUnsupported)
        }
    }
    return output
}
#endif
