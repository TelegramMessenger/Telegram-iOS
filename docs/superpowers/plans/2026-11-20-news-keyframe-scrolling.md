# News Feeds on Keyframe Scrolling Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** The News feeds fly on the render server (`.keyframe`), with the header, the "new posts" pill, the floating avatars' stick line and the refresh drop recorded onto (or solved along) every flight, as chat list v2 records its header.

**Architecture:** v2's header recording moves to a shared module (`MotionBake`) that records several layer roots and, opt-in, the private `cornerRadii` (native glass's shape) and `contents`. CoreList learns an attachment display top that rides the first row, so attachments stick at the folding header's edge in its solve and in the flight tracks it bakes. News keeps its pure rules in `NewsFeedSupport` (tested) and wires the rest in `NewsFeedListView` and `NewsScreenNode`.

**Tech Stack:** Swift, UIKit, Core Animation, CoreList (`PhysicsScrollEngine`, `MotionTimeline`), Bazel (`Make.py`), xcodebuild for the CoreList demo.

**Spec:** `docs/superpowers/specs/2026-11-20-news-keyframe-scrolling-design.md`

## Global Constraints

- News is parked: verification is tests and the CoreList demo only; nothing is checked in the app.
- No switch back to `.stepped` and no stall-proof hook (the user's call, 2026-11-20).
- The header's holes for stuck avatars are removed with their code.
- v2's recording behaviour is unchanged by the move: `ChatListV2ListHostTests` and v2's model tests stay green, and v2
  opts into no new capture.
- News code has no `#if`. Pure rules go in `NewsFeedSupport` with tests (`NewsFeedSupportTests`).
- `-warnings-as-errors` in every touched module; no `import Postbox` / `.postbox` in v2 modules.
- CoreList's demo and tests build standalone (no Telegram deps); its suites and the demo run only on the test simulator
  `1E2D6B6F-63B7-410A-8A66-A4564F280971`, with `-parallel-testing-enabled NO -collect-test-diagnostics never`.
- An `ios_unit_test` needs a runner pinned to `iPhone 17` / `26.5` (as `ChatListV2ListHost/BUILD`).
- Commits end with `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`. Stage files by path. No push.

Commands used below:
- **iOS test:** `source ~/.zshrc 2>/dev/null; python3 build-system/Make/Make.py --overrideXcodeVersion --cacheDir ~/telegram-bazel-cache test --configurationPath build-system/appstore-configuration.json --gitCodesigningRepository git@gitlab.com:peter-iakovlev/fastlanematch.git --gitCodesigningType development --gitCodesigningUseCurrent --target <label>`; read the executed count in `bazel-testlogs/<package>/<target>/test.log`.
- **App build:** the root CLAUDE.md's `Make.py build … --configuration=debug_sim_arm64`, with `--continueOnError`.
- **CoreList suite:** from `submodules/TelegramUI/Components/CoreList`: `xcodebuild -project CoreListDemo.xcodeproj -scheme CoreListDemo -destination 'platform=iOS Simulator,id=1E2D6B6F-63B7-410A-8A66-A4564F280971' -parallel-testing-enabled NO -collect-test-diagnostics never test [-only-testing:CoreListDemoTests/<Class>]`.
- **v2 model (host):** `./build-input/bazel-9.2.0-darwin-arm64 --output_base=/tmp/claude-clv2/bazel-host-ob test --symlink_prefix=/ --test_output=errors //submodules/TelegramUI/Components/ChatList/ChatListV2Model:ChatListV2ModelTests`.

## Review Focus

1. A fling toward the top re-bakes as row 0 loads mid-flight: the new flight must be recorded again before it reaches the
   fold, or the header holds its old pose for a frame or more (v2 raised its preload margin for this). Task 8 checks the
   margin and records every re-bake; the reviewer reads that path.
2. A data pass (load-more, a live post, an image's row growing) during a recorded flight reports an offset: the header
   must not be applied from it. `newsHeaderAppliesOffsetReport` pins the rule (Task 5).
3. A pager swipe that begins mid-flight: the recording ends at the list's offset before the blended header takes over
   (Task 8; rule tested in Task 5).
4. The refresh controller's pose during a recorded bounce: it must not overwrite the recorded drop while the refresh is
   idle, and must take it back once the flight ends. `newsRefreshPoseIsWritten` pins it (Task 5).
5. The theme, a layout or the search toggling during a flight: the recording is redone (`rebake`) or ended, never left
   playing a stale pose (Task 8).

---

### Task 1: Prove that recorded keyframes drive glass (CoreList demo)

The design's gate. If the shape or the container's merge does not follow the keyframes, stop and report to the user.

**Files:**
- Create: `submodules/TelegramUI/Components/CoreList/CoreListDemo/GlassRecordingProof.swift`
- Modify: `submodules/TelegramUI/Components/CoreList/CoreListDemo/SceneDelegate.swift` (launch argument)

**Interfaces:**
- Produces: nothing used by later tasks; the outcome (pass, or stop) is recorded in the ledger.

- [ ] **Step 1: Write `GlassRecordingProofViewController`**, opened by the launch argument `-glassRecordingProof` (as
  `-pipelineProbe` opens its tab). A `UIVisualEffectView(effect: UIGlassContainerEffect())` holds two
  `UIVisualEffectView(effect: UIGlassEffect())` shapes with capsule `cornerConfiguration`: an "island" 160×44 at the
  top, and a "drop" under it. A 2 s timer installs, every 3 s, `CAKeyframeAnimation`s on the drop's layer for
  `position`, `bounds` and `cornerRadii` (values from 0.01 pt at the island's bottom edge to 56 pt, 40 pt lower; NSValue
  of the layer's own `cornerRadii` type, read with `value(forKey: "cornerRadii")` at each size after
  `layoutIfNeeded()`), `calculationMode = .linear`, an explicit `beginTime` one frame ahead, model parked at the end
  values, actions disabled; then blocks the main thread for 800 ms (`usleep`) so no main-thread write can move it.
- [ ] **Step 2: Build and install the demo on the test simulator, launch with `-glassRecordingProof`, record**
  `xcrun simctl io 1E2D6B6F-63B7-410A-8A66-A4564F280971 recordVideo --codec=h264` for 8 s.
- [ ] **Step 3: Judge from frames** (`tools/animation_sheet.py`, a track on the drop): Expected: the drop grows and
  moves every frame during the blocked main thread, its outline round at every size (not a stretched 0.01 pt capsule),
  and it merges with the island where they touch. Record the verdict and the sheet path in the ledger. **If it fails,
  stop the plan and report.**
- [ ] **Step 4: Commit** `CoreList demo: a proof that recorded keyframes drive glass and its container's merge`.

### Task 2: Move v2's recording into the shared `MotionBake` module

**Files:**
- Create: `submodules/TelegramUI/Components/MotionBake/BUILD`, `Sources/MotionBake.swift` (from
  `ChatListV2ListHost/Sources/ChatListV2HeaderBake.swift`), `Sources/MotionBakeLayerRecorder.swift` (from
  `ChatListV2LayerRecorder.swift`), `Sources/MotionBakeKinks.swift` (from `ChatListV2Model/Sources/ChatListV2KinkVertices.swift`),
  `Tests/MotionBakeTests.swift` (from `ChatListV2ListHost/Tests/ChatListV2HeaderBakeTests.swift`),
  `Tests/MotionBakeKinkTests.swift` (the three `test_kinks_*` from `ChatListV2Model/Tests/ChatListV2WindowTests.swift`)
- Delete: the four source files moved; the moved tests from their old files
- Modify: `ChatListV2ListHost/BUILD`, `ChatListV2Screen/BUILD` (deps), every use in v2 (grep `ChatListV2HeaderBake`,
  `ChatListV2LayerRecorder`, `ChatListV2HeaderRecording`, `chatListV2InsertingKinkVertices`, `ChatListV2Vertex`),
  `ChatListV2Screen/CLAUDE.md` and the root `CLAUDE.md` (test list: `//submodules/TelegramUI/Components/MotionBake:MotionBakeTests`)

**Interfaces:**
- Produces (renames only, behaviour unchanged): `public final class MotionBake` (with `PassMode`, `init(root:inputKey:kinks:excludedSubtrees:pass:)`,
  `isBaked`, `timeline`, `lastCost`, `lastCostBreakdown`, `bake(_:)`, `brake(to:)`, `rebake()`, `tick(at:)`,
  `settle(at:)`, `end(at:)`), `final class MotionBakeLayerRecorder`, `final class MotionBakeRecording`,
  `public struct MotionBakeVertex`, `public func motionBakeInsertingKinkVertices(_:kinks:) -> [MotionBakeVertex]`.

- [ ] **Step 1: Create the module.** `BUILD` as `ChatListV2ListHost/BUILD`: `swift_library(name = "MotionBake", deps = ["//submodules/TelegramUI/Components/CoreList:CoreList"], copts = ["-warnings-as-errors"])`,
  a `MotionBakeTestsLib`, an `ios_test_runner` (`iPhone 17`, `26.5`) and `ios_unit_test(name = "MotionBakeTests", minimum_os_version = "15.0")`.
- [ ] **Step 2: Move the files with `git mv`, rename the types, move the tests;** v2's modules depend on `MotionBake` and
  import it.
- [ ] **Step 3: Run** `MotionBakeTests`, `ChatListV2ListHostTests`, the v2 model host tests. Expected: all pass; the
  moved test count equals the count before the move (12 bake tests, 3 kink tests).
- [ ] **Step 4: App build.** Expected: green.
- [ ] **Step 5: Commit** `MotionBake: chat list v2's header recording as a shared module`.

### Task 3: `MotionBake` records several roots and, opt-in, `cornerRadii` and `contents`

**Files:**
- Modify: `MotionBake/Sources/MotionBake.swift`, `MotionBake/Sources/MotionBakeLayerRecorder.swift`, v2's call site
  (`roots: { [root] }`)
- Test: `MotionBake/Tests/MotionBakeCaptureTests.swift`

**Interfaces:**
- Consumes: Task 2's `MotionBake`.
- Produces: `public struct MotionBake.Captures: OptionSet { static let cornerRadii, contents }`;
  `MotionBake.init(roots: @escaping () -> [CALayer], captures: Captures = [], inputKey:kinks:excludedSubtrees:pass:)`
  (replaces `init(root:…)`; roots asked once per recording).

- [ ] **Step 1: Write the failing tests** (a recording over a two-vertex timeline, the pass writing the given values):
```swift
func test_cornerRadii_recordedWhenOptedIn() // a layer whose `cornerRadii` (set by KVC, NSValue of its own type, read
    // back first) differs between vertices gets one animation for key path "cornerRadii", `.linear`, its values the two NSValues.
func test_contents_recordedDiscreteWhenOptedIn() // two CGImages at the two vertices: one "contents" animation,
    // calculationMode == .discrete, values identical (===) to the images.
func test_neitherIsRecordedByDefault() // the same passes with `captures: []` install no "cornerRadii" or "contents" animation.
func test_unchangedCornerRadiiAddNothing() // equal radii at every vertex: no "cornerRadii" animation.
func test_everyRootIsRecorded() // two unrelated roots, each moved by the pass: both get a "position" animation.
```
- [ ] **Step 2: Run** `MotionBakeTests`. Expected: compile failure (no `Captures`, no `roots:`).
- [ ] **Step 3: Implement.** `Sample` gains `cornerRadii: NSValue?` (read only when opted in, `value(forKey: "cornerRadii") as? NSValue`, compared with `isEqual`) and
  `contents: AnyObject?` (compared by identity), played as `.linear` and `.discrete` keyframes. The recorder walks each root.
- [ ] **Step 4: Run** `MotionBakeTests` and `ChatListV2ListHostTests`. Expected: all pass.
- [ ] **Step 5: Commit** `MotionBake: several roots, and cornerRadii and contents on request`.

### Task 4: CoreList — an attachment display top that follows the first row

**Files:**
- Modify: `CoreList/CoreListDemo/AttachmentSolve.swift` (`AttachmentOffsetMap`), `CoreListDemo/CoreVirtualListView+Attachments.swift`
  (`attachmentMap`, the new public API), `CoreListDemo/CoreVirtualListView.swift` (stored value), `CoreListDemo/SceneDelegate.swift`
  and the Virtual List's controller (`-ridingAttachmentTop`), `CoreList/CLAUDE.md` (host-facing seam)
- Test: `CoreListDemoTests/AttachmentDisplayTopTests.swift`

**Interfaces:**
- Produces: `public enum CoreListAttachmentDisplayTop: Equatable { case insets; case followsFirstRow(minimum: CGFloat) }`
  and `public func updateAttachmentDisplayTop(_ top: CoreListAttachmentDisplayTop)` on `CoreVirtualListView`
  (default `.insets`: today's behaviour). `followsFirstRow`: a top attachment's display anchor is
  `max(minimum, row 0's top on screen)` while row 0 is in the window, `minimum` otherwise (screen space, as `displayInsets.top`).
- `AttachmentOffsetMap.init(…, anchorFloor: CGFloat? = nil)`: a frame-space floor on `.top` anchors,
  `anchorInFrameSpace(atOffset:) = max(anchor + offset − contentBase, anchorFloor ?? −∞)`.

- [ ] **Step 1: Write the failing tests:**
```swift
func testAFloorHoldsTheAnchorAtTheFirstRow() {
    let map = AttachmentOffsetMap(bandTop: 0, bandBottom: 1000, height: 30, anchor: 100, contentBase: 0,
                                  edge: .top, isFloating: true, anchorFloor: 200)
    XCTAssertEqual(map.y(atOffset: 0), 200)    // 100 + 0 − 0 is under the floor
    XCTAssertEqual(map.y(atOffset: 150), 250)  // 100 + 150 is above it
}
func testAFlightsTrackFollowsTheFloor() // `composedKeyframe` of the floored map along a trajectory from offset 0 to 300:
    // every value equals y(atOffset: sample) − y(atOffset: final) (no sample shortcut past the floor).
func testTheBreakpointsAccountForTheFloor() // lowBreakpoint is where y first leaves `lo` with the floor applied.
func testFollowsFirstRow_sticksAtTheFirstRowBelowTheMinimum() // list fixture with a floating top attachment on run 0,
    // `.followsFirstRow(minimum: insetTop − 54)`, scrolled 20 pt: the attachment's frame minY on screen == row 0's top.
func testFollowsFirstRow_sticksAtTheMinimumAboveIt() // scrolled 200 pt: minY == insetTop − 54.
func testFollowsFirstRow_withRowZeroUnloaded_sticksAtTheMinimum() // scrolled past the preload band.
func testInsets_isTodaysSolve() // `.insets` after `.followsFirstRow`: frames equal a list that never set it.
```
- [ ] **Step 2: Run** `-only-testing:CoreListDemoTests/AttachmentDisplayTopTests`. Expected: compile failure.
- [ ] **Step 3: Implement** the floor and the API; `attachmentMap` passes row 0's window frame `minY` as the floor for
  `.top` attachments while `followsFirstRow` and row 0 is in the window; `updateAttachmentDisplayTop` re-renders
  attachments as `updateAttachmentDisplayInsets` does.
- [ ] **Step 4: Run the whole CoreList suite.** Expected: all pass except the known real-clock flake
  `ScrollFlightLinkTests.testHaltingTheLeaderBeforeTheHandOffStopsTheWaitingTrailer` under load (rerun the class alone).
- [ ] **Step 5: Demo check.** `-ridingAttachmentTop` sets `.followsFirstRow(minimum: topInset − 54)` on the Virtual
  List. Record three flings toward the top and back. Expected from the frames: the date header sticks at row 0's top
  until it reaches the minimum, then holds, with no frame where it is off that line by more than 1 pt.
- [ ] **Step 6: Commit** `CoreList: an attachment display top that follows the first row`.

### Task 5: NewsFeedSupport — the recording's pure rules

**Files:**
- Create: `News/NewsFeedSupport/Sources/NewsHeaderRecording.swift`
- Modify: `News/NewsFeedSupport/Sources/NewsRefreshPose.swift` (extract the idle pose)
- Test: `News/NewsFeedSupport/Tests/NewsHeaderRecordingTests.swift`, `Tests/NewsRefreshPoseTests.swift`

**Interfaces:**
- Produces:
  - `public func newsHeaderRecordingKinks(blockHeight: CGFloat) -> [CGFloat]`: 0, `NewsHeaderMetrics.softEdgeRamp` (12)
    and `blockHeight`, sorted, distinct.
  - `public func newsHeaderPoseInput(listOffset: CGFloat, blockHeight: CGFloat) -> CGFloat`:
    `min(listOffset, max(blockHeight, softEdgeRamp))`.
  - `public func newsFeedScrollsOnMainThread(current: Bool, isDragging: Bool, pullDistance: CGFloat, refreshIsIdle: Bool, refreshHold: CGFloat, isMoving: Bool) -> Bool`.
  - `public func newsHeaderAppliesOffsetReport(isFlightRecorded: Bool, isPagerSwiping: Bool) -> Bool`.
  - `public func newsRefreshPoseIsWritten(isFlightRecorded: Bool, refreshIsIdle: Bool) -> Bool`.
  - `public static func NewsRefreshModel.idleDropPose(gap: CGFloat, canPull: Bool) -> NewsRefreshDropPose` (the `.idle`
    branch of `dropPose(now:input:)`, which calls it).

- [ ] **Step 1: Write the failing tests:**
```swift
func test_kinks() { XCTAssertEqual(newsHeaderRecordingKinks(blockHeight: 54), [0, 12, 54]) }
func test_kinks_blockShorterThanTheRamp() { XCTAssertEqual(newsHeaderRecordingKinks(blockHeight: 8), [0, 8, 12]) }
func test_poseInput() {
    XCTAssertEqual(newsHeaderPoseInput(listOffset: -20, blockHeight: 54), -20)
    XCTAssertEqual(newsHeaderPoseInput(listOffset: 30, blockHeight: 54), 30)
    XCTAssertEqual(newsHeaderPoseInput(listOffset: 500, blockHeight: 54), 54)
    XCTAssertEqual(newsHeaderPoseInput(listOffset: 5000, blockHeight: 54), 54)
}
func test_aFingerPullingPastTheTop_runsOnTheMainThread() // current false, dragging, pull 10, idle, hold 0 → true
func test_aFlingsBounce_staysOnTheRenderServer() // current false, not dragging, pull 30, idle, moving → false
func test_aPullsReleaseAndBounce_stayOnTheMainThread() // current true, not dragging, pull 30, idle, moving → true
func test_theHoldAndARefreshInProgress_stayOnTheMainThread() // current true, at rest: hold 52 → true; not idle → true
func test_atRestIdleWithNoHold_returnsToTheRenderServer() // current true, not moving, idle, hold 0, pull 0 → false
func test_aDraggingFingerWithoutAPull_changesNothing() // current false, dragging, pull 0 → false
func test_offsetReports_areIgnoredWhileARecordingOwnsTheHeader() // recorded, not swiping → false; swiping → true; not recorded → true
func test_refreshPose_isNotWrittenOverARecordedIdleDrop() // recorded+idle → false; recorded+loading → true; not recorded → true
// NewsRefreshPoseTests:
func test_idleDropPose_isTheModelsIdlePose() // for gaps 0, 0.4, 10, 40, 56, 80 and both canPull: equals dropPose(now: 1, …) and dropPose(now: 99, …) of an idle model
```
- [ ] **Step 2: Run** `//submodules/TelegramUI/Components/News/NewsFeedSupport:NewsFeedSupportTests`. Expected: compile failure.
- [ ] **Step 3: Implement** the five functions and extract `idleDropPose`.
- [ ] **Step 4: Run** the same target. Expected: all pass (the executed count grows by the new tests).
- [ ] **Step 5: Commit** `News: the rules for recording the header onto flights`.

### Task 6: `NewsHeaderView` and the drop gain pass modes; the avatar holes go

**Files:**
- Modify: `News/NewsScreen/Sources/NewsHeaderView.swift`, `NewsSegmentNode.swift` (the drop's host), `NewsRefreshDrop.swift`,
  `NewsScreenNode.swift` (only `updateHeaderHoles` and its calls, deleted), `News/NewsScreen/BUILD` (dep
  `//submodules/TelegramUI/Components/MotionBake:MotionBake`)

**Interfaces:**
- Consumes: Task 3's `MotionBake.PassMode`.
- Produces: `func applyScroll(listOffset: CGFloat, transition: ComponentTransition, mode: MotionBake.PassMode = .apply)`:
  `.record` writes geometry at once and lays the search node out; `.events` sets `blockOffset` only. `NewsRefreshDrop.update`
  lays its glass view out (`layoutIfNeeded()`) after writing it, so `cornerRadii` belongs to the pose. `updateEdgeHoles`
  and its mask code are deleted.

- [ ] **Step 1: Implement** the modes and the drop's layout; delete the holes.
- [ ] **Step 2: App build.** Expected: green.
- [ ] **Step 3: Commit** `News: header pass modes for recording; the stuck avatars' holes are removed`.

### Task 7: `NewsFeedListView` flies on the render server

**Files:**
- Modify: `News/NewsScreen/Sources/NewsFeedListView.swift`

**Interfaces:**
- Consumes: Task 4's `updateAttachmentDisplayTop`.
- Produces:
  - `CoreVirtualListView(forEmbedding: CGRect(), deceleration: .keyframe)`; `var scrollsOnMainThread: Bool` sets the
    engine's `decelerationMode` (`.stepped` / `.keyframe`), never while a flight runs.
  - `var onFlightChanged: ((ScrollFlight?) -> Void)?`, `var onFlightBraked: ((ScrollFlight) -> Void)?`,
    `var onFlightTick: ((CFTimeInterval) -> Void)?` (layer-local time of `coreList.scrollGestureHostView.layer`, from
    `onVisibleWindowChanged` while `isScrollFlightActive`, as `ChatListV2ListView.flightTick`).
  - `func referenceTimeline(_ timeline: MotionTimeline) -> MotionTimeline?`: channel 0 plus `insets.top` (the resting top
    inset, the refresh hold excluded), nil without row 0 loaded.
  - `func animateScroll(toOffset offset: CGFloat)`: `play(.scroll(target: offset − insets.top))` while row 0 is loaded,
    otherwise `scroll(toIndex: 0, pointOffset: −offset, transition: .uiKitScroll())`.
  - `func setFloatingDisplayTop(_ top: CoreListAttachmentDisplayTop)` replaces `setFloatingTopInset(_:)`;
    `stuckFloatingAvatarFrames()` is deleted.
  - While a flight runs, `onVisibleWindowChanged` calls `onFlightTick` instead of `onScrollOffsetChanged`; the rest of
    it (rows, read metrics, skeleton, cascade, glows) runs as before.

- [ ] **Step 1: Implement.**
- [ ] **Step 2: App build.** Expected: green.
- [ ] **Step 3: Commit** `News: the feed list flies on the render server and reports its flights`.

### Task 8: `NewsScreenNode` records the header onto flights

**Files:**
- Modify: `News/NewsScreen/Sources/NewsScreenNode.swift`, `NewsRefreshController.swift` (`var isIdle: Bool`, the
  model's phase), `News/CLAUDE.md`

**Interfaces:**
- Consumes: Tasks 3, 5, 6, 7.

- [ ] **Step 1: One `MotionBake` for the header**, `captures: [.cornerRadii, .contents]`, roots the header's layer and
  the two pills' layers, `inputKey: { newsHeaderPoseInput(listOffset: $0, blockHeight:) }`,
  `kinks: { newsHeaderRecordingKinks(blockHeight:) }`, and a pass that runs `headerView.applyScroll(…, mode:)`, the pills'
  position (`pillOriginY`, `.immediate`) and, in `.record`, the drop's idle pose
  (`NewsRefreshModel.idleDropPose(gap: max(0, −offset), canPull:)`) when the active page's refresh is idle. The pass returns
  false while the search is active.
- [ ] **Step 2: Wire the active list as v2's `wire`:** a flight → `bake(referenceTimeline)` (nil timeline: `end(at:)`),
  braked → `brake(to:)`, tick → `tick(at:)`, nil flight → `settle(at:)`, drag began → `end(at:)`, header layout,
  theme or search change during a recording → `rebake()` or `end(at:)`, pager swipe began → `end(at:)`. Offset reports
  apply the header only when `newsHeaderAppliesOffsetReport`; the refresh controller's `onPose` writes the drop only when
  `newsRefreshPoseIsWritten`.
- [ ] **Step 3: Main-thread mode:** on every offset report and drag begin/end, set the list's `scrollsOnMainThread`
  from `newsFeedScrollsOnMainThread(current:isDragging:pullDistance:refreshIsIdle:refreshHold:isMoving:)`.
- [ ] **Step 4: Stick line:** at each layout, `setFloatingDisplayTop(.followsFirstRow(minimum: geometry.listTopInset − geometry.blockHeight))`
  on both lists; while the pager swipes or the search is active, `.insets` with today's per-frame top
  (`headerView.currentBottom`). The `setFloatingTopInset` calls go.
- [ ] **Step 5: The snap** (`snapNavigationBar`) calls `activeList.animateScroll(toOffset: target)`.
- [ ] **Step 6: Preload margin:** check that a fling toward the top re-bakes with row 0 loaded at least one fold height
  before the fold; raise the feeds' `preloadMargin` if not (v2's reason, design section 9). Note the value in the ledger.
- [ ] **Step 7: `News/CLAUDE.md`:** replace the `.stepped` note with the recording (what follows the flights, the
  main-thread pull, the removed holes, the snap as an engine motion).
- [ ] **Step 8: App build and** `NewsFeedSupportTests`. Expected: green.
- [ ] **Step 9: Commit** `News: the header, the pills and the drop recorded onto the feeds' flights`.

### Task 9: Whole-branch verification

- [ ] **Step 1: Run** `MotionBakeTests`, `ChatListV2ListHostTests`, `NewsFeedSupportTests`, the v2 model host tests,
  the CoreList suite, and the app build. Expected: all green (the known CoreList flake aside, rerun alone).
- [ ] **Step 2: Record** in the ledger what is left for when News runs again: the design's on-screen criteria (ten flings
  to the top, under a stall proof added then; the snaps; a fling's bounce growing the drop; ≤ 8 ms per recording).
