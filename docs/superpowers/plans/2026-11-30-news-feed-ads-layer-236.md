# News feed ads on layer 236 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** The client speaks layer 236, and both News feeds show the server's sponsored posts
(`feed.getSponsoredMessages`), placed by `first_after_posts` / `posts_between` and reported as the chat's ads are.

**Architecture:** A `FeedSponsoredMessagesContext` per feed in TelegramCore (held until News is shown, a 5-minute
cache, the channel ads' parser shared), a pure placement function in NewsFeedSupport, and the two News bindings
inserting the placed ads as the existing sponsored post rows.

**Tech Stack:** Swift, Bazel (`Make.py`), TelegramApi generated from `swift_scheme.tl`, SwiftSignalKit, Postbox item
cache, CoreList.

**Spec:** `docs/superpowers/specs/2026-11-30-news-feed-ads-layer-236-design.md` (read it first; this plan argues from it).

## Global Constraints

- Work on a branch made in place, which carries the user's uncommitted `swift_scheme.tl`:
  `git switch -c news-feed-ads-layer-236`. Never `git checkout`/`restore`/`reset` over uncommitted work. Stage files
  by explicit path; never stage the untracked `docs/improvements-2026-09-27-to-2026-11-27.md` or the six
  `docs/superpowers/specs/2026-11-27-*.md`. Never push.
- Only TelegramCore imports TelegramApi (`internal import TelegramApi`); no public TelegramCore declaration exposes an
  `Api` type.
- The ads request is part of the news feed API: every line naming an Api symbol of it sits in
  `#if TELEGRAM_NEWS_FEED_API`, whose `#else` publishes no ads. Keep `#if` blocks small (inactive code is not
  type-checked); warnings are errors.
- Persisted encodings stay byte-identical: the channel ads' cached entries (`cachedAdMessageStates`) must decode as
  before after the parser moves.
- Cache freshness: an answer cached under `5 * 60` seconds before the hold is released is published.
- Build: `source ~/.zshrc 2>/dev/null; python3 build-system/Make/Make.py --overrideXcodeVersion --cacheDir ~/telegram-bazel-cache build --continueOnError --configurationPath build-system/appstore-configuration.json --gitCodesigningRepository git@gitlab.com:peter-iakovlev/fastlanematch.git --gitCodesigningType development --gitCodesigningUseCurrent --buildNumber=1 --configuration=debug_sim_arm64`
  (below: **BUILD**). Read the build's own result line (`Build completed successfully`), not a wrapper's exit code.
- Tests: the same prefix with `test` instead of `build ... --buildNumber=1 --configuration=debug_sim_arm64`, and
  `--target <label>` (below: **TEST `<label>`**). Labels: `//submodules/TelegramApi:TelegramApiTests`,
  `//submodules/TelegramCore:TelegramCoreTests`,
  `//submodules/TelegramUI/Components/News/NewsFeedSupport:NewsFeedSupportTests`; the sync suite is
  `test --suite sync` (about 30 minutes). Check `bazel-testlogs/<package>/<target>/test.log` for the executed count
  and the new test names.

## Review Focus

- An ad's post is hidden (Not Interested, a hidden channel) while the ad is on screen: the ad moves to the post above
  it, never vanishes or doubles. Pinned in Task 4 (`testAShownAdWhosePostLeavesMovesToThePostAbove`).
- An answer with neither `first_after_posts` nor `posts_between`: no ads, no crash. Task 4
  (`testNoNumbersPlacesNothing`).
- Two shown ads whose posts collapse onto one (both anchors leave): one ad per post. Task 4
  (`testTwoShownAdsNeverShareAPost`).
- The ads request never answers (offline): the feed loads, refreshes and reloads exactly as without ads, and a later
  refresh does not stack requests. Task 3 (`testRefreshWhileARequestIsInFlightDoesNothing`).
- A reported ad comes back from the cache on the next open within 5 minutes: it must not. Task 3
  (`testRemoveDropsTheAdFromTheStateAndTheCache`).

---

### Task 1: Layer 236, the agent back on, new constructors compiling

**Files:**
- Modify: `submodules/TelegramApi/swift_scheme.tl` (already edited by the user; commit it as is)
- Modify: `submodules/TelegramCore/Sources/State/Serialization.swift:274`
- Modify: `submodules/TelegramCore/BUILD:16-18,53-55`, `submodules/TelegramCore/Package.swift:58-60,67-69`
- Modify: `submodules/TelegramCore/Sources/TelegramEngine/Wallet/Wallet.swift:~520` (`WalletTransactionPeer.init(apiPeer:transaction:)`)
- Create: `submodules/TelegramApi/Tests/FeedSponsoredMessagesWireTests.swift`
- Modify: `CLAUDE.md:289-292`, `submodules/TelegramApi/CLAUDE.md:104-108` (and the four-API list's agent bullet)

**Interfaces:**
- Produces: `Api.functions.feed.getSponsoredMessages(flags: Int32)`, `Api.messages.SponsoredMessages.sponsoredMessages`
  with `firstAfterPosts: Int32?` (generated); `agentApiIsAvailable == true`.

- [ ] **Step 1: Write the failing wire test** `FeedSponsoredMessagesWireTests` (pattern: `VoipModelsWireTests`):
  - `testGetSponsoredMessagesForYouSetsItsFlag`: `Api.functions.feed.getSponsoredMessages(flags: 1).1.makeData()` ==
    bytes `d4 16 af 87 01 00 00 00`; with `flags: 0` == `d4 16 af 87 00 00 00 00`.
  - `testSponsoredMessagesCarryFirstAfterPosts`: the response parser of that function parses
    `9f ce a4 9a 09 00 00 00 05 00 00 00 03 00 00 00 15 c4 b5 1c 00 00 00 00 15 c4 b5 1c 00 00 00 00 15 c4 b5 1c 00 00 00 00`
    into `.sponsoredMessages` with `postsBetween == 5`, `firstAfterPosts == 3`, `startDelay == nil`,
    `betweenDelay == nil`, empty `messages`, `chats`, `users`; and serializing it back gives the same bytes after the
    constructor id.
- [ ] **Step 2: Run** TEST `//submodules/TelegramApi:TelegramApiTests`. Expected: the two new tests pass already (the
  schema is the user's and is generated by Bazel); if they fail, the bytes above are wrong, not the generator: fix the
  test from the schema line.
- [ ] **Step 3: Implement the layer:** `currentLayer()` returns `236`; add `"-DTELEGRAM_AGENT_API",` to both `copts`
  lists in `TelegramCore/BUILD` and `.define("TELEGRAM_AGENT_API"),` to both targets' `swiftSettings` in
  `TelegramCore/Package.swift`, beside the other three; in `WalletTransactionPeer.init(apiPeer:transaction:)` add
  `case .walletTransactionPeerStaking: self = .unsupported`. Run BUILD with `--continueOnError` and give every other
  exhaustive switch the build reports over a changed type the same "not shown" mapping its neighbours use.
- [ ] **Step 4: Regenerate the SwiftPM copy:** `submodules/TelegramApi/generate-swiftpm.sh`. Expected: exits 0; the
  regenerated files stay untracked (gitignored).
- [ ] **Step 5: Update the docs:** root `CLAUDE.md` TelegramApi bullet: "at layer 236 all four are on (the agent back
  since 2026-11-30)"; TelegramApi `CLAUDE.md` "Parking an API": "**All four are on** (layer 236, the server's schema of
  2026-11-30)", and the agent bullet "Parked 2026-11-27, back 2026-11-30".
- [ ] **Step 6: Verify:** BUILD → `Build completed successfully`; TEST `//submodules/TelegramApi:TelegramApiTests` and
  TEST `//submodules/TelegramCore:TelegramCoreTests` (incl. `ParkedApiTests`, `AgentModelIntegrationTests` back in)
  pass; `test --suite sync` passes (the agent's `updateAgentSettings` decode is back under `Sources/State/Sync/`).
- [ ] **Step 7: Commit**
  ```bash
  git add submodules/TelegramApi/swift_scheme.tl submodules/TelegramApi/Tests/FeedSponsoredMessagesWireTests.swift submodules/TelegramApi/CLAUDE.md CLAUDE.md submodules/TelegramCore/BUILD submodules/TelegramCore/Package.swift submodules/TelegramCore/Sources/State/Serialization.swift submodules/TelegramCore/Sources/TelegramEngine/Wallet/Wallet.swift
  git commit -m "API: layer 236; the agent is back"
  ```
  (plus any file Step 3's build made you touch; message ends with the session's attribution line).

### Task 2: The shared sponsored-message parser and the feed ad's message

**Files:**
- Create: `submodules/TelegramCore/Sources/TelegramEngine/Messages/SponsoredMessageEntry.swift`
- Modify: `submodules/TelegramCore/Sources/TelegramEngine/Messages/AdMessages.swift` (lines 7-321: `CachedMessage`
  moves out; 517-566: the per-message parse moves out)
- Test: `submodules/TelegramCore/Tests/SponsoredMessageEntryTests.swift`

**Interfaces:**
- Produces:
  - `final class SponsoredMessageEntry: Equatable, Codable` (internal): `AdMessagesHistoryContextImpl.CachedMessage`
    moved verbatim (same stored properties, same `CodingKeys` raw values, same `encode`/`init(from:)`), with
    `func toMessage(peerId: PeerId, transaction: Transaction) -> Message?` unchanged and a new
    `func toFeedMessage(index: Int) -> Message`.
  - `AdMessagesHistoryContextImpl` keeps `typealias CachedMessage = SponsoredMessageEntry`.
  - `func sponsoredMessageEntries(_ messages: [Api.SponsoredMessage], mediaPeerId: PeerId) -> [SponsoredMessageEntry]`
    (internal; the loop now at `AdMessages.swift:519-565`, unchanged), used by the channel context and Task 3.
  - `let feedSponsorPeerId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(1))`.

- [ ] **Step 1: Write the failing tests** in `SponsoredMessageEntryTests`:
  - `testAChannelEntryStillDecodesAfterTheMove`: an entry encoded with `CodableEntry` and decoded with
    `.get(SponsoredMessageEntry.self)` round-trips equal (all fields set: two text entities, a `TelegramMediaImage` in
    `media`, a `TelegramMediaFile` in `contentMedia`, `color`, `minDisplayDuration`).
  - `testAFeedMessageHasTheSponsorAsAuthorWithItsPhoto`: for an entry with `title "Durger King"`, a photo in `media`
    and an image in `contentMedia`, `toFeedMessage(index: 0)`: `author?.id == feedSponsorPeerId`, the author is a
    `TelegramChannel` with `title == "Durger King"`, `info` `.broadcast` and `photo` equal to the photo's
    `representations`; `media` is exactly the content image; the `AdMessageAttribute`'s `opaqueId`, `url`,
    `buttonText`, `canReport` are the entry's.
  - `testFeedMessagesOfOneAnswerHaveDistinctIds`: `toFeedMessage(index: 0).id != toFeedMessage(index: 1).id`, both in
    `Namespaces.Message.Local` with `peerId == feedSponsorPeerId`.
  - `testAFeedMessageWithoutContentMediaHasNoMedia`: `contentMedia` empty → `media.isEmpty` (the photo stays the
    author's only).
- [ ] **Step 2: Run** TEST `//submodules/TelegramCore:TelegramCoreTests`. Expected: FAIL to compile (`SponsoredMessageEntry` undefined).
- [ ] **Step 3: Implement** the move and `toFeedMessage(index:)`: message id
  `MessageId(peerId: feedSponsorPeerId, namespace: Namespaces.Message.Local, id: Int32(index) + 1)`, `stableId` 0,
  timestamp `Int32.max - 1`, flags `[.Incoming]`, `peers` the author only, attributes the `AdMessageAttribute` then
  `TextEntitiesMessageAttribute` when there are entities (as `toMessage`); the author built as `toMessage` builds it but
  with `photo:` the first `TelegramMediaImage` in `media`'s `representations` (empty without one). The channel parse
  calls `sponsoredMessageEntries(messages, mediaPeerId: peerId)`.
- [ ] **Step 4: Run** TEST `//submodules/TelegramCore:TelegramCoreTests`. Expected: PASS, the four new tests listed in
  `test.log`.
- [ ] **Step 5: Commit** `SponsoredMessageEntry.swift`, `AdMessages.swift`, the test:
  `git commit -m "Ads: one sponsored message parser; the feed's ad message"`.

### Task 3: `FeedSponsoredMessagesContext`

**Files:**
- Create: `submodules/TelegramCore/Sources/TelegramEngine/Feed/FeedSponsoredMessagesContext.swift`
- Modify: `submodules/TelegramCore/Sources/TelegramEngine/Feed/FeedCache.swift` (a `FeedCacheKind` case, its entry id)
- Modify: `submodules/TelegramCore/Sources/TelegramEngine/Feed/TelegramEngineFeed.swift:~98-106` (the factory)
- Test: `submodules/TelegramCore/Tests/FeedSponsoredMessagesContextTests.swift`

**Interfaces:**
- Consumes: Task 2's `SponsoredMessageEntry`, `sponsoredMessageEntries(_:mediaPeerId:)`, `toFeedMessage(index:)`,
  `feedSponsorPeerId`; `FeedRequestHold`; `NewsRPC<T>` (`FeedEventReporter.swift:7`).
- Produces (public unless noted):
  ```swift
  public enum EngineFeedSponsoredMessagesFeed: UInt8 { case forYou = 0; case added = 1 }
  public final class FeedSponsoredMessagesContext {
      public struct State: Equatable {
          public var firstAfterPosts: Int32?
          public var postsBetween: Int32?
          public var messages: [EngineMessage]   // each with an AdMessageAttribute
          public var generation: Int            // rises with each answer published (cache or request)
      }
      public var state: Signal<State, NoError> { get }   // nothing until the hold is released
      public func releaseRequests()   // publishes a fresh cache, then requests
      public func refresh()           // requests; does nothing while a request is in flight or held
      public func remove(opaqueId: Data)
  }
  extension TelegramEngine.Feed {
      public func sponsoredMessagesContext(feed: EngineFeedSponsoredMessagesFeed, requestsHeld: Bool) -> FeedSponsoredMessagesContext
  }
  ```
  Internal: `struct CachedFeedSponsoredMessages: Codable, Equatable { var timestamp: Int32; var firstAfterPosts: Int32?; var postsBetween: Int32?; var entries: [SponsoredMessageEntry] }`;
  `struct FeedSponsoredMessagesAnswer: Equatable { var firstAfterPosts: Int32?; var postsBetween: Int32?; var entries: [SponsoredMessageEntry] }`;
  `func feedSponsoredMessagesEntryId(_ feed: EngineFeedSponsoredMessagesFeed) -> ItemCacheEntryId` (`FeedCacheKind.sponsoredMessages = 4`, key: kind byte then the feed's raw value);
  `final class FeedSponsoredMessagesContextImpl` with
  `init(queue: Queue, requestsHeld: Bool, now: @escaping () -> Int32, loadCache: @escaping () -> Signal<CachedFeedSponsoredMessages?, NoError>, storeCache: @escaping (CachedFeedSponsoredMessages?) -> Void, request: @escaping () -> Signal<FeedSponsoredMessagesAnswer?, NoError>)`
  (the injected seams the tests drive), and under `#if TELEGRAM_NEWS_FEED_API`
  `func requestFeedSponsoredMessages(feed: EngineFeedSponsoredMessagesFeed, request: (NewsRPC<Api.messages.SponsoredMessages>) -> Signal<Api.messages.SponsoredMessages, MTRpcError>) -> Signal<Api.messages.SponsoredMessages?, NoError>`
  (flags `1 << 0` for `.forYou` only; an error is `nil`).

- [ ] **Step 1: Write the failing tests** in `FeedSponsoredMessagesContextTests` (the Impl on a test `Queue`, a
  `Promise`/`ValuePipe` per seam; entries built with Task 2's initializer):
  - `testNothingIsPublishedOrRequestedWhileHeld`: held, a fresh cache loaded and `refresh()` called: no state, zero
    requests.
  - `testReleasePublishesAFreshCacheThenRequests`: a cache at `now - 299`: after `releaseRequests()` the first state
    has the cache's numbers and messages, `generation == 1`, and one request has started.
  - `testAStaleCacheIsNotPublished`: a cache at `now - 301`: no state before the answer.
  - `testAnAnswerReplacesTheStateAndIsCached`: answer `(firstAfterPosts: 3, postsBetween: 5, two entries)` → state with
    those numbers, two messages with distinct ids, `generation` one higher; `storeCache` got the answer with
    `timestamp == now`.
  - `testAFailedRequestPublishesNoAds`: request answers `nil` → state with no messages and nil numbers, `generation`
    risen; the cache is left as it was.
  - `testRefreshWhileARequestIsInFlightDoesNothing`: two `refresh()` while the first never answers → one request.
  - `testRemoveDropsTheAdFromTheStateAndTheCache`: after an answer of two, `remove(opaqueId:)` of the first → state
    has one message; `storeCache` got one entry.
  - `#if TELEGRAM_NEWS_FEED_API`: `testTheRequestCarriesForYouOnlyForForYou`: `requestFeedSponsoredMessages(feed:
    .forYou, request:)` hands the closure a payload starting `d4 16 af 87 01 00 00 00`, `.added` one with flags 0.
- [ ] **Step 2: Run** TEST `//submodules/TelegramCore:TelegramCoreTests`. Expected: FAIL to compile.
- [ ] **Step 3: Implement** the Impl (state on `queue`, `FeedRequestHold` for the request, the cache loaded at init
  and judged only at release; an answer arriving before the cache loads wins), the public wrapper on
  `.mainQueue()` with `QueueLocalObject` as `ForYouFeedContext` does, and the production seams in the factory:
  `request` = `requestFeedSponsoredMessages` through `account.network.request`, then in one postbox transaction
  `updatePeers` with the answer's chats and users and `sponsoredMessageEntries(messages, mediaPeerId:
  feedSponsorPeerId)`; `loadCache`/`storeCache` = `retrieveItemCacheEntry` / `putItemCacheEntry` (or remove on nil) at
  `feedSponsoredMessagesEntryId(feed)`; `now` = wall-clock seconds. `#else` the request seam is `.single(nil)`.
- [ ] **Step 4: Run** TEST `//submodules/TelegramCore:TelegramCoreTests`. Expected: PASS, the new tests in `test.log`.
- [ ] **Step 5: Commit** the three sources and the test: `git commit -m "Feed: sponsored messages context for For you and Added"`.

### Task 4: Ad placement (NewsFeedSupport)

**Files:**
- Create: `submodules/TelegramUI/Components/News/NewsFeedSupport/Sources/NewsFeedAdPlacement.swift`
- Test: `submodules/TelegramUI/Components/News/NewsFeedSupport/Tests/NewsFeedAdPlacementTests.swift`

**Interfaces:**
- Produces:
  ```swift
  public struct NewsAdSlots: Equatable {
      public let firstAfterPosts: Int?   // ≥ 1; nil: no ads
      public let postsBetween: Int?      // nil: one ad only
      public init(firstAfterPosts: Int32?, postsBetween: Int32?)
  }
  public struct NewsShownAdAnchor: Equatable {
      public var post: AnyHashable
      public var postAbove: AnyHashable?
      public init(post: AnyHashable, postAbove: AnyHashable?)
  }
  public struct NewsAdPlacement: Equatable { public let ad: Data; public let afterPost: Int }   // index into posts
  public func newsAdPlacements(posts: [AnyHashable], answer: [Data], slots: NewsAdSlots, shown: [Data: NewsShownAdAnchor]) -> [NewsAdPlacement]   // sorted by afterPost
  public func newsShownAdAnchors(placements: [NewsAdPlacement], posts: [AnyHashable], shown: Set<Data>) -> [Data: NewsShownAdAnchor]
  ```
  `NewsAdSlots.init`: first = `firstAfterPosts ?? postsBetween`, then `max(1, first)`; `postsBetween` `max(1, ·)`.

- [ ] **Step 1: Write the failing tests** (posts `"p0"…"p19"`, ads `Data([n])`):
  - `testSlotsFollowFirstAfterPostsThenPostsBetween`: `(3, 5)`, three ads → `afterPost` 2, 7, 12.
  - `testAMissingFirstAfterPostsIsPostsBetween`: `(nil, 4)` → 3, 7.
  - `testZeroFirstAfterPostsIsOne`: `(0, nil)` → one ad at 0.
  - `testNoNumbersPlacesNothing`: `(nil, nil)` → `[]`.
  - `testAMissingPostsBetweenPlacesOneAd`: `(2, nil)`, two ads → one placement at 1.
  - `testASlotPastTheLastPostIsNotFilled`: 4 posts, `(3, 5)` → one placement at 2.
  - `testAShownAdKeepsItsPostWhenPostsArriveAbove`: ad shown at `"p2"`, then posts `["n0","n1"] + old` → it stays
    after `"p2"` (index 4), and a new answer ad fills slot 2 (`"p0"`… counted from the new top) only if ≥ 5 posts away
    from index 4 — with `(3, 5)` slot 2 is 2 away, so it is skipped and the next slot, 7, gets it.
  - `testAShownAdWhosePostLeavesMovesToThePostAbove`: anchor `("p5", above "p4")`, `"p5"` gone → after `"p4"`.
  - `testAShownAdWithBothPostsGoneIsNotPlaced`.
  - `testTwoShownAdsNeverShareAPost`: two anchors resolving to one post → one placement (the one whose anchor is the
    post itself wins).
  - `testANewerAnswerReplacesOnlyUnshownAds`: shown ad A not in the new answer stays; unshown B is gone; new C placed.
  - `testAnAdAlreadyShownIsNotPlacedTwice`: shown A also in the answer → one placement of A.
  - `testShownAnchorsFollowTheLastPlacement`: `newsShownAdAnchors` gives `(posts[afterPost], posts[afterPost - 1])`
    for shown ads only, `postAbove` nil at index 0.
- [ ] **Step 2: Run** TEST `//submodules/TelegramUI/Components/News/NewsFeedSupport:NewsFeedSupportTests`. Expected: FAIL to compile.
- [ ] **Step 3: Implement** `newsAdPlacements`: place shown ads first (by `post`, else `postAbove`, one per post),
  then walk the slots in order giving each the next answer ad not shown, skipping a slot that has an ad or lies within
  `postsBetween` posts of a shown placement (with `postsBetween` nil, any shown ad takes the one slot).
- [ ] **Step 4: Run** the same TEST. Expected: PASS.
- [ ] **Step 5: Commit** the source and the test: `git commit -m "News: ad placement"`.

### Task 5: News shows the server's ads in both feeds

**Files:**
- Modify: `NewsScreen/Sources/NewsFeedAds.swift` (drop `afterPosts`; the fixture's slots `NewsAdSlots(firstAfterPosts: 2, postsBetween: nil)`; comment: layer 236's source)
- Modify: `NewsScreen/Sources/NewsForYouFeedBinding.swift` (`ads` → the context's; lines 340-400 placement; `releaseRequests`, `reloadFeed`, `beginPullRefresh`, the open refresh's start; `removeAd`)
- Modify: `NewsScreen/Sources/NewsAddedFeedBinding.swift` (the same, in `makeRows` 199-258; `releaseRequests`, `reloadFeed`, `beginPullRefresh`, `beginJump`)
- Modify: `NewsScreen/Sources/NewsScreenNode.swift` (`adActions` for both segments ~1194-1207; `reportAdViews` 1273-1286 for the list shown; `removeAd` per segment)
- Modify: `submodules/TelegramUI/Components/News/CLAUDE.md` ("Sponsored posts")
(all paths under `submodules/TelegramUI/Components/News/`)

**Interfaces:**
- Consumes: Task 3's `sponsoredMessagesContext(feed:requestsHeld:)` and `State`; Task 4's `NewsAdSlots`,
  `newsAdPlacements`, `newsShownAdAnchors`, `NewsShownAdAnchor`.
- Produces (both bindings): `private(set) var shownAds: [NewsAdIdentity: NewsFeedAd]` (as today),
  `func markAdShown(opaqueId: Data)`, `func removeAd(opaqueId: Data)` (also calls the context's `remove`).

- [ ] **Step 1: Bindings.** Each binding makes its context with `requestsHeld: true` beside its feed context,
  subscribes to `state` (store slots + `NewsFeedAd`s, `updated?(false)`), calls `releaseRequests()` from its own, and
  `refresh()` where For you calls `self.feed.refresh()` (open refresh, pull, Reload Feed) and where Added calls
  `self.feed.reload()`, begins a pull, or a jump. In the rows builder: collect the post rows' identities
  (`newsPostIdentity`) in order, call `newsAdPlacements(posts:answer:slots:shown:)` (answer and shown minus
  `removedAdIds`; `TG_NEWS_DEBUG_ADS` fixture as the answer only when the context's answer has no ads), append each
  ad's `newsAdItem` right after its post's item, keep `positions`, `firstUnreadItemIndex` and every post count over
  posts only, and keep the last placements' anchors for `markAdShown` (`newsShownAdAnchors`). For you keeps its
  interests-block separator rule (`aboveInterests`). `reloadFeed` (both) and Added's `beginJump` clear the shown
  anchors with the rows they replace. A new ads state reports `updated?(true)` in For you (its `insertsAbove` pass
  keeps what is on screen, `.preserveVisibleContent`) and `updated?(false)` in Added (its passes already keep the
  visible content), so an ad arriving in a slot on screen goes in without moving the rows above it.
- [ ] **Step 2: Screen.** `adActions` for both segments, each removing from its own binding; `reportAdViews` reads
  the list shown (`forYouList` or `addedList` by `selectedSegment`) and calls that binding's `markAdShown` and
  `markAdAsSeen` (not the fixture); Added's list passes `adActions` in its environment.
- [ ] **Step 3: Docs.** Rewrite the News guide's "Sponsored posts" for layer 236: the context, the placement rules
  (shown ads pinned, newer answers replacing unshown ones), when each feed asks, the fixture as a fallback.
- [ ] **Step 4: Verify.** BUILD → `Build completed successfully`; TEST NewsFeedSupportTests passes. On the granted
  sim (`3A36B4F5-C2D0-41AA-8203-E46EA58CD43D`, whole-`.app` copy and the md5 check from the root `CLAUDE.md`), launch
  with `SIMCTL_CHILD_TG_NEWS_DEBUG_ADS=1`: the fixture ad shows after For you's second post and Added's second post;
  report it from its menu and it leaves. Then without the variable: if the account gets ads, both feeds show them with
  the sponsor's photo as the avatar (the synthetic sponsor has no access hash: the avatar must load through
  `.standalone`), and the app log shows one `feed.getSponsoredMessages` per feed at the first open; if it gets none,
  say so — the real path is then unverified on screen.
- [ ] **Step 5: Commit** the five files: `git commit -m "News: the server's ads in For you and Added"`.
