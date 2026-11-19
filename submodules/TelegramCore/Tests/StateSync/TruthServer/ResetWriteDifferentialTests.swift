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
            let host = driver.fixture.transaction { transaction -> [String] in
                return ServerModelCanonical.store(transaction: transaction, chats: servers.world.chats(), form: .firstLaunch)
            } ?? []
            let model = syncModelFirstLaunchWrite(server: servers.model, page: ResetWriteDifferentialTests.page)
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
            let host = driver.fixture.transaction { transaction -> [String] in
                return ServerModelCanonical.store(transaction: transaction, chats: servers.world.chats(), form: .accountReset)
            } ?? []
            let model = syncModelAccountResetWrite(server: servers.model, page: ResetWriteDifferentialTests.page, pts: UInt64(servers.world.pts))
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
}
