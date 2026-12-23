# News feed ads on layer 236 (2026-11-30)

## Intent

The server's layer 236 (the user's update of `submodules/TelegramApi/swift_scheme.tl`, 2026-11-30) serves sponsored
posts for the News feeds: `feed.getSponsoredMessages#87af16d4 flags:# for_you:flags.0?true = messages.SponsoredMessages`,
whose answer, `messages.sponsoredMessages#9aa4ce9f`, gains `first_after_posts:flags.3?int` beside `posts_between`. News
has shown sponsored posts since the design of 2026-11-27, from a debug fixture only (`TG_NEWS_DEBUG_ADS=1`,
`NewsFeedAds.swift`), because layer 235 had no feed ads. This change supports them in full: the server's ads in **For
you and Added** (the user's answer, 2026-11-30), placed where the server says, reported as the chat's ads are.

The schema update brings more than ads. The client moves to layer 236 as a whole: the layer number, the agent API
back on, and the rest compiling.

## Goals

- Both feeds show the server's ads as the existing sponsored post rows (`NewsFeedPostComponent` with `isAd`,
  `newsAdItem`): For you from `feed.getSponsoredMessages(for_you: true)`, Added from it without the flag.
- Placement follows the answer: the first ad after `first_after_posts` posts, then one every `posts_between` posts, in
  the answer's order.
- Seen, click and report work for both feeds as they do for For you's fixture today (`markAdAsSeen` when half on screen,
  `markAdAction` on a tap, the ad menu's Report and About), and a reported or hidden ad leaves the feed.
- A feed shown again within 5 minutes of its last answer shows that answer's ads at once, as a channel's ads do.
- Loading News still sends nothing: the ads request waits for the feeds' request hold.
- The client speaks layer 236: `Serialization.currentLayer()` 236, every changed constructor handled.

## Non-goals

