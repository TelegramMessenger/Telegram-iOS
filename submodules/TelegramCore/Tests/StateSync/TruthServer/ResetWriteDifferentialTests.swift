import Foundation
import XCTest
import Postbox
import TelegramApi
@testable import TelegramCore

/// Differential test 2 (M8a, the first-launch spec's "Making the model answer for the host"): the reset's write. One
/// seed's world runs on the truth server, where the real host (the core path) performs the reset into Postbox, and on
/// the model server, where the model's own commit performs it (`Model/ResetWrite.lean`); the two stores are compared as
/// canonical lines (`ServerModelCanonical.store`). A disagreement is fixed in the model, as with the server: this is what
/// keeps "the model writes what the host writes" true.
final class ResetWriteDifferentialTests: XCTestCase {
    /// The host's first page (`chatListFirstPageLimit`), which is the model's `resetPage`.
    private static let page: UInt64 = 50
    private static let seeds: ClosedRange<UInt64> = 1 ... 100

    /// The ids the `history` lines cover, `1 ... n`: one above the world's newest message, so a hole left above a top
    /// shows.
    private static func historyBound(_ world: TruthWorld) -> Int32 {
        return (world.chats().compactMap { world.existing($0).last?.id }.max() ?? 0) + 2
    }

    /// The six chats of `small` and 44 quiet private chats: exactly a page, the edge where the answer is complete.
    private static let fifty: TruthShape = {
        let quietUsers = Array(Int64(204) ... 247)
        return TruthShape(users: [201, 202, 203] + quietUsers, basicGroups: [801], broadcastChannels: [301], megagroups: [302], groupMembers: [201, 202, 203], quietChats: quietUsers.map { TruthPeer.user($0) }, quietMessages: 1 ... 3, longChats: [:])
    }()

    /// One seed in five runs the large shape (129 chats: the page leaves chats out), one in five exactly a page's chats,
    /// the others the small shape.
    private static func shape(_ seed: UInt64) -> TruthShape {
        switch seed % 5 {
        case 0:
            return .large
        case 1:
            return ResetWriteDifferentialTests.fifty
        default:
            return .small
        }
    }

    /// The lines one side has and the other lacks, or nil when they agree.
    private static func mismatch(host: [String], model: String) -> String? {
        let hostLines = Set(host)
        let modelLines = Set(model.split(separator: "\n").map(String.init))
        if hostLines == modelLines && host.count == hostLines.count {
            return nil
        }
        let onlyHost = hostLines.subtracting(modelLines).sorted()
        let onlyModel = modelLines.subtracting(hostLines).sorted()
        return "host only \(onlyHost.prefix(12)), model only \(onlyModel.prefix(12)), \(host.count - hostLines.count) repeated host lines"
    }

    /// The app starts: a new manager on the core path and `reset()`, to rest.
    /// The chat list's arrangement (pins and the archive, `TruthWorld.arrangeChatList`, which the session draws with
    /// `chatList: true`), mirrored into the model (`Server.arrange`, no pts moves on either side). In the large shape user
    /// 323, a quiet chat whose top is below the 50th, is pinned too, so a pinned chat beyond the page is always there.
    private static func mirrorArrangement(_ servers: ServerModelDriver, seed: UInt64) {
        let world = servers.world
        if seed % 5 == 0, !world.archived.contains(.user(323)), !world.pinned.contains(.user(323)) {
            world.pinned.append(.user(323))
        }
        let archived = world.archived.sorted(by: { $0.description < $1.description })
        syncModelArrange(server: servers.model, pinned: world.pinned.map(modelPeer), archived: archived.map(modelPeer))
    }

    private static func launch(_ driver: TruthSessionDriver, after what: String) {
        driver.launchCount += 1
        let stateManager = driver.fixture.makeStateManager(network: driver.network, useLeanSyncCore: true)
        driver.isRunning = true
        stateManager.reset()
        driver.settle(after: what)
    }

