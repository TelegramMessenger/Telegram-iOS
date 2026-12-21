import Foundation
import NetworkPrimitives
import Postbox
import SwiftSignalKit
import TelegramApi
import XCTest
@testable import TelegramCore

/// A News feed's ads (`FeedSponsoredMessagesContext`, the design of 2026-11-30): held until News is shown, a cache under
/// 5 minutes old published at the release, one request at a time, a removed ad gone from the state and the cache.
final class FeedSponsoredMessagesContextTests: XCTestCase {
    private final class Harness {
        let now: Int32 = 1_000_000
        var cache: CachedFeedSponsoredMessages?
        var stored: [CachedFeedSponsoredMessages?] = []
        var requests = 0
        let answers = ValuePipe<FeedSponsoredMessagesAnswer?>()
        var states: [FeedSponsoredMessagesContext.State] = []
        private var disposable: Disposable?
        private(set) var context: FeedSponsoredMessagesContextImpl!

        init(cache: CachedFeedSponsoredMessages?, requestsHeld: Bool = true) {
            self.cache = cache
            let now = self.now
            self.context = FeedSponsoredMessagesContextImpl(
                queue: Queue.mainQueue(),
                requestsHeld: requestsHeld,
                now: { now },
                loadCache: { [unowned self] in .single(self.cache) },
                storeCache: { [unowned self] cache in self.stored.append(cache) },
                request: { [unowned self] in
                    self.requests += 1
                    return self.answers.signal() |> take(1)
                }
            )
            self.disposable = self.context.stateSignal.start(next: { [unowned self] state in
                self.states.append(state)
            })
        }

        deinit {
            self.disposable?.dispose()
        }
    }

    private func entry(_ id: UInt8) -> SponsoredMessageEntry {
        return SponsoredMessageEntry(opaqueId: Data([id]), messageType: .sponsored, title: "Sponsor \(id)", text: "Ad \(id)", textEntities: [], media: [], contentMedia: [], color: nil, backgroundEmojiId: nil, url: "https://telegram.org/ads", buttonText: "Open", sponsorInfo: nil, additionalInfo: nil, canReport: true, minDisplayDuration: nil, maxDisplayDuration: nil)
    }

    private func adIds(_ state: FeedSponsoredMessagesContext.State?) -> [Data] {
        return state?.messages.compactMap { message in message.attributes.compactMap { $0 as? AdMessageAttribute }.first?.opaqueId } ?? []
    }

    func testNothingIsPublishedOrRequestedWhileHeld() {
        let harness = Harness(cache: CachedFeedSponsoredMessages(timestamp: 1_000_000 - 10, firstAfterPosts: 3, postsBetween: 5, entries: [self.entry(1)]))
        harness.context.refresh()
        XCTAssertTrue(harness.states.isEmpty)
        XCTAssertEqual(harness.requests, 0)
    }

    func testReleasePublishesAFreshCacheThenRequests() {
        let harness = Harness(cache: CachedFeedSponsoredMessages(timestamp: 1_000_000 - 299, firstAfterPosts: 3, postsBetween: 5, entries: [self.entry(1)]))
        harness.context.releaseRequests()
        XCTAssertEqual(harness.states.count, 1)
        XCTAssertEqual(harness.states.first?.firstAfterPosts, 3)
        XCTAssertEqual(harness.states.first?.postsBetween, 5)
        XCTAssertEqual(self.adIds(harness.states.first), [Data([1])])
        XCTAssertEqual(harness.states.first?.generation, 1)
        XCTAssertEqual(harness.requests, 1)
    }

    func testAStaleCacheIsNotPublished() {
        let harness = Harness(cache: CachedFeedSponsoredMessages(timestamp: 1_000_000 - 301, firstAfterPosts: 3, postsBetween: 5, entries: [self.entry(1)]))
        harness.context.releaseRequests()
        XCTAssertTrue(harness.states.isEmpty)
        XCTAssertEqual(harness.requests, 1)
    }

