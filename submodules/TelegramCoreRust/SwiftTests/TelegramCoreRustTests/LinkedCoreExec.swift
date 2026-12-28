#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

func coreExecPeerId(_ value: Any) -> PeerId {
    let fields = value as! [Int64]
    return PeerId(namespace: ._internalFromInt32Value(Int32(fields[0])), id: ._internalFromInt64Value(fields[1]))
}

func coreExecBytes(_ value: Any) -> Data {
    Data((value as! [Int]).map { UInt8($0) })
}

func coreExecPeerValue(_ id: PeerId) -> [Int64] {
    [Int64(id.namespace._internalGetInt32Value()), id.id._internalGetInt64Value()]
}

private final class CoreExecChainingEngine: NetworkEngineFactory, NetworkEngine, NetworkEngineSession, NetworkEngineRequestService {
    let kind: NetworkEngineKind = .rust
    let datacenterId = 2
    var requestService: NetworkEngineRequestService { self }
    private let inner: ScriptedEngine
    private let chains: Bool
    private let sent = Atomic<[(WrappedRequestMetadata, Int64)]>(value: [])

    init(_ inner: ScriptedEngine, chains: Bool) {
        self.inner = inner
        self.chains = chains
    }

    func makeEngine(context: MTContext) -> NetworkEngine { self }
    func makeSession(datacenterId: Int, role: NetworkEngineSessionRole, usageCalculationInfo: MTNetworkUsageCalculationInfo?, delegate: NetworkEngineSessionDelegate?) -> NetworkEngineSession { self }
    func setPaused(_ paused: Bool) {}
    func setOnline(_ online: Bool) {}
    func awaitLaunchLead() {}
    func addUpdateSink(_ sink: NetworkEngineUpdateSink) {}
    func stop() {}

    func add(_ request: NetworkEngineRequest) -> Disposable {
        var id: Int64 = 0
        var chained: Int64 = 0
        let _ = self.sent.modify { sent in
            id = Int64(1000 + sent.count)
            if self.chains, let dependsOn = request.dependsOn, let match = sent.last(where: { dependsOn($0.0) }) {
                chained = match.1
            }
            return sent + [(request.metadata, id)]
        }
        return self.inner.add(NetworkEngineRequest(payload: request.payload, metadata: request.metadata, shortMetadata: request.shortMetadata, parse: request.parse, options: request.options, shouldContinueAfterError: { request.shouldContinueAfterError($0) }, dependsOn: request.dependsOn, acknowledged: request.acknowledged, progress: request.progress, completed: { result in
            switch result {
            case let .success(response):
                request.completed(.success(.init(result: response.result, info: .init(timestamp: response.info.timestamp, networkType: 0, duration: 0, answeredMessageId: id, chainedToMessageId: chained))))
            case .failure:
                request.completed(result)
            }
        }))
    }
}

final class CoreExecDriver {
    let host: OfflineAccountCase
    let account: Account
    let engine: ScriptedEngine
    var manager: AccountStateManager?
    let network: Network
    let accountManager: AccountManager<TelegramAccountManagerTypes>
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent("core-exec-\(UUID().uuidString)")
    let foreground = ValuePromise<Bool>(false)
    private let updating = Atomic<[Bool]>(value: [])
    private let notified = Atomic<[[Int64]]>(value: [])
    var subscriptions: [Disposable] = []
    private var gates: [String: DispatchGroup] = [:]
    var observations: [Any] = []
    var channelSnapshots: [Peer] = []
    var extra: (CoreExecDriver, [Any]) throws -> Bool = { _, _ in false }
    var barriers: [Atomic<[[Int64]]?>] = []
    var channelPollLogs: [Atomic<[Int]>] = []

