# Chat list v2: design

A new chat list screen, `ChatListV2Screen`, built from ComponentFlow components on CoreList's scroll engine, replacing
the `ListViewImpl`-based chat list behind a server killswitch. The current screen is described in
[`docs/chat-list/chat-list-controller.md`](../../chat-list/chat-list-controller.md), called **the reference** below and
cited by its section numbers. It is the parity checklist.

## 1. Intent

The chat list is the app's most used and most scrolled screen. Today it is `ChatListControllerImpl` over `ChatListNode`,
a `ListViewImpl` subclass with `ChatListItem` rows. `ListViewImpl` is being retired (the chat history already runs on
CoreList), and the chat list carries its limits: scrolling and the header stall with the main thread, and its gestures
and animations come from ListView's plumbing.

The user's goal: **perfect UI interactions, with every function of `ChatListController` retained**. "Perfect" here means
scrolling never hitches whatever the main thread does, the header never lags the content, every gesture (scroll, swipe
actions, folder paging, back swipe, long press, reorder, selection) is decided the same way every time, and every
animation is deliberate. "Every function" means anything the reference lists that a user can see or rely on is in v2.

## 2. Goals, non-goals, anti-goals

**Goals**
- `ChatListV2Screen` covering all four locations (root, archive, forum, Saved Messages sub-chats), the inline forum, the
  chat side list and context-menu previews.
- Scrolling on CoreList's `PhysicsScrollEngine` in `.keyframe` mode (render-server flights), with the header following
  the content exactly through drags, flights and programmatic scrolls.
- Rows as ComponentFlow components hosted by CoreList.
- A Debug Settings flag and a server killswitch choosing between the screens, decided once per process; the killswitch
  taking effect at the next launch is acceptable (the user).
- Parity with the reference, verified against recordings of the current screen.

