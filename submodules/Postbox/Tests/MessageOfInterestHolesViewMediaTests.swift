import Foundation
import XCTest
@testable import Postbox

final class FixtureEmbeddedMedia: Media {
    static let register: Void = {
        declareEncodable(FixtureEmbeddedMedia.self, f: { FixtureEmbeddedMedia(decoder: $0) })
    }()

    let label: String

    init(label: String) {
        self.label = label
    }

    init(decoder: PostboxDecoder) {
        self.label = decoder.decodeStringForKey("l", orElse: "")
    }

    func encode(_ encoder: PostboxEncoder) {
        encoder.encodeString(self.label, forKey: "l")
    }

    var id: MediaId? { return nil }
    var peerIds: [PeerId] { return [] }
    var indexableText: String? { return nil }
    func isLikelyToBeUpdated() -> Bool { return false }
    func preventsAutomaticMessageSendingFailure() -> Bool { return false }
    func isEqual(to other: Media) -> Bool {
        guard let other = other as? FixtureEmbeddedMedia else { return false }
        return other.label == self.label
    }
    func isSemanticallyEqual(to other: Media) -> Bool { return self.isEqual(to: other) }
}

final class MessageOfInterestHolesViewMediaTests: XCTestCase {
    private var fixture: PostboxFixture!

    private let peer = MessageHistoryTableFixture.peerId(410)
    private let namespace = PostboxFixture.messageNamespace

    override func setUp() {
        super.setUp()
        let _ = FixtureEmbeddedMedia.register
        self.fixture = PostboxFixture(name: "MessageOfInterestHolesViewMediaTests")
    }

    override func tearDown() {
        self.fixture.close()
        self.fixture = nil
        super.tearDown()
    }

    private func messageId(_ id: Int32) -> MessageId {
        return MessageId(peerId: self.peer, namespace: self.namespace, id: id)
    }

    private enum Content {
        case none
        case embedded(Int)
        case referenced(Int)
        case both
        case shared
    }

    private let sharedMediaId = MediaId(namespace: 1, id: 9_999_999)

    private func media(for id: Int32, content: Content, version: Int = 0) -> [Media] {
        switch content {
        case .none:
            return []
        case let .embedded(count):
            return (0 ..< count).map { FixtureEmbeddedMedia(label: "e\(id).\($0).\(version)") }
        case let .referenced(count):
            return (0 ..< count).map { FixtureMedia(id: MediaId(namespace: 1, id: Int64(id) * 100 + Int64($0)), label: "r\(id).\($0).\(version)") }
        case .both:
            return [FixtureEmbeddedMedia(label: "e\(id).\(version)"), FixtureMedia(id: MediaId(namespace: 1, id: Int64(id) * 100 + 50), label: "r\(id).\(version)")]
        case .shared:
            return [FixtureMedia(id: self.sharedMediaId, label: "s.\(version)")]
        }
    }

    private func message(_ id: Int32, content: Content, version: Int = 0) -> StoreMessage {
        return MessageHistoryTableFixture.storeMessage(id: self.messageId(id), timestamp: 1000 + id, text: "m\(id)", media: self.media(for: id, content: content, version: version), flags: [.Incoming])
    }

    private func observe(count: Int = 20) -> PostboxFixture.Recorder<MessageOfInterestHolesView> {
        let recorder = self.fixture.observe(.messageOfInterestHole(location: .peer(peerId: self.peer, threadId: nil), namespace: self.namespace, count: count), as: MessageOfInterestHolesView.self)
        recorder.waitForValues(count: 1)
        return recorder
    }

    private func current(_ recorder: PostboxFixture.Recorder<MessageOfInterestHolesView>) -> [String] {
        return self.labels(recorder.values.last?.closestLaterMedia ?? [])
    }

    private func seed(_ messages: [StoreMessage], readUpTo maxReadId: Int32, unread: Int32) {
        self.fixture.transaction { transaction in
            transaction.updatePeersInternal([FixturePeer(id: self.peer, title: "Chat")], update: { _, updated in updated })
            let _ = transaction.addMessages(messages, location: .Random)
            transaction.closeHistoryRange(peerId: self.peer, threadId: nil, namespace: self.namespace, space: .everywhere, range: 1 ... (Int32.max - 1))
            transaction.resetIncomingReadStates([self.peer: [self.namespace: .idBased(maxIncomingReadId: maxReadId, maxOutgoingReadId: maxReadId, maxKnownId: 1000, count: unread, markedUnread: false)]])
        }
    }

    private func labels(_ media: [HolesViewMedia]) -> [String] {
        return media.map { item in
            if let embedded = item.media as? FixtureEmbeddedMedia {
                return "\(item.index.id.id):\(embedded.label)"
            } else if let referenced = item.media as? FixtureMedia {
                return "\(item.index.id.id):\(referenced.label)"
            } else {
                return "\(item.index.id.id):?"
            }
        }
    }

