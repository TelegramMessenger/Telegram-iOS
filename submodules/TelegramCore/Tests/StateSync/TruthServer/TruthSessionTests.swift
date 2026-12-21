import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

/// Sessions against the truth server (TruthSession.swift): each runs its steps, brings the app to rest with every
/// chat filled, and expects the app to hold exactly what the server holds. The oracle's own two tests come first.
final class TruthSessionTests: XCTestCase {
    private let baseDate: Int32 = 1_700_000_000

    /// A driver that has run `steps` and brought the app to rest; the caller compares and closes it.
    private func convergedSession(seed: UInt64, steps: [TruthStep], ptsTotalLimit: Int32? = 10000, limits: TruthLimits = TruthLimits(), initialMessagesPerChat: ClosedRange<Int> = 3 ... 8, shape: TruthShape = .small, jitter: Bool = false, file: StaticString = #filePath, line: UInt = #line) -> TruthSessionDriver? {
        let world = TruthWorld(seed: seed, initialMessagesPerChat: initialMessagesPerChat, baseDate: self.baseDate, shape: shape)
        do {
            let driver = try TruthSessionDriver(world: world, limits: limits, ptsTotalLimit: ptsTotalLimit, seed: seed, jitter: jitter)
            driver.run(steps)
            driver.converge()
            return driver
        } catch {
            XCTFail("the session did not start: \(error)", file: file, line: line)
            return nil
        }
    }

    /// What the oracle found after `steps`; fails the test when the session's Postbox outlives it.
    private func session(seed: UInt64, steps: [TruthStep], ptsTotalLimit: Int32? = 10000, limits: TruthLimits = TruthLimits(), initialMessagesPerChat: ClosedRange<Int> = 3 ... 8, shape: TruthShape = .small, jitter: Bool = false, file: StaticString = #filePath, line: UInt = #line) -> (found: [TruthDiscrepancy], requests: [String]) {
        guard let driver = self.convergedSession(seed: seed, steps: steps, ptsTotalLimit: ptsTotalLimit, limits: limits, initialMessagesPerChat: initialMessagesPerChat, shape: shape, jitter: jitter, file: file, line: line) else {
            return ([], [])
        }
        let found = driver.compare()
        let requests = driver.server.requestNames
        print("TRUTH waits seed=\(seed) \(driver.waitsSummary)")
        if let refresh = driver.refreshSummary {
            print("TRUTH refresh seed=\(seed) \(refresh)")
        }
        // `TRUTH_REPORT_ALL=1` writes the report of a seed that passed too, to compare two runs of it.
        let reportsAll = ProcessInfo.processInfo.environment["TRUTH_REPORT_ALL"] == "1"
        if !found.isEmpty || reportsAll {
            if !found.isEmpty {
                print(driver.report(seed: seed, found: found))
            }
            // A replay can ask for the whole report in a file (TRUTH_REPORT_DIR, a host directory): printed lines
            // can be split by other threads' log lines.
            if let directory = ProcessInfo.processInfo.environment["TRUTH_REPORT_DIR"] {
                let path = directory + "/seed-\(seed).txt"
                try? driver.report(seed: seed, found: found, detailed: true).write(toFile: path, atomically: true, encoding: .utf8)
            }
        }
        XCTAssertTrue(driver.close(), "the Postbox outlived the session", file: file, line: line)
        return (found, requests)
    }

    // MARK: - The oracle

    /// G after every step (the no-hidden-gap design): a message the server has, below the app's newest stored message of
    /// its space and outside the space's holes, is a hidden gap. Here the app's store is given one directly: channel 302
    /// has 1...5 on the server, the app 1, 2, 3 and 5 with no hole.
    func testAStoredMessageAboveAMissingOneIsAHiddenGap() throws {
        let world = TruthWorld(seed: 1, initialMessagesPerChat: 5 ... 5, baseDate: self.baseDate)
        let driver = try TruthSessionDriver(world: world, ptsTotalLimit: 10000, seed: 1, chatList: false, judgesHiddenGaps: true)
        let peerId = TruthPeer.channel(302).peerId
        driver.fixture.removeAllHoles(peerId: peerId)
        for id: Int32 in [1, 2, 3, 5] {
            driver.fixture.storeMessage(peerId: peerId, id: id, timestamp: self.baseDate - 100 + id, authorId: StateSyncFixture.userPeerId(201), text: "m\(id)", location: .Random)
        }

        driver.run([.deliverPushes])

        let gaps = driver.problems.filter { $0.kind == .hiddenGap }
        XCTAssertEqual(gaps.map { $0.ids }, [[4]])
        XCTAssertEqual(gaps.first?.chat, .channel(302))
        XCTAssertTrue(gaps.first?.note.hasSuffix("main") ?? false, "\(gaps)")
        XCTAssertTrue(driver.close(), "the Postbox outlived the session")
    }

    /// The same of what an open view shows: channel 302 has 1...3 (the launch's chat-list page stored its top, 3; the rest
    /// is stored by hand, no hole); a view at the bottom opens with no gap. Then 4 and 5 are made on the server (no push)
    /// and 5 alone is stored, its hole then removed by hand (a hole under it would hold it back from the open view, R6):
    /// the view shows 3 and 5 side by side, a hidden gap of the view (as of the removal).
    func testAnOpenViewShowingAMissingMessagesNeighboursIsAHiddenGap() throws {
        let world = TruthWorld(seed: 1, initialMessagesPerChat: 3 ... 3, baseDate: self.baseDate)
        let driver = try TruthSessionDriver(world: world, ptsTotalLimit: 10000, seed: 1, chatList: false, judgesHiddenGaps: true)
        let peerId = TruthPeer.channel(302).peerId
        driver.fixture.removeAllHoles(peerId: peerId)
        for id: Int32 in [1, 2, 3] {
            driver.fixture.storeMessage(peerId: peerId, id: id, timestamp: self.baseDate - 100 + id, authorId: StateSyncFixture.userPeerId(201), text: "m\(id)", location: .Random)
        }
        driver.run([.openView(.channel(302))])
        XCTAssertTrue(driver.problems.filter { $0.kind == .hiddenGap }.isEmpty, "\(driver.problems)")

        driver.withWorld {
            world.receive(in: .channel(302), from: nil, text: "m4")
            world.receive(in: .channel(302), from: nil, text: "m5")
        }
        driver.fixture.storeMessage(peerId: peerId, id: 5, timestamp: self.baseDate - 95, authorId: StateSyncFixture.userPeerId(201), text: "m5", location: .Random)
        driver.fixture.removeAllHoles(peerId: peerId)
        driver.run([.deliverPushes])

        let viewGaps = driver.problems.filter { $0.kind == .hiddenGap && $0.note.hasSuffix("view") }
        XCTAssertEqual(viewGaps.map { $0.ids }, [[4]], "\(driver.problems)")
        driver.run([.closeView(.channel(302))])
        XCTAssertTrue(driver.close(), "the Postbox outlived the session")
    }

    // MARK: - The hidden gap incident (the no-hidden-gap design), until each rule lands

    /// Channel 302 (archived) has its history filled; 4 and 5 are made, their pushes not delivered; opening the archive
    /// stores 302's top, 5, from its dialog page. 4 must be under a hole, never shown between 3 and 5. The old path's page
    /// jumps the channel's pts, so nothing brings 4 in; on the core path the page's too-long hint polls the channel at
    /// once, so that poll is held, as an answer that never parses would leave it (the incident).
    func testAChannelPagesNewerTopShowsNoHiddenGap() throws {
        let world = TruthWorld(seed: 1, initialMessagesPerChat: 3 ... 3, baseDate: self.baseDate)
        world.archived = [.channel(302)]
        let driver = try TruthSessionDriver(world: world, ptsTotalLimit: 10000, seed: 1, chatList: false, judgesHiddenGaps: true)
        driver.run([.openChat(.channel(302)), .receive(.channel(302)), .receive(.channel(302))])
        if StateSyncFixture.useLeanSyncCore {
            driver.server.on("updates.getChannelDifference", .hold)
        }
        driver.run([.openArchive(count: 2)])

        let gaps = driver.problems.filter { $0.kind == .hiddenGap && $0.chat == .channel(302) }
        XCTAssertEqual(gaps.map { $0.ids }, [], "\(driver.problems)")
        XCTAssertTrue(driver.close(), "the Postbox outlived the session")
    }

    /// The same in private chat 202 (archived): two messages made, their pushes not delivered (so the account's
    /// difference is not asked); the archive's page stores the chat's top.
    func testAPrivateChatPagesNewerTopShowsNoHiddenGap() throws {
        let world = TruthWorld(seed: 1, initialMessagesPerChat: 3 ... 3, baseDate: self.baseDate)
        world.archived = [.user(202)]
        let driver = try TruthSessionDriver(world: world, ptsTotalLimit: 10000, seed: 1, chatList: false, judgesHiddenGaps: true)
        driver.run([.openChat(.user(202)), .receive(.user(202)), .receive(.user(202)), .openArchive(count: 2)])

        let gaps = driver.problems.filter { $0.kind == .hiddenGap && $0.chat == .user(202) }
        XCTAssertEqual(gaps.map { $0.ids }, [], "\(driver.problems)")
        XCTAssertTrue(driver.close(), "the Postbox outlived the session")
    }

    /// The channel scenario with 302's view open at the bottom before the archive's page stores 5: the view must not
    /// show 3 and 5 side by side (R6: it holds 5 back until 4's hole fills).
    func testAnOpenChatShowsNoHiddenGapWhenANewerTopIsStored() throws {
        let world = TruthWorld(seed: 1, initialMessagesPerChat: 3 ... 3, baseDate: self.baseDate)
        world.archived = [.channel(302)]
        let driver = try TruthSessionDriver(world: world, ptsTotalLimit: 10000, seed: 1, chatList: false, judgesHiddenGaps: true)
        driver.run([.openChat(.channel(302)), .openView(.channel(302)), .receive(.channel(302)), .receive(.channel(302))])
        if StateSyncFixture.useLeanSyncCore {
            driver.server.on("updates.getChannelDifference", .hold)
        }
        driver.run([.openArchive(count: 2)])

        let gaps = driver.problems.filter { $0.kind == .hiddenGap && $0.chat == .channel(302) && $0.note.hasSuffix("view") }
        XCTAssertEqual(gaps.map { $0.ids }, [], "\(driver.problems)")
        driver.run([.closeView(.channel(302))])
        XCTAssertTrue(driver.close(), "the Postbox outlived the session")
    }

    /// The same in a comment thread's view (`.external(.thread)`, its holes `ReplyThreadHoleTracker`'s): megagroup 302
    /// (archived) has two replies in its thread delivered, the thread opened and its view open at the bottom; two more
    /// replies are made, their pushes not delivered, and opening the archive stores 302's top, the second of them, holed
    /// below in the thread. The view must not show it beside the last reply it loaded.
    func testAnOpenCommentThreadShowsNoHiddenGapWhenANewerReplyIsStored() throws {
        let world = TruthWorld(seed: 1, initialMessagesPerChat: 3 ... 3, baseDate: self.baseDate)
        world.archived = [.channel(302)]
        let driver = try TruthSessionDriver(world: world, ptsTotalLimit: 10000, seed: 1, chatList: false, judgesHiddenGaps: true)
        driver.run([.openChat(.channel(302)), .receiveInThread(.channel(302)), .receiveInThread(.channel(302)), .deliverPushes, .openThread(.channel(302)), .openThreadView(.channel(302))])
        XCTAssertTrue(driver.problems.isEmpty, "\(driver.problems)")
        driver.run([.receiveInThread(.channel(302)), .receiveInThread(.channel(302))])
        if StateSyncFixture.useLeanSyncCore {
            driver.server.on("updates.getChannelDifference", .hold)
        }
        driver.run([.openArchive(count: 2)])

        let gaps = driver.problems.filter { $0.kind == .hiddenGap && $0.chat == .channel(302) && $0.note.hasSuffix("view") && $0.note.contains("thread") }
        XCTAssertEqual(gaps.map { $0.ids }, [], "\(driver.problems)")
        driver.run([.closeThreadView(.channel(302))])
        XCTAssertTrue(driver.close(), "the Postbox outlived the session")
    }

