# Plan: `ProfileHeaderView` carries the scroll for its children

Planned with Claude Fable (2026-11-21), from reading the code at b5f42d9323; nothing in it was built or run when written.
`PS` = `submodules/TelegramUI/Components/PeerInfo/ProfileScreen`.

**Goal.** In Profile v2 and Settings v2, the header's recording on a fling (`ProfileHeaderBake` → `MotionRecording`) keeps
a keyframe at every vertex for every screen-fixed layer, because each carries a `+ scroll` counter-term. Six of the
twelve such keys are children of `ProfileHeaderView`. Put the counter-term on the header view's `bounds.origin.y` instead,
so its children record screen-space positions that are constant past the fold (and compress), and only the header's own
`bounds` key changes at every vertex. Behaviour must be pixel-identical; this is a recording-cost refactor.

**Non-goals.** The other six followers (two orbit containers, photo, pattern, dimming, pocket) keep their counter-terms;
no pass is skipped (cards and gift drops need every vertex in order).

## 0. Verdict

- Bounds origin is sound: the header's frame is unchanged, so hit testing, `convert`, the loan and the edit switch keep
  working. One reader breaks and must change: `commitContentShift` (§3).
- The saving is real but not uniform. Past the fold, a long fling drops about 5 of 12 every-vertex position keys (~40% of
  position keyframes, ~30% of all keyframes). Inside the header's range the sign flips: the name, status and followers
  are constant today while they ride the page before the title's lock, and would vary at every vertex after the change;
  the same for the pull stretch, and for the avatar on a device without an island. A settle or return-to-top inside the
  range, and possibly the 33-vertex launch head of a fling from the top (the latency-critical commit), get slightly
  heavier.
- Do it behind a DEBUG switch; gate acceptance on the `PROFILE-BAKE` head ms and the encoded commit time, not only totals.
  If the head from offset 0 regresses measurably, don't ship as is (§8).

## 1. The coordinate model

**Today.** `applyHeaderMotion` (`PS/Sources/PageCore/ProfilePageCore+Pass.swift:37`) sets `input.scroll = isEditing ? 0 :
pageScroll` (:43) and passes `scroll: input.scroll` to `ProfileHeaderView.applyCollapse` (`PS/Sources/ProfileHeaderView.swift:918`).
The header's frame is `(0, 0, width, contentBottom)` in the content host, bounds origin 0 (`ProfilePageCore+Layout.swift:156`).
Each direct child is at `y_child = S(state) + s` (`S` the screen-space pose from `ProfileCollapse`, `s = input.scroll`);
on screen `y = S + s − pageScroll`.

**New.** Header `bounds.origin.y = −s` (same sign as `applyContentShift`, `minY = -shift`, Pass.swift:223); each direct child
`y_child = S(state)`, the term dropped outright (not `S + s − s`: `MotionValue.sameValue` is exact `==`). On screen
`y = S − (−s) + 0 − pageScroll`, identical; between vertices header bounds, content bounds and each child are linear on
the same vertices and begin time, so interpolation matches too.

