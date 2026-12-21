# ProfileScreen (Profile v2)

**The default since 2026-12-09** (the user: "Switch on profile v2 by default (keep a server-side killswitch)"; it was
off from 2026-11-17): every profile opens here. The server's killswitch (`ios_killswitch_disable_profile_v2`, any value,
`false` too) brings today's `PeerInfoScreenImpl` back for every profile, and Debug Settings ▸ "Profile: legacy screen"
(`ExperimentalUISettings.profileLegacy`, its own key: the old opt-in `profileV2` is no longer read) for one device
(`ProfileV2Killswitch.opensProfileV2`, `profileScreenRoute` in the factory, both read at every open, so either takes
effect at the next open). Under the opt-out a bot whose profile is its widget page still opens here, where that page
lives (the user, 2026-11-18: its cached full user has a widget while widgets render and the widget API is not parked,
or the debug page is armed; a bot not cached yet opens on today's screen); under the killswitch it does not.

## The page core (2026-11-20)

The page every profile-like screen shares lives in `Sources/PageCore/`, out of the profile's screen view, so the
Settings tab (Settings v2) draws the same header with the same motion. The design is
`docs/superpowers/specs/2026-11-20-settings-v2-design.md` §4.2; the move is plan 1 (`…-settings-v2-1-shared-core.md`).
- **`ProfilePageCore`** (`ProfilePageCore.swift` and its extensions) owns:
  - **state and views:** the scroller, the backdrop, the header, the photo, the top dimming, the content host
    (`pageContentView`) and its pocket, the motion clock, the gifts on orbits, the pattern, the music island and the
    club, the upload and the stories;
  - **behaviour:**
    - `+Pass`: the header's per-frame pass, the pattern, the orbits, the content shift, the cards' sampling;
    - `+Gestures`: the pull, the release, the touches, `pageDidScroll`;
    - `+Photo`, `+Music`, `+Avatar`;
    - `+Layout`: the header's layout, the content size, the look's glass, the edit switch's slide and offset.
- **`ProfilePageMotion`** is the bake's orchestration (flights, brakes, the photo's spring, re-bakes). It is tested on
  synthetic inputs in `ProfilePageScrollerTests`.
- **`ProfilePageCoreHost`** is what a screen's view gives: gates (lent, editing, searching, selecting), its tabs' pin
  and scroll chain, its cards (`ProfilePageCard`), the island's anchor, layout requests, and the calls below.
  `ProfilePageCoreController` is what a controller gives: gifts, music, avatar setup, menus, the bar's appearance,
  routing of the core's `ProfileAction`s.
