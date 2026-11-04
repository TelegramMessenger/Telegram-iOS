import XCTest
import TelegramCore
@testable import ChatSendStarsScreen

private func userId(_ id: Int64) -> EnginePeer.Id {
    return EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(id))
}

private func user(_ id: Int64) -> EnginePeer {
    return .user(TelegramUser(
        id: userId(id),
        accessHash: nil,
        firstName: "U\(id)",
        lastName: nil,
        username: nil,
        phone: nil,
        photo: [],
        botInfo: nil,
        restrictionInfo: nil,
        flags: UserInfoFlags(),
        emojiStatus: nil,
        usernames: [],
        storiesHidden: nil,
        nameColor: nil,
        backgroundEmojiId: nil,
        profileColor: nil,
        profileBackgroundEmojiId: nil,
        subscriberCount: nil,
        verificationIconFileId: nil
    ))
}

private func reactor(_ id: Int64?, count: Int32, isMy: Bool = false, isAnonymous: Bool = false) -> ReactionsMessageAttribute.TopPeer {
    return ReactionsMessageAttribute.TopPeer(peerId: id.flatMap(userId), count: count, isTop: true, isMy: isMy, isAnonymous: isAnonymous)
}

private func lookup(_ known: [Int64]) -> (EnginePeer.Id) -> EnginePeer? {
    let peers = Dictionary(uniqueKeysWithValues: known.map { (userId($0), user($0)) })
    return { peers[$0] }
}

/// The rows the sheet draws before the amount is changed: the senders it can show, with the account's own entry merged
/// in, as `ChatSendStarsScreenComponent` does, and cut to three. (The view draws its own row from the amount sent and the
/// privacy setting, so it also has one where the peer the account reacted as is unknown and `chatSendStarsMyTopPeer` is
/// nil; no case here has that.)
private func rows(_ topPeers: [ReactionsMessageAttribute.TopPeer], known: [Int64]) -> [ChatSendStarsShownTopPeer] {
    let peer = lookup(known)
    return chatSendStarsLeaderboard(
        chatSendStarsShownTopPeers(topPeers, peer: peer),
        my: chatSendStarsMyTopPeer(topPeers, peer: peer),
        isMy: \.isMy,
        count: \.count,
        limit: 3
    )
}

final class ChatSendStarsTopPeersTests: XCTestCase {
    func testThreeKnownSendersAreShownMostStarsFirst() {
        let result = rows([reactor(1, count: 5173), reactor(2, count: 10000), reactor(3, count: 900)], known: [1, 2, 3])
        XCTAssertEqual(result.map(\.peer?.id), [userId(2), userId(1), userId(3)])
        XCTAssertEqual(result.map(\.count), [10000, 5173, 900])
    }

    func testMoreThanThreeSendersAreCutToTheTopThree() {
        let result = rows([reactor(4, count: 100), reactor(1, count: 10000), reactor(3, count: 5173), reactor(2, count: 6000)], known: [1, 2, 3, 4])
        XCTAssertEqual(result.map(\.peer?.id), [userId(1), userId(2), userId(3)])
    }

    func testAnonymousSendersAreShownWithoutAPeer() {
        // The server sends an anonymous sender without a peer id; one with an id needs no stored peer either.
        let result = rows([reactor(1, count: 10000), reactor(2, count: 6000, isAnonymous: true), reactor(nil, count: 5500)], known: [1])
        XCTAssertEqual(result.map(\.peer?.id), [userId(1), nil, nil])
        XCTAssertEqual(result.map(\.count), [10000, 6000, 5500])
    }

    func testOwnEntryInTheTopThreeIsShown() {
        let result = rows([reactor(1, count: 10000), reactor(9, count: 7000, isMy: true), reactor(2, count: 5173)], known: [1, 2, 9])
        XCTAssertEqual(result.map(\.peer?.id), [userId(1), userId(9), userId(2)])
        XCTAssertEqual(result.map(\.isMy), [false, true, false])
    }