**Non-goals**
- Search is hosted unchanged (the user's decision): `ChatListSearchContainerNode` and its `ListViewImpl` panes stay as
  they are. Making search's interactions perfect is a later project.
- The other users of `ChatListNode` and `ChatListItem` stay on them: the share/forward and folder pickers, the profile's
  Saved Messages pane, search rows, the skeleton loaders, theme and text-size previews, quick replies, business messages,
  the profile's personal channel card, in-chat search results (reference 18.3).
- No product changes. Behaviour changes are limited to the list in section 12.

**Anti-goals** (failure even if it works)
- The old screen changing behaviour. It is the killswitch fallback; it changes only where the routing needs it (section
  5) and by type-only changes that let v2 reuse its free functions (section 4).
- A v2 that is smooth but drops a function, or one whose header trails the content during flights.
- Mixed stacks: a v2 root pushing a v1 archive or forum, or the reverse.

## 3. Constraints

- Build and verify per the root `CLAUDE.md`: full app builds via `Make.py`, `-warnings-as-errors` modules, `-Onone`
  debug modules (measure performance at the level the module builds at), visual changes verified from recorded simulator
  frames, interactive checks through XcodeBuildMCP on the K simulators.
- CoreList facts that shape the design (`submodules/TelegramUI/Components/CoreList/CLAUDE.md`):
  - Items are classes compared by identity; a pass diffs by identity; `isEqual` decides reconfiguration (for a
    ComponentFlow row, the component's `==`).
  - Rows are measured synchronously on the main thread, and every row that scrolls into the loaded band gets a fresh
    view (no reuse pool). The band is the viewport plus `preloadMargin` (default 160 pt) on each side.
  - In `.keyframe` mode a fling (with its bounce) is a flight: a `CAKeyframeAnimation` on the render server; a
    main-thread display link samples it each frame and rebalances the loaded rows. A stalled main thread does not stop
    the motion, but rows beyond the band arrive late. The list's own programmatic scrolls (`applyChanges(scrollTo:)`)
    are not flights: such a pass halts a running flight and animates an additive viewport track, also on the render
    server, with no `ScrollFlight` timeline. (The engine's `play(_:)` flights are a separate path the list does not
    use.)
  - The list's ends are the ends of the item array it is given: the top edge is declared when the first item is loaded,
    the bottom when the last is. An edge change during a flight re-bakes the flight; nothing restarts.
  - A pass keeps a running flight unless it has a `scrollTo`, a nonzero `additionalScrollDistance`, or shares no row
    with the current window (`CoreVirtualListView.swift:1453`, `:1463`, `:3147`).
  - CoreList reports nothing for its own passes and programmatic motions; a host that follows the offset reports them
    itself.
  - A follower placed from per-frame callbacks trails a flight by a frame or two (measured up to 60 pt); followers that
    must stay exact are baked onto the flight (`MotionRecording`, `MotionFollowerSet`, on `ScrollFlight.timeline`, with
    `onFlightBraked` for catches).
  - Missing compared with `ListViewImpl`: a scroll indicator, a minimum scroll height, the top overscroll background,
    item reordering, VoiceOver paging.
- Swift 6.4 miscompiles `[weak x]` in a local non-escaping closure that captures a `var` (root `CLAUDE.md`).
- The Postbox access guard only shrinks: v2 files must not add `.postbox` uses (the row's two uses in `ChatListItem.swift`
  need engine replacements in v2).
- `getAppConfigValue` is expensive: never per row or per layout.
- iPhone Duo reserved corners and band layout (`docs/iphone-duo-layout.md`).

## 4. Approaches and decisions

**Scrolling** (the user chose B):
- A. `.stepped`: physics on the main thread each frame, as `UIScrollView` does. The existing header follows the offset
  exactly and unchanged. A stalled main thread stalls the scroll, and rows built on the main thread during a fling cost
  frames.
- **B. `.keyframe`: each fling, settle and programmatic scroll is a render-server flight.** Motion survives main-thread
  stalls. The header must be recorded onto each flight that reaches its range (section 9).

**Search** (the user chose to host it): host today's search unchanged. Rebuilding its panes on CoreList would roughly
double the work.

**Rows** (my call): new ComponentFlow rows (`CoreListComponentItem`), as the News tab does. Hosting today's
`ChatListItemNode` through `ListViewItemCoreListItem` would carry its ListView coupling (the reveal base class,
`selected(listView:)`, headers, insert/remove animations, reorder) and would be thrown away later.

**Code organisation** (my call):
- **A new module** `submodules/TelegramUI/Components/ChatList/ChatListV2Screen`, depending on ChatListUI, as Profile v2's
  `ProfileScreen` sits beside the PeerInfo modules. Putting v2 inside ChatListUI would avoid visibility changes, but every
  v2 edit would recompile the 46k-line module.
- **What v2 reuses from ChatListUI as is**, made `public` with no behaviour change: free functions and value types. The
  data pipeline (`chatListViewForLocation`, the folder and Show Unread predicates, community summaries), entries
  (`ChatListNodeEntry`, `chatListNodeEntriesForView`, `ChatListNodeState`), `ChatListNodeInteraction`,
  `chatListItemStrings` and `ChatListItemContent`, the swipe option builders, the folder screens, `ChatListEmptyNode`,
  the selection and row-deletion helpers. The menu builders in `ChatContextMenus.swift` call six of the old
  controller's methods besides `present` and `push`: `deletePeerChat`, `archiveChats`, `ungroupCommunity` and
  `toggleArchivedFolderHiddenByDefault` through their `ChatListControllerImpl?` parameter, and `deletePeerThread` and
  `selectPeerThread` through casts in the topic menu (`ChatContextMenus.swift:958`, `:981`). The parameter and the casts
  change to a protocol listing the six, which the old controller satisfies without change.
- **Logic that lives in the old screen's classes is copied into v2**, not shared:
  - from `ChatListControllerImpl`'s methods: the action flows (delete, clear, archive, leave, undo, the toolbar
    actions; `CLC:4876-6289`), opening chats (`CLC:1233-1395`), previews and menus' presentation (`CLC:1725-1951`),
    folder management (`CLC:818-1136`, `4182-4475`), the story actions, the lifecycle prompts (`CLC:2244-2712`), the tab
    bar menu and the keyboard shortcuts;
  - from `ChatListNode`'s initializer, where it sits inline in the `ListViewImpl` subclass that also runs the pickers:
    the typing subscription (`CLN:2966-3124`), the contacts suggestion (`CLN:2262-2323`), the pinned reorder writes
    (`CLN:3126-3286`) and the interaction handlers (`CLN:1597-2094`: pin with the premium limits, mute, mark unread).

  Each copy is adapted to v2's state (its pages, its pending removals, its animation tags). The old classes are not
  touched, so the killswitch stays a true fallback and the pickers are unaffected. The cost is two copies (about 3,000
  lines) to keep in step until the old screen is removed; a product change to them in that time is made in both. The
  alternative, extracting this logic behind host protocols both screens implement, avoids the duplication but rewrites
  the fallback's delete path and the pickers' list, where a bug would break both screens.
- **Rewritten in v2**: everything that drives views (layout, the header's content and scrolling, the pager, the lists,
  the rows, the inline forum, search hosting) and the per-location header state that `ChatListLocationContext` holds
  today (title, network status, buttons, forum info, side list buttons, toolbar contents), built from the same signals.

**Off by default** (my call): the flag defaults to off until the parity checklist passes; turning it on by default is a
later, separate decision.

## 5. Routing, flag and killswitch

- **One factory.** Every construction goes through `SharedAccountContext.makeChatListController`, which gains
  `isSideList` and whatever else the direct sites pass. The ten direct `ChatListControllerImpl(` calls (reference 1)
  move to it: `TelegramRootController.swift:776`, `NavigateToChatController.swift:120` and `:562`,
  `ChatControllerOpenPeer.swift:252`, `ChatControllerSideList.swift:115`, `CommunityViewScreen.swift:1082`, and
  `CLC:1432`, `:2013`, `:2046`, `:2179` inside ChatListUI. The factory returns `ChatListV2Screen` or
  `ChatListControllerImpl` per the latched decision. Changing the `SharedAccountContext` protocol means regenerating the
  ComposerHarness stub (`Tests/ComposerHarness/Tools/generate_harness_stubs.py`).
- **The protocol carries what the casts need.** The `ChatListController` protocol gains the members the
  `as? ChatListControllerImpl` sites use (reference 18.2): `effectiveLocation`, `previewing`, `activateSearch(query:)`,
  `setInlineChatList`, `storyCameraTransitionOut`, `hasPendingStories`, `scrollToStories(peerId:)`, the side list's
  members (`isSideList`, `sideListMoreAction`, `subChatRemovalConfirmed/Undone`, `listContentsReady`), and what the story
  upload loop needs. Every cast becomes a protocol cast: `TelegramRootController.swift:771-814` (story upload: today the
  whole loop is inside the cast, so a v2 root would upload nothing), `NavigateToChatController.swift:86-109`,
  `resolveChatListNavigationTarget` and `ChatListNavigationTarget`, `PeerInfoChatMenus.swift:43`, `openMoreMenu`'s stack
  search, `ChatControllerSideList.swift:115-195`. `sharedPreviousPowerSavingEnabled` moves to a shared place both screens
  and `ChatController` use.
- **The decision**, a pure function in a light module with tests (as `ProfileV2Killswitch`):
  `ChatListV2Switch.opensV2(debugFlag:killswitchPresent:)` = `debugFlag && !killswitchPresent`. Key
  `ios_killswitch_disable_chat_list_v2`, presence semantics like every other `ios_killswitch_*` key.
- **Latched once per process** on `SharedAccountContextImpl`, at the first `AuthorizedApplicationContext.init` (next to
  `showNewsTab`, `ApplicationContext.swift:171`), from the primary account's `currentAppConfiguration` (loaded
  synchronously from Postbox before the context exists) and `immediateExperimentalUISettings`. Account switches, temp
  account contexts (which always carry the default configuration) and later opens reuse the latch, so a stack is never
  mixed.
