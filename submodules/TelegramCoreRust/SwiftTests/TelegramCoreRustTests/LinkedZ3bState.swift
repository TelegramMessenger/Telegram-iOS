#if RUST_REFERENCE
import Foundation
import NetworkPrimitives
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private final class Z3bStateSinkEngine: NetworkEngineFactory, NetworkEngine, NetworkEngineSession {
    let inner = ScriptedEngine()
    private let lock = NSLock()
    private var sinks: [NetworkEngineUpdateSink] = []

    var kind: NetworkEngineKind { inner.kind }
    var datacenterId: Int { inner.datacenterId }
    var requestService: NetworkEngineRequestService { inner }

    func makeEngine(context: MTContext) -> NetworkEngine { self }
    func makeSession(datacenterId: Int, role: NetworkEngineSessionRole, usageCalculationInfo: MTNetworkUsageCalculationInfo?, delegate: NetworkEngineSessionDelegate?) -> NetworkEngineSession { self }
    func setPaused(_ paused: Bool) {}
    func setOnline(_ online: Bool) {}
    func awaitLaunchLead() {}
    func stop() {}

    func addUpdateSink(_ sink: NetworkEngineUpdateSink) {
        lock.lock()
        sinks.append(sink)
        lock.unlock()
    }

    func firstSink() -> NetworkEngineUpdateSink? {
        lock.lock()
        defer { lock.unlock() }
        return sinks.first
    }
}

private func z3bStateWait(_ condition: () throws -> Bool, timeout: TimeInterval = 20.0) throws -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if try condition() {
            return true
        }
        Thread.sleep(forTimeInterval: 0.01)
    }
    return try condition()
}

private func z3bStateManager(account: Account, basePath: String, variant: LeanSyncCoreVariant) -> (AccountStateManager, AccountManager<TelegramAccountManagerTypes>) {
    let manager = AccountManager<TelegramAccountManagerTypes>(
        basePath: basePath,
        isTemporary: true,
        isReadOnly: false,
        useCaches: false,
        removeDatabaseOnError: true,
        accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {})
    )
    let stateManager = AccountStateManager(
        accountPeerId: account.peerId,
        accountManager: manager,
        postbox: account.postbox,
        network: account.network,
        callSessionManager: nil,
        shouldKeepOnlinePresence: .single(false),
        peerInputActivityManager: nil,
        auxiliaryMethods: account.auxiliaryMethods,
        ignoresShortSentMessages: false,
        syncCoreVariant: variant
    )
    return (stateManager, manager)
}

private func z3bStateFailingFile(id: Int64) -> TelegramMediaFile {
    TelegramMediaFile(
        fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id),
        partialReference: nil,
        resource: CloudDocumentMediaResource(datacenterId: 2, fileId: id, accessHash: id + 100, size: 16, fileReference: Data([1]), fileName: "f.webp"),
        previewRepresentations: [],
        videoThumbnails: [],
        immediateThumbnailData: nil,
        mimeType: "image/webp",
        size: 16,
        attributes: [],
        alternativeRepresentations: []
    )
}