    init(_ input: [String: Any], host: OfflineAccountCase, account: Account, engine: ScriptedEngine) throws {
        self.host = host
        self.account = account
        self.engine = engine
        if let chains = input["chain"] as? Bool {
            try FileManager.default.createDirectory(at: self.directory, withIntermediateDirectories: true)
            self.network = Network.makeForTesting(engine: CoreExecChainingEngine(engine, chains: chains), basePath: self.directory.path, encryptionProvider: SessionContractEncryptionProvider())
        } else {
            self.network = account.network
        }
        self.network.shouldKeepConnection.set(.single(true))
        self.accountManager = AccountManager<TelegramAccountManagerTypes>(basePath: self.directory.path, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
        for (method, replies) in input["replies"] as? [String: [[String: Any]]] ?? [:] {
            engine.enqueue(method, replies.map { self.reply($0) })
        }
        for (method, fixed) in input["routes"] as? [String: [String: Any]] ?? [:] {
            let reply = self.reply(fixed)
            engine.route(method) { _ in reply }
        }
        for seed in input["seed"] as? [[Any]] ?? [] {
            try self.seed(seed)
        }
        let manager = AccountStateManager(accountPeerId: account.peerId, accountManager: self.accountManager, postbox: account.postbox, network: self.network, callSessionManager: nil, shouldKeepOnlinePresence: .single(false), applicationInForeground: self.foreground.get(), peerInputActivityManager: nil, auxiliaryMethods: account.auxiliaryMethods, ignoresShortSentMessages: false, gapWaitTimeout: input["gap"] as? Double ?? 0.05, syncCoreVariant: (input["variant"] as? String) == "oneMachine" ? .oneMachine : .core)
        self.manager = manager
        self.subscriptions.append(manager.isUpdating.start(next: { [updating = self.updating] (value: Bool) in
            let _ = updating.modify { $0 + [value] }
        }))
        self.subscriptions.append(manager.notificationMessages.start(next: { [notified = self.notified] (batch: [([Message], PeerGroupId, Bool, MessageHistoryThreadData?)]) in
            let ids = batch.flatMap { $0.0 }.map { coreExecPeerValue($0.id.peerId) + [Int64($0.id.id)] }
            let _ = notified.modify { $0 + [ids.flatMap { $0 }] }
        }))
    }

    func finish() {
        self.subscriptions.forEach { $0.dispose() }
        self.subscriptions = []
        self.manager = nil
        for (_, gate) in self.gates {
            gate.leave()
        }
        self.gates = [:]
        self.host.drainManager(self.accountManager)
        try? FileManager.default.removeItem(at: self.directory)
    }

    private func reply(_ value: [String: Any]) -> ScriptedEngine.Reply {
        if let error = value["error"] as? [Any] {
            if let name = value["gate"] as? String {
                let group = DispatchGroup()
                group.enter()
                self.gates[name] = group
                return .gatedError(group, Int32(error[0] as! Int), error[1] as! String)
            }
            return .rpcError(Int32(error[0] as! Int), error[1] as! String)
        }
        let data = coreExecBytes(value["ok"]!)
        if let name = value["gate"] as? String {
            let group = DispatchGroup()
            group.enter()
            self.gates[name] = group
            return .after(group, delay: .milliseconds(0), data)
        }
        return .value(data)
    }

    func transaction<T>(_ f: @escaping (Transaction) -> T) throws -> T {
        try self.host.first(self.account.postbox.transaction(f))
    }

    private func seed(_ seed: [Any]) throws {
        let kind = seed[0] as! String
        switch kind {
        case "state":
            let values = seed[1] as? [Int32]
            let accountPeerId = self.account.peerId
            let user = self.host.fixtureUser(accountPeerId.id._internalGetInt64Value())
            let invalidated = (seed.count > 2 ? seed[2] as! [[Any]] : []).map { fields in
                AuthorizedAccountState.InvalidatedChannel(peerId: coreExecPeerId(fields[0]), pts: (fields[1] as? Int).map { Int32($0) }, validityMarker: Int64(fields[2] as! Int))
            }
            try self.transaction { transaction in
                transaction.setState(AuthorizedAccountState(isTestingEnvironment: false, masterDatacenterId: 2, peerId: accountPeerId, state: values.map { AuthorizedAccountState.State(pts: $0[0], qts: $0[1], date: $0[2], seq: $0[3]) }, invalidatedChannels: invalidated))
                updatePeersCustom(transaction: transaction, peers: [user], update: { _, updated in updated })
            }
        case "user", "channel", "group", "megagroup":
            let id = coreExecPeerId(seed[1])
            let options = seed.count > 2 ? seed[2] as! [String: Any] : [:]
            let peer: Peer
            if kind == "user" {
                peer = self.host.fixtureUser(id.id._internalGetInt64Value())
            } else if kind == "group" {
                peer = TelegramGroup(id: id, title: "Group", photo: [], participantCount: 2, role: .member, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 1, version: 1)
            } else {
                var flags = TelegramChannelFlags()
                if options["forum"] != nil {
                    flags.insert(.isForum)
                }
                peer = TelegramChannel(id: id, accessHash: options["noHash"] == nil ? .personal(1) : nil, title: "Channel", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: options["left"] == nil ? .member : .left, info: kind == "channel" ? .broadcast(TelegramChannelBroadcastInfo(flags: [])) : .group(TelegramChannelGroupInfo(flags: [])), flags: flags, restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
            }
            try self.transaction { transaction in
                updatePeersCustom(transaction: transaction, peers: [peer], update: { _, updated in updated })
                if let pts = options["pts"] as? Int {
                    transaction.setPeerChatState(id, state: ChannelState(pts: Int32(pts), invalidatedPts: (options["invalidatedPts"] as? Int).map { Int32($0) }, synchronizedUntilMessageId: nil))
                }
                if options["unlisted"] == nil {
                    transaction.updatePeerChatListInclusion(id, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: minTimestampForPeerInclusion(peer)))
                    transaction.updateCurrentPeerNotificationSettings([id: TelegramPeerNotificationSettings.defaultSettings])
                }
            }
        case "message":
            let peerId = coreExecPeerId(seed[1])
            let id = Int32(seed[2] as! Int)
            let options = seed.count > 3 ? seed[3] as! [String: Any] : [:]
            let threadId: Int64? = (options["thread"] as? Int).map { Int64($0) } ?? (peerId.namespace == Namespaces.Peer.CloudChannel ? 1 : nil)
            var flags: StoreMessageFlags = []
            if options["outgoing"] == nil {
                flags.insert(.Incoming)
            }
            var attributes: [MessageAttribute] = []
            if options["mention"] != nil {
                attributes.append(ConsumablePersonalMentionMessageAttribute(consumed: false, pending: false))
            }
            if options["content"] != nil {
                attributes.append(ConsumableContentMessageAttribute(consumed: false))
            }
            if let reaction = options["reaction"] as? Int {
                attributes.append(ReactionsMessageAttribute(canViewList: true, isTags: false, reactions: [MessageReaction(value: .builtin("👍"), count: 1, chosenOrder: nil)], recentPeers: [ReactionsMessageAttribute.RecentPeer(value: .builtin("👍"), isLarge: false, isUnseen: true, isMy: false, peerId: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(Int64(reaction))), timestamp: 1)], topPeers: []))
            }
            let message = StoreMessage(id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: id), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: threadId, timestamp: Int32(options["date"] as? Int ?? (1000 + Int(id))), flags: flags, tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: peerId.namespace == Namespaces.Peer.CloudUser ? peerId : nil, text: options["text"] as? String ?? "seeded", attributes: attributes, media: [])
            try self.transaction { transaction in
                let _ = transaction.addMessages([message], location: options["random"] == nil ? .UpperHistoryBlock : .Random)
            }
        case "hole":
            let peerId = coreExecPeerId(seed[1])
            let range = seed[2] as! [Int32]
            let threadId = (seed.count > 3 ? seed[3] as? Int : nil).map { Int64($0) }
            try self.transaction { transaction in
                transaction.addHole(peerId: peerId, threadId: threadId, namespace: Namespaces.Message.Cloud, space: .everywhere, range: range[0] ... range[1])
            }
        case "closeHistory":
            let peerId = coreExecPeerId(seed[1])
            let range = seed[2] as! [Int32]
            try self.transaction { transaction in
                transaction.closeHistoryRange(peerId: peerId, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: range[0] ... range[1])
            }
        case "readState":
            let peerId = coreExecPeerId(seed[1])
            let values = seed[2] as! [Int32]
            try self.transaction { transaction in
                transaction.resetIncomingReadStates([peerId: [Namespaces.Message.Cloud: .idBased(maxIncomingReadId: values[0], maxOutgoingReadId: values[1], maxKnownId: values[2], count: values[3], markedUnread: false)]])
            }
        case "appConfig":
            let data = seed[1] as! [String: Any]
            try self.transaction { transaction in
                updateAppConfiguration(transaction: transaction, { _ in AppConfiguration(data: JSON(dictionary: data), hash: 1) })
            }
        default:
            throw CocoaError(.featureUnsupported)
        }
    }

    func wait(_ what: String, _ predicate: () -> Bool) throws {
        let deadline = Date().addingTimeInterval(8.0)
        while !predicate() {
            if Date() > deadline {
                throw NSError(domain: "CoreExec", code: 1, userInfo: [NSLocalizedDescriptionKey: "timeout waiting for \(what)"])
            }
            Thread.sleep(forTimeInterval: 0.002)
        }
    }

    func settle() throws {
        guard let manager = self.manager else {
            return
        }
        for _ in 0 ..< 2 {
            let _ = try self.host.first(manager.addCustomOperation(Signal<Void, NoError>.single(Void())))
            let _ = try self.host.first(manager.channelWorkSettled())
        }
        let _ = try self.transaction { _ in true }
    }

    func messages(_ peerId: PeerId) throws -> [[Any]] {
        try self.transaction { transaction in
            var result: [[Any]] = []
            transaction.scanTopMessages(peerId: peerId, namespace: Namespaces.Message.Cloud, limit: 100) { message in
                result.append([Int(message.id.id), message.text, Int(message.timestamp), Int(message.flags.rawValue), Int(message.tags.rawValue)])
                return true
            }
            return result.sorted { ($0[0] as! Int) < ($1[0] as! Int) }
        }
    }

    func perform(_ action: [Any]) throws {
        let name = action[0] as! String
        switch name {
        case "reset":
            self.manager!.reset()
        case "foreground":
            self.foreground.set(action[1] as! Bool)
        case "push":
            guard let updates = Api.parse(Buffer(data: coreExecBytes(action[1]))) as? Api.Updates else {
                throw CocoaError(.coderReadCorrupt)
            }
            self.manager!.addUpdates(updates)
        case "wait":
            let method = action[1] as! String
            let count = action[2] as! Int
            try self.wait("\(method) x\(count), got \(self.engine.payloads(method).count)") {
                self.engine.payloads(method).count >= count
            }
        case "idle":
            try self.wait("idle, updating \(self.updating.with { $0 })") {
                self.updating.with { $0.last == false }
            }
            try self.settle()
        case "settle":
            try self.settle()
        case "barrier":
            let result = Atomic<[[Int64]]?>(value: nil)
            self.subscriptions.append(self.manager!.pollStateUpdateCompletion().start(next: { (ids: [MessageId]) in
                let _ = result.swap(ids.map { coreExecPeerValue($0.peerId) + [Int64($0.id)] })
            }))
            self.barriers.append(result)
        case "barrierResult":
            let result = self.barriers[action[1] as! Int]
            try self.wait("barrier") { result.with { $0 } != nil }
            self.observations.append(result.with { $0 }!)
        case "extensionPoll":
            let done = Atomic<Bool?>(value: nil)
            self.subscriptions.append(self.manager!.standalonePollDifference().start(next: { (value: Bool) in
                let _ = done.swap(value)
            }))
            try self.wait("extension poll") { done.with { $0 } != nil }
            self.observations.append(done.with { $0 }!)
        case "extensionChannel":
            self.observations.append(try self.host.terminal(self.manager!.standalonePollChannel(peerId: coreExecPeerId(action[1]))))
        case "watch":
            self.manager!.channelWatched(coreExecPeerId(action[1]))
        case "unwatch":
            self.manager!.channelUnwatched(coreExecPeerId(action[1]))
        case "open":
            self.manager!.channelOpened(coreExecPeerId(action[1]))
        case "channelPolls":
            let log = Atomic<[Int]>(value: [])
            self.subscriptions.append(self.manager!.channelPolls(peerId: coreExecPeerId(action[1])).start(next: { (timeout: Int32) in
                let _ = log.modify { $0 + [Int(timeout)] }
            }))
            self.channelPollLogs.append(log)
        case "channelPollLog":
            let log = self.channelPollLogs[action[1] as! Int]
            let count = action[2] as! Int
            try self.wait("channel polled x\(count)") { log.with { $0.count } >= count }
            self.observations.append(Array(log.with { $0 }.prefix(count)))
        case "waitState":
            let pts = action[1] as! Int
            try self.wait("pts \(pts)") {
                (try? self.transaction { ($0.getState() as? AuthorizedAccountState)?.state?.pts }) == Int32(pts)
            }
        case "waitChannelState":
            let peerId = coreExecPeerId(action[1])
            let pts = action[2] as! Int
            try self.wait("channel pts \(pts)") {
                (try? self.transaction { ($0.getPeerChatState(peerId) as? ChannelState)?.pts }) == Int32(pts)
            }
            try self.settle()
        case "rankedFirstPage":
            let store = (action[1] as! [[Any]]).map { fields -> SyncCoreFirstPageEntry in
                let peerId = coreExecPeerId(fields[0])
                return SyncCoreFirstPageEntry(peerId: peerId, index: ChatListIndex(pinningIndex: (fields[1] as? Int).map { UInt16($0) }, messageIndex: MessageIndex(id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: Int32(fields[2] as! Int)), timestamp: Int32(fields[3] as! Int))))
            }
            var tops: [UInt64: SyncCoreChannelTop] = [:]
            for fields in action[3] as! [[Any]] {
                tops[UInt64(fields[0] as! Int)] = SyncCoreChannelTop(id: Int32(fields[1] as! Int), date: Int32(fields[2] as! Int), stored: fields[3] as! Bool)
            }
            self.observations.append(syncCoreRankedFirstPage(store: store, named: (action[2] as! [Int]).map { UInt64($0) }, tops: tops, size: action[4] as! Int).map { Int($0) })
        case "firstPage":
            let size = action[1] as! Int
            self.observations.append(try self.transaction { transaction -> [Any] in
                let (entries, holeAbove) = syncCoreFirstPage(transaction, size: size)
                return [entries.map { coreExecPeerValue($0.peerId) + [Int64($0.index.messageIndex.id.id)] }, holeAbove]
            })
        case "tooLongTops":
            guard let difference = Api.parse(Buffer(data: coreExecBytes(action[1]))) as? Api.updates.Difference else {
                throw CocoaError(.coderReadCorrupt)
            }
            var stored: [PeerId: MessageIndex] = [:]
            for fields in action[2] as! [[Int]] {
                let peerId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(Int64(fields[0])))
                stored[peerId] = MessageIndex(id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: Int32(fields[1])), timestamp: Int32(fields[2]))
            }
            self.observations.append(syncCoreChannelTooLongTops(difference, stored: stored).sorted { $0.key < $1.key }.map { [Int($0.key), Int($0.value.id), Int($0.value.date), $0.value.stored ? 1 : 0] })
        case "seed":
            try self.seed(action[1] as! [Any])
        case "answerAge":
            FetchedAnswerAge.maximum = action[1] as? Double ?? FetchedAnswerAge.defaultMaximum
        case "release":
            let gate = self.gates.removeValue(forKey: action[1] as! String)!
            gate.leave()
        case "state":
            self.observations.append(try self.transaction { transaction -> [String: Any] in
                guard let state = transaction.getState() as? AuthorizedAccountState else {
                    return [:]
                }
                return [
                    "state": state.state.map { [Int($0.pts), Int($0.qts), Int($0.date), Int($0.seq)] as Any } ?? NSNull(),
                    "invalidated": state.invalidatedChannels.map { [coreExecPeerValue($0.peerId), $0.pts.map { Int($0) as Any } ?? NSNull()] }
                ]
            })
        case "messages":
            self.observations.append(try self.messages(coreExecPeerId(action[1])))
        case "channelState":
            let peerId = coreExecPeerId(action[1])
            self.observations.append(try self.transaction { transaction -> Any in
                (transaction.getPeerChatState(peerId) as? ChannelState).map { [Int($0.pts)] as Any } ?? NSNull()
            })
        case "holes":
            let peerId = coreExecPeerId(action[1])
            self.observations.append(try self.transaction { transaction in
                transaction.getHoles(peerId: peerId, namespace: Namespaces.Message.Cloud).rangeView.map { [$0.lowerBound, $0.upperBound - 1] }
            })
        case "readState":
            let peerId = coreExecPeerId(action[1])
            self.observations.append(try self.transaction { transaction -> [Any] in
                (transaction.getCombinedPeerReadState(peerId)?.states ?? []).map { namespace, state -> Any in
                    switch state {
                    case let .idBased(maxIn, maxOut, maxKnown, count, markedUnread):
                        return [Int(namespace), Int(maxIn), Int(maxOut), Int(maxKnown), Int(count), markedUnread] as [Any]
                    case let .indexBased(_, _, count, markedUnread):
                        return [Int(namespace), Int(count), markedUnread] as [Any]
                    }
                }
            })
        case "requests":
            var result: [String: Any] = [:]
            for method in action[1] as! [String] {
                result[method] = self.engine.payloads(method).map { $0.map { Int($0) } }
            }
            self.observations.append(result)
        case "updating":
            self.observations.append(self.updating.with { $0 })
        case "waitNotified":
            try self.wait("notified") { self.notified.with { $0.count } >= action[1] as! Int }
        case "notified":
            self.observations.append(self.notified.with { $0 })
        default:
            guard try self.extra(self, action) else {
                throw CocoaError(.featureUnsupported)
            }
        }
    }
}

