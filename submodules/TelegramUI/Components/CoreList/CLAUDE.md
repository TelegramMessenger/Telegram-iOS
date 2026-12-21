# CLAUDE.md

> **How to use this file.** A map, not a substitute for the source. Each architecture section ends with
> **`📖 Read before changing:`** — read those files and designs before editing that subsystem.

## Project

iOS UIKit demo (Swift 5, iOS 26.2 target) of `CoreVirtualListView`, a virtualized scroll view that renders
only a loaded window of a large collection (TelegramUI's chat-history backend is built on it). Scheme
`CoreListDemo`, XCTest target `CoreListDemoTests`.

`CoreListDemo.xcodeproj` is committed via a `!CoreListDemo.xcodeproj` negation in this directory's
`.gitignore`; `project.xcworkspace`/`xcuserdata` stay ignored. `PBXFileSystemSynchronizedRootGroup` picks
up files under `CoreListDemo/` and `CoreListDemoTests/` without editing `project.pbxproj` (`Info.plist` is
the one membership exception). Demo and tests are excluded from the Bazel `CoreList` swift_library
(`BUILD`): the Telegram build never compiles them, so the xcodebuild suite is their only verification.

## Build / Test

```bash
# Build
xcodebuild -project CoreListDemo.xcodeproj -scheme CoreListDemo \
  -configuration Debug \
  -destination 'platform=iOS Simulator,name=iPhone 18 Pro' build

# Run all tests
xcodebuild -project CoreListDemo.xcodeproj -scheme CoreListDemo \
  -destination 'platform=iOS Simulator,name=iPhone 18 Pro' \
  -parallel-testing-enabled NO -collect-test-diagnostics never test

# Run one test class
xcodebuild -project CoreListDemo.xcodeproj -scheme CoreListDemo \
  -destination 'platform=iOS Simulator,name=iPhone 18 Pro' \
  -parallel-testing-enabled NO -collect-test-diagnostics never test \
  -only-testing:CoreListDemoTests/CoreVirtualListAnimationTests
```

Every test command needs all three: a dedicated simulator, `-parallel-testing-enabled NO`; and
`-collect-test-diagnostics never` — without it a run with a failing test hangs effectively forever in
`XCTHRunDestinationAllocator.collectSimulatorDiagnostics`, while passing runs exit normally.

## Architecture

Core files: `CoreVirtualListView.swift` (diff, settled window, rendering, transaction composition),
`ListAnimationModel.swift` (analytic state), `ListAnimationController.swift` (model/layer lifecycle),
`CoreAnimationCompiler.swift` (CA output), `Scheduler.swift` (deferred dirty flush), and the
scroll-engine seam.

### Scroll-engine seam

`CoreVirtualListView` consumes `ScrollEngine` and never touches `UIScrollView`. The seam: `offset`,
`setOffset`/`applyShift`, `setEdges(min:max:)`, `contentHost`,
`containerOrigin(windowHeight:topLoaded:bottomLoaded:)`, `onScroll` (per frame), and
`onWillBeginDragging`/`onDidEndDragging` at the pan's `.began` and `.ended`/`.cancelled`. The drag pair
brackets the finger-down interval only (never momentum, bounce or programmatic writes), so a host can
derive `ListViewImpl.isTracking` from it.

`shouldStopScrollingOnRelease` is consulted once per release, with the recognizer velocity, before the
momentum decision — for a host whose release was claimed elsewhere (the chat's interactive keyboard
dismissal). **Suppression is a zero-velocity release, not a skipped one:** `ReleaseDecision` answers
`.stop` and expires the repeated-flick streak, and `.stop` while overscrolled still springs back (skipping
`endDrag` would strand the list off its edge). `UIKitScrollEngine` projects `targetContentOffset` onto the
current offset. `ReleaseSuppressionTests`.

`panShouldBegin` is consulted when the pan is about to begin from a move, first in `PhysicsScrollEngine`'s
`gestureRecognizerShouldBegin` (its two-touch deferral returns early, and the chat always has its selection pan there):
false keeps the list off the touch, for a host whose rows can claim a drag the pan would otherwise begin on in the same
event (the chat's message widgets). It is neither a simultaneity grant nor a failure dependency (the limbo gotcha below).
`UIKitScrollEngine` does not consult it: its pan is `UIScrollView`'s.

- `UIKitScrollEngine`: the default engine, the only list component that knows `UIScrollView`. Private
  10,000,000-pt virtual canvas; programmatic offset writes must not re-enter the user-scroll callback.
- `PhysicsScrollEngine`: `.stepped` (main-thread display-link physics) or `.keyframe` (render-server
  flight), both on `PhysicsScrollCore`; embedding hosts get it via `init(forEmbedding:deceleration:)`. A mode
  applies from the next release, with one exception: switched to `.keyframe` while a free deceleration runs `.stepped`,
  that deceleration becomes a keyframe flight on the same path, baked on the last stepped frame's target time (from
  inside a stepped frame's scroll callback, after that frame's step); a stepped programmatic motion keeps its driver
  (`SteppedToKeyframeHandOffTests`). Chat list v2 steps only while its stories pull is on; a fling left stepped past the
  pull froze at every long main-thread turn. A
  finger on moving content grabs it by **two mechanisms on two clocks**: the STOP is `noteTouchDown`
  (touch delivery, unholdable); the ABSORB of the stopping tap is the forced `.began`
  (`shouldBeginImmediately`), plain exclusion — the engine grants no simultaneity and deliberately has no
  `shouldBeRequiredToFailBy`. Read the limbo gotcha before adding either or moving anything onto `.began`.
  **A touch that will catch never reaches a row**: while `touchWouldCatchMovingContent` (the one predicate
  `noteTouchDown` uses too) the content host's hit test answers the host for a real touch event, so rows'
  recognizers and controls never see the stopping tap, whatever holds the pan (`ContentMotionHostView`,
  `CatchSwallowsTouchTests`). A recognizer on the host or an ancestor still sees it and must read
  `lastTouchCaughtMovingContent` before acting (hosted rows' selection, MediaGrid's and SparseItemGrid's taps).
- `PhysicsScrollEngine` and `ScrollFlight` are public so `MediaGrid` can scroll on the same engine; the `ScrollEngine` protocol stays module-internal. `applyShift` and `reanchorDragToCurrentPosition` are public for MediaGrid's library changes, which re-base the offset and edges mid-drag or mid-flight. `shouldStopScrollingOnRelease` is public so MediaGrid can release a drag it cancelled on rotation at zero velocity. `isScrollEnabled` (setting `false` first calls `haltMotionInPlace()`, then disables the pan) exists for hosts that run their own gestures, such as a pinch; on a scroll chain's trailer (below) it is a wish the chain reads.
- `.keyframe` plays `KeyframeFlight`. A coordinate-only rebase updates its persistent shift without a
  restart, but only while both edges are open; with a finite edge, shift and latest edges fold into one
  continuous rebake. A real edge change is a durable invalidation (survives sampling ticks, coalesces,
  consumed by one rebake/splice against the latest bounds) and outranks completion of the obsolete
  trajectory. Only an edge that can REACH the remaining path counts: a change outside the declared-edges +
  baked-offset band leaves the flight and its CA animation/completion untouched.

The UIKit-backed suite is the additivity oracle; physics is covered by `PhysicsListIntegrationTests` and
the physics/keyframe unit suites. The demo defaults to `PhysicsScrollEngine` `.keyframe`.

#### Host primitives (non-list hosts: the Profile v2 page, project of 2026-11-15)

Public, opt-in per engine; a host that sets none of them gets today's engine exactly (the suites pin it). Public
velocities are points per second in the offset coordinate (positive: the offset grows); times are layer-local seconds
of the engine's host layer.
- **Stopping edges** (`setEdgeBehavior(min:max:)`, `ScrollEdgeBehavior.stop`): a deceleration that reaches the edge
  ends dead on it at the exact crossing (a `UIScrollView` with `bounces = false`); `ScrollFlight.stopArrival` gives
  when and the on-screen speed (repeated-flick multiplier included). A release already past a stopping edge still
  springs back. `HardStopEdgeTests`.
- **Programmatic flights** (`play(_: ScrollMotion)`): `.deceleration(velocity:)`, `.decelerationTo(target:velocity:
  fallback:)` (keeps the release velocity and rests exactly on the target, unlike UIKit's retarget; a spring when the
  target is behind or out of reach), `.spring(target:spring:velocity:)` (`ScrollSpring`, Display's
  `NavigationTransitionSpring` closed form), `.scroll(target:)` (UIKit's 0.3 s animated scroll). Played as
  `KeyframeFlight`s with an injected path and a re-plan rule (caught, braked, re-planned on edge changes, finalized
  like a fling), or per frame in `.stepped` (`programmaticMotion`, which also re-plans on an edge change and keeps
  an `applyShift`). A re-planned `.scroll` continues on its own clock (`Trajectory.scroll(from:to:elapsed:)`), it does
  not restart from rest. Springs and scrolls follow Slow Animations, decelerations do not. A no-op while dragging.
  A release so close to a stopping edge that the launch's settle probe reaches it still flies (with its arrival).
  `ProgrammaticFlightTests`.
- **Host-owned drag and release** (`dragMapping: ScrollDragMapping`, `releaseDecision`): the mapping replaces the
  rubber band (its `inverse` places a drag that begins on displaced content); the decision is consulted once per
  release after `shouldStopScrollingOnRelease`, with `ScrollReleaseState` (the content's velocity: the finger's
  times the multiplier and the mapping's slope where it let go; the exact `.automatic` rest),
  and answers `.automatic`, `.stop`, `.hostOwned` (nothing plays, the offset stays where the finger left it) or
  `.motion`. `HostDragMappingTests`.
- **Timelines and followers** (`MotionTimeline`, `MotionFollowerSet`, `ScrollFlight.timeline`, `onFlightBraked`): a
  follower is a layer key path as a function of a timeline's channels; `install` bakes it into one `.linear`
  keyframe animation on the timeline's own vertices and explicit begin time (given to each layer in its own time from
  the timeline's clock, `install(_:clock:)`: `MotionClock` below) and parks the model at the final state
  (install once per launch, brake or splice, never per tick; `apply(state:)` is the per-frame form). An interactive
  catch publishes the braked flight (`onFlightBraked`, same begin time) BEFORE `onFlightChanged(nil)`, so followers
  stop with the content; programmatic halts publish none. `MotionTimelineTests`, `MotionFollowerTests`.
  `MotionRecording` is the recorder form, for a host whose poses come from one pass rather than one function per key
  (the profile's header): the host runs its pass once per vertex, recording `(layer, keyPath, value)`; `install` puts
  one `.linear` keyframe animation per key that changes (`.discrete` for `hidden`) on the timeline's vertices and begin
  time (from the recording's `clock`, in each layer's own time) under the followers' keys, and parks every key's model at its final value; `truncated(to:)` keeps the shared
  vertices' values for a brake. `MotionRecordingTests`.
- **One flight over two engines** (`ScrollFlightLink(leader:trailer:)`, `boundary`): a leader deceleration toward
  `boundary`, with the trailer at rest on its min edge (`.keyframe`, scrollable, finite edges), is baked once in the
  combined coordinate and split (`ScrollFlightLink.split`): the leader plays `min(X, boundary)` and ends at the
  crossing (its `stopArrival`), the trailer plays the rest, on one clock. A touch on either brakes both at one stop
  time; an edge change on either before the crossing re-bakes the pair; the release decision sees the combined rest.
  A programmatic halt dissolves the pair: before the crossing a halt of the leader also stops the waiting trailer,
  after it only the halted half stops. The trailer carries the leader's repeated-flick multiplier, so its own later
  re-bakes keep the on-screen speed.
- **The scroll chain** (`ScrollFlightLink.sharesDrag`, on by default; plan 4 of the profile project, which replaced
  plan 2's drag hand-over): the leader's pan drives one combined offset `X = leader + (trailer − trailerMin)` while the
  leader can scroll (`isScrollEnabled`). The leader shows `min(X, boundary)` through its drag mapping (the axis's
  `dragCeiling` holds it at the boundary while the proposal runs on), the trailer `trailerMin + max(0, X − boundary)`
  (its own rubber band past its end), reported to its host as a drag of its own; a drag that begins with the trailer
  scrolled starts from the combined offset (`beginDrag(from:)`). So one drag collapses the leader and goes on into the
  trailer's content without lifting, and back. The release is decided once on `X` by the leader's release decision and
  played on one begin time: a free deceleration from the leader's range into the trailer is plan 1's split (above); a
  path from the trailer's content back into the leader's range is the mirror (`ScrollFlightLink.splitBack`,
  `LinkedFlightPair.trailerLeads`: the trailer's half ends at the crossing, a halt of the trailer before it stops the
  waiting leader, an edge change before it re-bakes a free deceleration from the trailer's live state, or else leaves
  the leader at the boundary); a path crossing more than once, or a motion other than a free deceleration crossing
  forward (the profile's snaps never do), is one coupled motion (`mapped`, `LinkedFlightPair.isChained`: a halt of
  either halts both, an edge change dissolves it). A touch on either brakes
  both, and a touch on a trailer moving on its own is the chain's pan's catch (it force-begins and absorbs the tap). A
  scene cancel releases at rest. While chained (`isChainedTrailer`) the trailer's own pan is off and its
  `isScrollEnabled` is a wish: turning it off (the trailer's pinch, zoom, selection) ends the chained drag at rest, both
  hosts told, and the rest of that gesture is ignored; a gesture that BEGINS while the wish is off is ignored whole. A
  host gesture that must join the drag can recognize alongside `drivingPanGestureRecognizer` (MediaGrid's pinch does
  not: no pinch while the page drags the grid). A leader held at the boundary and shifted (its host keeps it pinned at a moved pin)
  moves the drag's ceiling with it, `boundary` changes reach a drag in progress, and a trailer shifted mid-drag carries
  its part of the proposal along while it has one (a host zeroing it as the drag comes back below the boundary does
  not move the leader). A leader that cannot scroll chains nothing (the trailer takes its pan back), and a
  leader turned off mid-drag ends it at rest. `onChainMembershipChanged` tells the trailer's host each time it joins or
  leaves a chain (link made or invalidated, `sharesDrag` turned, the leader's scrolling turned), with
  `isChainedTrailer` already updated: MediaGrid re-checks a lock it set before the link there. `.stepped` on either
  engine: no motion crosses the boundary, each engine releases in its own range. With `sharesDrag` off the link couples
  the flights only. `ScrollChainTests`, `ScrollChainAxisTests`, MediaGrid's `MediaGridChainTests` (the real lock).
- **The chain at any depth of its trailer** (the profile's project 3, 2026-11-16): a virtualized trailer
  (`CoreVirtualListView`) declares its top only while its first row is loaded. Deep in it the chain takes a virtual top
  (`PhysicsScrollCore.sentinelDistance` above the trailer): the trailer takes the whole drag until its top is declared
  (`chainTrailerTopChanged`, keeping `X − boundary = trailer − top` across re-bases), then the same gesture goes on into
  the leader; a top withdrawn mid-drag (row 0 unloaded, with a re-base) is unknown again. A release from deep flies the
  trailer alone, and a top declared on its path carries the flight on into the leader (`promoteDeepChainFlightIfNeeded`:
  `splitBack` re-baked from the trailer's live state at the tick's instant, `samplingNow`). A declared top that is not
  the content's (`chainTopIsFinal` false: a chat's loaded history with newer messages still to load) is the trailer's
  own edge, bounced on and never crossed into the leader. A touch on the chain is the chained trailer's catch too
  (`lastTouchCaughtMovingContent`, which a list's row selection reads; unwritten, a tap stopping a flinging list opened
  the row). `ScrollChainDeepTests`, `CoreListTrailerChainTests`.
- **The lock rule** (`ScrollChainLock.swift`), for a trailer's host that locks it while the leader is below the boundary:
  `scrollChainLockDecision` (unchained: return to the top and block; chained: return only as the lock begins at rest,
  never block, since a blocked trailer stalls the chain), and `ScrollChainLockState`, the rule over time with the host's
  own hold (a held trailer is never moved by the lock; rejoining the chain under the lock is the lock beginning).
  `ScrollChainLockTests`. `CoreVirtualListView.physicsScrollEngine` gives a host the list's engine to link.
- **Short trailers:** every bounded motion reads `PhysicsScrollCore.rangeEdges` (a max below the min reads as the min: a
  list shorter than its viewport), and a chained trailer refreshes its viewport before a chained drag
  (`prepareForChainedDrag`), so its rubber band is its own viewport's from the first drag.
- **Pans over controls and moving content** (`panBeginsOverControls`, `isMoving`, `presentedOffset`):
  `PanOverControlsTests`. For a host whose ancestor scroll view takes a drag past the content's top (today's profile
  screen, a `UIScrollView` page around pinned tabs): `yieldsDownwardDragsAtMinEdge` keeps the pan from beginning on a
  mostly vertical drag down with the content at or above its min edge, so the ancestor's pan takes it
  (`DownwardDragYieldTests`); `isSpringingBackOntoMinEdge` (moving on its own and presented above the min edge) lets it
  hand a touch on a bounce to its own scroll view (`MinEdgeSpringBackTests`).
- **The drag, seen from the host** (`panGestureRecognizer`, `proposedDragOffset`, `ScrollReleaseState.dragVelocity`):
  the engine's own pan (a host may make IT wait and may recognize it, never the other way round), the unbanded offset
  the mapping receives while a drag is in progress (nil otherwise; a host-owned pull reads its thresholds from it),
  and the recognizer's raw release velocity (offset-signed, before the low-pass, multiplier and slope).
  `HostDragMappingTests`.

📖 **Read before changing:** `ScrollEngine.swift`, `UIKitScrollEngine.swift`, `PhysicsScrollEngine.swift`,
`PhysicsScrollCore.swift`, `KeyframeFlight.swift`; `docs/plans/2026-05-26-scroll-engine-seam-design.md`,
`…-physics-scroll-engine-design.md`, `…-keyframe-list-deceleration-design.md`,
`docs/plans/2026-05-28-trackpad-list-engine-design.md`.

### Virtual content and settled window

`UIKitScrollEngine` maps an open edge onto its canvas and a bounded list to a tight viewport-aware range.
The `container` holds loaded live views: top loaded → minimum edge 0, origin 0; bottom loaded → the
engine's bottom-aligned origin; neither → its neutral origin, `applyShift` preserving screen position
across rebases.

`activeWindow` is a pure settled `Window` of contiguous `(index, view, frame)` — never animation state.
Frames are container-local (`minY` may be negative); `render()` places a view at `frame.minY - window.minY`,
so absolute content Y = `containerOriginY + frame.minY - window.minY`.

- A pass builds its window once, in final projected coordinates, against
  `-preloadMargin ... logicalSize.height + preloadMargin` (rebalancing uses the same band): lower indices
  clipped at the loaded top, then higher ones at the loaded bottom; top wins when underfilled. The window is
  the sole source of the new settled offset; container parking is membership-neutral; a rebase shifts the
  engine offset and exit-overlay children equally.
- The shared anchor's old→new content-Y delta identifies a size/inset pass's coordinate-only rebase and only
  cancels container parking in the viewport track. Shared rows get no compensating tracks; captured
  overscroll is restored after edge resolution, presentation-only.
- Without `scrollTo`, a top-inset change projects the anchor by `newTopInset - oldTopInset` (unless
  `compensatesInsetChange: false`).
- Mutation anchors use the engine offset clamped to the loaded edges; rubber-band displacement never
  influences anchor identity, direction or pinning. At the loaded top, a mutation pins index 0 to offset 0.
- **A row growing toward the top edge** (`CoreListItemView.growsTowardTopEdge`: the chat's streamed message, the chat's
  top edge being its newest one) that is a pass's `.fixed` anchor keeps its FAR edge as its height changes: growth goes past the
  top edge and nothing on screen moves; a shrink pulls the top edge in, except that the newest row never leaves a gap
  at the effective top edge. The loaded-top pin and the pin-slack re-projection stand down for that pass;
  the underfill alignment still places content that fits between the insets. It also holds in the first pass after the
  flag turns off, which carries the row's last growth (`GrowsTowardTopEdgeTests`).

`.preserveVisibleContent` (opt-in infinite loading; `.automatic` keeps finite-edge behaviour) keeps the
loaded item crossing the old top-inset edge at its distance from that edge — a moved identity stays the
witness; a departing one falls back to the nearest survivor below, then above. It never measures old
off-screen rows or post-corrects the offset, and yields to `scrollTo` and finite-edge clipping.

`.preserveCentredContent` (opt-in, News's Compact ↔ Expanded morph) keeps the loaded row crossing the OLD
visible centre line (midway between the inset edges) at its midpoint's distance from the line: the new
geometry's line, or the old one under `compensatesInsetChange: false`. It is a `.resolved` anchor, placed from
the row's NEW measured height on the pixel grid, so the row's position and height ride one curve and its
midpoint stays still through the morph. A row that crossed the line still crosses it (top at or above, bottom
below), so a reversal finds the same row; a departing one hands over to the nearest survivor below, then above.
`.preserveVisibleContent`'s semantics: no loaded-top pin, the underfill alignments clip both ends, no momentum
halt, no viewport track. Below `scrollTo`, the pin latch and a scroll hold; not for pinned lists.
`CentredAnchorTests`.

`.preserveItem(identity)` (opt-in; no app client since News dropped its per-row Expand / Collapse swipe on
2026-11-24) keeps that row's top at its distance from the top inset edge, but never above the edge: a row partly
under it lands on it, so a collapsed row stays in view. A `.fixed` anchor (the placement needs no new height),
projected exactly as `.preserveVisibleContent`'s witness (inset compensation, pin slack, `additionalScrollDistance`),
with the same end clipping, no halt and no viewport track. A row the old window did not load, one wholly above the
edge, or one leaving makes the pass a `.preserveVisibleContent` one. `PreservedItemAnchorTests`.

`minimumContentHeight` (opt-in, the chat list; `ListViewImpl.keepMinimalScrollHeightWithTopInset`): while the first
row is loaded, the content from its top counts as at least that tall (`effectiveMaxY(of:)`), so a list shorter than it
scrolls by the rest and rests anywhere in that range. Every reader of the loaded bottom goes through it: the maximum
edge, both bottom underfill placements and the whole-collection test, a held build's maximum slack. A host whose minimum
follows its size or insets hands it to the pass that applies them (`applyChanges(minimumContentHeight:)`, chat list v2),
which reads it with that pass's geometry. Setting the property outside a pass re-declares the edges at once, from the
current geometry: set just before such a pass, it first declared edges mixing the new minimum with the old viewport (no
visible effect, checked from the code 2026-11-25, but a flight could re-bake for it). A pass changing only the minimum declares it as
the setter does. `MinimumContentHeightTests`, `MinimumContentHeightInPassTests`.

`reachedLoadedEdges`/`onLoadedEdgeReached` (transitions only): lines at `loadedEdgeMargin` and
`logicalSize.height - loadedEdgeMargin` (positive loads later), independent of insets and engine limits,
overscroll excluded; recomputed after construction, settlement, rebalancing and margin changes.
Observation only — pagination is caller-owned.

#### Bottom-edge pin (`pinsToBottomEdge`)

Two mechanisms answer two questions (cf. `ListViewImpl`'s `experimentalSnapScrollToPinnedItem` +
`calculatePinToEdgeTopInset`); merging them into one number is a known defect family.

- **`holdsPinnedRow`, a latch: WHERE the row goes.** Engaged by `scrollTo` at `lowestPinnedItemIndex` (one whose
  `pinsRow` is set, the default); released, **permanently** for that pin, on a user-driven scroll
  (`engine.onWillBeginDragging`, or a `scroll(by:)` that can move at the presented position), a scroll hold arming on
  another row (the user jumped elsewhere; `testAHeldJumpToAnotherRowReleasesThePin`), the row leaving, or a full
  replace, or `releaseBottomEdgePin()`, which the chat's scroll-to-bottom button calls before its jump
  (`testReleasingThePinLetsAJumpToTheNewestEdgeStay`). Programmatic writes keep it; a jump that holds nothing (a
  yielding landing on the newest edge) keeps it too.
  While engaged, `resolveAnchor` returns `.resolved` on the pinned row (below `scrollTo`, above
  `preserveVisibleContent`), placed from its own height only (no loading precondition).
- **`bottomEdgePinSlack`, top-inset slack: is there ROOM.** Positive only while content above the pin is
  shorter than the viewport; `max(0, …)`-clamped; read from intra-window offsets and folded into the
  effective top inset at `buildWindow`'s `topEdge`, `loadedEdgeRange`'s `minimum` and
  `rebuildFromScratch`'s initial offset. `applyChanges` compensates inset changes against that edge.

They are **matched by construction**: the pin's target sits `visibleArea − span + ext` past the natural
minimum, which is what the slack returns. **Never un-clamp the slack** (negative slack extends the range
into empty space; a tall reply became unreachable) and **keep it latch-independent** (release is at
finger-down; a shrinking range would move content under the finger).

`isStrictlyPinnedToBottomEdge` = latch + presented-frame check that the animation landed; the chat uses it
to decide whether sending drops the pin (`ChatControllerLoadDisplayNode`). `holdsPinnedRowAtBottomEdge` is the latch
alone, landed or not: the chat backend makes no message-widget resize target while it holds, since every pass
re-places the held row. Only a `scrollTo` with `pinsRow` (the default) arms the latch: a target that keeps a row in place
passes false, or one aimed at a released pin's row would arm it again (`testATargetThatDoesNotPinLeavesAReleasedLatchReleased`). `appendUntilPinnedRowLoaded`
runs only while disengaged and its `window.height < visibleArea` bound is correct — do not patch it.

**A released anchor rides the EFFECTIVE top edge (`inset + slack`)**, so a streaming reply grows into the
slack it gives up while the pinned row and history below hold still (at an absolute offset, growth pushes
the rows and the settle clamp tugs). Once `span` fills the viewport the slack is 0 and growth pushes, by
design, except for a row growing toward the top edge, which keeps its far edge (above). It is one addend, `buildWindow`'s `pinSlackBaseline` (needs the NEW window's slack, which
`topInsetDelta` cannot see), not gated on `compensatesInsetChange`, and applied only to a `.fixed` anchor
**above** the pinned row: one at or below it holds by itself, and projecting it moves the pin — e.g. when
a draft row leaves and `resolveAnchor` lands on the pinned row (a chat's final message takes over its draft's row, so
there it is the same row; `testTheDraftBecomingTheRealMessageDoesNotMoveThePin`).

The three approaches already known not to fix the released state:
1. Collapsing the slack at finger-up yanks a short-reply chat ~210pt on any drag-and-lift.
2. Reserving the room the user stands in (stored floor, drag-gated) freezes the edge, so growth pushes
   again while parked.
3. Fixing only the settle clamp misses `buildWindow`'s `topEdge` → `alignTopIfUnderfilled`, which places
   the window first; act on both (hence a window translate, not an offset correction).

**Open, unreproduced:** a mid-stream send reportedly snaps. Suspect `isStrictlyPinnedToBottomEdge` reads
false mid-animation, the chat nils `pinToTopStableId`, and the `lowestPinnedItemIndex == nil` release fires
— permanently.

#### Stacking from the bottom (`stacksFromBottom`)

`ListViewImpl.stackFromBottom` for a non-rotated host (the chat's inline bot results list): a whole collection that fits
between the insets rests on the BOTTOM inset edge. One slack, `stackFromBottomSlack` (`max(0, bottom edge − top edge −
window height)`, zero unless the whole collection is loaded), is folded into `buildWindow`'s whole-collection placement
(`placeWholeCollection`, also wherever the anchor left a fitting window: a row that grew can push the last one past the
bottom edge) and `loadedEdgeRange`'s minimum, as `max` with the pin's slack. For a collection that fits that minimum is
exactly the natural maximum, so the scroll range is the one resting offset. Set it before the first rows: a pass measures
the old placement with the current value. `StackFromBottomTests`.

#### The scroll hold (`CoreListScrollHold`)

A `scrollTo` may carry a hold: a visible-area edge (`topInset`, `bottomInset`, `visibleCenter`) and a point
in the row. The landing pass records `rowPoint − edge` in its SETTLED geometry (a clamped jump is held where
it landed); `resolveAnchor` re-places the row there on every later pass (`.resolved`, below the pin latch,
above `preserveVisibleContent`). Keyed by identity, never index.

- **A landing clamped against an end is held against that end**: at the newest edge (window from index 0,
  settled offset on the natural minimum) by minY from `topInset`, at the oldest by maxY from `bottomInset`; newest wins.
- **`yieldsToNewestEdge` arms nothing on the newest edge** (the chat's unread line), so the list follows that
  edge and arrivals push content up; not arming is the whole mechanism (the landing scroll already released
  earlier holds and zeroed `holdSlack`). Elsewhere it arms normally (a landing clamped at the oldest edge too, whose
  hold keeps the yield: `testAYieldingLandingClampedAtTheOldestEdgeKeepsItsYield`), and gives way on the first later
  pass whose held placement would rest on the newest edge or leave a gap under the newest row (`buildWindow` builds
  that pass unheld, so the underfill alignment closes the gap, and the hold ends): the top inset dropping under it,
  rows under it leaving. Held, the gap would become slack and the newest rows would stand above the input panel with
  nothing under them.
- Released by: a drag beginning (`onWillBeginDragging`; physics: `.began` after hysteresis, or at once on
  moving content — a tap keeps it), any later `scrollTo`, the identity leaving, a full replace,
  `rebuildFromScratch`, `releaseScrollHold()`, a `scroll(by:)` that can move at the presented position.
- Arming one on a row other than the pinned row releases the pin latch, so the two never hold at once (the pin
  latch, which `resolveAnchor` ranks above the hold, would otherwise undo the jump on the next pass).
- Reported to the host for its log: `heldScrollTargetYieldsToNewestEdge`, `holdSlackBeyondNewestEdge` (the gap a hold
  keeps under the newest row), and `holdDidOpenGapBeyondNewestEdge`, called once per held pass whose slack beyond the
  newest edge grew (a strict hold only: a yielding one gives way instead). The chat logs both (#249): the gap line
  through a sink only the app hands its backend (`scrollHoldLog`), so a test process never reaches `Logger.shared`, and
  the open line from the app-only `ChatHistoryListNodeImpl`.

While held, `buildWindow` skips the underfill alignments and loaded-top pin; `heldWindowSlack` turns their
gaps into scroll room (`holdSlack`, both edges, ≥0, measured against the unfolded edges), folded into
`topEdge` (`+ holdSlack.min`), `bottomEdge` (`− holdSlack.max`) and `loadedEdgeRange`, and zeroed by every
scroll, full replace and `rebuildFromScratch`. After release it only shrinks to what the offset still needs
(`retireHoldSlack`), so release never moves content under the finger, and the `topEdge`/`bottomEdge` folds
keep a later pass from aligning onto the natural edge. It retires at the end of every `applyChanges`,
on non-flight `handleUserScroll` frames, and once when a flight ends (`onFlightChanged(nil)`). **Never on a
flight's ticks** (each retire re-declares an edge on the flight's path, rebaking `KeyframeFlight` every
frame). `resolveAnchor`'s newest-edge shortcut reads the natural edge (`includesHoldSlack: false`), which
matters when `pinsLoadedTop` declines (nonzero `additionalScrollDistance`).

`ScrollHoldTests` pins the hold, releases, clamped landing, yield and newest-edge retirement
(`UIKitScrollEngine`) and the flight case (`TestScrollEngine` `.keyframe`). **Not covered:** oldest-edge
retirement, the `rebuildFromScratch` release, pin + hold slack together; the chat's `PhysicsScrollEngine`
release/retire path is unchecked on device.

#### Host-facing embedding seam

For TelegramUI's `CoreListChatHistoryBackend` and the News feeds:
- `onVisibleWindowChanged` (after each rebalance); `onLoadedEdgeReached`; `willBeginDragging`/
  `didEndDragging` (the finger-down interval); `shouldStopScrolling` → `shouldStopScrollingOnRelease`;
  `scrollPanShouldBegin` → `panShouldBegin` (the chat backend: `CoreListChatHistoryBackend.touchTakesHorizontalDrag`).
- `scroll(by:)`: a user-driven scroll with no drag (the chat's two-finger selection auto-scroll, via
  `scrollWithDirection`). A drag frame without the finger: if the step can move (judged at the presented
  position, clamped to the declared edges, never pulled back from overscroll), it releases the pin latch and
  the hold, halts momentum, writes the offset and runs `handleUserScroll` (rebalance, slack retirement,
  `onVisibleWindowChanged`; at most `preloadMargin` per call, so it cannot pass an edge not yet declared,
  up to one frame of flight travel after catching a keyframe flight);
  a step that cannot move at the presented position changes nothing. Not an `additionalScrollDistance`
  pass, which after the latch's release re-anchors on the natural newest edge and drops a short reply's pin
  slack in one jump. `ScrollByTests`.
- `lastTouchCaughtMovingContent` (`PhysicsScrollEngine` only): whether the latest touch landed on a flight or a
  deceleration and stopped it; set at touch-down, kept until the next, and cleared when scrolling is turned off
  (`isScrollEnabled = false`: no touch reaches the disabled pan, and a kept catch dropped every tap of a profile grid
  locked below the pin; `CatchWithoutDragTests`). A host's tap selection reads it at the lift, as the drag's `.began`
  can be held until then by an ancestor's pop recognizer.
- `viewportAnimationOffset`: what a pass's viewport track still adds to the content host's `bounds.origin.y` (model
  clock), a flight's motion excluded; a view on a content motion mirror reads its mirror's presented motion less this
  as the flight's part, which a later pass does not fold into its own track (`ViewportAnimationOffsetTests`).
- `onScrollFlightChanged` (a flight starts, re-bakes, splices or ends; `.keyframe` only) and
  `ScrollFlight.edgeArrival` (when and how fast a bouncing flight reaches its edge: its first sample past its
  resting place): the chat's companion bump (`CoreListChatHistoryBackend.edgeBumped`). `ScrollFlight.stopArrival` is
  the exact crossing of a stopping edge (see "Host primitives"), and `ScrollFlight.timeline` the flight as a
  `MotionTimeline` (offset with `coordinateShift`, own vertices and begin time) for baked followers.
- `isScrollDecelerating` (at `didEndDragging`, every mode); `isScrollFlightActive` (`.keyframe` only);
  `didEndScrolling` fires when a flight ends AND when `.stepped`/UIKit deceleration rests
  (`onDidEndDecelerating`; `SteppedDecelerationEndTests`).
- `loadedItemViews`: non-copying, in-place walk of `activeWindow.items` in index order (COW, safe to mutate
  mid-iteration); loaded rows only, never ghosts. `loadedItemView(at:)` is the index ↔ view authority —
  never infer a position from `loadedIndexRange`. `loadedItemEntries` yields `(index, view)`.
- `animateInsertedBlock(identities:origin:transition:)` slides a run in from beyond one edge as one rigid
  block (unloaded rows skipped). **The host names the EDGE (`CoreListBlockOrigin`, content order — reversed
  for a rotated host); the list measures the DISTANCE** (the block's settled height, reserved space included). List-owned on purpose: a host's own additive
  animation would be read back as a CoreList track by `capturePresentedPositionOffsets()`, and
  `transitionPosition` composes overlapping arrivals. Safe right after `applyChanges` (same scheduler).
- `addContentMotionMirror(_:)` (`ContentMotionMirror.swift`; `PhysicsScrollEngine` only, false otherwise): the content
  host's layer repeats on registered mirror layers every model write of its `bounds.origin.y` and every
  `bounds.origin.y` animation added or removed (a drag's writes, a flight, its brake and re-emit, a pass's viewport
  track), without their completions and with an explicit begin time in each mirror's own time, so a view outside the list rides the content's motion; it places its own content
  at `contentFrame(of:)`, a row's frame in the content's coordinates. A survivor's own slide in a pass (its additive
  `position.y` track, while the offset jumps) is the row's, not the content's: a view that must follow a row copies it
  from the row's layer (the inline results panel's glass does). A follower placed from per-frame callbacks trails a render-server flight by
  the commit's frame or two (measured up to 60 pt, the inline results panel's glass). The seam is the engine's
  (`PhysicsScrollEngine.addContentMotionMirror(_:)` / `removeContentMotionMirror(_:)`, public), so a host without a list
  uses it too (SparseItemGrid's panes); the list's methods call through. `ContentMotionMirrorTests`.
- **Row geometry is a pair, and picking the wrong half is silent.** `presentedFrame(of:)` is where a row IS
  — the default, used instead of `convert(_:from:)`. `settledFrame(of:)` is where it WILL BE; only for
  reporting a just-submitted pass's outcome alongside its transition. Both are ancestor-path-agnostic. See "Content offsets" in
  `docs/chat/corelist-chat-history-backend.md`.
- `CoreListItemView.visibleRectUpdated(_:)`: the row's part of the FULL viewport (insets count; `visibleRectInsets`
  ends the band sooner, for a list running on under the keyboard), in its own coordinates, or `nil`; fired after the final offset is installed in `applyChanges`/`rebuildFromScratch`
  and at the end of `handleUserScroll` (settled frames at the live offset; an animated move reports the
  destination). Don't publish from `render()` (old offset). An unloaded row gets `nil` at once; a departure still on
  screen (a ghost member fading, a carry) keeps its last report until it leaves the list's view tree, then gets `nil`
  (`ListViewImpl` keeps a removed node's visibility through its removal animation; a widget in a deleted row must not
  go blank while it fades). Weak refs throughout. Default no-op; `CoreListNodeHostView` maps it to `ListViewItemNode.visibility`.

📖 **Read before changing:** `Window`, `buildWindow`, `render`, `rebalanceActiveWindow`, `loadedEdgeRange`;
`docs/plans/2026-03-21-virtual-list-rewrite-design.md`.

### `applyChanges`: the sole mutation entry point

```swift
func applyChanges(items: [CoreListItem]? = nil,
                  newSize: CGSize? = nil,
                  newInsets: UIEdgeInsets? = nil,
                  scrollTo: CoreListScrollTarget? = nil,
                  additionalScrollDistance: CGFloat = 0.0,
                  anchorMode: CoreListAnchorMode = .automatic,
                  compensatesInsetChange: Bool = true,
                  transition: CoreListTransition)
```

- **`compensatesInsetChange: false`** drops only the inset anchor projection (cf. `ListViewImpl` zeroing
  `offsetFix` while tracking), for an inset change made by the user's own drag — caller policy
  (`CoreListChatHistoryBackend` decides from the drag callbacks). Don't emulate it with
  `additionalScrollDistance: -topInsetDelta`: that halts momentum and drops `pinsLoadedTop`.
- **`CoreListScrollTarget`**: an index plus a resolver `resolve(measuredHeight, view)` returning the row's
  settled Y from the top inset edge, called once inside `buildWindow` right after the anchor row is measured.
  It must not mutate the list or re-enter. `CoreListScrollTarget(index:pointOffset:)` is the constant form;
  placement semantics (`ListViewScrollPosition`, quote rects) stay in the host. `direction` decides carousel
  travel when no old identity survives.
- **`additionalScrollDistance`**: points, positive moves content DOWN (cf. `ListViewImpl.transaction`),
  applied to the anchor before window construction, so it composes with clipping, carries and `scrollTo`.
  Nonzero halts momentum (under `.automatic` only; the preserve modes keep a fling) and opts out of the
  loaded-top pin; at the top edge a downward displacement is clipped, an upward one honoured.

A pass: (1) serializes re-entrant requests, applies `newSize`; (2) validates unique identities, diffs
survivors/inserts/deletes/LIS moves; (3) captures one transaction clock and the old settled state;
(4) reconciles content in reused views, remeasures dirty rows; (5) resolves the anchor, builds the window
reusing survivor/move views; (6) moves loaded departures to the exit overlay, renders final frames and edges
with implicit actions disabled; (7) binds new layers, transitions every survivor whose settled position or
height changed, fades genuine inserts.

📖 **Read before changing:** `applyChanges`, `ItemDiff`, `settledState`, `makeExit`, `attachLive`,
`docs/plans/2026-07-20-list-animation-model-design.md`.

### Granular animation contract

`ListAnimationModel` is the sole presentation authority (Foundation, CoreGraphics, and QuartzCore only to
evaluate system springs). At most one analytic track per `ListAnimationOwner` × `ListAnimatedProperty`:
additive x/y position offsets, absolute width/height, opacity, one shared additive viewport offset. Live
owners are `CoreListItem.identity`; each departure gets a fresh exit-owner serial, so a fading old
incarnation and a new live one coexist. A `ListAnimationTrack` has a rising generation, `from`, `to`,
immutable start time, duration and its own curve.

- An unchanged settled position/x/width/height (within `1e-6pt`) is a true no-op — track, generation, phase,
  curve, deadline and CA animation untouched; same-target writes return before touching model, CA key,
  completion ledger or layer.
- A changed property replaces only that owner/property from its analytic current value (C0, not velocity).
  Zero duration settles it immediately; an unrelated zero-duration pass cannot erase an unchanged track.
- **Every** loaded survivor whose settled position or height changes transitions from its analytic current
  presentation, even with no prior track (restricting to active tracks gives a delayed snap). Height is
  absolute `bounds.size.height`. This covers resize, inset change, reconciliation and self-update, which
  write final frames immediately first. Moves keep view and identity.
- Inserts install at full final geometry, seed the model, and fade 0→1 with no geometry animation.
- Membership is the union of old rendered survivors and the new viewport+preload window. A one-endpoint
  survivor keeps/gets one live view and inherits only the nearest unmoved shared survivor's displacement, taken at
  the survivor's edge that faces it (a shared row that grew or shrank moves the rows after it by its bottom edge:
  `CrossingDisplacementSample.delta(forEndpointAt:on:)`); old-only ones stay under the crossing overlay until
  position-generation completion, new-only ones animate in the live container. Crossing applies to structural
  passes, viewport displacements and every animated pass that changes a loaded row's content
  (`reconcilesRowsAnimated`: a streamed reply's last chunk can push the rows above it past the window in one pass
  while they are still on screen). When only that moves them (no `scrollTo` either), a row is carried only while its
  presented frame is on screen or within `preloadMargin` of it, and a carry that has left that band is released: such passes come every frame of a stream, faster than their
  animation, and a carry retargeted by each would never end (`testAGrowingRowCarriesTheRowsItPushesOutOfTheWindow`,
  `testAShrinkingRowSlidesInTheRowsItPullsIntoTheWindow`, `testARowGrowingEveryFrameCarriesOnlyRowsOnScreen`). An
  attachment run that leaves the loaded window with carried rows (a day's date pushed out with its messages) is carried with
  the member row it lies over (`carryAttachments(of:…)`, in `exitOverlay` on its own `.attachment` owner): that row's
  settled shift and track, released with that row's carry. Outside a carousel only; otherwise it drops with the window,
  in one frame. The other way, a run that comes into the window with rows sliding in (a shrink pulled them in) gets the
  track of the incoming row it lies over, so it arrives with them. A run a pass or a scroll brings back into the window
  while its attachment is carried takes over from it (`takeReturningAttachmentCarries`): the carried one is dropped and
  the window's goes on from its screen position, over the pass's transition, or after a scroll (which has none) over the
  time the carried move had left (`CrossingAttachmentCarryTests`). Nothing outside the
  union is loaded or measured. With no eligible witness, contiguous unmoved survivors of one region share a
  boundary translation (the anchorward run edge clears both the retention threshold and the settled window
  extent; spacing preserved; per-identity ownership; never expands the window).
- **Full-replace carousel** — `scrollTo` with disjoint old/new loaded windows AND a destination window of
  entirely new content — fades nothing: incoming rows at full opacity, departing ones ride their ghost block
  at their current opacity, the viewport track owns the travel (like `ListViewImpl`'s
  `temporaryPreviousNodes`). The **destination window** is the unit: window disjointness alone fades a new
  row among destination survivors; collection disjointness never fires in chat (constant identities like the
  unread separator `4 << 40` survive). A non-fading exit still installs an opacity track with the pass
  duration (deadline/completion unchanged).

Position tracks are additive corrections: sample `oldSettled + analyticOffset` (never the model layer or
viewport coordinates), render the new settled position, replace with `(currentVisible - newSettled) -> 0` —
parent-space independent, so scrolls and rebases are not target changes. Extents sample the analytic extent.
Axes compose independently.

`ListViewportGeometry` is only the received size and full `UIEdgeInsets` (no parent-space position); insets
set content x/width and vertical edges but stay visible, interactive list space. A size/inset pass replaces
the viewport track from its current correction iff the projected, clipped window moves the viewport target.
All carries and ghosts retarget per property on the same clock; unavailable endpoints are never loaded to
animate them.

`ListAnimationController` owns bindings, applies Slow Animations scaling exactly once, and passes one local
clock to every mutation of a pass. Stable keys replace only the affected animation. Completions capture
generation and binding, so a stale one cannot clear a replacement, unbind a rebound layer or tear down a
reinserted view; rebinding to another owner first removes all controller keys. `rebind` re-emits position
and opacity on their original start/deadline (restarting violates the stable-owner contract), and height too
if its target matches the fresh measurement within `1e-6pt`; otherwise height alone settles to the fresh
geometry. An active unbound owner keeps its state through its deadline, reaped by a generation/binding-safe
callback at analytic completion (no display link). Exception: if a structural pass changes an unbound
owner's predecessor set (including one entering the window), its position correction settles to zero;
height/opacity untouched.

#### `CoreListTransition` and curves

`CoreListTransition` (`CoreListDemo/Transition/`) is a copy of ComponentFlow's `ComponentTransition` (no Bazel
`deps`; the demo builds standalone). `CoreListTransitionBridge.swift`
(`TelegramUI/Components/CoreListComponentHost/Sources/`) maps it case-for-case to `ComponentTransition`
(zero duration → `.immediate`) and builds it from `ContainedViewLayoutTransition`. Production uses
`.easeInOut`; tests use `.linear` (`CoreListTransition.linear(duration:)`) as the contrast curve.
- `.spring` samples the adjusted bezier `(0.380, 0.700, 0.125, 1.000)`, what `CAAnimationUtils` emits for
  `kCAMediaTimingFunctionSpring` except at 0.5 and 0.3832 (iOS 26), which emit real `CASpringAnimation`s.
  Deliberately not ComponentFlow's `solve(at:)` (the 0.5 s spring). `.bounce` degrades to `.spring`.
- **The spring-kind predicate reads the LOGICAL duration** (resolved at construction, kept by `scaled(by:)`
  and the track); a Slow-Animations-scaled duration would silently pick the bezier.
- `.customSpring(mass:stiffness:damping:initialVelocity:)` mirrors Display's `.customSpring` (the chat's
  spring send transition): `Float`-quantized parameters, `duration = settlingDuration`, linear timing, down
  the `isSystemSpring` path so the settle reaches the pass as `speed`. `solve(at:)` is a closed form keyed to
  CA's `settlingDuration` (reported in the PARENT's time — divide by `speed`), with no overdamped branch
  (Display never sets `allowsOverdamping`). `CustomSpringParityTests`.
- System springs are evaluated via private `_solveForInput:` (runtime lookup in
  `CoreListSpringAnimation.swift`, argument `float` or `double` by build); `valueAt:` is Display's own
  category. Without the selector, model and emitter both fall back to the bezier.
- `Curve.solve(at:)` has no 0.997 clamp (unlike Display's `bezierPoint`) and bisects after Newton, to match
  CA through the tail. `Curve.custom` carries `Float` and is inexact; payload-free curves are exact `Double`.

CoreList uses **no `CATransaction`**: it writes only UIView-backed layers (null actions outside animation
blocks), and completions attach via `CAAnimation.setCoreListCompletion`. The one exception is `MotionFollowerSet`,
whose followers are usually standalone layers: it writes their models with actions disabled.

#### Resuming from the screen

**A new animation resumes from what the layer is RENDERING, not the model's analytic value.** The model runs
on the pass clock and CA on the next commit, so the model leads by δ; with two authorities on one seam (a
growing row's `.height` plus the next row's `.positionY`; the chat's item node sizing itself from
`presentation()`) the lead compounds.
- `ListAnimationModel.resumeValue` asks a provider from `ListAnimationController`; `value(for:property:at:)`
  stays the settled answer (window building, `bottomEdgePinSlack`, `finalize`). Keep them separate.
- `.height`, `.width`, `.opacity`: the presented value.
- `.positionY`: presented minus the **COMMITTED** base. The transaction's first row-base write (pass entry, or
  a rebalance that changes the window) records `layer.position.y` for every live owner with a running
  position track (`beginModelWrites`); a zero-size commit sentinel tells whether anything has been committed
  since. An owner whose track or binding this transaction replaced is forgotten and resumes analytically.
  Idle rows are never sampled. The snapshot is taken at pass entry by `capturePresentedPositionOffsets()` and
  cleared in `applyChanges`' `defer`. Presented − model would be wrong: a pass or rebalance earlier in the
  same runloop turn that grows or shrinks the window at its top re-bases the rows without a commit, and
  that rebase would read as motion. `SameTransactionResumeTests`.
  Only `.live` owners (`ListAnimationOwner.hasPassWrittenPositionBase`): attachments (`renderAttachments()`
  rewrites their base every render) and `.exit`/`.transient`/`.ghostBlock` (rebased from `render()`) have a
  per-frame base that `presentation()` trails. `AttachmentResumeBaseTests`.
- `.positionX` and `.viewportOffset` decline (positionX's transition and layer disagree on
  `positionOffsetX`; viewportOffset's model is written outside the commit cycle). Measure before enabling.
- Don't (each shipped and was reverted): `.viewportOffset` as `presented − settled`; `.positionY` as presented
  minus `newSettledY` (model gets `containerOriginY + localY`, layer `localY`); `.positionY` as
  `presented − layer.position.y` inside the provider.

`PresentedPositionResumeBaseTests`, `PresentationResumeSamplingTests`, `PresentedResumeSeamTests`,
`SameTransactionResumeTests` (see Tests for why only these reach the provider).

#### Core Animation output

`CoreAnimationCompiler` is an output renderer, never an authority: `makeCoreListAnimation` (a copy of
`CAAnimationUtils.makeAnimation`) plus `fillMode = .both`, `isRemovedOnCompletion = false`, generation
metadata, `CoreListAnimation.startTime` and `.preservesPhase`; `beginTime` unset. Position additive on
`position.x/y`, extents absolute on `bounds.size.*`, opacity absolute, on the already-scaled duration (never
scale again). `CAKeyframeAnimation` is emitted only for baked trajectories: physics flights (`KeyframeFlight`,
`Trajectory+Keyframe`) and attachment flight tracks (`installAttachmentFlightTracks`). Apart from the resume
provider nothing reads presentation into the model; no display-link renderer, no `UIViewPropertyAnimator`.
Position keyframes call `preferHighRefreshRate()`; `Info.plist` must keep
`CADisableMinimumFrameDurationOnPhone = true`.

#### Ghost blocks (departures)

Loaded departures group by contiguous old runs into rigid ghost blocks in the non-interactive, footprint-free
`exitOverlay`: one wrapper and additive position owner per block; members keep sampled local frames and fade
on fresh exit owners. Teardown is owner-, generation-, binding- and view-specific (identity is insufficient).
- A boundary link stores the ghost's local edge and a live/ghost `minY`/`maxY` witness;
  `root = witnessBoundary - localEdge`. Passes keep a usable link or migrate both sides toward **that pass's**
  anchor (ghost-to-ghost handoff included). Above the anchor a ghost hangs its `maxY` on the next `minY`; a
  replacement carries it at matching `minY`.
- A deletion-only block's boundary stays open while a survivor provisionally carries it; a later insertion
  exactly at the root seals it (delayed = same-pass replacement); a same-pass occupant seals immediately.
- Scrolling never touches witnesses or block tracks; rebases and remaps shift wrappers and ledger
  `settledRootY` by one exact delta, preserving tracks. Opacity completion does not wait for motion; an empty
  referenced block stays a nonvisual node until its dependents finish, then is collected.
- **`settledRootY` is the SAMPLED root**, right to render from, wrong to decide with: `initialGhostWitness`
  compares the run's OLD SETTLED top (`oldState`, shifted by `oldLiveEdgeCoordinateShift`) with the
  successor's new `minY`, never the anchor (which may itself be departing).

#### Carousel passes

- **A carousel pass attaches no boundary witness** (its blocks stay `.unresolved`; the viewport track owns
  the travel). Otherwise `initialGhostWitness` falls through to `newItems[0]`/`.last`, which resolves exactly
  when the destination reaches a collection edge, and the strip walks over the new window.
  `FullReplaceCarouselStripSeparationTests`. **A viewport-anchored block refuses a witness outright**
  (`GhostBlockLedger.canSetWitness`), or a second carousel re-links the first strip onto its block.
- **Carousel exit content is parked in the VIEWPORT**: ghost wrappers and carries born in an
  `isCarouselScroll` pass move to `carouselExitOverlay`, a sibling BELOW `contentHost`, at
  `contentY − transactionOffset`, so the finger no longer drags the old strip over the destination. One
  hand-off after every parking site (`makeGhostBlock` runs before `transactionOffset` exists); membership is
  PASSED IN, never derived from carry generation (the viewport block re-stamps every live carry, including
  content-space ones an earlier pass parked). A residual crossing on a short viewport is inherent.
- **The outgoing strip is everything on its way out, not just the loaded window** (`carouselOutgoingStrip`):
  adjacency uses the loaded window plus every viewport-anchored strip, and that strip lives as long as the
  track now carrying it (`retimeCarouselExitStrips` → `retimeExit`; an immediate jump tears it down).
  `CarouselChainOverlapTests`.
- Direction: the current anchor's new position vs the target index; with no survivor,
  `CoreListScrollTarget.direction` (`nil` = `.forward`); a present witness always wins. Adjacency uses normalized strip tops
  (`containerOriginY - renderedViewport`, never subtracting `Window.minY` again): forward puts the incoming
  top at the outgoing bottom, backward the reverse.
- The viewport track alone moves destination-only survivors vertically; never route them through
  crossing-survivor inference (insert opacity and horizontal/extent properties still compose).

### Programmatic viewport scrolling

`scrollTo` writes the settled endpoint immediately and emits one model-owned additive `viewportOffset` track on
`contentHost.layer` (overlap geometry for shared rows, a one-window carousel for disjoint ones; nothing
intermediate is instantiated). Gestures move settled state beneath the correction; a later target replaces it
from its current value. A pass with no `scrollTo` and no geometry-induced target change is an exact viewport
no-op. `scrollTo.pointOffset` is relative to the received top inset, converted before window construction.

**Anything that displaces screen-space content must join `displacesViewport`**
(`logicalSizeChanged || insetsChanged || hasAdditionalScrollDistance`). Omitted, loaded rows animate one by one
(looks right) while ghosts, carries and entering rows stay behind.

**One track, several output layers:** `addViewportMirrorLayer(_:)`; `carouselExitOverlay` is the only mirror.
A mirror gets the animation only (no binding, model, settled write or completion — `writeEndpoint` returns
early for `.viewportOffset`). Never add a second owner with a duplicate track. A replacement STEPS the
correction (`replacementFrom` = correction + `oldSettled − newSettled`); mirror children don't ride the
engine's base write, so `shiftCarouselExitChildren` rebases them.

Every changed positive-duration viewport replacement first remaps all detached overlay content into the new
base (subtracting the engine shift once); no branch may skip it. A crossing carry released by the viewport
track migrates to every replacement generation (else it leaks); an immediate replacement releases carries.

📖 **Read before changing:** `ListAnimationModel.swift`, `ListAnimationController.swift`,
`CoreAnimationCompiler.swift`, the transaction in `CoreVirtualListView.swift`;
`docs/plans/2026-07-20-list-animation-model-design.md`, `docs/plans/2026-07-20-additive-viewport-scroll-design.md`.

### Self-update and view reuse

`onContentDidChange` marks the index dirty and schedules one coalesced `Scheduler` flush that re-enters
`applyChanges` and remeasures exactly the dirty rows (final geometry immediately, changed properties
animated). `buildWindow` reuses views for survivors and moves, calling `apply(to:)` only when `isEqual` is
false. Scrolled-in rows attach to their stable owner (known owners rebind; new ones seed settled state).

## Item protocol

```swift
protocol CoreListItem: AnyObject {
    var identity: AnyHashable { get }
    func view() -> UIView & CoreListItemView
    func isEqual(to other: CoreListItem) -> Bool
    func apply(to view: UIView & CoreListItemView, transition: CoreListTransition)
    var pinsToBottomEdge: Bool { get }
}

protocol CoreListItemView: AnyObject {
    func update(width: CGFloat, transition: CoreListTransition) -> CGFloat
    var onContentDidChange: ((_ animated: Bool) -> Void)? { get set }
}
```

- `identity`: animation and diff key, unique. `isEqual(to:)`: content equality of an identity-matched
  survivor (reconfigure iff `!isEqual`); **no default**, deliberately.
- `apply(to:transition:)` (default no-op) updates a reused view; `update(width:transition:)` returns the
  settled height and may run twice per pass (setters early-out on equal targets).
- `pinsToBottomEdge` (default `false`; see "Bottom-edge pin"): lowest loaded index wins (as `ListViewImpl`'s `lowestPinnedIndex`).

**The measure transition** is the pass's only when the row must re-lay-out from a prior layout: content
reconciled (`reconciledIdentities`) or `contentWidth` changed (`contentWidthChangedInPass` — a horizontal
inset or width change reflows every row). Otherwise `.immediate`: views created this pass
(`freshViewsThisPass`, which outranks width), scroll-in loads, unchanged survivors, off-screen remeasures.
- `contentWidthChangedInPass` and `CoreListNodeHostView.update(width:transition:)` share a `0.5` epsilon and
  **must agree**.
- It is inferred per PASS: submit a geometry change and its animation in the same pass.
- **Attachments follow the same rule** (`attachmentMeasureTransition(serial:isFreshView:)`,
  `reconciledAttachmentSerials`); both per-pass sets clear together at the pass boundary.
- **A live attachment view is laid out exactly once per pass**: `measuredAttachmentHeight` probes a
  `.reservesSpace` run with a throwaway from `run.representative`, never the live view (which would lay it
  out `.immediate` before `apply(to:)`).

📖 **Read before changing:** `DemoRow.swift`, `docs/plans/2026-05-31-item-content-reconcile-design.md`.

## Demo app

`SceneDelegate` installs **Virtual List** (`ViewController`: manual insert/delete/replace/reorder/growth/chaos/
jump controls, a 300pt animated top-inset toggle, four one-pass mixed-action controls at 0.5 s ease-out, all
three engines) and **Physics Scroll** (`PhysicsScrollDemoViewController`); a Pipeline tab hosts
`PipelineDepthProbe`. The list gets only size and insets; chrome is a layout-derived inset plus independent
test deltas, so removing a delta restores the chrome baseline exactly.

`Auto Load` (default off) is caller-owned bidirectional loading: reached edges coalesce on the next main-queue
turn, dedupe across queued and in-flight sets, and answer after 0.2 s with five rows per edge (both edges in
one zero-duration `.preserveVisibleContent` pass). An accepted response applies even if its edge was left;
continuations are fresh requests; disabling advances a generation; replacing the engine keeps state.
`CoreVirtualListView` stays policy-free. `PhysicsScrollView` is the standalone `ScrollPhysics` consumer
(touch + trackpad + mouse wheel, both deceleration modes).

## Scroll physics replica

`CoreListDemo/ScrollPhysics/`: a UIKit-free value-model replica of UIKitCore (iOS 26.2) — per-axis drag,
deceleration, rubber band, projection. `ReleaseDecision.swift` owns the 2-D, gesture-lifetime release path
(deliberately not on `ScrollAxis`); `PanRecognizer.swift` handles input; `Trajectory.swift`/
`Trajectory+Keyframe.swift` bake rate-independent keyframe playback and splicing. Formulas come from assembly;
decompiler SIMD/FP pseudocode is not authoritative.

📖 **Read before changing any physics constant or formula:**
`docs/plans/2026-05-22-uikit-scrollview-physics-analysis.md`, `docs/plans/2026-05-23-pan-recognizer-reproduction-design.md`.

## Tests

`CoreListDemoTests/TestSupport/` injects `SyntheticClock`, a `ListAnimationController` with optional CA
emission, `TestScheduler` and UIKit/physics engines; `VirtualListFixture`/`PhysicsListFixture` (+ drivers)
expose settled and analytic state. `VirtualListFixture` defaults to `emitsCA: false` (teardown from the model
clock); `TestScrollEngine` has no render server.

- Model and CA: `ListAnimationModelTests`, `CoreAnimationCompilerParityTests` (incl. a paused-layer check).
  List behaviour: `CoreVirtualListAnimationTests`, plus core-window, content, engine and physics suites.
- **The suite is blind to the resume provider.** Fixtures never enter a render tree, so `presentation()` is
  nil (pinned by `testFixtureLayersHaveNoPresentationLayer`). A provider test needs a scene-attached window
  AND an owner bound to that layer, or it passes vacuously; assert a sampled value is non-nil in the same
  test, and verify by mutation.
- `MixedPassStressTests`: fixed-seed grammar over structural, geometry, scroll and attachment changes,
  checking C0 continuity, track preservation, CA/model parity, window integrity, the attachment invariants
  (unique serials, member ranges inside the loaded range, one space-reserving attachment per edge per
  boundary, deterministic order) and teardown.
  Failures print seed and action prefix; minimize into a focused suite before fixing. **Attachments are
  opt-in** (`includesAttachments: true`) on a SEPARATE RNG (focused suites replay the main sequence);
  `testTheGrammarActuallyExercisesAttachments` is the non-vacuity guard. Anchor modes likewise
  (`includesAnchorModes: true`, a third RNG; `testTheGrammarActuallyExercisesTheAnchorModes`).

## Non-obvious gotchas

### Clocks and Core Animation

- **Clocks: the analytic slide clock is the layer's LOCAL time**: one time per pass from the bound layer's
  `convertTime(CACurrentMediaTime(), from: nil)`, never raw media time, so model and CA agree under Slow
  Animations; per-row sampling skews cross-property guarantees. Physics flights use layer-local time too
  (`localNow()`).
- **A begin time played on another layer is converted to that layer's time** (`MotionClock`). A flight's timeline is
  on its engine host's clock; `MotionFollowerSet.install(_:clock:)`, `MotionRecording(timeline:clock:)`, `MotionBake`,
  `ProfileHeaderBake` and the content motion mirror give each layer they animate the begin time in its own time
  (`target.convertTime(time, from: clock)`), which differs under any superlayer's `speed`, `timeOffset` or
  `beginTime`. Core Animation clamps a time before a layer's own start to 0, so such tests take real times (now).
- Layer properties hold settled endpoints during animation; analytic queries go to `ListAnimationModel`.
- **`beginTime` stays IMPLICIT, so the commit resolves it**, on the clock of everything a host writes; one
  runloop turn shares one origin. The model's phase rides `CoreListAnimation.startTime` (an off-tree layer
  never resolves an origin — every windowless fixture).
  - **`rebind`** stamps `CoreListAnimationOrigin.explicit` (else `fillMode = .both` replays the curve) with
    the origin CA RESOLVED for the replaced animation (or `captureResolvedOrigins`), **not**
    `track.startTime`.
  - Keep out of grep-driven sweeps: attachment flight keyframes (`coreListAttachmentFlight`) and physics
    trajectories (`PhysicsScrollEngine`, `Trajectory+Keyframe`, `SplicedTrajectory`) re-install with past
    origins on every rebake.
  - **A flight's LAUNCH is explicit**: `beginTime` is `KeyframeFlight.startTime`, the clock `liveOffset`,
    `isComplete`, `beginTick`, `braked(stoppingAt:)` and `multiplierResetTime` use. Implicit would drift with
    the release turn's cost. `localNow()` from the top of the touch turn is vsync-locked, and right because
    the trajectory's `t = 0` (last drag update) and first presentation are each one frame off and cancel.
    **So the release turn must commit within its frame**: the first frame shows the path at that frame's time
    whenever the turn commits, so every frame it overruns is a frame of travel the content jumps at the lift
    (2026-11-21: a header recorded on the whole flight held Settings v2's release turn 35–65 ms; chat history,
    recording nothing, commits in about 1 ms). A host that records onto a launch (`MotionBake`,
    `ProfileHeaderBake`) records its head in that turn and the whole timeline after the commit
    (`MotionBakeStaging`, `MotionBakeStagingTests`).
  - **Accepted residual:** the model LEADS the screen by the commit delay δ (unbounded, measured only on the
    demo) for model-vs-screen queries (`presentedFrame(of:)`); unresumed properties lose
    `velocity × (δ_new − δ_old)` per retarget, and an equal-endpoint track finishes δ early. Don't "fix" it by
    sending hosts to `settledFrame(of:)`; the real fix (one commit-resolved origin for model and CA) does not
    exist.
  - **Don't re-stamp `ListAnimationTrack.startTime` to the commit time:** every CA callback would then come
    before the model deadline, and each teardown would wait for the re-armed timer (early stops, below).
  - `InsetRectOverlayAnimator` (`.atCommit`, `from` from `presentation()`) steps `velocity × δ` per retarget.
    Accepted; don't re-stamp.
- **Slow Animations reaches the emitted animation as `speed`, not as a longer duration**, as in
  `CAAnimationUtils`. The model works on the SCALED clock; `scaled(by:)` records `appliedDurationFactor`, the
  track carries it, the compiler divides it out (`speed = 1/factor`). Scale once per path (model:
  `ListAnimationController`; executor: `CALayer.animate`); items get the LOGICAL transition. Settled writes
  use `CoreListTransition.commit`, not `.immediate` setters, which clear the standard keys (`position`,
  `opacity`, `bounds.size.height`) and would cancel an item view's own animation.
- **A zero duration is immediate, which is the opposite of ComponentFlow.** Test
  `CoreListTransition.isImmediate`; `if case .none` animates a pass that must not.
- **CA never runs a `from == to` animation, so it never reports one stopping.** A non-fading exit
  (`opacity: o -> o`, every row leaving a full-replace carousel) and a `viewportOffset: 0 -> 0` retarget
  (whose completion runs `finishViewportGeneration`) depend on completions, so `install` drives such tracks
  from the ANALYTIC deadline (`deliversNoCoreAnimationCompletion`); `beginExit` bypasses the equal-target
  early-out on purpose. `assertOverlayInvariants` cannot see this leak. `NoOpAnimationCompletionTests`.
- **Core Animation stops a list's animations early when its view leaves the window** (a screen pushed over
  it, a tab switched away) or the app goes to the background, and reports `finished == false` at once,
  before the model deadline (measured on the simulator: `EarlyAnimationStopTests`). `finalize` cannot
  complete the track then, so its early branch re-arms the completion on the model deadline
  (`scheduleAnalyticCompletion`). Without that the completion never came again: the pass's viewport
  carries, crossing carries and ghost blocks stayed in the overlays for good, a second layer of rows over
  the live ones (News, #350: after a channel opened from the feed and closed). A completion must never
  depend on Core Animation calling back at the end.

### Scroll engine and physics

- **`ScrollEngine.offset` is per-frame stable; never sample a running animation through it, and never read
  `contentHost.bounds.origin.y` as a position** (it is the keyframe animation's base, parked at the flight's
  `finalOffset`). `PhysicsScrollCore.offset` is `physics.y.offset`, advanced once per frame. A pass reads the
  offset three times and treats differences as its own shift — consistency, not currency. Passes call
  `syncToPresentedPosition()` at entry; halt with `haltMotionInPlace()`, never `setOffset(offset)`; the
  before/after differencing in `render()`/`applyEngineShift` must stay differences (`UIKitScrollEngine` clamps
  on a `contentSize` shrink). Lurch tests measure `TestScrollEngine.liveViewportOffset`, never `engine.offset`.
- **Stopping a render-server flight is a SWAP, not a removal**: the stop is presented frames after it is
  sampled, so freezing at `liveOffset(now:)` snaps back. `catchFlight(braking:)` stops at `brakeStopTime()`
  (link `targetTimestamp` + one frame) by swapping in `truncated(at:)` on the flight's own `startTime`. Bias
  late (early costs a few ms; late is the step). Only interactive catches brake;
  `setOffset`/`haltMotionInPlace`/`tearDown` impose their own position. `presentation()` cannot detect it.
  `FlightCatchContinuityTests`; `TestScrollEngine` keeps the hard stop.
- **A touch-down catch idles the physics too** (`core.cancelDeceleration()` in `catchMotionForFingerRest`): the drag
  that would rebuild it may never begin (an ancestor's pop recognizer wins, a tracking `UIControl` refuses it), and a core
  left `.decelerating` with no driver reported `isScrollDecelerating` until the next drag and took the next tap for
  another catch (`lastTouchCaughtMovingContent`). The streak is decided before it (`beginTouchTracking`). It idles
  before `catchFlight`, so the flight's end (`onFlightChanged(nil)` → `didEndScrolling`) is reported with
  `isScrollDecelerating` already false. `CatchWithoutDragTests`.
- **UIScrollView's one-frame release hand-off is a model-write driver's compensation; a baked deceleration
  must NOT keep it.** (`-[UIScrollView _endPanNormal:]` steps once synchronously from
  `now − 1/maxFPS`; `.stepped` inherits it.) A baked `Trajectory` played from an explicit `beginTime` is
  already a delay in at its first presented frame, so the hand-off steps it FORWARD at lift. `launchFlight`
  runs `applyDecelerationHandOff` only as a settle probe, then rewinds the CORE exactly to the release state
  before baking (`engine.offset` must describe the screen). Model-vs-model checks (A/B harness, distance
  fixtures, `sampleTick`) cannot see it; `FlightLaunchContinuityTests` can.
  - **D (commit-to-display depth) is a platform constant; the Simulator is D = 0.01 frames, the device is
    inferred D ≈ 1 (unmeasured: `MTLDrawable.presentedTime` is gone from the iOS 27 SDK). Don't tune the
    opening against the Simulator.** The residual is `(D − 1) × frameTravel`. Measure with the Pipeline tab
    (`PipelineDepthProbe`, `Tools/measure-pipeline-depth.py`), captured via `simctl io recordVideo` (never
    `simctl io screenshot`, which re-renders), and always run `--sweep` (a commanded offset must come back as
    an equal gap) before trusting a near-zero reading.
  - **The probe step can END the deceleration**, so `launchFlight` re-checks `core.isDecelerating` before
    baking: `endDrag` reports `.decelerate` for a cancelling blend (threshold on the RAW last sample,
    low-passed velocity below `Deceleration.velocityFloor`) and for an overscrolled release inside
    `settleTolerance`; a `KeyframeFlight` from the resulting `.idle` core trips its precondition. Only
    `.keyframe` is exposed (`TestScrollEngine` applies no hand-off; test scale 1 hides pixel-grid effects).
    `FlightLaunchPreconditionTests`.
- **A settle at an edge must land ON the edge** (`Deceleration.settleIfNeeded`; every `step` exit goes through
  it, not `settled()`), as a `UIScrollView` bounce lands on `-contentInset`. Unclamped, a 3× grid parked
  bounces at −1/3 pt and `ChatHistoryListNodeImpl`'s `visibleContentOffset() < -0.1` check left an invisible
  94pt view eating taps. Anything thresholding an offset is exposed.
- **The bounce springs toward the edge the deceleration CROSSED** (`Deceleration.spring(dtMs:toward:)`), never one
  re-derived from the offset. A release on (or within rounding of) the min edge moving past it integrates to the edge
  in ~zero time and can still be `>= min`, which `offset < min` read as the max edge: at a chat's newest end (open max = the
  10,000,000 pt sentinel) a short quick flick whose pan began and ended at `tr=0` flew the list ~800,000 pt up its
  history (issue #99). `test_flickReleasedOnTheNewestEdge_withNoTranslation_staysAtThatEdge`.
- **Physics flights ignore Slow Animations** (accepted, unverified against `UIScrollView`): real-second
  trajectories at `speed` 1; `.stepped` uses real deltas. To change it, scale playback (`speed`), not sample
  times, and check `KeyframeFlight`'s rebake/splice time comparisons.
- **Release is a 2-D, gesture-LIFETIME decision, and `.began` is a velocity sample** (`ReleaseDecision`):
  threshold `vx² + vy²` on the RAW last sample before the 0.75/0.25 low-pass, which is guarded on a non-zero
  previous pair; the repeated-flick multiplier outlives the gesture (`beginDrag` rebuilds `ScrollPhysics`).
  `.began` contributes a sample and its translation (as `handlePan:` case 1; treating it as setup released
  short flicks at a quarter of their velocity); a force-begun pan feeds nothing. `Deceleration.spring` must
  NOT apply `vScale`; only the free-decel term and its to-the-edge sub-step do.
- **A dead axis must not answer for a live one**: x is a dead axis and `ScrollPhysics.step` ORs the axes'
  "ended" flags, so `ScrollAxis.step` reports one only if the deceleration was RUNNING (complement of
  `settled()`). Otherwise the streak clears every release and the multiplier stays 1. Streak tests must step
  the integrator between flicks; `test_theFourthFlickOfABurstTravelsFartherThanTheSameFlickAlone`.
- **Harnesses must drive production's entry points.** A foreign recognizer (the A/B view's
  `UIScrollView.panGestureRecognizer`) must call `noteTouchDown(at:)` or `core.beginTouchTracking` never runs
  and the multiplier sticks at 1 (the trackpad path never calls it either). `ScrollReplay.replay` is the integrator oracle; `ScrollReplay.replayEvents`
  drives events as `applyPanUpdate` does (the seam oracle). `applyPanUpdate` takes indirect-ness as a
  parameter (an untouched recognizer reports `isIndirectScroll == true`). Whether UIKit applies the
  fast-scroll multiplier to trackpad scroll is unverified — don't "fix" by analogy.
- `UIScrollView` clamps `bounds.origin.y` writes: set content limits before non-zero offsets in tests.
  Trackpad scroll ignores `pan.setTranslation(.zero)`: keep the engine's explicit translation baseline.
- **The mouse wheel shares the trackpad's indirect path.** `PhysicsPanGestureRecognizer` allows `.all`
  scroll types; with only `.continuous` the wheel never reached the pan and the chat history did not
  scroll on iPad. A wheel gesture gets no touch-down, the trackpad rubber-band coefficient, and the
  `shouldReceive(event:)` forced `.began` + translation baseline when a notch lands on moving content.
  **Unverified on a device** (the iPhone simulator takes no pointer input): whether a notch during
  momentum is swallowed or jumps back, how far each burst coasts, whether the first notch waits on
  `NavigationContainer`'s pop recognizer. Check those on an iPad with a mouse before changing this path.
  If bursts over-coast, the likely cause is `UIScrollView`'s discrete release clamp, which `ReleaseDecision`
  does not model (analysis §4, "Discrete / paging flick"). The News feeds share this recognizer.

### Gestures and touches

- **The limbo gotcha: never grant gesture simultaneity from the list's pan, and never declare a failure dependency on
  it.** A grant wins over refusals elsewhere (nested scroll views, `ContextGesture`'s
  `other is UIPanGestureRecognizer -> false`), so content and history scroll together; the tempting repair,
  `shouldBeRequiredToFailBy`, holds the recognizer in `.possible` until lift while `ContextGesture` runs its
  press animation on its own timers — animation without activation, the limbo. `ListViewImpl` has neither
  construct. Tap-only demo rows cannot catch a regression. `PhysicsScrollEngineTests`.
  - **Mirror half: ancestors declare it about us** (`NavigationContainer`, `NavigationModalContainer`), so the
    pan cannot recognize until the interactive-pop recognizer fails (~2pt off-axis, or at lift) — fine for a
    drag (~10pt hysteresis), unresolved at the forced `.began`. Nothing time-critical may ride `.began`
    (derived from source, not observed): the flight catch lives in `noteTouchDown`, `.began` keeps an
    idempotent catch for trackpad. The stopping tap is kept from the rows by the content host's hit test instead
    (above); recognizers on the host or its ancestors read `lastTouchCaughtMovingContent`. Don't answer it from the
    engine's own delegate.
  - **UIKit asks the `UIEvent` delegate about touches too, before the touch reaches the pan**
    (`-[UIGestureRecognizer _shouldReceiveTouch:forEvent:recognizerView:]` calls `_delegateShouldReceiveEvent:` first,
    UIKitCore 27). The engine's `gestureRecognizer(_:shouldReceive: UIEvent)` is the trackpad's and the wheel's catch and
    returns at once for `.touches`: catching there stopped the flight before `noteTouchDown`, which then recorded no
    catch, and a tap on a fling opened the row under it (`testATouchEventAskedBeforeTheTouchDown_isStillACatch`). Tests
    that call `noteTouchDown` alone skip this order; drive both.
  - **A pan that FAILS reports the lift from `reset()`**: `PhysicsPanGestureRecognizer` reports it once (`PhysicsPanTouchUpTests`), or content caught
    overscrolled stays off its edge.
  - **`delaysTouchesEnded` must stay `false`** (the recognizer default is `true`; match
    `UIScrollView.panGestureRecognizer`; asserted in `PhysicsScrollEngineTests`), or `UIControl`s in rows
    (inline bot keyboards) never see touch-up.
  - **A scene deactivating cancels a pan that is not idle, and so does its activation if no finger came down
    since** (`sceneActivationChanged`, an `isEnabled` toggle; the drag ends at rest; a host-disabled pan stays off).
    Defensive, for #127 (iOS 27.2 devices: after Home and back the chat did not scroll until reopened); the cause is
    unconfirmed on a device, where a swipe Home starting on the list is suspected of leaving the pan holding a touch
    the system took. The simulator resets the pan itself and never showed it. `SceneActivationTouchResetTests`.
    It does not cover a still finger: there the two-finger selection pan and the back swipe stay `.possible` on the
    touch, so the pan, failed (or cancelled by this), is never reset. The main window lets go of every recognizer
    holding a touch at the same scene changes (Display's `WindowTouchRelease`, `TOUCH-RELEASE` trace lines), which
    covers both; reproduced on the simulator by withholding a touch's end from the window. The window runs after
    this handler (dispatched to the next turn), so a drag still ends here, at rest, and the window lets go of the rest.

### Attachments

- **Where top attachments stick** (`updateAttachmentDisplayTop(_:)`, `CoreListAttachmentDisplayTop`): `.insets` (the
  display insets' top, as always) or `.followsFirstRow(minimum:)`, for a host whose header's bottom edge folds with the
  list (News): the anchor rides the content's top and never sits above `minimum`, and is `minimum` while row 0 is not in
  the window. It is one frame-space floor on the map (`AttachmentOffsetMap.anchorFloor`: row 0's frame top less its
  reserved space; row 0's own top pushed a reserving first run's attachment down over the row), so the solve at rest
  and the flight tracks composed from it agree, and offsets re-based deep in the list cannot reach it. Every run's band
  starts at or below that floor, so it never binds: `.followsFirstRow(minimum:)` places every attachment, at rest and
  along flights, exactly as a display top fixed at `minimum` does (pinned for overlaid and reserving attachments). Set it
  once per layout, not per frame. `AttachmentDisplayTopTests`; the demo's `-ridingAttachmentTop`.

- **Every view in the attachment chain must be a passthrough.** `AttachmentContainerView` answers
  `point(inside:)` by asking its subviews (never bounds); a host asks its hosted content's `hitTest`, not its
  `point(inside:)`. Scrolling still works when this breaks, so the list looks healthy with nothing tappable.
  `AttachmentContainerHitTestTests` covers the container; the TelegramUI host half is untested.
- **Attachment stacking resolves INSIDE the solve.** `CoreListAttachedItem.stackingGroup`/`stackingYield` (group + minimum gap);
  `AttachmentOffsetMap.y(atOffset:)` takes `min` over OVERLAPPING partners, iterated to a fixed point,
  clamped at the band top. A post-solve fix-up would be missing from the track `composedKeyframe` bakes for
  flights. **One level only** (asserted). A yielding attachment's `stickDistance` uses the adjusted bound;
  `renderAttachments` re-asserts sibling z-order every render.
- **Frame and stick distance solve at DIFFERENT offsets, deliberately**: the frame at
  `attachmentSolveOffset` (the flight's destination; the keyframe supplies the displacement),
  `stickDistanceUpdated` at the live `engine.offset`. Both via `AttachmentOffsetMap.y(atOffset:)`;
  `AttachmentKeyframeParityTests.testStickDistanceDescribesTheRenderedPositionAtEveryVertex`.

## Project conventions

- Stage task-named files by explicit path; never `git add .`/`-A`.
- Simulator B and xcodebuild flags: see Build / Test.

## Documentation authority

This file is the concise current contract. `docs/plans/` holds foundational designs and reverse-engineering
analyses, `docs/plans/CHANGELOG.md` a digest of landed work;
everything superseded is in Git history.
