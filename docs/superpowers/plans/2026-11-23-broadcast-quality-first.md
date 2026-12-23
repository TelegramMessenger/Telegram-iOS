# Broadcast video quality first — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or
> superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** The broadcast player requests each tile (and a stream) at the quality the screen asks for, steps a tile down
one level only on evidence that its parts arrive too late, and steps back up after on-time runs with back-off.

**Architecture:** `BroadcastPlaybackController` keeps a per-endpoint cap (starts at the ceiling) instead of choosing
levels from a bandwidth estimate; hls.js's estimate-based abandon is replaced by a late-part rule; the controller stops
writing to the shared `HLSBandwidthStore`. The lab gains a server-wait link, a quality metric and a quality gate.

**Tech Stack:** Swift (Foundation-only `BroadcastPlayback`), XCTest host tests (`//submodules/BroadcastPlayback:BroadcastPlaybackTests`),
the lab under `submodules/BroadcastPlayback/Tests/Support/`.

**Spec:** `docs/superpowers/specs/2026-11-23-broadcast-quality-first-design.md` (read it first; this plan argues from it).

## Global Constraints

- Branch off master in a new worktree (superpowers:using-git-worktrees); never commit in the shared main checkout. Copy
  the spec and this plan into the branch and commit them with the first task.
- `BroadcastPlayback` stays Foundation-only. Host tests: `./build-input/bazel-9.2.0-darwin-arm64 test
  //submodules/BroadcastPlayback:BroadcastPlaybackTests --test_output=errors` (~70-100 s, mostly the lab); one class:
  `--test_filter=<Class>` (one test: `<Class>/<test>`).
- Read `submodules/BroadcastPlayback/CLAUDE.md` before touching the controller; its environment contract (whole
  responses, answers may come synchronously, one thread) holds.
- Tests first for every behaviour; each task's test is shown failing before its code exists.
- Commit messages end with `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`. Never push.
- The app build (`Make.py build`) must pass after Task 2 (callers change); no release build needed.

## Review Focus

1. A tile at its ceiling on a link whose answers wait 0.3-1.2 s (good bandwidth): it must not step down on wait jitter
   alone (stepping down cannot help: the lower level waits as long). Pinned by gate 3 on `wifi-server-wait` (Task 5).
2. One slow answer must cost at most one level (replacement exempt, stall not counted twice, 2 s cooldown). Task 3's
   cascade test.
3. A server NotReady burst (the lab's events) must not step tiles down; a level refused for good must. Task 3.
4. A raised ceiling (the tiles swap) re-fetches at the new ceiling as today and resets the tile's cap. Task 2/5.
5. The listener session and the stream player still build (the store parameter is gone). Task 2's app build.

---

### Task 1: The lab sees the device: a server wait, a quality metric

**Files:**
- Modify: `submodules/BroadcastPlayback/Tests/Support/PartLink.swift` (per-request wait), `LabProfiles.swift`
  (`wifiServerWait`, outside `all`), `SimulatedBroadcastServer.swift` (`audioPartBytes` init parameter, default 12 300),
  `BroadcastLab.swift` (`run(…, audioPartBytes:)`, the server-wait cell set, `video.atCeilingShare` metrics)
- Test: `submodules/BroadcastPlayback/Tests/BroadcastLabInfrastructureTests.swift` (new cases),
  `submodules/BroadcastPlayback/Tests/BroadcastQualityLabTests.swift` (new: today's numbers, printed, no gate yet)

**Interfaces:**
- Produces: `LabProfile.serverWait: ((Int) -> Double)?` (request index → seconds, deterministic), `LabProfiles.wifiServerWait`,
  `BroadcastLab.serverWaitCells: [LabCell]` (tiles and unified, none and events), metric keys
  `video.tiles.atCeilingShare` and `video.unified.atCeilingShare` (0…1).

- [ ] **Step 1: Failing infrastructure tests.** `testServerWaitIsDeterministicAndCalibrated`: drawing 1 000 waits gives
  the same sequence twice, median within 0.40-0.50 s, p90 within 0.8-1.0 s, max ≤ 1.6 s. `testAWaitingResponseStartsAfterItsWait`:
  with `serverWait` constant 0.5 s and 50 Mbit/s, `transfer(bytes: 12_300, sentAt: 0)` begins at 0.5 s (plus the
  round trip). `testTheQualityMetricCountsPlayedPartsAtTheirCeiling`: a hand-built `LabEnvironment` record (two
  segments played, one video part at ceiling, one below) gives 0.5.
- [ ] **Step 2:** run them: FAIL (symbols missing). Write the code: the wait sits before the response's bytes and
  applies to every answer (data, NotReady, errors); the generator is a seeded LCG or SplitMix64 mapped through
  a lognormal fitted to the targets (median 0.45 s, p90 0.9 s, clamp 0.25-1.6 s). Metric: for each played segment, its
  latest delivery; per video part, compare its quality with the tile's ceiling at the play time (tiles: initial until
  `tilesSwapTime`, swapped after; stream: full); skip the first 3 s and ±1 s around the swap.
- [ ] **Step 3: Calibrate.** `BroadcastQualityLabTests.testServerWaitCellsMatchTheDevice`: run `tiles-wifi-server-wait-none`
  with today's controller, collect the charged segment busy times (`controller.samples` via `inspect`, or a new
  environment counter) and the TTFB estimate: p50 within 758 ms ±15%, p90 within 1116 ms ±15%, TTFB 0.3-0.45 s. Tune
  the distribution until it holds. Print, don't gate, `atCeilingShare` for wifi, lte and the server-wait cells (today's
  controller: expect server-wait tiles near 0.33 — the reproduction).