    private func expectedLabels(maxReadId: Int32) -> [String] {
        let (stored, unreadCount): ([Message], Int32) = self.fixture.transaction { transaction -> ([Message], Int32) in
            return ((1 ... 60).compactMap { transaction.getMessage(self.messageId($0)) }, transaction.getCombinedPeerReadState(self.peer)?.count ?? 0)
        } ?? ([], 0)
        if unreadCount == 0 {
            return []
        }
        let sorted = stored.sorted(by: { $0.index < $1.index })
        var start = -1
        for (position, message) in sorted.enumerated() where message.id.id <= maxReadId {
            start = position
        }
        var result: [String] = []
        for message in sorted[max(0, start)...] {
            for media in message.media {
                if let embedded = media as? FixtureEmbeddedMedia {
                    result.append("\(message.id.id):\(embedded.label)")
                } else if let referenced = media as? FixtureMedia {
                    result.append("\(message.id.id):\(referenced.label)")
                }
            }
            if result.count >= 3 {
                break
            }
        }
        return result
    }

    func testMediaAfterTheUnreadAnchorIsReportedInOrderUpToThree() {
        self.seed([
            self.message(1, content: .embedded(1)),
            self.message(2, content: .none),
            self.message(3, content: .none),
            self.message(4, content: .referenced(1)),
            self.message(5, content: .none),
            self.message(6, content: .embedded(2)),
            self.message(7, content: .referenced(1))
        ], readUpTo: 3, unread: 4)
        let recorder = self.observe()
        XCTAssertEqual(self.current(recorder), ["4:r4.0.0", "6:e6.0.0", "6:e6.1.0"])
    }

    func testMediaInTheReadAnchorMessageItselfCounts() {
        self.seed([
            self.message(1, content: .none),
            self.message(2, content: .both),
            self.message(3, content: .none)
        ], readUpTo: 2, unread: 1)
        let recorder = self.observe()
        XCTAssertEqual(self.current(recorder), ["2:e2.0", "2:r2.0"])
    }

    func testAChatWithoutUnreadMessagesReportsNoMedia() {
        self.seed([
            self.message(1, content: .embedded(1)),
            self.message(2, content: .referenced(1))
        ], readUpTo: 2, unread: 0)
        let recorder = self.observe()
        XCTAssertEqual(recorder.values.last?.closestLaterMedia.count, 0)
    }

    func testMediaRemovedByAnEditIsNoLongerReported() {
        self.seed([
            self.message(1, content: .none),
            self.message(2, content: .embedded(1)),
            self.message(3, content: .referenced(1))
        ], readUpTo: 1, unread: 2)
        let recorder = self.observe()
        XCTAssertEqual(self.current(recorder), ["2:e2.0.0", "3:r3.0.0"])
        self.fixture.transaction { transaction in
            transaction.updateMessage(self.messageId(2), update: { _ in
                return .update(self.message(2, content: .none))
            })
        }
        XCTAssertEqual(self.current(recorder), ["3:r3.0.0"])
        self.fixture.transaction { transaction in
            transaction.updateMessage(self.messageId(3), update: { _ in
                return .update(self.message(3, content: .embedded(1), version: 1))
            })
        }
        XCTAssertEqual(self.current(recorder), ["3:e3.0.1"])
    }

    func testAnUpdateOfMediaSharedByReportedMessagesIsReported() {
        self.seed([
            self.message(1, content: .none),
            self.message(2, content: .shared),
            self.message(3, content: .shared)
        ], readUpTo: 1, unread: 2)
        let recorder = self.observe()
        XCTAssertEqual(self.current(recorder), ["2:s.0", "3:s.0"])
        self.fixture.transaction { transaction in
            let _ = transaction.updateMedia(self.sharedMediaId, update: FixtureMedia(id: self.sharedMediaId, label: "s.updated"))
        }
        XCTAssertEqual(self.current(recorder), ["2:s.updated", "3:s.updated"])
        XCTAssertEqual(self.current(recorder), self.expectedLabels(maxReadId: 1))
    }

    func testARenamedChatIsReportedWithItsNewPeer() {
        self.seed([
            self.message(1, content: .none),
            self.message(2, content: .embedded(1))
        ], readUpTo: 1, unread: 1)
        let recorder = self.observe()
        XCTAssertEqual((recorder.values.last?.closestLaterMedia.first?.peer as? FixturePeer)?.title, "Chat")
        self.fixture.transaction { transaction in
            transaction.updatePeersInternal([FixturePeer(id: self.peer, title: "Renamed")], update: { _, updated in updated })
        }
        XCTAssertEqual((recorder.values.last?.closestLaterMedia.first?.peer as? FixturePeer)?.title, "Renamed")
    }

