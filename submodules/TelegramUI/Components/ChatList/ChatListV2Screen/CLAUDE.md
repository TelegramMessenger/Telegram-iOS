# Chat list v2 (`ChatListV2Screen`)

The chat list rebuilt on CoreList, in parity with `ChatListControllerImpl`
(the old screen; its reference is [`docs/chat-list/chat-list-controller.md`](../../../../../docs/chat-list/chat-list-controller.md),
the design [`docs/superpowers/specs/2026-11-18-chat-list-v2-design.md`](../../../../../docs/superpowers/specs/2026-11-18-chat-list-v2-design.md)).
It covers every place the old screen does: the root with folders, the archive, forums, Saved Messages sub-chats, the
inline forum, context-menu previews and the chat side list.

## Which screen opens

`SharedAccountContextImpl.makeChatListController` is the only construction site; it returns v2 when the process
latched it. **v2 is the default since 2026-11-25.** The latch (`latchChatListV2`, called once from `ApplicationContext`
for the primary account) opens it unless the server's killswitch `ios_killswitch_disable_chat_list_v2` (any value,
`false` too) or Debug Settings ▸ "Chat list: legacy screen [Restart App]" (`ExperimentalUISettings.chatListLegacy`, one
device) keeps the old screen: `ChatListV2Switch.opensV2`. The killswitch is read from the configuration stored at
launch, so it reaches an updated install on its first launch if the server stated it before that install's last
configuration fetch, else on the launch after the next fetch. A fresh store (a login, Clear Database) has the default
configuration until the server's arrives, so the last value each account's server sent is remembered
(`ChatListV2SwitchMemory`, written in `AccountContext`) and used until then; a first login on a device, with nothing
remembered, opens v2 for that launch. A change takes effect at the next launch. The old opt-in flag
(`ExperimentalUISettings.chatListV2`, stored as `chatListV2`) is no longer read: it was false on nearly every install.

Code outside the screens reaches either one through `ChatListController` (AccountContext) and `ChatListMenuHost`
(ChatListUI); never cast to a concrete screen.

## Shape

- **Modules**: `ChatListV2Model` (pure rules, host tests), `ChatListV2ListHost` (the CoreList list view and its offset
  model), `ChatListV2Screen` (everything else). `ListViewItemCoreListHost` hosts a `ListViewItem` in a CoreList row.
- **Rows are the old screen's `ChatListItem`s**, built by ChatListUI's own mapper (`chatListNodeItems`) from the entries
  ChatListUI computes (`chatListNodeEntriesForView`), and hosted as `ListViewItemCoreListItem`s. Both screens draw the
  same rows; a row change is made once, in ChatListUI.
- **Per page**: `ChatListV2PageData` (the Postbox window for the requested location on a serial queue, entries, items),
  `ChatListV2PageInteractionHost` (a page's `ChatListNodeInteraction` and `ChatListNodeState`, copied from
  `ChatListNode`), `ChatListV2PageView` (the list, taps, reorder, empty and loading states, the scroll indicator).
- **Per screen**: `ChatListV2ScreenShared` (the folder registry and story state), `ChatListV2ScreenComponent.View` (the
  pager, the header, the inline forum), `ChatListV2HeaderModel` (title, buttons and toolbar per location, the old
  `ChatListLocationContext`) and `ChatListV2HeaderHost` (the `ChatListNavigationBar` and its recording on flights).
  The screen's behaviour is split by subject into `ChatListV2Screen*.swift` files (folders, menus, row actions, action
  flows, search, stories, status, inline forum, keyboard, lifecycle).
- Copied code names its source as `CLC:`/`CLCN:`/`CLN:` line ranges (ChatListController, ChatListControllerNode,
  ChatListNode). Keep those anchors when changing it, and change the old screen's side in the same way while both ship.

## Rules

- **No Postbox in these modules**: no `import Postbox`, no `.postbox` (the import check enforces it). What only Postbox
  offers is reached through a ChatListUI function that already may (`chatListDownloadsState`), not a new access here.
- **ChatListUI edits for v2 are visibility-only or additive**, or a move of old code into a shared function the old
  screen then calls unchanged. The old screen's behaviour must not change.
- **Every callback of a page's interaction host is assigned** (`setupPageHost`, the row and notice actions in
  `setupRowActions`): an unassigned one is a tap that does nothing. The mini app's OPEN button and five header notices
  were such taps from v2's first version until #328. A debug build asserts it (`chatListV2UnassignedCallbacks`); only a
  callback no main-list row calls, or one the old screen leaves unset too (the selection limit), joins
  `ChatListV2PageInteractionHost.callbacksUnsetOnTheChatList`.
