import Foundation
import ComponentFlow
import SwiftSignalKit
import AccountContext
import TelegramCore
import CoreListComponentHost
import NewsFeedSupport
import NewsFeedComponents

/// The For you feed's state, resolved messages and interest selection, and the rows they make.
final class NewsForYouFeedBinding {
    private let context: AccountContext
    let feed: ForYouFeedContext
    private(set) var state: ForYouFeedContext.State?
    private var messages: [EngineMessage.Id: EngineMessage] = [:]
    private var interests: EngineInterestCategories?
    /// For you's sponsored posts (`feed.getSponsoredMessages` with `for_you`), placed among the posts.
    private let ads: NewsFeedAdsModel
    /// The ads the last `items` showed, by row identity (`NewsAdIdentity`).
    var shownAds: [NewsAdIdentity: NewsFeedAd] {
        return self.ads.placedAds
    }
    /// The local selection while the 1 s autosave is pending or in flight.
    private var pendingSelection: [Int32]?
    private var saveTimer: SwiftSignalKit.Timer?
    private var stateDisposable: Disposable?
    private var interestsDisposable: Disposable?
    private let interestsRefreshDisposable = MetaDisposable()
    private let saveDisposable = MetaDisposable()
    private var reload = NewsReloadTracker()
    /// A pull to refresh in flight: the posts the feed held when it began, and whether its refresh was seen running.
    private var pullRefresh: (knownKeys: Set<AnyHashable>, sawRefreshing: Bool)?
    /// The refresh opening the feed started (`refreshOnOpen`), in flight: as `pullRefresh`.
    private var openRefresh: (knownKeys: Set<AnyHashable>, sawRefreshing: Bool)?
    /// The feed opened and its refresh has not been decided yet (the cached feed may not be read yet).
    private var wantsOpenRefresh = false
    private var isOpenRefreshScheduled = false
    /// When the feed's head was last refreshed (an open's, a pull's or a reload's refresh, or its first load), in
    /// wall-clock seconds: an open refreshes again only `NewsForYouOpenRefresh.interval` later. nil before any this launch.
    private var lastRefreshTime: Double?
    /// The posts an open's refresh put above the rows, until the user scrolls to them: the New posts pill counts them.
    private(set) var newPosts = NewsForYouNewPosts()
    /// Posts a pull brought: marked fresh when the drop lands (spec §1.5).
    private var heldBack = Set<AnyHashable>()
    /// While a pull runs and until its result is shown: the feed as it was when the pull began. The rows show it, so
    /// nothing the refresh changes (its posts, or the interests marker the merge moves) shows early.
    private var holdingSnapshot: [EngineForYouItem]?
    /// The last reveal: its posts and time, until `NewsFreshBlock.lifetime` later.
    private var freshReveal: (keys: Set<AnyHashable>, time: Double)?
    var onPullRefreshEnded: ((NewsRefreshOutcome) -> Void)?

    /// What the list starts with is known: the cached feed is read, with its messages (the observer takes no state
    /// before them). Its posts, or the skeleton when nothing is cached.
    var hasDecidedFirstContent: Bool {
        return self.state?.didLoadSnapshot ?? false
    }

    /// `insertsAbove`: an open's refresh landed. Its posts go in above what is on screen, which must stay put.
    var updated: ((_ insertsAbove: Bool) -> Void)?

    init(context: AccountContext) {
        self.context = context
        // Held until News is first shown (`releaseRequests()`): loading News sends nothing.
        self.feed = context.engine.feed.forYouFeedContext(requestsHeld: true)
        self.ads = NewsFeedAdsModel(engine: context.engine, feed: .forYou)
        let engine = context.engine
        let state = self.feed.state
        let ids = state
        |> map { state -> [EngineMessage.Id] in
            return newsForYouMessageIds(state.items)
        }
        self.stateDisposable = (combineLatest(state, newsFeedMessages(engine: engine, ids: ids))
        |> deliverOnMainQueue).start(next: { [weak self] state, loaded in
            guard let self else {
                return
            }
            // A new batch first arrives with the previous items' messages: wait for its own, so its posts and its
            // interests block appear together.
            guard newsForYouIsResolved(items: state.items, loadedIds: loaded.ids) else {
                return
            }
            let _ = self.reload.observe(isLoading: state.isRefreshing)
            self.state = state
            self.messages = loaded.messages
            if var pull = self.pullRefresh {
                if state.isRefreshing {
                    pull.sawRefreshing = true
                    self.pullRefresh = pull
                } else if pull.sawRefreshing {
                    // Past the resolve guard above: the new posts' messages are loaded, so they can be shown.
                    self.pullRefresh = nil
                    let fresh = newsForYouFreshPostKeys(knownKeys: pull.knownKeys, items: state.items)
                    self.heldBack = Set(fresh)
                    self.onPullRefreshEnded?(fresh.isEmpty ? .nothing : .posts(fresh.count))
                }
            }
            var insertsAbove = false
            if var open = self.openRefresh {
                if state.isRefreshing {
                    open.sawRefreshing = true
                    self.openRefresh = open
                } else if open.sawRefreshing {
                    // Past the resolve guard: the batch's messages are loaded, so its posts go in now.
                    self.openRefresh = nil
                    self.newPosts.add(newsForYouFreshPostKeys(knownKeys: open.knownKeys, items: state.items))
                    insertsAbove = true
                }
            }
            if self.wantsOpenRefresh {
                self.scheduleOpenRefresh()
            }
            self.updated?(insertsAbove)
        })
        // An ad arriving in a slot on screen goes in without moving what is above it (the pass that keeps what is on
        // screen, as an open's refresh's).
        self.ads.updated = { [weak self] in
            self?.updated?(true)
        }
        self.interestsDisposable = (engine.feed.interestCategories()
        |> deliverOnMainQueue).start(next: { [weak self] interests in
            guard let self else {
                return
            }
            self.interests = interests
            self.updated?(false)
        })
    }

