# Chat list v2 (`ChatListV2Screen`)

The chat list rebuilt on CoreList, in parity with `ChatListControllerImpl`
(the old screen; its reference is [`docs/chat-list/chat-list-controller.md`](../../../../../docs/chat-list/chat-list-controller.md),
the design [`docs/superpowers/specs/2026-11-18-chat-list-v2-design.md`](../../../../../docs/superpowers/specs/2026-11-18-chat-list-v2-design.md)).
It covers every place the old screen does: the root with folders, the archive, forums, Saved Messages sub-chats, the
inline forum, context-menu previews and the chat side list.

## Which screen opens

`SharedAccountContextImpl.makeChatListController` is the only construction site; it returns v2 when the process
latched it. The latch (`latchChatListV2`, called once from `ApplicationContext` for the primary account) decides from
Debug Settings ▸ "Chat List v2 [Restart App]" (`ExperimentalUISettings.chatListV2`) and the server's killswitch
`ios_killswitch_disable_chat_list_v2` (any value, `false` too, turns v2 off): `ChatListV2Switch.opensV2`. A fresh store
has the default configuration until the server's arrives, so the last value each account's server sent is remembered
(`ChatListV2SwitchMemory`, written in `AccountContext`) and used until then. A change takes effect at the next launch.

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
- **`CoreListItem` conformers are classes.**
- **Never read `getAppConfigValue` per row**; read configuration once per update.
- **A row reads state the entries do not carry** (the inline forum's highlight): bump the page's row revision
  (`ChatListV2PageData`), which lays every row out again as ListView's `.ForceUpdate` did. The folders (their tags) and
  Premium are such inputs on every update: their change lays every row out again (`ChatListV2RowRefresh`, the old
  list's `forceAllUpdated`); a new input of `chatListNodeItems` that the entries do not carry joins them.
- **Rows take the left and right insets each on its own side** (`ChatListV2PageData.updateSideInsets`), as ListView
  passes them: iPhone Duo's side strip is on one side only (`docs/iphone-duo-layout.md`), and the larger inset on both
  sides narrowed the rows by the strip's width again on the other side.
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
- **The header's stories strip animates only when driven every frame** (`StoryPeerListComponent` drops the transition a
  pass gives it): while the stories pull is on the list decelerates `.stepped` and its snaps play as the engine's own
  animated scroll (`ChatListV2ListView.animateScroll`, reported every frame), as ListView's animated scroll did, never
  as a pass (the strip jumped while the rows slid).
- **Row changes animate only when the user made them** (`chatListV2AnimatesUpdate`, the old list's `disableAnimations`):
  edit mode, pinned order, selection, the archive's and hidden topics' reveal, and the row a user action names
  (`setCurrentRemovingItemId`, bracketing the action's data change), with ListView's 0.4 s spring; data traffic applies
  at once. A new action that removes or inserts a row brackets its change the same way, or it will not animate.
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
  screen's open chat, highlighted on every page and in the side list).

## Tests

- Host: `./build-input/bazel-9.2.0-darwin-arm64 test //submodules/TelegramUI/Components/ChatList/ChatListV2Model:ChatListV2ModelTests`
  (switch, window, scroll rules, folders and pager, selection, story order, scroll indicator, animation policy, window
  requests).
- iOS (`Make.py test --target`): `//submodules/TelegramUI/Components/ChatList/ChatListV2ListHost:ChatListV2ListHostTests`
  (offsets, scroll targets), `//submodules/TelegramUI/Components/MotionBake:MotionBakeTests` (the header's recording, shared
  with News), `//submodules/TelegramUI/Components/ListViewItemCoreListHost:ListViewItemCoreListHostTests`
  (hosted rows' taps and lifts).
- On a simulator, check v2 against the old screen side by side (Debug Settings flag, relaunch) from recorded frames.