- [ ] **Step 4:** the whole suite passes (the new cells are not in `cells`, so the calibration against
  `BroadcastEngineBaseline` and gate 1 are untouched). Commit (with the spec and this plan): "BroadcastPlayback lab: a
  server wait as the device sees it, and the share of video played at its ceiling".

### Task 2: Levels from the cap, not the estimate

**Files:**
- Modify: `submodules/BroadcastPlayback/Sources/BroadcastPlaybackController.swift`, `BroadcastListenerSession.swift`,
  `submodules/TelegramCallsUI/Sources/GroupCallStreamPlayer.swift`, `Tests/BroadcastRunner/Sources/RunnerRun.swift`,
  `Tests/BroadcastRunner/Sources/RunnerSelfCheck.swift`, lab and test call sites
- Test: `submodules/BroadcastPlayback/Tests/BroadcastControllerQualityTests.swift` (rewrite the estimate cases)

**Interfaces:**
- Produces: `private var caps: [String: BroadcastQuality]`, `private func level(for channel: BroadcastVideoChannelRequest) -> BroadcastQuality`
  (`max(floor, min(ceiling, caps[id] ?? ceiling))`), `func cap(endpointId: String) -> BroadcastQuality?` (internal, for
  tests), `private func resetCaps()` (start, rejoin, resync, network class change). `BroadcastPlaybackController.init`
  and `BroadcastListenerSession.init` lose `bandwidthStore:`.

- [ ] **Step 1: Failing tests.** `testEveryTileStartsAtItsCeilingWhateverTheEstimate`: a store seeded at 50 kbit/s
  (`store(bitsPerSecond:)`) and tiles thumbnail/medium/full: the first segment with a mapping requests each at its
  ceiling. `testASegmentsVideoIsIssuedHighestCeilingFirst`: `env.pendingRequests` order for that segment is full,
  medium, thumbnail. `testTheControllerWritesNoSamples`: with a network class unique to the test
  (`HLSNetworkClass("broadcast-no-samples")`, set before start), after ten segments of data
  `HLSBandwidthStore.shared.estimator(for:)` that class is still nil. `testARaisedCeilingResetsTheTilesCap`: cap set below (via Task 3 later; here via
  a test hook or after a network-class reset) → raise → re-fetch at the new ceiling.
