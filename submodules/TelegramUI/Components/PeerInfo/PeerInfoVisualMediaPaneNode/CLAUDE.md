# PeerInfoVisualMediaPaneNode

## Media tab on MediaGrid (`PeerInfoMediaGridPaneNode`)

The profile's photo/video tab (`PeerInfoPaneContainerNode`, `.media`) runs on `MediaGrid`
(`submodules/TelegramUI/Components/MediaGrid`) when `context.usesSharedMediaGridV2`
(`AccountContext/Sources/SharedMediaGridV2.swift`): the app-config key `ios_killswitch_disable_shared_media_grid_v2`
or Debug Settings ▸ "Shared media: legacy grid" puts it back on `PeerInfoVisualMediaPaneNode` (SparseItemGrid). The
flag is read when the pane is created. Files, Voice/Video messages, Music and GIFs stay on their old panes. The screen
reaches either photo/video pane only through `PeerInfoVisualMediaPane` (`Sources/PeerInfoVisualMediaPane.swift`).

- **Levels** 3, 5 and 15 (`availableLevels`); 15 is an overview level as in the picker: a tap zooms to 5 around the cell,
  no pan-to-select, no long-press menu, no duration or live-photo badges (spoiler and sensitive blur stay). 15 still
  loads real previews (`compactLevelsRequestSharpImages`). The level stored in `VisualMediaStoredState` (2–12 from the
  old grid) maps 2–3 → 3, 4–7 → 5, 8+ → 15 (`mediaGridPaneLevelColumns`); a landed zoom stores 3, 5 or 15. The old pane
  reads it clamped to its 2–12 (`legacyGridLevelColumns`, SparseItemGrid has no level 15) and sets it at once: the
  SparseItemGrid tabs have no zoom since 2026-11-16 (below). Rotation and iPad keep the level
  (`isLandscape: false`).
- **Data** (`MediaGridPaneDataSource`): the index space is `SparseMessageList`'s total count (100 while nothing is known,
  as before). An index without a message is a hole: no image request, a shimmer cell. A state update becomes one
  `MediaGridChanges`: overlap indices whose message changed are `changed`, a count change inserts or removes at the end,
  so a hole fill never moves what is above the viewport. Hole loading keeps SparseItemGrid's rule: the hole anchor
  nearest the first visible empty index (a tie goes to the later anchor), direction `.later`, one at a time
  (`mediaGridPaneHoleToLoad`), driven by `onVisibleRangeChanged`. A content-type switch (photo/video filter) builds a new
  list and data source state and reloads at the top; results of the old list are dropped by a generation counter.
- **Images**: `DirectMediaImageCache` with the old width buckets (64/150/200/280 px by cell point width). Each `next`
  of its load signal is delivered degraded, the last one final at completion. The instant placeholder is
  `DirectMediaImageCache.blurredImmediateThumbnail(media:)` (the message's `immediateThumbnailData`, decoded and blurred
  off main in `prepareThumbnails`), served as MediaGrid's thumbnail; a message without one shows the shimmer. Cells are revealed **by rows**: a cell keeps its shimmer over
  whatever it already shows until every index of its row is ready (`mediaGridPaneRowIsReady`: the message is loaded and
  its blurred thumbnail decoded, or it has none), and a partial last row waits until the end of the list is known (not
  the placeholder count, not loading). Rows that become ready together fade their shimmer out top to bottom, 40 ms apart,
  within 0.3 s (`mediaGridPaneRevealDelays`). A cell's own image that arrives later fades in; a sharp image replacing a
  thumbnail crossfades (`CATransition`, 0.2 s). Anything set during the grid's binding pass (`isBinding`, a cache hit on a
  ready row) shows at once.
