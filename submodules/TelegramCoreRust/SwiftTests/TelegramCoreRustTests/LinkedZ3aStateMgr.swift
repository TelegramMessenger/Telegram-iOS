#if RUST_REFERENCE
import Foundation
import NetworkPrimitives
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private func z3aStateBytes(_ value: Any) -> Data {
    Data((value as! [NSNumber]).map(\.uint8Value))
}

private func z3aDescribeSentCode(_ value: SentAuthorizationCodeType) -> [Any] {
    switch value {
    case let .otherSession(length):
        return ["otherSession", length]
    case let .sms(length):
        return ["sms", length]
    case let .call(length):
        return ["call", length]
    case let .flashCall(pattern):
        return ["flashCall", pattern]
    case let .missedCall(prefix, length):
        return ["missedCall", prefix, length]
    case let .email(pattern, length, resetPeriod, resetPending, appleAllowed, setup):
        return ["email", pattern, length, resetPeriod as Any, resetPending as Any, appleAllowed, setup]
    case let .emailSetupRequired(appleAllowed):
        return ["emailSetupRequired", appleAllowed]
    case let .fragment(url, length):
        return ["fragment", url, length]
    case let .firebase(timeout, length):
        return ["firebase", timeout as Any, length]
    case let .word(startsWith):
        return ["word", startsWith as Any]
    case let .phrase(startsWith):
        return ["phrase", startsWith as Any]
    }
}

private func z3aDescribeNextType(_ value: AuthorizationCodeNextType) -> String {
    switch value {
    case .sms: return "sms"
    case .call: return "call"
    case .flashCall: return "flashCall"
    case .missedCall: return "missedCall"
    case .fragment: return "fragment"
    }
}

private func z3aTempAccountManager(_ tag: String) -> (URL, AccountManager<TelegramAccountManagerTypes>) {
    let tempRoot = ProcessInfo.processInfo.environment["TMPDIR"].map { URL(fileURLWithPath: $0, isDirectory: true) } ?? FileManager.default.temporaryDirectory
    let dir = tempRoot.appendingPathComponent("z3a-\(tag)-\(UUID().uuidString)")
    let mgr = AccountManager<TelegramAccountManagerTypes>(
        basePath: dir.path,
        isTemporary: true,
        isReadOnly: false,
        useCaches: false,
        removeDatabaseOnError: true,
        accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {})
    )
    return (dir, mgr)
}

private func z3aDescribeStarRefEvent(_ event: StarRefBotConnectionEvent) -> [Any] {
    switch event {
    case let .add(peerId, item):
        return ["add", peerId.id._internalGetInt64Value(), item.peer.id.id._internalGetInt64Value(), item.url, item.timestamp, item.commissionPermille, item.durationMonths.map { $0 as Any } ?? NSNull(), item.participants, item.revenue]
    case let .remove(peerId, url):
        return ["remove", peerId.id._internalGetInt64Value(), url]
    }
}