func observeLinkedCoreExec(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    try runLinkedCoreExec(input, host: host, extra: { _, _ in false })
}

func runLinkedCoreExec(_ input: [String: Any], host: OfflineAccountCase, extra: @escaping (CoreExecDriver, [Any]) throws -> Bool) throws -> Any {
    var result: [Any] = []
    defer { FetchedAnswerAge.maximum = FetchedAnswerAge.defaultMaximum }
    let previousDelay = AccountStateManager.consecutiveResetDelay
    defer { AccountStateManager.consecutiveResetDelay = previousDelay }
    AccountStateManager.consecutiveResetDelay = { n in n <= 1 ? 0.0 : 0.01 }
    let previousWrites = ProvedHistoryWrites.current
    defer { ProvedHistoryWrites.set(previousWrites) }
    ProvedHistoryWrites.set(ProvedHistoryWrites.fromEnvironment(["PROVED_HISTORY_WRITES": input["writes"] as? String ?? "swift"]) ?? .swift)
    try host.withAccount { account, engine in
        let driver = try CoreExecDriver(input, host: host, account: account, engine: engine)
        defer { driver.finish() }
        driver.extra = extra
        for action in input["actions"] as! [[Any]] {
            try driver.perform(action)
        }
        result = driver.observations
    }
    return result
}
#endif