    /// M4: with an archived chat and two pinned ones, the app lists the archived chat in the archive and the pinned ones
    /// in the server's order once the archive is opened and the list scrolled; a chat moved to the root list by hand
    /// afterwards is reported in the wrong folder.
    func testTheArchiveAndThePinnedOrderAreCompared() throws {
        let world = TruthWorld(seed: 1, initialMessagesPerChat: 3 ... 8, baseDate: self.baseDate)
        world.archived = [.user(202)]
        world.pinned = [.chat(801), .user(203)]
        let driver = try TruthSessionDriver(world: world, ptsTotalLimit: 10000, seed: 1, chatList: false)
        driver.run([.receive(.user(202)), .deliverPushes, .openArchive(count: 2), .scrollChatList(count: 2)])
        driver.converge()
        XCTAssertEqual(driver.compare(), [])
        let index = driver.fixture.transaction { transaction in
            return transaction.getPeerChatListIndex(TruthPeer.user(202).peerId)
        } ?? nil
        XCTAssertEqual(index?.0, Namespaces.PeerGroup.archive)

        driver.fixture.seedChat(peerId: TruthPeer.user(202).peerId, groupId: .root)
        XCTAssertEqual(driver.compare().map { $0.kind }, [.wrongFolder])
        XCTAssertTrue(driver.close(), "the Postbox outlived the session")
    }

    /// A message removed from the app's Postbox by hand after rest is reported missing, with its id.
    func testTheOracleCatchesAMissingMessage() {
        guard let driver = self.convergedSession(seed: 1, steps: []) else {
            return
        }
        let chat = TruthPeer.user(201)
        guard let target = driver.world.existing(chat).first else {
            XCTFail("the world's chat is empty")
            return
        }
        driver.fixture.transaction { transaction -> Void in
            transaction.deleteMessages([MessageId(peerId: chat.peerId, namespace: Namespaces.Message.Cloud, id: target.id)], forEachMedia: nil)
        }
        XCTAssertEqual(driver.compare(), [TruthDiscrepancy(kind: .missing, chat: chat, ids: [target.id], note: "")])
        XCTAssertTrue(driver.close())
    }

    /// A message the world never had, stored by hand after rest, is reported as a ghost.
    func testTheOracleCatchesAGhost() {
        guard let driver = self.convergedSession(seed: 1, steps: []) else {
            return
        }
        let chat = TruthPeer.user(202)
        driver.fixture.storeMessage(peerId: chat.peerId, id: 9999, timestamp: self.baseDate, authorId: chat.peerId, text: "never sent", location: .Random)
        XCTAssertEqual(driver.compare(), [TruthDiscrepancy(kind: .ghost, chat: chat, ids: [9999], note: "")])
        XCTAssertTrue(driver.close())
    }

    /// A chat the server lists that the app's chat list lacks is reported as unlisted.
    func testTheOracleCatchesAChatMissingFromTheChatList() {
        guard let driver = self.convergedSession(seed: 1, steps: []) else {
            return
        }
        let chat = TruthPeer.user(202)
        driver.fixture.transaction { transaction -> Void in
            transaction.updatePeerChatListInclusion(chat.peerId, inclusion: .notIncluded)
        }
        XCTAssertEqual(driver.compare(), [TruthDiscrepancy(kind: .unlisted, chat: chat, ids: [], note: "")])
        XCTAssertTrue(driver.close())
    }

    /// A chat listed with another top than the server's is reported with both ids, the app's first.
    func testTheOracleCatchesAWrongTopInTheChatList() {
        guard let driver = self.convergedSession(seed: 1, steps: []) else {
            return
        }
        let chat = TruthPeer.user(203)
        let messages = driver.world.existing(chat)
        guard messages.count >= 2, let top = messages.last else {
            XCTFail("the world's chat has fewer than two messages")
            return
        }
        driver.fixture.transaction { transaction -> Void in
            transaction.deleteMessages([MessageId(peerId: chat.peerId, namespace: Namespaces.Message.Cloud, id: top.id)], forEachMedia: nil)
        }
        let previous = messages[messages.count - 2].id
        XCTAssertEqual(driver.compare(), [
            TruthDiscrepancy(kind: .missing, chat: chat, ids: [top.id], note: ""),
            TruthDiscrepancy(kind: .wrongTop, chat: chat, ids: [previous, top.id], note: "")
        ])
        XCTAssertTrue(driver.close())
    }

    /// A fill that never answers is reported at once as no convergence for its chat, which is not filled again: waiting
    /// out 50 fills of 30 s each would outlast a long run's test timeout. The first fill `converge` makes (every chat
    /// starts with a hole over its whole history) is held for good.
    func testAFillThatNeverAnswersIsNoConvergenceAtOnce() {
        let world = TruthWorld(seed: 1, initialMessagesPerChat: 3 ... 8, baseDate: self.baseDate)
        guard let driver = try? TruthSessionDriver(world: world, ptsTotalLimit: 10000, seed: 1) else {
            XCTFail("the session did not start")
            return
        }
        driver.fillTimeout = 0.5
        let chat = world.chats()[0]
        driver.server.on("messages.getHistory", .hold)

        let started = Date()
        driver.converge()
        let found = driver.compare()

        XCTAssertLessThan(Date().timeIntervalSince(started), 20.0, "converge waited out the fill")
        XCTAssertTrue(found.contains(where: { $0.kind == .noConvergence && $0.chat == chat }), "\(found)")
        let fillsOfTheChat = driver.server.requests.filter { request in
            if request.name == "messages.getHistory", case let .getHistory(peer, _, _, _, _, _) = decodeTruthRequest(name: request.name, payload: request.payload) {
                return peer == chat
            }
            return false
        }
        XCTAssertEqual(fillsOfTheChat.count, 1, "the chat was filled again after its fill timed out")
        XCTAssertTrue(driver.close())
    }

