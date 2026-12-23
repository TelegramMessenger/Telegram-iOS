# News: safe to preload, preloaded as a tab neighbour

Short design (a small change). Agreed with the user on 2026-11-26.

## Why

The first swipe from Chats into News freezes the drag for about 280 ms in the debug simulator build; a second swipe
tracks smoothly. Profiled (Time Profiler, origin/master dec0e380ff): the swipe's first move loads News (32 ms), then
its feeds' cached data arrives during the drag, and each list builds its rows synchronously: For you 57 ms, a draw pass
28 ms, Added 55 ms (Added is not even on screen). A tap pays the same before it switches, because the tab bar waits for
`NewsScreen.ready`.

The tab bar already loads the selected tab's neighbours shortly after it appears, so that a swipe finds them laid out
(`TabBarControllerImpl.preloadNeighbour`, 0.6 s after the bar appears, one tab per pass; Settings is preloaded this
way). News opts out (`NewsScreen.preloadsAsTabNeighbour = false`) because loading it starts server requests. Making
News safe to load without being shown lets it be preloaded like Settings, so its rows are built before any swipe.

## Goals

- Loading News makes **no server request** until News is first shown. It reads only what is stored on the device:
  both feeds' cached posts, their messages, the cached interests and the read state.
- News is preloaded as a tab neighbour (the override goes). The first swipe into News costs what the second does
  today: one pass at the first move, about 33 ms in the debug build, with no feed data arriving mid-drag.
- A tap on News opens it at once when it was preloaded: `ready` is already set.

## Non-goals

- Making rows cheaper. The message bubbles will be rewritten separately, in chats and News alike.
- Changing when the tab bar preloads (its 0.6 s timing, which tabs, the tab-swipe killswitch). News follows the
  same rules as Settings.

## Anti-goals (failure even if it works)

- **Any request from a News that is not shown.** This includes a request asked for by the list itself: a list
  edge's load more or older/newer, or a short cached list reaching its bottom while it is laid out.
- **A preloaded News counting as opened.** Reads, read metrics, feed events, the open refresh and analytics must not
  fire. A swipe that only peeks at News does not count either: as today, News counts as shown at
  `NewsScreenNode.didAppear()`, reached through `NewsScreen.appearNodeIfShown` on a tap or a committed swipe.
- **A News that looks or behaves differently once opened.** When the hold ends, the requests that would have run at
  load run then. Today these are Added's initial load, For you's first load if its cache is empty, the interests
  refresh and the previous run's outbox of events. A cached feed still opens still.

## What loading News starts today (origin/master)

- `AddedFeedContextImpl.init`: reads its cache, then always `loadInitial()` (`feed.getFeed`).
- `ForYouFeedContextImpl.init`: reads its cache, then `loadMore()` (`feed.getForYou`) if the cache is empty.
- `NewsForYouFeedBinding`: `engine.feed.interestCategories()` subscribes to the cached value and starts
  `_internal_refreshFeedInterestCategories` (network).
- `NewsScreenNode.init`: `engine.feed.resumeEventReporting()` sends the events a previous run left in the outbox.
- The lists' edge callbacks: For you's `loadMore()`, Added's `loadOlder()` / `loadNewer()`.
- On the device only, no change needed: `newsFeedMessages` (message lookups), `LocalChannelsFeedContextImpl` (the
  device-built Added feed: Postbox views), the read state, the account peer and the settings.

News is the only user of all four engine entry points (`forYouFeedContext`, `addedFeedContext`,
`interestCategories`, `resumeEventReporting`).

## Approaches considered

1. **Make News safe to preload, then preload it like Settings (chosen).** The feed contexts start with their requests
   held, and News releases the hold when it is first shown. The tab bar then loads News at idle after launch, and its
   rows are built off the swipe. Cost: News loads at every launch for accounts that have the tab next to the selected
   one: about 180 ms of main-thread work in the debug build, in a few passes, plus its memory.
2. **Preload only the data** (the cached posts and messages, read at launch). Nothing arrives mid-drag, but the rows
   are still built at the swipe's first move, in one ~150 ms debug pass instead of four. Rejected: the main cost stays
   in the swipe until rows are cheaper.

## Decided

- **The hold is in TelegramCore's feed contexts**, not in the callers, so nothing that asks for a request (an edge, a
  layout, a binding) can get past it. A context created held makes no request until it is released. It still reads
  its cache, pushes its state and follows its read state.
- The engine entry points change in place, following TelegramCore's rule against adding overloads.
- **News releases the hold at its first `NewsScreenNode.didAppear()`.** That releases both feed contexts and the
  interests refresh, and calls `resumeEventReporting()`, which moves there from `NewsScreenNode.init`. The release
  happens once per node; later appearances behave as today.
- With the tab-swipe killswitch set, the tab bar preloads nothing. News then loads on a tap as today and appears at
  once, so the release comes right after load, which is today's behaviour.
- `NewsScreen.preloadsAsTabNeighbour` is removed (the default is true). Its comment, News's `CLAUDE.md` ("The tab bar
  does not load News ahead of a swipe") and the tab bar's `preloadsAsTabNeighbour` doc are updated.

## Left to the builder

- What a held context does with a request asked for while held: drop it and let the release run what is needed, or
  queue it. Either way, the release must not send what the open sends anyway twice. `didAppear()` already calls
  `added.feed.revalidate()` and `forYou.refreshOnOpen()` next to the deferred `loadInitial()`.
- The shape of the held start in the API: a parameter on the factories and a `release()` (or similar) on the
  contexts, and a way to subscribe to the cached interests without the refresh, released together.
- Tests: a held context's decisions, if they can be pinned as pure functions next to the existing feed rules.

## Verification

- **First swipe:** profile the first swipe into News after launch, as for the numbers above. Expect no feed or row
  passes during the drag, and a first-move pass about the size of today's warm one.
- **No request before shown:** the app log has no `ForYouFeed` / `AddedFeed` / interests / event-report requests
  between launch and News being first shown (a tap, or a committed swipe). A swipe released back sends none; the
  requests appear right after the first real show.
- **Tap:** a tap on a preloaded News opens it at once with its cached feed.
- **No preload:** an account without the tab, and the tab-swipe killswitch forced on in a local build: News loads
  and requests on open as today.
- **Build:** the debug build, and the News and feed tests that exist.
