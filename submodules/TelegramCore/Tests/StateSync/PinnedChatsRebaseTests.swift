import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

/// M6b task 8 (owner, 2026-11-01: "Keep local, re-base"): a reset or a chat-list page that reads the server's pinned
/// chats while a local pinned change is queued keeps the local change and moves the queued entry's base to the server's
/// list (`setServerPinnedItemIds`), on both paths. Found by the outbox truth sessions (core small seed 4 of the smoke): the
/// reset wrote the server's list over the local one and left the entry's old base, so a later local unpin of a chat the
/// old base did not hold read as the server's addition and was undone.
final class PinnedChatsRebaseTests: XCTestCase {
    private let baseDate: Int32 = 1_700_000_000

    private func appPinned(_ driver: TruthSessionDriver) -> [PeerId] {
        return (driver.fixture.transaction { transaction -> [PeerId] in
            return transaction.getPinnedItemIds(groupId: .root).compactMap { item -> PeerId? in
                if case let .peer(peerId) = item {
                    return peerId
                }
                return nil
            }
        }) ?? []
    }

    /// Three chats pinned and synced; the app reorders them and is killed before the reorder's sync; another device pins a
    /// fourth chat; the relaunch resets (the difference is too long) and reads the server's pinned chats; the app unpins
    /// one of its chats. The server ends with the app's order, the unpinned chat left out and the other device's pin kept.
    func testAResetKeepsAQueuedReorderAndALaterUnpinReachesTheServer() throws {
        let world = TruthWorld(seed: 1, initialMessagesPerChat: 3 ... 8, baseDate: self.baseDate, shape: TruthShape.small.withOutbox)
        let driver = try TruthSessionDriver(world: world, ptsTotalLimit: 10, seed: 1, chatList: false)
        driver.run([.pinLocally(.user(201)), .pinLocally(.user(202)), .pinLocally(.chat(801))])
        driver.converge()
        XCTAssertEqual(world.pinned, [.chat(801), .user(202), .user(201)], "the pins did not reach the server")
        XCTAssertEqual(self.appPinned(driver), world.pinned.map { $0.peerId })

        // The reorder (the last moves first) is queued when the app is killed: the sync waits 2 s.
        driver.run([.reorderPinnedLocally, .goOffline])
        XCTAssertEqual(self.appPinned(driver), [TruthPeer.user(201), .chat(801), .user(202)].map { $0.peerId })
        driver.run([.pinElsewhere(.user(203), lost: true)] + Array(repeating: TruthStep.receive(.user(203)), count: 15) + [.goOnline])
        XCTAssertTrue(driver.server.requestNames.contains("messages.getPinnedDialogs"), "the relaunch did not reset")
        XCTAssertEqual(self.appPinned(driver), [TruthPeer.user(201), .chat(801), .user(202), .user(203)].map { $0.peerId }, "the reset did not keep the local reorder")

        driver.run([.pinLocally(.user(202))])
        driver.converge()
        XCTAssertEqual(world.pinned, [.user(201), .chat(801), .user(203)], "the local unpin or the reorder was lost")
        XCTAssertEqual(self.appPinned(driver), world.pinned.map { $0.peerId })
        XCTAssertEqual(driver.compare(), [])
        XCTAssertTrue(driver.close(), "the Postbox outlived the session")
    }