func observeLinkedZ3aStateMgr(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let kind = input["kind"] as! String
    switch kind {
    case "accountStateCodeTypes":
        let sentTypes: [Api.auth.SentCodeType] = [
            .sentCodeTypeFlashCall(.init(pattern: "*123")),
            .sentCodeTypeMissedCall(.init(prefix: "+971", length: 5)),
            .sentCodeTypeEmailCode(.init(flags: 1, emailPattern: "a***@b.c", length: 6, resetAvailablePeriod: 3600, resetPendingDate: 9000)),
            .sentCodeTypeSetUpEmailRequired(.init(flags: 1)),
            .sentCodeTypeFragmentSms(.init(url: "https://fragment.com/x", length: 7))
        ]
        let nextTypes: [Api.auth.CodeType] = [
            .codeTypeFlashCall,
            .codeTypeMissedCall,
            .codeTypeFragmentSms
        ]
        return [
            "sent": sentTypes.map { z3aDescribeSentCode(SentAuthorizationCodeType(apiType: $0)) },
            "next": nextTypes.map { z3aDescribeNextType(AuthorizationCodeNextType(apiType: $0)) }
        ]
    case "updateMessageService":
        let accountPeerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1000))
        let svc1 = UpdateMessageService(peerId: accountPeerId, ignoresShortSentMessages: false)
        let svc2 = UpdateMessageService(peerId: accountPeerId, ignoresShortSentMessages: true)
        var out1: [[Any]] = []
        var out2: [[Any]] = []
        let d1 = svc1.pipe.signal().start(next: { groups in
            for g in groups {
                switch g {
                case .reset:
                    out1.append(["reset"])
                case let .updatePts(pts, ptsCount):
                    out1.append(["updatePts", pts, ptsCount])
                case let .withPts(updates, _, _):
                    if case let .updateNewMessage(data) = updates.first, case let .message(msgData) = data.message {
                        let fromUserId: Int64
                        if case let .peerUser(u)? = msgData.fromId {
                            fromUserId = u.userId
                        } else {
                            fromUserId = -1
                        }
                        out1.append(["shortMsg", msgData.id, fromUserId])
                    }
                default:
                    out1.append(["other"])
                }
            }
        })
        let d2 = svc2.pipe.signal().start(next: { groups in
            out2.append(["count", groups.count])
        })
        defer {
            d1.dispose()
            d2.dispose()
        }
        svc1.networkSessionDidReset(valid: .none)
        svc1.networkSessionDidReceive(message: BoxedMessage(Api.Updates.updatesTooLong))
        svc1.networkSessionDidReceive(message: "ignored")
        svc1.addUpdates(.updateShortMessage(.init(flags: 1 << 1, id: 55, userId: 200, message: "hi", pts: 10, ptsCount: 1, date: 500, fwdFrom: nil, viaBotId: nil, replyTo: nil, entities: nil, ttlPeriod: nil)))
        svc1.addUpdates(.updateShortSentMessage(.init(flags: 0, id: 56, pts: 11, ptsCount: 1, date: 501, media: nil, entities: nil, ttlPeriod: nil)))
        svc2.addUpdates(.updateShortSentMessage(.init(flags: 0, id: 57, pts: 12, ptsCount: 1, date: 502, media: nil, entities: nil, ttlPeriod: nil)))
        return ["svc1": out1, "svc2": out2]
    case "updateGroupQts":
        let encryptedMsg = Api.EncryptedMessage.encryptedMessageService(.init(randomId: 9, chatId: 12, date: 100, bytes: Buffer(data: Data([1, 2]))))
        let qtsUpdate = Api.Update.updateNewEncryptedMessage(.init(message: encryptedMsg, qts: 42))
        let apiUser = Api.User.userEmpty(.init(id: 77))
        let apiChat = Api.Chat.chatEmpty(.init(id: 88))
        let groups = groupUpdates([qtsUpdate], users: [apiUser], chats: [apiChat], date: 100, seqRange: nil)
        let extracted = qtsUpdates(groups)
        let folderPts = apiUpdatePtsRange(.updateFolderPeers(.init(folderPeers: [], pts: 15, ptsCount: 0)))
        var groupSummaries: [[Any]] = []
        for g in groups {
            groupSummaries.append([g.updates.count, g.users.count, g.chats.count])
        }
        return [
            "groups": groupSummaries,
            "qtsExtracted": extracted.map { [$0.qtsRange.end, $0.qtsRange.count, $0.users.count, $0.chats.count] },
            "zeroFolderPts": folderPts == nil
        ]
    case "starRefEvents":
        var result: [String: Any] = [:]
        try host.withAccount { account, engine in
            try host.seedUsers([11, 12], in: account)
            engine.enqueue("payments.connectStarRefBot", [.value(z3aStateBytes(input["reply"]!))])
            guard let impl = Mirror(reflecting: account.stateManager!).children.first(where: { $0.label == "impl" })?.value as? QueueLocalObject<AccountStateManager.Impl> else {
                throw CocoaError(.featureUnsupported)
            }
            let fromImpl = Atomic<[StarRefBotConnectionEvent]>(value: [])
            let fromPublic = Atomic<[StarRefBotConnectionEvent]>(value: [])
            let implDisposable = impl.syncWith { impl -> Disposable in
                impl.starRefBotConnectionEvents.start(next: { event in
                    _ = fromImpl.modify { $0 + [event] }
                })
            }
            defer { implDisposable.dispose() }
            let publicDisposable = account.stateManager.starRefBotConnectionEvents().start(next: { event in
                _ = fromPublic.modify { $0 + [event] }
            })
            defer { publicDisposable.dispose() }
            _ = impl.syncWith { _ in true }
            let connected = try host.first(TelegramEngine(account: account).peers.connectStarRefBot(id: PeerId(12), botId: PeerId(11))
                |> map { Optional($0.url) }
                |> `catch` { _ -> Signal<String?, NoError> in
                    return .single(nil)
                })
            _ = impl.syncWith { _ in true }
            result = [
                "connected": connected.map { $0 as Any } ?? NSNull(),
                "impl": fromImpl.with { $0.map(z3aDescribeStarRefEvent) },
                "public": fromPublic.with { $0.map(z3aDescribeStarRefEvent) },
                "requests": engine.payloads("payments.connectStarRefBot").map { $0.map { Int($0) } }
            ]
        }
        return result
    case "fetchDifferencePaths":
        var result: [String: Any] = [:]
        let prevDelay = AccountStateManager.consecutiveResetDelay
        AccountStateManager.consecutiveResetDelay = { $0 > 1 ? 0.01 : 0.0 }
        defer { AccountStateManager.consecutiveResetDelay = prevDelay }
        try host.withAccount { account, engine in
            let (dir, mgr) = z3aTempAccountManager("diff")
            defer {
                host.drainManager(mgr)
                try? FileManager.default.removeItem(at: dir)
            }
            let diffReplies = (input["diffReplies"] as! [Any]).map { value -> ScriptedEngine.Reply in
                if let dict = value as? [String: Any], let code = dict["code"] as? NSNumber {
                    return .rpcError(code.int32Value, dict["error"] as! String)
                }
                return .value(z3aStateBytes(value))
            }
            engine.enqueue("updates.getDifference", diffReplies)
            if let pinnedReplies = input["pinnedReplies"] as? [Any] {
                engine.enqueue("messages.getPinnedDialogs", pinnedReplies.map { .value(z3aStateBytes($0)) })
            }
            if let dialogReplies = input["dialogReplies"] as? [Any] {
                engine.enqueue("messages.getDialogs", dialogReplies.map { .value(z3aStateBytes($0)) })
            }
            _ = try host.first(account.postbox.transaction { tx -> Bool in
                tx.setState(AuthorizedAccountState(
                    isTestingEnvironment: true,
                    masterDatacenterId: 2,
                    peerId: account.peerId,
                    state: AuthorizedAccountState.State(pts: 1, qts: 1, date: 1, seq: 1),
                    invalidatedChannels: []
                ))
                return true
            })
            let stateManager = AccountStateManager(
                accountPeerId: account.peerId,
                accountManager: mgr,
                postbox: account.postbox,
                network: account.network,
                callSessionManager: nil,
                shouldKeepOnlinePresence: .single(false),
                applicationInForeground: .single(false),
                peerInputActivityManager: nil,
                auxiliaryMethods: account.auxiliaryMethods,
                ignoresShortSentMessages: false,
                syncCoreVariant: .old
            )
            let sigDone = Atomic<Bool>(value: false)
            let alerts = Atomic<[String]>(value: [])
            let dSig = stateManager.significantStateUpdateCompleted.start(next: { _ in
                _ = sigDone.swap(true)
            })
            let dAlert = stateManager.displayAlerts.start(next: { list in
                _ = alerts.modify { $0 + list.map(\.text) }
            })
            defer {
                dSig.dispose()
                dAlert.dispose()
            }
            stateManager.reset()
            let deadline = Date().addingTimeInterval(20.0)
            while Date() < deadline && !sigDone.with({ $0 }) {
                Thread.sleep(forTimeInterval: 0.01)
            }
            let finalPts = try host.first(account.postbox.transaction { tx -> Int32 in
                (tx.getState() as? AuthorizedAccountState)?.state?.pts ?? -1
            })
            result = [
                "sigDone": sigDone.with { $0 },
                "diffCount": engine.payloads("updates.getDifference").count,
                "dialogsCount": engine.payloads("messages.getDialogs").count,
                "finalPts": finalPts,
                "alerts": alerts.with { $0 }
            ]
        }
        return result
    case "fetchDifferenceSliceStateChanged":
        var result: [String: Any] = [:]
        try host.withAccount { account, engine in
            let (dir, mgr) = z3aTempAccountManager("slice")
            defer {
                host.drainManager(mgr)
                try? FileManager.default.removeItem(at: dir)
            }
            let held = DispatchGroup()
            held.enter()
            var released = false
            defer { if !released { held.leave() } }
            let sliceBytes = z3aStateBytes(input["slice"]!)
            let secondBytes = z3aStateBytes(input["second"]!)
            let emptyBytes = z3aStateBytes(input["empty"]!)
            engine.enqueue("updates.getDifference", [
                .value(sliceBytes),
                .after(held, delay: .milliseconds(1), secondBytes),
                .value(emptyBytes)
            ])
            _ = try host.first(account.postbox.transaction { tx -> Bool in
                tx.setState(AuthorizedAccountState(
                    isTestingEnvironment: true,
                    masterDatacenterId: 2,
                    peerId: account.peerId,
                    state: AuthorizedAccountState.State(pts: 1, qts: 1, date: 1, seq: 1),
                    invalidatedChannels: []
                ))
                return true
            })
            let stateManager = AccountStateManager(
                accountPeerId: account.peerId,
                accountManager: mgr,
                postbox: account.postbox,
                network: account.network,
                callSessionManager: nil,
                shouldKeepOnlinePresence: .single(false),
                applicationInForeground: .single(false),
                peerInputActivityManager: nil,
                auxiliaryMethods: account.auxiliaryMethods,
                ignoresShortSentMessages: false,
                syncCoreVariant: .old
            )
            let sigDone = Atomic<Bool>(value: false)
            let alerts = Atomic<[String]>(value: [])
            let dSig = stateManager.significantStateUpdateCompleted.start(next: { _ in
                _ = sigDone.swap(true)
            })
            let dAlert = stateManager.displayAlerts.start(next: { list in
                _ = alerts.modify { $0 + list.map(\.text) }
            })
            defer {
                dSig.dispose()
                dAlert.dispose()
            }
            stateManager.reset()
            let deadline1 = Date().addingTimeInterval(20.0)
            while Date() < deadline1 && engine.payloads("updates.getDifference").count < 2 {
                Thread.sleep(forTimeInterval: 0.01)
            }
            _ = try host.first(account.postbox.transaction { tx -> Bool in
                tx.setState(AuthorizedAccountState(
                    isTestingEnvironment: true,
                    masterDatacenterId: 2,
                    peerId: account.peerId,
                    state: AuthorizedAccountState.State(pts: 99, qts: 1, date: 5, seq: 1),
                    invalidatedChannels: []
                ))
                return true
            })
            released = true
            held.leave()
            let deadline2 = Date().addingTimeInterval(20.0)
            while Date() < deadline2 && !sigDone.with({ $0 }) {
                Thread.sleep(forTimeInterval: 0.01)
            }
            result = [
                "sigDone": sigDone.with { $0 },
                "diffCount": engine.payloads("updates.getDifference").count,
                "alerts": alerts.with { $0 }
            ]
        }
        return result
    case "stateManagerExtras":
        var result: [String: Any] = [:]
        try host.withAccount { account, engine in
            let (dir, mgr) = z3aTempAccountManager("extras")
            defer {
                host.drainManager(mgr)
                try? FileManager.default.removeItem(at: dir)
            }
            let channelId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(601))
            let channel = TelegramChannel(
                id: channelId,
                accessHash: .personal(2601),
                title: "Chan",
                username: nil,
                photo: [],
                creationDate: 1,
                version: 1,
                participationStatus: .member,
                info: .broadcast(.init(flags: [])),
                flags: [],
                restrictionInfo: nil,
                adminRights: nil,
                bannedRights: nil,
                defaultBannedRights: nil,
                usernames: [],
                storiesHidden: nil,
                nameColor: nil,
                backgroundEmojiId: nil,
                profileColor: nil,
                profileBackgroundEmojiId: nil,
                emojiStatus: nil,
                approximateBoostLevel: nil,
                subscriptionUntilDate: nil,
                verificationIconFileId: nil,
                sendPaidMessageStars: nil,
                linkedMonoforumId: nil,
                linkedCommunityId: nil
            )
            _ = try host.first(account.postbox.transaction { tx -> Bool in
                tx.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: account.peerId, state: nil, invalidatedChannels: []))
                updatePeersCustom(transaction: tx, peers: [channel], update: { _, updated in updated })
                tx.setPeerChatState(channelId, state: ChannelState(pts: 5, invalidatedPts: nil, synchronizedUntilMessageId: nil))
                return true
            })
            let replayer = FinalStateReplayer(
                accountManager: mgr,
                postbox: account.postbox,
                accountPeerId: account.peerId,
                encryptionProvider: account.network.encryptionProvider,
                auxiliaryMethods: account.auxiliaryMethods,
                messagesRemovedContext: MessagesRemovedContext(),
                storyReactionContext: StoryReactionContext(),
                storyRefreshContext: StoryRefreshContext(),
                storyViewRefreshContext: StoryViewRefreshContext()
            )
            let inlineOk = try host.first(resetRecordedChannelsInline(
                accountPeerId: account.peerId,
                postbox: account.postbox,
                network: account.network,
                replayer: replayer,
                channels: [(channel, 5)]
            ))
            let stateManager = AccountStateManager(
                accountPeerId: account.peerId,
                accountManager: mgr,
                postbox: account.postbox,
                network: account.network,
                callSessionManager: nil,
                shouldKeepOnlinePresence: .single(false),
                applicationInForeground: .single(false),
                peerInputActivityManager: nil,
                auxiliaryMethods: account.auxiliaryMethods,
                ignoresShortSentMessages: false,
                syncCoreVariant: .core
            )
            stateManager.setRefreshEnvironment(SyncCoreRefreshEnvironment(
                appConfigurationConfirmed: nil,
                transcriptionModelsEnabled: false,
                chatThemesEnabled: false,
                accountManager: mgr,
                termsOfServiceUpdated: { _ in },
                appUpdateInfoUpdated: { _ in },
                contactBirthdaysUpdated: { _ in }
            ))
            _ = try host.first(stateManager.addCustomOperation(.single(true)))
            transcriptionModelsRefreshRequests.putNext(())
            _ = try host.first(stateManager.addCustomOperation(.single(true)))
            _ = try host.first(account.postbox.transaction { tx -> Bool in
                tx.setState(AuthorizedAccountState(
                    isTestingEnvironment: true,
                    masterDatacenterId: 2,
                    peerId: account.peerId,
                    state: AuthorizedAccountState.State(pts: 1, qts: 1, date: 1, seq: 1),
                    invalidatedChannels: []
                ))
                return true
            })
            let held = DispatchGroup()
            held.enter()
            var released = false
            defer { if !released { held.leave() } }
            let diffBytes = z3aStateBytes(input["emptyDiff"]!)
            engine.enqueue("updates.getDifference", [.after(held, delay: .milliseconds(1), diffBytes)])
            let chanDiffBytes = z3aStateBytes(input["emptyChanDiff"]!)
            engine.enqueue("updates.getChannelDifference", [.after(held, delay: .milliseconds(1), chanDiffBytes)])
            let p1 = stateManager.standalonePollDifference().start()
            let channelPollDone = Atomic<Bool>(value: false)
            let p2 = stateManager.standalonePollChannel(peerId: channelId).start(completed: {
                _ = channelPollDone.swap(true)
            })
            defer { p2.dispose() }
            let deadline = Date().addingTimeInterval(20.0)
            while Date() < deadline && (engine.payloads("updates.getDifference").count < 1 || engine.payloads("updates.getChannelDifference").count < 1) {
                Thread.sleep(forTimeInterval: 0.01)
            }
            p1.dispose()
            released = true
            held.leave()
            let deadline2 = Date().addingTimeInterval(20.0)
            while Date() < deadline2 && !channelPollDone.with({ $0 }) {
                Thread.sleep(forTimeInterval: 0.01)
            }
            result = [
                "inlineOk": inlineOk,
                "diffReq": engine.payloads("updates.getDifference").count,
                "chanDiffReq": engine.payloads("updates.getChannelDifference").count,
                "chanDone": channelPollDone.with { $0 }
            ]
        }
        return result
    default:
        throw CocoaError(.featureUnsupported)
    }
}
#endif