func observeLinkedZ3bState(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let op = input["op"] as! String
    switch op {
    case "unauthorized_state_manager":
        var gotSink = false
        var loginTokens = 0
        var sentCodes = 0
        var notifications: [String] = []
        try host.withAccount { account, _ in
            let dir = URL(fileURLWithPath: account.basePath).appendingPathComponent("z3b-unauth")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let sinkEngine = Z3bStateSinkEngine()
            let network = Network.makeForTesting(engine: sinkEngine, basePath: dir.path, encryptionProvider: SessionContractEncryptionProvider())
            let mgr = UnauthorizedAccountStateManager(
                network: network,
                updateLoginToken: { loginTokens += 1 },
                updateSentCode: { _ in sentCodes += 1 },
                displayServiceNotification: { notifications.append($0) }
            )
            mgr.reset()
            gotSink = try z3bStateWait { sinkEngine.firstSink() != nil }
            if let sink = sinkEngine.firstSink() {
                sink.networkSessionDidReset(valid: .none)
                let combined: Api.Updates = .updatesCombined(.init(updates: [.updateLoginToken], users: [], chats: [], date: 1, seqStart: 1, seq: 1))
                sink.networkSessionDidReceive(message: BoxedMessage(combined))
                sink.networkSessionDidReceive(message: "ignored")
            }
            mgr.addUpdates(.updatesTooLong)
            mgr.addUpdates(.updateShort(.init(update: .updateDcOptions(.init(dcOptions: [])), date: 1)))
            _ = try z3bStateWait { loginTokens == 1 }
        }
        return [
            "gotSink": gotSink,
            "loginTokens": loginTokens,
            "sentCodes": sentCodes,
            "notifications": notifications.count
        ]

    case "process_batch_and_replay_prebuilt_and_barrier":
        var ptsAfter = -1
        var msg500 = false
        var prebuiltReplayed = false
        var barrierErrorDone = false
        var barrierSteppedAsideDone = false
        try host.withAccount { account, engine in
            try host.seedUsers([50], in: account)
            let initInner = AuthorizedAccountState.State(pts: 10, qts: 0, date: 7200, seq: 0)
            _ = try host.first(account.postbox.transaction { tx -> Void in
                tx.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: account.peerId, state: initInner, invalidatedChannels: []))
                tx.updatePeerChatListInclusion(PeerId(50), inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: nil))
                tx.updateCurrentPeerNotificationSettings([PeerId(50): TelegramPeerNotificationSettings.defaultSettings])
            })
            let (sm, mgr) = z3bStateManager(account: account, basePath: account.basePath + "/z3b-sm", variant: .old)
            defer { host.drainManager(mgr) }
            engine.enqueue("updates.getDifference", [.value(wireWords(0x5d75a138, 7200, 0))])
            sm.reset()
            _ = try z3bStateWait { engine.payloads("updates.getDifference").count >= 1 }
            engine.enqueue("help.test", [.value(wireWords(0x997275b5))])
            _ = try host.first(sm.pollStateUpdateCompletion())

            let cachedBytes = Data([11, 22, 33, 44])
            let photo: Api.Photo = .photo(.init(
                flags: 0,
                id: 901,
                accessHash: 902,
                fileReference: Buffer(data: Data([1, 2])),
                date: 7200,
                sizes: [.photoCachedSize(.init(type: "m", w: 10, h: 10, bytes: Buffer(data: cachedBytes)))],
                videoSizes: nil,
                dcId: 2
            ))
            let apiMsg: Api.Message = .message(.init(
                flags: 1 << 9,
                flags2: 0,
                id: 500,
                fromId: nil,
                fromBoostsApplied: nil,
                fromRank: nil,
                peerId: .peerUser(.init(userId: 50)),
                savedPeerId: nil,
                fwdFrom: nil,
                viaBotId: nil,
                viaBusinessBotId: nil,
                guestchatViaFrom: nil,
                replyTo: nil,
                date: 7200,
                message: "pic",
                transcriptionTimestamps: nil,
                media: .messageMediaPhoto(.init(flags: 1 << 0, photo: photo, ttlSeconds: nil, video: nil)),
                replyMarkup: nil,
                entities: nil,
                views: nil,
                forwards: nil,
                replies: nil,
                editDate: nil,
                postAuthor: nil,
                groupedId: nil,
                reactions: nil,
                restrictionReason: nil,
                ttlPeriod: nil,
                quickReplyShortcutId: nil,
                effect: nil,
                factcheck: nil,
                reportDeliveryUntilDate: nil,
                paidMessageStars: nil,
                suggestedPost: nil,
                scheduleRepeatPeriod: nil,
                summaryFromLanguage: nil,
                richMessage: nil
            ))
            let update: Api.Update = .updateNewMessage(.init(message: apiMsg, pts: 11, ptsCount: 1))
            sm.addUpdates(.updateShort(.init(update: update, date: 7200)))
            engine.enqueue("help.test", [.value(wireWords(0x997275b5))])
            _ = try host.first(sm.pollStateUpdateCompletion())

            account.postbox.mediaBox.dataQueue.sync {}
            ptsAfter = try host.first(account.postbox.transaction { tx -> Int in
                Int((tx.getState() as? AuthorizedAccountState)?.state?.pts ?? -1)
            })
            msg500 = try host.first(account.postbox.transaction { tx -> Bool in
                tx.getMessage(MessageId(peerId: PeerId(50), namespace: Namespaces.Message.Cloud, id: 500)) != nil
            })

            let prebuiltRes = CloudPhotoSizeMediaResource(datacenterId: 2, photoId: 903, accessHash: 904, sizeSpec: "s", size: nil, fileReference: Data([3]))
            var mutable = AccountMutableState(
                initialState: AccountInitialState(
                    state: AuthorizedAccountState.State(pts: 11, qts: 0, date: 7200, seq: 0),
                    peerIds: Set(),
                    peerIdsRequiringLocalChatState: Set(),
                    channelStates: [:],
                    peerChatInfos: [:],
                    locallyGeneratedMessageTimestamps: [:],
                    channelsToPollExplicitely: Set()
                ),
                initialPeers: [:],
                initialReferencedReplyMessageIds: ReferencedReplyMessageIds(),
                initialReferencedGeneralMessageIds: Set(),
                initialStoredMessages: Set(),
                initialStoredStories: [:],
                initialReadInboxMaxIds: [:],
                storedMessagesByPeerIdAndTimestamp: [:],
                initialSentScheduledMessageIds: Set()
            )
            mutable.preCachedResources.append((prebuiltRes, Data([7, 8, 9])))
            let finalState = AccountFinalState(state: mutable, shouldPoll: false, incomplete: false, discard: false)
            prebuiltReplayed = try host.first(sm.addReplayAsynchronouslyBuiltFinalState(finalState))
            account.postbox.mediaBox.dataQueue.sync {}

            engine.enqueue("help.test", [.rpcError(400, "TEST_ERR"), .value(wireWords(0x997275b5))])
            _ = try host.first(sm.pollStateUpdateCompletion())
            barrierErrorDone = true

            let diffGate = DispatchGroup()
            diffGate.enter()
            engine.enqueue("updates.getDifference", [.after(diffGate, delay: .milliseconds(0), wireWords(0x5d75a138, 7200, 1))])
            sm.reset()
            _ = try z3bStateWait { engine.payloads("updates.getDifference").count >= 2 }

            let barrierDone = host.expectation(description: "barrier")
            let barrierSub = sm.pollStateUpdateCompletion().start(next: { _ in
                barrierSteppedAsideDone = true
                barrierDone.fulfill()
            })
            defer { barrierSub.dispose() }
            let emptyMutable = AccountMutableState(
                initialState: AccountInitialState(
                    state: AuthorizedAccountState.State(pts: 11, qts: 0, date: 7200, seq: 1),
                    peerIds: Set(),
                    peerIdsRequiringLocalChatState: Set(),
                    channelStates: [:],
                    peerChatInfos: [:],
                    locallyGeneratedMessageTimestamps: [:],
                    channelsToPollExplicitely: Set()
                ),
                initialPeers: [:],
                initialReferencedReplyMessageIds: ReferencedReplyMessageIds(),
                initialReferencedGeneralMessageIds: Set(),
                initialStoredMessages: Set(),
                initialStoredStories: [:],
                initialReadInboxMaxIds: [:],
                storedMessagesByPeerIdAndTimestamp: [:],
                initialSentScheduledMessageIds: Set()
            )
            let prebuilt2Done = host.expectation(description: "prebuilt2")
            let prebuilt2Sub = sm.addReplayAsynchronouslyBuiltFinalState(AccountFinalState(state: emptyMutable, shouldPoll: false, incomplete: false, discard: false)).start(next: { _ in
                prebuilt2Done.fulfill()
            })
            defer { prebuilt2Sub.dispose() }
            diffGate.leave()
            host.wait(for: [prebuilt2Done, barrierDone], timeout: 20)
        }
        return [
            "pts": ptsAfter,
            "msg500": msg500,
            "prebuiltReplayed": prebuiltReplayed,
            "barrierErrorDone": barrierErrorDone,
            "barrierSteppedAsideDone": barrierSteppedAsideDone
        ]

    case "pending_thread_reads":
        var settledMissing = false
        var settledReal = false
        var readCalls = 0
        try host.withAccount { account, engine in
            let missingPeer = PeerId(999)
            _ = try host.first(account.postbox.transaction { tx -> Void in
                addPendingThreadRead(transaction: tx, peerId: missingPeer, threadId: 1, maxId: 10)
            })
            let subA = managedThreadReadPushes(postbox: account.postbox, network: account.network, stateManager: nil).start()
            let subB = managedThreadReadPushes(postbox: account.postbox, network: account.network, stateManager: nil).start()
            settledMissing = try host.terminal(pendingThreadReadPushed(postbox: account.postbox, peerId: missingPeer, threadId: 1))
            subA.dispose()
            subB.dispose()

            try host.seedUsers([60], in: account)
            let realPeer = PeerId(60)
            let gate = DispatchGroup()
            gate.enter()
            engine.enqueue("messages.readDiscussion", [
                .after(gate, delay: .milliseconds(0), wireWords(0x997275b5)),
                .value(wireWords(0x997275b5)),
                .value(wireWords(0x997275b5))
            ])
            let sub = managedThreadReadPushes(postbox: account.postbox, network: account.network, stateManager: nil).start()
            defer { sub.dispose() }
            _ = try host.first(account.postbox.transaction { tx -> Void in
                addPendingThreadRead(transaction: tx, peerId: realPeer, threadId: 1, maxId: 10)
            })
            _ = try z3bStateWait { engine.payloads("messages.readDiscussion").count >= 1 }
            _ = try host.first(account.postbox.transaction { tx -> Void in
                addPendingThreadRead(transaction: tx, peerId: realPeer, threadId: 2, maxId: 20)
            })
            _ = try z3bStateWait { engine.payloads("messages.readDiscussion").count >= 2 }
            _ = try host.first(account.postbox.transaction { tx -> Void in
                gate.leave()
                Thread.sleep(forTimeInterval: 0.15)
                addPendingThreadRead(transaction: tx, peerId: realPeer, threadId: 1, maxId: 25)
            })
            settledReal = try host.terminal(pendingThreadReadPushed(postbox: account.postbox, peerId: realPeer, threadId: 1))
                && host.terminal(pendingThreadReadPushed(postbox: account.postbox, peerId: realPeer, threadId: 2))
            readCalls = engine.payloads("messages.readDiscussion").count
        }
        return ["settledMissing": settledMissing, "settledReal": settledReal, "readCalls": readCalls]

    case "apply_update_message_edges":
        var cachedCount = -1
        try host.withAccount { account, _ in
            try host.seedUsers([70], in: account)
            let peerId = PeerId(70)
            let img1 = TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.CloudImage, id: 1), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
            let img2 = TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.CloudImage, id: 2), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
            let localMsg = StoreMessage(
                peerId: peerId,
                namespace: Namespaces.Message.Local,
                customStableId: nil,
                globallyUniqueId: 99999,
                groupingKey: nil,
                threadId: nil,
                timestamp: 100,
                flags: [.Unsent],
                tags: [],
                globalTags: [],
                localTags: [],
                forwardInfo: nil,
                authorId: account.peerId,
                text: "two",
                attributes: [OutgoingMessageInfoAttribute(uniqueId: 99999, flags: [], acknowledged: false, correlationId: nil, bubbleUpEmojiOrStickersets: [], partialReference: nil)],
                media: [img1, img2]
            )
            let inserted = try host.first(account.postbox.transaction { tx -> Message? in
                tx.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: account.peerId, state: .init(pts: 1, qts: 0, date: 100, seq: 0), invalidatedChannels: []))
                setHistoryAnchor(transaction: tx, peerId: peerId, anchor: .id(500))
                tx.closeHistoryRange(peerId: peerId, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... 501)
                let ids = tx.addMessages([localMsg], location: .Random)
                guard let id = ids[99999] else { return nil }
                return tx.getMessage(id)
            })!
            let nonMatchingUpdate: Api.Updates = .updates(.init(
                updates: [.updateMessageID(.init(id: 500, randomId: 12345))],
                users: [],
                chats: [],
                date: 101,
                seq: 1
            ))
            _ = try host.terminal(applyUpdateMessage(postbox: account.postbox, stateManager: account.stateManager, message: inserted, cacheReferenceKey: nil, result: nonMatchingUpdate, accountPeerId: account.peerId, pendingMessageEvent: { _ in }))

            let localMsg2 = StoreMessage(
                peerId: peerId,
                namespace: Namespaces.Message.Local,
                customStableId: nil,
                globallyUniqueId: 99998,
                groupingKey: nil,
                threadId: nil,
                timestamp: 100,
                flags: [.Unsent],
                tags: [],
                globalTags: [],
                localTags: [],
                forwardInfo: nil,
                authorId: account.peerId,
                text: "two2",
                attributes: [OutgoingMessageInfoAttribute(uniqueId: 99998, flags: [], acknowledged: false, correlationId: nil, bubbleUpEmojiOrStickersets: [], partialReference: nil)],
                media: [img1, img2]
            )
            let inserted2 = try host.first(account.postbox.transaction { tx -> Message? in
                let ids = tx.addMessages([localMsg2], location: .Random)
                guard let id = ids[99998] else { return nil }
                return tx.getMessage(id)
            })!
            let idOnlyUpdates: Api.Updates = .updates(.init(
                updates: [.updateMessageID(.init(id: 501, randomId: 99998))],
                users: [],
                chats: [],
                date: 102,
                seq: 1
            ))
            let cacheKey = CachedSentMediaReferenceKey.image(hash: Data([1, 2, 3, 4]))
            _ = try host.terminal(applyUpdateMessage(postbox: account.postbox, stateManager: account.stateManager, message: inserted2, cacheReferenceKey: cacheKey, result: idOnlyUpdates, accountPeerId: account.peerId, pendingMessageEvent: { _ in }))
            cachedCount = try host.first(account.postbox.transaction { tx -> Int in
                tx.retrieveItemCacheEntry(id: ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedSentMediaReferences, key: cacheKey.key)) == nil ? 0 : 1
            })
        }
        return ["cachedCount": cachedCount]

    case "reactions_and_emoji_fetch_errors":
        var reactionDone = false
        var emojiDone = false
        try host.withAccount { account, engine in
            let badFile = z3bStateFailingFile(id: 801)
            let reaction = AvailableReactions.Reaction(
                isEnabled: true,
                isPremium: false,
                value: .builtin("x"),
                title: "X",
                staticIcon: badFile,
                appearAnimation: badFile,
                selectAnimation: badFile,
                activateAnimation: badFile,
                effectAnimation: badFile,
                aroundAnimation: nil,
                centerAnimation: nil
            )
            let cats = EmojiSearchCategories(
                hash: 1,
                groups: [EmojiSearchCategories.Group(id: 801, title: "G", identifiers: ["x"], kind: .generic)]
            )
            _ = try host.first(account.postbox.transaction { tx -> Void in
                _internal_setCachedAvailableReactions(transaction: tx, availableReactions: AvailableReactions(hash: 1, reactions: [reaction]))
                _internal_setCachedEmojiSearchCategories(transaction: tx, categories: cats, kind: .emoji)
                let peerId = PeerId(71)
                let msg = StoreMessage(id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 1), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 1, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: peerId, text: "", attributes: [], media: [badFile])
                _ = tx.addMessages([msg], location: .Random)
            })
            let prevFetch = account.postbox.mediaBox.fetchResource
            account.postbox.mediaBox.fetchResource = { _, _, _ in .fail(.generic) }
            defer { account.postbox.mediaBox.fetchResource = prevFetch }
            engine.enqueue("messages.getAvailableReactions", [.value(wireWords(0x9f071957))])
            engine.enqueue("messages.getEmojiGroups", [.value(wireWords(0x6fb4ad87))])
            reactionDone = try host.terminal(synchronizeAvailableReactionsOnce(postbox: account.postbox, network: account.network, sendsHash: true))
            emojiDone = try host.terminal(synchronizeEmojiSearchCategoriesOnce(postbox: account.postbox, network: account.network, kind: .emoji, sendsHash: true))
        }
        return ["reactionDone": reactionDone, "emojiDone": emojiDone]

    default:
        throw CocoaError(.featureUnsupported)
    }
}
#endif
