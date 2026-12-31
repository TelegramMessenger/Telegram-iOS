import XCTest
@testable import Postbox

final class TopChatMessageViewTests: XCTestCase {
    func testSharedMediaUpdatesOnlyTheChatsThatShowItAtTheTop() {
        let fixture = PostboxFixture(name: "TopChatMessageViewTests")
        defer { fixture.close() }
        let sharedId = MediaId(namespace: 0, id: 7001)
        let first = MessageHistoryTableFixture.messageId(peer: 701, id: 1)
        let second = MessageHistoryTableFixture.messageId(peer: 702, id: 1)
        let older = MessageHistoryTableFixture.messageId(peer: 703, id: 1)
        let latest = MessageHistoryTableFixture.messageId(peer: 703, id: 2)
        fixture.transaction { transaction in
            for id in [first, second, older] {
                transaction.updatePeerChatListInclusion(id.peerId, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: nil))
            }
            var messages = [first, second, older].map { id in
                MessageHistoryTableFixture.storeMessage(id: id, timestamp: 100, media: [FixtureMedia(id: sharedId, label: "old")])
            }
            messages.append(MessageHistoryTableFixture.storeMessage(id: latest, timestamp: 101, text: "latest"))
            let _ = transaction.addMessages(messages, location: .Random)
        }

        func label(_ message: Message?) -> String? {
            return (message?.media.first as? FixtureMedia)?.label
        }
        let chats = fixture.observe(.topChatMessage(peerIds: [first.peerId, second.peerId]), as: TopChatMessageView.self)
        let other = fixture.observe(.topChatMessage(peerIds: [latest.peerId]), as: TopChatMessageView.self)
        let initial = chats.waitForValues(count: 1).last
        XCTAssertEqual(label(initial?.messages[first.peerId]), "old")
        XCTAssertEqual(label(initial?.messages[second.peerId]), "old")
        XCTAssertEqual(other.waitForValues(count: 1).last?.messages[latest.peerId]?.id, latest)

        fixture.transaction { transaction in
            let _ = transaction.updateMedia(sharedId, update: FixtureMedia(id: sharedId, label: "new"))
        }
        XCTAssertEqual(fixture.transaction { label($0.getMessage(first)) }, "new")
        XCTAssertEqual(label(chats.values.last?.messages[first.peerId]), "new")
        XCTAssertEqual(label(chats.values.last?.messages[second.peerId]), "new")
        XCTAssertEqual(other.values.count, 1)
    }
}
