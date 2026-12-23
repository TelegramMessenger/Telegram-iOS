import Foundation
import SwiftSignalKit
import TelegramCore
import NewsFeedSupport

/// One feed's sponsored posts on this screen (layer 236, the design of 2026-11-30), shared by For you's and Added's
/// bindings: the feed's ads context's latest answer, the ads the user has seen (`markShown`), which keep their posts
/// through newer answers, and the ads reported or hidden, which never come back.
final class NewsFeedAdsModel {
    private let context: FeedSponsoredMessagesContext
    private var slots = NewsAdSlots(firstAfterPosts: nil, postsBetween: nil)
    private var answer: [NewsFeedAd] = []
    /// Every ad an answer brought, by opaque id: a shown ad stays placed after a newer answer drops it.
    private var known: [Data: NewsFeedAd] = [:]
    private var removedAdIds = Set<Data>()
    /// The ads seen on this screen, and the posts they follow.
    private var shown: [Data: NewsShownAdAnchor] = [:]
    /// The last pass's placements and posts, for `markShown`.
    private var lastPlacements: [NewsAdPlacement] = []
    private var lastPosts: [AnyHashable] = []
    /// The ads the last pass placed, by row identity.
    private(set) var placedAds: [NewsAdIdentity: NewsFeedAd] = [:]
    private var stateDisposable: Disposable?
    /// A new answer (or the first): the rows need a pass.
    var updated: (() -> Void)?

    init(engine: TelegramEngine, feed: EngineFeedSponsoredMessagesFeed) {
        // Held until News is first shown (`releaseRequests()`), as the feeds are.
        self.context = engine.feed.sponsoredMessagesContext(feed: feed, requestsHeld: true)
        self.stateDisposable = (self.context.state
        |> deliverOnMainQueue).start(next: { [weak self] state in
            guard let self else {
                return
            }
            self.slots = NewsAdSlots(firstAfterPosts: state.firstAfterPosts, postsBetween: state.postsBetween)
            self.answer = state.messages.map { NewsFeedAd(message: $0, isDebugFixture: false) }
            for ad in self.answer {
                if let opaqueId = ad.attribute?.opaqueId {
                    self.known[opaqueId] = ad
                }
            }
            self.updated?()
        })
    }

    deinit {
        self.stateDisposable?.dispose()
    }

    func releaseRequests() {
        self.context.releaseRequests()
    }

    /// The feed refreshed (or reloaded): its ads are asked for again.
    func refresh() {
        self.context.refresh()
    }

    /// The rows were replaced (Reload Feed, Added's jump): no seen ad keeps a post that is gone.
    func clearShown() {
        self.shown.removeAll()
    }

    /// Reported or hidden: gone for the screen's lifetime, and from the feed's cache. False when it already was.
    func remove(opaqueId: Data) -> Bool {
        guard self.removedAdIds.insert(opaqueId).inserted else {
            return false
        }
        self.shown[opaqueId] = nil
        if opaqueId != NewsFeedAd.debugFixtureOpaqueId {
            self.context.remove(opaqueId: opaqueId)
        }
        return true
    }

    /// The ad was half on screen while its list was shown and read: it keeps its post from now on.
    func markShown(opaqueId: Data) {
        guard self.shown[opaqueId] == nil, let placement = self.lastPlacements.first(where: { $0.ad == opaqueId }), placement.afterPost < self.lastPosts.count else {
            return
        }
        self.shown[opaqueId] = NewsShownAdAnchor(post: self.lastPosts[placement.afterPost], postAbove: placement.afterPost > 0 ? self.lastPosts[placement.afterPost - 1] : nil)
    }

    /// The ad after each post for one pass of a list's rows (`posts`: the post rows' identities, in order).
    /// `debugFixture`: with `TG_NEWS_DEBUG_ADS=1` and no ad from the server, the fixture's ad, after the second post.
    func ads(posts: [AnyHashable], debugFixture: () -> NewsFeedAd?) -> [AnyHashable: NewsFeedAd] {
        var answer = self.answer.filter { ad in
            return ad.attribute.map { !self.removedAdIds.contains($0.opaqueId) } ?? false
        }
        var slots = self.slots
        #if DEBUG
        if newsDebugAds, answer.isEmpty, !self.removedAdIds.contains(NewsFeedAd.debugFixtureOpaqueId), let ad = debugFixture() {
            answer = [ad]
            slots = newsDebugAdSlots
            self.known[NewsFeedAd.debugFixtureOpaqueId] = ad
        }
        #endif
        let shown = self.shown.filter { !self.removedAdIds.contains($0.key) && self.known[$0.key] != nil }
        let placements = newsAdPlacements(posts: posts, answer: answer.compactMap { $0.attribute?.opaqueId }, slots: slots, shown: shown)
        self.lastPlacements = placements
        self.lastPosts = posts
        // The posts above the shown ads as they are now, so an ad whose post leaves moves to the post now above it.
        for (opaqueId, anchor) in newsShownAdAnchors(placements: placements, posts: posts, shown: Set(shown.keys)) {
            self.shown[opaqueId] = anchor
        }
        var result: [AnyHashable: NewsFeedAd] = [:]
        var placedAds: [NewsAdIdentity: NewsFeedAd] = [:]
        for placement in placements {
            guard let ad = self.known[placement.ad] else {
                continue
            }
            result[posts[placement.afterPost]] = ad
            placedAds[NewsAdIdentity(opaqueId: placement.ad)] = ad
        }
        self.placedAds = placedAds
        return result
    }
}
