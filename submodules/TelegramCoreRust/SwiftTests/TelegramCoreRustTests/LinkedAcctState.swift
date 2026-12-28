#if RUST_REFERENCE
import Foundation
import NetworkPrimitives
import Postbox
import SwiftSignalKit
import TelegramApi
import XCTest
@testable import TelegramCore

private typealias StateFields = [String: Any]

private struct StateError: Error {
    let message: String
}

private func field<T>(_ value: StateFields, _ key: String) throws -> T {
    guard let result = value[key] as? T else { throw StateError(message: "missing \(key)") }
    return result
}

private func number(_ value: Any?) -> Int64? {
    (value as? NSNumber)?.int64Value
}

private func bytes(_ value: Any?) -> Data {
    Data((value as? [NSNumber] ?? []).map(\.uint8Value))
}

private func orNull(_ value: Any?) -> Any {
    value ?? NSNull()
}

private func peer(_ id: PeerId) -> [Any] {
    [Int(id.namespace._internalGetInt32Value()), id.id._internalGetInt64Value()]
}

private func message(_ id: MessageId) -> [Any] {
    peer(id.peerId) + [Int(id.namespace), Int(id.id)]
}

private func deletedId(_ id: DeletedMessageId) -> [Any] {
    switch id {
    case let .global(value): return ["global", value]
    case let .messageId(value): return ["message"] + message(value)
    }
}

private func balances(_ values: [PeerId: StarsAmount]) -> [Any] {
    values.sorted { $0.key.toInt64() < $1.key.toInt64() }.map { [$0.key.id._internalGetInt64Value(), $0.value.value, $0.value.nanos] as [Any] }
}

private func activity(_ value: PeerInputActivity) -> String {
    if case .typingText = value { return "typingText" }
    return "other"
}

private final class StateContext {
    let host: OfflineAccountCase
    let account: Account
    let engine: ScriptedEngine
    var manager: AccountStateManager
    let events = Atomic<[Any]>(value: [])
    let results = Atomic<[String: [Any]]>(value: [:])
    var subscriptions: [String: Disposable] = [:]
    var holds: [String: DispatchGroup] = [:]
    let accountsDirectory = FileManager.default.temporaryDirectory.appendingPathComponent("linked-acct-state-\(UUID().uuidString)")

    init(host: OfflineAccountCase, account: Account, engine: ScriptedEngine) {
        self.host = host
        self.account = account
        self.engine = engine
        self.manager = account.stateManager
    }

    func close() {
        for group in holds.values { group.leave() }
        holds = [:]
        for subscription in subscriptions.values { subscription.dispose() }
        subscriptions = [:]
        _ = try? host.first(account.postbox.transaction { _ in true })
        try? FileManager.default.removeItem(at: accountsDirectory)
    }

    func wait(_ label: String, _ condition: () throws -> Bool) throws {
        let deadline = Date().addingTimeInterval(30)
        while try !condition() {
            guard Date() < deadline else { throw StateError(message: "timed out waiting for \(label)") }
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }
    }

    func log(_ value: [Any]) {
        _ = events.modify { $0 + [value] }
    }

    func watch<T>(_ name: String, _ signal: Signal<T, NoError>, _ describe: @escaping (T) -> [Any]) {
        subscriptions[name] = signal.start(next: { [weak self] value in
            self?.log([name] + describe(value))
        })
    }

