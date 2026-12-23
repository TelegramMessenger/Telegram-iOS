import Foundation
import XCTest
@testable import Postbox

final class MessageHistoryTableUnembedMediaTests: XCTestCase {
    private var fixture: MessageHistoryTableFixture!
    private let sharedId = MediaId(namespace: 1, id: 777)

    override func setUp() {
        super.setUp()
        let _ = FixtureEmbeddedMedia.register
        self.fixture = MessageHistoryTableFixture(name: "MessageHistoryTableUnembedMediaTests")
    }

    override func tearDown() {
        self.fixture.close()
        self.fixture = nil
        super.tearDown()
    }

    private func messageId(_ id: Int32) -> MessageId {
        return MessageHistoryTableFixture.messageId(peer: 500, id: id)
    }

    private func store(_ id: Int32, media: [Media]) -> StoreMessage {
        return MessageHistoryTableFixture.storeMessage(id: self.messageId(id), timestamp: 1000 + id, text: "m\(id)", media: media)
    }

    private func labels(_ id: Int32) -> [String] {
        return self.fixture.transaction { table, _ -> [String] in
            guard let index = table.messageHistoryIndexTable.getIndex(self.messageId(id)), let message = table.getMessage(index) else {
                XCTFail("message \(id) is not stored")
                return []
            }
            return table.renderMessageMedia(referencedMedia: message.referencedMedia, embeddedMediaData: message.embeddedMediaData).map { media in
                if let embedded = media as? FixtureEmbeddedMedia {
                    return embedded.label
                } else if let referenced = media as? FixtureMedia {
                    return referenced.label
                } else {
                    return "?"
                }
            }
        }
    }

    private func shared() -> FixtureMedia {
        return FixtureMedia(id: self.sharedId, label: "shared")
    }

    func testSharingTheLastOfSeveralEmbeddedMediaKeepsTheOthers() {
        let _ = self.fixture.addMessages([self.store(1, media: [FixtureEmbeddedMedia(label: "first"), FixtureEmbeddedMedia(label: "second"), self.shared()])])
        XCTAssertEqual(self.labels(1), ["first", "second", "shared"])
        let _ = self.fixture.addMessages([self.store(2, media: [self.shared()])])
        XCTAssertEqual(self.labels(1), ["first", "second", "shared"])
        XCTAssertEqual(self.labels(2), ["shared"])
        XCTAssertEqual(self.fixture.referenceCount(self.sharedId), 2)
    }

    func testSharingTheFirstOfSeveralEmbeddedMediaKeepsTheOthers() {
        let _ = self.fixture.addMessages([self.store(1, media: [self.shared(), FixtureEmbeddedMedia(label: "after")])])
        XCTAssertEqual(self.labels(1), ["shared", "after"])
        let _ = self.fixture.addMessages([self.store(2, media: [self.shared()])])
        XCTAssertEqual(self.labels(1), ["after", "shared"])
        XCTAssertEqual(self.labels(2), ["shared"])
        XCTAssertEqual(self.fixture.referenceCount(self.sharedId), 2)
    }

    func testSharingAMiddleMediaKeepsTheOnesAroundIt() {
        let other = FixtureMedia(id: MediaId(namespace: 1, id: 778), label: "other")
        let _ = self.fixture.addMessages([self.store(1, media: [FixtureEmbeddedMedia(label: "before"), self.shared(), other])])
        let _ = self.fixture.addMessages([self.store(2, media: [self.shared()])])
        XCTAssertEqual(self.labels(1), ["before", "other", "shared"])
        XCTAssertEqual(self.fixture.referenceCount(self.sharedId), 2)
        if case .MessageReference? = self.fixture.mediaEntry(other.id!) {
        } else {
            XCTFail("the other media must stay embedded in its message")
        }
    }

    func testSharingTheOnlyEmbeddedMediaLeavesNoEmbeddedMedia() {
        let _ = self.fixture.addMessages([self.store(1, media: [self.shared()])])
        let _ = self.fixture.addMessages([self.store(2, media: [self.shared()])])
        XCTAssertEqual(self.labels(1), ["shared"])
        XCTAssertEqual(self.labels(2), ["shared"])
        XCTAssertEqual(self.fixture.referenceCount(self.sharedId), 2)
    }
}
