import Foundation
import XCTest
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

/// A paid story is unwrapped when it arrives: its full media, or a blurred preview with the price beside it.
final class PaidStoryParsingTests: XCTestCase {
    private var postbox: Postbox!
    private var directory: URL!

    override func setUpWithError() throws {
        initializeAccountManagement()
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("paid-story-tests-" + UUID().uuidString)
        let encryption = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: false, key: try XCTUnwrap(.init(data: Data(count: 32))), salt: try XCTUnwrap(.init(data: Data(count: 16))))
        let opened = try value(openPostbox(basePath: directory.path, seedConfiguration: telegramPostboxSeedConfiguration, encryptionParameters: encryption, timestampForAbsoluteTimeBasedOperations: Int32(Date().timeIntervalSince1970), isMainProcess: true, isTemporary: false, isReadOnly: false, useCopy: false, useCaches: true, removeDatabaseOnError: false)
            |> filter { result in
                if case .upgrading = result { return false }
                return true
            })
        guard case let .postbox(postbox) = opened else {
            throw NSError(domain: "PaidStoryParsingTests", code: 1)
        }
        self.postbox = postbox
    }

    override func tearDownWithError() throws {
        if let postbox = postbox {
            let _ = try value(postbox.transaction { _ in })
            let _ = try value(postbox.mediaBox.storageBox.all())
            let _ = try value(postbox.mediaBox.cacheStorageBox.all())
            postbox.mediaBox.dataQueue.sync {}
        }
        postbox = nil
        Postbox.sharedQueue.sync {}
        if let directory = directory {
            try? FileManager.default.removeItem(at: directory)
        }
    }

    private func value<T>(_ signal: Signal<T, NoError>, file: StaticString = #filePath, line: UInt = #line) throws -> T {
        let completed = expectation(description: "signal completed")
        let result = Atomic<T?>(value: nil)
        let disposable = (signal |> take(1)).start(next: { value in
            let _ = result.swap(value)
        }, completed: { completed.fulfill() })
        defer { disposable.dispose() }
        wait(for: [completed], timeout: 15)
        return try XCTUnwrap(result.with { $0 }, file: file, line: line)
    }

    private func parse(_ story: Api.StoryItem, over existing: Stories.Item? = nil) throws -> Stories.Item {
        let stored = try XCTUnwrap(self.value(self.postbox.transaction { transaction in
            return Stories.StoredItem(apiStoryItem: story, existingItem: existing, peerId: PaidStoryFixtures.author, transaction: transaction)
        }))
        guard case let .item(item) = stored else {
            throw NSError(domain: "PaidStoryParsingTests", code: 2)
        }
        return item
    }

    private func fileIds(_ media: [Media]) -> [Int64] {
        return media.compactMap { ($0 as? TelegramMediaFile)?.fileId.id }
    }

    func testAFreeStoryIsAsBefore() throws {
        let item = try self.parse(PaidStoryApi.story(media: PaidStoryApi.video(id: 5, alternativeIds: [6])))
        XCTAssertNil(item.paid)
        XCTAssertEqual((item.media as? TelegramMediaFile)?.fileId.id, 5)
        XCTAssertEqual(self.fileIds(item.alternativeMediaList), [6])
        XCTAssertEqual(item.myPaidReactionCount, 0)
    }

    func testFullPaidMediaBecomesTheStorysMedia() throws {
        let item = try self.parse(PaidStoryApi.story(media: PaidStoryApi.paid(PaidStoryApi.full(PaidStoryApi.video(id: 5)))))
        XCTAssertEqual(item.paid, Stories.Item.Paid(amount: 50, state: .unlocked))
        XCTAssertEqual((item.media as? TelegramMediaFile)?.fileId.id, 5)
    }

    func testAlternativesComeFromTheInnerDocument() throws {
        let item = try self.parse(PaidStoryApi.story(media: PaidStoryApi.paid(PaidStoryApi.full(PaidStoryApi.video(id: 5, alternativeIds: [6])))))
        XCTAssertEqual(self.fileIds(item.alternativeMediaList), [6])
    }

    func testAPreviewBecomesABlurredImage() throws {
        let item = try self.parse(PaidStoryApi.story(media: PaidStoryApi.paid(PaidStoryApi.preview)))
        XCTAssertEqual(item.paid, Stories.Item.Paid(amount: 50, state: .locked(dimensions: PixelDimensions(width: 720, height: 1280), videoDuration: 12)))
        let image = try XCTUnwrap(item.media as? TelegramMediaImage)
        XCTAssertEqual(image.imageId, lockedStoryMediaId(peerId: PaidStoryFixtures.author, storyId: 1))
        XCTAssertTrue(image.representations.isEmpty)
        XCTAssertEqual(image.immediateThumbnailData, Data([1, 40, 22, 9]))
        XCTAssertTrue(item.alternativeMediaList.isEmpty)
    }

    func testTheLockedIdDiffersByAuthorAndStory() {
        let ids = [
            lockedStoryMediaId(peerId: PaidStoryFixtures.peer(1), storyId: 1),
            lockedStoryMediaId(peerId: PaidStoryFixtures.peer(2), storyId: 1),
            lockedStoryMediaId(peerId: PaidStoryFixtures.peer(1), storyId: 2)
        ]
        XCTAssertEqual(Set(ids).count, 3)
        XCTAssertEqual(Set(ids.map(\.namespace)), [Namespaces.Media.LockedStoryPreview])
        XCTAssertEqual(ids[0], lockedStoryMediaId(peerId: PaidStoryFixtures.peer(1), storyId: 1))
    }

    func testAMinPreviewDoesNotLockAnUnlockedStory() throws {
        let unlocked = try self.parse(PaidStoryApi.story(media: PaidStoryApi.paid(PaidStoryApi.full(PaidStoryApi.video(id: 5, alternativeIds: [6])))))
        let item = try self.parse(PaidStoryApi.story(media: PaidStoryApi.paid(PaidStoryApi.preview), isMin: true), over: unlocked)
        XCTAssertEqual(item.paid, unlocked.paid)
        XCTAssertEqual((item.media as? TelegramMediaFile)?.fileId.id, 5)
        XCTAssertEqual(self.fileIds(item.alternativeMediaList), [6])
    }

    func testAMinItemOverALockedStoryIsParsedAsItComes() throws {
        let locked = try self.parse(PaidStoryApi.story(media: PaidStoryApi.paid(PaidStoryApi.preview)))
        let item = try self.parse(PaidStoryApi.story(media: PaidStoryApi.paid(PaidStoryApi.full(PaidStoryApi.photo(id: 7)), stars: 60), isMin: true), over: locked)
        XCTAssertEqual(item.paid, Stories.Item.Paid(amount: 60, state: .unlocked))
        XCTAssertEqual((item.media as? TelegramMediaImage)?.imageId.id, 7)
    }

    func testAMinItemKeepsMyPaidReactionCount() throws {
        let existing = PaidStoryFixtures.item(myPaidReactionCount: 5)
        XCTAssertEqual(try self.parse(PaidStoryApi.story(media: PaidStoryApi.photo(id: 7), isMin: true), over: existing).myPaidReactionCount, 5)
        XCTAssertEqual(try self.parse(PaidStoryApi.story(media: PaidStoryApi.photo(id: 7)), over: existing).myPaidReactionCount, 0)
        XCTAssertEqual(try self.parse(PaidStoryApi.story(media: PaidStoryApi.photo(id: 7), sentPaidReactionCount: 9), over: existing).myPaidReactionCount, 9)
    }

    func testTheNameOfMyStarsIsParsed() throws {
        func privacy(_ value: Api.PaidReactionPrivacy?, isMin: Bool = false, over existing: Stories.Item? = nil) throws -> TelegramPaidReactionPrivacy? {
            return try self.parse(PaidStoryApi.story(media: PaidStoryApi.photo(id: 7), isMin: isMin, sentPaidReactionCount: isMin ? nil : 9, sentPaidReactionPrivacy: value), over: existing).myPaidReactionPrivacy
        }
        let channelId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(30))
        XCTAssertEqual(try privacy(.paidReactionPrivacyDefault), .default)
        XCTAssertEqual(try privacy(.paidReactionPrivacyAnonymous), .anonymous)
        XCTAssertEqual(try privacy(.paidReactionPrivacyPeer(.init(peer: .inputPeerChannel(.init(channelId: 30, accessHash: 1))))), .peer(channelId))
        XCTAssertNil(try privacy(nil))
        // A min item has no fields of this account; the stored copy's stay.
        let existing = PaidStoryFixtures.item(myPaidReactionCount: 5, myPaidReactionPrivacy: .anonymous)
        XCTAssertEqual(try privacy(nil, isMin: true, over: existing), .anonymous)
        XCTAssertNil(try privacy(nil, over: existing))
    }

    // The test server sent a bought story as a preview again five minutes after the purchase, in full items.
    func testAPreviewNeverTakesTheMediaAway() throws {
        let unlocked = try self.parse(PaidStoryApi.story(media: PaidStoryApi.paid(PaidStoryApi.full(PaidStoryApi.video(id: 5, alternativeIds: [6])))))
        let item = try self.parse(PaidStoryApi.story(media: PaidStoryApi.paid(PaidStoryApi.preview)), over: unlocked)
        XCTAssertEqual(item.paid, unlocked.paid)
        XCTAssertEqual((item.media as? TelegramMediaFile)?.fileId.id, 5)
        XCTAssertEqual(self.fileIds(item.alternativeMediaList), [6])
    }

    // Most lists parse a story without the copy that is stored.
    func testAPreviewIsReadAgainstTheStoredCopy() throws {
        let unlocked = try self.parse(PaidStoryApi.story(media: PaidStoryApi.paid(PaidStoryApi.full(PaidStoryApi.photo(id: 7)))))
        let entry = try XCTUnwrap(CodableEntry(Stories.StoredItem.item(unlocked)))
        let _ = try self.value(self.postbox.transaction { transaction in
            transaction.setStory(id: StoryId(peerId: PaidStoryFixtures.author, id: 1), value: entry)
        })
        let item = try self.parse(PaidStoryApi.story(media: PaidStoryApi.paid(PaidStoryApi.preview)))
        XCTAssertEqual(item.paid, unlocked.paid)
        XCTAssertEqual((item.media as? TelegramMediaImage)?.imageId.id, 7)
        
        let other = try self.parse(PaidStoryApi.story(id: 2, media: PaidStoryApi.paid(PaidStoryApi.preview)))
        XCTAssertEqual(other.paid?.isLocked, true)
        XCTAssertEqual((other.media as? TelegramMediaImage)?.imageId, lockedStoryMediaId(peerId: PaidStoryFixtures.author, storyId: 2))
    }

    func testSentReactionPaidIsIgnored() throws {
        XCTAssertNil(try self.parse(PaidStoryApi.story(media: PaidStoryApi.photo(id: 7), sentReaction: .reactionPaid)).myReaction)
        XCTAssertEqual(try self.parse(PaidStoryApi.story(media: PaidStoryApi.photo(id: 7), sentReaction: .reactionEmoji(.init(emoticon: "❤")))).myReaction, .builtin("❤"))
    }

    func testTopReactorsAreParsed() throws {
        let views: Api.StoryViews = .storyViews(.init(flags: (1 << 5) | (1 << 6), viewsCount: 3, forwardsCount: nil, reactions: nil, reactionsCount: nil, topReactors: [
            .messageReactor(.init(flags: (1 << 0) | (1 << 2), peerId: nil, count: 90)),
            .messageReactor(.init(flags: (1 << 0) | (1 << 1) | (1 << 3), peerId: .peerUser(.init(userId: 9)), count: 40))
        ], paidUnlocksCount: 4, recentViewers: nil))
        let item = try self.parse(PaidStoryApi.story(media: PaidStoryApi.photo(id: 7), views: views))
        XCTAssertEqual(item.views?.topReactors, [
            ReactionsMessageAttribute.TopPeer(peerId: nil, count: 90, isTop: true, isMy: false, isAnonymous: true),
            ReactionsMessageAttribute.TopPeer(peerId: PaidStoryFixtures.peer(9), count: 40, isTop: true, isMy: true, isAnonymous: false)
        ])
        XCTAssertEqual(item.views?.paidUnlocksCount, 4)
    }

    func testNoUnlockCountReadsAsNone() throws {
        let views: Api.StoryViews = .storyViews(.init(flags: 0, viewsCount: 3, forwardsCount: nil, reactions: nil, reactionsCount: nil, topReactors: nil, paidUnlocksCount: nil, recentViewers: nil))
        XCTAssertEqual(try self.parse(PaidStoryApi.story(media: PaidStoryApi.photo(id: 7), views: views)).views?.paidUnlocksCount, 0)
    }
}