- **Seams that must stay synchronous and in today's order:**
  - the cards' sampling runs inside the pass's `CATransaction`, and in `.record` at every vertex;
  - on each scroll, `pageCoreHoldsScroll()` (the loan's hold) runs before the photo's check and
    `pageCoreWillApplyScroll()` (the tabs' container) right before the pass;
  - `layOutHeader` runs where the header's steps ran in `layOutPage`, and the host lays its cards out with its result.
- **Still the profile's** (they use the core's views through `core.`):
  - the chat-title expansion's loan;
  - the hit test;
  - the status bar;
  - edit mode's session and its builders;
  - the action buttons;
  - the tabs.

  The profile's view keeps forwarding accessors for the moved state (`self.core.x`); unused ones are a pending cleanup.
- **A new host without tabs, buttons or a loan:**
  - pinned fraction: the header's own;
  - pinned offset: nil;
  - no chain;
  - no glass views;
  - an island anchor of nil;
  - `reservesButtonsBand: false`.
- **Checked against Simulator B recordings before and after each move** (`.superpowers/reference/settings-v2-core/`, git-ignored).
  - The measures: end state, the follow curve against the card, the largest step, and gaps.
  - When a scenario's end state differs, rebuild the previous commit and record it under the same load before blaming
    the move. axe's swipe speed changes with the Mac's load, and S6's rest flipped between runs of the same build.

## Settings v2 (2026-11-20)

The Settings tab rebuilt on the page core: `Sources/Settings/` (`SettingsScreen`, `SettingsScreenComponent`), with its
rules in `submodules/TelegramUI/Components/Settings/SettingsModel` (rows, the suggestion, the Add Account limit, the
tab's badge, the switch; host tests). The spec is `docs/superpowers/specs/2026-11-20-settings-v2-design.md`, the parity
list `docs/superpowers/reports/2026-11-10-profile-v2/Q-settings-inventory.md`.
- **Off by default.** Debug Settings ▸ "Settings v2 [Restart App]" (`ExperimentalUISettings.settingsV2`); the server's
  `ios_killswitch_disable_settings_v2` switches it off (`SettingsV2Switch`: the remembered killswitch wins until the
  configuration arrives). Latched once per process at launch (`SharedAccountContextImpl.latchSettingsV2`, as chat list
  v2's). `TelegramRootController` builds `SettingsScreen` or today's `PeerInfoScreenImpl(isSettings: true)`; the tab is
  identified by identity (`=== accountSettingsController`), never by class. On a shared simulator use the DEBUG launch
  override `SIMCTL_CHILD_TG_SETTINGS_V2=1 xcrun simctl launch …` (one launch, no persisted flag). With
  `SIMCTL_CHILD_TG_SETTINGS_V2_FAKE_ROWS=1` as well (DEBUG) the page adds a password check's notice and this account again
  as a fake other account whose switch, log out and dismiss only log (`SETTINGS-V2 fake …` through NSLog): the rows a
  one-account simulator never shows. `…_FAKE_NO_BIRTHDAY=1` starts edit mode as for an account without a birthday (Done
  then saves nothing), and `…_OFFSCREEN_PHOTO_SETUP=1` calls the chat list's photo suggestion 8 s after launch, while
  Chats shows (check the picker from the accessibility tree: the chat list is behind it).
  `…_FAKE_PENDING_UPLOAD=1|early` starts a fake accepted upload (40 %, nothing uploaded, ended after 30 s) 3 s after
  launch or at once from the screen's init, before its page exists: the avatar's ring once Settings opens.
  `…_FAKE_EMOJI_PHOTO=1` makes the shown photo one made from an emoji (a green-to-blue background) for the emoji
  editor's start. Reach the public photo through the Settings row: the `tg://settings/privacy` link's Privacy screen
  has no Set Public Photo callback (today's too).
- **A tab off the screen has no navigation and no window.** A tab bar keeps only its shown tab in the hierarchy, so
  while another tab shows (a chat accepting a suggested photo, the chat list's photo suggestion) Settings v2's
  `navigationController` and `window` are nil and `push`/`present` do nothing. `ProfileActionEnvironment` falls back to
  `fallbackNavigationController` (the root controller, `SettingsScreen.parentController`, as today's), and the photo
  viewer to the main window. Its status bar style also reaches the screen only through the tab bar controller, which
  copies it on a tab switch alone (`SettingsScreen.applyStatusBarStyle`).
- **The docked title slides; it is never hidden** (the user, 2026-11-20): it stays centred while it fits the room between
  the bar's keys and otherwise slides into it (`ProfileCollapse.titleShift`); a status line wider than the whole room
  shrinks. Settings measures its keys (`SettingsBarKeys.titleRoomInsets`: the text Edit key, the Duo's side column and
  status island), and so does the profile (`ProfileBarKeys.titleRoomInsets`: back on the left, the set's keys on the
  right, built with the bar's own flags, Post Story included). Counted as icon keys, a channel's title ran under Post
  Story beside the text Edit key (the user, 2026-12-04). The title's size keeps to the narrower room of the open tab's
  two sets (`titleRoomWidth`: no truncation or shrink changes with the keys); its place follows the set the bar shows
  (`syncTitleDock`, `ProfileBarKeys.showsPaneSet`), sliding over 0.3 s as the keys swap, so it goes back to the band's
  centre once the tabs pin and the page's keys leave (the user, 2026-12-04).
- **Other accounts' rows:** the card row takes the tap (switch) and the long press (the menu over that account's chat
  list); the hosted `ItemListPeerItem` takes only its swipe (Log Out), and the card's tap gives way while it is revealed
  (`ProfileInfoRowCustomContent.defersTaps`). An `ItemListPeerItem`'s `action` fires only from a list's selection, so
  hosted outside a list it never handles a tap itself.
- **What a host must write into the core itself** (plan 1's review, I-1): `snapshot` (with its own status line),
  `cardColorAtScreenY` on a coloured look, `pocketHeight` (with tabs `pocketPinnedExtension` too, in it: the soft edge
  reaches over the pinned tab strip to 2 pt past it, as today's does, the user's 2026-12-09; the pass keeps the extra
  above the screen until the tabs pin, `profilePocketLift`; a view inside the pocket that must stay at the screen's top
  goes in `pocketScreenFixedView`, cleared when it goes), `avatarActions`, the header pattern (`updateHeaderPattern`),
  `collapsedScroll`/`hiddenScroll` from `layOutHeader`'s result, and the gifts' gesture (`wireGifts(on:)`).
  `layOutHeader` does not store the snapshot it is given.
- **The page:** the cards are one `ProfileSectionStackView` passed to `layOutHeader` as its one leading card, so the
  content bottom and the collapse stops are the header layout's. Rows come from `settingsSections(settingsFacts(...))`
  and are drawn by `SettingsRowBuilder` with today's titles, icons and labels; each row's tap is a `SettingsRowAction`
  (a destination, `switchAccount`, `dismissSuggestion`, `openBot`).
- **Shared with profile v2, not copied:** My Profile's edit builders (`ProfileMyProfileEditPage`), the photo setup
  (`ProfileAvatarSetup` over a `ProfileActionEnvironment` whose `hostController` is the Settings screen; with the
  public photo `.fallback` and the accepted suggestion `.accept` modes), the header taps (`ProfileHeaderTapHandler`),
  the gifts on orbits (`profileOrbitGiftsSignal`), the disclosure row's title pill, another account's member row.
- **The chat accepts a suggested photo through `SettingsTabScreen`** (AccountContext), which both Settings tabs adopt;
  `ChatController` never casts to a concrete class.
- **Deliberate differences from today's:** the collapsed bar keeps the name and the status line (profile v2's look,
  not today's fading subtitle); a coloured look colours only the header, as the profile's (below), the cards keeping
  the standard look, the status bar white over the colour (dark in a regular-width split, as today's: the user's call);
  the photo setup has no fly-in onto the avatar (profile v2's Decision 3).

## Only the header is coloured (2026-11-26)

The designer's patch (`ProfileColorExtent.header`, the user applied it as delivered): a profile colour or a collectible
paints the header alone, its gradient fading through a blurred edge (`ProfileHeaderColorFade`, σ 24 pt, its middle
24 pt below the first card's top) into the standard page; the cards, the tabs and the page under them keep the
standard look (`profilePageLook`), so the page turns plain while pinned as a standard profile's. A first personal
channel card is measured from its card, under its section title, so the colours reach into the channel's block as they
reach into a first info card (the user, 2026-12-01).
- **The colours** are `ProfileHeaderColorView` (the core's, at the bottom of the scroller's content: they scroll and
  stretch with the header). They stay whole until the look switch below and leave with it, in its 0.3 s, not with the
  scroll (`ProfilePageCore.headerColorHasLeft`, `applyHeaderColorPresence`; the user, 2026-12-01: "Make the colored
  background animate non-interactively too", where they had faded by `profileHeaderColorPresence` with the scroll).
  Their opacity is kept out of the page's pass, so no bake holds it under the switch's fade.
- **The pocket (the soft edge under the bar) has no tint while the colours show** (`pocketTintPresence`); its page
  colour comes in on the same switch. Its alpha follows the scroll and a release's flight crosses its 20 pt in about
  25 ms, so a tint over the colours came in as a grey band over the still-coloured header for the switch's 0.3 s (the
  user's "the edge effect color may snap", 2026-12-01). The top colour the pocket used to lay over its page colour
  (`headerColorPocketView`) is gone with it.
- **The latch reads where the content is on screen** (`presentedOffset`), every frame of a flight
  (`pageCoreFlightFrame`, a display link the core runs while the page flies). In a keyframe flight the engine's model
  offset holds the flight's start until it ends, so the latch (the title's switch, the colours, the pocket's tint)
  switched only after a release's deceleration had carried the header past it.
- **The header's look** turns standard once less than half of the colours is left (`ProfileHeaderColorLatch`, back
  above 0.62), by a look switch the scroll dispatches (`updateHeaderColorLook`), and with the photo open, which fades into
  the standard page (`pageCorePhotoNeedsUpdate` runs the switch as it starts to open or close).
- **Edit mode shows the standard look** (the user, 2026-12-04: the colours are the regular view's), as today's profile,
  whose edit mode has no cover: while `isEditing` the profile's own colours are not laid out (no colour view, edge or
  latch), and what edit mode shows of the look takes the standard one (`barGradient`: the bar's glass and keys, the
  status bar, the soft edge under the bar).
  - The rest page's views that leave in the switch (the titles, the buttons, the island, the pills) keep the look they
    showed (`editLeavingLook`, taken before the photo's collapse): the standard one turned them light in the switch's
    first frame at rest, and the colours turned them purple from the open photo.
  - The colours leave and come back with the switch (0.3 s) by a fade of their own (`animateEditSwitchHeaderColor`), the
    colour view out of the profile's dissolve: crossed with it, the colours showed in mid-switch from the open photo.
  - `headerColorGradient` stays the profile's own in edit mode: the pattern tints its icons from it as it fades out over
    the colours (0.2 s); from white they flashed light (Settings v2, whose dissolve does not take the pattern).
  - The bar's glass fades in the same 0.3 s (`isSwitchingEditMode`, `fadeAppearance`) from the photo's collapse on, so
    the bar goes from the glass over the photo to the plain one with no frame in the colours.
  - Settings v2 does the same for its colours, bar and soft edge (its dissolve does not take the colour view); it has no
    buttons, and its titles leave at once on the switch, so it keeps no leaving look.
- **Opened from a chat's avatar** the page starts on the open photo, decided before the layout takes its look
  (`settlePhotoExpansion`): it lays out once and is lent to the chat's expansion before any other layout, so a look taken
  before the decision kept the buttons, the island, the pills and the titles in the profile's colours over the photo
  for the whole expansion, and they snapped as it landed (the user, 2026-12-04). The copy of the top's dimming that flies
  with the photo (`lendTail`) is always shown, as the page's own: neither reads the photo's lightness, so the two cannot
  disagree (until 2026-12-08 both left it out over a light top, and when only the page did, the copy vanished as the
  photo landed).
- **Over the open photo** the name takes white or dark by the photo under it (`titlesOverPhoto`'s `nameOnDark`), except
  in the dark theme, where it keeps its white (`profileNameIsWhiteOverPhoto`, the user, 2026-12-01; a coloured profile in
  the light theme follows the photo, black over @durov's light one). **The status line reads the name's decision** (the
  user, 2026-12-08: white like the name in the dark theme, where it had followed the photo), with its own alpha (0.75
  white, 0.6 black); the pills' text and glass (the status badge, the Balance pill) still follow the photo behind the
  status (`statusOnDark`). The bar's keys
  and the status bar turn dark over a light top (`ProfilePhotoView.currentPageTopLightness`, sampled once per image,
  `PeerInfoNavigationGlass.lightTinted`). **The top's dimming is over every photo, a light one's too** (the user,
  2026-12-08), as over a dark one: the pass writes it from `pose.overPhoto` alone.
- **The action buttons change colour with the switch, as properties** (the user, 2026-11-26): the labels are
  `ProfileTintText`, the static icons `ProfileTintImageView`, a Lottie icon's layer multiply colour is animated by
  `setTintColor(layer:)` before its update (the Lottie view's own animated tint change showed the new colour at once in
  recordings), and each glass's tint is stepped by `ProfileGlassFade`. No snapshots.
- **The personal channel card's section title is white** while it is the first card under a coloured header (the user,
  2026-11-26), turning to the cards' label colour with the header's switch.
- **Settings v2 does the same** (the user's call): `SettingsScreenComponent` mirrors the profile's pieces (the colour view,
  the pocket's colour, the latch, the photo's switch, the light photo's keys and status bar). Its pattern needs
  `core.headerColorGradient`: the pattern's icons are tinted from the colour under them (`Inputs.background`), white
  without it. Its bar fades through the profile's `ProfileBarGlassFade` (glass tint and keys stepped per frame): through
  the bar's animated update, QR and Edit took the new colour in one frame (the user's report, 2026-11-26).
- **The pattern** behind the avatar is today's cover's in colour and motion (the rings close in on the shrinking avatar
  and fade; no spiral, pull spread or photo scatter).

## The page scrolls on CoreList's engine

The page is not a `UIScrollView`. `ProfilePageScroller` (`Sources/ProfilePageScroller.swift`) owns a `PhysicsScrollEngine`
(`.keyframe`: every release, settle, return, glide and programmatic scroll is a render-server flight; the header is
baked on it, below) and gives the component
a small scroll-view-like surface: `offset`, `setOffset(_:notifies:)` (an unguarded write reports a scroll, as
`contentOffset =` did), `scroll(to:)` (UIKit's animated scroll), `play`, `haltMotion`, edges from `contentHeight` and the
keyboard's `bottomInset`, and the drag/release callbacks. The top edge stops where the pull owns it; in edit mode
(no pull) it bounces and a drag rubber-bands past it (`bouncesAtTop`, `rubberBandsAtTop`). The end edge stops
where tabs are pinned there (today's profile turned its bounce off with tabs); where the page ends with its own content
(Settings v2, the edit page, a profile without tabs) it bounces and a drag rubber-bands past it, as a `UIScrollView`
does (`bouncesAtEnd`, `profileClampedDragOffset` when the pull is off; set at each drag's begin from the host's
`pageCorePinnedOffset() == nil`). Read
`submodules/TelegramUI/Components/CoreList/CLAUDE.md` ("Host primitives", "Gestures and touches") before changing it.
The facade has its own hosted test target, `//submodules/TelegramUI/Components/PeerInfo/ProfileScreen:ProfilePageScrollerTests`
(a testonly library compiles `Sources/ProfilePageScroller.swift`, `ProfileMotionWriter.swift` and `ProfileHeaderBake.swift`
with `Tests/`, since ProfileScreen itself cannot link in a test process; the bare host app is there because real controls
in a logic test trap at exit).

## The header baked on the page's motion

The header's per-frame pass,
`applyHeaderMotion(state:writer:)`, computes everything that follows the page (the header's views, their counter-term
to the scroll, the photo, the dimming, the pocket, the content shift, the orbit containers' placement, the cards'
colours) from a `ProfileMotionState` (offset, `expand`) and writes it through a `ProfileMotionWriter`:
- `.apply` writes the views at once (a drag, a layout, a step of `TG_PROFILE_STEPPED`);
- `.record` stores layer values at one vertex of a bake (`MotionRecording`) and writes nothing;
- `.events` runs only the pass's events (flags, latches, interaction and accessibility, the deferred per-tick items) at a
  tick of a baked motion.

**Every key the pass writes must be written at every vertex**: a key recorded at some vertices only is dropped, so no
conditional writes on the pose path (the photo records its poses while hidden; the content shift and the cards'
colours skip their "only when changed" caches while recording). A bake (`ProfileHeaderBake`) records the pass on each
flight's timeline (`onFlightChanged`), combined with the photo's `expand` spring when it runs (`ProfileMotion.spring(_:)`,
`MotionTimeline.spring`: the same closed form); a brake (`onFlightBraked`) cuts it; a layout re-records it; a spring at
rest is baked alone with the offset held (re-baked if the page is set elsewhere, ended when it lands); a drag ends any
bake. The header stays in the content host: baked counter-terms cancel the content's flight exactly (same vertices,
same begin time, both linear), and drags that start on the avatar, name or photo reach the engine's pan only there.

**The header carries the scroll for its children** (2026-11-22, `applyHeaderCarry`): `ProfileHeaderView`'s bounds origin
is `−scroll` (0 in edit mode), and each direct child (the avatar's container, the suction view, the name and status
containers, the marks, the badge, the level, the status pill) records its screen pose without the scroll
(`applyCollapse(childScroll: 0)`). Past the fold those poses hold still, so a recording keeps their keyframes only where
they change; the header's `bounds` key changes at every vertex instead. The header's frame stays the layout's, so hit
testing, `convert` (the loan, the expansion renderer, context-menu sources) and the edit switch's dissolve are unchanged.
- **Invariants no compiler checks.** A direct child of the header written by the pass never adds the scroll; the header's
  `bounds` key is written at every vertex, right after `applyCollapse` (dropped at some, the header would fly with the
  content). The layout places the children at rest, so `layOutHeader` resets the origin to 0 before `headerView.update`
  and the pass that follows carries it again. Anything that reads a header child's `frame` as a place in the page
  subtracts the header's origin (`contentShiftMinY`, the music island's content shift); read through `convert` instead
  where possible.
- **Checked** (an A/B harness in the build, since removed): the pass with the carry off and on over about a thousand
  states each (offsets −160 to 3,000, the photo's expansion, with and without an island) in Settings v2, Saved Messages
  and @monk gave the same rect for every header layer on screen (0 pt apart) and the same recorded values key by key.
  Without an island the hidden suction view's frame differs (the pass leaves it alone then): nothing shows.
- **Cost, in keyframes** (Settings v2 and @monk, the same recording counted both ways): a fling past the fold 30–41%
  fewer, the head of a launch from 114 pt 19–25% fewer; a settle inside the header's range 20–31% more and a pull's
  return 15–27% more (the titles ride the page there, so with the carry they and the header both change); a fling back
  to the top about the same (+4%). **In time no difference showed** on the iPhone 18 Pro simulator at load 20: the head's
  ms and the tails' pass, install and commit (three Time Profiler runs per mode, six flights each) overlapped within the
  runs' ±15%. Unmeasured on a device. `TG_PROFILE_HEADER_CARRY=0` (DEBUG) puts the scroll back on each child, for an A/B.

Plan 3's final review (fix pass, 2026-11-16):
- **A catch keeps the brake** (`ProfileHeaderBake.settle(at:)`): the engine reports the flight's end right after
  `onFlightBraked`, while the content still plays the braked flight's last frames; the cut recording is left to finish
  there (its models are parked at the stop), and only a halt elsewhere removes it. Removed, the screen-fixed header
  stood at the stop a frame early: tens of points off a fast fling. With the photo's spring running the bake goes on
  over the braked flight, not an offset held at the stop.
- **Inputs that change outside a layout re-record** (`headerInputsChanged`: the open tab's status, the story viewer's
  avatar); the search's title hiding is a mode, set in every writer mode so a bake records it.
- **The loan ends the bake** right after its halt, and nothing bakes while lent: the loan reads, hides and re-parents
  the header's views as they are on screen.
- **A card recorded by a bake is sampled again** by the next apply (`ProfileCardResampleCache.forget`): its colours
  are parked at the destination.
- **The bake's cost** (`SIMCTL_CHILD_TG_PROFILE_BAKE_LOG=1`, DEBUG: each bake's vertices and main-thread ms through
  NSLog, `log stream --predicate 'eventMessage CONTAINS "PROFILE-BAKE"'`): on Simulator B (debug, `-Onone`) 2.8–5.9 ms for
  84–219 vertices, about half the pass and half building the keyframe animations; a fling bakes once or twice (a
  splice re-bakes). Settings v2 on the iPhone 18 Pro simulator, 2026-11-21: 24–46 ms for 215–423 vertices, which held
  the release turn's commit 35–65 ms and made the content jump at the lift (CoreList's guide, "A flight's LAUNCH is
  explicit"). **A launch records in two turns** (`MotionBakeStaging`): the head up to 0.25 s past now in the release
  turn (33 vertices, 4.5–8.3 ms; the turn commits in 7–12 ms), the whole timeline right after that commit (41–72 ms,
  landing 49–80 ms after the launch), on the same begin time and vertices, so the swap is exact. Splices, brakes and
  re-records stay whole. `PROFILE-BAKE` reports the head. Unmeasured on a device.
  A recording leaves out a card (or a section of Settings' stack, `ProfilePageCardParts`) below the gradient's edge at
  every vertex that shows its below-edge colours (`ProfileCardResampleCache.skipsRecording`; `PROFILE-BAKE-CARDS`
  counts them). The cache is cleared when the pass's inputs change (`onPassInputsChanged`, a new colour function).
  Settings v2 has about ten sections; a fling of 1,000 pt leaves out 2–4 in the head and 1–2 in the tail.
  The cards' colours come from `ProfileCardColorCache` (one `UIColor` per exact colour, whose `CGColor` UIKit keeps).
  Creating a `CGColor` costs about 0.3 µs with any constructor, mostly Core Graphics' colour-space check. Above the
  screen and below the edge every stop asks for the same colour, so CGColor creation fell from half the cards' time to
  about a sixth.
  Each recorded key keeps keyframes only where its value changes (`MotionRecording.install`: a run of equal values
  keeps its two ends, on key times of its own). Cards hold their colours outside the band and the header settles past
  its fold, so the commit that encodes a recording fell from 69 to 25 ms over six Settings v2 flings.
- The photo's mask path has the same elements at radius 0 (`ProfilePhotoMaskPathTests`): its `path` keyframes
  interpolate through the open spring's overshoot.

- **Read the state, never model layers, for anything per tick**: a flight parks the content host's bounds and every
  follower's model at the destination. The orbits' glass spots and the club light's avatar come from the layout at the
  state; the moving-touch rule hit-tests the presentation layers.
- **The motion's end**: in `.keyframe` a flight's end reports `onFlightChanged(nil)`, never `onDidEndDecelerating`; the
  hand-off to a pinned tab runs on a flight's natural end (not a catch or a halt) and is skipped for a tab on the
  scroll chain (below), whose motion is the chain's, and when the flight carried on into a linked tab (the tab's engine
  moving).
- **The gifts' drops are baked with it** ("The gifts' baked motion", below): their position, scale and opacity play on
  the render server with the header; per tick, from the bake's sample, their surfaces (with the live beat), the
  sparkles, the rim and glints, the containers and depth order and VoiceOver. The club light and the music run per
  tick.
- **The stall proof** (DEBUG only): `SIMCTL_CHILD_TG_PROFILE_STALL_MS=60 xcrun simctl launch …` blocks the main thread
  60 ms every 4th tick while the page moves on its own; `SIMCTL_CHILD_TG_PROFILE_STEPPED=1` runs the page on main-thread
  steps (plan 2) for comparison. Measured on Simulator B (2026-11-16, the same fling): flights 0 gaps over 45 ms between changing
  frames; stepped 17 gaps of 80 ms.

- **The pull is the engine's drag mapping** (`pullDragMapping`: `ProfilePull.offset(forRaw:)`/`raw(forOffset:)` over
  the live pull); its photo toggles come from the engine's `proposedDragOffset` on each drag frame (`pullDragged`).
  Without the pull (edit mode, search, a loan, a tab's navigation content) the drag is clamped to the page.
- **A drag down from the expanded photo opens the gallery** (today's `canOpenAvatarByDragging`; the user, 2026-11-20):
  armed at the drag's begin only on the expanded photo with a gallery to open (`canOpenGalleryFromPhoto`), it fires
  once 32 pt of stretch below where the drag began (`ProfilePull.galleryStretch`, `ProfilePullStep.opensGallery`) and
  is the drag's one action (no toggle at its release); a toggle in the drag disarms it. A medium impact in that frame;
  the next turn the gallery opens on the shown photo and the drag ends with the finger down
  (`ProfilePageScroller.endDrag`: the engine's pan off and on), its release returning the stretch to the top. Never end
  the drag from inside a drag frame: the release would run inside the engine's `.changed`.
- **One release rule**, `profilePageRelease` (ProfileModel): a stretch or an end overscroll returns from rest on
  `smooth(0.42)`; inside the header's range a settle springs from the release velocity on `smooth(0.45)`; above the
  hidden stop a snap decelerates onto its target keeping the release velocity (no jump at the lift); elsewhere the
  engine's deceleration, stopping dead at the pin. Under the scroll chain (`scrollsPastEnd`) the release is decided on
  the combined offset: one whose rest is in the tab glides on, from the page's range too (one flight over the page and
  the tab); one from inside the tab that comes back into the page snaps as a release at the pin would. Programmatic
  motions stop at stopping edges too (a settle never passes the top, as `profileSettleOffset` used to clamp).
- **Offset writes and halts during a drag** (a relayout, the loan's hold, the media-only page's hold) keep the drag:
  `setOffset` shifts and re-anchors it as a `UIScrollView`'s pan went on, `haltMotion` does nothing under a finger. The
  engine's `setOffset` and `haltMotionInPlace` rebuild its physics, which ended the drag (the next move jumped by the
  whole drag, the pull lost its proposed offset).
- **A drag that starts on a switch or a slider is theirs** (`refusesPan(startingAt:)`, at the touch's start point):
  iOS 27's `UISwitch` tracks through its own gesture recognizers, so `isTracking` cannot tell.
- **VoiceOver's focus** on a page element outside the band under the bar and above the keyboard or home indicator
  scrolls it in (`profileAccessibilityRevealOffset`), as a `UIScrollView` did; focus inside the tabs' panes pins the
  page by `ensurePaneRectVisible`'s rule (`onAccessibilityFocusInPanes`: most panes, MediaGrid's included, have no hook
  of their own); a page that holds still (`isScrollEnabled` off) is left. UNVERIFIED with VoiceOver on a device.
- **A touch** on moving content stops it (the engine's catch); a lift without a drag re-settles the page if it rests
  inside the header's range off a snap point (`pageTouchUp`). While content moves, a touch lands on the content (or the
  tabs' container), never on a row sliding under it.
- **The hand-off to a pinned tab** (tabs off the chain): a released glide that stops at the pin hands the tab's
  `transferVelocity` the flight's exact speed at the pin's stopping edge (`ScrollFlight.stopArrival`, through
  `profileTabHandOffVelocity` into the pt/ms UIKit's private `_verticalVelocity` gave), so a stalled main thread does
  not change it; in `.stepped` the sampled frames' (`ProfileScrollVelocity`).
- **The scroll chain** (plan 4; the user's call of 2026-11-16: one drag going on from the page into the tab is the
  desired behavior): tabs on CoreList's engine (`PeerInfoPaneNode.scrollEngine`: the Media tab's MediaGrid; Stories,
  Posts, Files, Voice and Music on SparseItemGrid's engine since 2026-11-16; Groups in common on `CoreVirtualListView`,
  and Members since 2026-12-09, the user's "the members tab doesn't have transparent scrolling like other tabs do"
  (`PeerInfoMembersPaneNode`: today's rows hosted as Groups', a long list's row items reused while their entries hold;
  the rows' swipe options make both the list's pan and the page's, which drives a linked tab, wait for them by name,
  `itemListRevealListScrollPanName`);
  Saved and Polls on the chat history's CoreList backend since 2026-11-17; Gifts on its own engine since 2026-12-01, the
  user's "The gifts profile v2 tab doesn't have the same global scroll as other tabs": `PeerInfoGiftsPaneNode` lays
  `GiftsListView` out from `presentedOffset`, a screen either side while moving plus a flight's destination, re-laid
  every quarter screen in a flight) are linked to the page (`ScrollFlightLink`, `sharesDrag`, boundary = the pin). The
  page's pan drives one combined offset: a drag collapses the page to the pin and goes on into the tab's content without
  lifting, and back; a fling crosses the pin in one flight either way (checked on Simulator B, 2026-11-16, from recorded frames).
  The tab's own pan is off while linked; its `isScrollEnabled` (pinch, zoom, selection) is a wish the chain reads, and
  turning it off ends the page's drag. A page that cannot scroll (the media-only page, its holds while stories are
  selected or a tab reorders) chains nothing: the tab scrolls on its own pan. The other tabs (Links, GIFs, the Saved
  chats list, Similar channels and bots) keep every drag while pinned (the user's ruling, 2026-11-16, which covered
  Members until 2026-12-09).
- **Virtualized tabs at any depth** (Groups, Saved, Polls): such a list knows its top only while its first row is
  loaded, so deep in it the chain moves the tab alone and goes on into the page once its top is declared, in the same
  drag or flight (CoreList guide, "The chain at any depth"). Groups and the chats apply the pane container's lock by
  the chain's rule (`scrollChainLockDecision`; the chats through `ScrollChainLockState`, with the chat's own hold).
- **Saved and Polls** are an embedded `ChatController` (`PeerInfoChatPaneNode`) whose history is forced onto the
  CoreList backend (`docs/chat/corelist-chat-history-backend.md`, "In a profile tab"): its engine is the pane's
  `scrollEngine` except while a poll's add-option field holds the history (the page then unlinks it and scrolls alone);
  a jump in it with the page below the pin pins the page first (`expandIfNeeded`); its top is final only once the
  newest messages are loaded (`chainTopIsFinal`). No velocity hand-off (`transferVelocity` is a no-op): the chain
  carries the motion.

## The expanded photo's tail is today's (2026-11-21)

The reflection under the expanded photo and the blur behind the titles are the photo list's own, as in today's profile
(the user, 2026-11-21: "do the same thing we had in the old profile screen").
- **The reflection** is the second instance of the list's content node, a `CAReplicatorLayer`
  (`AvatarListContentNode`; `contentNode.update(size:)` sets its flip, the square's bottom stretched three times under
  it).
- **The blur** is the list's `bottomShadowNode`, a live variable blur with today's shading, laid out at the tail's bottom
  (`ProfilePhotoView.layOutListTail`: 188 pt, 88 in Settings). The pass writes its opacity, the tail's, at every vertex,
  except while the chat's expansion has the square: its flight drives it then, as one of `lendTail`'s tail layers.
- **Both are the shown page**: a video avatar plays in them, and a page the gallery hides takes them with it.
- **What it replaced:** v2 drew two still images from the page (`ProfilePhotoTail.make`, deleted). They stayed behind the
  gallery and stood still under a video. Only the fade is still drawn (`ProfilePhotoTail.fade`).
- **A list still loading has no reflection**: the stand-in is outside the replicator, as in today's profile.

## The suck-in into the island, on layers (2026-11-17)

The avatar drawn into the Dynamic Island is recorded with the header, so it never lags the avatar (the stall proof on
Simulator B: the neck stays on the avatar in every frame). It replaced a Metal layer redrawn per tick (`ProfileSuction.metal`:
a smooth minimum of the island's capsule and the avatar, the darkening over the photo).
- **Without a cutout** (iPad, iPhone Duo, a home-button iPhone) the island is a stand-in pill, 126 pt wide and the
  status bar's height, just above the screen's top (`profileIslandRect`): the suck-in runs as over a cutout, its neck
  reaching up to the screen's edge, and the pill itself never shows. The user's reports of 2026-11-18: drawn at the top
  of the screen it showed as a line, as if there were a notch; not drawn at all, there was no suck-in.
- **On a notch** (the user's iPhone 16e report, 2026-11-26) the black must stay inside the notch until the neck forms.
  - **Frame:** `DeviceMetrics.cutoutFrame` is the notch's body, measured from the simulators. The old widths were the
    flare at the screen's edge, about 7 pt wider on each side.
  - **Outline:** a notch's bottom corners are ~23 pt arcs, more than half its height (`DeviceMetrics.Cutout`). A capsule
    of its height pokes out of them, so the outline is a capsule two corners tall that shares the notch's bottom
    (`islandCornerRadius`).
  - **Which cutout:** the page reads `DeviceMetrics.cutout`, the running model's own, never the profile matched by size.
    A zoomed 16e (320 × 693) matches the zoomed 14 Pro, whose island the page would draw below the notch.
- **The shapes** (`profileSuctionPaths`, ProfileModel): the island's capsule and a neck as one black path, the avatar's
  shape, and the hole it leaves (the area and the avatar's exact shape, even-odd: the black stops at the photo's
  edge, as the shader's did). Every path has the same elements at every step, circle or forum square, or its `path`
  keyframes do not interpolate (`ProfileSuctionShapeTests`).
- **The neck** is one curve per side (four values over `suction`: `ProfileSuctionNeck.table` for the circle,
  `.roundedSquareTable` for a forum's square, picked by `profileSuctionNeck(suction:avatar:)`): from a foot on the
  capsule's outline (its distance along it, sliding onto the island's rounded end when the shader's blend climbs
  there) to the avatar's outline (its distance along it from the top's middle, `avatarSpread`: on the circle the angle
  from its top; `profileSuctionAvatarOutline` walks a rounded square's edge, corner and side), with a handle length at
  each end. It leaves the island along its outline and reaches the avatar along its outline, as the shader's blend
  does. The user's reports of 2026-11-17:
  - **A corner at either end reads as a third part.** A first version put the curves' handles on the centre line, so
    the neck met both shapes at an angle; a later one entered the photo at an angle (a "crisp tip") and left a notch
    on each side. Both were wrong: keep both ends tangent.
  - **The tapering sides read as ~1 pt lines** while the black was masked 0.5 pt inside the photo's edge: that laid a
    0.5 pt black ring on the photo under the neck, ending abruptly where the neck ends. Masked at the photo's exact
    edge, the sides taper to nothing as the shader's did (where black meets the photo the shared edge pixels only
    darken, so no light seam shows).
  - **Fitted to the shader** on an iPhone 18 Pro's header (Simulator B: the 120 pt avatar at `rowCenterY` 86 + 50, the
    94.67 × 36.67 island at y 14 of `DeviceMetrics`; a first table was measured on a 16 Pro's 126 × 37 island by
    mistake): each entry's right edge, row by row from the island's middle to the avatar, within 0.14–0.35 pt RMS of the
    shader's (0.8 at the join), the foot smoothed over suction so it does not wobble between entries. The fit was a
    throwaway macOS Swift tool over the shader's formula. The shader's neck
    follows the gap in points, so other cutouts see it slightly early or late (a 16 Pro's island joins at about 0.32).
  - **Nothing before the shapes join** (suction 0.299 on Simulator B): one contour cannot part in two, and a neck drawn earlier
    pinched into a hairline on Simulator B.
  - **The feet never pass the island's ends' outermost points**: the photo's circle while it closes is up to twice the
    avatar's, and the neck's spread, in radii, once reached past the ends as a flat band. On that larger circle the
    shape still differs from the shader's blend (small dents where the neck leaves the island's ends; the table was
    fitted on the avatar's circle).
  - **Its ends on the avatar never rise above the line 1 pt over the island's bottom**, and the handles shrink to nothing
    over the last 2 pt: with the avatar inside the island the neck ran the other way round from the capsule and, filled
    non-zero, cut a light wedge in it (7 × 6 pt on the stand-in pill).
  - **A forum's square has its own table** (the product owner, 2026-12-08). With the circle's, the neck met the circle
    inside the square, so it crossed the square's top edge at an angle, 11–25 pt out, narrower than the shader's.
    - *From 0.5, derived as the circle's:* the removed shader (`git show d3c6e3648d^:submodules/TelegramUI/Components/PeerInfo/ProfileScreen/MetalResources/ProfileSuction.metal`)
      took the avatar's corner (`dAvatar`, a rounded square), so those entries are fitted to its smooth minimum with
      the square (corner half the half side), on Simulator B, with the same four values: the right edge row by row from the
      island's middle to the avatar's bottom, on which the circle's shipped table scores 0.16–0.27 pt RMS (0.45 at its
      join), the square's 0.04–0.29. From 0.5 it meets the square's sides, and by 0.85 it wraps them.
    - *Before 0.5, the circle's neck, not the shader's* (the user, 2026-12-08). Fitted to the shader there too, the
      square joined along its whole flat top at once: the first frame (about 40 pt of scroll on Simulator B) was a band 10 pt
      tall and 45 pt wide at its waist (the circle's 6), its feet 39 pt out, meeting the square 7 pt down its corners
      with nearly a corner where the hole cut the side (a 0.04 pt curvature radius): a wide pop with sharp tips beside
      the circle's narrow, rounded join. Those entries are now fitted to the circle's neck at the same suction, its
      rows below the island squeezed so that the circle's outline lands on the square's (the black between the circle
      and its neck stays in proportion, so the neck flares onto the flat top as it flares onto the circle), with both
      ends of each side no tighter than an 8 pt radius; from 0.30 the target slides to the shader-fitted entries,
      reaching the 0.5 one. Fitted entry after entry with a penalty on the change from the previous one, then thinned
      to the entries whose interpolation stays within 0.6 pt of that fit (13 between 0.299 and 0.4465).
    - *What it looks like:* it joins at 0.299, as the circle's (above the top's middle both shapes are as far from
      the island), as the circle's thin neck: feet 30 pt out (31), the waist 5.8 pt (5.4), meeting the flat top 20 pt
      out. It widens toward the square's sides sooner than the circle's (61 pt across at 0.4 against 49): the slide
      to the shader's entries starts at 0.30 (started at 0.38, the neck stayed a thin column until about 0.42, then
      caught up within a few hundredths). From about 0.33 to 0.45 its feet stay on the island's straight bottom
      (30–37 pt out) while the circle's move onto its round ends (37–45): the island's ends stay round with a small
      bite under them, where the circle's neck has shoulders from the ends (recorded on the sim, Двач against Telegram
      Beta Chat). Pulled toward the circle's feet, the fit jumped between the two shapes (feet 37 to 44 pt out within
      0.005 of suction): one curve per side cannot keep the narrow waist with a foot on the island's end.
    - *Pinned* (`ProfileSuctionShapeTests`): both ends tangent and the hole flipping at the join, the sides never
      inside the square (Simulator B and a notch, at the avatar's size), the first neck the circle's (waist, feet, on the flat
      top), and on a grid off the entries until the gap closes a waist that only grows, no curve more than 10% tighter
      than the circle's (or 4 pt; 6% at worst today) and ends on the square no tighter than 7.5 pt.
      On the photo's twice larger square while it closes, and over the stand-in pill late in the suck-in, the sides
      do go in, as the circle's do into its circle.
    - *Unchecked on screen:* the hole's corners are circular arcs (`addRoundedRect`), while the avatar's image and soft
      copy are clipped by `UIBezierPath(roundedRect:cornerRadius:)`. With the join on the corner now, a sliver or an
      overlap may show beside it if those corners differ.
- **The layers** (`ProfileSuctionView`): the black shape masked by the hole, and over the photo, clipped to its shape grown by half a display pixel (at the shape exactly the photo's anti-aliased edge showed a light rim under the shade: the user, 2026-11-17),
  the darkening and the island's 36 pt shade (stacked: a little darker than the shader's larger-of-the-two).
- **Written at every step** while the screen has an island: hidden, frame, alpha, three paths, two opacities. The
  photo's circle while it closes (`suctionCircle`) and the suction's visibility are inputs set at every step, a
  bake's included. Its share of a bake: about 3 µs a vertex at `-Onone`.

## Gifts on open, and the glass-morph menus (2026-11-17)

**The gifts spring in with the open.**
- **The phases** (`ProfileOrbitIntro`):
  - *held:* no open runs; the drops are made ready, hidden, with no lens.
  - *baked:* an open runs. In the next main-thread turn after its start, never the start's own, the drops' orbit and
    spring-in are simulated ahead and played on the render server ("The gifts' baked motion", below); each drop's
    surface is drawn once with the time frozen. No ticker, no lens, no rim or glints.
  - *Each drop's origin* (`profileGiftBakeOrigin`): the open's, for a drop baked within 0.12 s of it (or before it,
    as the expansion's bake is); otherwise its own bake, after its first draw, so it springs from nothing. A gift known
    mid-open from the network otherwise appeared at 80–126% in one frame (the final review).
  - *live:* the open looks landed. The live orbit takes the bake's state a frame ahead of now (live frames reach the
    screen a frame after they are computed, the keyframes did not) and steps that frame's moments; a drop the bake never
    reached (its gift known after the open) springs in live from nothing. The keyframes go, and the lens and lights
    fade in over 0.2 s.
  - The bake settles the orbit's crowd scale first (`settleCrowd`): its frozen step left it at 1.0, so six drops sprang
    in a quarter larger than they sit and shrank for a second after the hand-off.
- **Starting and landing** (`ProfileOrbitIntro.start`, `landOnTimer`): only the chat-title expansion's loan replaces a
  push's intro (it comes in the same turn, after `viewWillAppear`); nothing restarts a running intro or starts one while
  the profile is disappearing (`viewWillDisappear` until the next appearance: a swipe back that catches the push, an
  expansion's close). The hand-off's timer waits while the profile disappears; `viewDidAppear` lands it if it stays.
- **The timing** (`ProfileGiftIntroTiming`).
  - *A push:* from `viewWillAppear(animated:)`. The spring from its start; the hand-off when the page is within a point
    of its place (`profileSpringLandingTime`, about 0.39 s: UIKit's tap push completes only at rest, about 0.56 s).
  - *The chat-title expansion:* the loan starts it on the expansion's open spring, which the profile declares
    (`profileExpansionOpenSpring`). The spring from the pattern's fade (progress 0.6), which the orbit containers ride
    as pattern and landing views. The hand-off waits for the page's return and comes in the turn after the return's
    layout (`ProfileOrbitIntro.landsOnReturn`: neither the timer nor `viewDidAppear` lands a lent page's intro). Handed
    off at about 0.7 s, before the return, the live orbit froze for that layout (~100 ms on Simulator B, debug) and jumped; the
    bake plays through it on the render server (2026-11-18).
  - The loan's intro replaces the push's started in the same turn (`orbitIntroOpen`).
  - Shown without animation, the gifts are live at once.
- **The gifts and the intro reach the orbits view alone** (`updateGiftOrbits`, on the inputs of the page's last pass,
  about 1 ms): a full page layout for them held Simulator B's main thread up to ~100 ms (debug) at each delivery and at the
  hand-off. While the page is lent its other relayouts go there too. A kind that shows orbits makes its empty containers
  before any gift is known, so that a loan lends them; empty, they skip the drops' pass, make no glint layers and never
  post VoiceOver's layout change (`profileGiftOrbitsPostsLayoutChange`).
- **In front of the avatar during the expansion**: the renderer lifts the avatar above the whole profile, so the front
  container is lent as a `frontViews` view (`NavigationExpansionDestinationLoan`): above the flying photo and the
  labels, cut by the card, landing and fading as before. Left in the page, the drops on the near side lay under the
  photo and popped in front of it, and of the name, when the page was returned (the user's report, 2026-11-17).
- **The data and the Metal.**
  - The gifts' subscription starts from the first data.
  - The drops' five pipeline states are built off the main thread as soon as the gifts are known
    (`profileGiftDropWarmUp`; cached by fragment).
  - A new drop starts hidden, so its lens is made only when it shows.
- **Measured on Simulator B:**
  - gifts known 26–73 ms into the open;
  - the bake's first draws (10–33 ms) fall during the open, which runs on the render server;
  - the hand-off's frame costs about what a live frame does (making the lenses: under 0.1 ms each; the cost is the
    commit, the drops' Metal passes at their handed size).
- `TG_PROFILE_GIFTS_LOG=1` (DEBUG) logs the gifts' arrival, the landing, the warm-up and the first live ticks.
  Reading `presentation()` in a log before the hand-off opens a transaction and hides the split-commit trap below.
  `TG_PROFILE_GIFTS_DELAY_MS=<ms>` (DEBUG) holds the gifts' delivery as a first visit's network would: checked on Simulator B at
  250 ms (mid-open: the drops spring from nothing through the hand-off) and 600 ms (after it: they spring in live, no
  frame over 30 ms; with the full page layouts each delivery held the main thread 100–200 ms).
  `TG_PROFILE_GIFTS_CHANGE_ON_FLING=1` (DEBUG) changes the gifts during a page flight ("Gifts changed during a page
  motion", below).

## The gifts' baked motion (2026-11-18)

The drops move on the render server during the open and the page's motions, as the header does: the user's goal (the
gifts started moving only once the open completed, and followed the page's motion from the main thread). The spec and
plan: `docs/superpowers/{specs,plans}/2026-11-18-profile-gifts-baked-motion*.md`.
- **One simulation** (`ProfileGiftOrbitBake`, ProfileMotion): the live orbit's own step (`ProfileOrbit`, its state a
  value: `snapshot`, `restore`) and the drops' placement (`profileGiftDropPlacement`: spread, scatter, the suck-in
  spiral, the melt), stepped from vertex to vertex in substeps of at most 1/120 s with each vertex's inputs and the
  music without its beats. Every vertex keeps the state: a brake truncates, gifts arriving re-simulate from now
  (`resimulate`), a hand-off gives the live orbit `state(at:)`.
- **Keyframed per drop**: its layer's `position`, `transform` (a scale) and `opacity`, about 20 Hz and linear between
  (the user's call: the 120 Hz vertices are not needed for the gifts). The containers' side of the avatar and the depth
  order are rearranged at each change (timers for the open, ticks for a page motion).
- **One surface size per drop** (`profileGiftDropSurface`: its ring's size on the near side, ×1.32, in a fixed side
  with room for the beat, the pull and the halo). Its size on screen is always the layer's scale, live and baked, held
  drops scaled up to about 2.3×, softer (the user's call: resizing a Metal surface reallocates it,
  `submodules/MetalEngine/CLAUDE.md`). The pull is drawn in the surface's points (`profileGiftDropSurfacePull`).
- **The open**: from the open's spring origin to half a second past the expected hand-off, extended while a swipe back
  holds the landing (`scheduleOpenExtension`); gifts known mid-open re-simulate from then on.
- **A page motion** (a flight, a brake, a re-bake, the photo's spring): the header's pass records the drops at each
  vertex in its `.record` mode (`recordMotion`, each vertex's gates from that vertex's page), they install in the
  header's install transaction (`ProfileHeaderBake.onInstall` → `installMotion`) and end with it (`onRemove` →
  `endMotion`: left to finish where the motion ends there, removed otherwise). The live ticker idles meanwhile. A grab
  or a spin ends the drops' bake (the header keeps its own); nothing is recorded while the drops are not live or not
  shown, nor for a motion that began more than 50 ms before the live state (it stays live).
- **Trap: a removal and the writes after it must commit together.** The landing's timer turn had no transaction open,
  so `endDropBake`'s explicit transaction was the outermost and committed alone: the drops showed their models, parked
  at the bake's end half a second further round, for a frame or two before the live values (3 of 4 expansions on Simulator B).
  The orbits view's `update` is one transaction; `recordMotion` never removes a recording (`installMotion` does, in the
  header's transaction).
- **Trap: a drop's keyframes must install on a drop already in a container** (`installDropBake` puts every drop it
  animates into the container it first shows in). A gift arriving into a running bake (mid-open, or in a page motion)
  makes a new drop that the bake shows only from a later keyframe, so the install's arrangement, which places the drops
  shown now, left it out of the tree; when the arrangement's timer put it in, its keyframes were gone. It showed its
  model, parked at the bake's end, until the hand-off, whose live orbit sprang it in again: the gifts "animated in
  twice" (the user, physical Duo, 2026-12-02; reproduced on the Duo simulator with `TG_PROFILE_GIFTS_DELAY_MS` 150 and
  300). An open with no gifts known yet bakes nothing: gifts known later bake their own spring from nothing.
- **Trap: the expansion's return relayout.** Handed off before the page's return, the live orbit froze for its ~100 ms
  layout (Simulator B, debug) and jumped: the expansion's intro lands after it (`landsOnReturn`, above).
- **Gifts changed during a page motion** (the final review's I1, fixed 2026-11-20):
  - **The bake keeps the change** (`ProfileGiftOrbitBake.idsChanges`). A re-record (any layout during the motion) or
    a brake's truncate applies it again. A re-record from a later begin takes its share (`idsChanges(after:)`).
  - **`endMotion` gives the live orbit the shown gifts' ids** after restoring the bake's state.
  - **Before the fix,** the change was lost: the removed gift's drop orbited on for good.
  - **Reproducing it on a simulator:** `TG_PROFILE_GIFTS_CHANGE_ON_FLING=1` (DEBUG). On the first page flight after
    the intro landed, the last gift is removed 0.1 s in and the page lays out again 0.05 s later.
- **A grab during a page bake** (I2, fixed 2026-11-20 by inspection): `beginTouch` ends the bake and lays the drops out
  in one transaction. In a touch's turn no transaction is open, so `endMotion`'s own committed alone and showed the
  models parked at the bake's end. axe on a loaded Mac cannot time a grab inside a bake.
- **Cost** (`TG_PROFILE_BAKE_LOG=1`: `drops_ms` beside the bake's `ms`), on Simulator B at `-Onone` with the Mac at load 600 from
  other builds: ten flings of 87–224 vertices, the bake 6.5–22.6 ms of which the drops 2.3–7.1 ms, a median 0.47 of the
  header's own time (0.43–0.55). Unmeasured on a device; if a device drops the lift's frame, record the drops on every
  other vertex first.
- **Checked on Simulator B from recorded frames**: a push and the chat-title expansion (the drops orbit from the open's first
  frames; no pop or freeze at the hand-off); gifts 250 ms late (they spring in from their own bake); the stall proof on a
  settle out of the island (a tracked drop moves on every frame, no 60 ms freezes) and the live orbit taking over at its
  end with no jump; the photo's scatter and return; a pull's spread; the lens inside scaled drops (by eye). **Not
  checked**: a caught fling, and a fling's suck-in frame by frame (axe's flings cross the 100 pt suck-in in two or three
  frames).
- **Check the installed build before reading a Simulator B recording**: on 2026-11-18 Simulator B's bundle was replaced between installs
  by one without DEBUG code (another session's, or the restart's installd cache), and every env-var check (logs, the
  stall proof) silently did nothing. A string only the build under test has, found in the installed
  `TelegramUIFramework`, settles it.

**The glass-morph menus** (`docs/context-menu-liquid-morph.md`).
- **Morphing:**
  - The action buttons (More, Mute, Voice Chat, Live Stream) hand out their glass, flagged `morphsIntoContextMenu`,
    as the menus' reference view, with the column's press scale off.
  - The music pill hands out its glass (`menuSourceView`).
  - The bar's menus morph through the navigation bar's pills (`navigationButtonContextContainer`).
- **Not morphing:**
  - the tab strip (one glass shared by every tab);
  - the avatar's preview (a controller source);
  - list rows (extracted).
- **A close is drawn in its source's glass, at the source's place in the page** (UIKit's morph; the doc's "A close is
  drawn at its destination's place"): the screen view lifts the source's branch of the page above the cards and
  islands until the close's morph completes (`liftForClosingMorph`, `LensTransitionMorphLifting`). Without it the
  closing menu passed under the info card (the user's report, 2026-11-19).
- **Checked on Simulator B:** More and Mute on a channel, the music pill, a pinned Media tab's bar More, each opening and
  closing.
- **Not checked:** More with the header half-collapsed.

## The chat tabs' wallpaper (2026-11-17)

- **One wallpaper, the profile chat's own, owned by the profile.**
  - `ProfileChatWallpaper` holds the wallpaper for Saved and Polls, Saved too. The look comes from `profileChatLook`:
    the chat screen's rule `resolveChatLook` (TelegramPresentationData), without its previews.
  - It sits under the backdrop, at the screen's size, while a chat pane exists (`loadedPaneKeys`). The pane container
    asks for it when it makes a chat pane (`chatExternalWallpaper`); with no chat pane left, the next layout removes it.
  - Only the profile sets its wallpaper, bubble theme and layout. The chats take bubble backgrounds and their theme
    from it (`ChatControllerParams.externalWallpaper`) and pass under the strip
    (`docs/chat/corelist-chat-history-backend.md`).
  - Below the pin each chat tab shows the wallpaper clipped below the strip (the user, 2026-11-17).
    - It is a position-matching portal of the profile's one wallpaper (`makeContentPortal`, `PortalView(matchPosition:
      true)`; the wallpaper lives inside a `PortalSourceView`): the tab shows the part of the screen-fixed wallpaper
      under it, while the page scrolls, while the tabs swipe and once pinned (`peerInfoChatPaneLayout`). A portal at the
      pane's origin, moving and sliding with the tab, read as a second wallpaper beside the one the pinned tabs reveal
      (the user, 2026-11-18: "only one wallpaper, fixed to the profile screen").
    - The pin's fade reveals the same wallpaper behind the bar and the strip, so there is no seam at the clip line.
    - Portals ignore their source's alpha, so the expansion's hold on the full-screen wallpaper leaves the tab's copy.
    - The Saved search's field sits below the bar, so the history starts below the taller of the strip's inset and the
      bar's content.
- **The reveal** (`profileChatWallpaperReveal`, ProfileModel):
  - Only with the tabs pinned on a chat tab does the backdrop fade, over the pin's 0.3 s look switch.
  - The pocket's colour fades as the reveal rises (its `update(alpha:)`), giving way to an edge drawn from the wallpaper.
    That edge lives inside the pocket, so it fades and animates with it, but stays at the screen's top while the
    pocket is lifted short of the pin (`pocketScreenFixedView`): it copies the wallpaper for the screen's top.
  - The islands' corner masks fade too, and the status bar follows the wallpaper's `contentStats`.
  - The view's own background colour is left: it draws under every subview, the wallpaper included.
- **The standard look on a pinned chat tab** (`profileShownLook`, the user's decision of 2026-11-17): a coloured profile
  switches too. Since only the header is coloured (2026-11-26) a coloured profile's page turns plain while pinned on any
  tab, as a standard profile's (`profilePageLook`).
- **Tab changes.**
  - A swipe toward a tab across the chat tabs drives the reveal at once; a swipe that settles back eases it back.
  - A tab change across the chat tabs while pinned runs the look switch (`runLookSwitch`).
  - Trap: the look and the reveal read `shownPaneIsChat`, which follows the open tab only inside that switch. A layout
    between the tab change and its dispatched switch (the tabs' own update) read the new tab, and the wallpaper vanished
    in one frame on Simulator B. `syncChatTab` notes the change, from the tab callback and from the layout.
  - Trap, the same gap: a swipe let go across the chat tabs. That layout computed the old tab's reveal with the swipe
    already reset, and snapped the backdrop back before the switch animated from there (the user's report).
    `ProfileChatRevealLatch` holds the reveal on screen while a switch (a tab change or the pin) is pending. Its
    `motion` decides how a layout moves the reveal: with the finger during a swipe, eased over 0.3 s otherwise (a swipe
    let go on its own tab).
- **The bar's glass adapts again at every step of a switch that reveals or hides the wallpaper behind it**
  (`profileLookSwitchReadaptsGlass`), as on the way to the colour. UIKit's glass keeps how it adapted to the backdrop
  when it appeared, and the bar adapts it again only once the capsule settles: Search, appearing as the tabs pin on a chat
  tab, came in tinted over the cover and snapped to the light glass 0.5 s later (the user, 2026-11-18; with the bar's
  re-adapt skipped in lldb it stayed tinted, so the adaptation, not UIKit's appear animation, held it).
- **The bar's slot (More, Search, Sort) takes its key and colour before the set shows it** (`ProfileBarKeys.update`).
  A hidden slot keeps the colour it left with, so coming back (Posts to a chat tab's Search) it blinked with that colour
  first.
- **The wallpaper fades with the page's backgrounds in the chat's expansion** (`backgroundViews`). It is laid out with
  the layout's size (`pageLayoutSize`), not the view's bounds, which change only after the update returns. The peer's
  theme and wallpaper are de-duplicated before they re-theme the tabs.

## Traps found

- **A layout never animates the header's children while the page's motion is baked** (2026-12-03). A bake parks every
  model at the motion's end; `ComponentTransition` animates from the model, under a key of its own, added over the
  bake's keyframes, so it played instead of them (the re-bake that follows a layout re-installs only the
  `coreListMotion.*` keys, so it does not undo that). The photo's open runs the look switch, which lays the page out
  animated, on a coloured profile and in Settings v2: the name jumped to its open place, rode up towards the rest and
  snapped back once a later layout removed that animation. `ProfileHeaderView.update` takes `motionIsBaked` beside its
  `isAtRest` gate (the header's own frame is not gated: only its size animates, and the open never changes it). The
  check is the name layer's animation keys during the open: `coreListMotion.position` alone.
- **A screen with a bar glass of its own overrides the container's bar write** (#349, 2026-12-02). Every return to the app
  emits the presentation data again with a new theme object. `ViewControllerComponentContainer`'s sink wrote the base
  bar (plain glass), and the page's next layout wrote its own tinted glass back. Each write changed the glass, so
  `NavigationBarNode` re-adapted it (`readaptToBackdrop`), and on a device back, add-story and Edit showed light for
  about 0.3 s. `ProfileScreen` and `SettingsScreen` override `navigationBarPresentationData(for:proposed:)` with
  their own bar data. A new screen on the page core must do the same. The simulator does not show the flash, because
  the re-adaptation runs inside the system's zoom back into the app. The check is the resume's bar writes: no glass
  change, no re-adaptation.
- **The pane wrapper skips a layout with unchanged inputs** (`PeerInfoPaneWrapper.update`: size, insets, presentation
  data). An input a pane reads outside them, such as the islands' page colour, which v2's panes only store and apply in
  their layout, must invalidate the wrapper (`invalidateAppliedParams`), or it never lands. A standard profile's pin
  changes no parameter and no theme: the Groups and Members masks stayed grey on the pinned page's white (2026-12-01).

- **The pane container locks the tab under the page's own drag.** Below the pin it sets `isScrollingLockedAtTop` from
  inside the page's scroll callback. With plan 2's hand-over that turned the grid's pan off and UIKit cancelled the
  drag at its first move on Simulator B (the tabs dipped 10 pt and sprang back) while five synthetic tests were green. Under the
  chain the lock never touches a chained grid's scrolling; a test of a drag through the pin must include the host's
  reaction (`MediaGridChainTests.testAChainedDragThroughThePinWhileThePageLocksTheGrid`, which fails at the first lock
  without it).
- **The lock comes before the link.** The pane container locks the Media grid (the page below the pin) before the page
  links it, and an unchained lock turns the grid's scrolling off: the chain then never moved it, and a fling up stopped
  dead at the pin on Simulator B. MediaGrid re-checks its lock when the engine joins or leaves a chain
  (`PhysicsScrollEngine.onChainMembershipChanged`; `MediaGridChainTests.testAGridLockedBeforeItsChainScrollsUnderThePagesDrag`).
- **The lock's zeroing halted the chain's flight.** A fling down from the grid's content crosses below the pin while
  the grid's offset still reads the frame before (its tick lags the page's); the lock zeroed it with `setOffset`, which
  halts the chained pair, and the page stopped 12 pt under the pin. A chained grid in motion is left to the chain
  (`testTheLockLeavesTheChainsFlightBackIntoThePage`). Found from a breakpoint on `profilePageRelease`, whose
  arguments were right.
- **A SparseItemGrid tab's top-inset snap halted the chain.** The list tabs snap their top inset (the pinned tab strip's
  height), so a chained grid is often inside it; the snap, played from a layout pass or from the chain's release (which
  ends the grid's drag before it installs its flight), halted the pair or moved the grid under the page's drag. A
  chained SparseItemGrid never snaps (`SparseItemGridChainTests.testAChainedReleaseInsideASnappingTopInsetIsTheChains`).
- **A short `axe swipe` can reach the app as a tap.** On a slow Simulator B, `axe swipe` 300→550 pt (0.08 s, and 0.3 s too)
  arrived as touch-down and touch-up 1–2 ms apart with no moves, so nothing scrolled and a row highlighted; it read
  as "the first drag after a tab switch moves nothing" until the pan's touches were logged. 350→800 pt (0.12 s) moves
  the same freshly pinned page. Before calling a drag dead, log the recognizer's `touchesMoved`.
- **`axe tap` does not switch the tabs** (too short a touch for the selector); `axe touch --down --up --delay 0.08` does.
- **A rest offset after an axe drag proves nothing about tracking.** axe delivered moves in bursts (and, on a
  simulator slowed with time, one per second: restart it, root guide), so two Simulator B checks of the un-pin passed while it was broken. Record the drag and track the tabs per
  frame (`tools/animation_sheet.py --track`): they must follow every move.
- The engine's core stays in its dragging phase after a release too slow to decelerate: anything that asks "is a drag
  in progress" reads the engine's own bracket (`isDragging` here, `proposedDragOffset` there), never the core's phase.
- A gesture gate over the pinned list tabs (a recognizer that hands the page a downward drag at the tab's top) does
  not work: the page's engine pan waits on failure requirements (the navigation's back swipe, the gift orbits) that a
  straight vertical drag leaves pending, so it never begins even when its own check approves. The attempt is kept in
  the session's ledger and scratchpad; the hand-over lives in the scrolling (CoreList's link) instead.
- A fling with axe: one `axe swipe … --duration 0.25 --delta 15` (a 0.12 s swipe arrives as one move and the page's pan
  never begins; `drag_path.py` batches cost a second or more per move on a slowed machine). After a `Make.py test` run
  `bazel-bin` points at the test configuration: build before installing (`install_k2.sh` aborts without an `.ipa`).
- On Simulator B: an axe drag at x ≲ 20 is the navigation's edge swipe (the page never sees it); `drag_path.py` drags that start
  on a row long-press it (start in a gap); axe delivers a drag's moves in bursts, so a drag the page does not take ends
  as a row tap (it opened group chats); lldb reads pause the app, so an offset read mid-motion lags (read after the
  motion, or log).