    func testRawEntriesThatCanCarryMediaAreRecognisedWithoutRendering() {
        let fixture = MessageHistoryTableFixture(name: "MightCarryMedia")
        defer {
            fixture.close()
        }
        let contents: [(Int32, Content, Bool)] = [(1, .none, false), (2, .embedded(1), true), (3, .referenced(1), true), (4, .both, true), (5, .embedded(3), true)]
        let _ = fixture.addMessages(contents.map { self.message($0.0, content: $0.1) })
        fixture.transaction { table, _ in
            for (id, _, expected) in contents {
                guard let index = table.messageHistoryIndexTable.getIndex(self.messageId(id)), let intermediate = table.getMessage(index) else {
                    XCTFail("message \(id) is not stored")
                    continue
                }
                XCTAssertEqual(MutableMessageOfInterestHolesView.mightCarryMedia(.IntermediateMessageEntry(intermediate, nil, nil)), expected, "message \(id)")
            }
        }
        let _ = fixture.updateMessage(self.messageId(5), message: self.message(5, content: .none))
        fixture.transaction { table, _ in
            guard let index = table.messageHistoryIndexTable.getIndex(self.messageId(5)), let intermediate = table.getMessage(index) else {
                XCTFail("message 5 is not stored")
                return
            }
            XCTAssertFalse(MutableMessageOfInterestHolesView.mightCarryMedia(.IntermediateMessageEntry(intermediate, nil, nil)))
        }
    }

    func testRandomEditsMatchFullyRenderedMessages() {
        self.runRandomEdits(seed: 0x9E3779B97F4A7C15)
    }

    func testRandomEditsMatchFullyRenderedMessagesSeed2() {
        self.runRandomEdits(seed: 2)
    }

    func testRandomEditsMatchFullyRenderedMessagesSeed3() {
        self.runRandomEdits(seed: 0xDEADBEEF)
    }

    func testRandomEditsMatchFullyRenderedMessagesSeed4() {
        self.runRandomEdits(seed: 424242)
    }

    func testRandomEditsMatchFullyRenderedMessagesSeed5() {
        self.runRandomEdits(seed: 7)
    }

    private func runRandomEdits(seed initialSeed: UInt64) {
        var seed: UInt64 = initialSeed
        func next(_ bound: Int) -> Int {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Int((seed >> 33) % UInt64(bound))
        }
        let contents: [Content] = [.none, .none, .embedded(1), .embedded(2), .referenced(1), .referenced(2), .both, .shared]
        var present: [Int32: Int] = [:]
        var initial: [StoreMessage] = []
        for id in Int32(1) ... 10 where next(3) != 0 || id == 5 {
            let content = next(contents.count)
            present[id] = content
            initial.append(self.message(id, content: contents[content]))
        }
        var maxReadId: Int32 = 5
        self.seed(initial, readUpTo: maxReadId, unread: 3)
        let recorder = self.observe()
        XCTAssertEqual(self.current(recorder), self.expectedLabels(maxReadId: maxReadId), "after seeding")

        for step in 0 ..< 300 {
            let operation = next(6)
            var description = ""
            self.fixture.transaction { transaction in
                switch operation {
                case 0:
                    let id = Int32(1 + next(10))
                    if present[id] == nil {
                        let content = next(contents.count)
                        present[id] = content
                        let _ = transaction.addMessages([self.message(id, content: contents[content], version: step)], location: .Random)
                        description = "add \(id)"
                    }
                case 1:
                    let candidates = present.keys.filter { $0 != maxReadId }.sorted()
                    if !candidates.isEmpty {
                        let id = candidates[next(candidates.count)]
                        present[id] = nil
                        transaction.deleteMessages([self.messageId(id)], forEachMedia: nil)
                        description = "delete \(id)"
                    }
                case 2, 3:
                    let candidates = present.keys.sorted()
                    if !candidates.isEmpty {
                        let id = candidates[next(candidates.count)]
                        let content = next(contents.count)
                        present[id] = content
                        transaction.updateMessage(self.messageId(id), update: { _ in
                            return .update(self.message(id, content: contents[content], version: step))
                        })
                        description = "edit \(id)"
                    }
                case 4:
                    let _ = transaction.updateMedia(self.sharedMediaId, update: FixtureMedia(id: self.sharedMediaId, label: "s.u\(step)"))
                    description = "update shared media"
                default:
                    let candidates = present.keys.sorted()
                    if !candidates.isEmpty {
                        maxReadId = candidates[next(candidates.count)]
                        let unread = Int32(present.keys.filter { $0 > maxReadId }.count)
                        transaction.resetIncomingReadStates([self.peer: [self.namespace: .idBased(maxIncomingReadId: maxReadId, maxOutgoingReadId: maxReadId, maxKnownId: 1000, count: max(1, unread), markedUnread: false)]])
                        description = "read up to \(maxReadId)"
                    }
                }
            }
            XCTAssertEqual(self.current(recorder), self.expectedLabels(maxReadId: maxReadId), "step \(step): \(description)")
            XCTAssertNil(recorder.values.last?.closestHole, "step \(step): \(description)")
        }
    }
}