    /// Core flip seed 118 (M7b; owner, 2026-11-03: "Fix on both paths (Recommended)"): a chat pinned locally whose pin
    /// is still queued when the app is killed, its messages then all deleted elsewhere so the server's dialogs no longer
    /// list it. The relaunch resets; the reset excludes every chat before it reads the local pinned list, so the merge kept
    /// nothing, re-based the entry to the server's list and the pin was never sent. The local pinned list is now read
    /// before the exclusion, and the merged list includes the chat again.
    func testAResetKeepsAQueuedPinOfAChatTheServersDialogsOmit() throws {
        let world = TruthWorld(seed: 1, initialMessagesPerChat: 3 ... 8, baseDate: self.baseDate, shape: TruthShape.small.withOutbox)
        let driver = try TruthSessionDriver(world: world, ptsTotalLimit: 10, seed: 1, chatList: false)
        driver.run([.receive(.user(203))])
        driver.converge()
        XCTAssertEqual(world.pinned, [], "the session starts with pinned chats")

        // The pin is queued when the app is killed (the sync waits 2 s); every message of the chat is deleted elsewhere
        // meanwhile, so the server's dialogs do not list it.
        driver.run([.pinLocally(.user(201)), .goOffline])
        XCTAssertEqual(world.pinned, [], "the pin was sent before the kill")
        driver.run([.delete(.user(201), count: 100)] + Array(repeating: TruthStep.receive(.user(203)), count: 15) + [.goOnline])
        XCTAssertTrue(driver.server.requestNames.contains("messages.getPinnedDialogs"), "the relaunch did not reset")
        XCTAssertEqual(self.appPinned(driver), [TruthPeer.user(201).peerId], "the reset dropped the queued local pin")

        driver.converge()
        XCTAssertEqual(world.pinned, [.user(201)], "the local pin did not reach the server")
        XCTAssertEqual(self.appPinned(driver), world.pinned.map { $0.peerId })
        XCTAssertEqual(driver.compare(), [])
        XCTAssertTrue(driver.close(), "the Postbox outlived the session")
    }

    /// Core flip seed 178 (M7b; owner, 2026-11-03: "Reset sees the archive (Recommended)"): user201 pinned locally, its
    /// pin queued when the app is killed, then archived elsewhere. The reset reads the archive's first page (the root
    /// page names the archive) and drops the queued pin of a chat that page places in the archive: the later archive wins
    /// (the oracle's rule from core small 239 and 271). Before, the reset put the pin back and the chat into the root list.
    func testAResetDropsAQueuedPinOfAChatTheArchivePageHolds() throws {
        let world = TruthWorld(seed: 1, initialMessagesPerChat: 3 ... 8, baseDate: self.baseDate, shape: TruthShape.small.withOutbox)
        let driver = try TruthSessionDriver(world: world, ptsTotalLimit: 10, seed: 1, chatList: false)
        driver.run([.receive(.user(203))])
        driver.converge()

        driver.run([.pinLocally(.user(201)), .goOffline])
        XCTAssertEqual(world.pinned, [], "the pin was sent before the kill")
        driver.run([.archiveElsewhere(.user(201), lost: true)] + Array(repeating: TruthStep.receive(.user(203)), count: 15) + [.goOnline])
        XCTAssertTrue(driver.server.requestNames.contains("messages.getPinnedDialogs"), "the relaunch did not reset")
        let afterReset = driver.fixture.transaction { transaction -> (PeerGroupId?, [PinnedItemId]) in
            return (transaction.getPeerChatListIndex(TruthPeer.user(201).peerId)?.0, transaction.getPinnedItemIds(groupId: .root))
        }
        XCTAssertEqual(afterReset?.0, Namespaces.PeerGroup.archive, "the reset put the chat archived elsewhere back in the root list")
        XCTAssertEqual(afterReset?.1, [], "the reset kept the queued pin of a chat the archive's page holds")

        driver.converge()
        XCTAssertEqual(world.pinned, [], "the dropped pin reached the server")
        XCTAssertTrue(world.archived.contains(.user(201)))
        XCTAssertEqual(driver.compare(), [])
        XCTAssertTrue(driver.close(), "the Postbox outlived the session")
    }

    /// Core flip seed 108, made deterministic (M7b; owner, 2026-11-03: "Local wins, and is sent (Recommended)"): channel301
    /// pinned locally; the server applies its reorder and the app is killed before it hears the answer, its pinned-chats
    /// entry still queued with the old base; another device unpins channel301 and the push is lost. At the next launch the
    /// merge keeps the local pin (base [], local [channel301], server []): the app and the server must not end apart, so
    /// the kept pin is sent and both end with channel301 pinned (the local pin wins the ambiguous race).
    func testAPinSentThenKilledThenUnpinnedElsewhereEndsTheSameOnBothSides() throws {
        try self.pinSentThenKilledThenUnpinnedElsewhere(flips: false)
    }

