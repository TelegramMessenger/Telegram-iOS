# News Preload Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** News's feeds hold every server request until News is first shown, and News is then preloaded as a tab
neighbour, so the first swipe into News no longer builds its rows mid-drag.

**Architecture:** A small hold type in TelegramCore (`FeedRequestHold`) keeps the requests a feed context is asked for
while held and runs them, in order, when released. `ForYouFeedContext` and the server source of `AddedFeedContext` gate
every request entry point on it. The engine's factories take `requestsHeld`. The interests refresh splits from the
cached interests. News creates both feeds held and releases them, the interests refresh and the event outbox at its
first `NewsScreenNode.didAppear()`. Then `NewsScreen` stops opting out of the tab bar's neighbour preload.

**Tech Stack:** Swift, SwiftSignalKit, TelegramCore (Postbox, MTProto), Bazel via `Make.py`, XCTest
(`TelegramCoreTests`).

**Spec:** `docs/superpowers/specs/2026-11-26-news-preload-design.md`

## Global Constraints

- TelegramCore's public API changes in place: no overload, default or accessor is kept beside the old shape
  (CLAUDE.md, Postbox refactor rule 10). News is the only caller of every changed entry point.
- TelegramCore never imports UIKit/Display.
- Feed code stays inside its existing `#if TELEGRAM_NEWS_FEED_API` regions where it already is. `FeedRequestHold` has
  no API dependency and needs no condition.
- No server request from a News that has not been shown. "Shown" is `NewsScreenNode.didAppear()`, reached through
  `NewsScreen.appearNodeIfShown`; a swipe that only peeks does not reach it.
- Warnings are errors in almost every BUILD: no unused variables, no dead `is`/`as?`.
- Swift 6.4 miscompile: never a closure literal stored in a local `let` with a `[weak x]` capture that also captures a
  mutable local and is only called directly. The kept requests here are stored, escaping closures, which is fine.
- Simulator: install only on the agent sim `3A36B4F5-C2D0-41AA-8203-E46EA58CD43D` (whole-`.app` copy, CLAUDE.md). Its
  account is real: no full swipes on chat rows, no taps on a group's video chat button.
- Build (from the worktree root):
  `source ~/.zshrc 2>/dev/null; python3 build-system/Make/Make.py --overrideXcodeVersion --cacheDir ~/telegram-bazel-cache build --continueOnError --configurationPath build-system/appstore-configuration.json --gitCodesigningRepository git@gitlab.com:peter-iakovlev/fastlanematch.git --gitCodesigningType development --gitCodesigningUseCurrent --buildNumber=1 --configuration=debug_sim_arm64`.
  It passed when the log has `Build completed successfully`.
- Test: the same prefix with `test` instead of `build ... --configuration=...`, and
  `--target //submodules/TelegramCore:TelegramCoreTests`.

## Review Focus