- Ads in News search results.
- Requesting more ads when a feed scrolls past the last one: the answer is the feed's supply until its next request.
- `start_delay` and `between_delay` (the video player's ad timing) are read and ignored.
- SIM binding (`account.*SimBind*`, `updateSimBindState`, `authorization.sim_bind_primary`) and wallet staking
  (`wallet.getStakingInfo`, `wallet.stake`, `wallet.unstake`, `walletTransactionPeerStaking`): compile only, no feature.
  A staking transaction shows as the wallet shows a transaction it does not know.
- Remove Ads in the ad menu (the chat's ad menu without it, as on 2026-11-27).

## Anti-goals

- An ad must never cost the feed: a failed, refused or slow ads request leaves the feed exactly as it is without ads,
  never an error row, a retry loop or a held refresh.
- An ad on screen must not vanish or jump because a newer answer arrived (a refresh's, a cache's replacement).
- An ad must not be counted as a post by anything that counts posts: read metrics, the read mark and first unread
  position (Added), the New posts pills, feed events, the feedback flow, `afterPosts`-style indices.
- No request while News is only preloaded beside the selected tab.

## Constraints

- **Only TelegramCore imports TelegramApi** (`submodules/TelegramApi/CLAUDE.md`): the request, its parse and its cache
  live in TelegramCore; the app sees engine types and `EngineMessage`s.
- **Parked APIs** (`submodules/TelegramApi/CLAUDE.md`, "Parking an API"): the ads request is part of the news feed API,
  so it sits behind `TELEGRAM_NEWS_FEED_API`, whose `#else` answers with no ads.
- Warnings are errors in nearly every module; an `#if` body is not type-checked when inactive.
- The feeds' request hold: `FeedRequestHold`, released by the first `NewsScreenNode.didAppear()` (and the tab's menu).
- The channel ads' parse (`AdMessagesHistoryContextImpl` in `TelegramEngine/Messages/AdMessages.swift`) is the
  reference for turning a `sponsoredMessage` into an ad: keep the two in step by sharing it, not copying it.

## Approaches

Three were considered (2026-11-30):

- **A. A feed ads context in TelegramCore (chosen by the user).** A small context per feed next to the feed contexts:
  requests through the feed's hold, parses with the channel ads' parser (extracted so both use it), caches the last
  answer for 5 minutes, and publishes the ads; News's lists place them. The feed contexts stay untouched; testable in
  TelegramCoreTests against the mock server.
- B. Ads inside `ForYouFeedContext` and `AddedFeedContext`, fetched with each load and refresh and stored with the
  snapshot. Ads and posts always arrive together, but an unrelated request joins two complicated state machines
  (windows, jumps, holds), and its failure must never fail the feed.
- C. App-side only, a thin engine call with no cache. Least code, but a cached feed opens without ads and they pop in
  a moment later, and every open requests again.

## The design

### Layer 236

- `Serialization.currentLayer()` returns 236.
- **The agent API comes back**: its entries are identical to those parked on 2026-11-27 (`bdcde679c7`), so its
  condition `TELEGRAM_AGENT_API` returns in its four places (TelegramCore's and its tests' `copts`, and both
  `Package.swift` targets), as "Parking an API" describes. That brings back the agent bot's provider rows, the composer's
  model chip and the title's model name behind `agentApiIsAvailable`.
- New constructors with no feature compile: `walletTransactionPeerStaking` gets a case wherever TelegramCore switches
  over `WalletTransactionPeer` exhaustively, mapped as the wallet maps a peer it cannot show; `updateSimBindState` is
  left to the update interpreter's default (not decoded).
- Docs follow: the root `CLAUDE.md` (the TelegramApi line names the layer and the agent's state), TelegramApi's
  "Parking an API" (all four on at layer 236), the News guide's "Sponsored posts".
- `generate-swiftpm.sh` is run so the SwiftPM copy matches.

### The context (TelegramCore, `TelegramEngine/Feed/`)

`FeedSponsoredMessagesContext`, one per feed, made by `TelegramEngine.Feed.sponsoredMessagesContext(feed:
requestsHeld:)` with `feed` `.forYou` or `.added` (an engine enum; Added's request carries no filter id, as the
schema has none).

- **State**: `firstAfterPosts: Int32?`, `postsBetween: Int32?`, `messages: [EngineMessage]` (each with an
  `AdMessageAttribute`), and a generation that rises with each answer applied. Published as a signal, like
  `AdMessagesHistoryContext.state`.
- **Requests**: `refresh()` asks for the feed's ads; the first refresh happens when the hold is released (the context is
  made held, as the feed contexts are, and `releaseRequests()` releases it). **While held it publishes nothing**, not even
  its cache: News is built beside the selected tab soon after launch and lives for the session, so a cache published
  then would be placed into rows nobody sees for hours. A refresh while a request is in flight does nothing (For you's
  first open releases the hold and starts its open refresh in one turn: one request, not two). A failure or `sponsoredMessagesEmpty` publishes no ads for that answer (an error is not retried by the
  context; the next refresh asks again).
- **Parse**: the `sponsoredMessage` → ad conversion now in `AdMessagesHistoryContextImpl` (its `CachedMessage` and
  `toMessage`) is extracted into a shared internal function both contexts use. A feed ad's message differs from a
  channel ad's in three ways, because the feed draws the sponsor as a post's channel:
  - its author is the sponsor (`title`, `color`), with the ad's `photo` as the author's photo (the avatar), not as the
    message's media;
  - its media is the ad's `media` (the post's picture or video), or none;
  - each ad in an answer has its own message id (the Local namespace, distinct ids), since News keeps per-message state
    (spoiler reveals, the expanded bubble's caches) and two ads on screen at once must not share one.
  The builder checks that the sponsor's photo loads as an avatar: the synthetic sponsor peer has no access hash, so the
  avatar must fetch through the photo's own reference rather than the peer's.
- **Cache**: the last answer per feed in the item cache (a new `CachedItemCollection` id, keyed by the feed), with its
  time, as `AdMessagesHistoryContextImpl.CachedState` keeps a channel's. Its age is judged when the hold is released:
  an answer cached under 5 minutes before publishes at once, then the context's request goes out and its answer
  replaces it (Placement: only ads not yet shown are replaced).
- **Remove**: `remove(opaqueId:)` drops an ad from the state and the cache (as the channel context's does). The engine's
  `markAdAsSeen`, `markAdAction` and `reportAdMessage` are used unchanged (they take only the opaque id).
- **Parked**: without `TELEGRAM_NEWS_FEED_API` the request is not compiled and every refresh publishes no ads.

### Placement (NewsFeedSupport, a pure function with tests)

Both lists place ads with one function over the list's post identities in order, the ads in the answer's order, the
answer's two numbers and the placements already made:

- **Slots**: the first after `first_after_posts` posts (counted from the list's first post row), then every
  `posts_between` posts. A missing `first_after_posts` is `posts_between`; a missing `posts_between` places one ad
  only. A slot past the list's last post is not filled.
- **An ad keeps its post once it has been shown.** Every pass places the current answer's ads in the slots; an ad
  that has been on screen (half visible while its list is shown and read, the rule that reports it seen) is **shown**
  and from then on stays after the post it was placed after (its anchor) for the screen's lifetime, through passes,
  posts arriving above (For you's refresh batch, Added's newer and live posts) and newer answers. If its anchor leaves
  the rows (hidden, Not Interested, a window replaced), the ad moves to the nearest post above it that has no ad, or
  leaves with the window if there is none. Ads not yet shown are not pinned: they follow the slots as posts arrive.
- **A newer answer** (a refresh, the cache replaced by the request) replaces the ads not yet shown. Shown ads that are
  no longer in it stay where they are. Slots are counted again from the top, but a new ad never comes within
  `posts_between` posts of a shown one, and an ad of the answer that is already shown is not placed twice.
- So a seen or click report always goes out for an ad of the latest answer or one the user has seen, never for an ad
  of an old answer first scrolled into view later.
- **Reload Feed** (the tab's menu) and Added's jump to the newest clear the placements with the rows they replace.
- Ads are kept out of every post count (Anti-goals): the binding builds post-index maps (Added's `positions`,
  `firstUnreadItemIndex`; For you's New posts) over posts only, then inserts the ad items.
- A `first_after_posts` of 0 is read as 1 (no ad above the first post); a `recommended` ad shows as an ad (builder's
  calls, 2026-11-30).

### When the lists ask

- **For you**: when the hold is released, then with every refresh of the feed: the open refresh
  (`refreshOnOpen`), a pull, Reload Feed.
- **Added**: when the hold is released, then with a pull, Reload Feed and a jump to the newest. Live posts and
  revalidation do not ask.

### News (app side)

- `NewsForYouFeedBinding.ads` and a matching Added list take their ads from the two contexts, replacing the fixture as
  the source. `TG_NEWS_DEBUG_ADS=1` stays as a fallback that shows the fixture only when a feed has no server ads, so
  the rows can still be checked on an account the server serves none.
- An ad that arrives while its slot is on screen goes in with the list's insertion animation, the rows above it staying
  where they are (`.preserveVisibleContent`).
- `NewsScreenNode`: `reportAdViews` reports half-visible ads of the list shown (For you or Added, read as now);
  `removeAd` and the ad menu work on either list's ads and also call the context's `remove(opaqueId:)`; the ads'
  taps (`openAd`, `openAdLink`) are unchanged.
- The News guide's "Sponsored posts" section is rewritten for real data; `NewsFeedAds.swift`'s comment drops "Layer 235
  has no feed ads".

## Testing

- TelegramCoreTests (mock server, as `NewsTelemetryMockServerTests`): the request waits for the hold; `for_you` set for
  For you only; `first_after_posts` and `posts_between` parsed; an empty or failed answer publishes no ads; a cached
  answer under 5 minutes old is published at once and one older is not; `remove` drops it from the cache.
- TelegramApi: a wire test for `feed.getSponsoredMessages` and the new `messages.sponsoredMessages` flag.
- NewsFeedSupportTests: placement (slots, anchors kept when posts arrive above, an anchor leaving, a newer answer
  replacing only unplaced ads, the spacing rule, missing numbers).
- `ParkedApiTests` with the agent back.
- The app builds; `Make.py test` for TelegramApiTests, TelegramCoreTests, NewsFeedSupportTests, and **`--suite sync`**:
  turning `TELEGRAM_AGENT_API` back on compiles the `updateAgentSettings` case in `Sources/State/Sync/UpdateInterpreter`
  and `Tests/StateSync/AgentModelIntegrationTests.swift` back in, and the root `CLAUDE.md` requires the sync suite for
  any change under `Sources/State/`.
- On screen: only if the server serves the test account ads; otherwise the debug fixture checks the rows and the
  real path is unverified on screen.

## Left to the builder

- Names (`FeedSponsoredMessagesContext`, the engine enum, the cache collection id) and file layout.
- How the extracted parser is parameterized for the two message shapes.
- How Added's binding stores placements alongside its window and jump state.
- Whether the item cache entry is Codable or PostboxCoding (the channel cache is both).