- **`CoreListItem` conformers are classes.**
- **Never read `getAppConfigValue` per row**; read configuration once per update.
- **A row reads state the entries do not carry.** The folders (their tags) and Premium are such inputs on every
  update: their change lays every row out again (`ChatListV2RowRefresh`, the old list's `forceAllUpdated`); a new input
  of `chatListNodeItems` that the entries do not carry joins them. State the rows read from the interaction while they
  lay out (the inline forum) is laid out by the page at once instead (next rule).
- **What a row's content takes for itself, the row does not select** (`ListViewItemCoreListSelectionRecognizer`, as
  ListView never heard those touches): a touch on a control in the row (the unread forum topic, a `HighlightTrackingButtonNode`;
  a web app's Open) is the control's, and a lift on the avatar waits for its single tap (the stories) and selects only
  if it fails. Selecting at the lift regardless opened the chat under the stories and the forum under its topic
  (2026-11-28).
- **Rows take the left and right insets each on its own side** (`ChatListV2PageData.updateSideInsets`), as ListView
  passes them: iPhone Duo's side strip is on one side only (`docs/iphone-duo-layout.md`), and the larger inset on both
  sides narrowed the rows by the strip's width again on the other side.
- **A folder swipe only moves the pages** (`movePages` on every `.changed`): their size and insets are the last
  layout's, so re-running their lists' passes (`layoutPages`) changed nothing and cost 2.4 ms per frame on the simulator
  (median of 33 frames; 0.31 ms without, 2026-11-25), several times that on a phone. `.began` and the release lay them
  out as before.
- **A page passes on only a layout that changes something** (`ChatListV2PageView.listedPass`): a layout with the size,
  insets and update its list last had is not passed on, as ListView returns early from a transaction that changes
  neither (LV:2009). Every pass diffs all the rows (`computeDiff`, `ChatListNodeEntry` equality), and the screen lays
  every page out on each of its updates: on each frame of the inline forum's back swipe the root page's and the forum's
  passes were half of the ~30 ms a frame took in a debug simulator build (2026-11-27, Time Profiler); without them a
  frame is ~10 ms, nearly all the root rows' own relayout, which the old list does on every frame too (`.ForceUpdate`).
  Anything new a pass must re-read joins the `listedPass` check, or it reaches the list only with the next update. A
  skipped pass still reports the offset with the layout's transition (`ChatListV2ListView.reportLayout`): the header and
  its pinned tint follow those reports, and without the root page's animated one a forum opening or closing inline cut
  the header's crossfade short (the forum list's first report, immediate, came first).