1. **A cached list too short to fill the screen.** While preloaded, its bottom edge asks For you to load more (and
   Added's edges ask for older or newer posts). Expected: nothing is sent, and the request runs when News is first
   shown, so the list does not sit at its bottom with nothing loading. Pinned by `testHeldKeepsRequestsUntilRelease`
   (Task 1) and the gate check in Task 2.
2. **A tap on News before its caches are read** (a slow database: `ready` times out after 0.5 s). The release comes
   before the cache read's own request. Expected: that request runs at once, unkept. Pinned by
   `testRequestAfterReleaseRunsAtOnce` (Task 1).
3. **A request whose completion asks for another.** For example, a kept initial load answering synchronously, or a
   kept request that calls another gated method while the release runs. Expected: the second request runs at once,
   not kept forever. Pinned by `testRequestAskedWhileReleasingRunsAtOnce` (Task 1).
4. **The open's own requests right after the release.** `didAppear()` calls `added.feed.revalidate()` and
   `forYou.refreshOnOpen()` just after the released initial loads start. Expected: no second `getFeed` and no refresh
   racing For you's first load. Pinned by `testRevalidationWaitsForTheInitialLoad` (Task 2) and the existing
   `NewsForYouOpenRefreshTests` (`.firstLoad`, `.wait`).
5. **A swipe that peeks at News and goes back.** Expected: no request, no event, no read. Checked on the simulator
   from the app log (Task 4).

---

### Task 1: `FeedRequestHold`

**Files:**
- Create: `submodules/TelegramCore/Sources/TelegramEngine/Feed/FeedRequestHold.swift`
- Create: `submodules/TelegramCore/Tests/FeedRequestHoldTests.swift`

**Interfaces:**
- Produces (internal to TelegramCore, used on the owning context's queue only):
  ```swift
  /// The server requests a feed context is asked for while held (News loaded before it is shown), kept to run when
  /// the hold ends.
  final class FeedRequestHold {
      init(isHeld: Bool)
      private(set) var isHeld: Bool
      /// While held: keeps `request` and answers true, and the caller returns. Otherwise answers false.
      func keepIfHeld(_ request: @escaping () -> Void) -> Bool
      /// Ends the hold, then runs the kept requests in the order they were asked for. Later calls do nothing.
      func release()
  }
  ```

- [ ] **Step 1: Prepare the worktree for building** (once per worktree: `project_worktree_submodules_build`,
  `project_worktree_buildinput_missing` in memory).
  - Clone each submodule from the main checkout's `.git/modules/<name>`. tinyasr and tinylid have none there:
    clone them from the main checkout's working directories. A gitlink the main checkout lacks (tgcalls, webrtc)
    is fetched from `.claude/worktrees/opus-dred`.
  - Check out every recorded commit.
  - Copy `build-input/configuration-repository`, symlink `build-input/bazel-9.2.0-darwin-arm64`, and add
    `bazel-news-preload` to `.git/info/exclude`.
  - Check: `git submodule status | grep -E '^[-+U]'` prints nothing, and `git status --short` is clean.

- [ ] **Step 2: Write the failing tests** in `FeedRequestHoldTests.swift` (`@testable import TelegramCore`, as
  `FeedEntryGroupingTests`):
  - `testUnheldKeepsNothing`: `FeedRequestHold(isHeld: false).keepIfHeld { ran = true }` returns false, and `ran` stays
    false (the caller runs the request itself).
  - `testHeldKeepsRequestsUntilRelease`: held; keep requests appending 1 then 2 to `order`; both `keepIfHeld` return
    true and `order == []`; after `release()`, `order == [1, 2]` and `isHeld == false`.
  - `testReleaseRunsKeptRequestsOnce`: held; one kept request counts runs; `release()` twice; count `== 1`.
  - `testRequestAfterReleaseRunsAtOnce`: held, `release()`, then `keepIfHeld {}` returns false.
  - `testRequestAskedWhileReleasingRunsAtOnce`: held; the kept request calls `keepIfHeld` for a second request and
    stores its answer; after `release()` that answer is false.

- [ ] **Step 3: Run them to see them fail.** Run the Global Constraints test command. Expected: the test target fails
  to compile with `cannot find 'FeedRequestHold' in scope`.

- [ ] **Step 4: Implement `FeedRequestHold`** in `FeedRequestHold.swift`. Set `isHeld = false` before running the
  kept requests (test 5), and empty the kept list before running it (test 3).

- [ ] **Step 5: Run the tests.** Same command. Expected: `TelegramCoreTests PASSED`, and the five new tests in the
  test log with 0 failures.

- [ ] **Step 6: Commit** `FeedRequestHold.swift` and `FeedRequestHoldTests.swift`:
  `TelegramCore: FeedRequestHold, requests a feed keeps until it is released`.

### Task 2: The feeds hold their requests; News releases them when first shown

**Files:**
- Modify: `submodules/TelegramCore/Sources/TelegramEngine/Feed/ForYouFeedContext.swift` (`ForYouFeedContextImpl`, `ForYouFeedContext`)
- Modify: `submodules/TelegramCore/Sources/TelegramEngine/Feed/AddedFeedContext.swift` (`AddedFeedContextSource`, `AddedFeedContextImpl`, `fetchAddedFeedPage`, `AddedFeedContext`)
- Modify: `submodules/TelegramCore/Sources/TelegramEngine/Feed/LocalChannelsFeedContext.swift` (`LocalChannelsFeedContextImpl`)
- Modify: `submodules/TelegramCore/Sources/TelegramEngine/Feed/FeedInterests.swift` (`_internal_feedInterestCategories`)
- Modify: `submodules/TelegramCore/Sources/TelegramEngine/Feed/TelegramEngineFeed.swift` (factories, interests)
- Modify: `submodules/TelegramUI/Components/News/NewsScreen/Sources/NewsForYouFeedBinding.swift`, `NewsAddedFeedBinding.swift`, `NewsScreenNode.swift`
- Test: `submodules/TelegramCore/Tests/FeedEntryGroupingTests.swift`

**Interfaces:**
- Consumes: `FeedRequestHold` (Task 1).
- Produces:
  - `TelegramEngine.Feed.forYouFeedContext(requestsHeld: Bool) -> ForYouFeedContext`
  - `TelegramEngine.Feed.addedFeedContext(filterId: Int32, source: AddedFeedSource, requestsHeld: Bool) -> AddedFeedContext`
  - `ForYouFeedContext.releaseRequests()`, `AddedFeedContext.releaseRequests()` (public; they forward to the impl on its queue)
  - `AddedFeedContextSource.releaseRequests()` (protocol requirement)
  - `TelegramEngine.Feed.interestCategories() -> Signal<EngineInterestCategories?, NoError>`: the cached value only,
    no refresh.
  - `TelegramEngine.Feed.refreshInterestCategories() -> Signal<Never, NoError>`: the refresh, which was part of
    `interestCategories()` until now (`_internal_refreshFeedInterestCategories`).
  - `NewsForYouFeedBinding.releaseRequests()`, `NewsAddedFeedBinding.releaseRequests()`

- [ ] **Step 1: Pin the rule the open relies on.** Add `testRevalidationWaitsForTheInitialLoad` to
  `FeedEntryGroupingTests`:
  `addedFeedRevalidation(hasEntries: false, isLoadingInitial: true, hasNewer: false) == .none` and
  `addedFeedRevalidation(hasEntries: true, isLoadingInitial: true, hasNewer: false) == .none`. These pass already: the
  test pins that `didAppear()`'s `revalidate()` sends nothing while the released initial load runs.

- [ ] **Step 2: Hold For you's requests.**
  - `ForYouFeedContextImpl.init(queue:account:requestsHeld:)` keeps a `FeedRequestHold(isHeld: requestsHeld)`.
  - `loadMore()` and `refresh()` each begin with `if self.hold.keepIfHeld({ [weak self] in self?.<same call>() }) { return }`.
    The cache read's empty-cache `loadMore()` goes through that gate unchanged.
  - `func releaseRequests()` calls `hold.release()`.
  - The public `ForYouFeedContext` gets `init(account:requestsHeld:)` and `releaseRequests()`.

- [ ] **Step 3: Hold Added's server requests.**
  - `AddedFeedContextImpl.init(queue:account:filterId:requestsHeld:)` keeps a `FeedRequestHold`.
  - Gate the seven protocol entry points the same way (`loadInitial`, `loadNewer(force:)`, `loadOlder`,
    `jumpToNewest(completion:)`, `revalidate`, `markRead(upTo:)`, `markAllRead`). Each kept closure repeats its call
    with the same arguments.
  - `releaseRequests()` releases the hold.
  - `LocalChannelsFeedContextImpl.releaseRequests()` does nothing. Comment: built on the device, it makes no server
    request.
  - `AddedFeedContext.init(account:filterId:source:requestsHeld:)` passes the flag to the server source, and
    `releaseRequests()` forwards to the source.
  - `fetchAddedFeedPage` logs each page as For you does:
    `Logger.shared.log("AddedFeed", "getFeed(limit: \(limit)): \(n) entries")`, and the error description on failure.
    Task 4 needs this to see Added's requests.

- [ ] **Step 4: Check that no request escapes the gates.** Run
  `grep -n "account.network.request\|fetchAddedFeedPage(\|fetchForYouBatch(\|refreshNewestKnown()" submodules/TelegramCore/Sources/TelegramEngine/Feed/{ForYouFeedContext,AddedFeedContext}.swift`.
  Expected: every call site is inside a gated method or a private helper reached only from one. The search helper
  (`feed.getForYou` with a query) is called only by News's search and is exempt. Write the result in the commit
  message.

- [ ] **Step 5: Split the interests.**
  - `_internal_feedInterestCategories` returns the cached view only.
  - `TelegramEngine.Feed.refreshInterestCategories()` returns `_internal_refreshFeedInterestCategories(account:)`.

- [ ] **Step 6: News creates the feeds held and releases them once.**
  - Both bindings pass `requestsHeld: true`.
  - `NewsForYouFeedBinding.releaseRequests()` calls `feed.releaseRequests()` and starts
    `engine.feed.refreshInterestCategories()` into a new `interestsRefreshDisposable`, disposed in `deinit`.
  - `NewsAddedFeedBinding.releaseRequests()` calls `feed.releaseRequests()`.
  - `NewsScreenNode`:
    - Remove `resumeEventReporting()` from `init`, and its comment.
    - Add `private var didReleaseRequests = false`.
    - `didAppear()` starts with the release when not done yet: both bindings' `releaseRequests()`, then
      `context.engine.feed.resumeEventReporting()` with the moved comment. Then the existing body, so `revalidate()`
      and `refreshOnOpen()` follow the release.

- [ ] **Step 7: Build.** Run the Global Constraints build command. Expected: `Build completed successfully`.

- [ ] **Step 8: Run the tests.** The `TelegramCoreTests` command. Expected: `PASSED`, including
  `testRevalidationWaitsForTheInitialLoad` and Task 1's tests.

- [ ] **Step 9: Commit** the TelegramCore and News files and the test:
  `News: the feeds hold their server requests until News is first shown`, with Step 4's result.

### Task 3: Preload News as a tab neighbour

**Files:**
- Modify: `submodules/TelegramUI/Components/News/NewsScreen/Sources/NewsScreen.swift` (the `preloadsAsTabNeighbour` override)
- Modify: `submodules/TelegramUI/Components/News/CLAUDE.md` (the sentence "The tab bar does not load News ahead of a swipe (`preloadsAsTabNeighbour`: its feeds would start)")

**Interfaces:**
- Consumes: Task 2's held feeds; `ViewController.preloadsAsTabNeighbour` (Display, default true) and
  `TabBarControllerImpl.preloadNeighbour`.

- [ ] **Step 1: Remove the override** and its doc comment from `NewsScreen`.

- [ ] **Step 2: Update News's `CLAUDE.md`.** Replace that sentence: the tab bar loads News beside the selected tab as
  it does any tab; loading makes no server request, because both feeds are created with `requestsHeld` and News
  releases them, the interests refresh and the event outbox at its first `didAppear()`, not on a peek. In "A cached
  feed opens still", add that a preloaded News is ready before its tab is tapped.

- [ ] **Step 3: Build.** Expected: `Build completed successfully`.

- [ ] **Step 4: Commit:** `News: preloaded beside the selected tab, as Settings is`.

### Task 4: Verify on the simulator

No code. Record the results in the final report.

- [ ] **Step 1: Install.** Use a whole-`.app` copy from this worktree's `bazel-bin/Telegram/Telegram.ipa` onto
  `3A36B4F5`. That's `/tmp/claude-probe/scripts/install_wt.sh` with its `cd` pointed at this worktree; check the
  md5 it prints.

- [ ] **Step 2: Enable the app log** (`xcrun simctl openurl 3A36B4F5-C2D0-41AA-8203-E46EA58CD43D tg://settings/enable_log`,
  then relaunch). Logs are in the app group's `telegram-data/logs/app-logs/log-*.txt`
  (`xcrun simctl get_app_container … groups`). Expected: a new `log-*.txt` after the relaunch.

- [ ] **Step 3: No request before shown.**
  - Relaunch, wait 6 s on Chats (News is preloaded at about 0.6 s), and copy the newest log.
  - Expected: no `getForYou`, `getFeed`, `getInterestCategories` or `FeedEvents` `sent` lines since launch.
  - Then drag rightward 60 pt on Chats' first folder ("All") and back left 40 pt before the lift: the separate
    `axe touch --down` moves, with the reverse at the end, so it springs back.
  - Expected: still none of those lines, and Chats is selected.

- [ ] **Step 4: First swipe.** Run `/tmp/claude-probe/scripts/prof_news_swipe.sh` and parse with `tp_parse.py` and
  `tp_tree.py`.
  - Expected: no `updateForYouList` or `updateAddedList` pass with feed data (`deliverOn` → `NewsForYouFeedBinding` /
    `NewsAddedFeedBinding`) during the drag.
  - Expected: the first-move pass (`addTabSwipeNeighbour`) is close to the warm one measured before, about 33 ms.
  - The swipe ends on News.

- [ ] **Step 5: Requests after the first show.** The log after Step 4's committed swipe shows `getFeed` (Added) and
  `getInterestCategories`. It shows `getForYou` only if For you's cache was empty or the open refresh is due.

- [ ] **Step 6: Tap.** Relaunch, wait 3 s, record, tap the News tab. Expected: News shows its cached posts in its first
  frame (read from the recording's frames), with no wait.

- [ ] **Step 7: Without the preload.**
  - In a local build only, never committed, make `TelegramRootController`'s `swipesBetweenTabsDisabled` closure
    return true (as the killswitch review did). Build, install, relaunch, wait 6 s, tap News.
  - Expected: the cached feed shows, and the requests appear in the log only after the tap.
  - Revert the edit, rebuild, reinstall, and check the md5 matches Step 1's build of the committed tree.