- **Header**: `tabBarOffset` is the covering inset, ported from SparseItemGrid's `scrollViewDidScroll` /
  `snapCoveringInsetOffset` (the snap of the covering inset only; SparseItemGrid's animated content-offset snap inside the
  top inset is not ported). `isScrollingLockedAtTop` maps to `MediaGridView.isScrollingLockedAtTop`; `transferVelocity`
  to `MediaGridView.transferVelocity` (a grid-owned decay with SparseItemGrid's formula).
- **Shared helpers**: the badge pieces of the old pane are module-internal under unique names (`VisualMediaDurationLayer`,
  `VisualMediaMonth`, `visualMediaRightShadowImage`, …) because `PeerInfoStoryPaneNode` keeps private ones with the plain
  names in the same module.

Tests: `:MediaGridPaneDecisionsTests` (host `swift_test`). On a Mac without `/private/var/select/developer_dir`, `bazel
test` cannot load XCTest for host tests; compile the two files with `swiftc -Xlinker -bundle` against the macOS
platform's XCTest and run the bundle with `xcrun xctest`.

**Not verified in the app**: hole loading and a scrubber jump into unloaded history (the test account's chats have
under 100 media, all local), the calendar jump, a forum topic.

## The SparseItemGrid tabs on CoreList's engine

Stories/Posts (`PeerInfoStoryPaneNode`) and the list tabs and legacy Media pane (`PeerInfoVisualMediaPaneNode`) scroll
on their grid's `PhysicsScrollEngine` (`submodules/SparseItemGrid/CLAUDE.md`) and return it as `scrollEngine`, so the
profile chains them like the Media tab.

- **No zoom** (the user's call, 2026-11-16): no pinch and no Zoom In/Out menu (the story grid screen's is gone);
  `canZoom` is false; the legacy Media pane loses its pinch and applies its stored level at once.
- **No `transferVelocity`**: the panes' are no-ops (today's profile screen behind the killswitch loses the hand-off).
- **Followers ride content motion mirrors**, one per follower, made where the view used to be added: the Stories pane's
  folder tab and bot-preview footer, and the location map with its info row (a mirror node: the info row is inserted
  above the map in the map's supernode); the list tabs' background with its island, and their corner masks, span the
  content's rect (no ±100 pt clamps: the background and masks are stretchable images, the island a portal). The search
  header that sticks under a location map's top inset, and the map's own parallax, stay placed from the offset.
- **Selection under the chain**: the list pane's selection delegate no longer toggles the engine's driving pan
  (`drivingPanGestureRecognizer`, the page's while chained: a UIKit cancel would release the page with its velocity);
  the selection's `updateIsScrollEnabled(false)` turns the grid's wish off, which ends the page's drag at rest.
- **Unpinning in today's screen** (`PeerInfoScreen`, a `UIScrollView` page with these tabs inside it): a drag down that
  begins with the pinned tab at its top is the page's, so the tabs come back down in one gesture
  (`PeerInfoPaneNode.setYieldsDownwardDragsAtTop`, the engine's `yieldsDownwardDragsAtMinEdge`: the tab's pan does not
  begin and the page's takes the drag); a touch while the tab springs back onto its top goes to the page too
  (`PeerInfoScreen.hitTest`, `isSpringingBackOntoTop`). Nested scroll views never hand a drag over, and the screen's
  redirect looked only for a `UIScrollView`, which these grids do not have: a pinned Media tab could not be unpinned
  at all, and one with a couple of photos (nothing to bounce) not even by a second touch (the user's reports,
  2026-11-18). A touch on a list gliding inside its range stays with the grid, whose engine catches its own motion: on
  Simulator B (2026-11-16, killswitch forced) a pinned Files tab scrolls and a touch landing on the gliding list stops it and
  opens nothing; the list background's rounded top rides the first row through the bounce at the top.

## The Gifts tab's drags (`PeerInfoGiftsPaneNode`)

The Gifts tab scrolls on a `PhysicsScrollEngine` too (since 2026-12-01). Its tiles are buttons tracking from touch-down
(`GiftItemComponent`'s `containerButton`), so its pan begins over controls (`panBeginsOverControls`, as profile v2's
page): until 2026-12-18 a drag that started on a tile scrolled nothing in today's screen once the tab was pinned (only
the gaps between tiles did), and a drag down from a tile in a scrolled tab unpinned the page with the gifts jumping to
their top. A tap on a tile still opens the gift (the pan begins only past its hysteresis and then cancels the button's
touch). In reorder mode a reorderable tile (any in a collection, a pinned one in All) is still the reorder recognizer's
from touch-down; a vertical drag on an unpinned tile in All, which the button used to keep, now scrolls the gifts. The
collection chips are plain views with tap recognizers, never controls, so the flag does not change them. The Send Gift
panel lies outside the content host: a drag down from it in a scrolled, pinned tab still goes to the page.
