import Foundation
import XCTest
@testable import Postbox

/// `removeAllMessagesWithAuthor` and `removeAllMessagesWithForwardAuthor` find a message whatever optional fields its
/// stored row has: each field before the author moves it.
final class RemoveMessagesByAuthorTests: XCTestCase {
    private let peerId = MessageHistoryTableFixture.peerId(900)
    private let author = MessageHistoryTableFixture.peerId(950)
    private let other = MessageHistoryTableFixture.peerId(951)

    /// One message for each set of optional fields, by turns from `author` and from `other`. The first two are an album.
    private func messages(forwardInfo: (PeerId) -> [StoreMessageForwardInfo?], authorId: (PeerId) -> PeerId) -> [StoreMessage] {
        var result: [StoreMessage] = []
        func add(from peer: PeerId, globallyUniqueId: Int64? = nil, groupingKey: Int64? = nil, threadId: Int64? = nil, globalTags: GlobalMessageTags = [], localTags: LocalMessageTags = [], forwardInfo: StoreMessageForwardInfo?) {
            let id = Int32(result.count + 1)
            result.append(StoreMessage(id: MessageId(peerId: self.peerId, namespace: PostboxFixture.messageNamespace, id: id), customStableId: nil, globallyUniqueId: globallyUniqueId, groupingKey: groupingKey, threadId: threadId, timestamp: 1000 + id, flags: [], tags: [], globalTags: globalTags, localTags: localTags, forwardInfo: forwardInfo, authorId: authorId(peer), text: "m\(id)", attributes: [], media: []))
        }
        for peer in [self.author, self.other] {
            let key = peer.toInt64()
            for info in forwardInfo(peer) {
                add(from: peer, groupingKey: key + Int64(result.count), forwardInfo: info)
                add(from: peer, groupingKey: key + Int64(result.count - 1), forwardInfo: info)
                add(from: peer, forwardInfo: info)
                add(from: peer, globallyUniqueId: key + Int64(result.count), forwardInfo: info)
                add(from: peer, globalTags: GlobalMessageTags(rawValue: 1), forwardInfo: info)
                add(from: peer, localTags: LocalMessageTags(rawValue: 1), forwardInfo: info)
                add(from: peer, threadId: 7, forwardInfo: info)
                add(from: peer, globallyUniqueId: key + Int64(result.count), threadId: 7, globalTags: GlobalMessageTags(rawValue: 1), localTags: LocalMessageTags(rawValue: 1), forwardInfo: info)
            }
        }
        return result
    }

    /// Stores `messages`, runs `remove` and returns the ids that are left.
    private func left(of messages: [StoreMessage], after remove: @escaping (Transaction) -> Void) -> [Int32] {
        let fixture = PostboxFixture(name: "RemoveMessagesByAuthorTests")
        defer { fixture.close() }
        let ids = messages.compactMap { message -> MessageId? in
            guard case let .Id(id) = message.id else { return nil }
            return id
        }
        fixture.transaction { transaction -> Void in
            let _ = transaction.addMessages(messages, location: .Random)
        }
        XCTAssertEqual(fixture.transaction { transaction in ids.filter { transaction.messageExists(id: $0) }.count }, messages.count)
        fixture.transaction(remove)
        return fixture.transaction { transaction in ids.filter { transaction.messageExists(id: $0) }.map { $0.id } } ?? []
    }

    func testFindsTheAuthorBehindEveryOptionalField() {
        let source = MessageHistoryTableFixture.peerId(960)
        let forwards: [StoreMessageForwardInfo?] = [
            nil,
            StoreMessageForwardInfo(authorId: source, sourceId: nil, sourceMessageId: nil, date: 1, authorSignature: nil, psaType: nil, flags: []),
            StoreMessageForwardInfo(authorId: nil, sourceId: nil, sourceMessageId: nil, date: 1, authorSignature: "a signature", psaType: nil, flags: []),
            StoreMessageForwardInfo(authorId: source, sourceId: source, sourceMessageId: MessageId(peerId: source, namespace: 0, id: 5), date: 1, authorSignature: "ü", psaType: "covid", flags: [.isImported])
        ]
        let messages = self.messages(forwardInfo: { _ in forwards }, authorId: { $0 })
        let peerId = self.peerId, author = self.author

        let left = self.left(of: messages) { transaction in
            transaction.removeAllMessagesWithAuthor(peerId, authorId: author, namespace: PostboxFixture.messageNamespace, forEachMedia: nil)
        }
        XCTAssertEqual(left, Array(Int32(messages.count / 2 + 1) ... Int32(messages.count)))
    }

    func testFindsTheForwardAuthorBehindEveryOptionalField() {
        let messages = self.messages(forwardInfo: { [StoreMessageForwardInfo(authorId: $0, sourceId: nil, sourceMessageId: nil, date: 1, authorSignature: nil, psaType: nil, flags: [])] }, authorId: { _ in self.other })
        let peerId = self.peerId, author = self.author

        let left = self.left(of: messages) { transaction in
            transaction.removeAllMessagesWithForwardAuthor(peerId, forwardAuthorId: author, namespace: PostboxFixture.messageNamespace, forEachMedia: nil)
        }
        XCTAssertEqual(left, Array(Int32(messages.count / 2 + 1) ... Int32(messages.count)))
    }
}
