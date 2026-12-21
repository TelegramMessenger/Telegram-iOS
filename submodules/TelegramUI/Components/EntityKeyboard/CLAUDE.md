# EntityKeyboard: the media panel's pinch zoom

The chat media panel (emoji, stickers, GIFs) zooms by pinch between three column counts, as MediaGrid does. Design:
`docs/superpowers/specs/2026-12-09-media-panel-pinch-zoom-design.md`. Nothing below shows up as a build error.

## Opt-in and kill switch

- `inputInteraction.allowsPinchZoom` is false by default; only `ChatEntityKeyboardInputNode` sets it (emoji, stickers,
  GIFs, GIF search). The status, reaction and other pickers that reuse these components never zoom, and their layout
  stays today's. A custom layout or a curved warp also keeps zoom off.
- Kill switch: `ExperimentalUISettings.mediaPanelPinchZoomDisabled` (Debug Settings "Media panel pinch zoom: off").
  `MediaPanelZoomLevels.isEnabled` is `allowsPinchZoom && !killSwitch`.

## The ladder (`MediaPanelZoomLevels`, `EntityKeyboardGridMetrics`)

- Three levels per grid: fewer, stock, more columns. Base counts at the 402 pt stock width are emoji 5/8/12, stickers
  3/5/8, GIFs 2/3/5, scaled by the width's own stock count, kept strictly below / above stock.
- **The stock step is today's layout at every width**: `EntityKeyboardGridMetrics.emoji` takes the old capped path
  (items at most the native size) when `columns` is nil or equals `stockColumns`; any other count fills the row,
  uncapped. Never let the stock step use the uncapped formula (420/440/1024 pt widths differ).
- The step is saved per kind in UserDefaults `MediaPanelZoomStep.<kind>` (-1, 0, 1) and survives width changes; the
  column count is recomputed from it. Fixed-size content inside a cell (a static emoji's glyph, the stars effect)
  scales by `contentScale`, 1 at stock.

## The pass model

- No per-cell flights. A zoom holds two live grids, **passes**: the resting pass and an incoming pass at the
  neighbouring level (`EmojiPagerGridPass`, `GifPagerGridPass`: containers, item layers, placeholders, `itemLayout`).
  Both are scaled as wholes about the pinch anchor and crossfaded by `GridZoomTransition` (`GridPinchZoom`).
  Crossing a level adopts the pass that is already there and builds the next one.
- The fade is the host's `zoomFade` (`GridZoomFade`). Emoji and stickers use `.window(lower: 0.45, upper: 0.55)`:
  only one pass is visible outside that window, and inside it the two swap on one smoothstep. Their cells are
  transparent, so two grids at partial opacity read as a double exposure. GIFs keep `.standard` (dense under sparse,
  the denser one fading out only past 0.75), since their opaque cells hide the grid beneath, as MediaGrid's photos do.
  The settle's keyframes are bisected where the spring crosses the window, so a fast release still follows the smoothstep.
- The resting pass uses the view's own containers; with zoom enabled the emoji view installs dedicated containers
  (index 0 of the scroll view and of the tint mirror) so a second pass can sit beside them. The search header and
  custom content stay outside the containers and do not zoom, so the header jumps at landing.
- Only the resting pass drives shared state (`drivesSharedState`: active pack, accessibility, scroll gradient,
  top panel separator); shimmer counts both passes' placeholders. Code that moves layers between containers
  (scroll-to-group, crossfade) must use `restingPass.*`, not the scroll view.
- The emoji tint tree is mirrored from the content containers by the controller on every step (transform, opacity and
  the zoom's animations).

## Controllers and session

- `MediaPanelZoomController<Host>` is shared; `EmojiPagerZoomController` and `GifPagerZoomController` are typealiases
  over the host protocols. The view conforms to the host and owns the passes.
- `MediaPanelZoomSession.canBegin` refuses: search, content animating, VoiceOver, a resting count off the ladder, or
  fewer items than the neighbouring level's columns.
- Settle is decided by the raw **scale** velocity (positive: fewer columns), like `MediaGridView.endPinch`; the
  progress velocity only feeds the animation.
- A cancel or failure returns to the source level at the start offset. Accepted deviation: after a whole-level
  crossing in the same gesture it returns to the intermediate level.
- While zooming, scroll, tap, long press, peek, the context gesture and the pager's pan are suspended. Interaction is
  resumed **before** the final layout; on resume the offset snaps only if the pinch interrupted a drag or fling,
  else an out-of-range offset springs back. `adopt` must call `updateScrollingOffset(isReset: true)`, or the pager
  reads the jump as a scroll and hides the top panels.
- A content, size, inset, layout-type or focus change, `scrollToTop`/`scrollToItemGroup` and leaving the window
  **finish the zoom first** (before the component is replaced).

## Pixel size and the swap after landing

- Both passes register items at the resting layout's `playbackItemSize` for the whole gesture, so an item in both
  shares one decode (`BatchVideoRendering`'s per-file group, `BatchVideoFileGroups`: GIFs of one file decode once).
- After landing the size is cleared and items whose `pointSize` or `contentScale` differ are replaced. A replacement
  waits outside the tree (`pendingItemLayers`) until its first frame arrives asynchronously; the old layer stays
  until then. Pending layers are dropped when a gesture begins.

## The `kCAOnOrderIn` trap

Zoom passes are laid out under disabled actions, so Core Animation never sends `kCAOnOrderIn` and a layer's
in-hierarchy flag stays false: it never plays (cells beside the viewport froze). Call `setIsInHierarchy(true)` after
`addSublayer`/`insertSublayer` and `false` before removal, on both `EmojiKeyboardItemLayer` and the GIF item layer.
Not unit-testable (needs a window and an `AccountContext`).

## Tests

- `//submodules/TelegramUI/Components/EntityKeyboard:EntityKeyboardTests` (ios_unit_test, `Make.py test --target`,
  48 tests): ladder, metrics, session, both controllers on fake hosts, file groups.
- `//submodules/TelegramUI/Components/GridPinchZoom:GridPinchZoomTests` (host `swift_test`, 16 tests). On this
  machine `bazel test` aborts at dyld (`/var/select/developer_dir` missing, as `MosaicLayoutTests`); `bazel build` the
  target and run the built `.xctest` binary directly with `DYLD_LIBRARY_PATH` and `DYLD_FRAMEWORK_PATH` pointing into
  Xcode's MacOSX platform `Developer/usr/lib`, `Developer/Library/Frameworks` and `SharedFrameworks`.

## Verification state

Verified on the simulator (iPhone 17 Pro): no cell flights; crossfade of the two grids; landings on every level of the
sticker and GIF ladders including two-level crossings and a fling; GIFs and stickers animating in both grids and after
landing; scroll, long-press preview and menu unchanged. **Device measurements (dropped frames, Instruments hitches,
the emoji 6/10/15 ladder, anchor accuracy, tint in dark themes) are pending: the owner tests on the device.** Not seen
on any screen: interrupting a settle with a new pinch, cancel, VoiceOver, the search results grid, GIF load-more after a
landing, a content update mid-zoom, the emoji grid driven by pinch.