    func testHiddenOwnEntryInTheTopThreeKeepsItsRow() {
        // "Show me in Top Senders" off: the account's own entry is anonymous. Its peer id, when there is one, need not be
        // stored; the row was dropped while the sender after it had already been cut, leaving two.
        let topPeers = [reactor(1, count: 10000), reactor(2, count: 2406), reactor(77, count: 500, isMy: true, isAnonymous: true)]
        let my = chatSendStarsMyTopPeer(topPeers, peer: lookup([1, 2]))
        XCTAssertEqual(my, ChatSendStarsShownTopPeer(peer: nil, isMy: true, count: 500))
        let result = rows(topPeers, known: [1, 2])
        XCTAssertEqual(result.map(\.peer?.id), [userId(1), userId(2), nil])
        XCTAssertEqual(result.map(\.isMy), [false, false, true])
    }

    func testOwnEntryBelowTheTopThreeLeavesTheTopThree() {
        let result = rows([reactor(1, count: 10000), reactor(2, count: 6000), reactor(3, count: 5173), reactor(9, count: 50, isMy: true)], known: [1, 2, 3, 9])
        XCTAssertEqual(result.map(\.peer?.id), [userId(1), userId(2), userId(3)])
    }

    func testOwnEntryRaisedAboveTheThirdTakesItsPlace() {
        // The view merges the account's own entry with the amount being sent, and only then cuts to three.
        let topPeers = [reactor(1, count: 10000), reactor(2, count: 6000), reactor(3, count: 5173), reactor(9, count: 50, isMy: true)]
        let peer = lookup([1, 2, 3, 9])
        let raised = ChatSendStarsShownTopPeer(peer: user(9), isMy: true, count: 50 + 5500)
        let result = chatSendStarsLeaderboard(chatSendStarsShownTopPeers(topPeers, peer: peer), my: raised, isMy: \.isMy, count: \.count, limit: 3)
        XCTAssertEqual(result.map(\.peer?.id), [userId(1), userId(2), userId(9)])
        XCTAssertEqual(result.map(\.count), [10000, 6000, 5550])
    }

    func testNoOwnEntryLeavesTheOthers() {
        let topPeers = [reactor(1, count: 10000), reactor(2, count: 6000), reactor(3, count: 5173)]
        XCTAssertNil(chatSendStarsMyTopPeer(topPeers, peer: lookup([1, 2, 3])))
        XCTAssertEqual(rows(topPeers, known: [1, 2, 3]).count, 3)
    }

    func testMissingPeersAreTheNamedSendersNotStored() {
        // A sender to name whose peer is not stored is what the sheet refetches the reactions for; anonymous ones,
        // the account's own included, need none.
        let topPeers = [reactor(1, count: 10000), reactor(2, count: 6000), reactor(3, count: 5173, isAnonymous: true), reactor(nil, count: 100), reactor(9, count: 50, isMy: true)]
        XCTAssertEqual(chatSendStarsMissingTopPeerIds(topPeers, peer: lookup([1])), [userId(2), userId(9)])
        XCTAssertEqual(chatSendStarsMissingTopPeerIds(topPeers, peer: lookup([1, 2, 9])), [])
    }

    func testSenderStillMissingAfterTheRefetchGivesItsSlotToTheNext() {
        let result = rows([reactor(1, count: 10000), reactor(2, count: 6000), reactor(3, count: 5173), reactor(4, count: 100)], known: [1, 3, 4])
        XCTAssertEqual(result.map(\.peer?.id), [userId(1), userId(3), userId(4)])
    }

    func testEqualCountsKeepTheServersOrder() {
        let result = rows([reactor(1, count: 10000), reactor(2, count: 10000), reactor(3, count: 10000), reactor(4, count: 10000)], known: [1, 2, 3, 4])
        XCTAssertEqual(result.map(\.peer?.id), [userId(1), userId(2), userId(3)])
    }
}