    /// A fresh login (an authorized record without an inner state over an empty store): the first launch's reset installs
    /// getState's state and the first page in one transaction, as `firstLaunchWrite` does.
    func testTheFirstLaunchWriteMatchesTheModel() throws {
        try XCTSkipUnless(StateSyncFixture.useLeanSyncCore, "a first launch is a reset on the core path only")
        var failures: [String] = []
        for seed in ResetWriteDifferentialTests.seeds {
            let servers = ServerModelDriver(seed: seed, shape: ResetWriteDifferentialTests.shape(seed), limits: TruthLimits())
            let driver = try TruthSessionDriver(world: servers.world, ptsTotalLimit: nil, seed: seed, chatList: true, freshLogin: true)
            ResetWriteDifferentialTests.mirrorArrangement(servers, seed: seed)
            driver.fixture.seedAccount(state: nil)
            ResetWriteDifferentialTests.launch(driver, after: "first launch")
            if !driver.server.requestNames.contains("messages.getDialogs") {
                failures.append("seed \(seed): the first launch fetched no page")
            }
            let n = ResetWriteDifferentialTests.historyBound(servers.world)
            let host = driver.fixture.transaction { transaction -> [String] in
                return ServerModelCanonical.store(transaction: transaction, chats: servers.world.chats(), form: .firstLaunch) +
                    ServerModelCanonical.historyLines(transaction: transaction, chats: servers.world.chats(), n: n, full: true)
            } ?? []
            let model = syncModelFirstLaunchWrite(server: servers.model, page: ResetWriteDifferentialTests.page, n: UInt64(n))
            if let mismatch = ResetWriteDifferentialTests.mismatch(host: host, model: model) {
                failures.append("seed \(seed) first launch: \(mismatch)")
            }
            failures.append(contentsOf: driver.problems.map { "seed \(seed): \($0)" })
            if !driver.close() {
                failures.append("seed \(seed): the Postbox outlived the session")
            }
        }
        XCTAssert(failures.isEmpty, failures.joined(separator: "\n"))
    }

    /// An account reset: the app ran in step with the world, is killed, and the world moves past `pts_total_limit` (3);
    /// the next launch meets `differenceTooLong` and resets, as `accountResetWrite` does with the server's pts.
    func testTheAccountResetWriteMatchesTheModel() throws {
        try XCTSkipUnless(StateSyncFixture.useLeanSyncCore, "the model is the core path's")
        var failures: [String] = []
        for seed in ResetWriteDifferentialTests.seeds {
            let servers = ServerModelDriver(seed: seed, shape: ResetWriteDifferentialTests.shape(seed), limits: TruthLimits())
            let driver = try TruthSessionDriver(world: servers.world, ptsTotalLimit: 3, seed: seed, chatList: true)
            ResetWriteDifferentialTests.mirrorArrangement(servers, seed: seed)
            driver.kill()
            var random = TruthRandom(seed: seed ^ 0x7e5e7)
            let chats = servers.world.chats()
            for _ in 0 ..< 6 {
                let _ = servers.apply(.receive(chats[Int(random.next() % UInt64(chats.count))], from: nil))
            }
            // The account's pts moves past the limit whatever the draws hit.
            for _ in 0 ..< 4 {
                let _ = servers.apply(.receive(.user(201), from: nil))
            }
            let requestsBefore = driver.server.requestNames.count
            ResetWriteDifferentialTests.launch(driver, after: "launch")
            if !driver.server.requestNames.dropFirst(requestsBefore).contains("messages.getDialogs") {
                failures.append("seed \(seed): the launch did not reset")
            }
            let n = ResetWriteDifferentialTests.historyBound(servers.world)
            let host = driver.fixture.transaction { transaction -> [String] in
                return ServerModelCanonical.store(transaction: transaction, chats: servers.world.chats(), form: .accountReset) +
                    ServerModelCanonical.historyLines(transaction: transaction, chats: servers.world.chats(), n: n, full: false)
            } ?? []
            let model = syncModelAccountResetWrite(server: servers.model, page: ResetWriteDifferentialTests.page, pts: UInt64(servers.world.pts), n: UInt64(n))
            if let mismatch = ResetWriteDifferentialTests.mismatch(host: host, model: model) {
                failures.append("seed \(seed) account reset: \(mismatch)")
            }
            failures.append(contentsOf: driver.problems.map { "seed \(seed): \($0)" })
            if !driver.close() {
                failures.append("seed \(seed): the Postbox outlived the session")
            }
        }
        XCTAssert(failures.isEmpty, failures.joined(separator: "\n"))
    }

    /// The model's chat for a world's chat.
    private static func modelPeer(_ chat: TruthPeer) -> SyncModelPeer {
        switch chat {
        case let .user(id):
            return .user(id: UInt64(id))
        case let .chat(id):
            return .chat(id: UInt64(id))
        case let .channel(id):
            return .channel(id: UInt64(id))
        case .selfUser:
            return .selfUser
        }
    }

