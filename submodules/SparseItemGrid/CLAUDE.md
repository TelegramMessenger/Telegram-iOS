# SparseItemGrid

The grid of the profile's Stories/Posts tab (`PeerInfoStoryPaneNode`), its list tabs (Files, Voice, Music on
`PeerInfoVisualMediaPaneNode`, and the legacy Media pane behind the shared-media killswitch), the story list screens
(Settings ▸ My Stories, story search, a location's stories) and the scrubber the picker shares
(`SparseItemGridScrollingArea`).

## Scrolling is CoreList's engine

`SparseItemGrid.scrollEngine` is a `PhysicsScrollEngine` (`.keyframe`: a release plays as a render-server flight); the
one `Viewport` puts its items into the engine's `contentHost` and runs its passes from the engine's callbacks
(`onScroll`, the drag's begin and end, `onFlightChanged`). There is no `UIScrollView` in the grid.

- **Positions come from `engine.offset`, never from the content host's bounds**, which a flight parks at its
  destination; hit tests and frames in the grid's view use `engine.presentedOffset` (where the content is on screen).
- **Binding ahead**: while the content moves the grid binds a screen above and below and the running flight's
  destination (the render server presents the content ahead of the main thread, which a stall stops altogether); at rest
  the viewport plus a row above (VoiceOver lists the bound row beyond each edge) and the spare row below. Hole loading
  stays on the viewport.
- **A motion's end** (the covering inset's snap) runs only for a flight that reached its own target, a drag that ends
  without motion and the scroller's end. A catch, the grid's own writes and anyone's halt (the chain's, a disable)
  report `onFlightChanged(nil)` from inside the engine's halt, whose teardown goes on after it: a snap played there was
  left half made.
- **The top inset's snap** (`snapTopInset`: the list tabs, whose top inset is the pinned tab strip) is a programmatic
  `.scroll` on the engine, never while the grid cannot scroll, moves, is dragged, or is chained (the chain's release
  decides its rest, as for the Media tab, and the chain ends the grid's drag before it installs its flight).
- **Write the wish to the engine on a change only.** `PhysicsScrollEngine.isScrollEnabled = false` halts the engine on
  every write; the grid re-applies its wish (host, a lifted reorder item, the lock) on every pass. Writing it each pass
  halted every flight at its first binding pass, and the halted flight's snap recursed until the stack ran out.
- A grid whose content fits does not drag (`panShouldBegin`); scroll-to-top is the Media tab's (a jump to at most two
  screens, then a 0.3 s cubic ease-out on a main-thread display link); a grid leaving its window halts its motion.
- There is no zoom: no pinch, no zoom transition. `setZoomLevel(level:)` sets the column count at once (the legacy Media
  pane's stored level); `transferVelocity` is gone (the panes' are no-ops).

## Under the profile's scroll chain

The panes return `itemGrid.scrollEngine` (`PeerInfoPaneNode.scrollEngine`), so the profile links them like the Media
tab (`ProfileScreen/CLAUDE.md`, "The scroll chain"). The grid follows MediaGrid's trailer rules: the lock
(`lockScrollingAtTop`) turns its scrolling off only unchained; chained it zeroes the grid only as the lock begins and
only at rest (the lock lives in the layout pass, which also runs from the grid's own scroll callback mid-drag); joining
or leaving a chain re-applies the wish (`onChainMembershipChanged`); an item lifted for reordering turns the wish off,
which ends the page's drag.

## What follows the content

Views placed from the offset per frame trail a render-server flight by a frame or two (CoreList measured up to 60 pt).
They ride the content instead: the header text sits in the engine's content host at its content position; a host's
followers go into a content motion mirror (`addContentMotionMirror`, `SparseItemGridContentMirrorView`: framed as the
grid in a shared superview, passing touches through to the grid) at their position with the grid at offset 0
(`contentBottomAtTop` for the content's end). Each pane makes one mirror per follower where the view used to be added,
which keeps its place among the pane's views. What is not a translation of the content stays per frame: the covering
inset, a location map's parallax and overscroll padding, and its search header, which sticks under the top inset.

## VoiceOver

The viewport's node is the container (ASDK forwards the view's `accessibilityElements` and `accessibilityScroll:` to
it), as MediaGrid's: elements read their frames when asked; a focused item scrolls into the uncovered on-screen band
with 22 pt of the next row showing in VoiceOver's direction before the host's `accessibilityItemFocused` hears where it
is; the three-finger swipe pages the band.

## Tests

`//submodules/SparseItemGrid:SparseItemGridTests` (hosted `ios_unit_test`; `@testable import CoreList` drives the
engine with `applyPanUpdate` and `sampleTick(now:)`). A halt reads the live offset from the real clock, not from sampled
ticks: a test that halts a flight must start it where the halt should find it.
