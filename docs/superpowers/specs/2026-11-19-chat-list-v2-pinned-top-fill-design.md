# Chat list v2: the pinned colour above the first row

## Intent

With pinned chats at the top, v2 shows a black band above the first row: under the glass header from the status bar
to the folder tabs, and in every pull past the top. The old list fills that area with the pinned rows' colour
(measured on the simulator: 0–4 in v2 where the pinned rows are 28, dark theme; light theme has the same gap, white
over grey). v2 should look like the old list there, in every state.

## What the old list does

`ChatListNode` (CLN:3618-3657) turns on ListView's `keepTopItemOverscrollBackground` with
`theme.chatList.pinnedItemBackgroundColor` when any of the three top entries is a pinned chat, a pinned topic or a
pinned archive row that is not hidden by default. The side list's "All Messages" row and entries that are not chats
take a slot without counting. The side list never has it. ListView (LV:1548-1611) then draws a block from its top edge
down to the first row's top, following that row through drags, flings, bounces and animated updates; with the first
row unloaded the block has no height.

## Goals

- The same rule and colour as the old list, on every v2 page that is not the side list: folders, the archive, the
  inline forum, pushed forums.
- The block follows the first row exactly: drags, flights on the render server, the bounce, the stories pull, and the
  row's own slide when an animated update moves it.

## Non-goals

- The header's edge tint (already follows the pinned rows, `pinnedFractionMaybeChanged`).
- The old screen: unchanged.

## Anti-goals

- A block that trails the first row by a frame or more during a fling, or covers a row.

## Approaches

1. **A fill that rides the list's scrolling (picked).** A view behind CoreList registered with
   `addContentMotionMirror`, so every scroll motion is replayed on it; the fill inside it is placed at the first row's
   content frame and copies that row's own `position.y` slide in animated passes. The pattern of the News feed's
   fresh-post glow (`NewsFeedListView.updateFreshGlows`).
2. A fill hung off the first row (a CoreList attachment, or a layer in the row's host reaching up): follows the row
   in every case, but draws above the rows, so a newly pinned chat fading in at the top would sit under it. Not
   picked.
3. A fixed block behind the header: covers the band at rest only; pulling down opens a black gap. Not picked.

## Design

- **`ChatListV2ListView`** (ListHost) gains `topFillColor: UIColor?` (nil: no fill). It owns a mirror view below
  `coreList` (same frame, `isUserInteractionEnabled = false`, registered once with `addContentMotionMirror`) holding
  one fill view. After every pass and whenever the loaded rows change, the fill is laid out: hidden without a colour or
  with row 0 unloaded; otherwise its frame in content coordinates ends at row 0's `contentFrame(of:).minY` and reaches
  one list height above it, and row 0's additive `position.y` animations are copied onto it (replacing earlier copies).
- **The rule** is a pure function in `ChatListV2Model`, tested on the host: given the three top rows as kinds (pinned,
  not pinned, not counted) and whether the page is the side list, whether the fill shows.
- **`ChatListV2PageData`** maps the top entries to those kinds on its queue (as CLN:3620-3650 reads them) and carries
  the colour (the state's theme `pinnedItemBackgroundColor`, or nil) in `ChatListV2PageUpdate`; `ChatListV2PageView`
  sets it on its list when it applies the update.
- Turning the fill on or off is immediate, as in the old list.

## Left to the builder

- How the fill's frame is written alongside the copied slide (the News glow's order: frame, then remove old copies,
  then copy).
- Tests: the rule (host) and the fill's frame against row 0 at rest, scrolled, pulled and with no row 0 (ListHost
  iOS tests). The sim check compares v2 with the old screen from recorded frames: at rest, a pull, a fling to the top.