    /// The host's store as the model's items: the state, each channel's state, every stored message of the world's chats
    /// (a cleared chat's history-clear service message left out, as the canonical lines leave it out).
    private static func storeItems(_ transaction: Transaction, chats: [TruthPeer]) -> [SyncModelStoreItem] {
        var items: [SyncModelStoreItem] = []
        if let state = (transaction.getState() as? AuthorizedAccountState)?.state {
            items.append(.state(pts: UInt64(state.pts), qts: UInt64(state.qts), date: UInt64(state.date), seq: UInt64(state.seq)))
        }
        for chat in chats {
            if case let .channel(id) = chat, let channelState = transaction.getPeerChatState(chat.peerId) as? ChannelState {
                items.append(.channelState(ch: UInt64(id), pts: UInt64(channelState.pts), invalidated: channelState.invalidatedPts != nil, invalidatedPts: UInt64(max(0, channelState.invalidatedPts ?? 0))))
            }
            transaction.withAllMessages(peerId: chat.peerId, namespace: Namespaces.Message.Cloud, { message in
                if ServerModelCanonical.storedMessage(message) != nil {
                    let editDate = message.attributes.compactMap { ($0 as? EditedMessageAttribute)?.date }.first
                    items.append(.message(peer: ResetWriteDifferentialTests.modelPeer(chat), id: UInt64(message.id.id), date: UInt64(message.timestamp), edited: editDate != nil, editDate: UInt64(max(0, editDate ?? 0))))
                }
                return true
            })
        }
        return items
    }

