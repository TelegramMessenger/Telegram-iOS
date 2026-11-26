# News feeds on keyframe scrolling

## Intent

The News feeds (For you, Added; `NewsFeedListView`) scroll with main-thread `.stepped` physics. It was chosen so the
header, which follows the feed's offset, stays in step with the content. The price is that any main-thread stall is a
visible hitch: the user felt hitches in plain scrolling on a device (the For you load-more stalls were fixed in
October; plain scrolling still hitches there, unreproduced on the simulator).

Move the feeds to CoreList's `.keyframe` flights, which play on the render server and keep going through main-thread
stalls, and keep everything that follows the scroll in step, the way chat list v2 does: record the header onto the
flights.

## Goals

- Flings, their bounces and the search fold's snap play as render-server flights in both feeds.
- Everything that follows the offset stays in step with the content in every frame, stalls included: the header
  (search fold, soft edge, bottom edge), the "new posts" pill, the floating avatars' stick line and the refresh drop
  that a fling's bounce at the top grows out of the island.
- Chat list v2's header recording becomes shared code that both screens use.

## Non-goals

- Scroll to top: stays an animated pass (a 0.5 s spring) with the header following its transition, as today. From deep
  in the feed it travels through rows that are not loaded, which no engine motion can play.
- The refresh pull itself (a finger down, its release, the hold while loading, the retraction): stays main-thread
  (see Design), as v2's stories pull does.
- The header's holes for stuck avatars: removed for now (the user's call, 2026-11-20). Stuck avatars stay under the
  header's soft edge, as any content does.
- Any change to rows, layouts, data loading or the pinch and Compact / Expanded morph.
- Showing News while its API is parked.

## Anti-goals

- A follower placed from the flight's sampling ticks on the main thread. It trails the content by the commit's frame
  or two (measured up to 60 pt in the chat) and freezes on a stall, the hitch this removes.
- The header jumping where it used to move: anything the recording does not cover must end on the same frame the
  content does, never one pass later.
- A behaviour change for chat list v2 from sharing its recording code.

## Constraints