    /// The driver runs the app's channel revalidation as an open chat does (`validateChannels`): a post the server does
    /// not have, stored by hand below the channel's `invalidatedPts` after `converge`, is reported (a ghost: converge's
    /// own validation has run) and is gone after another validation, which asked the server about it.
    func testValidationDeletesAChannelGhostBelowTheInvalidationPts() {
        guard let driver = self.convergedSession(seed: 1, steps: []) else {
            return
        }
        let chat = TruthPeer.channel(301)
        let peerId = chat.peerId
        let pts = driver.fixture.channelState(peerId)?.pts ?? 0
        driver.fixture.transaction { transaction -> Void in
            transaction.setPeerChatState(peerId, state: ChannelState(pts: pts, invalidatedPts: pts, synchronizedUntilMessageId: nil))
        }
        driver.fixture.storeMessage(peerId: peerId, id: 999, timestamp: self.baseDate + 999, authorId: nil, text: "deleted on the server", location: .Random)
        let top = driver.world.existing(chat).last?.id ?? 0
        XCTAssertEqual(driver.compare(), [
            TruthDiscrepancy(kind: .ghost, chat: chat, ids: [999], note: ""),
            TruthDiscrepancy(kind: .wrongTop, chat: chat, ids: [999, top], note: "")
        ], "precondition: the oracle sees the ghost, the channel's top in the app's chat list")
        let requestsBefore = driver.server.requests.count

        driver.validateChannels()

        XCTAssertEqual(driver.compare(), [])
        XCTAssertNil(driver.fixture.message(MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 999)))
        XCTAssertTrue(driver.server.requests[requestsBefore...].contains(where: { $0.name == "messages.getHistory" || $0.name == "channels.getMessages" }), "the revalidation sent nothing: \(driver.server.requestNames[requestsBefore...])")
        XCTAssertTrue(driver.close())
    }

    /// Seed 111 of the long run, shrunk: a channel post edited on the server and never delivered, below the channel's
    /// `invalidatedPts`, has its new text after the app's revalidation, which takes an edit from its `edit_date`.
    func testValidationRefreshesAChannelPostEditedBelowTheInvalidationPts() {
        guard let driver = self.convergedSession(seed: 1, steps: []) else {
            return
        }
        let chat = TruthPeer.channel(301)
        let peerId = chat.peerId
        guard let post = driver.world.existing(chat).first else {
            XCTFail("the world's channel is empty")
            return
        }
        let _ = driver.world.edit(chat, post.id, text: "edited on the server")
        driver.fixture.transaction { transaction -> Void in
            transaction.setPeerChatState(peerId, state: ChannelState(pts: driver.world.channelPts[301] ?? 0, invalidatedPts: driver.world.channelPts[301] ?? 0, synchronizedUntilMessageId: nil))
        }
        XCTAssertEqual(driver.compare(), [TruthDiscrepancy(kind: .stale, chat: chat, ids: [post.id], note: "")], "precondition: the app has the old text")

        driver.validateChannels()

        XCTAssertEqual(driver.compare(), [])
        XCTAssertTrue(driver.close())
    }

    /// An account of realistic size (`TruthShape.large`, 129 chats) offline past the total limit: the reset lists the
    /// first dialogs page, the chat list's hole brings the rest, the long chats fill in pages, are opened at a message
    /// and scrolled; the app ends holding what the server holds.
    func testALargeAccountResetsAndConverges() {
        var steps: [TruthStep] = [.goOffline]
        let chats: [TruthPeer] = [.user(201), .user(250), .user(323), .chat(801), .chat(802), .channel(301), .channel(304)]
        for index in 0 ..< 30 {
            steps.append(.receive(chats[index % chats.count]))
        }
        steps.append(contentsOf: [.goOnline, .openChatAt(.user(201)), .scrollOlder(.user(201)), .openChatAt(.channel(301)), .deliverPushes])
        let result = self.session(seed: 1, steps: steps, ptsTotalLimit: 10, shape: .large)
        XCTAssertEqual(result.found, [])
        XCTAssertGreaterThanOrEqual(result.requests.filter { $0 == "messages.getDialogs" }.count, 2, "the chat list was not paged: \(result.requests.filter { $0 == "messages.getDialogs" })")
    }

    /// Large-world seeds 698 and 916 of the long run: a private chat's message deleted while the app was offline, the
    /// reset's first dialogs page not holding the chat, and the chat-list fill of the next page storing its top. The
    /// fill now leaves the message under a hole, and the chat's history fill deletes it
    /// (`testChatListFillLeavesMessagesAboveATopUnderAHoleTheNextHistoryFillConfirms`).
    func testTheLargeWorldGhostTailSeedsEndExact() {
        for seed: UInt64 in [698, 916] {
            let session = makeTruthSession(seed: seed, shape: .large)
            let result = self.session(seed: seed, steps: session.steps, ptsTotalLimit: session.ptsTotalLimit, shape: .large)
            XCTAssertEqual(result.found, [], "seed \(seed)")
        }
    }

    /// Large-world seed 1667 of the long run: channel 301 opened at its first post, an around fill that asked with
    /// `min_id` 1 and closed the hole over the post it left out (`testAroundFillAnchoredAtTheFirstMessageAsksForIt`).
    func testTheLargeWorldFirstPostSeedEndsExact() {
        let session = makeTruthSession(seed: 1667, shape: .large)
        let result = self.session(seed: 1667, steps: session.steps, ptsTotalLimit: session.ptsTotalLimit, shape: .large)
        XCTAssertEqual(result.found, [])
    }

    // MARK: - Fixed sessions

    func testOnlinePushesOnly() {
        let result = self.session(seed: 2, steps: [
            .receive(.user(201)), .receive(.chat(801)), .receive(.channel(301)), .receive(.channel(302)), .deliverPushes,
            .edit(.user(201)), .delete(.channel(302), count: 1), .sendFromOtherDevice(.chat(801)), .deliverPushes
        ])
        XCTAssertEqual(result.found, [])
    }

    /// The unread counters' reads made here reach the truth server and are answered (plan 2b): a read of one
    /// message's contents in a megagroup (`channels.readMessageContents`) and a group's read-all
    /// (`messages.readMentions`).
    func testTheCounterReadsMadeHereAreAnswered() {
        let result = self.session(seed: 2, steps: [
            .counterElsewhere(.mention(.chat(801)), lost: false), .counterElsewhere(.mention(.channel(302)), lost: false), .deliverPushes,
            .counterLocally(.readOne(.channel(302))), .counterLocally(.readAll(.chat(801))), .deliverPushes
        ], shape: TruthShape.small.withCounters)
        XCTAssertTrue(result.requests.contains("channels.readMessageContents"), "\(result.requests)")
        XCTAssertTrue(result.requests.contains("messages.readMentions"), "\(result.requests)")
        XCTAssertEqual(result.found, [])
    }

    /// A jump to the next unseen mention of a group whose mentions came while the app was away, past the difference's
    /// limit (unread counters plan 3, D11): the reset leaves the key's count with a hole under the top, and the jump
    /// fills it with the server's unread page (`messages.getUnreadMentions`, through the counters machine on the core
    /// path); the session ends exact.
    func testAJumpFillsThroughTheServersUnreadPages() {
        var steps: [TruthStep] = [.goOffline]
        for _ in 0 ..< 14 {
            steps.append(.counterElsewhere(.mention(.chat(801)), lost: false))
        }
        steps.append(.goOnline)
        steps.append(.jumpToUnseen(.chat(801), .mention))
        let result = self.session(seed: 5, steps: steps, ptsTotalLimit: 10, shape: TruthShape.small.withCounters)
        XCTAssertTrue(result.requests.contains("messages.getDialogs"), "no reset: \(result.requests)")
        XCTAssertTrue(result.requests.contains("messages.getUnreadMentions"), "no fill: \(result.requests)")
        XCTAssertEqual(result.found, [])
    }

    func testOfflineThenLaunchDifference() {
        let result = self.session(seed: 3, steps: [
            .goOffline,
            .receive(.user(201)), .receive(.user(202)), .receive(.chat(801)), .receive(.channel(302)), .sendFromOtherDevice(.user(203)),
            .edit(.chat(801)), .delete(.user(202), count: 2),
            .goOnline
        ])
        XCTAssertEqual(result.found, [])
    }

    /// 25 events offline with `pts_total_limit` 10: the launch getDifference is answered too long, and the reset
    /// brings the app in step.
    func testOfflineLongerThanTheTotalLimitResets() {
        var steps: [TruthStep] = [.goOffline]
        for index in 0 ..< 25 {
            steps.append(.receive([TruthPeer.user(201), .user(202), .chat(801)][index % 3]))
        }
        steps.append(.goOnline)
        let result = self.session(seed: 4, steps: steps, ptsTotalLimit: 10)
        XCTAssertEqual(result.found, [])
        XCTAssertTrue(result.requests.contains("messages.getDialogs"), "no reset: \(result.requests)")
    }

    func testHistoryClearedWhileOffline() {
        let result = self.session(seed: 5, steps: [
            .openChat(.user(201)),
            .goOffline, .clearHistory(.user(201)), .receive(.user(202)),
            .goOnline
        ])
        XCTAssertEqual(result.found, [])
    }

    /// The same clear, offline past the total limit: the reset meets the cleared chat's service-message top.
    func testHistoryClearedWhileOfflinePastTheTotalLimit() {
        var steps: [TruthStep] = [.openChat(.user(201)), .goOffline, .clearHistory(.user(201))]
        for _ in 0 ..< 15 {
            steps.append(.receive(.user(202)))
        }
        steps.append(.goOnline)
        let result = self.session(seed: 6, steps: steps, ptsTotalLimit: 10)
        XCTAssertEqual(result.found, [])
    }

    func testDeletionsWhileOfflineInAChannel() {
        let result = self.session(seed: 7, steps: [
            .openChat(.channel(301)),
            .goOffline, .delete(.channel(301), count: 2), .receive(.channel(301)), .edit(.channel(301)),
            .goOnline
        ])
        XCTAssertEqual(result.found, [])
    }

    /// Seeds of `testRandomSessionsLong` that ended with an edited message's old text (the run report, section 5): a
    /// message under a hole is edited while the fill bringing it is in flight. 1540 and 4967 were the branch's two
    /// regressions (after a reset; 1540 after a retried fill too), 887 a private chat's on master as well, 1443 a
    /// channel's. Each keeps its edit (`RecentEditTests`).
    func testTheEditRaceSeedsKeepTheirEdits() {
        for seed: UInt64 in [887, 1443, 1540, 4967] {
            let session = makeTruthSession(seed: seed)
            let result = self.session(seed: seed, steps: session.steps, ptsTotalLimit: session.ptsTotalLimit)
            XCTAssertEqual(result.found.filter { $0.kind != .validationPending }, [], "seed \(seed)")
        }
    }

    /// Old seed 239 of the stories' runs (the main session, 2026-11-05: traced, a loss for the owner): the app pins
    /// channel301; its sync's `reorderPinnedDialogs` fails once and is asked again; an account reset meanwhile reads the
    /// server's pinned chats (without 301, the reorder not in yet); the retry lands and the sync ends, its operation-log
    /// entry removed; the reset then writes its stale pinned list over the app's, with no queued entry left to merge
    /// against (`setServerPinnedItemIds`). The server keeps 301 pinned and the app has lost it.
    func testAResetsPinnedListReadBeforeACompletedReorderDoesNotDropTheAppsPin() {
        let shape = TruthShape.small.withTopicLists.withReadStates.withOutbox.withStoryReplies
        let session = makeTruthSession(seed: 239, shape: shape, extensionPolls: true, storySteps: true)
        let result = self.session(seed: 239, steps: session.steps, ptsTotalLimit: session.ptsTotalLimit, shape: shape)
        XCTAssertEqual(result.found.filter { $0.kind != .validationPending }, [], "seed 239")
    }

    /// Drafts made elsewhere (decision 9, finding C'; owner, 2026-11-05: "Timestamp clears (Recommended)"): seed 137 of
    /// the long run with drafts and differences that carry what has no pts. A local clear had no timestamp, so a draft
    /// made elsewhere before it, carried after it, was applied over it and the local sync sent it back. Fails on both
    /// targets until a clear keeps its time.
    func testALocalClearIsNotUndoneByAnOlderDraftMadeElsewhere() {
        let shape = TruthShape.small.withTopicLists.withReadStates.withOutbox.withDrafts.withDifferenceCarries
        let session = makeTruthSession(seed: 137, shape: shape, extensionPolls: true, draftSteps: true)
        let result = self.session(seed: 137, steps: session.steps, ptsTotalLimit: session.ptsTotalLimit, shape: shape)
        XCTAssertEqual(result.found.filter { $0.kind != .validationPending }, [], "seed 137")
    }

    /// Drafts made elsewhere (decision 9, B; owner, 2026-11-05: its recommended fix, taken under the standing instruction):
    /// seed 64 of the long run with drafts and carrying differences. The notification extension's date-max difference
    /// stored the answer's seq, which counted a draft cleared elsewhere it never carried; the clear's sequenced push then
    /// read as already applied and was dropped. Fails on the old target until the extension keeps the stored seq.
    func testTheExtensionsDifferenceDoesNotSwallowASequencedPush() {
        let shape = TruthShape.small.withTopicLists.withReadStates.withOutbox.withDrafts.withDifferenceCarries
        let session = makeTruthSession(seed: 64, shape: shape, extensionPolls: true, draftSteps: true)
        let result = self.session(seed: 64, steps: session.steps, ptsTotalLimit: session.ptsTotalLimit, shape: shape)
        XCTAssertEqual(result.found.filter { $0.kind != .validationPending }, [], "seed 64")
    }

    /// Pinned saved chats (decision 7): seed 51 of the long run with them. The app unpinned a saved chat, another device
    /// unpinned it too, and the app pinned it again before its entry was sent: its list equals the entry's base, a net
    /// change of none, so the server's stands (as for folders and stickers; a recommended option taken under the owner's
    /// standing instruction of 2026-11-05). Fails on both targets without the oracle's excuse.
    func testANetPinnedSavedChangeOfNoneLetsTheServersStand() {
        let shape = TruthShape.small.withTopicLists.withReadStates.withOutbox.withDifferenceCarries.withPinnedSaved
        let session = makeTruthSession(seed: 51, shape: shape, extensionPolls: true, pinnedSavedSteps: true)
        let result = self.session(seed: 51, steps: session.steps, ptsTotalLimit: session.ptsTotalLimit, shape: shape)
        XCTAssertEqual(result.found.filter { $0.kind != .validationPending }, [], "seed 51")
    }

    /// Pinned saved chats (decision 7): seed 45 of the long run with them. The app pinned a saved chat and its entry stayed
    /// unsent (the app killed); another device unpinned the chat; the entry's merge sent the app's pin. The app's unsent
    /// change wins (as for folders and stickers; a recommended option taken under the owner's standing instruction of
    /// 2026-11-05). Fails on both targets without the oracle's excuse.
    func testTheAppsUnsentPinnedSavedChangeWinsOverALaterOneElsewhere() {
        let shape = TruthShape.small.withTopicLists.withReadStates.withOutbox.withDifferenceCarries.withPinnedSaved
        let session = makeTruthSession(seed: 45, shape: shape, extensionPolls: true, pinnedSavedSteps: true)
        let result = self.session(seed: 45, steps: session.steps, ptsTotalLimit: session.ptsTotalLimit, shape: shape)
        XCTAssertEqual(result.found.filter { $0.kind != .validationPending }, [], "seed 45")
    }

    func testRestartMidSession() {
        let result = self.session(seed: 8, steps: [
            .receive(.user(201)), .deliverPushes, .openChat(.user(201)),
            .restartApp,
            .receive(.user(201)), .delete(.user(201), count: 1), .deliverPushes
        ])
        XCTAssertEqual(result.found, [])
    }
    // MARK: - Found by random sessions

    /// Seed 148, shrunk: while the app is offline user201 gets messages 1 and 2 (the world starts empty) and enough
    /// else happens to pass `pts_total_limit`, so the relaunch resets and message 1 was never stored. The reset stores the top message, 2, above a hole over `1 ... 1`,
    /// which a view asks for as `.range(start: 1, end: 1)`. Until the fix that fill asked for nothing and closed the
    /// hole: message 1 missing (HistoryFillRangeBoundsTests).
    func testSeed148ATopMessageOfTwoAfterAResetKeepsMessageOne() {
        var steps: [TruthStep] = [.goOffline, .receive(.user(201)), .receive(.user(201))]
        for _ in 0 ..< 12 {
            steps.append(.receive(.user(202)))
        }
        steps.append(.goOnline)
        let result = self.session(seed: 148, steps: steps, ptsTotalLimit: 10, initialMessagesPerChat: 0 ... 0)
        XCTAssertEqual(result.found, [])
        XCTAssertTrue(result.requests.contains("messages.getDialogs"), "no reset: \(result.requests)")
    }

    // MARK: - Faults

    /// Each fault on its own, in a session that would otherwise be clean.
    func testEachFaultStepOnItsOwn() {
        let sessions: [(String, [TruthStep])] = [
            ("dropNextPush", [.receive(.user(201)), .receive(.user(201)), .dropNextPush, .deliverPushes, .receive(.user(201)), .deliverPushes]),
            ("dropNextPush in a channel", [.openChat(.channel(302)), .receive(.channel(302)), .receive(.channel(302)), .dropNextPush, .deliverPushes, .receive(.channel(302)), .deliverPushes]),
            ("duplicateNextPush", [.receive(.chat(801)), .duplicateNextPush, .deliverPushes, .delete(.chat(801), count: 1), .duplicateNextPush, .deliverPushes]),
            ("swapNextTwoPushes", [.receive(.user(202)), .delete(.user(202), count: 1), .swapNextTwoPushes, .deliverPushes]),
            ("failNext getDifference", [.failNext("updates.getDifference", code: 500, text: "INTERNAL_SERVER_ERROR"), .restartApp, .receive(.user(201)), .deliverPushes]),
            ("failNext getHistory", [.failNext("messages.getHistory", code: 420, text: "FLOOD_WAIT_1"), .openChat(.user(203))]),
            ("holdNextFill", [.holdNextFill(.user(201)), .delete(.user(201), count: 2), .receive(.user(201)), .deliverPushes, .releaseHeld]),
            ("holdNextConfirmation", [.openChat(.chat(801)), .goOffline, .delete(.chat(801), count: 2), .goOnline, .holdNextConfirmation(.chat(801)), .receive(.chat(801)), .deliverPushes, .releaseHeld])
        ]
        for (index, (name, steps)) in sessions.enumerated() {
            let result = self.session(seed: UInt64(100 + index), steps: steps)
            XCTAssertEqual(result.found, [], name)
        }
    }

    /// Seeds 1…25: every random session ends with the app holding what the server holds. A channel message left for
    /// the app's history validation (`validationPending`) is reported, not failed.
    func testRandomSessionsSmoke() {
        var failures: [String] = []
        for seed in UInt64(1) ... 25 {
            let session = makeTruthSession(seed: seed)
            let result = self.session(seed: seed, steps: session.steps, ptsTotalLimit: session.ptsTotalLimit)
            if result.found.contains(where: { $0.kind != .validationPending }) {
                failures.append("seed \(seed): \(result.found.prefix(3)) (replay: TRUTH_REPLAY_SEED=\(seed))")
            }
        }
        XCTAssertEqual(failures, [])
    }
    /// Seeds 1…3 with every answer and push 0…50 ms late: pushes land while requests are in flight and answers
    /// overtake each other; each session still ends with the app holding what the server holds.
    func testJitteredSessionsSmoke() {
        var failures: [String] = []
        for seed in UInt64(1) ... 3 {
            let session = makeTruthSession(seed: seed)
            let result = self.session(seed: seed, steps: session.steps, ptsTotalLimit: session.ptsTotalLimit, jitter: true)
            if !result.found.isEmpty {
                failures.append("seed \(seed): \(result.found.prefix(3))")
            }
        }
        XCTAssertEqual(failures, [])
    }

    /// Topic lists (M5c): seeds 1…5 of the small world with a forum and saved messages; each session ends with every
    /// topic list holding what the server lists.
    func testTopicListSessionsSmoke() {
        var failures: [String] = []
        for seed in UInt64(1) ... 5 {
            let session = makeTruthSession(seed: seed, shape: TruthShape.small.withTopicLists, topicListSteps: true)
            let result = self.session(seed: seed, steps: session.steps, ptsTotalLimit: session.ptsTotalLimit, shape: TruthShape.small.withTopicLists)
            if result.found.contains(where: { $0.kind != .validationPending }) {
                failures.append("seed \(seed): \(result.found.prefix(3))")
            }
        }
        XCTAssertEqual(failures, [])
    }

    /// Read state (M6a): seeds 1…5 of the small world with topic lists and read marks; each session ends with the app's
    /// marks the server's and no read lost.
    func testReadStateSessionsSmoke() {
        let shape = TruthShape.small.withTopicLists.withReadStates
        var failures: [String] = []
        for seed in UInt64(1) ... 5 {
            let session = makeTruthSession(seed: seed, shape: shape, topicListSteps: true, readStateSteps: true)
            let result = self.session(seed: seed, steps: session.steps, ptsTotalLimit: session.ptsTotalLimit, shape: shape)
            if result.found.contains(where: { $0.kind != .validationPending }) {
                failures.append("seed \(seed): \(result.found.prefix(3))")
            }
        }
        XCTAssertEqual(failures, [])
    }

    /// The outbox (M6b): seeds 1…5 of the small world with the outbox's copies; each session ends with every local change
    /// on the server (or refused for sure) and every change made elsewhere the app was told reflected.
    func testOutboxSessionsSmoke() {
        let shape = TruthShape.small.withOutbox
        var failures: [String] = []
        for seed in UInt64(1) ... 5 {
            let session = makeTruthSession(seed: seed, shape: shape, topicListSteps: false, readStateSteps: false, outboxSteps: true)
            let result = self.session(seed: seed, steps: session.steps, ptsTotalLimit: session.ptsTotalLimit, shape: shape)
            if result.found.contains(where: { $0.kind != .validationPending }) {
                failures.append("seed \(seed): \(result.found.prefix(3))")
            }
        }
        XCTAssertEqual(failures, [])
    }

    /// M6b: each local change reaches the server through its loop (the outbox machine on the core path) and the app keeps
    /// what was made elsewhere; a change the server lost (taken back by hand) is reported, and one refused for sure is
    /// not.
    func testTheOracleCatchesALostLocalChange() throws {
        let shape = TruthShape.small.withOutbox
        let world = TruthWorld(seed: 1, initialMessagesPerChat: 3 ... 8, baseDate: self.baseDate, shape: shape)
        let driver = try TruthSessionDriver(world: world, ptsTotalLimit: 10000, seed: 1, chatList: false)
        driver.run([.pinLocally(.user(201)), .archiveLocally(.user(202)), .draftLocally(.user(203)), .deleteLocally(.chat(801), count: 1), .draftElsewhere(.channel(302), lost: false), .deliverPushes])
        driver.converge()
        XCTAssertEqual(driver.compare(), [])
        let names = driver.server.requestNames
        for name in ["messages.reorderPinnedDialogs", "folders.editPeerFolders", "messages.saveDraft", "messages.deleteMessages"] {
            XCTAssertTrue(names.contains(name), "\(name) not sent: \(names)")
        }
        XCTAssertEqual(world.pinned, [.user(201)])
        XCTAssertTrue(world.archived.contains(.user(202)))
        XCTAssertNotNil(world.drafts[.user(203)])
        // The server loses them by hand: each is reported.
        world.reorderPinned([])
        let _ = world.editFolders([TruthFolderPeer(peer: .user(202), folderId: 0)])
        world.saveDraft(.user(203), text: "")
        let found = driver.compare()
        XCTAssertTrue(found.contains(where: { $0.kind == .changeLost && $0.chat == .user(201) }), "\(found)")
        XCTAssertTrue(found.contains(where: { $0.kind == .changeLost && $0.chat == .user(202) }), "\(found)")
        XCTAssertTrue(found.contains(where: { $0.kind == .changeLost && $0.chat == .user(203) }), "\(found)")
        XCTAssertTrue(driver.close(), "the Postbox outlived the session")

        // A draft refused for sure is not lost.
        let refusedWorld = TruthWorld(seed: 2, initialMessagesPerChat: 3 ... 8, baseDate: self.baseDate, shape: shape)
        let refused = try TruthSessionDriver(world: refusedWorld, ptsTotalLimit: 10000, seed: 2, chatList: false)
        refused.run([.failNext("messages.saveDraft", code: 400, text: "PEER_ID_INVALID"), .draftLocally(.user(201))])
        refused.converge()
        XCTAssertEqual(refused.compare(), [])
        XCTAssertNil(refusedWorld.drafts[.user(201)])
        XCTAssertTrue(refused.close(), "the Postbox outlived the session")
    }

    /// M6a: the app's read marks are compared: a local read pushed and a read elsewhere applied end exact; a mark above
    /// the server's (a local read lost) and one below a read the app was told are reported.
    func testTheOracleCatchesALostAndAnUnappliedRead() throws {
        let shape = TruthShape.small.withReadStates
        let world = TruthWorld(seed: 1, initialMessagesPerChat: 3 ... 8, baseDate: self.baseDate, shape: shape)
        let driver = try TruthSessionDriver(world: world, ptsTotalLimit: 10000, seed: 1)
        driver.run([.receive(.user(201)), .receive(.user(201)), .receive(.user(202)), .deliverPushes, .readLocally(.user(201)), .readElsewhere(.user(202), outbox: false, lost: false), .deliverPushes])
        driver.converge()
        XCTAssertEqual(driver.compare(), [])
        XCTAssertTrue(driver.server.requestNames.contains("messages.readHistory"), "\(driver.server.requestNames)")
        let server201 = world.marks(.user(201)).inbox
        XCTAssertEqual(server201, world.existing(.user(201)).last?.id, "the local read did not reach the server")
        // The app's marks moved by hand: 201's above the server's over a message the server has unread, 202's below what
        // it was told.
        guard case let .newMessage(unread) = world.receive(in: .user(201), from: nil, text: "unread").event else {
            return XCTFail("no message")
        }
        driver.fixture.transaction { transaction -> Void in
            transaction.resetIncomingReadStates([TruthPeer.user(201).peerId: [Namespaces.Message.Cloud: .idBased(maxIncomingReadId: unread.id, maxOutgoingReadId: 0, maxKnownId: unread.id, count: 0, markedUnread: false)], TruthPeer.user(202).peerId: [Namespaces.Message.Cloud: .idBased(maxIncomingReadId: 0, maxOutgoingReadId: 0, maxKnownId: 0, count: 0, markedUnread: false)]])
        }
        let found = driver.compare()
        XCTAssertTrue(found.contains(where: { $0.kind == .readLost && $0.chat == .user(201) }), "\(found)")
        XCTAssertTrue(found.contains(where: { $0.kind == .readNotApplied && $0.chat == .user(202) }), "\(found)")
        XCTAssertTrue(driver.close(), "the Postbox outlived the session")
    }

    /// M6's forum-topic read fixes: a topic's stored read mark above the server's is a lost read only over an incoming
    /// message of the topic the server still has unread there (as a chat's, the owner's ruling on flip seed 7); a mark
    /// over messages the server no longer has reads nothing and is not reported.
    func testTheOracleCatchesALostTopicReadOnlyOverAnUnreadMessage() throws {
        let shape = TruthShape.small.withTopicLists.withReadStates
        let world = TruthWorld(seed: 1, initialMessagesPerChat: 3 ... 8, baseDate: self.baseDate, shape: shape)
        let driver = try TruthSessionDriver(world: world, ptsTotalLimit: 10000, seed: 1)
        let forum = TruthPeer.channel(305)
        driver.run([.openTopicList(forum), .receiveInTopic(forum), .deliverPushes])
        driver.converge()
        XCTAssertEqual(driver.compare(), [])
        let stored = driver.fixture.transaction { transaction -> [Int64: MessageHistoryThreadData] in
            var result: [Int64: MessageHistoryThreadData] = [:]
            for item in transaction.getMessageHistoryThreadIndex(peerId: forum.peerId, limit: 100) {
                result[item.threadId] = item.info.data.get(MessageHistoryThreadData.self)
            }
            return result
        } ?? [:]
        guard let (threadId, data) = stored.sorted(by: { $0.key < $1.key }).first(where: { entry in world.topics(forum).contains(where: { Int64($0.id) == entry.key }) }), let top = world.topicMessages(forum, Int32(clamping: threadId)).last else {
            return XCTFail("no topic stored: \(stored.keys)")
        }
        let topic = Int32(clamping: threadId)
        world.readTopic(forum, topic: topic, maxId: top.id)
        func setAppMark(_ mark: Int32) {
            var data = data
            data.maxIncomingReadId = mark
            driver.fixture.transaction { transaction -> Void in
                transaction.setMessageHistoryThreadInfo(peerId: forum.peerId, threadId: threadId, info: StoredMessageHistoryThreadInfo(data))
            }
        }
        // Above the server's, over no message of the topic: nothing lost.
        let mark = top.id + 1000
        setAppMark(mark)
        XCTAssertFalse(driver.compare().contains(where: { $0.kind == .readLost }), "\(driver.compare())")
        // A message of the topic the server has unread under the app's mark: lost.
        guard case let .newMessage(unread)? = world.receiveInTopic(forum, topic: topic, from: nil)?.event, unread.id <= mark else {
            return XCTFail("no message")
        }
        let found = driver.compare()
        XCTAssertTrue(found.contains(where: { $0.kind == .readLost && $0.chat == forum && $0.ids.first == topic }), "\(found)")
        XCTAssertTrue(driver.close(), "the Postbox outlived the session")
    }

    /// Found by the read state's truth sessions (M6a task 8; core seed 4 of 1-40), on both paths; fixed (owner,
    /// 2026-11-01: never lower). Postbox's `applyIncomingMaxReadId` moved the local mark to an incoming read update's id
    /// even when it was lower, if something was unread and the chat's top message was outgoing. Here the app reads user
    /// 202 up to 25, its push fails and the app is killed; then a message arrives, the account sends one from another
    /// device and another device reads up to 23. The notification extension's difference applies that read with a pts
    /// that does not match the stored state (`applyResetIncomingReadState`'s other branch): the local mark stays at 25,
    /// and the validation that replaced the queued push finds the server behind and pushes 25 again.
    func testAnOlderReadUpdateNeverLowersTheLocalMark() throws {
        let shape = TruthShape.small.withReadStates
        let world = TruthWorld(seed: 1, initialMessagesPerChat: 3 ... 8, baseDate: self.baseDate, shape: shape)
        let driver = try TruthSessionDriver(world: world, ptsTotalLimit: 10000, seed: 1)
        let failure = TruthStep.failNext("messages.readHistory", code: 500, text: "INTERNAL_SERVER_ERROR")
        driver.run([.receive(.user(202)), .receive(.user(202)), .receive(.user(202)), .deliverPushes, failure, failure, .readLocally(.user(202)), .goOffline])
        let peerId = TruthPeer.user(202).peerId
        func appMark() -> Int32? {
            return driver.fixture.transaction { transaction -> Int32? in
                if case let .idBased(maxIncomingReadId, _, _, _, _)? = transaction.getCombinedPeerReadState(peerId)?.states.first(where: { $0.0 == Namespaces.Message.Cloud })?.1 {
                    return maxIncomingReadId
                }
                return nil
            } ?? nil
        }
        let incoming = world.existing(.user(202)).filter { !$0.outgoing }.map { $0.id }
        XCTAssertEqual(appMark(), incoming.last, "the local read did not move the mark")
        world.receive(in: .user(202), from: nil, text: "new")
        world.sendFromOtherDevice(in: .user(202), text: "mine")
        let older = incoming[incoming.count - 3]
        let _ = world.readElsewhere(.user(202), outbox: false, maxId: older)
        driver.run([.extensionPoll(otherPath: false)])
        XCTAssertEqual(appMark(), incoming.last, "an older read lowered the local mark")
        driver.converge()
        XCTAssertEqual(driver.compare(), [])
        XCTAssertEqual(world.marks(.user(202)).inbox, incoming.last, "the local read did not reach the server")
        XCTAssertTrue(driver.close(), "the Postbox outlived the session")
    }

    /// M5c: the app's topic lists are compared: a forum topic and a saved dialog the app does not list are reported once
    /// the app's are taken away, and the topic requests are answered from the world.
    func testTheOracleCatchesAnUnlistedTopic() throws {
        let shape = TruthShape.small.withTopicLists
        let world = TruthWorld(seed: 1, initialMessagesPerChat: 3 ... 8, baseDate: self.baseDate, shape: shape)
        let driver = try TruthSessionDriver(world: world, ptsTotalLimit: 10000, seed: 1)
        driver.run([.createTopic(.channel(305)), .saveMessage, .deliverPushes, .openTopicList(.channel(305)), .openTopicList(.selfUser)])
        driver.converge()
        XCTAssertEqual(driver.compare(), [])
        XCTAssertTrue(driver.server.requestNames.contains("messages.getForumTopics"), "\(driver.server.requestNames)")
        XCTAssertTrue(driver.server.requestNames.contains("messages.getSavedDialogs"), "\(driver.server.requestNames)")
        let forum = TruthPeer.channel(305).peerId
        let topic = try XCTUnwrap(world.rankedTopics(.channel(305)).first)
        let saved = try XCTUnwrap(world.savedTops().first)
        driver.fixture.transaction { transaction -> Void in
            for message in world.topicMessages(.channel(305), topic.topic.id) {
                transaction.deleteMessages([MessageId(peerId: forum, namespace: Namespaces.Message.Cloud, id: message.id)], forEachMedia: nil)
            }
            for message in world.existing(.selfUser) where message.savedPeer == saved.peer {
                transaction.deleteMessages([MessageId(peerId: StateSyncFixture.accountPeerId, namespace: Namespaces.Message.Cloud, id: message.id)], forEachMedia: nil)
            }
        }
        let found = driver.compare()
        XCTAssertTrue(found.contains(where: { $0.kind == .topicUnlisted && $0.chat == .channel(305) && $0.ids == [topic.topic.id] }), "\(found)")
        XCTAssertTrue(found.contains(where: { $0.kind == .topicUnlisted && $0.chat == .selfUser }), "\(found)")
        XCTAssertTrue(driver.close(), "the Postbox outlived the session")
    }

    /// A defect the topic lists' truth sessions found (M5c task 8; core seed 1 of 1-10), on both paths: a pushed topic's
    /// root whose topic info `resolveForumThreads` failed to fetch twice (the push's finalization asks twice:
    /// `finalStateWithChannelRecovery` and again in `resolveAssociatedMessages`) was stored without its info, which nothing
    /// asked again, so the forum's topic list never listed the topic (`MessageThreadIndexTable` lists a thread only with
    /// its info) while the list's boundary was below it. Fixed (owner, 2026-11-01: option 1): a failed request records the
    /// threads as pending and `managedForumThreadInfoRetries` asks again with the backoff, so the topic is listed.
    func testAPushedTopicWhoseInfoFailsTwiceIsListed() throws {
        let shape = TruthShape.small.withTopicLists
        let world = TruthWorld(seed: 1, initialMessagesPerChat: 3 ... 8, baseDate: self.baseDate, shape: shape)
        let driver = try TruthSessionDriver(world: world, ptsTotalLimit: 10000, seed: 1)
        let failure = TruthStep.failNext("messages.getForumTopicsByID", code: 500, text: "INTERNAL_SERVER_ERROR")
        driver.run([.openTopicList(.channel(305)), failure, failure, .createTopic(.channel(305)), .deliverPushes])
        driver.converge()
        let found = driver.compare()
        let _ = try XCTUnwrap(world.rankedTopics(.channel(305)).first?.topic.id, "the session made no topic")
        XCTAssertEqual(found, [], "a topic whose info request failed twice stayed unlisted")
        XCTAssertTrue(driver.close(), "the Postbox outlived the session")
    }

    /// Monoforums (decision 8 of the truth-server plan; owner, 2026-11-03: "All of them", "Approve as written
    /// (Recommended)"): the monoforum's list, opened, is answered from the world (`getSavedDialogs` with the parent peer)
    /// and holds each user's dialog by its top, pushed messages and answers included; the oracle reports a dialog the
    /// app's list lost.
    func testTheOracleJudgesAMonoforumsList() throws {
        let shape = TruthShape.small.withMonoforums
        let world = TruthWorld(seed: 1, initialMessagesPerChat: 3 ... 8, baseDate: self.baseDate, shape: shape)
        let driver = try TruthSessionDriver(world: world, ptsTotalLimit: 10000, seed: 1)
        let monoforum = TruthPeer.channel(306)
        driver.run([.openTopicList(monoforum), .receiveInMonoforum(monoforum), .answerInMonoforum(monoforum), .deliverPushes, .deleteInMonoforum(monoforum, wholeDialog: true), .receiveInMonoforum(monoforum), .deliverPushes])
        driver.converge()
        XCTAssertEqual(driver.compare(), [])
        XCTAssertTrue(driver.server.requestNames.contains("messages.getSavedDialogs"), "\(driver.server.requestNames)")
        let dialog = try XCTUnwrap(world.savedTops(monoforum).first)
        let peerId = monoforum.peerId
        driver.fixture.transaction { transaction -> Void in
            for message in world.existing(monoforum) where message.savedPeer == dialog.peer {
                transaction.deleteMessages([MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: message.id)], forEachMedia: nil)
            }
        }
        let found = driver.compare()
        XCTAssertTrue(found.contains(where: { $0.kind == .topicUnlisted && $0.chat == monoforum }), "\(found)")
        XCTAssertTrue(driver.close(), "the Postbox outlived the session")
    }

    /// Monoforums (decision 8): seeds 1…5 of the small world with a monoforum and its steps; each session ends with the
    /// monoforum's list the server's.
    func testMonoforumSessionsSmoke() {
        var failures: [String] = []
        let shape = TruthShape.small.withMonoforums
        for seed in UInt64(1) ... 5 {
            let session = makeTruthSession(seed: seed, shape: shape, monoforumSteps: true)
            let result = self.session(seed: seed, steps: session.steps, ptsTotalLimit: session.ptsTotalLimit, shape: shape)
            if result.found.contains(where: { $0.kind != .validationPending }) {
                failures.append("seed \(seed): \(result.found.prefix(3))")
            }
        }
        XCTAssertEqual(failures, [])
    }

    /// Chat folders (decision 4 of the truth-server plan; owner, 2026-11-03: "All of them", "Approve as written
    /// (Recommended)"): the app asks for the server's folders at launch and keeps them, takes a change made elsewhere by
    /// its push, and sends its own (a folder made, one reordered) to the server; the oracle reports folders the app's
    /// state does not have.
    func testTheOracleJudgesChatFolders() throws {
        let shape = TruthShape.small.withFolders
        let world = TruthWorld(seed: 1, initialMessagesPerChat: 3 ... 8, baseDate: self.baseDate, shape: shape)
        let driver = try TruthSessionDriver(world: world, ptsTotalLimit: 10000, seed: 1)
        driver.waitForChatFolders()
        driver.run([.chatFolderElsewhere(.edit, lost: false), .deliverPushes, .chatFolderLocally(.create), .chatFolderLocally(.reorder), .chatFolderElsewhere(.create, lost: true)])
        driver.converge()
        XCTAssertEqual(driver.compare(), [])
        XCTAssertTrue(driver.server.requestNames.contains("messages.getDialogFilters"), "\(driver.server.requestNames)")
        XCTAssertTrue(world.chatFolders.contains(where: { $0.id == 200 }), "the app's folder is not the server's: \(world.chatFolders)")
        XCTAssertEqual(world.chatFolders.first?.id, 200, "the app's reorder is not the server's: \(world.chatFolders)")
        // The app's stored folders lose one, with no sync queued (the interactive call would delete it on the server too).
        driver.fixture.transaction { transaction -> Void in
            let _ = updateChatListFiltersState(transaction: transaction, { state in
                var state = state
                state.filters.removeLast()
                return state
            })
        }
        let found = driver.compare()
        XCTAssertTrue(found.contains(where: { $0.kind == .wrongChatFolders }), "\(found)")
        XCTAssertTrue(driver.close(), "the Postbox outlived the session")
    }

    /// Chat folders, finding B (owner, 2026-11-04: "Deletion wins (Recommended)"): a folder deleted elsewhere, its push
    /// lost, then pinned in locally before the app was told: the app's sync drops the pin with the folder, which the
    /// oracle excuses (the deletion wins); the folder the app lost otherwise is still judged.
    func testADeletionElsewhereWinsOverALocalChange() throws {
        let shape = TruthShape.small.withFolders
        let seed = try XCTUnwrap((UInt64(1) ... 50).first(where: { TruthWorld(seed: $0, initialMessagesPerChat: 3 ... 8, baseDate: self.baseDate, shape: shape).chatFolders.count == 1 }), "no seed with one folder")
        let world = TruthWorld(seed: seed, initialMessagesPerChat: 3 ... 8, baseDate: self.baseDate, shape: shape)
        let driver = try TruthSessionDriver(world: world, ptsTotalLimit: 10000, seed: seed)
        driver.waitForChatFolders()
        driver.run([.chatFolderElsewhere(.delete, lost: true), .chatFolderLocally(.pin)])
        driver.converge()
        XCTAssertTrue(world.chatFolders.isEmpty, "\(world.chatFolders)")
        XCTAssertTrue(driver.log.contains(where: { $0.hasPrefix("app chat folders [F2") }), "the app pinned in no folder: \(driver.log)")
        XCTAssertEqual(driver.compare(), [])
        XCTAssertTrue(driver.close(), "the Postbox outlived the session")
    }

    /// Chat folders, finding C (owner, 2026-11-04: "App's folder wins (Recommended)"): the app pins a chat in its folder,
    /// its sync refused, so the change stays unsent; another device then edits the same folder (push lost); the app's
    /// next sync sends its whole folder over the edit, which the oracle excuses.
    func testTheAppsUnsentFolderWinsOverAnEditElsewhere() throws {
        let shape = TruthShape.small.withFolders
        let seed = try XCTUnwrap((UInt64(1) ... 50).first(where: { TruthWorld(seed: $0, initialMessagesPerChat: 3 ... 8, baseDate: self.baseDate, shape: shape).chatFolders.count == 1 }), "no seed with one folder")
        let world = TruthWorld(seed: seed, initialMessagesPerChat: 3 ... 8, baseDate: self.baseDate, shape: shape)
        let driver = try TruthSessionDriver(world: world, ptsTotalLimit: 10000, seed: seed)
        driver.waitForChatFolders()
        driver.run([.failNext("messages.getDialogFilters", code: 400, text: "FILTER_ID_INVALID"), .chatFolderLocally(.pin), .chatFolderElsewhere(.edit, lost: true)])
        driver.converge()
        let app = try XCTUnwrap(driver.log.last(where: { $0.hasPrefix("app chat folders [F2") }), "the app pinned in no folder: \(driver.log)")
        XCTAssertTrue(app.contains("\(world.chatFolders.first.map { "\($0)" } ?? "none")"), "the server's folder is not the app's: \(world.chatFolders), \(app)")
        XCTAssertEqual(driver.compare(), [])
        XCTAssertTrue(driver.close(), "the Postbox outlived the session")
    }

    /// Chat folders, old seeds 122 and 174 (owner, 2026-11-04: "App's order wins (Recommended)"): the app reorders its
    /// folders, its sync refused, so the order stays unsent; another device reorders them (push lost); the app's next
    /// sync sends its order over it, which the oracle excuses.
    func testTheAppsUnsentOrderWinsOverAReorderElsewhere() throws {
        let shape = TruthShape.small.withFolders
        let seed = try XCTUnwrap((UInt64(1) ... 80).first(where: { TruthWorld(seed: $0, initialMessagesPerChat: 3 ... 8, baseDate: self.baseDate, shape: shape).chatFolders.count == 3 }), "no seed with three folders")
        let world = TruthWorld(seed: seed, initialMessagesPerChat: 3 ... 8, baseDate: self.baseDate, shape: shape)
        let driver = try TruthSessionDriver(world: world, ptsTotalLimit: 10000, seed: seed)
        driver.waitForChatFolders()
        driver.run([.failNext("messages.getDialogFilters", code: 400, text: "FILTER_ID_INVALID"), .chatFolderLocally(.reorder), .chatFolderElsewhere(.reorder, lost: true), .chatFolderElsewhere(.reorder, lost: true)])
        driver.converge()
        XCTAssertEqual(world.chatFolders.map { $0.id }, [4, 2, 3], "the server's order is not the app's: \(world.chatFolders)")
        XCTAssertEqual(driver.compare(), [])
        XCTAssertTrue(driver.close(), "the Postbox outlived the session")
    }

    /// Chat folders, core seed 70 (owner, 2026-11-04: "Net change wins (Recommended)"): the app pins a chat in a folder
    /// that another device pinned too (push lost) and takes it out again before any sync of its own answered; back at the
    /// stored base's copy, the change reads as none and the server's copy stands, which the oracle excuses. The seed's
    /// session as the long run draws it (folders, the extension's polls); on the old path it has no such change.
    func testANetChangeOfNoneLetsTheServersCopyStand() {
        var shape = TruthShape.small.withTopicLists.withReadStates.withOutbox.withFolders
        if !truthTopicListOn {
            shape = TruthShape.small.withReadStates.withOutbox.withFolders
        }
        let session = makeTruthSession(seed: 70, shape: shape, extensionPolls: true, folderSteps: true)
        let result = self.session(seed: 70, steps: session.steps, ptsTotalLimit: session.ptsTotalLimit, shape: shape)
        XCTAssertFalse(result.found.contains(where: { $0.kind != .validationPending }), "\(result.found)")
    }

    /// Chat folders, seed 70 under load (the one machine's 20-run loops, 2026-11-30: once on each core target): the
    /// driver's local change lands as the app's does, onto the folders as they are when it is written. A folder made
    /// elsewhere (its push lost) that the sync's answer stored into the app's folders and the base between the driver's
    /// read and its write was written over by the change, made from the read; the next sync read it as deleted here and
    /// deleted it on the server. The app's own folder edits compute inside their write (`updateChatListFiltersInteractively`).
    func testALocalFolderChangeKeepsAFolderStoredJustBeforeIt() throws {
        let shape = TruthShape.small.withFolders
        let seed = try XCTUnwrap((UInt64(1) ... 80).first(where: { TruthWorld(seed: $0, initialMessagesPerChat: 3 ... 8, baseDate: self.baseDate, shape: shape).chatFolders.count >= 2 }), "no seed with two folders")
        let world = TruthWorld(seed: seed, initialMessagesPerChat: 3 ... 8, baseDate: self.baseDate, shape: shape)
        let driver = try TruthSessionDriver(world: world, ptsTotalLimit: 10000, seed: seed)
        driver.waitForChatFolders()
        let before = Set(world.chatFolders.map { $0.id })
        driver.run([.chatFolderElsewhere(.create, lost: true)])
        let made = try XCTUnwrap(world.chatFolders.first(where: { !before.contains($0.id) }), "no folder made elsewhere")
        let filter = TruthSessionDriver.chatListFilter(made)
        // The sync's store at its answer, between the change's read and its write: the app's folders and the base both
        // take the folder made elsewhere.
        driver.beforeLocalFolderWrite = { [weak driver] in
            guard let driver else {
                return
            }
            driver.beforeLocalFolderWrite = nil
            driver.fixture.transaction { transaction -> Void in
                let _ = updateChatListFiltersState(transaction: transaction, { state in
                    var state = state
                    state.filters.append(filter)
                    state.remoteFilters = (state.remoteFilters ?? []) + [filter]
                    return state
                })
            }
        }
        driver.run([.chatFolderLocally(.reorder)])
        driver.converge()
        XCTAssertTrue(world.chatFolders.contains(where: { $0.id == made.id }), "the folder made elsewhere was deleted: \(world.chatFolders.map { $0.id })")
        XCTAssertEqual(driver.compare(), [])
        XCTAssertTrue(driver.close(), "the Postbox outlived the session")
    }

    /// Chat folders (decision 4): seeds 1…5 of the small world with folders and their steps.
    func testChatFolderSessionsSmoke() {
        var failures: [String] = []
        let shape = TruthShape.small.withFolders
        for seed in UInt64(1) ... 5 {
            let session = makeTruthSession(seed: seed, shape: shape, folderSteps: true)
            let result = self.session(seed: seed, steps: session.steps, ptsTotalLimit: session.ptsTotalLimit, shape: shape)
            if result.found.contains(where: { $0.kind != .validationPending }) {
                failures.append("seed \(seed): \(result.found.prefix(3))")
            }
        }
        XCTAssertEqual(failures, [])
    }

    /// Stickers and custom emoji (decision 6 of the truth-server plan; owner, 2026-11-03: "All of them", "Approve as
    /// written (Recommended)"): the app asks for the installed sets at launch and keeps them, takes a change made elsewhere
    /// by its push, sends its own (a set installed, the sets reordered) to the server, and fetches the documents of the
    /// custom emoji its messages carry; the oracle reports sets the app's state does not have, and a custom emoji whose
    /// document is not stored.
    func testTheOracleJudgesStickerSets() throws {
        let shape = TruthShape.small.withStickers
        let world = TruthWorld(seed: 1, initialMessagesPerChat: 3 ... 8, baseDate: self.baseDate, shape: shape)
        let driver = try TruthSessionDriver(world: world, ptsTotalLimit: 10000, seed: 1)
        driver.waitForStickerSets()
        driver.run([.stickersElsewhere(.install, .stickers, lost: false), .deliverPushes, .stickersLocally(.install, .emoji), .stickersLocally(.reorder, .stickers), .stickersElsewhere(.reorder, .emoji, lost: true)])
        driver.converge()
        XCTAssertEqual(driver.compare(), [])
        for name in ["messages.getAllStickers", "messages.getEmojiStickers", "messages.installStickerSet", "messages.reorderStickerSets"] {
            XCTAssertTrue(driver.server.requestNames.contains(name), "\(name) not asked: \(driver.server.requestNames)")
        }
        let appStickers = driver.fixture.transaction { transaction in transaction.getItemCollectionsInfos(namespace: Namespaces.ItemCollection.CloudStickerPacks).map { $0.0.id } } ?? []
        XCTAssertEqual(appStickers, world.installedStickerSets(.stickers))
        // The app's stored sets lose one, with no sync queued (the interactive call would uninstall it on the server too),
        // and a custom emoji's document is forgotten.
        driver.fixture.transaction { transaction -> Void in
            var infos = transaction.getItemCollectionsInfos(namespace: Namespaces.ItemCollection.CloudStickerPacks)
            infos.removeLast()
            transaction.replaceItemCollectionInfos(namespace: Namespaces.ItemCollection.CloudStickerPacks, itemCollectionInfos: infos)
        }
        let found = driver.compare()
        XCTAssertTrue(found.contains(where: { $0.kind == .wrongStickerSets }), "\(found)")
        // Every custom emoji of a stored message has its document stored (Postbox cannot forget one document, so the
        // oracle's `customEmojiUnresolved` is checked by the runs, not here).
        let carrying = world.chats().flatMap { world.existing($0) }.filter { message in
            !message.customEmoji.isEmpty && (driver.fixture.transaction { transaction in transaction.getMessage(MessageId(peerId: message.chat.peerId, namespace: Namespaces.Message.Cloud, id: message.id)) != nil } ?? false)
        }
        XCTAssertFalse(carrying.isEmpty, "no stored message with a custom emoji")
        for message in carrying {
            XCTAssertEqual(driver.fixture.transaction { transaction in transaction.filterStoredMediaIds(namespace: Namespaces.Media.CloudFile, ids: Set(message.customEmoji)) } ?? [0], [], "\(message.chat) \(message.id): its custom emoji's document was not fetched")
        }
        XCTAssertTrue(driver.close(), "the Postbox outlived the session")
    }

    /// Stickers, core 99 (owner, 2026-11-05: "Net change wins (Recommended)"): the app installs set X while its syncs
    /// fail, another device installs the same X (push lost), and the app archives X before any sync of its own answered.
    /// The app's install and archive cancel out unsent, so the other device's install stands, which the oracle excuses.
    func testANetStickerChangeOfNoneLetsTheServersSetStand() throws {
        let shape = TruthShape.small.withStickers
        let world = TruthWorld(seed: 1, initialMessagesPerChat: 3 ... 8, baseDate: self.baseDate, shape: shape)
        let driver = try TruthSessionDriver(world: world, ptsTotalLimit: 10000, seed: 1)
        driver.waitForStickerSets()
        let x = try XCTUnwrap(TruthWorld.stickerCatalog.first(where: { $0.kind == .stickers && !world.installedStickerSets(.stickers).contains($0.id) })).id
        driver.run([.failNext("messages.getAllStickers", code: 500, text: "INTERNAL_SERVER_ERROR"), .failNext("messages.getAllStickers", code: 500, text: "INTERNAL_SERVER_ERROR"), .failNext("messages.getAllStickers", code: 500, text: "INTERNAL_SERVER_ERROR")])
        driver.stickersLocally(.install, .stickers, id: x)
        driver.stickersElsewhere(.install, .stickers, lost: true, id: x)
        driver.stickersLocally(.archive, .stickers, id: x)
        driver.converge()
        XCTAssertTrue(world.installedStickerSets(.stickers).contains(x), "the other device's install did not stand: \(world.installedStickerSets(.stickers))")
        XCTAssertTrue(driver.log.contains(where: { $0.hasPrefix("app sticker sets stickers") && !$0.contains("\(x)") }), "the app never archived \(x): \(driver.log.filter { $0.contains("sticker") })")
        XCTAssertEqual(driver.compare(), [])
        XCTAssertTrue(driver.close(), "the Postbox outlived the session")
    }

    /// Stories (decision 5): at rest every stored message's story has something stored for it, as the server answered
    /// (`compareStories`); a story stored as missing although its answer said live is `storyWrong`.
    func testTheOracleJudgesStories() throws {
        let shape = TruthShape.small.withStories
        let world = TruthWorld(seed: 1, initialMessagesPerChat: 3 ... 8, baseDate: self.baseDate, shape: shape)
        let driver = try TruthSessionDriver(world: world, ptsTotalLimit: 10000, seed: 1)
        driver.run([.storyElsewhere(.delete, lost: false), .deliverPushes, .storyElsewhere(.post, lost: true), .storyElsewhere(.expire, lost: false)])
        driver.converge()
        XCTAssertEqual(driver.compare(), [])
        XCTAssertTrue(driver.server.requestNames.contains("stories.getStoriesByID"), "getStoriesByID not asked: \(driver.server.requestNames)")
        let carrying = world.chats().flatMap { world.existing($0) }.filter { message in
            message.story != nil && (driver.fixture.transaction { transaction in transaction.getMessage(MessageId(peerId: message.chat.peerId, namespace: Namespaces.Message.Cloud, id: message.id)) != nil } ?? false)
        }
        XCTAssertFalse(carrying.isEmpty, "no stored message is a story's media")
        guard let live = carrying.first(where: { world.story($0.story!)?.live ?? false }), let key = live.story else {
            return XCTFail("no stored message's story is live")
        }
        driver.fixture.transaction { transaction -> Void in
            transaction.setStory(id: StoryId(peerId: TruthPeer.user(key.peer).peerId, id: key.id), value: CodableEntry(data: Data()))
        }
        let found = driver.compare()
        XCTAssertTrue(found.contains(where: { $0.kind == .storyWrong }), "\(found)")
        XCTAssertTrue(driver.close(), "the Postbox outlived the session")
    }

    /// Stories (decision 5, old 262): a story is posted elsewhere, its push held back; it is deleted, its push lost; the
    /// app's ask is answered missing; then the late post push arrives and the app keeps its item. The oracle excuses it
    /// (owner, 2026-11-05: "Drop from list (Recommended)", the late push only): with no version on a story, the answer
    /// and the push cannot be ordered. Without the excuse it is `storyWrong`.
    func testALatePostPushAfterAMissingAnswerIsExcused() throws {
        let shape = TruthShape.small.withStories
        let world = TruthWorld(seed: 1, initialMessagesPerChat: 3 ... 8, baseDate: self.baseDate, shape: shape)
        let driver = try TruthSessionDriver(world: world, ptsTotalLimit: 10000, seed: 1)
        driver.converge()
        XCTAssertEqual(driver.compare(), [])
        let key = driver.lateStoryPushScenario()
        let found = driver.compare()
        XCTAssertFalse(found.contains(where: { $0.kind == .storyWrong }), "\(found)")
        // The app keeps the late push's item, as it should.
        let stored = driver.fixture.transaction { $0.getStory(id: StoryId(peerId: TruthPeer.user(key.peer).peerId, id: key.id)) } ?? nil
        XCTAssertEqual(stored?.data.isEmpty, false, "the late push's item was not stored")
        XCTAssertTrue(driver.close(), "the Postbox outlived the session")
    }

    /// Drafts made elsewhere (decision 9), with the owner's Q5 answer: one set elsewhere and delivered (told, sequenced),
    /// one whose push is lost (the seq gap's difference carries it); the app holds both. A draft of the app's other than a
    /// told one made elsewhere is `draftWrong`. (Without `differenceCarries` only a dialog tells a draft:
    /// `testADialogCarriesTheDraft`.)
    func testTheOracleJudgesDrafts() throws {
        for shape in [TruthShape.small.withDrafts.withDifferenceCarries] {
            let world = TruthWorld(seed: 1, initialMessagesPerChat: 3 ... 8, baseDate: self.baseDate, shape: shape)
            let driver = try TruthSessionDriver(world: world, ptsTotalLimit: 10000, seed: 1)
            driver.run([.draftElsewhere(.user(201), lost: false), .deliverPushes, .draftElsewhere(.user(202), lost: true), .deliverPushes])
            driver.converge()
            XCTAssertEqual(driver.compare(), [], "\(shape.differenceCarries ? "carrying" : "plain")")
            guard let chat = [TruthPeer.user(201), .user(202)].first(where: { !(world.drafts[$0] ?? "").isEmpty && world.draftTold($0) }) else {
                let _ = driver.close()
                return XCTFail("no told draft made elsewhere")
            }
            driver.fixture.transaction { transaction -> Void in
                _internal_updateChatInputState(transaction: transaction, peerId: chat.peerId, threadId: nil, inputState: SynchronizeableChatInputState(replySubject: nil, text: "tampered", entities: [], timestamp: world.date + 100, textSelection: nil, messageEffectId: nil, suggestedPost: nil))
            }
            let found = driver.compare()
            XCTAssertTrue(found.contains(where: { $0.kind == .draftWrong }), "\(found)")
            XCTAssertTrue(driver.close(), "the Postbox outlived the session")
        }
    }

    /// Drafts made elsewhere (decision 9): seeds 1…5 of the small world with drafts and their steps, and 1…3 with
    /// differences that carry what has no pts.
    func testDraftSessionsSmoke() {
        var failures: [String] = []
        for (shape, seeds) in [(TruthShape.small.withDrafts, UInt64(1) ... 5), (TruthShape.small.withDrafts.withDifferenceCarries, UInt64(1) ... 3)] {
            for seed in seeds {
                let session = makeTruthSession(seed: seed, shape: shape, draftSteps: true)
                let result = self.session(seed: seed, steps: session.steps, ptsTotalLimit: session.ptsTotalLimit, shape: shape)
                if result.found.contains(where: { $0.kind != .validationPending }) {
                    failures.append("seed \(seed)\(shape.differenceCarries ? " carrying" : ""): \(result.found.prefix(3))")
                }
            }
        }
        XCTAssertEqual(failures, [])
    }

    /// Pinned saved chats (decision 7): seeds 1…5 of the small world with saved messages, their pins and its steps.
    func testPinnedSavedSessionsSmoke() {
        var failures: [String] = []
        let shape = TruthShape.small.withTopicLists.withPinnedSaved
        for seed in UInt64(1) ... 5 {
            let session = makeTruthSession(seed: seed, shape: shape, pinnedSavedSteps: true)
            let result = self.session(seed: seed, steps: session.steps, ptsTotalLimit: session.ptsTotalLimit, shape: shape)
            if result.found.contains(where: { $0.kind != .validationPending }) {
                failures.append("seed \(seed): \(result.found.prefix(3))")
            }
        }
        XCTAssertEqual(failures, [])
    }

    /// Pinned saved chats (decision 7): a saved chat pinned elsewhere, its push lost, reaches the app once a pinned saved
    /// chat's push is delivered (its sync asks the server's order); a local pin reaches the server. A pin the app holds that
    /// the server does not, once told, is `wrongPinnedSaved`.
    func testTheOracleJudgesPinnedSaved() throws {
        let shape = TruthShape.small.withTopicLists.withPinnedSaved
        let world = TruthWorld(seed: 1, initialMessagesPerChat: 3 ... 8, baseDate: self.baseDate, shape: shape)
        let peers = world.savedTops(.selfUser).map { $0.peer }
        guard peers.count >= 2 else {
            return XCTFail("seed 1 has fewer than two saved dialogs: \(peers)")
        }
        let driver = try TruthSessionDriver(world: world, ptsTotalLimit: 10000, seed: 1)
        driver.run([.savedPinElsewhere(peers[0], lost: true), .savedPinLocally(peers[1]), .deliverPushes])
        driver.converge()
        XCTAssertEqual(driver.compare(), [])
        XCTAssertEqual(Set(world.savedPinned), Set([peers[0], peers[1]]), "the server's pins")
        XCTAssertTrue(world.savedPinnedTold, "the local pin's sync asked the server's order")
        driver.fixture.transaction { transaction -> Void in
            transaction.setPeerPinnedThreads(peerId: StateSyncFixture.accountPeerId, threadIds: [])
        }
        let found = driver.compare()
        XCTAssertTrue(found.contains(where: { $0.kind == .wrongPinnedSaved }), "\(found)")
        XCTAssertTrue(driver.close(), "the Postbox outlived the session")
    }

    /// Stories (decision 5): seeds 1…5 of the small world with stories and their steps.
    func testStorySessionsSmoke() {
        var failures: [String] = []
        let shape = TruthShape.small.withStories
        for seed in UInt64(1) ... 5 {
            let session = makeTruthSession(seed: seed, shape: shape, storySteps: true)
            let result = self.session(seed: seed, steps: session.steps, ptsTotalLimit: session.ptsTotalLimit, shape: shape)
            if result.found.contains(where: { $0.kind != .validationPending }) {
                failures.append("seed \(seed): \(result.found.prefix(3))")
            }
        }
        XCTAssertEqual(failures, [])
    }

    /// Stickers and custom emoji (decision 6): seeds 1…5 of the small world with stickers and their steps.
    func testStickerSessionsSmoke() {
        var failures: [String] = []
        let shape = TruthShape.small.withStickers
        for seed in UInt64(1) ... 5 {
            let session = makeTruthSession(seed: seed, shape: shape, stickerSteps: true)
            let result = self.session(seed: seed, steps: session.steps, ptsTotalLimit: session.ptsTotalLimit, shape: shape)
            if result.found.contains(where: { $0.kind != .validationPending }) {
                failures.append("seed \(seed): \(result.found.prefix(3))")
            }
        }
        XCTAssertEqual(failures, [])
    }

    // MARK: - The refresh machine's entries (launch sync time, Part 4a)

    private static let refreshRequests = ["messages.getAvailableReactions", "messages.getAttachMenuBots", "help.getAppConfig", "contacts.getTopPeers"]

    /// A session of the small world with the refresh entries, launched: every entry fetched at its version 1.
    private func refreshSession(seed: UInt64 = 1, file: StaticString = #filePath, line: UInt = #line) throws -> (world: TruthWorld, driver: TruthSessionDriver) {
        let world = TruthWorld(seed: seed, initialMessagesPerChat: 3 ... 8, baseDate: self.baseDate, shape: TruthShape.small.withRefresh)
        let driver = try TruthSessionDriver(world: world, ptsTotalLimit: 10000, seed: seed)
        XCTAssertEqual(driver.storedRefreshVersions(), [.availableReactions: 1, .attachMenuBots: 1, .appConfiguration: 1], "the launch stored every entry", file: file, line: line)
        for name in TruthSessionTests.refreshRequests {
            XCTAssertTrue(driver.server.requestNames.contains(name), "\(name) not asked at the launch", file: file, line: line)
        }
        return (world, driver)
    }

    /// The refresh requests sent since `count` requests.
    private func refreshRequests(_ driver: TruthSessionDriver, since count: Int) -> [String] {
        return driver.server.requestNames.dropFirst(count).filter { TruthSessionTests.refreshRequests.contains($0) }
    }

    /// A signalled change delivered (`updateAttachMenuBots`, `updateConfig`): the entry is fetched again at once, and
    /// only that entry; the new configuration keeps the session's `pts_total_limit`.
    func testASignalledRefreshChangeIsFetchedAgain() throws {
        try XCTSkipUnless(StateSyncFixture.useLeanSyncCore, "the refresh machine runs on the core path only")
        let (world, driver) = try self.refreshSession()
        let before = driver.server.requests.count
        driver.run([.refreshChange(.attachMenuBots, signalled: true), .refreshChange(.appConfiguration, signalled: true), .deliverPushes])
        XCTAssertEqual(driver.storedRefreshVersions(), [.availableReactions: 1, .attachMenuBots: 2, .appConfiguration: 2])
        XCTAssertEqual(Set(self.refreshRequests(driver, since: before)), Set(["messages.getAttachMenuBots", "help.getAppConfig"]), "\(driver.server.requestNames.dropFirst(before))")
        XCTAssertEqual(driver.fixture.transaction { currentPtsTotalLimit(transaction: $0) } ?? nil, 10000, "the new configuration dropped the session's limit")
        XCTAssertEqual(world.refreshVersion(.attachMenuBots), 2)
        XCTAssertEqual(driver.problems.filter { $0.kind == .refreshStale }, [])
        driver.converge()
        XCTAssertEqual(driver.compare(), [])
        XCTAssertTrue(driver.close(), "the Postbox outlived the session")
    }

    /// A signalled change whose push is dropped: a lost session, so the server's session reset follows the delivery, and
    /// the reset makes the attach-menu bots due. A dropped `updateConfig` has no such trigger: the configuration is
    /// fetched again at the next launch, and owed nothing before it.
    func testADroppedRefreshPushIsFetchedAtTheSessionReset() throws {
        try XCTSkipUnless(StateSyncFixture.useLeanSyncCore, "the refresh machine runs on the core path only")
        let (_, driver) = try self.refreshSession()
        var before = driver.server.requests.count
        driver.run([.dropNextPush, .refreshChange(.attachMenuBots, signalled: true), .deliverPushes])
        XCTAssertEqual(driver.storedRefreshVersions()[.attachMenuBots], 2, "the session reset did not fetch the bots")
        XCTAssertEqual(self.refreshRequests(driver, since: before), ["messages.getAttachMenuBots"])
        XCTAssertTrue(driver.server.requestNames.dropFirst(before).contains("updates.getDifference"), "no reset's catch-up: \(driver.server.requestNames.dropFirst(before))")

        before = driver.server.requests.count
        driver.run([.dropNextPush, .refreshChange(.appConfiguration, signalled: true), .deliverPushes])
        XCTAssertEqual(driver.storedRefreshVersions()[.appConfiguration], 1, "nothing triggers the configuration")
        XCTAssertFalse(self.refreshRequests(driver, since: before).contains("help.getAppConfig"))
        XCTAssertEqual(driver.problems.filter { $0.kind == .refreshStale }, [])
        driver.run([.restartApp])
        XCTAssertEqual(driver.storedRefreshVersions()[.appConfiguration], 2, "the launch did not fetch the configuration")
        driver.converge()
        XCTAssertEqual(driver.compare(), [])
        XCTAssertTrue(driver.close(), "the Postbox outlived the session")
    }

    /// An unsignalled change (the available reactions have no push; the bots and the configuration changed without one):
    /// nothing is fetched until the next launch, which fetches every entry.
    func testAnUnsignalledRefreshChangeWaitsForTheNextLaunch() throws {
        try XCTSkipUnless(StateSyncFixture.useLeanSyncCore, "the refresh machine runs on the core path only")
        let (_, driver) = try self.refreshSession()
        let before = driver.server.requests.count
        driver.run([.refreshChange(.availableReactions, signalled: true), .refreshChange(.attachMenuBots, signalled: false), .refreshChange(.appConfiguration, signalled: false), .deliverPushes])
        XCTAssertEqual(driver.storedRefreshVersions(), [.availableReactions: 1, .attachMenuBots: 1, .appConfiguration: 1])
        XCTAssertEqual(self.refreshRequests(driver, since: before), [])
        XCTAssertEqual(driver.problems.filter { $0.kind == .refreshStale }, [])
        driver.run([.goOffline, .goOnline])
        XCTAssertEqual(driver.storedRefreshVersions(), [.availableReactions: 2, .attachMenuBots: 2, .appConfiguration: 2])
        driver.converge()
        XCTAssertEqual(driver.compare(), [])
        XCTAssertTrue(driver.close(), "the Postbox outlived the session")
    }

    /// The oracle judges the refresh entries: an app that does not act on a delivered `updateConfig` (its wiring cut) is
    /// reported with the configuration it stored and the version the push owed.
    func testTheOracleJudgesRefreshedCopies() throws {
        try XCTSkipUnless(StateSyncFixture.useLeanSyncCore, "the refresh machine runs on the core path only")
        let (_, driver) = try self.refreshSession()
        // The app's request is refused (a definite answer: nothing stored), so the copy stays behind what the push owed.
        driver.server.on("help.getAppConfig", .error(code: 400, text: "CONFIG_REFUSED"))
        driver.run([.refreshChange(.appConfiguration, signalled: true), .deliverPushes])
        let stale = driver.problems.filter { $0.kind == .refreshStale }
        XCTAssertEqual(stale.map { $0.ids }, [[1, 2]], "\(driver.problems)")
        XCTAssertTrue(stale.first?.note.hasPrefix("appConfiguration after deliverPushes") ?? false, "\(stale)")
        XCTAssertTrue(driver.close(), "the Postbox outlived the session")
    }

    /// A refresh push delivered while the app waits out a pts gap (the first of two messages' pushes dropped, so the
    /// delivery starts a poll): its group is dropped (Q5), but the host took its trigger first, so it is fetched and the
    /// judgment finds nothing.
    func testARefreshPushLostToAPollIsStillFetched() throws {
        try XCTSkipUnless(StateSyncFixture.useLeanSyncCore, "the refresh machine runs on the core path only")
        let (_, driver) = try self.refreshSession()
        let before = driver.server.requests.count
        driver.run([.receive(.user(201)), .receive(.user(201)), .dropNextPush, .refreshChange(.appConfiguration, signalled: true), .deliverPushes])
        XCTAssertTrue(driver.server.requestNames.dropFirst(before).contains("updates.getDifference"), "no poll: \(driver.server.requestNames.dropFirst(before))")
        XCTAssertTrue(driver.server.requestNames.dropFirst(before).contains("help.getAppConfig"), "\(driver.server.requestNames.dropFirst(before))")
        XCTAssertEqual(driver.problems.filter { $0.kind == .refreshStale }, [])
        driver.converge()
        XCTAssertEqual(driver.compare(), [])
        XCTAssertTrue(driver.close(), "the Postbox outlived the session")
    }

    /// The refresh entries (launch sync time, Part 4a): seeds 1…5 of the small world with them and their steps.
    func testRefreshSessionsSmoke() throws {
        try XCTSkipUnless(StateSyncFixture.useLeanSyncCore, "the refresh machine runs on the core path only")
        var failures: [String] = []
        let shape = TruthShape.small.withRefresh
        for seed in UInt64(1) ... 5 {
            let session = makeTruthSession(seed: seed, shape: shape, refreshSteps: true)
            let result = self.session(seed: seed, steps: session.steps, ptsTotalLimit: session.ptsTotalLimit, shape: shape)
            if result.found.contains(where: { $0.kind != .validationPending }) {
                failures.append("seed \(seed): \(result.found.prefix(3))")
            }
        }
        XCTAssertEqual(failures, [])
    }

    /// The long run (`docs/superpowers/plans/2026-10-25-state-sync-truth-server/run-truth.sh`): seeds
    /// `TRUTH_SEEDS=<first>-<last>` from the test environment, skipped without it. One line per seed,
    /// `TRUTH seed=<n> steps=<k> result=ok|<discrepancies>`, then a summary; fails when a seed found anything but
    /// validation-pending channel messages. `TRUTH_SHAPE=large` runs the large world (`TruthShape.large`),
    /// `TRUTH_TIMING=jitter` delivers answers and pushes late (`TruthSessionDriver(jitter:)`). With topic lists on
    /// (`truthTopicListOn`, M5c) the world has a forum and saved messages (`TruthShape.withTopicLists`), with read state
    /// on (`truthReadStateOn`, M6a) every chat's and topic's read marks (`TruthShape.withReadStates`), with the outbox on
    /// (`truthOutboxOn`, M6b) its server copies and steps (`TruthShape.withOutbox`), with `TRUTH_MONOFORUMS=1`
    /// (`truthMonoforumsOn`, decision 8) a monoforum and its steps (`TruthShape.withMonoforums`), with `TRUTH_FOLDERS=1`
    /// (`truthFoldersOn`, decision 4) the account's chat folders and their steps (`TruthShape.withFolders`), with
    /// `TRUTH_STICKERS=1` (`truthStickersOn`, decision 6) installed sets, custom emoji and their steps
    /// (`TruthShape.withStickers`), with `TRUTH_STORIES=1` (`truthStoriesOn`, decision 5) stories, messages that are
    /// their media, and their steps (`TruthShape.withStories`), with `TRUTH_REFRESH=1` (`truthRefreshOn`, launch sync
    /// time Part 4a) the refresh machine's entries, their changes and the refresh judgment (`TruthShape.withRefresh`).
    func testRandomSessionsLong() throws {
        let range = ProcessInfo.processInfo.environment["TRUTH_SEEDS"]?.split(separator: "-").compactMap { UInt64($0) } ?? []
        try XCTSkipIf(range.count != 2 || range[0] > range[1], "TRUTH_SEEDS=<first>-<last> is not set")
        let baseShape: TruthShape = ProcessInfo.processInfo.environment["TRUTH_SHAPE"] == "large" ? .large : .small
        var shape = truthTopicListOn ? baseShape.withTopicLists : baseShape
        if truthReadStateOn {
            shape = shape.withReadStates
        }
        if truthOutboxOn {
            shape = shape.withOutbox
        }
        if truthMonoforumsOn {
            shape = shape.withMonoforums
        }
        if truthFoldersOn {
            shape = shape.withFolders
        }
        // The dormant channel (phase C4h) only with `TRUTH_DORMANT=1`, and beyond the first page only in the large world.
        if ProcessInfo.processInfo.environment["TRUTH_DORMANT"] == "1" {
            shape = shape.withDormantChannel
        }
        if truthStickersOn {
            shape = shape.withStickers
        }
        if truthStoriesOn {
            shape = truthStoryRepliesOn ? shape.withStoryReplies : shape.withStories
        }
        // Drafts made elsewhere (decision 9) only with `TRUTH_DRAFTS=1`; differences that carry what has no pts unless
        // `TRUTH_DIFFERENCE_CARRIES=0`.
        if truthDraftsOn {
            shape = shape.withDrafts
        }
        if truthDifferenceCarriesOn {
            shape = shape.withDifferenceCarries
        }
        // Pinned saved chats (decision 7) only with `TRUTH_PINNED_SAVED=1`.
        if truthPinnedSavedOn {
            shape = shape.withPinnedSaved
        }
        // Unread counters (plan 2a) unless `TRUTH_COUNTERS=0`.
        if truthCountersOn {
            shape = shape.withCounters
        }
        // The refresh machine's entries (launch sync time, Part 4a) only with `TRUTH_REFRESH=1`.
        if truthRefreshOn {
            shape = shape.withRefresh
        }
        let jitter = ProcessInfo.processInfo.environment["TRUTH_TIMING"] == "jitter"
        var counts: [String: Int] = [:]
        var failing: [UInt64] = []
        for seed in range[0] ... range[1] {
            let session = makeTruthSession(seed: seed, shape: shape)
            let result = self.session(seed: seed, steps: session.steps, ptsTotalLimit: session.ptsTotalLimit, shape: shape, jitter: jitter)
            let summary = result.found.isEmpty ? "ok" : result.found.map { $0.description }.joined(separator: "; ")
            print("TRUTH seed=\(seed) steps=\(session.steps.count) result=\(summary)")
            for found in result.found {
                counts[found.kind.rawValue, default: 0] += 1
            }
            if result.found.contains(where: { $0.kind != .validationPending }) {
                failing.append(seed)
            }
        }
        print("TRUTH summary seeds=\(range[0])-\(range[1]) failing=\(failing.count) kinds=\(counts.sorted(by: { $0.key < $1.key }))")
        XCTAssertEqual(failing, [])
    }
}
