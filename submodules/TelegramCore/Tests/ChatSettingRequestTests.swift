import XCTest
import Postbox
import SwiftSignalKit
import NetworkPrimitives
import TelegramApi
@testable import TelegramCore

/// A chat's settings (the default rights, the boosts, slow mode, the price, anti-spam, the signatures) say when the server refuses them; a
/// refusal used to be dropped, and the page kept showing a value that nobody had. The server is played by a closure.
final class ChatSettingRequestTests: XCTestCase {
    private enum Outcome: Equatable {
        case completed
        case failed
    }

    private static let emptyUpdates: Api.Updates = .updates(.init(updates: [], users: [], chats: [], date: 0, seq: 0))
    private static let notModified: MTRpcError = MTRpcError(errorCode: 400, errorDescription: "CHAT_NOT_MODIFIED")
    private static let refusals: [MTRpcError] = [
        MTRpcError(errorCode: 400, errorDescription: "CHAT_ADMIN_REQUIRED"),
        MTRpcError(errorCode: 403, errorDescription: "RIGHT_FORBIDDEN"),
        MTRpcError(errorCode: 500, errorDescription: "INTERNAL")
    ]

    private let groupId = PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(500))
    private let channelId = StateSyncFixture.channelPeerId(600)
    private let communityId = StateSyncFixture.channelPeerId(700)
    private let monoforumId = StateSyncFixture.channelPeerId(800)
    private let broadcastId = StateSyncFixture.channelPeerId(900)
    private let unknownId = StateSyncFixture.channelPeerId(999)
    private var fixture: StateSyncFixture!
    /// What was asked for, and how many answers' updates were handed over.
    private var sent: [String] = []
    private var appliedUpdates = 0
    private var refetches = 0

    override func setUpWithError() throws {
        try super.setUpWithError()
        self.fixture = try StateSyncFixture(name: "chat-setting")
        let community = TelegramCommunity(id: self.communityId, accessHash: .personal(77), title: "C", photo: [], creationDate: 0, participationStatus: .member, flags: [], collapsedInDialogs: true, adminRights: nil, defaultBannedRights: nil)
        let group = TelegramGroup(id: self.groupId, title: "G", photo: [], participantCount: 2, role: .creator(rank: nil), membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 1)
        let monoforum = StateSyncFixture.makeChannel(id: self.monoforumId, accessHash: 88, title: "M", isBroadcast: false)
        let broadcast = StateSyncFixture.makeChannel(id: self.broadcastId, accessHash: 99, title: "B", linkedMonoforumId: self.monoforumId)
        self.fixture.seedPeers([group, community, monoforum, broadcast, StateSyncFixture.makeChannel(id: self.channelId, accessHash: 66, title: "S", isBroadcast: false)])
        let channelId = self.channelId
        self.fixture.transaction { transaction -> Void in
            transaction.updatePeerCachedData(peerIds: Set([channelId]), update: { _, _ in
                return CachedChannelData().withUpdatedBoostsToUnrestrict(1)
            })
        }
    }

    override func tearDown() {
        self.fixture.close()
        self.fixture = nil
        super.tearDown()
    }

    private func run<T>(_ signal: Signal<T, UpdateChatSettingError>) -> Outcome? {
        let result = Atomic<Outcome?>(value: nil)
        let done = DispatchSemaphore(value: 0)
        let disposable = signal.start(error: { _ in
            let _ = result.swap(.failed)
            done.signal()
        }, completed: {
            let _ = result.swap(.completed)
            done.signal()
        })
        if done.wait(timeout: .now() + 10.0) == .timedOut {
            XCTFail("the request did not finish")
        }
        disposable.dispose()
        return result.with { $0 }
    }

    // MARK: - The answer

    func testUpdatesPass() {
        var updates: [Api.Updates?] = []
        let outcome = self.run(chatSettingUpdates(.single(ChatSettingRequestTests.emptyUpdates)) |> beforeNext { updates.append($0) })
        XCTAssertEqual(outcome, .completed)
        XCTAssertEqual(updates.count, 1)
        XCTAssertTrue(updates.allSatisfy { $0 != nil })
    }

    func testAValueThatTheServerHasIsASuccessWithoutUpdates() {
        var updates: [Api.Updates?] = []
        let outcome = self.run(chatSettingUpdates(.fail(ChatSettingRequestTests.notModified)) |> beforeNext { updates.append($0) })
        XCTAssertEqual(outcome, .completed)
        XCTAssertEqual(updates.count, 1)
        XCTAssertTrue(updates.allSatisfy { $0 == nil })
    }

    func testAnyOtherErrorIsARefusal() {
        for error in ChatSettingRequestTests.refusals {
            XCTAssertEqual(self.run(chatSettingUpdates(.fail(error))), .failed, error.errorDescription)
        }
    }

    // MARK: - The default rights

    private let rights = TelegramChatBannedRights(flags: [.banSendGifs, .banPinMessages], untilDate: Int32.max)

    private func updateRights(_ peerId: PeerId, answer: Signal<Api.Updates, MTRpcError>) -> Outcome? {
        return self.run(updateDefaultBannedRights(postbox: self.fixture.postbox, peerId: peerId, rights: self.rights, send: { inputPeer, bannedRights in
            XCTAssertEqual(TelegramChatBannedRights(apiBannedRights: bannedRights), self.rights)
            switch inputPeer {
            case let .inputPeerChat(data):
                self.sent.append("chat \(data.chatId)")
            case let .inputPeerChannel(data):
                self.sent.append("channel \(data.channelId) \(data.accessHash)")
            default:
                self.sent.append("other")
            }
            return answer
        }, addUpdates: { _ in
            self.appliedUpdates += 1
        }))
    }

    private func storedRights(_ peerId: PeerId) -> TelegramChatBannedRights? {
        let peer = self.fixture.peer(peerId)
        return (peer as? TelegramGroup)?.defaultBannedRights ?? (peer as? TelegramChannel)?.defaultBannedRights ?? (peer as? TelegramCommunity)?.defaultBannedRights
    }

    func testTheRightsAreWrittenAfterASuccess() {
        XCTAssertEqual(self.updateRights(self.groupId, answer: .single(ChatSettingRequestTests.emptyUpdates)), .completed)
        XCTAssertEqual(self.updateRights(self.channelId, answer: .single(ChatSettingRequestTests.emptyUpdates)), .completed)
        XCTAssertEqual(self.updateRights(self.communityId, answer: .single(ChatSettingRequestTests.emptyUpdates)), .completed)
        XCTAssertEqual(self.sent, ["chat 500", "channel 600 66", "channel 700 77"])
        XCTAssertEqual(self.appliedUpdates, 3)
        XCTAssertEqual(self.storedRights(self.communityId), self.rights)
        XCTAssertEqual(self.storedRights(self.groupId), self.rights)
        XCTAssertEqual(self.storedRights(self.channelId), self.rights)
    }

    func testTheRightsThatTheServerHasAreWrittenToo() {
        XCTAssertEqual(self.updateRights(self.channelId, answer: .fail(ChatSettingRequestTests.notModified)), .completed)
        XCTAssertEqual(self.appliedUpdates, 0)
        XCTAssertEqual(self.storedRights(self.channelId), self.rights)
    }

    func testRefusedRightsFailAndAreNotWritten() {
        for error in ChatSettingRequestTests.refusals {
            XCTAssertEqual(self.updateRights(self.groupId, answer: .fail(error)), .failed, error.errorDescription)
        }
        XCTAssertEqual(self.sent.count, ChatSettingRequestTests.refusals.count, "each asked for once")
        XCTAssertEqual(self.appliedUpdates, 0)
        XCTAssertNil(self.storedRights(self.groupId))
    }

    func testNothingIsAskedForAChatThatIsNotKnown() {
        XCTAssertEqual(self.updateRights(self.unknownId, answer: .single(ChatSettingRequestTests.emptyUpdates)), .failed)
        XCTAssertEqual(self.updateBoosts(self.unknownId, 3, answer: .single(ChatSettingRequestTests.emptyUpdates)), .failed)
        // A basic group has no such setting.
        XCTAssertEqual(self.updateBoosts(self.groupId, 3, answer: .single(ChatSettingRequestTests.emptyUpdates)), .failed)
        XCTAssertEqual(self.sent, [])
    }

    // MARK: - What the account's copy of a setting says after "nothing changed"

    private func update(_ peerId: PeerId, answer: Signal<Api.Updates, MTRpcError>) -> Outcome? {
        return self.run(updateChatSetting(postbox: self.fixture.postbox, peerId: peerId, input: { _, peer in
            return peer.id
        }, send: { _ in
            return answer
        }, addUpdates: { _ in
            self.appliedUpdates += 1
        }, refetch: {
            self.refetches += 1
        }))
    }

    /// The copy is behind the server, and no updates come to say so.
    func testTheChatIsFetchedAgainWhenTheServerHasTheValue() {
        XCTAssertEqual(self.update(self.channelId, answer: .single(ChatSettingRequestTests.emptyUpdates)), .completed)
        XCTAssertEqual(self.update(self.channelId, answer: .fail(ChatSettingRequestTests.refusals[0])), .failed)
        XCTAssertEqual(self.refetches, 0)
        XCTAssertEqual(self.update(self.channelId, answer: .fail(ChatSettingRequestTests.notModified)), .completed)
        XCTAssertEqual(self.refetches, 1)
        XCTAssertEqual(self.appliedUpdates, 1)
    }

    // MARK: - The price

    private func updatePrice(_ peerId: PeerId, _ stars: Int64?, broadcast: Bool = false, answer: Signal<Api.Updates, MTRpcError>) -> Outcome? {
        return self.run(updatePaidMessagesPrice(postbox: self.fixture.postbox, peerId: peerId, stars: stars.map { StarsAmount(value: $0, nanos: 0) }, broadcastMessagesAllowed: broadcast, send: { flags, inputChannel, stars in
            if case let .inputChannel(data) = inputChannel {
                self.sent.append("channel \(data.channelId) \(data.accessHash) flags \(flags) stars \(stars)")
            }
            return answer
        }, addUpdates: { _ in
            self.appliedUpdates += 1
        }, refetch: {
            self.refetches += 1
        }))
    }

    func testAGroupsPrice() {
        XCTAssertEqual(self.updatePrice(self.channelId, 40, answer: .single(ChatSettingRequestTests.emptyUpdates)), .completed)
        XCTAssertEqual(self.updatePrice(self.channelId, nil, answer: .fail(ChatSettingRequestTests.notModified)), .completed)
        XCTAssertEqual(self.updatePrice(self.channelId, 50, answer: .fail(ChatSettingRequestTests.refusals[0])), .failed)
        XCTAssertEqual(self.sent, ["channel 600 66 flags 0 stars 40", "channel 600 66 flags 0 stars 0", "channel 600 66 flags 0 stars 50"])
        XCTAssertEqual(self.appliedUpdates, 1)
        XCTAssertEqual(self.refetches, 1)
        XCTAssertNil((self.fixture.peer(self.channelId) as? TelegramChannel)?.sendPaidMessageStars, "the updates bring it")
        // A basic group has none.
        XCTAssertEqual(self.updatePrice(self.groupId, 40, answer: .single(ChatSettingRequestTests.emptyUpdates)), .failed)
        XCTAssertEqual(self.sent.count, 3)
    }

    /// Post Suggestions' page shows what it asked for at once, whatever the answer: a channel's own copy is written before it.
    func testAChannelsSuggestionsAreWrittenBeforeTheAnswer() {
        func hasMonoforum() -> Bool? {
            guard case let .broadcast(info) = (self.fixture.peer(self.broadcastId) as? TelegramChannel)?.info else {
                return nil
            }
            return info.flags.contains(.hasMonoforum)
        }
        XCTAssertEqual(self.updatePrice(self.broadcastId, 30, broadcast: true, answer: .fail(ChatSettingRequestTests.refusals[0])), .failed)
        XCTAssertEqual(hasMonoforum(), true)
        XCTAssertEqual((self.fixture.peer(self.monoforumId) as? TelegramChannel)?.sendPaidMessageStars, StarsAmount(value: 30, nanos: 0))
        XCTAssertEqual(self.updatePrice(self.broadcastId, nil, broadcast: true, answer: .single(ChatSettingRequestTests.emptyUpdates)), .completed)
        XCTAssertEqual((self.fixture.peer(self.monoforumId) as? TelegramChannel)?.sendPaidMessageStars, StarsAmount(value: 0, nanos: 0))
        XCTAssertEqual(self.updatePrice(self.broadcastId, nil, answer: .single(ChatSettingRequestTests.emptyUpdates)), .completed)
        XCTAssertEqual(hasMonoforum(), false)
        XCTAssertEqual(self.sent, ["channel 900 99 flags 1 stars 30", "channel 900 99 flags 1 stars 0", "channel 900 99 flags 0 stars 0"])
    }

    // MARK: - The boosts

    private func updateBoosts(_ peerId: PeerId, _ boosts: Int32, answer: Signal<Api.Updates, MTRpcError>) -> Outcome? {
        return self.run(updateBoostsToUnlockRestrictions(postbox: self.fixture.postbox, peerId: peerId, boosts: boosts, send: { inputChannel in
            if case let .inputChannel(data) = inputChannel {
                self.sent.append("channel \(data.channelId) \(data.accessHash)")
            }
            return answer
        }, addUpdates: { _ in
            self.appliedUpdates += 1
        }))
    }

    private var storedBoosts: Int32? {
        let channelId = self.channelId
        return self.fixture.transaction { transaction -> Int32? in
            return (transaction.getPeerCachedData(peerId: channelId) as? CachedChannelData)?.boostsToUnrestrict
        } ?? nil
    }

    func testTheBoostsAreWrittenAfterASuccessOnly() {
        XCTAssertEqual(self.updateBoosts(self.channelId, 3, answer: .fail(ChatSettingRequestTests.refusals[0])), .failed)
        XCTAssertEqual(self.storedBoosts, 1)
        XCTAssertEqual(self.updateBoosts(self.channelId, 4, answer: .single(ChatSettingRequestTests.emptyUpdates)), .completed)
        XCTAssertEqual(self.storedBoosts, 4)
        XCTAssertEqual(self.appliedUpdates, 1)
        XCTAssertEqual(self.updateBoosts(self.channelId, 5, answer: .fail(ChatSettingRequestTests.notModified)), .completed)
        XCTAssertEqual(self.storedBoosts, 5)
        XCTAssertEqual(self.appliedUpdates, 1)
        XCTAssertEqual(self.sent, Array(repeating: "channel 600 66", count: 3))
    }

    // MARK: - Slow mode

    private func updateSlowMode(_ peerId: PeerId, _ timeout: Int32?, answer: Signal<Api.Updates, MTRpcError>) -> Outcome? {
        return self.run(updateChannelSlowMode(postbox: self.fixture.postbox, peerId: peerId, timeout: timeout, send: { inputChannel, seconds in
            if case let .inputChannel(data) = inputChannel {
                self.sent.append("channel \(data.channelId) \(data.accessHash) seconds \(seconds)")
            }
            return answer
        }, addUpdates: { _ in
            self.appliedUpdates += 1
        }))
    }

    private func storedSlowMode(_ peerId: PeerId) -> Int32? {
        return self.fixture.transaction { transaction -> Int32? in
            return (transaction.getPeerCachedData(peerId: peerId) as? CachedChannelData)?.slowModeTimeout
        } ?? nil
    }

    func testSlowModeIsWrittenAfterASuccessOnly() {
        XCTAssertEqual(self.updateSlowMode(self.channelId, 10, answer: .single(ChatSettingRequestTests.emptyUpdates)), .completed)
        XCTAssertEqual(self.storedSlowMode(self.channelId), 10)
        for error in ChatSettingRequestTests.refusals {
            XCTAssertEqual(self.updateSlowMode(self.channelId, 30, answer: .fail(error)), .failed, error.errorDescription)
        }
        XCTAssertEqual(self.storedSlowMode(self.channelId), 10)
        XCTAssertEqual(self.updateSlowMode(self.channelId, nil, answer: .single(ChatSettingRequestTests.emptyUpdates)), .completed)
        XCTAssertNil(self.storedSlowMode(self.channelId))
        XCTAssertEqual(self.sent, ["channel 600 66 seconds 10"] + Array(repeating: "channel 600 66 seconds 30", count: 3) + ["channel 600 66 seconds 0"])
        XCTAssertEqual(self.appliedUpdates, 2)
        // The other settings of the chat stay.
        XCTAssertEqual(self.storedBoosts, 1)
    }

    func testTheSlowModeThatTheServerHasIsWrittenToo() {
        XCTAssertEqual(self.updateSlowMode(self.channelId, 60, answer: .fail(ChatSettingRequestTests.notModified)), .completed)
        XCTAssertEqual(self.storedSlowMode(self.channelId), 60)
        XCTAssertEqual(self.appliedUpdates, 0)
    }

    /// A group that was a basic one a moment ago has no data yet.
    func testSlowModeIsWrittenForAChatWithoutData() {
        XCTAssertEqual(self.updateSlowMode(self.monoforumId, 60, answer: .single(ChatSettingRequestTests.emptyUpdates)), .completed)
        XCTAssertEqual(self.storedSlowMode(self.monoforumId), 60)
    }

    func testABasicGroupHasNoSlowMode() {
        XCTAssertEqual(self.updateSlowMode(self.groupId, 60, answer: .single(ChatSettingRequestTests.emptyUpdates)), .failed)
        XCTAssertEqual(self.updateSlowMode(self.unknownId, 60, answer: .single(ChatSettingRequestTests.emptyUpdates)), .failed)
        XCTAssertEqual(self.sent, [])
    }
}