- [ ] **Step 2:** FAIL. Implement: `requestSegment` and `currentQuality(for:)` use `level(for:)`; `raise` re-fetches at
  the new ceiling and sets `caps[id] = ceiling`; the segment's video loads are issued sorted by ceiling descending, then
  endpoint id; remove `chooseQualities`, `BroadcastQualityChooser` (and `BroadcastQualityChooserTests`), the bandwidth
  sampling (`takeSample`, `sample(_:)`, store tokens, `charged`), and `levelBitrates` if nothing reads it after Task 3
  (keep until Task 3 decides). The TTFB estimator stays (its sampling on idle-link NotReady/error answers is unchanged).
  The abandon check is disabled in this task (Task 3 replaces it) — note it in the commit.
- [ ] **Step 3:** suite: the lab gates may fail on slow links until Task 3 (no step-down yet): run only the controller
  test classes here (`--test_filter=BroadcastController`); app build `Make.py build --configuration=debug_sim_arm64`
  passes. Commit: "BroadcastPlayback: tiles at the requested quality; no estimate-driven choice".

### Task 3: Step down on evidence

**Files:** Modify `BroadcastPlaybackController.swift`. Test: `BroadcastControllerQualityTests.swift`.

**Interfaces:**
- Produces: `Configuration.lateMarginSeconds = 0.25`, `Configuration.stepDownCooldownSeconds = 2.0`,
  `Configuration.refusedLevelSeconds = 2.0`; `PartLoad.isReplacement: Bool`, `PartLoad.firstNotReadyTime: Double?`;
  `private func stepDown(_ endpointId: String, reason: String)` (one level, honours the cooldown, logs
  `broadcast: <id> down to <level>: <reason>`, re-requests later in-flight parts above the new cap).

- [ ] **Step 1: Failing tests** (scripted environment, listener unless named):
  - `testALatePartIsReplacedOneLevelLower`: playing, a full part in flight for > 2× TTFB with buffered ahead ≤ TTFB +
    0.25 s → cancelled, re-requested at medium, `cap == .medium`, one log line.
  - `testOneSlowAnswerCostsOneLevel`: same, then the medium replacement also late and a stall follows → cap stays
    medium (replacement exempt, stall not counted again, cooldown).
  - `testAWaitAloneIsNotLate`: buffer low but the part in flight for less than 2× TTFB → no step-down.
  - `testNotReadyIsNotEvidence`: the part answers NotReady repeatedly for 1.5 s (between retries, no request in
    flight) while the buffer drains → no step-down.
  - `testALevelRefusedForTwoSecondsStepsDown`: the segment's audio has data, its full part only NotReady for 2 s →
    medium.
  - `testAStallWaitingOnVideoStepsThatTile`: the timeline stalls with the next segment's audio done and one tile's part
    in flight (not a replacement) → that tile down one level, others unchanged.
  - `testAStreamStepsDownOnlyOnALatePart` (unified): a player stall (`updatePlayback(isPlaying: false)`) with the part
    in flight → no step-down; the late-part case → medium.
  - `testLaterSegmentsFollowTheCap`: the next segment's full part in flight when the cap drops → re-requested at medium.
- [ ] **Step 2:** FAIL. Implement in the poll that replaces `checkAbandon` (same timer): only in `.playing`; candidates
  are video/unified loads above their floor with a request in flight (`task != nil`), not `isReplacement`, tile not in
  cooldown; late when `now - issueTime > 2 × ttfb.estimate` and the time until the segment is needed (`bufferedAhead +
  index × 1 s` for the index-th loading segment) ≤ `ttfb.estimate + lateMarginSeconds`. Refused level: in the same
  poll, `firstNotReadyTime` set (on the first NotReady, cleared on data) and older than `refusedLevelSeconds` while the
  segment's audio (listener) or a later segment's part (unified) has data. Stall rule: in the timeline's `.stall` case
  (listener only), for `loading.first` with its primary done. Audio never. Remove `HLSAbr.abandonDecision` use and
  `levelBitrates` if now unread.
- [ ] **Step 3:** the controller classes pass; run the lab and record (not gate) `tiles-3g-none`, `tiles-step-down-none`
  stall counts against the old engine. Commit: "BroadcastPlayback: a tile steps down one level when its part is late".

