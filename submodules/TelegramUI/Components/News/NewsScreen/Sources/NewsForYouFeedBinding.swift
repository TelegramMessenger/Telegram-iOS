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
    /// For you's translation (layer 237): what posts show, its requests and the prompts at the top.
    let translation: NewsForYouTranslation
    /// The pinch hint's row among the posts (`NewsPinchHint`).
    let pinchHint: NewsPinchHint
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
    /// The settings sheet's saves, apart from the chips': each reports to its close, so none is cut short by a later
    /// save (a chip tapped right after the close, or the sheet closed again).
    private let sheetSaveDisposables = DisposableSet()
    private var reload = NewsReloadTracker()
    /// A load-more asked for while a dislike or a refresh held it: shown as loading, sent at the hold's end
    /// (`loadMoreHoldMayHaveEnded`).
    private var heldLoadMore = NewsHeldLoadMore()
    /// Bumped with every state the rows take: a translation scan with the window unchanged since the last one is skipped.
    private var stateVersion = 0
    private var lastTranslationScan: (stateVersion: Int, translationVersion: Int, window: Range<Int>)?
    /// A pull to refresh in flight: the posts the feed held when it began, and whether its refresh was seen running.
    private var pullRefresh: (knownKeys: Set<AnyHashable>, sawRefreshing: Bool)?
    /// The New posts pill offers a fresh feed (`newsForYouOpening`'s `.offerFresh`, or a replacement that kept the feed),
    /// until a pull, Reload Feed or a replacement: a later open that keeps the feed leaves it up.
    private(set) var offersFreshFeed = false
    /// When For you last stopped being shown, wall-clock seconds since 1970: the stored feed's, then this screen's own.
    private var lastShownTime: Double?
    private var didReadLastShownTime = false
    /// For you is shown (`noteShown`): its stop is noted as `lastShownTime`.
    private var isShown = false
    /// An open that came before the stored feed was read (`.wait`): its state decides it, before its rows show.
    /// `sends`: the page was shown, so a replacement's request may leave. `isShown`: For you was already on screen at
    /// every open that waits (`noteShown` follows the opens it decides, so a later state must not read it as theirs).
    private var pendingOpen: (mayReplace: Bool, sends: Bool, isShown: Bool)?
    /// A fresh feed replacing this one (`ForYouFeedContext.refreshReplacing`): the skeleton stands in from the decision
    /// (`reload`, its token); `requested` once its request left, which waits for the page to be shown.
    private var replacement: (token: Int, requested: Bool)?
    /// When the request was sent and when the connection went down (`ProcessInfo.systemUptime`): how long it is waited
    /// for (`NewsForYouReplacementWaitState`, tested). The timer and the status's subscription below are this binding's.
    private var replacementWait = NewsForYouReplacementWaitState()
    /// Asks `replacementWait` again when the time it named comes; a change of the connection asks sooner.
    private var replacementWaitTimer: SwiftSignalKit.Timer?
    private var connectionDisposable: Disposable?
    /// Posts a pull brought: marked fresh when the drop lands (spec §1.5).
    private var heldBack = Set<AnyHashable>()
    /// While a pull runs and until its result is shown: the feed as it was when the pull began. The rows show it, so
    /// nothing the refresh changes (its posts, or the interests marker the merge moves) shows early.
    private var holdingSnapshot: [EngineForYouItem]?
    /// The last reveal: its posts and time, until `NewsFreshBlock.lifetime` later.
    private var freshReveal: (keys: Set<AnyHashable>, time: Double)?
    /// A pull's posts are shown, until the screen asks whether the feed drops the rest (`replaceFeedAfterPull`).
    private var pullAwaitsReplacement = false
    /// The pull under way may replace the feed once shown. Reload Feed clears it: a reload during a pull takes over its
    /// refresh (the feed runs one at a time), and a reload only prepends. A pull takes over a refresh still out (an
    /// open's, or a reload's waiting for the connection) as its own, so that batch may replace the feed.
    private var pullMayReplace = false
    var onPullRefreshEnded: ((NewsRefreshOutcome) -> Void)?

    /// What the list starts with is known: the cached feed is read, with its top posts' messages at least (the observer
    /// takes no state before them: `newsForYouResolution`). Its posts, or the skeleton when nothing is cached.
    var hasDecidedFirstContent: Bool {
        return self.state?.didLoadSnapshot ?? false
    }
    /// The first read of the feed shows its top posts while the rest's messages are read (`NewsForYouResolution.head`):
    /// the bottom edge asks the server for nothing meanwhile (`loadMoreAtBottom`).
    private(set) var isReadingStoredTail = false
    /// The feed's messages were read whole once: a later state shows whole only.
    private var hasReadWholeFeed = false

    /// `insertsAbove`: posts go in above what is on screen, which must stay put (an open's batch placed there, an ad
    /// in a slot on screen).
    var updated: ((_ insertsAbove: Bool) -> Void)?
    /// A replacement began: the list goes to its top, where the fresh feed starts.
    var replacementBegan: (() -> Void)?

    init(context: AccountContext) {
        self.context = context
        // Held until News is first shown (`releaseRequests()`): loading News sends nothing.
        self.feed = context.engine.feed.forYouFeedContext(requestsHeld: true)
        self.translation = NewsForYouTranslation(context: context)
        self.pinchHint = NewsPinchHint(context: context)
        self.ads = NewsFeedAdsModel(engine: context.engine, feed: .forYou)
        let engine = context.engine
        let state = self.feed.state
        self.stateDisposable = (combineLatest(state, NewsForYouFeedBinding.messages(engine: engine, state: state))
        |> deliverOnMainQueue).start(next: { [weak self] state, loaded in
            guard let self else {
                return
            }
            // A new batch first arrives with the previous items' messages: wait for its own, so its posts and its
            // interests block appear together. The first read shows its top posts first.
            switch newsForYouResolution(items: state.items, loadedIds: loaded.ids, acceptsHead: !self.hasReadWholeFeed, headPostCount: newsForYouStoredHeadPostCount) {
            case .full:
                self.isReadingStoredTail = false
                if state.didLoadSnapshot && !state.items.isEmpty {
                    self.hasReadWholeFeed = true
                }
            case .head:
                self.isReadingStoredTail = true
            case .unresolved:
                return
            }
            let _ = self.reload.observe(isLoading: state.isRefreshing)
            self.state = state
            self.messages = loaded.messages
            self.stateVersion += 1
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
            if !self.didReadLastShownTime && state.didLoadSnapshot {
                self.didReadLastShownTime = true
                // A stop noted before the stored feed was read is the later one.
                if self.lastShownTime == nil {
                    self.lastShownTime = state.lastShownTime
                }
            }
            // An open waiting for the stored feed decides now, before the rows are handed to the list: a feed to replace
            // never shows a frame of its stored posts.
            if let pendingOpen = self.pendingOpen {
                self.applyOpening(self.opening(mayReplace: pendingOpen.mayReplace, isShown: pendingOpen.isShown), mayReplace: pendingOpen.mayReplace, sends: pendingOpen.sends, isShown: pendingOpen.isShown)
            }
            // A load-more waiting for a refresh goes once it ended (`loadMoreHoldMayHaveEnded`, which asks the hold as it
            // is then). On a later turn: never inside this observer, the feed pushes its state at once.
            if self.heldLoadMore.stateMayEndHold(isRefreshing: state.isRefreshing) {
                DispatchQueue.main.async { [weak self] in
                    self?.loadMoreHoldMayHaveEnded()
                }
            }
            self.updated?(false)
        })
        // An ad arriving in a slot on screen goes in without moving what is above it (the pass that keeps what is on
        // screen, as an open's refresh's).
        self.ads.updated = { [weak self] in
            self?.updated?(true)
        }
        // A fresh feed's request is waited for while the connection is up (`newsForYouReplacementWait`): a change of it
        // decides again.
        self.connectionDisposable = (context.account.network.connectionStatus
        |> deliverOnMainQueue).start(next: { [weak self] status in
            guard let self else {
                return
            }
            self.replacementWait.connectionChanged(isUp: newsConnectionIsUp(status), now: ProcessInfo.processInfo.systemUptime)
            if self.replacement?.requested == true {
                self.checkReplacementWait()
            }
        })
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
        self.sheetSaveDisposables.dispose()
        self.saveTimer?.invalidate()
        self.connectionDisposable?.dispose()
        self.replacementWaitTimer?.invalidate()
    }

    /// The messages of the feed's posts (`newsFeedMessages`), its first read in two: the top posts'
    /// (`newsForYouStoredHeadPostCount`), then every post's. The whole stored feed's messages took long enough to read
    /// (322 ms on the Mac simulator, longer on a device as the app launches) to leave the page blank meanwhile.
    private static func messages(engine: TelegramEngine, state: Signal<ForYouFeedContext.State, NoError>) -> Signal<NewsFeedMessages, NoError> {
        // The first read with posts in it: the stored feed's as a rule, or the first batch's when none was stored.
        let isFirstRead = Atomic<Bool>(value: true)
        return state
        |> map { state -> (ids: [EngineMessage.Id], headIds: [EngineMessage.Id]) in
            return (newsForYouMessageIds(state.items), newsForYouHeadMessageIds(state.items, postCount: newsForYouStoredHeadPostCount))
        }
        |> distinctUntilChanged(isEqual: { lhs, rhs in
            return lhs.ids == rhs.ids
        })
        |> mapToSignal { read -> Signal<NewsFeedMessages, NoError> in
            // One view for all the feed's messages, not one per message (`newsFeedMessages`).
            let whole = engine.data.subscribe(TelegramEngine.EngineData.Item.Messages.Messages(ids: Set(read.ids)))
            |> map { messages -> NewsFeedMessages in
                return NewsFeedMessages(ids: read.ids, messages: messages)
            }
            guard !read.ids.isEmpty, isFirstRead.swap(false), read.headIds.count < read.ids.count else {
                return whole
            }
            let head = engine.data.subscribe(TelegramEngine.EngineData.Item.Messages.Messages(ids: Set(read.headIds)))
            |> take(1)
            |> map { messages -> NewsFeedMessages in
                return NewsFeedMessages(ids: read.headIds, messages: messages)
            }
            return head
            |> then(whole)
        }
    }

    /// The list reached its bottom: the next batch, unless the first read's posts below are still being read
    /// (`isReadingStoredTail`). Their rows growing the list asks the edge again (`recheckForYouEdgeIfGrown`).
    /// A dislike waits to be sent or for its answer (the screen's vote queue, `NewsPostVoteQueue.holdsLoadMore`).
    var holdsLoadMore: () -> Bool = { false }

    func loadMoreAtBottom() {
        // Under a replacement's skeleton the old feed has no bottom worth a request, and a peeked page sends nothing.
        guard !self.isReadingStoredTail, self.replacement == nil else {
            return
        }
        // While a dislike is out the next batch waits for it: one sent meanwhile would be cut with the tail at its
        // answer, its posts lost. While a refresh is out (not a pull's) it waits for the refresh, which the feed would
        // refuse it for. It is remembered and shows as loading meanwhile (a Retry tap showed nothing before), and goes
        // when the hold ends (`loadMoreHoldMayHaveEnded`). Decided by the feed's state as it is now: this binding's may
        // lag it (the review of 2026-12-17).
        let inputs = self.loadMoreInputs()
        let wasAwaited = self.heldLoadMore.isAwaited
        if self.heldLoadMore.ask(isHeld: inputs.isHeld, isAccepted: inputs.isAccepted) {
            self.feed.loadMore()
        } else if self.heldLoadMore.isAwaited && !wasAwaited {
            self.updated?(false)
        }
    }

    /// The screen handled a dislike's answer (`NewsPostVoteQueue.dislikeEndHandled`), or a state that is not refreshing
    /// was taken: a load-more asked for while they held goes now, unless something still holds it. On a later turn,
    /// never mid-layout: the feed pushes its state at once.
    func loadMoreHoldMayHaveEnded() {
        guard self.heldLoadMore.holdEnded(isHeld: self.loadMoreInputs().isHeld) else {
            return
        }
        if !self.isReadingStoredTail, self.replacement == nil {
            self.feed.loadMore()
        }
        // Taken, the feed's loading state replaced the awaited row as it was pushed (a state whose posts are unchanged
        // reaches this binding at once); so did a dislike's cut that sent it again itself. Otherwise (refused, not sent)
        // the awaited row goes.
        if !self.feed.currentState.isLoadingMore {
            self.updated?(false)
        }
    }

    /// What the held load-more decides by now: the one place that reads `NewsHeldLoadMore.isHeld`'s and `feedAccepts`'
    /// inputs (the feed's state as it is now, the dislike's hold, the pull). The rules are tested; these reads are not
    /// (NewsScreen has no test target).
    private func loadMoreInputs() -> (isHeld: Bool, isAccepted: Bool) {
        let feedState = self.feed.currentState
        let isPulling = self.pullRefresh != nil
        return (
            isHeld: NewsHeldLoadMore.isHeld(dislikeHolds: self.holdsLoadMore(), isRefreshing: feedState.isRefreshing, isPulling: isPulling),
            isAccepted: NewsHeldLoadMore.feedAccepts(acceptsBesidesRefresh: feedState.acceptsLoadMoreBesidesRefresh, isRefreshing: feedState.isRefreshing, isPulling: isPulling)
        )
    }

    /// News is shown for the first time: the feed's held requests go out, the interests are fetched, and the translation
    /// starts reading its settings.
    func releaseRequests() {
        self.feed.releaseRequests()
        self.ads.releaseRequests()
        self.interestsRefreshDisposable.set(self.context.engine.feed.refreshInterestCategories().start())
        self.translation.start()
    }

    /// The rows on screen moved or changed: the posts near them are handed to the translation
    /// (`NewsForYouTranslation.scan`), unless neither the window, the feed nor what the translation decides by changed
    /// since the last time.
    func scanTranslations(visibleIdentities: Set<AnyHashable>) {
        guard let state = self.state else {
            return
        }
        // Every frame of a scroll comes here: only the window's messages are resolved, once it is known to have moved.
        var entries: [EngineFeedEntry] = []
        var visible: [Int] = []
        for item in state.items {
            guard case let .post(entry) = item else {
                continue
            }
            if visibleIdentities.contains(newsPostIdentity(entry)) {
                visible.append(entries.count)
            }
            entries.append(entry)
        }
        let window = newsTranslationWindow(postCount: entries.count, visible: visible)
        let translationVersion = self.translation.scanVersion
        if let last = self.lastTranslationScan, last.stateVersion == self.stateVersion, last.translationVersion == translationVersion, last.window == window {
            return
        }
        self.lastTranslationScan = (self.stateVersion, translationVersion, window)
        self.translation.scan(messages: entries[window].flatMap { entry in entry.messageIds.compactMap { self.messages[$0] } })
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
            // Saved or not, the chips show the cache from now on: the engine put the server's selection back on a failure.
            let ended: () -> Void = { [weak self] in
                guard let self, self.pendingSelection == selection else {
                    return
                }
                self.pendingSelection = nil
                self.updated?(false)
                self.refreshIfEmpty()
            }
            self.saveDisposable.set((self.context.engine.feed.setInterestCategories(ids: selection)
            |> deliverOnMainQueue).start(error: { _ in
                ended()
            }, completed: {
                ended()
            }))
        }, queue: Queue.mainQueue())
        self.saveTimer = timer
        timer.start()
    }

    /// The settings sheet's interests, saved as it closes: they replace a chip selection not saved yet, which the sheet
    /// did not show. `completion` learns whether the server took them.
    func saveInterests(_ ids: [Int32], completion: @escaping (Bool) -> Void) {
        self.saveTimer?.invalidate()
        self.saveTimer = nil
        if self.pendingSelection != nil {
            self.pendingSelection = nil
            self.updated?(false)
        }
        // A chip save still out goes on (it was sent first); on its failure the engine puts the old selection back only
        // while its own is still cached, which this one replaced.
        let disposable = MetaDisposable()
        self.sheetSaveDisposables.add(disposable)
        let finished: (Bool) -> Void = { [weak self, weak disposable] success in
            if let self, let disposable {
                self.sheetSaveDisposables.remove(disposable)
            }
            if success {
                self?.refreshIfEmpty()
            }
            completion(success)
        }
        disposable.set((self.context.engine.feed.setInterestCategories(ids: ids)
        |> deliverOnMainQueue).start(error: { _ in
            finished(false)
        }, completed: {
            finished(true)
        }))
    }

    /// The server now recommends by the new selection; an empty feed has nothing to lose.
    private func refreshIfEmpty() {
        if let state = self.state, !state.items.contains(where: { if case .post = $0 { return true } else { return false } }) {
            self.feed.refresh()
        }
    }

    /// Reload Feed: the list gives way to the skeleton until a new batch lands (or the request fails). The server never
    /// returns a batch twice, so the list is kept and the batch prepended, as an open's refresh does; only a pull's result
    /// replaces the feed (`replaceFeedAfterPull`).
    func reloadFeed() {
        guard let state = self.state, state.didLoadSnapshot else {
            return
        }
        // A replacement under way already shows the skeleton and brings a new feed.
        guard self.replacement == nil else {
            return
        }
        self.pullAwaitsReplacement = false
        self.pullMayReplace = false
        // The reload brings the feed's head: the pill has nothing left to offer.
        self.offersFreshFeed = false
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

    /// Before the page's first frame (News entering the window, the For you tab tapped, the app coming back with it on
    /// screen): a feed to replace shows the skeleton from that frame (`newsForYouOpening`). Nothing is sent: the page may
    /// only be peeked at (a tab swipe that is cancelled).
    func prepareOpen(mayReplace: Bool) {
        self.applyOpening(self.opening(mayReplace: mayReplace, isShown: self.isShown), mayReplace: mayReplace, sends: false, isShown: self.isShown)
    }

    /// The page is shown (News appeared on it, its tab was selected, the app is active with it on screen): the opening
    /// is decided as `prepareOpen`'s, and a replacement's request leaves.
    func open(mayReplace: Bool) {
        if let replacement = self.replacement, !replacement.requested {
            self.requestReplacement()
            return
        }
        self.applyOpening(self.opening(mayReplace: mayReplace, isShown: self.isShown), mayReplace: mayReplace, sends: true, isShown: self.isShown)
    }

    /// Whether For you is shown (News on screen on its page, the app in the foreground; a viewer or the search over it
    /// leave it shown). The time it stops is kept, for the next open's decision.
    func noteShown(_ isShown: Bool) {
        guard isShown != self.isShown else {
            return
        }
        self.isShown = isShown
        if !isShown {
            let now = Date().timeIntervalSince1970
            self.lastShownTime = now
            self.feed.noteShown(at: now)
        }
    }

    /// The New posts pill's tap: the feed gives way to the skeleton until a fresh batch replaces it, or comes back with
    /// the pill (`.kept`: offline, a batch without posts).
    func takeFreshFeed() {
        guard self.replacement == nil, self.pullRefresh == nil, self.holdingSnapshot == nil, let state = self.state, state.didLoadSnapshot else {
            return
        }
        self.beginReplacement()
        self.requestReplacement()
    }

    /// After a dislike the server answered: the posts below the rows drawn (`shownPostIdentities`, and the interests block
    /// when `interestsShown`) go, so the next load-more follows the dislike (`ForYouFeedContext.dropUnseenTail`), sent
    /// again at once with `restartsLoadMore` (no other dislike to come). Not while a pull or a replacement holds the rows:
    /// their batch decides the feed. Returns whether the feed's state changed. Never mid-layout: the context pushes its
    /// state at once.
    func dropUnseenTail(shownPostIdentities: Set<AnyHashable>, interestsShown: Bool, restartsLoadMore: Bool) -> Bool {
        guard let state = self.state, self.replacement == nil, self.holdingSnapshot == nil else {
            return false
        }
        return self.feed.dropUnseenTail(shownMessageIds: newsForYouShownMessageIds(shown: shownPostIdentities, items: state.items), interestsShown: interestsShown, restartsLoadMore: restartsLoadMore)
    }

    /// A post's "Not interested" (`disliked`) or its Undo: the stored feed leaves the post out or keeps it again
    /// (`ForYouFeedContext.setPostDisliked`); the rows keep it for its panel either way.
    func setPostDisliked(messageId: EngineMessage.Id, disliked: Bool) {
        self.feed.setPostDisliked(messageId: messageId, disliked: disliked)
    }

    /// "Don't show posts from ‹channel›" (`hidden`), or its refusal or the settings sheet's Unhide taken (not; when, is
    /// `NewsChannelHideRequests`'): the stored feed leaves the channel's posts out or keeps them again
    /// (`ForYouFeedContext.setChannelPostsHidden`); the screen hides them either way.
    func setChannelPostsHidden(peerId: EnginePeer.Id, hidden: Bool) {
        self.feed.setChannelPostsHidden(peerId: peerId, hidden: hidden)
    }

    /// `isShown`: For you is on screen as it opens (its tab tapped again): the time since its last stop is no time away.
    private func opening(mayReplace: Bool, isShown: Bool) -> NewsForYouOpening {
        guard let state = self.state else {
            return .wait
        }
        let hasPosts = state.items.contains(where: { item in
            if case .post = item {
                return true
            }
            return false
        })
        // A refresh nothing holds the rows for (Reload Feed's, out offline past its skeleton) keeps no open as it was: a
        // fresh feed takes it as its own (`refreshReplacing`).
        let isRefreshBusy = newsForYouOpeningIsBusy(isPulling: self.pullRefresh != nil, holdsPullSnapshot: self.holdingSnapshot != nil, reloadShowsSkeleton: self.reload.isActive, isReplacing: self.replacement != nil)
        return newsForYouOpening(didLoadSnapshot: state.didLoadSnapshot, hasPosts: hasPosts, isRefreshBusy: isRefreshBusy, isShown: isShown, lastShownTime: self.lastShownTime, now: Date().timeIntervalSince1970, mayReplace: mayReplace)
    }

    private func applyOpening(_ opening: NewsForYouOpening, mayReplace: Bool, sends: Bool, isShown: Bool) {
        switch opening {
        case .wait:
            self.pendingOpen = (mayReplace, sends || (self.pendingOpen?.sends ?? false), isShown && (self.pendingOpen?.isShown ?? true))
        case .firstLoad, .keep:
            self.pendingOpen = nil
        case .offerFresh:
            self.pendingOpen = nil
            if !self.offersFreshFeed {
                self.offersFreshFeed = true
                self.updated?(false)
            }
        case .replace:
            self.pendingOpen = nil
            self.beginReplacement()
            if sends {
                self.requestReplacement()
            }
        }
    }

    /// The skeleton stands in for the rows (`reload`, as Reload Feed's) and the list goes to its top.
    private func beginReplacement() {
        guard self.replacement == nil else {
            return
        }
        self.offersFreshFeed = false
        self.pullAwaitsReplacement = false
        self.pullMayReplace = false
        // Ended by the fresh feed's own answer (`replacementEnded`), never by the feed's loads: a refresh it did not send
        // (Reload Feed's, out offline) may land under the skeleton before the request leaves, and the stored feed would
        // show (the review of 2026-12-17). One still out when it leaves becomes the replacing one (`refreshReplacing`).
        let token = self.reload.beginHeld()
        self.replacement = (token, false)
        // The old feed's next batch is no longer wanted.
        let _ = self.heldLoadMore.cancel()
        // The fresh feed shows anew: none of its ads keeps a post.
        self.ads.clearShown()
        self.replacementBegan?()
        self.updated?(false)
    }

    /// On a later turn: the feed pushes its state at once, which must not happen mid-layout or inside this binding's own
    /// state observer. Offline the request waits for the connection rather than failing: it is waited for while the
    /// connection is up and cancelled after 5 s without one, which keeps the feed (`newsForYouReplacementWait`).
    private func requestReplacement() {
        guard var replacement = self.replacement, !replacement.requested else {
            return
        }
        replacement.requested = true
        self.replacement = replacement
        let token = replacement.token
        DispatchQueue.main.async { [weak self] in
            guard let self, self.replacement?.token == token else {
                return
            }
            self.feed.refreshReplacing(completion: { [weak self] result in
                self?.replacementEnded(token: token, result: result)
            })
            self.ads.refresh()
            // Unless it was answered at once (a feed not read yet keeps itself).
            guard self.replacement?.token == token else {
                return
            }
            self.replacementWait.requestSent(now: ProcessInfo.processInfo.systemUptime)
            self.checkReplacementWait()
        }
    }

    /// Gives a fresh feed's request up by `newsForYouReplacementWait`, or asks again when it says.
    private func checkReplacementWait() {
        self.replacementWaitTimer?.invalidate()
        self.replacementWaitTimer = nil
        guard let replacement = self.replacement, let decision = self.replacementWait.decision(now: ProcessInfo.processInfo.systemUptime) else {
            return
        }
        switch decision {
        case .giveUp:
            Logger.shared.log("News", "For you's fresh feed given up, connected: \(self.replacementWait.isConnected)")
            // Answers `.kept` at once (`replacementEnded`), when the request is still out.
            self.feed.cancelReplacingRefresh()
        case let .checkAgain(after):
            let token = replacement.token
            let timer = SwiftSignalKit.Timer(timeout: after, repeat: false, completion: { [weak self] in
                guard let self, self.replacement?.token == token else {
                    return
                }
                self.checkReplacementWait()
            }, queue: Queue.mainQueue())
            self.replacementWaitTimer = timer
            timer.start()
        }
    }

    /// `.replaced`: the skeleton ends at the first state taken with the new posts (their messages read: `reload.observe`),
    /// whether or not a state showing the refresh running was taken (`settle`; the context tells this before it pushes
    /// that state); `.kept`: the rows come back at once, with the pill.
    private func replacementEnded(token: Int, result: ForYouFeedContext.ReplacementResult) {
        guard self.replacement?.token == token else {
            return
        }
        self.replacement = nil
        self.replacementWait.requestEnded()
        self.replacementWaitTimer?.invalidate()
        self.replacementWaitTimer = nil
        switch result {
        case .replaced:
            self.reload.settle(token: token)
        case .kept:
            let _ = self.reload.expire(token: token)
            self.offersFreshFeed = true
            self.updated?(false)
        }
    }

    func beginPullRefresh() {
        // A replacement under way brings a new feed already: its skeleton is what the pull would show.
        guard let state = self.state, self.replacement == nil else {
            self.onPullRefreshEnded?(.nothing)
            return
        }
        // The pull brings the feed's head: the pill has nothing left to offer.
        self.offersFreshFeed = false
        self.pullAwaitsReplacement = false
        self.pullMayReplace = true
        let knownKeys = newsForYouPostKeys(state.items)
        self.pullRefresh = (knownKeys, state.isRefreshing)
        self.holdingSnapshot = state.items
        // The refresh decides the feed; the next batch is asked for again at the new bottom.
        let _ = self.heldLoadMore.cancel()
        self.feed.refresh()
        self.ads.refresh()
    }

    /// The refresh's result may be shown: its posts become rows, marked fresh. A later reveal replaces these marks.
    func revealPullRefresh(now: Double) {
        self.holdingSnapshot = nil
        let keys = self.heldBack
        self.heldBack = []
        self.pullAwaitsReplacement = self.pullMayReplace && !keys.isEmpty
        self.pullMayReplace = false
        self.markFresh(keys, now: now)
    }

    /// A pull's result is shown and settled (`NewsScreenNode.revealPullRefresh`): the feed becomes what the pull brought,
    /// its other posts dropped from the list and the stored feed, when the pull brought enough new posts and every post
    /// dropped comes after the posts on screen (`shownPostIdentities`, the posts of the rows the list draws; the context
    /// decides both, `ForYouFeedContext.replaceWithLastRefresh(shownMessageIds:)`). A feed read among its old posts, or
    /// below any of them, keeps them, as every feed did before. Asked once per pull, never mid-layout: the context pushes
    /// its state at once.
    func replaceFeedAfterPull(shownPostIdentities: Set<AnyHashable>) {
        guard self.pullAwaitsReplacement, let state = self.state else {
            return
        }
        self.pullAwaitsReplacement = false
        self.feed.replaceWithLastRefresh(shownMessageIds: newsForYouShownMessageIds(shown: shownPostIdentities, items: state.items))
    }

    /// `keys` lens in as fresh posts from `now`, glowing until `NewsFreshBlock.lifetime` later.
    private func markFresh(_ keys: Set<AnyHashable>, now: Double) {
        guard !keys.isEmpty else {
            return
        }
        self.freshReveal = (keys, now)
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
        // The translation's prompt heads the rows (not the skeleton); it is no post.
        var result: [CoreListComponentItem] = self.translation.item(environment: environment).map { [$0] } ?? []
        // CoreList rejects a repeated identity with a precondition failure; never hand it one.
        var usedIdentities = Set(result.map(\.identity))
        var hasPosts = false
        enum Row {
            case post(EngineFeedEntry)
            case interests
            case pinchHint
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
        // The pinch hint after the first post in Expanded, the second in Compact: posts count, nothing else. A sponsored
        // post goes with its post, so the hint follows it.
        if self.pinchHint.isShown, let index = newsPinchHintRowIndex(isPost: rows.map { row in
            if case .post = row {
                return true
            }
            return false
        }, direction: environment.displayMode == .expanded ? .pinchIn : .pinchOut) {
            rows.insert(.pinchHint, at: index)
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
                // The interests block below: the line between them runs from the row's edge inset, in Expanded too. The
                // pinch hint keeps the post's own line (the content column in Expanded), as in the mockup.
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
            case .pinchHint:
                if usedIdentities.insert(NewsPinchHint.identity).inserted {
                    result.append(self.pinchHint.item(environment: environment))
                }
            case .interests:
                guard let interests = self.interests, !interests.categories.isEmpty, usedIdentities.insert(AnyHashable("interests")).inserted else {
                    continue
                }
                let selectedIds = self.selectedInterestIds
                result.append(CoreListComponentItem(identity: AnyHashable("interests"), component: AnyComponent(NewsChipsBlockComponent(
                    context: environment.context,
                    theme: theme,
                    typography: NewsFeedTypography(lists: presentationData),
                    title: presentationData.strings.News_Interests_Title,
                    chips: interests.categories.map { category in
                        NewsChipsBlockComponent.Chip(id: AnyHashable(category.id), content: NewsChipContent(category: category), isSelected: selectedIds.contains(category.id))
                    },
                    action: { [weak self] id in
                        if let id = id.base as? Int32 {
                            self?.toggleInterest(id)
                        }
                    }
                ))))
            }
        }
        // Without posts, `result` holds only the translation's prompt and the interests block, which stay above the status
        // row.
        switch newsForYouListStatus(hasPosts: hasPosts, didLoadSnapshot: state.didLoadSnapshot, isLoadingMore: state.isLoadingMore, awaitsLoadMore: self.heldLoadMore.isAwaited, isExhausted: state.isExhausted, hasError: state.hasError) {
        case .awaitingSnapshot:
            return ([], false, false)
        case .placeholders:
            return ([], true, false)
        case .error:
            result.append(newsStatusItem(presentationData: presentationData, text: presentationData.strings.News_Error_Text, actionTitle: presentationData.strings.News_Error_Retry, action: { [weak self] in
                // By the bottom edge's rules: while a dislike or a refresh (not a pull's) holds the load-more it shows
                // as loading and waits.
                self?.loadMoreAtBottom()
            }))
        case .empty:
            result.append(newsStatusItem(presentationData: presentationData, text: presentationData.strings.News_Empty_ForYou, actionTitle: presentationData.strings.News_Refresh, action: { [weak self] in
                self?.feed.refresh()
            }))
        case .loadingMore:
            result.append(contentsOf: newsPlaceholderItems(count: 1, theme: theme, rowLayout: environment.skeletonRowLayout, identityPrefix: "foryou-more"))
        case .loadMoreFailed:
            result.append(newsStatusItem(presentationData: presentationData, text: presentationData.strings.News_Error_Text, actionTitle: presentationData.strings.News_Error_Retry, action: { [weak self] in
                // By the bottom edge's rules: while a dislike or a refresh (not a pull's) holds the load-more it shows
                // as loading and waits.
                self?.loadMoreAtBottom()
            }))
        case .none:
            break
        }
        return (result, false, hasPosts)
    }
}