- **A page clips to its bounds** (`ChatListV2PageView`), as ListView does (LV:597): a row swiped open moves its content
  out of the row's bounds, and an unclipped neighbour page drew its open row over the current page, beside that page's
  own rows (#369). A folder switch (a tab's tap, the pager's `.began`) also closes the open swipe of the page it leaves
  (`closeRevealedOptions`, the old screen's `onFilterSwitch`); at `.began`, as there, so a cancelled swipe or the story
  camera's swipe closes it too. What a page draws must stay inside its bounds: the inline forum's separator is its
  page's first pixel column (at x -1 px the clip cut it away).
- **Neighbour pages** load once the screen has appeared and are matched to the header's fold while a swipe runs; only
  the current page has callbacks wired and is visible to VoiceOver.
- **The chat side list** (`isSideList`) uses inline side-list rows, the "All Messages" row of Saved Messages and direct
  messages, no padded scroll height, the search field shown at start, its own header (title plate, avatar, the host's
  More menu) and, for forums, topic icon tags under the search field.
- **A list shorter than the screen scrolls only far enough to fold the search field** (`ChatListV2ListView`'s minimum
  content height), where the old screen let it scroll by both insets and carried its rows under the header. A deliberate
  difference: keep it.
- **The area above the first row takes the pinned rows' colour** when the top rows are pinned
  (`chatListV2ShowsPinnedTopFill`, the old `keepTopItemOverscrollBackground`): `ChatListV2ListView.topFillColor`, a fill
  in a content motion mirror behind the list, so it follows the first row through flights; after a pass it copies the
  row's own slide. Anything drawn behind the rows that must follow them goes the same way, not from offset callbacks.
- **The screen never updates inside its own update** (`requestUpdate`, every update request of the screen view): its host
  traps on it (`ComponentHostView`: `precondition(!isUpdating)`), and a page's pass reaches the header model synchronously
  (a list's offset report changes the page's state; SwiftSignalKit's main-queue delivery runs inline on main). Such a
  request waits for the next main-queue turn, coalesced, an animated transition kept over an immediate one
  (`ChatListV2DeferredUpdate`). The crash of 2026-11 (a user's log): a pull revealing the hidden archive in the frame a
  row left the screen. Call `requestUpdate`, never `state.updated`, from the view.
- **A hidden row (the archive hidden by default, a hidden General topic) counts as on screen from the row above the first
  visible one, collapsed too** (`chatListV2CountsHiddenRow`, CLN:2939): it has no height until the page's data catches up
  with its reveal, and a pass in between read it as gone and undid the reveal.
- **The list decelerates `.stepped` only while the stories pull is on** (`applyStoriesPull`): the pull ending, under the
  finger or mid-fling, switches back to `.keyframe`, and the engine hands a fling running stepped to a keyframe flight on
  the same path (`PhysicsScrollEngine.decelerationMode`). Left stepped until the scroll ended, a fling that started in
  the pull (or a release after a drag out of it) ran on the main thread, and every turn longer than a frame froze it: the
  mid-fling hitch the user saw on iPhone Duo (2026-11-23; 35-47 ms turns there).
- **The header's stories strip animates only when driven every frame** (`StoryPeerListComponent` drops the transition a
  pass gives it): while the stories pull is on the list decelerates `.stepped` and its snaps play as the engine's own
  animated scroll (`ChatListV2ListView.animateScroll`, reported every frame), as ListView's animated scroll did, never
  as a pass (the strip jumped while the rows slid).
- **Row changes animate only when the user made them** (`chatListV2AnimatesUpdate`, the old list's `disableAnimations`):
  edit mode, pinned order, selection, the archive's and hidden topics' reveal, and the row a user action names
  (`setCurrentRemovingItemId`, bracketing the action's data change), with ListView's 0.4 s spring; data traffic applies
  at once. A new action that removes or inserts a row brackets its change the same way, or it will not animate.
- **The inline forum lays the root's rows out in the turn that moves it** (`ChatListV2PageView.setInlineNavigationLocation`,
  CLN:3903-3970): the location is written to the page's interaction, which the rows read while they lay out, and the
  loaded rows lay themselves out again at once (`ListViewItemCoreListView.relayout`, ListView's synchronous
  `.ForceUpdate`): immediately while a back swipe moves the forum, so they follow it frame by frame, and on ListView's
  0.4 s spring when it opens, closes or settles, folding the avatars into the column and back (`.AnimateInsertion`).
  Rows made later read the location as they are built. **Never through the page's data**: its updates land on a later
  main-queue turn, so the rows trailed the forum (measured 2026-11-27: a pass 1.9 ms after each swipe step at the
  median, up to 31.5 ms; in a 60 fps recording the column moved a frame after the forum in 14 of 47 steps, in 0 of 12
  laid out at once), and one still on its way at a release laid them out closed before the release's animation could
  run (they snapped).
- **A running header recording is made again only when an update changed what the header draws**
  (`ChatListV2PassInputs`: the bar's component, its size, the stories' expansion). The chat list's data (folder counts,
  the chat-list state, stories) re-renders the screen several times a second on a busy account. Re-recording at every
  update cost 9-14 whole recordings per flight toward the top; now those updates skip it (`CHATLIST-BAKE skipped` with
  `TG_CHATLIST_BAKE_LOG=1`). Anything new the header's pass reads joins those inputs, or a recording keeps it stale.
- **The header's recording captures masks** (`MotionBake.Captures.masks`): the bar's soft bottom edge
  (`EdgeEffectView`) fades through a layer mask that the pass resizes as the search field folds. Not recorded, the mask
  stayed laid out for the flight's end, and a flight to the top drew the tint at full strength under the folded tabs,
  ending in a hard line (2026-11-21). A recording keeps only what it captures: anything the pass changes outside the
  captured keys stays at the last vertex for the whole flight.
- **Keyboard and iPad**: `keyShortcuts` (`ChatListV2ScreenKeyboard.swift`) and `updateNavigationCustomData` (the split
  screen's open chat, highlighted on every page and in the side list). **Escape** closes the screen on top as on the old
  screen: both resolve it in ChatListUI's `chatListEscapeResolution` (the navigation walk, moved out of
  `ChatListControllerImpl.escapePressed`) and close through `chatListCloseFromEscape` (the screen's own Back). A screen
  over the list closes, then an open search, then the screen beside the list; then the inline forum closes or a pushed
  list goes back (as the header's Back); only the root list with nothing open opens its search.
- **No snap under a finger.** A touch that catches a fling ends the flight at touch delivery, before any drag begins,
  and the pager or the pop recognizer can hold the drag's begin while the finger stays down: `ChatListV2ListView` holds
  `onScrollingEnded` until the lift (`PhysicsScrollEngine.isTouchDown` / `onTouchUp`), or the screen snapped the list to
  the header's folds under the still finger. A drag that follows reports the end itself.
- **`currentPageData` is a lookup**: `setSelectedFolder` makes a folder's page data (`pageData(for:)`, which starts its
  subscription and wires its host); reading the property never creates it.

## Tests

- Host: `./build-input/bazel-9.2.0-darwin-arm64 test //submodules/TelegramUI/Components/ChatList/ChatListV2Model:ChatListV2ModelTests`
  (switch, window, scroll rules, folders and pager, selection, story order, scroll indicator, animation policy, window
  requests, callback wiring).
- iOS (`Make.py test --target`): `//submodules/TelegramUI/Components/ChatList/ChatListV2ListHost:ChatListV2ListHostTests`
  (offsets, scroll targets), `//submodules/TelegramUI/Components/MotionBake:MotionBakeTests` (the header's recording, shared
  with News), `//submodules/TelegramUI/Components/ListViewItemCoreListHost:ListViewItemCoreListHostTests`
  (hosted rows' taps, lifts and `relayout`).
- On a simulator, check v2 against the old screen side by side (Debug Settings ▸ "Chat list: legacy screen", relaunch)
  from recorded frames.

## Measuring scroll (DEBUG)

`ChatListV2ScrollTraceProbe` (ChatListV2ListHost), launched with `SIMCTL_CHILD_TG_CHATLIST_SCROLL_TRACE=1` (a device:
`devicectl device process launch --console … -e '{"TG_CHATLIST_SCROLL_TRACE":"1","OS_ACTIVITY_DT_MODE":"YES"}'`; NSLog
reaches the console only with `OS_ACTIVITY_DT_MODE`):
- **Logs** `CL-TURN` (main-thread turns over 12 ms, the commit included), `CL-WINDOW` (window requests and applies, with
  their cost), `CL-END` (a window's last row loaded: the end a flight bounces on until the next window lands) and
  `CL-PAGER` (each folder swipe frame's cost). A swipe that reaches the pager's `.changed`:
  `axe swipe --start-x 220 --start-y 500 --end-x 140 --end-y 500 --duration 0.3 --delta 4` (axe's default 50 pt sampling
  makes an 80 pt swipe two samples, which pages without a `.changed`); from the middle of a row, 80 pt, 0.3 s, so no row
  reveals or full-swipes (the real account).
  `TG_CHATLIST_FLIGHT_TRACE=1` adds CoreList's flight trace as `CL-TRACE` (launches, `STEPPED`/`KEYFRAME`, `REBAKE`,
  `HAND-OFF`, the rendered path against the planned one), without symbolicated callers.
- **Flicks with no touch on a row** (the real account): `xcrun simctl spawn <udid> notifyutil -s <name> <pt/s> -p <name>`
  with `org.telegram.chatlist.flick-older`/`-newer` (a flick through the engine's own pan entry points,
  `PhysicsScrollEngine.debugFlick`), `drag-older`/`-newer` (a 200 pt drag, then the release), `burst-older`/`-newer`
  (five flicks 0.25 s apart, so the fast-scroll streak builds); `org.telegram.chatlist.stories` opens the stories strip;
  `org.telegram.chatlist.reenter` makes the header ask for an update from inside the screen's (the crash's re-entry:
  `CL-REENTER`, then `CL-DEFER` when it is deferred).
- **A slow device's windows**: `TG_CHATLIST_WINDOW_DELAY_MS` delays moved windows, `TG_CHATLIST_WINDOW_COUNT` shrinks
  them. With windows 800 ms late a fling brakes into a window's end and loses its momentum when it re-plans (400 ms did
  nothing); real loads take 25-50 ms on the simulator, the iPhone Air and the Duo (2026-11-23), so it was not the Duo's
  hitch.
- **Trap: Debug Settings ▸ "Chat: CoreList scroll trace"** turns CoreList's trace on app-wide once any chat has opened
  (`makeCoreListChatHistoryBackend`). Its lines name their callers, which symbolicates a stack for every halt, and every
  page update halts each page's list: 100-500 ms turns while scrolling chat list v2. Measure with it off.
- **Open, measured 2026-11-23**: every header-model update (typing, the page's state, folder counts) re-renders the whole
  screen and every page's list, 20-50 ms turns on the Duo; keyframe flights do not feel them, drags and stepped motion
  do. A flight planned more than half a window past the loaded rows re-requests the same window on every update until
  it slows (`chatListV2WindowRequest` centres the next window on the loaded end): up to 8 identical loads per fast fling.
