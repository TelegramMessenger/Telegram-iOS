import Foundation
import XCTest
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

/// The stories a list of Star transactions names, against a scripted server.
final class TransactionStoriesTests: StateSyncTestCase {
    private let method = "stories.getStoriesByID"
    private let userId: Int64 = 200

    private var queue: Queue!
    private var context: TransactionStoriesContext!

    override func tearDown() {
        self.context = nil
        self.queue = nil
        super.tearDown()
    }

    private func launch() -> PeerId {
        let user = self.seedUserChat(self.userId)
        self.launchIdle()
        let queue = Queue(name: "TransactionStoriesTests")
        self.queue = queue
        self.context = TransactionStoriesContext(queue: queue, accountPeerId: StateSyncFixture.accountPeerId, postbox: self.fixture.postbox, network: self.network)
        return user
    }

    private func load(_ peerId: PeerId, _ ids: [Int32]) {
        let context = self.context!
        self.queue.sync {
            context.load(Set(ids.map { StoryId(peerId: peerId, id: $0) }))
        }
    }

    private func answer(_ stories: [Api.StoryItem]) -> ScriptedAnswer {
        return .result(Api.stories.Stories.stories(.init(flags: 0, count: Int32(stories.count), stories: stories, pinnedToTop: nil, chats: [], users: [])))
    }

    private func story(_ id: Int32) -> Api.StoryItem {
        return PaidStoryApi.story(id: id, media: PaidStoryApi.photo(id: Int64(id) + 100))
    }

    private var requests: [ScriptedRequest] {
        return self.server.requests.filter { $0.name == self.method }
    }

    private var stories: [StoryId: TransactionStoriesContext.Story] {
        return self.fixture.wait(self.context.stories |> take(1)) ?? [:]
    }

    /// The photo of an available story, nil for one that is unavailable or still loading.
    private func photoId(_ peerId: PeerId, _ id: Int32) -> Int64? {
        guard case let .available(item)? = self.stories[StoryId(peerId: peerId, id: id)], case let .image(image) = item.media else {
            return nil
        }
        return image.imageId.id
    }

    private func isUnavailable(_ peerId: PeerId, _ id: Int32) -> Bool {
        return self.stories[StoryId(peerId: peerId, id: id)] == .unavailable
    }