- **The killswitch survives a fresh store.** After a login or Clear Database the account's stored configuration is the
  default until the server's arrives, so a presence check would open v2 against the server's wish for one launch. The
  last value the server sent is persisted in the account manager's shared data (as `LeanSyncCoreServerKeys` does) and
  read at launch when the configuration is the default.
- **The Debug Settings row** "Chat List v2 [Restart App]" (`ExperimentalUISettings.chatListV2`, default off, appended
  with the next stable id).
- **Update 2026-11-25: v2 is the default.** `opensV2(debugOptOut:serverKillswitch:rememberedKillswitch:)` =
  `!debugOptOut && !killswitch`; the row became the opt-out "Chat list: legacy screen [Restart App]"
  (`ExperimentalUISettings.chatListLegacy`, its own key; the opt-in flag is no longer read). The killswitch is unchanged.

## 6. Screen structure

Modelled on Profile v2 (`ProfileScreen`):
- `ChatListV2Screen: ViewControllerComponentContainer`, conforming to `ChatListController` and `KeyShortcutResponder`,
  and overriding the display hooks of reference 18.1: the tab item, its Lottie icon and unread badge, the tab bar actions
  (context menu, disabled action, search activation), the toolbar, `navigationBarTransitionSource`,
  `navigationExpansionSource`, `placesNavigationButtonInSideColumn`, `navigationStackConfigurationUpdated`,
  `keyShortcuts`, scroll to top. (The old controller's base, `TelegramBaseController`, contributes nothing live to the
  chat list: its gift auction panel is fed by nothing, and nothing casts to it.)