**The header's key per writer mode** (existing `ProfileMotionWriter.boundsOriginY`, `PS/Sources/ProfileMotionWriter.swift:151`):
`.apply` writes `bounds = (x, −s, w, h)`; `.record` records key `bounds` on `headerView.layer` with `.rect((x, −s, w, h))`
(x and size from the model at record time; size is stable within a recording, a layout re-bakes); `.events` nothing.
Written unconditionally at every vertex, or the key is dropped: right after the `applyCollapse` call, after the only guard.
Written by `applyHeaderMotion` beside `applyContentShift` (the parent owns the header's geometry, root CLAUDE.md "View frame
ownership").

**Inputs that feed `scroll`.** Edit mode: `s = 0`, origin 0, the header rides the page as today. Photo expansion: `titles`
is computed at `profileTitleScroll(scroll, photoShift)` (Pass.swift:63); the shift is inside `titles.nameCenter`/`statusCenter`,
the counter-term stays plain `input.scroll`. Pull stretch (`s < 0`): origin `+|s|`, same algebra. Suction view:
`area.offsetBy(dy: scroll)` (HeaderView:975) becomes `area` (its paths are area-local). Followers:
`profileFollowerCenter(...).y + scroll` at :1023, :1070, :1083 drop the term.

**Why not frame/position** (`position.y = restY + s`): the frame would leave `[0, contentBottom]`; `super.hitTest` (HeaderView:318)
gates on `point(inside:)`, so the hit region would change; `transition.setFrame(view: headerView, …)` in `layOutHeader`
would fight it; `view.frame ==` guards would change. Bounds origin changes none of these.

**Coexisting with the layout's frame write.** `ComponentTransition.setFrame(view:)` (`submodules/ComponentFlow/Source/Base/Transition.swift:232`)
does `view.frame = frame` (keeps the bounds origin) and animates `position`/`bounds.size` only; it removes the plain keys,
not the bake's `coreListMotion.bounds`. The header draws nothing and does not clip.

## 2. Every child of `ProfileHeaderView`

Direct subviews (init :273–308 and `update`), all written by the pass with `+ scroll` today, all become scroll-free:

| Child | Written at | Today | New |
|---|---|---|---|
| `avatarContainer` (`ContextControllerSourceView`) | :934 | `collapse.avatarCenter.y + scroll` | `collapse.avatarCenter` |
| `suctionView` | :975 (`writer.frame`) | `area.offsetBy(dy: scroll)` | `area` (constant) |
| `nameContainer` | :1009 | `titles.nameCenter.y + scroll` | `titles.nameCenter` |
| `verificationMark.view`, `statusMark.view`, `badge.view` | :1023 | follower `+ scroll` | follower |
| `statusContainer` | :1037 | `titles.statusCenter.y + scroll` | no term |
| `level.view` | :1070 | follower `+ scroll` | follower |
| `statusBadgeView` ("when?" pill) | :1083 | follower `+ scroll` | follower |

No direct child rides the page today, so nothing becomes wrongly pinned. Grandchildren are in their container's coordinates
and unchanged. Nothing outside the header adds subviews to it. The layout's writes (`update`, :462–877) are rest poses at
scroll 0, valid only at origin 0: `layOutHeader` must reset `headerView.bounds.origin.y = 0` right before
`headerView.update(...)` (covers a lent page, `restGeometry == nil`, a hidden header, the gap before a re-bake); it cannot
animate (`update` animates only when `isAtRest`, `|s| ≤ 0.5`).

## 3. Geometry readers

**Needs change:** `beginContentShift`/`commitContentShift` (`ProfilePageCore+Pass.swift:243–263`) read `frame.minY` of
`contentShiftViews`, which include `headerView.pillViews`, and add `offsetChange`. Use one helper in both:
`minY = view.frame.minY − (view.superview === self.headerView ? self.headerView.bounds.minY : 0)`.

**Unaffected:** `ProfileHeaderView.hitTest` (:313); `ProfileScreenComponent.hitTest` (:4366) and Settings' (:423);
`ProfilePageContentView.hitTest`, `ContentMotionHostView`, `refusesPan` (`ProfilePageScroller.swift:318`); `movingTouchTarget`
(`ProfileScreenComponent.swift:942`); context-menu sources passed as views (`onAvatarLongPress(avatarContainer, …)`,
`openStories(avatarView:)` (`ProfileAvatarActions.swift:111`), `avatarViewForStoryCamera` (Avatar.swift:244), `badgeView`
(`SettingsScreen.swift:566`, :3801), `onStatusLongPress(statusContainer)`); `avatarTap(scroll:)`; club light
(`ProfilePageCore+Music.swift:150`); `glassSpots` (Pass.swift:201); the island suction; search title hiding; `isAtRest`;
`prepareForExpansionLoan` (:1148); `updatePaneStatus`; accessibility (`accessibilityElementFocused`, `ProfilePageScroller.swift:343`);
the loan (`lendExpansionDestination` :4613–4770, `lendLabel` :4598: ends the bake first, reads `convert`, restores into the
same header). The expansion renderer (`NavigationExpansionRendererImpl.swift:211–235`, 623–660, 819–860) is convert-based by
grep: read those ranges before step 4 to confirm followers move by transform/opacity, never raw content-space frames.

## 4. Other writers of the header's frame or bounds

`layOutHeader` (`transition.setFrame`, Layout.swift:156): compatible; add the origin reset. `ProfileScreenComponent.swift:1593/1608`,
`SettingsScreenComponent.swift:327`: only `isHidden`/`restGeometry`. `animateEditSwitchScroll`/`setEditOffset` (Layout.swift:225, 239):
the content host and pocket, not the header; the pass writes origin `−s → 0` and children together. A bake's `bounds` animation
sits under `coreListMotion.bounds`; a layout during a flight re-bakes (`ProfilePageMotion.apply`, :102–119). `settle`: the
model is parked at `−final`, and the `.apply` pass writes the same.

## 5. Steps

1. Harness on the old code (§6), no behaviour change; build, install, baseline dumps for every scenario; commit.
2. Unit tests (§7); `Make.py test --target //submodules/TelegramUI/Components/PeerInfo/ProfileScreen:ProfilePageScrollerTests`.
3. The switch in `ProfilePageCore`: `static let headerCarriesScroll` (DEBUG: `TG_PROFILE_HEADER_CARRY != "0"` plus a DEBUG
   `static var` override for the harness; release `true`). In `applyHeaderMotion`, right after `applyCollapse(...)`:
   `writer.boundsOriginY(self.headerView, carries ? -input.scroll : 0.0)`. Pass `childScroll: carries ? 0.0 : input.scroll`
   to `applyCollapse` (keep `scroll:` for `isAtRest`).
4. `applyCollapse`: the `+ scroll` sites (:934, :975, :1009, :1023, :1037, :1070, :1083) become `+ childScroll`; doc comments
   at :97 and :914–917.
5. `layOutHeader`: reset the origin to 0 before `headerView.update` (disabled actions, only if not already 0).
6. `beginContentShift`/`commitContentShift`: the §3 helper.
7. Build, install (whole-`.app` copy) on 3A36B4F5-C2D0-41AA-8203-E46EA58CD43D; run the harness in every scenario with the
   carry on; diff against step 1; read the in-build A/B line.
8. Recorded frames (`simctl io recordVideo` + `tools/animation_sheet.py --track`), Settings v2 and @monk: a fling from the
   top; past the fold and a catch; a settle inside the range; a pull and release; photo expand/close on a scrolled page;
   the edit switch from a scrolled page; the chat-title expansion open/close from a scrolled profile; a music-island
   content shift if reproducible. Track the title and avatar against the bar.
9. Cost: `SIMCTL_CHILD_TG_PROFILE_BAKE_LOG=1`, the same flings with `TG_PROFILE_HEADER_CARRY=0` and `=1`: head ms and whole
   ms separately, per-key keyframe counts.
10. Remove the off branch in its own commit (the flag and `childScroll`); update the PS CLAUDE.md section "The header baked
    on the page's motion".

## 6. Verification harness (DEBUG only)

`TG_PROFILE_HEADER_DUMP=1` registers `notify_register_dispatch("org.telegram.profile.header-dump", …, .main)`; fire with
`xcrun simctl spawn <udid> notifyutil -p org.telegram.profile.header-dump`. A core dumps only if `pageScroller.window != nil`,
not baked, moving, dragging or lent. For each `(offset, expand)`: run the header part of the pass in `.apply` (a DEBUG
early return right after the header's bounds write: no orbit recording, card sampling or `isOverPhoto` dispatch), without
moving the scroller; window rect = `layer.convert(layer.bounds, to: contentHostLayer)` offset by `−state.offset` and the
content host's window origin; walk `headerView.layer` recursively, keyed by index path + class; print `minX minY width
height opacity hidden` at `%.4f`; then `pageMotion.apply(afterLayout: true)` to restore. Write to
`NSTemporaryDirectory()/profile-header-dump-<host>-<n>.txt`. In-build A/B: each state with the override off and on,
logging `PROFILE-HEADER-DUMP states=… maxDelta=…`.

Offsets (`L = nameRest.y − lockY`, `C = collapsedScroll`, `H = hiddenScroll`, `P = pinnedOffset ?? maxOffset`):
`−160, −80, −32, −1, 0, 0.5, 1, 4, 8, 30, 67.5, 100, 129.6, 135, 136, L−36, L−18, L−0.5, L, L+1, C, C+10, C+20, H, H+50,
P−32, P−16, P, 1000, 3000, maxOffset`. Expand 0 everywhere; 0.3, 0.7, 1.0 at offsets ≤ 200. Scenarios: Settings v2, @monk,
edit mode (never save), search active, photo expanded, no Dynamic Island via DEBUG overrides
(`TG_PROFILE_HEADER_DUMP_ISLAND=pill|none`), a forum topic if at hand. Tolerance 0.001 pt on rects, exact on opacity/hidden.

Recorded-flight check: a DEBUG tap in `ProfileMotionWriter`'s `.record` branch; the harness records a synthetic timeline
over the offsets above (1/120 s apart, expand 0 and an expand ramp); print per vertex the screen-space composite
`child.position.y − headerBounds.minY − offset_i` for direct children and raw values below; per key the change-vertex
count. Before and after match within 1e-6; the counts are the saving.

## 7. Tests

Unit (`ProfilePageScrollerTests`): `boundsOriginY` in each mode; a synthetic parent carrying its child (child compresses to
its ramp and ends; parent's `bounds` keeps every vertex; played child − played origin − offset equals the old formula at
every vertex); a constant child installs no animation; a brake keeps the parent's key on the shared prefix. On the
simulator: everything in `ProfileHeaderView`/`ProfilePageCore`, the dumps, the loan, the edit switch, the content shift, hit
testing (avatar tap and long press, topic pill, Settings' status long press, level and badge taps, a drag starting on the
name scrolls the page), VoiceOver frames (or noted unverified).

## 8. Risks (ranked) and rollback

1. Launch-head cost from offset 0 (titles gain keyframes before the lock). If worse, carry only the avatar and suction in a
   sub-container and leave the titles as today (~2 keys saved).
2. `commitContentShift` wrong by `offsetChange` if step 6 is missed (music island / balance change on a scrolled page).
3. A layout without a following pass leaves a stale origin if the step-5 reset is missed.
4. A conditional or misplaced header write drops the key and the header flies with the content.
5. Expansion renderer assumptions; confirm by reading, then frames.
6. Swift/build: warnings are errors (DEBUG-only code in `#if DEBUG`); no `[weak self]` local closure capturing a mutable
   local (root CLAUDE.md Swift 6.4 miscompile); rebuild after `Make.py test` before installing.

Rollback: before step 10, `TG_PROFILE_HEADER_CARRY=0` or flip the constant; after, revert that commit.

## 9. Expected saving

Avatar container constant once `suction == 1` (`s ≥ 135`, with an island); suction view constant always; name, status,
marks, badge, level, pill constant for `s ≥ L`. On a 307-vertex Settings fling: ~12 × 290 → ~7 × 290 plus ramps, ~1,400 of
~3,500 position keyframes, ~30% of all keyframes, ~10–12% of the recording's main-thread time. Worse than today: `s < L`
for the titles, the pull (`s < 0`), `island == nil` (the avatar varies throughout); edit mode equal.

## 10. Outcome (2026-11-22)

Built as steps 3–6, with the advisor's order: the cost gate first, then the harness, then frames.
- **Gate (keyframes, exact):** each installed recording counted as installed and with the scroll put back on the children
  (a child's position less the header's origin at the vertex). Settings v2 / @monk: a fling past the fold 2,932 vs 4,422
  and 2,453 vs 4,168 (head 418 vs 583, 330 vs 561); a flick from 114 pt 3,080 vs 4,311 and 1,150 vs 1,753; back to the
  top 6,821 vs 6,561; a settle from 36 pt 1,944 vs 1,624 and 2,042 vs 1,562 (head 821 vs 689, 872 vs 674); a pull's
  return 1,768 vs 1,532 and 1,815 vs 1,429.
- **Time:** the head's `PROFILE-BAKE` ms (medians of five) 4.36 vs 4.74 for the flick and 2.99 vs 4.57 for the settle,
  within noise at load 20. Time Profiler, three runs per mode, six tails each: 149/156/185 ms off, 192/166/183 ms on;
  commit 19/22/24 vs 26/18/22. No difference shows on the simulator; the ~7 ms the net keyframes predict for that mix is
  an estimate under the noise.
- **Harness (§6, in `.apply` and `.record`):** Settings v2 (961 states, 30 layers), Saved Messages (964, 23), @monk
  (1,242, 36): every visible header layer's rect equal off and on (0 pt), opacities and hidden flags equal, every
  recorded key's values equal (children less the origin). Without an island only the hidden suction view's frame
  differs. Removed after.
- **Frames:** Settings v2 flings up and back, a flick, a settle and a pull with the carry on: the docked title holds in
  the bar through the release and the head→tail swap; the titles undock with the first card and the avatar leaves the
  island frame by frame. Edit mode's switch from a scrolled page, off and on: the same (the title disappears in one
  frame in both; Settings dissolves only the page content).
- **Loan:** read, not run (Saved Messages opens its profile with a plain push; no other chat may be opened on the real
  account). The renderer places followers through `convert` and transforms; the return restores frames and lays out
  synchronously (`ComponentHostView`'s state update re-enters `_update`), so the pass carries again in the same turn.
- **Ruling:** step 10 (removing the off branch) is not done. The keyframe saving is real and the change exact, but no
  time saving shows; keep or revert is the user's, and `TG_PROFILE_HEADER_CARRY=0` lets them compare on a device.
- **Not exercised at run time:** the chat-title expansion's loan, a catch mid-flight (unit test only), the photo's spring
  on a scrolled page, the music island's content shift, taps on a scrolled header, @monk's recorded frames, any device.
  The new unit tests pin the coordinate model and were never red (the code they cover predates them).