    deinit {
        self.stateDisposable?.dispose()
        self.interestsDisposable?.dispose()
        self.interestsRefreshDisposable.dispose()
        self.saveDisposable.dispose()
        self.saveTimer?.invalidate()
    }

    /// News is shown for the first time: the feed's held requests go out, and the interests are fetched.
    func releaseRequests() {
        self.feed.releaseRequests()
        self.ads.releaseRequests()
        self.interestsRefreshDisposable.set(self.context.engine.feed.refreshInterestCategories().start())
    }

    private var selectedInterestIds: Set<Int32> {
        return Set(self.pendingSelection ?? self.interests?.selectedIds ?? [])
    }

    /// A sponsored post reported (or hidden by the report's answer): it leaves the feed for the screen's lifetime.
    func removeAd(opaqueId: Data) {
        guard self.ads.remove(opaqueId: opaqueId) else {
            return
        }
        self.updated?(false)
    }

    /// A sponsored post was seen (half on screen while For you is shown and read): it keeps its post from now on.
    func markAdShown(opaqueId: Data) {
        self.ads.markShown(opaqueId: opaqueId)
    }

    func toggleInterest(_ id: Int32) {
        var selection = self.selectedInterestIds
        if selection.contains(id) {
            selection.remove(id)
        } else {
            selection.insert(id)
        }
        let ordered = (self.interests?.categories.map(\.id) ?? []).filter { selection.contains($0) }
        self.pendingSelection = ordered
        self.updated?(false)

        self.saveTimer?.invalidate()
        let timer = SwiftSignalKit.Timer(timeout: 1.0, repeat: false, completion: { [weak self] in
            guard let self, let selection = self.pendingSelection else {
                return
            }
            self.saveTimer = nil
            self.saveDisposable.set((self.context.engine.feed.setInterestCategories(ids: selection)
            |> deliverOnMainQueue).start(completed: { [weak self] in
                guard let self else {
                    return
                }
                if self.pendingSelection == selection {
                    self.pendingSelection = nil
                    self.updated?(false)
                    // The server now recommends by the new selection; an empty feed has nothing to lose.
                    if let state = self.state, !state.items.contains(where: { if case .post = $0 { return true } else { return false } }) {
                        self.feed.refresh()
                    }
                }
            }))
        }, queue: Queue.mainQueue())
        self.saveTimer = timer
        timer.start()
    }

    /// Reload Feed: the list gives way to the skeleton until a new batch lands (or the request fails). The server never
    /// returns a batch twice, so the list is kept and the batch prepended, as a pull does.
    func reloadFeed() {
        guard let state = self.state, state.didLoadSnapshot else {
            return
        }
        // The reload shows the feed from its top: an open's refresh in flight becomes the reload's (the feed runs one at
        // a time), and nothing is above the screen for the pill.
        self.openRefresh = nil
        self.newPosts.removeAll()
        self.lastRefreshTime = CFAbsoluteTimeGetCurrent()
        let token = self.reload.begin(isLoading: state.isRefreshing)
        self.feed.refresh()
        // The reload shows the feed anew: its ads are asked for again, and none keeps a post.
        self.ads.clearShown()
        self.ads.refresh()
        self.updated?(false)
        // Offline the request waits for the connection instead of failing: give the rows back meanwhile (a late
        // batch still lands on top).
        Queue.mainQueue().after(NewsReloadTracker.timeout, { [weak self] in
            guard let self, self.reload.expire(token: token) else {
                return
            }
            self.updated?(false)
        })
    }