- A root `ChatListV2ScreenComponent` and its `View` own: the header (`ChatListNavigationBar`, reused), the folder pager,
  one list host per loaded folder page, the inline forum host, the search host, the toolbar, overlays (empty state,
  shimmer, top panels).
- Handlers are objects registered on an action router, as Profile does, so each area (opening chats, menus, actions,
  stories, folders, search, notices, lifecycle prompts) is its own file.
- `ready` keeps the reference's per-location rules (2.1).
- Pure decisions live in a host-free module `ChatListV2Model` with an `ios_unit_test`: the switch, the animation policy,
  the gesture zone rules, the header scroll rules (fold, unlock hysteresis, snaps, overscroll actions), the pager's
  rules, paging triggers, the selection pan's rules.

## 7. Data

- **Reused unchanged**: `chatListViewForLocation` per location (reference 3.2), the folder and Show Unread predicates,
  community summaries, presences and story stats (both carried by the view), entry building and its display order.
  Array order is the truth: diff by stable id over the given order, never re-sort (reference 3.4). Typing and the
  contacts suggestion come from v2's copies of `ChatListNode`'s subscriptions (section 4).
- **Per folder page, one pipeline** on a serial processing queue, as today: inputs → entries → a row model per entry →
  a diff → one CoreList pass on main, applied strictly in order.
- **Row layout is computed off the main thread.** CoreList measures on main and builds a fresh view for every row that
  scrolls in, while today's row layout (text with entities, badges) runs off main. So the pipeline computes each row's
  layout (text layouts through the thread-safe `TextNode`/`TextNodeWithEntities` makers, sizes, positions) for the
  current width and presentation data on the processing queue, and the row component's `update(width:)` applies it. A
  width change (rotation, split view, Duo posture) recomputes on the queue; a row needed before its layout is ready lays
  out synchronously once.
- **Sliding windows.** The item array CoreList gets is the current Postbox window (50 rows at first, 80 around a point;
  reference 3.3), so the window's ends are the list's ends. The window moves before the user can reach an end that is
  not the real one: when the loaded rows come within a threshold of an end of the array that has more beyond it, and
  when a flight's planned rest (known when it launches or re-bakes) lies past that end. The request is dispatched to the
  next turn (CoreList's loaded-edge callbacks run at the end of a pass). Window passes keep the running flight (they
  overlap the current window and never carry `scrollTo` or `additionalScrollDistance`); the flight re-bakes on the new
  edges. The thresholds and window sizes are tuned in stage 2 so a fast fling never bounces on an end that is not final.