    /// An account reset over a store that holds what the reset's other branches read (phase C2): each channel's stored
    /// pts at the answer's, past it (another writer committed past the page's pts while the answers were in flight) or
    /// behind it (the world moved it while the app was killed), a post stored above a channel's top (one a fill stored
    /// after the answer), and the account's stored pts past the answer's (another writer, while the answers were in
    /// flight: the core path keeps it). The host's store just before its write is handed to the model as items, and the
    /// model resets the same store (`accountResetWriteOver`). Compared: the stored pts, each listed chat's chat-list top,
    /// its holes to it and every id it stores, each listed channel's pts and invalidated pts, the lists.
    func testAccountResetWritesOfStoredChannelsAndAPastAccountAgree() throws {
        try XCTSkipUnless(StateSyncFixture.useLeanSyncCore, "the model is the core path's")
        var failures: [String] = []
        var mismatches: [String] = []
        var reached: [String: Int] = [:]
        for seed in ResetWriteDifferentialTests.seeds {
            let servers = ServerModelDriver(seed: seed, shape: ResetWriteDifferentialTests.shape(seed), limits: TruthLimits())
            let driver = try TruthSessionDriver(world: servers.world, ptsTotalLimit: 3, seed: seed, chatList: true)
            ResetWriteDifferentialTests.mirrorArrangement(servers, seed: seed)
            driver.kill()
            var random = TruthRandom(seed: seed ^ 0x7e5e7)
            let chats = servers.world.chats()
            for _ in 0 ..< 6 {
                let _ = servers.apply(.receive(chats[Int(random.next() % UInt64(chats.count))], from: nil))
            }
            for _ in 0 ..< 4 {
                let _ = servers.apply(.receive(.user(201), from: nil))
            }
            let world = servers.world
            // Each channel at its answer's pts (set before the launch), past it (set while the answers are in flight) or
            // as the sync left it; a post above its top one time in two; the account past the answer one seed in three.
            var draws = TruthRandom(seed: seed ^ 0xc2c2)
            var plans: [Int64: UInt64] = [:]
            var ghosts: [Int64] = []
            for channelId in world.channels {
                plans[channelId] = draws.next() % 3
                if draws.next() % 2 == 0 {
                    ghosts.append(channelId)
                }
            }
            let accountPast = draws.next() % 3 == 0
            let channelPts = world.channelPts
            let (pts, qts, date, seq) = (world.pts, world.qts, world.date, world.seq)
            driver.fixture.transaction { transaction -> Void in
                for (channelId, plan) in plans where plan == 1 {
                    let peerId = StateSyncFixture.channelPeerId(channelId)
                    if let current = transaction.getPeerChatState(peerId) as? ChannelState, let answerPts = channelPts[channelId] {
                        transaction.setPeerChatState(peerId, state: current.withUpdatedPts(answerPts))
                    }
                }
            }
            var items: [SyncModelStoreItem] = []
            var fired = false
            let fixture = driver.fixture
            driver.beforeAnswering = { name in
                guard name == "messages.getDialogs", !fired else {
                    return
                }
                fired = true
                items = fixture.transaction { transaction -> [SyncModelStoreItem] in
                    for (channelId, plan) in plans where plan == 0 {
                        let peerId = StateSyncFixture.channelPeerId(channelId)
                        if let current = transaction.getPeerChatState(peerId) as? ChannelState, let answerPts = channelPts[channelId] {
                            transaction.setPeerChatState(peerId, state: current.withUpdatedPts(answerPts + 2))
                        }
                    }
                    for (index, channelId) in ghosts.enumerated() {
                        let peerId = StateSyncFixture.channelPeerId(channelId)
                        let id = MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 500)
                        let _ = transaction.addMessages([StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: date + 50 + Int32(index), flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "kept above the top", attributes: [], media: [])], location: .Random)
                    }
                    if accountPast, let current = transaction.getState() as? AuthorizedAccountState {
                        transaction.setState(current.changedState(AuthorizedAccountState.State(pts: pts + 2, qts: qts, date: date, seq: seq)))
                    }
                    return ResetWriteDifferentialTests.storeItems(transaction, chats: chats)
                } ?? []
            }
            ResetWriteDifferentialTests.launch(driver, after: "launch")
            driver.beforeAnswering = nil
            if !fired {
                failures.append("seed \(seed): the launch did not reset")
            }
            // What the items reach, by the store the write started from.
            for item in items {
                switch item {
                case let .state(storedPts, _, _, _):
                    reached[storedPts > UInt64(pts) ? "account past" : "account at or behind", default: 0] += 1
                case let .channelState(channelId, storedPts, _, _):
                    let answerPts = UInt64(channelPts[Int64(channelId)] ?? 0)
                    reached[storedPts > answerPts ? "channel past" : storedPts == answerPts ? "channel at" : "channel behind", default: 0] += 1
                case let .message(.channel(channelId), 500, _, _, _):
                    let _ = channelId
                    reached["post above a channel's top", default: 0] += 1
                default:
                    break
                }
            }
            var host = driver.fixture.transaction { transaction -> [String] in
                return ServerModelCanonical.store(transaction: transaction, chats: chats, form: .accountResetOverStore)
            } ?? []
            // The host keeps a channel's posts above its answer's top, where the model, coarser by design, deletes them at
            // or behind the answer's pts (owner, 2026-12-01: phase C3's finer store carries them). Such a channel's lines
            // are projected to the model's: its stored ids up to the answer's top, that top its chat-list top, its holes
            // below the top.
            var ptsAtWrite: [Int64: UInt64] = [:]
            for item in items {
                if case let .channelState(channelId, storedPts, _, _) = item {
                    ptsAtWrite[Int64(channelId)] = storedPts
                }
            }
            let projected = driver.fixture.transaction { transaction -> [String: [String]] in
                var lines: [String: [String]] = [:]
                for channelId in world.channels {
                    guard let storedPts = ptsAtWrite[channelId], let answerPts = channelPts[channelId], storedPts <= UInt64(answerPts), let top = world.existing(.channel(channelId)).map({ $0.id }).max() else {
                        continue
                    }
                    let peerId = StateSyncFixture.channelPeerId(channelId)
                    var ids: [Int32] = []
                    transaction.withAllMessages(peerId: peerId, namespace: Namespaces.Message.Cloud, { message in
                        if ServerModelCanonical.storedMessage(message) != nil {
                            ids.append(message.id.id)
                        }
                        return true
                    })
                    guard ids.contains(where: { $0 > top }) else {
                        continue
                    }
                    let name = ServerModelCanonical.peerName(peerId)
                    let stored = transaction.getMessage(MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: top)).flatMap(ServerModelCanonical.storedMessage) ?? "-"
                    lines[name] = [
                        "top \(name) \(top) \(stored)",
                        "hole \(name) \(ServerModelCanonical.holesUpTo(transaction.getHoles(peerId: peerId, namespace: Namespaces.Message.Cloud), top: top - 1))",
                        "stored \(name) \(ids.filter { $0 <= top }.sorted().map { "\($0)" }.joined(separator: ","))"
                    ]
                }
                return lines
            } ?? [:]
            if !projected.isEmpty {
                reached["a kept post projected", default: 0] += 1
                host = host.filter { line in
                    let words = line.split(separator: " ")
                    return !(words.count >= 2 && ["top", "hole", "stored"].contains(String(words[0])) && projected[String(words[1])] != nil)
                } + projected.keys.sorted().flatMap { projected[$0] ?? [] }
            }
            let model = syncModelAccountResetWriteOver(server: servers.model, page: ResetWriteDifferentialTests.page, pts: UInt64(pts), items: items)
            if let mismatch = ResetWriteDifferentialTests.mismatch(host: host, model: model) {
                mismatches.append("seed \(seed) account reset over the store: \(mismatch)")
            }
            failures.append(contentsOf: driver.problems.map { "seed \(seed): \($0)" })
            if !driver.close() {
                failures.append("seed \(seed): the Postbox outlived the session")
            }
        }
        for branch in ["account past", "channel past", "channel at", "channel behind", "post above a channel's top"] where reached[branch] == nil {
            failures.append("no seed reached \(branch)")
        }
        print("ResetWriteDifferentialTests: reached \(reached.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", "))")
        XCTAssert(failures.isEmpty, failures.joined(separator: "\n"))
        XCTAssert(mismatches.isEmpty, mismatches.joined(separator: "\n"))
    }
}