    /// The recommendation a post's message came with.
    func recommendation(for messageId: EngineMessage.Id) -> EngineFeedRecommendation? {
        guard let state = self.state else {
            return nil
        }
        for item in state.items {
            if case let .post(entry) = item, let recommendation = entry.recommendations?.first(where: { $0.messageId == messageId }) {
                return recommendation
            }
        }
        return nil
    }

    /// The feed's posts in order, with their channels, for the "Post hidden" flow.
    var feedbackPosts: [(post: AnyHashable, channel: EnginePeer.Id)] {
        guard let state = self.state else {
            return []
        }
        var result: [(post: AnyHashable, channel: EnginePeer.Id)] = []
        for item in state.items {
            if case let .post(entry) = item {
                result.append((newsPostIdentity(entry), entry.peerId))
            }
        }
        return result
    }

    /// The feed opened (News appeared, the app came back with News on screen, the tab was selected): on the first open
    /// after launch, or ten minutes after the feed's last refresh, a new batch is fetched and put above the rows, as
    /// `newsForYouOpenRefresh` decides. On a later turn: the feed lives on the main
    /// queue and pushes its state synchronously, which must not happen mid-layout or inside this binding's own state
    /// observer.
    func refreshOnOpen() {
        self.wantsOpenRefresh = true
        self.scheduleOpenRefresh()
    }