- News is parked (`newsFeedApiIsAvailable` false since 2026-11-18): the tab is hidden for every account and
  `NewsScreen` never loads. **Verification is tests and the CoreList demo only** (the user's choice, 2026-11-20); the
  on-screen checks below wait until the API is back.
- News code stays free of `#if` (`News/CLAUDE.md`, "News follows the feed API's switch"). Its pure rules live in
  `NewsFeedSupport` with host-free tests.
- CoreList's rules apply (`CoreList/CLAUDE.md`): its demo and tests build standalone, the suites run on the dedicated
  test simulator, and the engine's touch rules stay as they are (a touch that catches a flight never reaches a row).

## Approaches

1. **Render-server flights where the header stands still, `.stepped` where it moves.** Each release reads the
   flight's projected path (`releaseDecision`): a fling that starts and ends below the search fold flies on the render
   server, one that reaches the fold, the top or the pull runs stepped as today. Small and fully testable, but a fling
   back to the top still runs on the main thread and can hitch.
2. **Render-server flights everywhere, the header recorded as in chat list v2 (picked).** v2's recording moves to a
   shared module; News records its header and the views that follow the header's edge onto every flight that reaches
   the fold; CoreList learns a stick line that depends on the offset, so the floating avatars stay right inside a
   flight. Larger, and mostly checkable only by tests and the demo while News is parked.
3. **Render-server flights everywhere, followers set from the flight's ticks.** Rejected: see Anti-goals.

The user picked 2.

## Design

### Engine mode

Both feeds create their list with `.keyframe` (`NewsFeedListView`; today `.stepped`). The mode switches to `.stepped`
only while the refresh pull is on, and back to `.keyframe` once the list rests with no refresh hold: the pull's phases
after a finger pulled (`NewsRefreshModel`'s loading and retracting) are functions of time stepped by
`NewsRefreshController` on the main thread, and they also begin the refresh. This is v2's rule for its stories pull
(`ChatListV2ScreenComponent.applyStoriesPull`): set the mode before a release decides its motion, never during one.


No switch back to `.stepped` (the user's call, 2026-11-20).

### The shared recording

`ChatListV2HeaderBake`, `ChatListV2LayerRecorder` and the kink-vertex helper they use (`chatListV2InsertingKinkVertices`,
in `ChatListV2Model`) move into one shared module that depends on CoreList only, renamed for what they do (record a
layer subtree's poses at a motion's vertices and play them on its timeline). v2 uses the moved code with no change in
behaviour; its tests move with it (`ChatListV2HeaderBakeTests` and the kink tests), and v2's ListHost tests stay green.

### The header recorded

`NewsHeaderView` gains v2's three pass modes: apply (a drag, a layout, a motion's end), record (one vertex of a
recording, no side effects) and events (a tick of a recorded motion: state only, no geometry). Its pose is a function
of the offset only below its last kink: offsets below 0 (an overscroll lifts the field), the fold `[0, blockHeight]`
and the soft edge's ramp (`newsHeaderSoftEdgeAlpha`). Those three points are the recording's kinks; a flight whose whole
path lies past them records nothing, which is almost every fling deep in the feed.

Wiring, as v2's (`ChatListV2ScreenComponent.wire`):
- a flight starts, re-bakes or splices (`onScrollFlightChanged` with a flight): record it, its timeline mapped to the
  feed's reference offsets;
- a touch brakes it (`onFlightBraked`): record the braked timeline;
- each sampling tick of a recorded flight: the events pass;
- the flight ends: settle at the offset; a drag begins: end the recording at the offset;
- the header's layout or content changes during a flight: record the running timeline again;
- while a flight runs, offset reports from passes and rebalances do not apply the header (the recording owns it).

### What follows the header's edge

- **The pill** (`updatePillPosition`) sits at a distance from the header's bottom and rides the same recording: as a
  second recorded subtree or as a follower installed on the same timeline (CoreList's `MotionFollowerSet`).
- **The floating avatars' stick line**: CoreList's attachments solve against a fixed display top
  (`updateAttachmentDisplayInsets`), which News rewrites from the header's bottom on every offset report
  (`setFloatingTopInset`). CoreList gains a display top that is a function of the content offset (for News,
  `listTopInset − min(offset, blockHeight)`: it rides the content through the fold and holds past it), honoured by
  the solve at rest and by the attachment flight tracks it bakes (`composedKeyframe` samples `y(atOffset:)` at each
  vertex). News sets the function once per layout instead of a value per frame.
- **The holes for stuck avatars** (`updateEdgeHoles`, `stuckFloatingAvatarFrames`) are removed for now, with their code
  (git keeps it). Deep in the feed they change all through a fling, and which avatars are stuck is CoreList's internal
  state, which no recording of the header can read.

### The refresh drop on a fling's bounce

A fling that bounces off the top grows the drop out of the island with no finger down (`NewsRefreshModel.dropPose`,
phase `.idle`). In that phase the pose is a pure function of the gap (diameter, top, the sticker's scale, alpha and
frame): it is recorded onto the flight like the header, at the same vertices.

**How glass records** (found 2026-11-20 by a UIKit probe on the iOS 27.1 simulator, and Hopper's UIKitCore 27): a
`UIGlassEffect` shape inside a `UIGlassContainerEffect` is its view's own layer, with no sublayers; its geometry is the
layer's `bounds`, `position` and the private `cornerRadii` (`CACornerRadii`; a capsule's follow its size once the view
is laid out: 16 at 32 pt, 28 at 56 pt). The container's merge of the shapes happens on the render server. Core Animation
keyframes on `cornerRadii` are known to drive native glass with a custom shape (measured 2026-10-18; Display's
`CALayer.cornerRadiiKeyPath`). So the recorder gains two keys:
- `cornerRadii`, captured where a layer has it and played like the other geometry keys;
- `contents`, discrete, for the sticker's frames (its mask's image per `iconTime`).

The record pass lays the glass view out before each capture, so its `cornerRadii` belongs to that vertex.

**The first task proves it** in the CoreList demo: two glass shapes in a glass container, one driven by recorded
keyframes on `position`, `bounds` and `cornerRadii` through a fling, judged from recorded frames (the shape and the merge
follow the keyframes with no main-thread writes). If they do not, the work stops there and comes back to the user.

### The snap

When scrolling ends with the search half folded, the snap plays as an engine motion (`ScrollMotion.scroll`, UIKit's
0.3 s curve) instead of an animated pass. In `.keyframe` mode it is a flight like a fling, so it is recorded and the pill,
the stick line and the drop follow it; today, as a pass, the header follows its transition and the avatars' stick line
jumps to its end. This is v2's lesson from its stories strip: a pass reported once moves only what animates from a
transition.

### The pager

While the pager swipe between the feeds runs, the header follows both lists every frame, blended, as today. A swipe
that begins during a flight ends that list's recording at its offset first.

### Already in place

From chat list v2's fixes, unchanged here: a tap that stops a fling selects nothing; the fresh-post glows ride the
content in a content motion mirror; read tracking, the pill's visibility and load-more run at the flight's sampling ticks.

## Verification

While News is parked:
- the moved recording code: its tests, moved, and v2's ListHost tests; new tests for the `cornerRadii` and `contents`
  captures;
- the CoreList demo's glass proof (the first task);
- CoreList: tests for the offset-dependent display top (the solve at rest, a flight's attachment tracks, a re-bake, a
  catch) and the CoreList demo showing a sticky attachment under a moving stick line through flings, judged from
  recorded frames;
- `NewsFeedSupport`: host tests for the pure rules (the header's kinks, which paths record, the stick-line function,
  the pull's mode switch, the idle drop pose as a function of the gap alone);
- the app builds; NewsFeedSupport, CoreList and v2's suites stay green.

When the API is back, News is held to v2's on-screen criteria, on a K simulator at `-Onone`: in recordings of ten
flings to the top (slow to fastest) and the same flings under a stall proof (the main thread blocked 60 ms every fourth
tick, added when these checks run, as v2's `ChatListV2DebugSwitches`), the search field, the pill and the stuck avatars stay within 1 pt of their place relative to the content in
every frame; the snaps hold the same rule; a fling's bounce at the top grows the drop from the island in step with the
content; one recording costs at most 8 ms of main-thread time.

## Left to the builder

- The shared module's name and location, and the renames.
- Whether the pill and the drop join the header's recording (several roots) or record separately on the same timeline.
- The form of CoreList's offset-dependent display top (a closure, or a piecewise-linear value that can be compared for
  changes), and how News maps it into CoreList's offset coordinates (the resting top inset, the refresh hold).
- Whether `preloadMargin` must grow so a fling toward the top re-bakes before it reaches the fold (v2 raised it).
- Exact pull boundaries for the mode switch (where the pull begins and ends in `NewsRefreshModel`'s terms).