    /// The same with the next launch on the other path (seed 108 is a flip session).
    func testAPinSentThenKilledThenUnpinnedElsewhereEndsTheSameOnBothSidesAcrossAFlip() throws {
        try self.pinSentThenKilledThenUnpinnedElsewhere(flips: true)
    }

    /// And with the relaunch resetting (the difference too long), as in seed 108: the reset's page re-bases the entry.
    func testAPinSentThenKilledThenUnpinnedElsewhereEndsTheSameOnBothSidesAcrossAFlipAndAReset() throws {
        try self.pinSentThenKilledThenUnpinnedElsewhere(flips: true, resets: true)
    }

    func testAPinSentThenKilledThenUnpinnedElsewhereEndsTheSameOnBothSidesAcrossAReset() throws {
        try self.pinSentThenKilledThenUnpinnedElsewhere(flips: false, resets: true)
    }

    private func pinSentThenKilledThenUnpinnedElsewhere(flips: Bool, resets: Bool = false) throws {
        let world = TruthWorld(seed: 1, initialMessagesPerChat: 3 ... 8, baseDate: self.baseDate, shape: TruthShape.small.withOutbox)
        let driver = try TruthSessionDriver(world: world, ptsTotalLimit: 10, seed: 1, flipsImplementation: flips, chatList: false)
        driver.run([.receive(.user(203))])
        driver.converge()

        driver.run([.pinLocally(.channel(301)), .killAfterPinnedReorder])
        XCTAssertFalse(driver.isRunning, "no reorder went out to be killed after")
        XCTAssertEqual(world.pinned, [.channel(301)], "the server did not apply the reorder")
        driver.run([.pinElsewhere(.channel(301), lost: true)])
        XCTAssertEqual(world.pinned, [], "the other device's unpin did not apply")

        if resets {
            driver.run(Array(repeating: TruthStep.receive(.user(203)), count: 15))
        }
        driver.run([.goOnline])
        if resets {
            XCTAssertTrue(driver.server.requestNames.filter { $0 == "messages.getPinnedDialogs" }.count >= 2, "the relaunch did not reset")
        }
        driver.converge()
        XCTAssertEqual(self.appPinned(driver), world.pinned.map { $0.peerId }, "the app and the server ended apart")
        XCTAssertEqual(world.pinned, [.channel(301)], "the kept local pin was not sent")
        XCTAssertEqual(driver.compare(), [])
        XCTAssertTrue(driver.close(), "the Postbox outlived the session")
    }

    /// Core flip seed 108's real shape (M7b; owner, 2026-11-03: "Fix on both paths (Recommended)"): channel301 pinned and
    /// synced; another device unpins it, the push lost; the relaunch resets with nothing queued. The reset re-included
    /// the chat with its stale pinning index and `setPinnedItemIds` could not take it off (the table's pinned rows were
    /// removed), so the app kept a pin the server had dropped. Now the reset re-includes with no pinning index and the
    /// server's list (or the merge, with a change queued) sets the pins.
    func testAResetDropsAPinUnpinnedElsewhere() throws {
        let world = TruthWorld(seed: 1, initialMessagesPerChat: 3 ... 8, baseDate: self.baseDate, shape: TruthShape.small.withOutbox)
        let driver = try TruthSessionDriver(world: world, ptsTotalLimit: 10, seed: 1, chatList: false)
        driver.run([.pinLocally(.channel(301))])
        driver.converge()
        XCTAssertEqual(world.pinned, [.channel(301)])
        XCTAssertEqual(self.appPinned(driver), [TruthPeer.channel(301).peerId])
        driver.run([.goOffline, .pinElsewhere(.channel(301), lost: true)] + Array(repeating: TruthStep.receive(.user(203)), count: 15) + [.goOnline])
        XCTAssertEqual(world.pinned, [])
        XCTAssertTrue(driver.server.requestNames.filter { $0 == "messages.getPinnedDialogs" }.count >= 2, "the relaunch did not reset")
        XCTAssertEqual(self.appPinned(driver), [], "the reset kept a pin the server no longer has")
        driver.converge()
        XCTAssertEqual(driver.compare(), [])
        XCTAssertTrue(driver.close(), "the Postbox outlived the session")
    }
}