    func testAStoredStoryNeedsNoRequest() {
        let user = self.launch()
        let image = TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.CloudImage, id: 5), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        self.fixture.transaction { transaction in
            transaction.setStory(id: StoryId(peerId: user, id: 1), value: CodableEntry(Stories.StoredItem.item(PaidStoryFixtures.item(id: 1, media: image)))!)
        }
        self.load(user, [1])
        self.fixture.eventually { self.photoId(user, 1) == 5 }
        XCTAssertEqual(self.requests.count, 0)
    }

    func testStoriesOfOneAuthorGoInOneRequest() throws {
        let user = self.launch()
        self.server.on(self.method, self.answer([self.story(1), self.story(2), self.story(3)]))
        self.load(user, [3, 1, 2])
        self.fixture.eventually { self.stories.count == 3 }
        XCTAssertEqual([1, 2, 3].map { self.photoId(user, $0) }, [101, 102, 103])
        XCTAssertEqual(self.requests.count, 1)
        let inputPeer = try XCTUnwrap(self.fixture.transaction { $0.getPeer(user).flatMap(apiInputPeer) } ?? nil)
        XCTAssertEqual(self.requests.first?.payload, Api.functions.stories.getStoriesByID(peer: inputPeer, id: [1, 2, 3]).1.makeData())
        // Stored: the next list needs no request.
        let stored = self.fixture.transaction { $0.getStory(id: StoryId(peerId: user, id: 2))?.get(Stories.StoredItem.self) } ?? nil
        guard case let .item(item)? = stored else {
            return XCTFail("the story was not stored")
        }
        XCTAssertEqual((item.media as? TelegramMediaImage)?.imageId.id, 102)
    }

    func testAStoryTheServerLeavesOutIsUnavailable() {
        let user = self.launch()
        self.server.on(self.method, self.answer([self.story(1), .storyItemDeleted(.init(id: 2))]))
        self.load(user, [1, 2, 3])
        self.fixture.eventually { self.stories.count == 3 }
        XCTAssertEqual(self.photoId(user, 1), 101)
        XCTAssertTrue(self.isUnavailable(user, 2))
        XCTAssertTrue(self.isUnavailable(user, 3))
    }

    func testAnIdIsAskedForOnce() {
        let user = self.launch()
        self.server.on(self.method, self.answer([self.story(1)]))
        self.load(user, [1, 2])
        self.load(user, [1, 2])
        self.fixture.eventually { self.stories.count == 2 }
        self.load(user, [1, 2])
        self.fixture.transaction { _ in }
        self.server.flush()
        XCTAssertEqual(self.requests.count, 1)

        self.server.on(self.method, self.answer([self.story(4)]))
        self.load(user, [1, 2, 4])
        self.fixture.eventually { self.photoId(user, 4) == 104 }
        XCTAssertEqual(self.requests.count, 2)
        XCTAssertEqual(self.photoId(user, 1), 101)
    }

    func testATransientErrorIsAskedAgain() {
        let user = self.launch()
        self.server.on(self.method, .error(code: 500, text: "INTERNAL_SERVER_ERROR"))
        self.server.on(self.method, .hold)
        self.load(user, [1])
        self.fixture.eventually { self.requests.count == 2 }
        XCTAssertTrue(self.stories.isEmpty, "a failed request says nothing about the story")
        self.server.release(self.method, with: self.answer([self.story(1)]))
        self.fixture.eventually { self.photoId(user, 1) == 101 }
    }

    func testADefiniteErrorIsUnavailable() {
        let user = self.launch()
        self.server.on(self.method, .error(code: 400, text: "PEER_ID_INVALID"))
        self.load(user, [1])
        self.fixture.eventually { self.isUnavailable(user, 1) }
        XCTAssertEqual(self.requests.count, 1)
    }

    /// The next request's answer is handled after this one's, so its story marks the point where this one was too.
    private func loadAnother(_ peerId: PeerId, _ id: Int32) {
        self.server.on(self.method, self.answer([self.story(id)]))
        self.load(peerId, [id])
        self.fixture.eventually { self.photoId(peerId, id) == Int64(id) + 100 }
    }

    func testAnAnswerThatCannotBeReadSaysNothing() {
        let user = self.launch()
        self.server.on(self.method, .error(code: 500, text: "TL_PARSING_ERROR"))
        self.load(user, [1, 2])
        self.fixture.eventually { self.requests.count == 1 }
        self.loadAnother(user, 3)
        XCTAssertEqual(Array(self.stories.keys), [StoryId(peerId: user, id: 3)])
        XCTAssertEqual(self.requests.count, 2, "the same answer would come again")
    }

    func testAStoryWithoutReadableMediaIsNotCalledUnavailable() {
        let user = self.launch()
        self.server.on(self.method, self.answer([self.story(1), PaidStoryApi.story(id: 2, media: .messageMediaEmpty)]))
        self.load(user, [1, 2, 3])
        self.fixture.eventually { self.isUnavailable(user, 3) }
        XCTAssertEqual(self.photoId(user, 1), 101)
        XCTAssertNil(self.stories[StoryId(peerId: user, id: 2)], "the server gave it")
    }

    func testAStoryOfAnUnknownPeerIsNotCalledUnavailable() {
        let user = self.launch()
        let unknown = StateSyncFixture.userPeerId(202)
        self.load(unknown, [1])
        self.loadAnother(user, 3)
        XCTAssertNil(self.stories[StoryId(peerId: unknown, id: 1)])
        XCTAssertEqual(self.requests.count, 1)
    }

    func testStoriesOfTwoAuthorsAreAskedForApart() {
        let user = self.launch()
        let other = self.seedUserChat(201)
        self.server.on(self.method, .hold)
        self.server.on(self.method, .hold)
        self.context.stories.start().dispose()
        self.queue.sync {
            self.context.load([StoryId(peerId: user, id: 1), StoryId(peerId: other, id: 1)])
        }
        self.fixture.eventually { self.requests.count == 2 }
        XCTAssertTrue(self.stories.isEmpty)
    }
}