    func testAnAnswerReplacesTheStateAndIsCached() {
        let harness = Harness(cache: nil)
        harness.context.releaseRequests()
        harness.answers.putNext(FeedSponsoredMessagesAnswer(firstAfterPosts: 3, postsBetween: 5, entries: [self.entry(1), self.entry(2)]))
        let state = harness.states.last
        XCTAssertEqual(state?.firstAfterPosts, 3)
        XCTAssertEqual(state?.postsBetween, 5)
        XCTAssertEqual(self.adIds(state), [Data([1]), Data([2])])
        XCTAssertEqual(state?.generation, 1)
        XCTAssertEqual(Set(state?.messages.map(\.id) ?? []).count, 2, "each ad has its own id")
        XCTAssertEqual(harness.stored.last??.timestamp, harness.now)
        XCTAssertEqual(harness.stored.last??.entries.map(\.opaqueId), [Data([1]), Data([2])])
    }

    func testAFailedRequestPublishesNoAds() {
        let harness = Harness(cache: CachedFeedSponsoredMessages(timestamp: 1_000_000 - 10, firstAfterPosts: 3, postsBetween: 5, entries: [self.entry(1)]))
        harness.context.releaseRequests()
        harness.answers.putNext(nil)
        let state = harness.states.last
        XCTAssertEqual(self.adIds(state), [])
        XCTAssertNil(state?.firstAfterPosts)
        XCTAssertNil(state?.postsBetween)
        XCTAssertEqual(state?.generation, 2)
        XCTAssertTrue(harness.stored.isEmpty, "the cache is left as it was")
    }

    func testRefreshWhileARequestIsInFlightDoesNothing() {
        let harness = Harness(cache: nil)
        harness.context.releaseRequests()
        harness.context.refresh()
        harness.context.refresh()
        XCTAssertEqual(harness.requests, 1)
        harness.answers.putNext(FeedSponsoredMessagesAnswer(firstAfterPosts: 3, postsBetween: 5, entries: []))
        harness.context.refresh()
        XCTAssertEqual(harness.requests, 2, "a refresh after the answer asks again")
    }

    func testRemoveDropsTheAdFromTheStateAndTheCache() {
        let harness = Harness(cache: nil)
        harness.context.releaseRequests()
        harness.answers.putNext(FeedSponsoredMessagesAnswer(firstAfterPosts: 3, postsBetween: 5, entries: [self.entry(1), self.entry(2)]))
        harness.context.remove(opaqueId: Data([1]))
        XCTAssertEqual(self.adIds(harness.states.last), [Data([2])])
        XCTAssertEqual(harness.stored.last??.entries.map(\.opaqueId), [Data([2])])
    }

    func testARemovedAdIsDroppedFromALaterAnswer() {
        let harness = Harness(cache: nil)
        harness.context.releaseRequests()
        harness.context.remove(opaqueId: Data([1]))
        harness.answers.putNext(FeedSponsoredMessagesAnswer(firstAfterPosts: 3, postsBetween: 5, entries: [self.entry(1), self.entry(2)]))
        XCTAssertEqual(self.adIds(harness.states.last), [Data([2])])
        XCTAssertEqual(harness.stored.last??.entries.map(\.opaqueId), [Data([2])])
    }

    #if TELEGRAM_NEWS_FEED_API
    func testTheRequestCarriesForYouOnlyForForYou() {
        var payloads: [Data] = []
        for feed in [EngineFeedSponsoredMessagesFeed.forYou, .added] {
            let _ = requestFeedSponsoredMessages(feed: feed, request: { rpc in
                payloads.append(rpc.1.makeData())
                return .never()
            }).start()
        }
        XCTAssertEqual(payloads.count, 2)
        XCTAssertEqual(payloads.first.map { Array($0.prefix(8)) }, [0xd4, 0x16, 0xaf, 0x87, 0x01, 0x00, 0x00, 0x00])
        XCTAssertEqual(payloads.last.map { Array($0.prefix(8)) }, [0xd4, 0x16, 0xaf, 0x87, 0x00, 0x00, 0x00, 0x00])
    }
    #endif
}