- **Animation policy** (reference 3.5), a pure function in the model module: user-driven changes animate (edit mode,
  pinned order, selection, the archive's reveal and setting, hidden topics, rows named by a user action); data traffic
  does not; folder changes and loading never animate; empty↔content crossfades. The removing-item hint becomes an
  explicit set of action-tagged ids carried with the state change that causes them, instead of a timer.
  **The current screen's recordings are the reference** for how each case looks, including how a chat moves to the top
  when a message arrives; v2 reproduces what is recorded, not what the code suggests.
- **CoreList anchoring**: `.automatic` (a list resting at the top pins its first row, so a chat moving to the top is
  seen). `preloadMargin` is raised for passes that move rows far, so movers within reach animate rather than appear.
- Per page: history preload (root, top 30 rows), visible-row unread counter confirmation and story refresh (over the
  rows actually visible; section 12), the empty and loading states, `ready`/`contentsReady`.

## 8. The list host on CoreList

One `CoreVirtualListView(forEmbedding:deceleration: .keyframe)` per page, wrapped by a host view that gives the screen
the scroll contract of reference 7:
- **Offset reporting** in the reference's terms (from the top inset; negative when pulled down; unknown when the first
  row is not loaded): per frame during drags, from the flight's timeline during flights, and after the host's own passes
  (reported with the pass's transition, then again when it lands).
- **Minimal scroll height** (root: viewport + 150): a CoreList addition, a minimum content extent the engine's max edge
  respects, so a short list can still fold the search field and stories away.
- **Stories pull**: when a drag that started at the top passes −1 with stories shown, the top inset grows by 96 in a pass
  with `compensatesInsetChange: false` (CoreList's documented form for an inset change caused by the user's own drag),
  so the pull tracks the finger to −96 and rubber-bands beyond; it shrinks back past +4. Checked against the current
  screen's recorded feel.
- **Release and snapping, as today**: `shouldStopScrolling` stops a slow fling (|v| ≤ 0.8) that would end inside the
  search fold (0…54) or the strip's range, and when scrolling ends a snap pass (`applyChanges(scrollTo:)`) settles to the
  reference's targets (0 or 54 split at 27; the strip open or closed by its unlock state).
- **Overscroll actions** read the presented offset during drags, as today: reveal hidden rows (strip stage 0.5, or −40
  without stories), open the focused story (stage 1.19), once per drag, with today's haptics.
- **Pinned overscroll background**: a view behind the rows on a content motion mirror, sized to the pinned rows at the
  top.
- **Scroll indicator**: a follower baked on each flight's timeline (`MotionFollowerSet`), applied per frame during drags,
  its length and position from an estimate of the content height (loaded rows plus an average for the rest).
- **Scroll to top** (status bar, tab re-tap with the reference's three-step rule): `applyChanges(scrollTo:)` with a 0.5 s
  spring, loading a top window first when the current one is not at the top. The header opens on the same 0.5 s spring,
  alongside the content rather than locked to it (today it opens on its own 0.3 s slide); both land together.
- **Taps on moving content**: a touch that stops a flight is the stop only; the row tap reads
  `lastTouchCaughtMovingContent`.
- **Accessibility**: a host that scrolls a focused row into the band and pages on `accessibilityScroll`, announcing the
  reference's scroll status (Profile v2 and the chat history backend are the patterns); non-current pages are hidden from
  VoiceOver.
- **Horizontal insets** go to the rows, not to CoreList, so highlights and swipe surfaces run under the side insets
  (the chat history backend's arrangement).

## 9. The header

`ChatListNavigationBar` is reused with its components. The screen drives `applyScroll(offset:allowAvatarsExpansion:)` as
the reference describes (7), in three ways:
- **Drags**: applied per frame, as today.
- **Programmatic motions** (snaps, `scrollToStories`, scroll to top, tab switches): the header is applied once with a
  transition matching the pass's curve (a 0.5 s spring scroll gets a 0.5 s spring header, as News does). Snaps and
  `scrollToStories` move the content only within the fold or the strip's range, where the header's pose follows the
  offset point for point, so on the same curve the header stays locked to the content. Scroll to top travels further
  than the fold, so the header moves alongside it and lands with it (section 8).
- **Flights** (flings and their bounces): a flight whose path changes anything that follows the offset is **recorded
  onto the flight**. Those
  followers are the header (offsets below 54 and the strip's range), the pinned-row edge tint (while pinned rows pass
  under the header), the top panels and the empty and shimmer overlays (on short lists). The screen runs their passes at
  the flight's vertices where they change, in a recording mode, and installs one keyframe animation per changed layer
  key on the flight's timeline (CoreList's `MotionRecording`), so they move with the content on the render server. A
  flight that stays below the fold with no pinned rows near the top records nothing. A catch truncates the recording
  with the flight (`onFlightBraked`); a re-bake records again; a drag removes it.
- **Events on a recorded flight**: at each sampling tick of a recorded flight, the passes run in an events mode that
  writes no geometry but updates their state (the strip's unlock latch, the header's fold state, accessibility frames),
  as Profile's `.events` mode does; the final pose is applied when the flight ends. Haptics fire only for finger-driven
  changes, as today, so never during a flight.
- **The recording mode** is added to `ChatListNavigationBar`, opt-in so its other hosts (Contacts, Community, mini apps,
  pickers) are unaffected. It suppresses side effects (haptics, story order changes, animations a component would
  start) and records the header subtree's layer values (position, bounds, opacity, transform, hidden, corner radius)
  after each vertex's pass, treating a layer created mid-recording as hidden before its first vertex.
- **When the recording must be ready**: a fling toward the top learns the top edge only when the first row enters the
  loaded band, so the flight re-bakes, and must be recorded, shortly before it reaches the header's range. The root
  list's `preloadMargin` is raised to leave time for this.
- **Stage 2 decides the approach by measurement.** Exit criteria, on a K simulator at `-Onone`:
  - In recordings of ten flings to the top (slow to fastest) and the same flings under the stall proof (a DEBUG switch
    blocking the main thread for 60 ms every fourth tick, as Profile's), the search field and the title stay within 1 pt
    of their place relative to the content in every frame.
  - In recordings of the snaps (fold and strip, both directions), the same 1 pt rule holds; scroll to top lands with
    the header and the content at rest together.
  - One recording costs at most 8 ms of main-thread time.

  If either fails, the header's fold and strip poses are restructured into one pure function written through a writer
  with apply, record and events modes (Profile's `ProfileMotionWriter` shape), which costs the extra work of threading
  it through `ChatListNavigationBar`'s components; stage 3 starts after that.

## 10. Rows

- One row component (`ChatListV2RowComponent`) for every variant of reference 4.1, from the reused `ChatListItemContent`
  and `chatListItemStrings` plus the precomputed layout (section 7). Identity is the entry's stable id, kept across
  pinned/unpinned, selection mode and folders. The component's `==` decides reconfiguration; closures are compared by
  presence, as News does.
- Built from reusable pieces: `AvatarNode` (story transitions and the profile read it), the badge, status, typing and
  online-marker nodes through their views, `EmojiStatusComponent`, the tag list component, text through
  `TextNode`/`TextNodeWithEntities` layouts.
- **Swipe actions** through `ItemListRevealOptionsItemView` (the view port of today's reveal base class, which News uses
  on CoreList). Four things it lacks are added to it: holding the options while closing (Unhide), resetting after a fill
  (Hide), the side list's resting corner radius, and a host hook for "a touch on another row closes the open one and is
  swallowed". The row makes the list's pan wait for its reveal recognizer (`shouldBeRequiredToFailBy`, as
  `NewsPostRevealView` does), never the reverse. One row open at a time, closed on drag start, on a touch elsewhere and
  after actions (reference 4.4). Separators next to an open row are computed by the host across loaded rows. An open
  row stays open through updates that do not change its options.
- **Tap and highlight**: highlight after 0.08 s of an unmoved touch, cancelled at 4 pt, held while the opened chat
  pushes; nothing when the touch stopped moving content. In edit mode a tap toggles selection.
- **Long press**: `ContextControllerSourceView` around a `ContextExtractedContentContainingView`, giving the preview
  source the menus need (reference 12), with the inline-navigation and topic-pill variants. In-flight context gestures
  are cancelled when a drag begins.
- **Accessibility**: one element per row with the reference's label, value and custom actions (4.6).
- **Insert, remove, move and resize** follow CoreList's animation contract, tuned to match the recorded reference.
- **Hidden archive and hidden General topic**: a zero-height row growing downward on reveal, pushing the chats down,
  with alpha and blur (reference 9).

## 11. Other areas

- **Folder pager** (reference 8): an `InteractiveTransitionGestureRecognizer` with the same allowed-direction rules, the
  rows' reveal recognizers and the list pans waiting for it, the same rubber band, release rules and 0.45 s spring
  settle, interruptible settles, neighbour pages scrolled to the header's fold, the premium folder limit and the story
  camera swipe. Where the list is a tab and the tab bar takes swipes (`TabBarController.takesSwipesBetweenTabs`), the
  outward swipe at the first and the last folder is the tab bar's swipe between tabs (`chatListV2TabSwipeDirections`),
  and so is every swipe with one folder: the story camera's swipe gives way to it there. The tab strip follows the
  progress.
- **Edit mode, selection, the two-finger selection pan with edge auto-scroll (`scroll(by:)`), the toolbar, folder
  reorder** (reference 10). **Pinned reorder** is built in v2: a drag from the handle lifts the row, other rows make room
  locally as it passes (an optimistic order applied in the pipeline), the edges auto-scroll, each accepted step writes the
  pinned order as today, and the local order is dropped once the data agrees.
- **Action flows and undo** (reference 11), copied (section 4). Commit on leaving the screen and on folder switches, one
  pending toast at a time, as today.
- **Menus and previews** (reference 12) through the shared builders, with the v2 screen as their host.
- **Search** hosted as today (reference 13): a `SearchDisplayController`, the placeholder handoff, the activation and
  deactivation order, the callbacks into the screen. `CommunityViewScreen` is the template for hosting it in a
  ComponentFlow screen.
- **Locations and modes** (reference 1, 14): archive, forum (topics, the forum's group call state), Saved Messages
  sub-chats, the inline forum (avatar strip, slide in and out, blended header, swipe to close), the side list (text-fit
  rows, highlight plates, "All Messages", topic tags), previews (no tab item, buttons or story subscriptions).
- **Stories**, **notices and panels**, **lifecycle prompts**, **keyboard shortcuts**, **iPad split highlight**, **iPhone
  Duo** layout: as the reference describes (2.2, 6, 14.3, 15).

## 12. Behaviour changes

Crashes are fixed. Visible behaviour is kept. Defects that exist only because of the current screen's plumbing are not
reproduced, since v2 does not have that plumbing (my calls, for the user to check):
- **Fixed** (in v2's copies; the old screen keeps its code): ⌘⌥1–9 reading out of bounds with fewer than 9 chats;
  `reloadFilters`' fallback trapping when the selected first folder is removed; the removal alert's Cancel not completing
  (reference 20, bugs 2, 3, 9).
- **Not reproduced**: an open swipe on topic and archive rows closing on any update and cancelling a drag; the
  removing-item hint left set; a pending folder page overriding a later choice; the live-stream swipe not following the
  finger; the off-by-one visible window for counters and re-hiding (reference 20, bugs 4–8).
- **Changed**: a single-row pending removal hides the row on every loaded folder page, not only the current one
  (reference 11.1; today bulk removals already do this). Neighbour folder pages are live during a swipe: today a page
  sliding in mid-swipe ignores taps until the swipe settles.
- **Kept**: the other quirks the reference lists (for example the edit-mode title staying "Chats", the date not
  refreshing, search staying enabled in edit mode).
- **Not ported**: the reference's dead code (20).

## 13. Verification

- **Recorded side-by-side checks.** For each interaction in the reference, record the current screen and v2 on a K
  simulator and compare frames (`tools/animation_sheet.py`): scrolling and flinging to the top, the search fold, the
  stories pull and unlock, snaps, hidden archive reveal, swipe actions, folder paging, back swipe, long press, reorder,
  selection pan, edit mode, deletion and undo, inline forum, search open and close. Flights are checked for the header
  staying on the content in every frame, with and without the stall proof.
- **Host-free tests** (`ChatListV2Model`): the switch and its latch, the animation policy, gesture zones, scroll and
  release rules, pager rules, paging triggers, selection rules, entry order.
- **Hosted tests** for the list host's offset reporting and paging, and the row's layout.
- **A device check** of scrolling under load before the flag's default changes (the simulator's frame pipeline differs
  from a device's).
- **The old screen**: the full build and a recorded smoke check (open, scroll, swipe, delete with undo, archive, folders,
  search, story upload from the root) after each change to shared code: routing, the protocol, visibility, the menu
  builders' parameter type.

## 14. Stages

Each stage ends with a full build and its checks; the flag stays off by default throughout.
1. **Routing and switch**: one factory, the widened protocol and retyped casts, the switch, its latch and persistence,
   the Debug Settings row; v2 is an empty screen. The old screen's smoke check passes.
2. **Root list skeleton and the header on flights**: the list host, sliding windows, simple rows, drags, flights, the
   recording mode and its measurement (section 9's exit criteria), scroll to top, the stories pull, snaps. This stage
   decides the header recording approach.
3. **Rows**: every variant, layout off main, tap and highlight, swipe actions, long press and menus, story transitions,
   hidden archive; the late-row pass mark (section 15), with CoreList changes if it needs them.
4. **Folders, edit mode, actions**: the pager, tabs, Show Unread, edit, selection, toolbar, pinned and folder reorder,
   the action flows and undo.
5. **Other locations and search**: archive, forum, Saved Messages, inline forum, side list, previews, search hosting.
6. **The rest of the reference**: notices and panels, lifecycle prompts, accessibility, keyboard, iPad, Duo, empty and
   loading states; then the full side-by-side pass and a device check.

## 15. Risks

- **Recording the header** may cost too much or miss state (section 9). It is measured in stage 2, with a known
  fallback.
- **Rows arriving late.** Under `.keyframe` a stalled main thread does not stop the motion, but rows beyond the loaded
  band appear late. Layout off main and a larger preload margin address it. The pass mark: no visible gap during flings
  on a K simulator at `-Onone` without the stall proof, and on a device in a release build; under the stall proof the
  motion continues and a late row may briefly show the list's background (no stand-in rows, which would be a visible
  change). If layout off main and margins fall short, changing how CoreList creates rows (a reuse pool, or building
  views ahead along a flight's path) is in scope for stage 3, with CoreList's own test suite.
- **Bouncing on a window's end** if the next window arrives after a fast fling reaches it. Addressed by requesting it
  from the flight's planned rest; tuned in stage 2.
- **The stories pull on CoreList** has no precedent; mid-drag inset changes are documented but untested in this shape.
- **CoreList additions** (the minimum extent; the reveal view's four features) touch shared code that has its own
  test suites (CoreList's xcodebuild suite on K2).
- **Gesture arbitration** among the pager, row swipes, the back swipe, context gestures and the list pan is the most
  likely source of regressions. It is verified from recorded frames on the simulator, and on a device for a back swipe
  during a fling (an open item in CoreList's guide).
- **Two copies of the old screen's logic** (about 3,000 lines, section 4) drift if a product change lands in one only,
  until the old screen is removed.

## 16. Left to the builder

File layout inside the module; the action router's shape; how the row component splits into subcomponents; the
scroll indicator's content-height estimate; `preloadMargin` values and the window thresholds within section 7's rule;
how recordings are scripted; test names.

## Background

The reference was written from per-area research notes kept in the git-ignored workspace
`.superpowers/sdd/chat-list-v2/research/`. This design does not depend on them.