    private func scheduleOpenRefresh() {
        guard !self.isOpenRefreshScheduled else {
            return
        }
        self.isOpenRefreshScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else {
                return
            }
            self.isOpenRefreshScheduled = false
            self.startOpenRefreshIfWanted()
        }
    }

    private func startOpenRefreshIfWanted() {
        // No state yet: the first one asks again.
        guard self.wantsOpenRefresh, let state = self.state else {
            return
        }
        let hasPosts = state.items.contains(where: { item in
            if case .post = item {
                return true
            }
            return false
        })
        let isRefreshOwned = self.holdingSnapshot != nil || self.pullRefresh != nil || self.openRefresh != nil
        let now = CFAbsoluteTimeGetCurrent()
        switch newsForYouOpenRefresh(didLoadSnapshot: state.didLoadSnapshot, hasPosts: hasPosts, isRefreshing: state.isRefreshing, isRefreshOwned: isRefreshOwned, isReloading: self.reload.isActive, lastRefreshTime: self.lastRefreshTime, now: now) {
        case .wait:
            break
        case .skip:
            self.wantsOpenRefresh = false
        case .firstLoad:
            self.wantsOpenRefresh = false
            self.lastRefreshTime = now
        case .refresh:
            self.wantsOpenRefresh = false
            self.lastRefreshTime = now
            // Before the request: it pushes its running state at once.
            self.openRefresh = (newsForYouPostKeys(state.items), false)
            self.feed.refresh()
            self.ads.refresh()
        }
    }

    func beginPullRefresh() {
        guard let state = self.state else {
            self.onPullRefreshEnded?(.nothing)
            return
        }
        // An open's refresh in flight becomes the pull's (the feed runs one at a time). A pull begins at the top, where
        // an open's posts are on screen: nothing is left for the pill.
        self.openRefresh = nil
        self.newPosts.removeAll()
        self.lastRefreshTime = CFAbsoluteTimeGetCurrent()
        let knownKeys = newsForYouPostKeys(state.items)
        self.pullRefresh = (knownKeys, state.isRefreshing)
        self.holdingSnapshot = state.items
        self.feed.refresh()
        self.ads.refresh()
    }

    /// The rows on screen: the New posts pill's posts there and below are seen (`NewsForYouNewPosts`).
    func noteVisibleRows(identities: [AnyHashable], rows: [(index: Int, frame: CGRect)], viewport: CGRect) {
        self.newPosts.noteVisible(identities: identities, rows: rows, viewport: viewport)
    }

    /// The refresh's result may be shown: its posts become rows, marked fresh. A later reveal replaces these marks.
    func revealPullRefresh(now: Double) {
        self.holdingSnapshot = nil
        guard !self.heldBack.isEmpty else {
            return
        }
        self.freshReveal = (self.heldBack, now)
        self.heldBack = []
        Queue.mainQueue().after(NewsFreshBlock.lifetime, { [weak self] in
            guard let self, self.freshReveal?.time == now else {
                return
            }
            self.freshReveal = nil
            self.updated?(false)
        })
    }

    /// The rows, or none while the first load is under way (`isLoading`): the list's skeleton stands in then. Nothing
    /// at all, not even the skeleton, until the cached feed is read, so cached posts appear without an animation.
    func items(environment: NewsFeedItemEnvironment) -> (items: [CoreListComponentItem], isLoading: Bool, hasPosts: Bool) {
        let presentationData = environment.presentationData
        let theme = presentationData.theme
        guard let state = self.state, state.didLoadSnapshot else {
            return ([], false, false)
        }
        if self.reload.isActive {
            return ([], true, false)
        }
        let available = Set(self.messages.keys)
        var result: [CoreListComponentItem] = []
        // CoreList rejects a repeated identity with a precondition failure; never hand it one.
        var usedIdentities = Set<AnyHashable>()
        var hasPosts = false
        enum Row {
            case post(EngineFeedEntry)
            case interests
        }
        var rows: [Row] = []
        for item in newsForYouItemsShowingInterests(self.holdingSnapshot.map { newsForYouHeldItems(snapshot: $0, current: state.items) } ?? state.items) {
            switch item {
            case let .post(entry):
                if let resolved = newsResolvedEntries([entry], availableMessageIds: available).first, environment.feedback?.isShown(resolved) ?? true {
                    rows.append(.post(resolved))
                }
            case .interests:
                rows.append(.interests)
            }
        }
        let freshKeys = self.freshReveal?.keys ?? []
        let segments = newsFreshSegments(isFresh: rows.map { row in
            if case let .post(entry) = row {
                return freshKeys.contains(newsPostIdentity(entry)) && !(environment.feedback?.hasPanel(entry) ?? false)
            }
            return false
        }, revealTime: self.freshReveal?.time ?? 0.0)
        let showsInterests = !(self.interests?.categories.isEmpty ?? true)
        // The sponsored posts after their posts (`NewsFeedAdsModel`): a post row's identity is its post's.
        let postIdentities: [AnyHashable] = rows.compactMap { row in
            if case let .post(entry) = row {
                return newsPostIdentity(entry)
            }
            return nil
        }
        let adsAfterPost = self.ads.ads(posts: postIdentities, debugFixture: {
            #if DEBUG
            for row in rows {
                if case let .post(entry) = row, let source = entry.messageIds.lazy.compactMap({ self.messages[$0] }).first(where: { message in message.media.contains(where: { $0 is TelegramMediaImage }) }) {
                    return newsDebugAd(source: source)
                }
            }
            #endif
            return nil
        })
        for (index, row) in rows.enumerated() {
            switch row {
            case let .post(entry):
                var aboveInterests = false
                if index + 1 < rows.count, case .interests = rows[index + 1], showsInterests {
                    aboveInterests = true
                }
                // An ad after this post stands between it and the interests block, and draws that separator instead.
                let ad = adsAfterPost[newsPostIdentity(entry)]
                if let postItem = newsPostItem(entry: entry, messages: self.messages, environment: environment, fresh: segments[index], separatorFromEdge: aboveInterests && ad == nil), usedIdentities.insert(postItem.identity).inserted {
                    result.append(postItem)
                    hasPosts = true
                    if let ad, let adItem = newsAdItem(ad: ad, environment: environment, separatorFromEdge: aboveInterests), usedIdentities.insert(adItem.identity).inserted {
                        result.append(adItem)
                    }
                }
            case .interests:
                guard let interests = self.interests, !interests.categories.isEmpty, usedIdentities.insert(AnyHashable("interests")).inserted else {
                    continue
                }
                result.append(CoreListComponentItem(identity: AnyHashable("interests"), component: AnyComponent(NewsInterestsBlockComponent(
                    context: environment.context,
                    theme: theme,
                    title: presentationData.strings.News_Interests_Title,
                    categories: interests.categories,
                    selectedIds: self.selectedInterestIds,
                    toggle: { [weak self] id in
                        self?.toggleInterest(id)
                    }
                ))))
            }
        }
        // Without posts, `result` holds only the interests block, which stays above the status row.
        switch newsForYouListStatus(hasPosts: hasPosts, didLoadSnapshot: state.didLoadSnapshot, isLoadingMore: state.isLoadingMore, isExhausted: state.isExhausted, hasError: state.hasError) {
        case .awaitingSnapshot:
            return ([], false, false)
        case .placeholders:
            return ([], true, false)
        case .error:
            result.append(newsStatusItem(theme: theme, text: presentationData.strings.News_Error_Text, actionTitle: presentationData.strings.News_Error_Retry, action: { [weak self] in
                self?.feed.loadMore()
            }))
        case .empty:
            result.append(newsStatusItem(theme: theme, text: presentationData.strings.News_Empty_ForYou, actionTitle: presentationData.strings.News_Refresh, action: { [weak self] in
                self?.feed.refresh()
            }))
        case .loadingMore:
            result.append(contentsOf: newsPlaceholderItems(count: 1, theme: theme, rowLayout: environment.skeletonRowLayout, identityPrefix: "foryou-more"))
        case .loadMoreFailed:
            result.append(newsStatusItem(theme: theme, text: presentationData.strings.News_Error_Text, actionTitle: presentationData.strings.News_Error_Retry, action: { [weak self] in
                self?.feed.loadMore()
            }))
        case .none:
            break
        }
        return (result, false, hasPosts)
    }
}