### Task 4: Step back up, with back-off

**Files:** Modify `BroadcastPlaybackController.swift`. Test: `BroadcastControllerQualityTests.swift`.

**Interfaces:**
- Produces: `Configuration.stepUpSegments = 4`, `Configuration.maxStepUpSegments = 64`; `private var onTimeRun: [String: Int]`,
  `private var requiredRun: [String: Int]`, `private var lastStepUp: [String: (level: BroadcastQuality, segmentsSince: Int)]`;
  log `broadcast: <id> up to <level>: <n> segments on time` and `… waits <n> segments before trying <level> again`.

- [ ] **Step 1: Failing tests:** `testFourOnTimeSegmentsStepUpOneLevel` (on time = the segment completes with at least
  the start buffer ahead; one tile per step, highest ceiling first); `testAFailedStepUpDoublesTheWait` (a step-down
  within 4 segments of a step-up → the next needs 8, then 16, capped at 64); `testAStepUpThatHoldsResetsTheWait`;
  `testCapsAndWaitsResetOnRejoinResyncAndNetworkClass`.
- [ ] **Step 2:** FAIL; implement in segment completion (where `sample(_:)` used to run). Commit: "BroadcastPlayback: a
  stepped-down tile tries its level again after on-time segments, less often after each failure".

### Task 5: The gates, the baseline, the guide

**Files:** Modify `Tests/BroadcastLabTests.swift`, `Tests/Support/BroadcastLabBaseline.swift` (re-recorded),
`Tests/BroadcastQualityLabTests.swift` (gate 3), `submodules/BroadcastPlayback/CLAUDE.md` (the Quality, Sampling and
Abandon sections become the new rules), `submodules/TelegramVoip/CLAUDE.md` ("sharing HLSBandwidthStore's estimate"
goes).

- [ ] **Step 1: Gate 3 (failing on master's policy, now expected green):** `testGoodLinksPlayVideoAtTheRequestedQuality`:
  `video.*.atCeilingShare` median ≥ 0.95 on tiles/unified × wifi, lte, wifi-server-wait, none and events. If
  wifi-server-wait fails because tiles step down on wait jitter, tune `lateMarginSeconds` (0.15-0.5) and the "in
  flight > 2× TTFB" factor before anything else (Review Focus 1); record the numbers in the commit.
- [ ] **Step 2: Gates 1 and 2:** run `testTheControllerIsNoWorseThanTheLegacyModelInAnyCell` and
  `testTilesOnSlowLinksStallLessThanTheLegacyModel`. If gate 2 fails after tuning `stepUpSegments` (2-8) and
  `maxStepUpSegments` (32-128), change it to "no more stalls than the old engine" (`XCTAssertLessThanOrEqual`), with a
  comment citing the spec; say so in the commit.
- [ ] **Step 3: Re-record the baseline** (`testBaselineTable` prints it; follow how `BroadcastLabBaseline.swift` was
  made, its header says); the commit message carries the before/after table for every cell (stalls, latency, start,
  `atCeilingShare`). `testNoCellIsWorseThanTheLabBaseline` then passes by construction: check the table by eye for any
  cell worse than before beyond the slow links the owner accepted.
- [ ] **Step 4:** whole `BroadcastPlaybackTests` green; `//Tests/BroadcastRunner/...` green; app build passes. Guides
  updated (rules with code anchors, no history). Commit: "BroadcastPlayback: quality gate, re-recorded baseline, the
  quality rules in the guide".

### Task 6: Device check (with the owner)

- [ ] `debug_arm64` build of the branch, installed on the owner's iPhone with their go-ahead; log streamed
  (`TG_LOG_TO_CONSOLE=1`). A voice chat stream with video on Wi-Fi: every tile reaches its ceiling within seconds, no
  `down to` lines in a minute. With Network Link Conditioner at 3G: `down to` after at most a brief stall, settles,
  `waits … before trying` grows. Record both in the commit or the branch's notes; then ask the owner where it lands
  (merge into master locally, push, or a merge request).