    func watchAll(_ names: [String]) throws {
        for name in names {
            switch name {
            case "notification":
                watch(name, manager.notificationMessages) { list in
                    [list.map { entry in [entry.0.map { message($0.id) }, entry.2, orNull(entry.3?.info.title)] as [Any] }]
                }
            case "reaction":
                watch(name, manager.reactionNotifications) { list in
                    [list.map { entry in [peer(entry.reactionAuthor.id), message(entry.message.id), entry.timestamp] as [Any] }]
                }
            case "alert":
                watch(name, manager.displayAlerts) { list in [list.map { [$0.text, $0.isDropAuth] as [Any] }] }
            case "dismiss":
                watch(name, manager.dismissBotWebViews) { [$0] }
            case "join":
                watch(name, manager.joinChatWebViewDecisions) { list in
                    [list.map { [peer($0.peerId), $0.queryId, String(describing: $0.result)] as [Any] }]
                }
            case "external":
                watch(name, manager.externallyUpdatedPeerIds) { list in [list.sorted { $0.toInt64() < $1.toInt64() }.map(peer)] }
            case "terms":
                watch(name, manager.termsOfServiceUpdate) { value in [orNull(value.map { [$0.id, $0.text, orNull($0.ageConfirmation)] as [Any] })] }
            case "appUpdate":
                watch(name, manager.appUpdateInfo) { value in [orNull(value.map { [$0.blocking, $0.version, $0.text] as [Any] })] }
            case "birthdays":
                watch(name, manager.contactBirthdays) { value in
                    [value.sorted { $0.key.toInt64() < $1.key.toInt64() }.map { [$0.key.id._internalGetInt64Value(), $0.value.day, $0.value.month, orNull($0.value.year)] as [Any] }]
                }
            case "incomingRead":
                watch(name, manager.appliedIncomingReadMessages) { [$0.map(message)] }
            case "significant":
                watch(name, manager.significantStateUpdateCompleted) { _ in [] }
            case "authorizations":
                watch(name, manager.authorizationListUpdates) { _ in [] }
            case "threadRead":
                watch(name, manager.threadReadStateUpdates) { value in
                    func list(_ values: [PeerAndBoundThreadId: MessageId.Id]) -> [Any] {
                        values.sorted { $0.value < $1.value }.map { peer($0.key.peerId) + [$0.key.threadId, Int($0.value)] }
                    }
                    return [list(value.incoming), list(value.outgoing)]
                }
            case "participants":
                watch(name, manager.groupCallParticipantUpdates) { list in [list.map(\.0)] }
            case "callMessages":
                watch(name, manager.groupCallMessageUpdates) { list in [list.count] }
            case "deleted":
                watch(name, manager.deletedMessages) { [$0.map(deletedId)] }
            case "story":
                watch(name, manager.storyUpdates) { list in
                    [list.map { update -> [Any] in
                        switch update {
                        case let .deleted(peerId, id): return ["deleted", peer(peerId), id]
                        case let .added(peerId, item): return ["added", peer(peerId), item.id]
                        case let .read(peerId, maxId): return ["read", peer(peerId), maxId]
                        default: return ["other"]
                        }
                    }]
                }
            case "stickersArchived":
                watch(name, manager.installedStickerPacksArchivedEvents) { [$0] }
            case "botPreview":
                watch(name, manager.botPreviewUpdates) { list in
                    [list.map { update -> [Any] in
                        switch update {
                        case let .added(peerId, language, _): return ["added", peer(peerId), orNull(language)]
                        case let .deleted(peerId, language, ids): return ["deleted", peer(peerId), orNull(language), ids.map { [$0.namespace, $0.id] as [Any] }]
                        }
                    }]
                }
            case "forceStars":
                watch(name, manager.forceSendPendingStarsReaction) { [message($0)] }
            case "forcePaid":
                watch(name, manager.forceSendPendingPaidMessage) { [peer($0)] }
            case "commitPaid":
                watch(name, manager.commitSendPendingPaidMessage) { [message($0)] }
            case "sentScheduled":
                watch(name, manager.sentScheduledMessageIds) { [$0.sorted { $0.id < $1.id }.map(message)] }
            case "stars":
                watch(name, manager.updatedStarsBalance()) { [balances($0)] }
            case "ton":
                watch(name, manager.updatedTonBalance()) { [balances($0)] }
            case "revenue":
                watch(name, manager.updatedStarsRevenueStatus()) { value in
                    [value.sorted { $0.key.toInt64() < $1.key.toInt64() }.map { entry -> [Any] in
                        [entry.key.id._internalGetInt64Value(), entry.value.currentBalance.amount.value, entry.value.availableBalance.amount.value, entry.value.overallRevenue.amount.value, entry.value.withdrawEnabled, orNull(entry.value.nextWithdrawalTimestamp)]
                    }]
                }
            case "auction":
                watch(name, manager.updatedStarGiftAuctionState()) { value in [value.keys.sorted()] }
            case "myAuction":
                watch(name, manager.updatedStarGiftAuctionMyState()) { value in
                    [value.sorted { $0.key < $1.key }.map { [$0.key, orNull($0.value.bidAmount), $0.value.acquiredCount] as [Any] }]
                }
            case "walletTransfer":
                watch(name, manager.walletTransferUpdates()) { [$0.count] }
            case "tonConnect":
                watch(name, manager.walletTonConnectUpdates()) { list in
                    [list.map { event -> [Any] in
                        if case let .pendingDisconnect(sessionIds) = event { return ["pending", sessionIds] }
                        return ["session"]
                    }]
                }
            case "walletState":
                watch(name, manager.walletStateUpdates()) { _ in [] }
            case "agent":
                watch(name, manager.agentSettingsUpdates()) { _ in [] }
            case "starRef":
                watch(name, manager.starRefBotConnectionEvents()) { event in
                    if case let .remove(peerId, url) = event { return [peer(peerId), url] }
                    return ["add"]
                }
#if os(macOS)
            case "transcription":
                watch(name, manager.audioFileTranscriptionUpdates()) { value in [value.id, value.text, value.isPending] }
#endif
            case "updating":
                watch(name, manager.isUpdating) { [$0] }
            case "updatingChatList":
                watch(name, manager.isUpdatingChatList) { [$0] }
            case "launched":
                watch(name, manager.hasLaunched) { [$0] }
            case "channelPolls":
                watch(name, manager.channelPolls(peerId: PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(5)))) { [$0] }
            case "reactionEvents":
                watch(name, manager.reactionNotifications) { list in
                    [list.map { entry -> [Any] in
                        if case let .builtin(value) = entry.reaction { return [peer(entry.reactionAuthor.id), message(entry.message.id), value] }
                        return ["other"]
                    }]
                }
            case "premium":
                manager.isPremiumUpdated = { [weak self] in self?.log(["premium"]) }
            case "configRequested":
                manager.updateConfigRequested = { [weak self] in self?.log(["configRequested"]) }
            case "threadCommits":
                watch(name, manager.historyThreadCommits(peerId: account.peerId, threadId: 1)) { _ in [] }
            default:
                throw StateError(message: "signal \(name)")
            }
        }
    }

    func peerId(_ step: StateFields) throws -> PeerId {
        let id = try XCTUnwrap(number(step["peer"]))
        let namespace: PeerId.Namespace
        switch step["kind"] as? String {
        case "channel": namespace = Namespaces.Peer.CloudChannel
        case "group": namespace = Namespaces.Peer.CloudGroup
        default: namespace = Namespaces.Peer.CloudUser
        }
        return PeerId(namespace: namespace, id: PeerId.Id._internalFromInt64Value(id))
    }

    func channelPeerId(_ id: Int64) -> PeerId {
        PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(id))
    }

    func messageId(_ step: StateFields) throws -> MessageId {
        MessageId(peerId: try peerId(step), namespace: Namespaces.Message.Cloud, id: Int32(try XCTUnwrap(number(step["id"]))))
    }

    func webpage(_ id: Int64) -> Signal<TelegramMediaWebpage?, NoError> {
        manager.updatedWebpage(MediaId(namespace: Namespaces.Media.CloudWebpage, id: id))
    }

    func record<T>(_ name: String, _ signal: Signal<T, NoError>, _ describe: @escaping (T) -> Any) {
        let results = self.results
        _ = results.modify { current in
            var current = current
            current[name] = []
            return current
        }
        subscriptions[name] = signal.start(next: { value in
            let described = describe(value)
            _ = results.modify { current in
                var current = current
                current[name, default: []].append(described)
                return current
            }
        }, completed: {
            _ = results.modify { current in
                var current = current
                current[name, default: []].append("completed")
                return current
            }
        })
    }

    func drainManager() throws {
        _ = try host.first(manager.priorityProbe())
    }

    func step(_ step: StateFields) throws -> Any {
        switch try field(step, "op") as String {
        case "seed":
            let users = (step["users"] as? [Any] ?? []).compactMap(number)
            try host.seedUsers(users, in: account)
            let channels = (step["channels"] as? [Any] ?? []).compactMap(number).map { id -> Peer in
                TelegramChannel(id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(id)), accessHash: .personal(id + 2000), title: "Channel", username: nil, photo: [], creationDate: 1, version: 1, participationStatus: .member, info: .group(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
            }
            let groups = (step["groups"] as? [Any] ?? []).compactMap(number).map { id -> Peer in
                TelegramGroup(id: PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(id)), title: "Group", photo: [], participantCount: 2, role: .member, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 1, version: 1)
            }
            _ = try host.first(account.postbox.transaction { transaction -> Bool in
                updatePeersCustom(transaction: transaction, peers: channels + groups, update: { _, updated in updated })
                return true
            })
        case "authorize":
            let peerId = account.peerId
            let pts = Int32(number(step["pts"]) ?? 1)
            let invalidated = (step["invalid"] as? [[Any]] ?? []).map { fields in
                AuthorizedAccountState.InvalidatedChannel(peerId: channelPeerId(number(fields[0]) ?? 0), pts: number(fields[1]).map { Int32($0) }, validityMarker: number(fields[2]) ?? 0)
            }
            _ = try host.first(account.postbox.transaction { transaction -> Bool in
                let inner = step["noState"] as? Bool == true ? nil : AuthorizedAccountState.State(pts: pts, qts: 0, date: 1, seq: 0)
                transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: peerId, state: inner, invalidatedChannels: invalidated))
                return true
            })
        case "leanManager":
            let accounts = AccountManager<TelegramAccountManagerTypes>(basePath: accountsDirectory.path, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
            let variant: LeanSyncCoreVariant = step["oneMachine"] as? Bool == true ? .oneMachine : .core
            manager = AccountStateManager(accountPeerId: account.peerId, accountManager: accounts, postbox: account.postbox, network: account.network, callSessionManager: nil, shouldKeepOnlinePresence: .single(false), applicationInForeground: .single(true), peerInputActivityManager: nil, auxiliaryMethods: account.auxiliaryMethods, ignoresShortSentMessages: false, syncCoreVariant: variant)
        case "connected":
            account.network.mockConnectionStatus = .online(proxyAddress: nil)
        case "unauthorized":
            _ = try host.first(account.postbox.transaction { transaction -> Bool in
                transaction.setState(UnauthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, contents: .empty))
                return true
            })
        case "invalidated":
            return try host.first(account.postbox.transaction { transaction -> [[Any]] in
                guard let state = transaction.getState() as? AuthorizedAccountState else { return [] }
                return state.invalidatedChannels.map { [$0.peerId.id._internalGetInt64Value(), orNull($0.pts), $0.validityMarker == 0] }
            })
        case "appConfig":
            let keys: [String] = try field(step, "keys")
            _ = try host.first(account.postbox.transaction { transaction -> Bool in
                let data = JSON.dictionary(Dictionary(uniqueKeysWithValues: keys.map { ($0, JSON.bool(true)) }))
                transaction.setPreferencesEntry(key: PreferencesKeys.appConfiguration, value: PreferencesEntry(AppConfiguration(data: data, hash: 1)))
                return true
            })
        case "hold":
            let name: String = try field(step, "name")
            let group = DispatchGroup()
            group.enter()
            holds[name] = group
            engine.enqueue(try field(step, "method"), [.after(group, delay: .milliseconds(0), bytes(step["reply"]))])
        case "release":
            holds.removeValue(forKey: try field(step, "name"))?.leave()
        case "possiblyDelivered":
            manager.removePossiblyDeliveredMessages(uniqueIds: [try XCTUnwrap(number(step["random"])): try peerId(step)])
            try drainManager()
        case "seedMessage":
            let id = try messageId(step)
            let incoming = step["incoming"] as? Bool == true
            let stored = StoreMessage(id: .Id(id), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: Int32(try XCTUnwrap(number(step["date"]))), flags: incoming ? [.Incoming] : [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: incoming ? id.peerId : account.peerId, text: "seeded", attributes: [], media: [])
            _ = try host.first(account.postbox.transaction { transaction -> Bool in
                let _ = transaction.addMessages([stored], location: .UpperHistoryBlock)
                return true
            })
        case "stored":
            let id = try messageId(step)
            let present: Bool = try field(step, "present")
            try wait("message \(id.id) present \(present)") {
                try host.first(account.postbox.transaction { $0.getMessage(id) != nil }) == present
            }
        case "channelState":
            let peerId = channelPeerId(try XCTUnwrap(number(step["peer"])))
            let pts = number(step["pts"])
            return try host.first(account.postbox.transaction { transaction -> Any in
                if let pts {
                    transaction.setPeerChatState(peerId, state: ChannelState(pts: Int32(pts), invalidatedPts: nil, synchronizedUntilMessageId: nil))
                    return NSNull()
                }
                return orNull((transaction.getPeerChatState(peerId) as? ChannelState)?.pts)
            })
        case "channelPoll":
            record(try field(step, "name"), manager.standalonePollChannel(peerId: channelPeerId(try XCTUnwrap(number(step["peer"]))))) { _ in NSNull() }
        case "pollOnce":
            let signal = pollChannelOnce(accountPeerId: account.peerId, postbox: account.postbox, network: account.network, peerId: channelPeerId(try XCTUnwrap(number(step["peer"]))), stateManager: manager, delayCompletion: false)
            record(try field(step, "name"), signal) { $0 }
        case "cachedPhoto":
            let resource = CloudPhotoSizeMediaResource(datacenterId: 2, photoId: try XCTUnwrap(number(step["photo"])), accessHash: 9, sizeSpec: "s", size: nil, fileReference: Data())
            var content = Data()
            try wait("cached photo") {
                guard let path = account.postbox.mediaBox.completedResourcePath(resource), let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else { return false }
                content = data
                return true
            }
            return [UInt8](content)
        case "fallbacks":
            let channel = channelPeerId(5)
            let entry = MessageHistoryHolesViewEntry(hole: .peer(MessageHistoryViewPeerHole(peerId: channel, namespace: Namespaces.Message.Cloud, threadId: nil)), direction: .range(start: MessageId(peerId: channel, namespace: Namespaces.Message.Cloud, id: 100), end: MessageId(peerId: channel, namespace: Namespaces.Message.Cloud, id: 1)), space: .everywhere, count: 10, userId: nil)
            manager.showChatListHoles([])
            manager.showTopicListHoles([])
            manager.messagesRemovedContext.addIsMessagesDeletedInteractively(ids: [])
            manager.messagesRemovedContext.addIsMessagesDeletedRemotely(ids: [])
            try host.first(manager.fillMessageCounter(key: MessageCounterKey(peerId: channel, threadId: nil, kind: MessageCounterKind(rawValue: 1)), range: 1 ... 10))
            let opener = try host.first(manager.fillOpenerHole(entry, occupied: true))
            let sparse = try host.first(manager.fillSparseHole(entry))
            try host.first(manager.historyFillEnded(entry))
            manager.channelPolls(peerId: channel).start().dispose()
            try drainManager()
            return [opener == nil, sparse == nil, engine.payloads("messages.getHistory").count] as [Any]
        case "online":
            account.shouldKeepOnlinePresence.set(.single(try field(step, "value")))
        case "resetDelays":
            return (step["attempts"] as? [Any] ?? []).compactMap(number).map { AccountStateManager.consecutiveResetDelay(Int($0)) }
        case "state":
            return try host.first(account.postbox.transaction { transaction -> [Any] in
                guard let state = (transaction.getState() as? AuthorizedAccountState)?.state else { return [] }
                return [state.pts, state.qts, state.date, state.seq]
            })
        case "reply":
            let replies = (step["replies"] as? [Any] ?? []).map { value -> ScriptedEngine.Reply in
                if let text = value as? String { return .error(text) }
                return .value(bytes(value))
            }
            engine.enqueue(try field(step, "method"), replies)
        case "requests":
            let method: String = try field(step, "method")
            let count = Int(try XCTUnwrap(number(step["count"])))
            try wait("\(method) requests") { engine.payloads(method).count >= count }
            return engine.payloads(method).map { [UInt8]($0) }
        case "requestCount":
            try drainManager()
            return engine.payloads(try field(step, "method")).count
        case "pause":
            Thread.sleep(forTimeInterval: 0.3)
        case "watch":
            try watchAll(try field(step, "signals"))
            try drainManager()
        case "watchWebpage":
            let id = try XCTUnwrap(number(step["id"]))
            let name: String = try field(step, "name")
            watch(name, webpage(id)) { value in
                guard let value else { return [NSNull()] }
                switch value.content {
                case let .Pending(date, url): return [["pending", value.webpageId.id, date, orNull(url)] as [Any]]
                case .Loaded: return [["loaded", value.webpageId.id] as [Any]]
                }
            }
            try drainManager()
        case "unwatch":
            subscriptions.removeValue(forKey: try field(step, "name"))?.dispose()
            try drainManager()
        case "events":
            let count = Int(try XCTUnwrap(number(step["count"])))
            try wait("\(count) events, got \(events.with { $0 })") { events.with { $0.count } >= count }
            Thread.sleep(forTimeInterval: 0.2)
            try drainManager()
            return events.swap([])
        case "reset":
            manager.reset()
        case "updates":
            let parsed = try XCTUnwrap(Api.parse(TelegramApi.Buffer(data: bytes(step["bytes"]))) as? Api.Updates)
            manager.addUpdates(parsed)
        case "poll":
            let name: String = try field(step, "name")
            record(name, manager.pollStateUpdateCompletion()) { $0.map(message) }
        case "standalonePoll":
            record(try field(step, "name"), manager.standalonePollDifference()) { $0 }
        case "custom":
            let values = Signal<Int, NoError> { subscriber in
                subscriber.putNext(1)
                subscriber.putNext(2)
                subscriber.putCompletion()
                return EmptyDisposable
            }
            record(try field(step, "name"), manager.addCustomOperation(values), { $0 })
        case "customError":
            let name: String = try field(step, "name")
            let results = self.results
            _ = results.modify { current in
                var current = current
                current[name] = []
                return current
            }
            let signal = Signal<Int, StateError> { subscriber in
                subscriber.putNext(3)
                subscriber.putError(StateError(message: "custom failure"))
                return EmptyDisposable
            }
            func append(_ value: Any) {
                _ = results.modify { current in
                    var current = current
                    current[name, default: []].append(value)
                    return current
                }
            }
            subscriptions[name] = manager.addCustomOperation(signal).start(next: { append($0) }, error: { append($0.message) }, completed: { append("completed") })
        case "results":
            let name: String = try field(step, "name")
            let count = Int(try XCTUnwrap(number(step["count"])))
            try wait("\(count) results of \(name)") { (results.with { $0[name] }?.count ?? 0) >= count }
            Thread.sleep(forTimeInterval: 0.1)
            return results.with { $0[name] ?? [] }
        case "dispose":
            subscriptions.removeValue(forKey: try field(step, "name"))?.dispose()
            try drainManager()
        case "deletedLookup":
            let ids = try (try field(step, "ids") as [StateFields]).map(messageId)
            return [manager.synchronouslyIsMessageDeletedInteractively(ids: ids).map(message), manager.synchronouslyIsMessageDeletedRemotely(ids: ids).map(message)]
        case "inject":
            try inject(step)
            try drainManager()
        case "corePathOnly":
            return try corePathOnly()
        case "incomingCall":
            let data = bytes(step["bytes"])
            let extracted = AccountStateManager.extractIncomingCallUpdate(data: data).map { value -> [Any] in
                [value.callId, value.callAccessHash, value.timestamp, peer(value.peer.id), value.isVideo, value.isConference]
            }
            let done = Atomic<[Any]>(value: [])
            manager.processIncomingCallUpdate(data: data, completion: { result in
                _ = done.modify { $0 + [orNull(result.map { [peer($0.0.peerId), $0.0.isVideo] as [Any] })] }
            })
            try wait("call completion") { done.with { !$0.isEmpty } }
            Thread.sleep(forTimeInterval: 0.05)
            return [orNull(extracted), done.with { $0 }] as [Any]
        default:
            throw StateError(message: "op")
        }
        return NSNull()
    }

    func inject(_ step: StateFields) throws {
        switch try field(step, "kind_") as String {
        case "stories":
            manager.injectStoryUpdates(updates: [.read(peerId: try peerId(step), maxId: 4), .deleted(peerId: try peerId(step), id: 2)])
        case "stickersArchived":
            manager.installedStickerPacksArchived(count: Int(try XCTUnwrap(number(step["count"]))))
        case "botPreview":
            manager.injectBotPreviewUpdates(updates: [.deleted(peerId: try peerId(step), language: "en", ids: [MediaId(namespace: 1, id: 8)])])
        case "forceStars":
            manager.forceSendPendingStarsReaction(messageId: try messageId(step))
        case "forcePaid":
            manager.forceSendPendingPaidMessage(peerId: try peerId(step))
        case "commitPaid":
            manager.commitSendPendingPaidMessage(messageId: try messageId(step))
        case "incomingRead":
            manager.notifyAppliedIncomingReadMessages([try messageId(step)])
        case "deleted":
            manager.notifyDeletedMessages(messageIds: [try messageId(step)])
        case "terms":
            let value = step["id"] as? String
            manager.modifyTermsOfServiceUpdate { _ in value.map { TermsOfServiceUpdate(id: $0, text: "terms", entities: [], ageConfirmation: 18) } }
        case "appUpdate":
            let value = step["version"] as? String
            manager.modifyAppUpdateInfo { _ in value.map { AppUpdateInfo(blocking: true, version: $0, text: "update", entities: []) } }
        case "birthdays":
            let value = number(step["day"])
            let id = try peerId(step)
            manager.modifyContactBirthdays { current in
                var current = current
                current[id] = value.map { TelegramBirthday(day: Int32($0), month: 2, year: nil) }
                return current
            }
        case "starRef":
            manager.addStarRefBotConnectionEvent(event: .remove(peerId: try peerId(step), url: "https://t.me/x"))
        default:
            throw StateError(message: "inject")
        }
    }

    func corePathOnly() throws -> Any {
        let channel = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(5))
        manager.channelWatched(channel)
        manager.channelOpened(channel)
        manager.channelsListedWithoutState([])
        manager.channelsListedWithoutState([(peerId: channel, pts: 1, reachable: true)])
        manager.channelUnwatched(channel)
        manager.showReadStates([:], threads: false)
        manager.showMessageCounters(context: 1, keys: [])
        manager.showStoredReadAlls(kind: MessageCounterKind(rawValue: 1), stored: [:])
        manager.stopOutbox(tag: .pinnedChats)
        manager.setPendingMessageReferences(account.viewTracker.pendingMessageReferences)
        manager.showHistoryHoles([], pendingReferences: nil)
        manager.resetHistoryPeer(channel)
        manager.showPreloadHoles([])
        manager.showThreadHole(context: 1, entry: nil)
        manager.showHistoryValidations(view: 1, batches: [])
        manager.refreshDue(.transcriptionModels)
        _ = try host.first(account.postbox.transaction { [manager] transaction -> Bool in
            manager.registerStoredReferences(transaction: transaction, messages: [])
            return true
        })
        let probe = try host.first(manager.priorityProbe())
        let refreshes = try host.first(manager.refreshesOnCore)
        let recording = try host.first(manager.syncCoreRecording())
        try host.first(manager.channelWorkSettled())
        let recorder = manager.withSyncCoreRecorder { $0 == nil }
        return [
            probe.held, probe.phase, probe.capReleases, refreshes, recording == nil, recorder,
            orNull(manager.syncCoreHostName()), orNull(manager.syncCoreExtensionHostName()), manager.usesLeanSyncCore
        ] as [Any]
    }
}

func observeLinkedAcctState(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var output: Any = NSNull()
    try host.withAccount { account, engine in
        let context = StateContext(host: host, account: account, engine: engine)
        defer { context.close() }
        let steps: [StateFields] = try field(input, "steps")
        output = try steps.enumerated().map { index, step -> Any in
            do {
                return try context.step(step)
            } catch {
                throw StateError(message: "step \(index): \(error)")
            }
        }
    }
    return output
}
#endif
