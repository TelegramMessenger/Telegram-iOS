#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private func holeNumber(_ value: Any) -> Int64 {
    return (value as! NSNumber).int64Value
}

private func holePeerId(_ value: Any) -> PeerId {
    let fields = value as! [Any]
    let namespace: PeerId.Namespace = fields[0] as! String == "channel" ? Namespaces.Peer.CloudChannel : Namespaces.Peer.CloudUser
    return PeerId(namespace: namespace, id: PeerId.Id._internalFromInt64Value(holeNumber(fields[1])))
}

private func holePeer(_ value: Any) -> Peer {
    let fields = value as! [Any]
    let id = holePeerId(value)
    let number = holeNumber(fields[1])
    if fields[0] as! String == "channel" {
        let forum = fields.count > 2
        return TelegramChannel(id: id, accessHash: .personal(number + 2000), title: "Channel", username: nil, photo: [], creationDate: 1, version: 1, participationStatus: .member, info: forum ? .group(.init(flags: [])) : .broadcast(.init(flags: [])), flags: forum ? [.isForum] : [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
    }
    return TelegramUser(id: id, accessHash: .personal(number + 1000), firstName: "User", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
}

private final class HoleLatest<T> {
    private let lock = NSLock()
    private var value: T?

    func set(_ value: T) {
        self.lock.lock()
        self.value = value
        self.lock.unlock()
    }

    func get() -> T? {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.value
    }
}

func observeLinkedManagedHoles(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var result: [String: Any] = [:]
    let pause = ManagedMessageHistoryHolesPause.duration
    if let value = input["pause"] as? NSNumber {
        ManagedMessageHistoryHolesPause.duration = value.doubleValue
    }
    defer { ManagedMessageHistoryHolesPause.duration = pause }
    try host.withAccount { account, engine in
        let groups = DispatchGroupList()
        for (method, values) in input["replies"] as? [String: [Any]] ?? [:] {
            engine.enqueue(method, values.map { value -> ScriptedEngine.Reply in
                if let error = value as? String {
                    return .error(error)
                }
                if let failure = value as? [String: Any], let code = failure["code"] {
                    return .rpcError(Int32(holeNumber(code)), failure["error"] as! String)
                }
                if let held = value as? [String: Any] {
                    return .after(groups.add(), delay: .milliseconds(1), Data((held["held"] as! [NSNumber]).map { $0.uint8Value }))
                }
                return .value(Data((value as! [NSNumber]).map { $0.uint8Value }))
            })
        }
        defer { groups.releaseAll() }
        _ = try host.first(account.postbox.transaction { transaction -> Void in
            transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: account.peerId, state: nil, invalidatedChannels: []))
            updatePeersCustom(transaction: transaction, peers: (input["peers"] as? [Any] ?? []).map(holePeer), update: { _, updated in updated })
            if input["filters"] as? Bool == true {
                transaction.updatePreferencesEntry(key: PreferencesKeys.chatListFilters, { _ in
                    var state = ChatListFiltersState.default
                    state.filters = [.allChats]
                    return PreferencesEntry(state)
                })
            }
        })

        let views = DisposableSet()
        var managers: [Disposable] = []
        var resetHistoryPeer: ((PeerId) -> Void)?
        var coreManager: AccountStateManager?
        var directory: URL?
        var accountManager: AccountManager<TelegramAccountManagerTypes>?
        defer {
            managers.forEach { $0.dispose() }
            views.dispose()
            coreManager = nil
            if let accountManager, let directory {
                host.drainManager(accountManager)
                try? FileManager.default.removeItem(at: directory)
            }
        }

        func holes() throws -> [String: Any] {
            _ = try host.first(account.postbox.transaction { _ in true })
            let chat = try host.first(account.postbox.chatListHolesView())
            let history = try host.first(account.postbox.messageHistoryHolesView())
            let topics = try host.first(account.postbox.forumTopicListHolesView())
            let chatValues = chat.entries.map { entry -> [Int64] in
                return [Int64(entry.groupId.rawValue), Int64(entry.hole.index.timestamp), Int64(entry.hole.index.id.id)]
            }.sorted { $0.lexicographicallyPrecedes($1) }
            let historyValues = history.entries.map { entry -> [Any] in
                switch entry.hole {
                case let .peer(peer):
                    return [peer.peerId.id._internalGetInt64Value(), peer.threadId.map { $0 as Any } ?? NSNull()] as [Any]
                }
            }.sorted { ($0[0] as! Int64) < ($1[0] as! Int64) }
            let topicValues = topics.entries.map { $0.peerId.id._internalGetInt64Value() }.sorted()
            return ["chat": chatValues, "history": historyValues, "topics": topicValues]
        }
        func await_(_ counts: [String: Any]) {
            let deadline = Date().addingTimeInterval(10.0)
            while Date() < deadline && counts.contains(where: { engine.payloads($0.key).count < Int(holeNumber($0.value)) }) {
                Thread.sleep(forTimeInterval: 0.01)
            }
        }

        var viewDisposables: [Disposable] = []
        func keep(_ disposable: Disposable) {
            viewDisposables.append(disposable)
            views.add(disposable)
        }

        var steps: [Any] = []
        for step in input["steps"] as! [[String: Any]] {
            if let group = step["chatView"] as? NSNumber {
                keep(account.postbox.tailChatListView(groupId: PeerGroupId(rawValue: group.int32Value), count: 10, summaryComponents: ChatListEntrySummaryComponents()).start())
            }
            if let peer = step["historyView"] {
                let latest = HoleLatest<MessageHistoryView>()
                keep(account.postbox.aroundMessageHistoryViewForLocation(.peer(peerId: holePeerId(peer), threadId: nil), anchor: .upperBound, ignoreMessagesInTimestampRange: nil, ignoreMessageIds: Set(), count: 40, fixedCombinedReadStates: nil, topTaggedMessageIdNamespaces: Set(), tag: nil, appendMessagesFromTheSameGroup: false, namespaces: .all, orderStatistics: []).start(next: { view, _, _ in
                    latest.set(view)
                }))
                let deadline = Date().addingTimeInterval(10.0)
                while Date() < deadline && latest.get() == nil {
                    Thread.sleep(forTimeInterval: 0.01)
                }
            }
            if let peer = step["topicView"] {
                keep(account.postbox.combinedView(keys: [.messageHistoryThreadIndex(id: holePeerId(peer), summaryComponents: ChatListEntrySummaryComponents())]).start())
            }
            if let kind = step["start"] as? String {
                var stateManager: AccountStateManager?
                if step["core"] as? Bool == true {
                    let path = FileManager.default.temporaryDirectory.appendingPathComponent("holes-\(UUID().uuidString)")
                    let manager = AccountManager<TelegramAccountManagerTypes>(basePath: path.path, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
                    directory = path
                    accountManager = manager
                    coreManager = AccountStateManager(accountPeerId: account.peerId, accountManager: manager, postbox: account.postbox, network: account.network, callSessionManager: nil, shouldKeepOnlinePresence: .single(false), applicationInForeground: .single(false), peerInputActivityManager: nil, auxiliaryMethods: account.auxiliaryMethods, ignoresShortSentMessages: false, syncCoreVariant: .core)
                    stateManager = coreManager
                }
                switch kind {
                case "chat":
                    managers.append(managedChatListHoles(network: account.network, postbox: account.postbox, accountPeerId: account.peerId, stateManager: stateManager).start())
                case "history":
                    let (reset, disposable) = managedMessageHistoryHoles(accountPeerId: account.peerId, network: account.network, postbox: account.postbox, pendingReferences: account.viewTracker.pendingMessageReferences, stateManager: stateManager)
                    resetHistoryPeer = reset
                    managers.append(disposable)
                case "service":
                    let service = managedServiceViews(accountPeerId: account.peerId, network: account.network, postbox: account.postbox, stateManager: account.stateManager, pendingMessageManager: account.pendingMessageManager, pendingReferences: account.viewTracker.pendingMessageReferences)
                    resetHistoryPeer = service.resetPeerHoles
                    managers.append(service.disposable)
                default:
                    managers.append(managedForumTopicListHoles(network: account.network, postbox: account.postbox, accountPeerId: account.peerId, stateManager: stateManager).start())
                }
            }
            if let move = step["moveHole"] as? [Any] {
                let groupId = PeerGroupId(rawValue: Int32(holeNumber(move[0])))
                let index = MessageIndex(id: MessageId(peerId: holePeerId(move[3]), namespace: Namespaces.Message.Cloud, id: Int32(holeNumber(move[2]))), timestamp: Int32(holeNumber(move[1])))
                let top = account.postbox.seedConfiguration.initializeChatListWithHole.groups!.index
                _ = try host.first(account.postbox.transaction { transaction -> Void in
                    transaction.replaceChatListHole(groupId: groupId, index: top, hole: ChatListHole(index: index))
                })
            }
            if step["dropViews"] as? Bool == true {
                viewDisposables.forEach { $0.dispose() }
                viewDisposables.removeAll()
            }
            if let counts = step["requests"] as? [String: Any] {
                await_(counts)
            }
            if step["release"] as? Bool == true {
                groups.releaseFirst()
            }
            if let peer = step["reset"] {
                resetHistoryPeer?(holePeerId(peer))
            }
            if step["stop"] as? Bool == true {
                managers.forEach { $0.dispose() }
                managers.removeAll()
                resetHistoryPeer?(account.peerId)
            }
            if let seconds = step["sleep"] as? NSNumber {
                Thread.sleep(forTimeInterval: seconds.doubleValue)
            }
            if step["observe"] as? Bool == true {
                var counts: [String: Int] = [:]
                for method in input["methods"] as! [String] {
                    counts[method] = engine.payloads(method).count
                }
                var value = try holes()
                value["sent"] = counts
                if let seen = input["seen"] as? [Any] {
                    value["seen"] = try host.first(account.postbox.transaction { transaction -> [Any] in
                        return seen.map { transaction.getPeerStoryState(peerId: holePeerId($0))?.maxSeenId as Any? ?? NSNull() }
                    })
                }
                steps.append(value)
            }
        }
        result["steps"] = steps
        var requests: [String: Any] = [:]
        for method in input["methods"] as! [String] {
            requests[method] = engine.payloads(method).map { $0.map { Int($0) } }
        }
        result["requests"] = requests
    }
    return result
}

private final class DispatchGroupList {
    private let lock = NSLock()
    private var groups: [DispatchGroup] = []

    func add() -> DispatchGroup {
        let group = DispatchGroup()
        group.enter()
        self.lock.lock()
        self.groups.append(group)
        self.lock.unlock()
        return group
    }

    func releaseFirst() {
        self.lock.lock()
        let group = self.groups.isEmpty ? nil : self.groups.removeFirst()
        self.lock.unlock()
        group?.leave()
    }

    func releaseAll() {
        self.lock.lock()
        let groups = self.groups
        self.groups.removeAll()
        self.lock.unlock()
        groups.forEach { $0.leave() }
    }
}
#endif
