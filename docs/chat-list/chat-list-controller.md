# The chat list screen (`ChatListControllerImpl`): what it does and how it works

This describes the chat list screen as it is in `submodules/ChatListUI` at commit `176f1cfe9f`. Line anchors are for
that commit and drift as the code changes; the symbol next to each anchor is the stable part. It is a reference for
anyone changing or replacing the screen: every behaviour listed here is something a user can see or rely on.

Statements are read from the code. Gesture arbitration tables, the stories pull's 1:1 feel and the tab strip's timing
are derived from code, not measured on a device. Items under "Bugs, quirks and dead code" marked *verified* were
re-checked by hand; the others are as read.

Abbreviations:

| Short | Path |
|---|---|
| `CLC` | `submodules/ChatListUI/Sources/ChatListController.swift` (8.1k lines) |
| `CLCN` | `submodules/ChatListUI/Sources/ChatListControllerNode.swift` (`ChatListContainerNode`, `ChatListControllerNode`) |
| `CIN` | `submodules/ChatListUI/Sources/ChatListContainerItemNode.swift` |
| `CLN` | `submodules/ChatListUI/Sources/Node/ChatListNode.swift` |
| `Entries` | `submodules/ChatListUI/Sources/Node/ChatListNodeEntries.swift` |
| `Loc` | `submodules/ChatListUI/Sources/Node/ChatListNodeLocation.swift` |
| `Trans` | `submodules/ChatListUI/Sources/Node/ChatListViewTransition.swift` |
| `CLI` | `submodules/ChatListUI/Sources/Node/ChatListItem.swift` (6.5k lines) |
| `CCM` | `submodules/ChatListUI/Sources/ChatContextMenus.swift` |
| `NB` | `submodules/TelegramUI/Components/ChatListHeaderComponent/Sources/ChatListNavigationBar.swift` |
| `HC` | `submodules/TelegramUI/Components/ChatListHeaderComponent/Sources/ChatListHeaderComponent.swift` |
| `SPL` | `submodules/TelegramUI/Components/Stories/StoryPeerListComponent/Sources/StoryPeerListComponent.swift` |
| `SCN` | `submodules/ChatListUI/Sources/ChatListSearchContainerNode.swift` |
| `SLP` | `submodules/ChatListUI/Sources/ChatListSearchListPaneNode.swift` |
| `IEI` | `submodules/ItemListUI/Sources/ItemListEditableItem.swift` (the swipe base class `ItemListRevealOptionsItemNode`) |
| `LV` | `submodules/Display/Source/ListView.swift` |

---

## 1. Where the screen appears

`ChatListControllerImpl` is one class for four locations (`ChatListControllerLocation`,
`submodules/AccountContext/Sources/ChatListController.swift:6-10`):

| Location | Where | Notes |
|---|---|---|
| `.chatList(groupId: .root)` | the Chats tab (`TelegramRootController.swift:208`, through `makeChatListController`) | the only tab; folder tabs, stories strip, notices, preload, unread-only mode, onboarding prompts |
| `.chatList(groupId: .archive)` | pushed from the archive row (`CLC:1432`), from the story camera flow (`TelegramRootController.swift:776`) | archived stories in the strip (hidden subscription) |
| `.forum(peerId:)` | a forum's topic list: pushed, opened inline beside the root list, or as a chat's side list | topics instead of chats; group-call state subscribed (see 17) |
| `.savedMessagesChats(peerId:)` | Saved Messages' sub-chats and a channel's direct messages, as a side list | "All Messages" row in the side list |

Constructor flags (`CLC:329`): `controlsHistoryPreload` (only the root tab passes `true`), `hideNetworkActivityStatus`
(previews, side list), `previewing` (context-menu previews: no tab item, buttons, downloads or story subscriptions),
`enableDebugActions` (root, non-App Store: ten fast taps on the tab crash the app on purpose, `CLC:598-602`) and
`isSideList`.

Construction sites: every one goes through the factory `SharedAccountContextImpl.makeChatListController`
(`SharedAccountContext.swift:2732`, with `isSideList`), which returns `ChatListV2Screen` when the process latched chat
list v2 (`latchChatListV2`, `ChatListV2Switch`) and this class otherwise. Callers: the Chats tab and the story camera's
archive (`TelegramRootController.swift:208`, `:776`), `NavigateToChatController.swift:120` and `:562`,
`ChatControllerOpenPeer.swift:252`, the chat side list (`ChatControllerSideList.swift:115`),
`CommunityViewScreen.swift:1082`, forum settings, the profile's settings tab, and both screens' own archive pushes and
previews. Code outside the screens finds them through protocols; see section 18.

`ChatListNode` and `ChatListItem` have other users that are not this screen (section 18.3).

---

## 2. Structure

```
ChatListControllerImpl (CLC)                     ViewController; owns two ChatListLocationContexts (primary, secondary)
 └ ChatListControllerNode (CLCN:1222)            the screen node
    ├ ChatListNavigationBar.View (NB)            ComponentFlow header: title row, stories strip, search field, panels, tabs
    ├ mainContainerNode: ChatListContainerNode   horizontal pager between folders (CLCN:57)
    │   └ ChatListContainerItemNode × ≤3 (CIN)   one page per folder: list + empty node + shimmer + top panel
    │       └ ChatListNode: ListViewImpl (CLN)   the list; rows are ChatListItem (CLI) and a few auxiliary items
    ├ inlineStackContainerNode                   a forum opened inline beside the collapsed main list (section 14.1)
    ├ SearchDisplayController + ChatListSearchContainerNode (when searching)
    └ toolbar (selection actions), story camera pan host
```

- **`ChatListLocationContext`** (`CLC:7070-8007`, private) holds per-location header state: title (network status,
  "Updating…", proxy shield, lock), buttons (edit/done, compose, proxy, story camera), forum info, the side list's avatar
  and "more" buttons, and the selection toolbar's contents. The controller turns it into the header's content in
  `updateHeaderContent()` (`CLC:2755`).
- **The controller has no Display `NavigationBar`** (`super.init(... navigationBarPresentationData: nil)`, `CLC:365`).
  The header is the ComponentFlow `ChatListNavigationBar`; `navigationBarTransitionSource` returns it (`CLC:117-124`).
  `updateNavigationMetadata` and `navigationBar?.updatePresentationData` are therefore no-ops.
- **The display node loads inside `init`** (verified): `CLC:396` reads `chatListDisplayNode.mainContainerNode` while
  building the primary location context, which loads the node lazily. All of `loadDisplayNode` (every callback, `ready`,
  the story subscriptions) runs before the tab item, buttons, badge, downloads indicator and `reloadFilters()`.
- **Callbacks reach the controller through four layers**: row (`ChatListItemNode`) → `ChatListNodeInteraction`
  (`CLN:97`) → `ChatListNode` closure → `ChatListContainerNode` closure (current page only, `CLCN:157-433`) → controller
  closure (`CLC:1151-1951`). The inline forum container gets only a subset (no search activation, archive or PSA hiding,
  "All Messages" row, notice actions; `CLCN:2554-2590`).
- **Layout lives in the node**: the controller passes zero heights (`CLC:3431-3441`); `ChatListControllerNode
  .containerLayoutUpdated` (`CLCN:2004-2196`) computes the header height from the component, keyboard insets, the glass
  toolbar for non-root lists, the inline forum frame and the iPhone Duo side column. The tab bar height arrives as a
  bottom inset from `TabBarController`.

### 2.1 Readiness

`ready` (`CLC:1953-1977`) is what a push, a tab switch and a tab re-tap wait for:

| Location | Waits for |
|---|---|
| root | the list's first contents **and** the first story-subscription emission, `take(1)` |
| archive | the header (`primaryInfoReady`) and the archived-stories emission (not the rows) |
| forum, saved messages | the header only |
| previews | stories preset to ready |

The list's own `ready`/`contentsReady` fire from the first applied transition (`CLN:3567-3570`, `3498-3707`). The first
transition is held until the first layout (`CLN:3938-3942`) and built on the main queue so the first frame is synchronous.

### 2.2 Lifecycle

- **`viewDidAppear`** (`CLC:2244-2712`), in order: side-list topic icons refetch; a once-installed low-battery
  power-saving toast (shares a static with `ChatController` so only one screen toasts a transition); adjacent folder
  pages may load from now on; the selection-gesture hook (starting a two-finger selection enters edit mode) and the
  folder-limit hook are installed. **Root only** from here: language suggestion; server suggestions in priority order
  (login email setup, passkey setup, auto-archive) once each; forced password setup after 1 s; the empty-list tooltip
  after 2 s when the contacts section header is on screen (found by walking the list's item nodes); dismissal of an
  `.archivedChat(peerId)` toast when that chat's row is inserted again; the folders tooltip over the tab icon (at most
  twice per install, and only without folders).
- **`viewWillDisappear`** commits every undo toast (`dismissAllUndoControllers`, `CLC:2714`): a pending delete is sent
  to the server the moment the user opens a chat, switches tab or pops the screen (section 11).
- **Theme and strings** (`CLC:790-816`): tab title and Lottie name refresh, list state gets new
  `ChatListPresentationData` (all rows rebuild because entries compare it by identity).

---

## 3. Data: from Postbox to rows

### 3.1 The pipeline

```
setChatListLocation(.initial / .navigation / .scroll)                  main
  → ValuePromise<ChatListNodeLocationRequest> (location + unreadOnly)   distinctUntilChanged
  → chatListViewForLocation(...)                                        Postbox view
combineLatest(queue: viewProcessingQueue,                              per-node serial queue (CLN:1407)
   archive-hidden setting, archive intro, storage info (off), Saved Messages peer (pickers),
   view update, ChatListNodeState, contacts suggestion, folder tags, premium + side-list parent)
  |> mapToQueue { entries; animation decision; MergeLists diff; ListView items }
  |> deliverOnMainQueue |> mapToQueue { enqueueTransition }            one transaction at a time
```

`CLN:2096-2882` builds it, `CLN:3553-3826` applies it. The diff and item construction run on the processing queue,
except for the first view and `.Initial` updates (main, so the first frame can be built synchronously). Each transaction's
signal completes in the ListView transaction's completion, so transitions apply strictly in order; a second pending one
is a `preconditionFailure` (`CLN:3556-3558`).

### 3.2 What each location reads (`Loc:225-509`)

- **Chat list (root or archive)**: `tailChatListView` for the initial window (50 rows; 200 in picker modes) and
  `aroundChatListView` (80 rows) for navigation and scroll requests. A folder is a `chatListFilterPredicate`
  (`Loc:112-198`: include/exclude peers with pinned peers removed from both, categories, `excludeArchived`, mention counting
  when read or muted chats are excluded). "Show Unread" wraps it in `chatListUnreadOnlyFilterPredicate` (`Loc:200-223`).
  Every update passes through `chatListNodeViewUpdateWithCommunitySummaries` (`Loc:59-110`): communities not collapsed in
  the list are dropped; collapsed ones get their summary as last message and counters.
- **Forum**: a combined view of the topic index (with mention, reaction and poll-vote summaries) and the channel's read
  state. The whole index is one window (no paging). Mute falls back to the peer's default; read counters fall back to the
  channel's. Every update is `.Generic` (never `.Initial`; `Loc:302`).
- **Saved Messages sub-chats**: the saved-messages index plus the parent's interface state (drafts). No paging.
- Holes reach the UI only as `EngineChatList.isLoading` (a top window shows chats above its highest hole).

### 3.3 Paging

`displayedItemRangeChanged` (`CLN:2884-2951`) uses the **loaded** range (ListView materialises about 500 pt beyond the
viewport). Within 5 rows of the top of a window with later items it requests `.navigation(index: newest item)`; within 5
rows of the bottom of a window with earlier items, `.navigation(index: oldest item)`. A window switch arrives as
`.UpdateVisible`: no animation and no scroll, the rows on screen stay put. Folder change and "Show Unread" reset to
`.initial`. Scroll to top on a window that is not at the top reloads a top window and scrolls to the header entry
(`CLN:3945-3966`).

### 3.4 Entries and their order (`Entries:617-1007`)

Built in this order (`chatListNodeEntriesForView`):

1. On the main tab, when the archive has stories but no archive row exists, a synthetic empty archive row so the ring can
   show.
2. **Contacts suggestion** (only when the window reaches the bottom): contacts without a chat in the window, with a
   "Contacts" section header (Hide shown only when chats exist). Root, no folder, fewer than 5 chats in the first 10, not
   dismissed; presence-sorted; throttled to one update per 5 s (`CLN:2266-2323`).
3. **Pinned index offset**: at the top of the list each archive row and each promo row reserves a pinning slot so they
   sort above the user's pinned chats.
4. **Chat rows** from the view, skipping `pendingRemovalItemIds`, clearing messages and counters for
   `pendingClearHistoryPeerIds`, with drafts, typing, selection, swipe-open flag, story state (not for the account
   itself), folder tags. A hidden General topic is held back and appended last (it shows at the top).
5. **Top-of-list extras** (only when the window has no later items): promo/PSA rows (minus a PSA the user hid), the
   archive row(s) (`hiddenByDefault`, `revealed`, `appearsPinned`, archive story state), the empty intro (when contacts exist
   and no chats), and a zero-height **header entry** that keeps ListView index 0 always present (offsets, scroll-to-top and
   the minimal scroll height work on an empty list through it).
6. If no chat, contact or archive row survived, entries become `[header]` (the empty sentinel).

**Display order is the array order, and the array is never sorted** (only the side list sorts, `CLN:2393`). The array is
consumed bottom to top (ListView index = `count - 1 - arrayIndex`). On screen, top to bottom: header entry, empty intro,
archive row, promo/PSA rows, pinned chats, unpinned chats newest first, contacts header and contact rows. The entries'
`sortIndex` disagrees with this order for contacts, the section header, categories, top peers, the empty intro and the
hidden General topic; the diff works because those kinds sit at the same positions in both lists.

Stable ids (`Entries:8-22`): header, side-list "All Messages", peer id, thread id, group id, contact, archive intro,
empty intro, section header, additional category, top peer. A chat row's `==` compares messages by `stableVersion` and
id plus associated messages' `stableVersion` (`Entries:204-226`): that is what triggers a row update.

### 3.5 When changes animate (`CLN:2690-2874`, `Trans:53-221`)

- Reason: no previous view or a previous empty/loading one → `.initial` (synchronous, no animation); only the UI state
  changed → `.interactiveChanges`; data `.Generic` → `.interactiveChanges`; `.UpdateVisible`/`.FillHole` → `.reload`.
- **Animations are off by default** and turn on only when one of these changed: edit mode; the order of pinned chats or
  pinned topics; selection; the row named by `currentRemovingItemId` appeared or disappeared (section 11.3); the archive's
  temporary reveal, its hidden-by-default flag or the setting itself; a hidden topic's presence or reveal. So incoming
  messages re-sort rows with only an alpha fade, while user actions animate insertion and removal.
- Folder change, loading, empty↔content: no animation, except a crossfade from empty to content and an animated insertion
  from content to empty; a pin/unpin inside a folder animates.
- A run of rows inserted at the top gets a `.Down` direction hint (rows below are pushed down, so a chat moving to the top
  is seen arriving). `forceAllUpdated` (every row rebuilt) when folder tags or premium change.
- ListView timings: insertion and height animations 0.4 s spring; row fade-in 0.25 s, fade-out 0.2 s
  (`CLI:6084-6095`); row content changes `.animated(0.4, .spring)`.

### 3.6 Live data beside the view

- **Typing** (`CLN:2966-3124`): `allPeerInputActivities` minus emoji interaction and group-call speaking; root and archive
  lists take global activities except for forums and monoforums, a forum list takes its threads'. Typing in a private
  chat shows only when the user is online.
- **Unread counters confirmation**: visible rows' `(peerId, threadId)` go to `viewTracker.updateVisibleMessageCounters`
  on every range change; shown/hidden follows the node entering/leaving the hierarchy; ended on deinit.
- **Stories refresh**: visible non-contact users are passed to `refreshStoryStatsForPeerIds`.
- **History preload** (root tab only, when energy settings allow background download): the top 30 non-promo chat rows
  become `ChatHistoryPreloadItem`s for `chatListPreloadItems` (`CLN:3588-3616`, `CLCN:419-432`).

---

## 4. The row (`ChatListItem` / `ChatListItemNode`)

One class renders about 22 variants; the kind is never a type but a mix of content (`.loading`, `.peer`,
`.groupReference`), index (chat list or forum), location, interaction flags (side list, inline, inline navigation,
search highlight), custom message list data, promo info and the peer's kind.

### 4.1 Variants

Private chat or bot (online dot, typing, reaction preview "X reacted 👍", a bot web app's OPEN button); secret chat (green
title, lock, no thumbnails); group (author line) and channel (no author line; a channel posting in its own group hides
the author); active voice chat (animated marker instead of the online dot); Saved Messages (bookmark icon; "My Notes" in
sub-chats; forward author on the author line); Replies, anonymous saved, deleted account, 777000 and verification codes
(spoilers over login codes); a collapsed **forum** (rounded avatar, topic chips on the author line, "Author: " inline, a
compound pill acting on the first top topic: tap opens, long press previews); **monoforum** (channel direct messages:
"DIRECT"-style label, peer chips with 18 pt avatars); a **topic row** (32 pt topic icon instead of an avatar, title on up
to two lines, lock when closed); the **archive row** (archive avatar crossfading with its hidden-by-default flag, peer
titles as text, "N stories" with no messages, muted-style badge); **promo** (proxy sponsor: "Ad" instead of the date, no
counters or swipe) and **PSA** (type label, PSA text, "Hide"); message search results; **community** rows (stacked avatar
shadow; tap opens the community) and chats inside a community (a down-arrow glass badge on the avatar opens it); custom
message lists (quick replies, business messages, the profile's personal channel); the **side list** look (text-fitting
rows, inset rounded highlight plate, radius 24); **inline mode** (the topic list beside the collapsed main list);
**inline navigation** (the main list collapsing to avatars: avatar scales, accent bar on the open peer, unread count
moves onto the avatar); the community view layout; tinted text (Profile v2's channel card).

### 4.2 Elements

Avatar column (story ring with unseen/seen/close-friends states, online dot, voice-chat marker, auto-delete timer badge,
forum square, special icons, avatar video when more than 20 % visible); title line (premium/verified/scam/fake icons,
emoji status, mute icon, secret lock, monoforum label); date (top right; computed at layout, no refresh timer); read
status (checks, clock, failed); counters right to left (unread count, mention, reaction, poll votes, pinned icon; muted
style); author line; message preview (rich text with custom emoji and spoilers, media thumbnails up to the preview
specs, drafts in red, typing replacing text, topic chips); folder tags (premium, coloured folders that include or pin the
chat); separators (hidden next to an open swipe or the side-list plate); pinned background; selection checkbox and reorder
handle in edit mode.

Heights depend on the text size (`CLI:4390-4419`); the side list fits its text (1–2 lines). Strings come from
`chatListItemStrings` (`Node/ChatListItemStrings.swift`, public and pure).

### 4.3 Layout

`asyncLayout` (`CLI:2524-6045`) captures child layout functions and returns a pure closure: strings, colours and text
layouts are computed off the main thread; the apply on main creates optional subnodes per field, keyed so they animate
in place. New rows apply without animation; updates use `.animated(0.4, .spring)`, and badges/status/typing animate only
when the chat location is unchanged. Separators and corners read neighbour descriptors (`ChatListNeighborFacets.swift`:
`isPinned`, `hasActiveRevealControls`, `sideListHighlightKey`).

### 4.4 Swipe actions

The base class `ItemListRevealOptionsItemNode` (`IEI`) owns the swipe. Its touch recognizer fails on more than 10 pt of
vertical movement, cancels the long press at 10 pt horizontal and begins at 25 pt; a spring model (body response 0.5,
damping 1) drives the content, Lottie buttons (50 pt pills, compact 60×32 on short rows), a full-swipe "armed" state with
a haptic on each change, and a fill. Options are built at `CLI:4243-4382` (helpers `CLI:894-1072`). Trailing options
are revealed by swiping left; **a full swipe commits the last trailing option or the first leading one** (`IEI:542`):

| Row | Trailing (swipe left) | Full swipe | Leading (swipe right) | Full swipe |
|---|---|---|---|---|
| chat on root, or in a folder without archived chats | [Mute/Unmute] (not Saved Messages), Delete, Archive (not 777000 or self) | Archive (Delete for Saved Messages and 777000) | [Read or Unread] (Unread not for forums, monoforums), Pin/Unpin; none of these for communities | Read/Unread (Pin when absent) |
| chat in the archive | Pin/Unpin, Delete, Unarchive | Unarchive | — | — |
| chat in a folder that includes archived chats | [Mute/Unmute], Delete | Delete | as root | Read/Unread |
| community | Mute/Unmute, Ungroup | Ungroup | Pin/Unpin | Pin/Unpin |
| archive row | Hide, or Unhide when hidden by default | Hide/Unhide | — | — |
| General topic | [Mute/Unmute], [Start] (closed and visible), [Hide/Unhide] (creator or manage topics) | Hide/Unhide, else Start, else Mute | — | — |
| other topic | [Mute/Unmute], [Delete] (delete-all rights), [Close/Start] (creator, manage topics, own topic) | Close/Start, else Delete, else Mute | — | — |
| PSA | Hide | Hide | — | — |
| Saved Messages sub-chat | Pin/Unpin, Delete | Delete | — | — |
| monoforum sub-chat | Delete | Delete | Read/Unread | Read/Unread |
| quick replies | Edit, Delete (title pills, no icons) | Delete | — | — |
| proxy promo, search, inline navigation, editing, loading, "All Messages" | none | | none | |

After the action (`CLI:6189-6325`): Pin, Delete, Ungroup, Close/Start close the row; Mute/Unmute and Read/Unread stay
open while the button morphs (`revealOptionAnimationKey` pairs pin↔unpin, mute↔unmute and so on); Archive, Unarchive and
Hide PSA play the fill and remove the row without its fade (`skipFadeout`); Hide (archive row, General) fills then resets
in place; Unhide keeps showing its button while closing (`closeRevealOptionsHoldingOptions`).

Which row is open is screen state (`ChatListNodeState.peerIdWithRevealedOptions`): opening one closes the other; the
list closes it on drag start (`CLN:3299-3305`) and when a touch lands on another row (ListView's
`preventsTouchesToOtherItems`, `LV:5044-5056`; the touch is swallowed); mute, mark-unread and archive clear it on
completion. A row with leading options, or an open row, restricts the folder pager (section 8). The swipe resets on a
size or inset change and on reuse.

### 4.5 Tap, highlight, long press, reorder

- **Tap** (`ChatListItem.selected`, `CLI:670-706`): open the chat, the archive, a community, a thread (search results in
  forums, the bot-forum chip) or the source chat of a community's last message. In edit mode a tap toggles selection.
- **Highlight**: ListView highlights after 0.08 s of an unmoved touch, cancels on 4 pt of movement; the highlight is held
  while the opened chat pushes and cleared after (`clearHighlightAnimated`).
- **Long press** (ListView's 0.3 s): the row's `ContextControllerSourceNode` gesture raises `activateChatPreview` with the
  row's `contextContainer` as the preview source (section 12). In inline navigation only the avatar scales; the open peer's
  row does nothing. Refused in edit mode, on loading rows and on the side list's "All Messages" row.
- **Avatar tap** opens stories when the ring is shown (or the community for a community member chat).
- **Reorder** (pinned chats and pinned topics, edit mode): see section 10.3.
- **Pointer right-click** builds the menu at the location (`.location` variant).

### 4.6 Accessibility

Each row is one element (trait `.button`, plus `.selected` when selected). Label: the title, credibility (Verified,
Premium, Scam, Fake), unread count, unread mentions and reactions, "pinned", "muted". Value: typing, or "Draft" and its
text, or the last message ("Message"/"Outgoing message", "from X", "read", the text, the date or Ad/PSA label); "No
messages" when empty. Custom actions: the swipe options (leading then trailing), "Open" for a bot web app, and "More"
(opens the menu with no gesture). Pinned-chat reorder has no accessibility actions. See section 16.

---

## 5. Interactions: `ChatListNodeInteraction`

Every row callback and what finally handles it (`CLN:97-267`, wired `CLN:1597-2094`, controller `CLC:1151-1951`):

| Callback | From | Handled by |
|---|---|---|
| `peerSelected`, `messageSelected` | row tap | controller opens the chat (`CLC:1233-1395`, below) |
| `groupSelected` | archive row | controller pushes the archive (with its intro screen the first time) |
| `togglePeerSelected`, `togglePeersSelection`, `toggleThreadsSelection` | edit-mode tap, two-finger pan | list state (limit 100, `reachedSelectionLimit`) |
| `setPeerIdWithRevealedOptions` | swipe open/close | list state |
| `setItemPinned` | swipe, menu | list: `toggleItemPinned` (folder or group) or the Saved Messages topic pin; premium limit screens |
| `setPeerMuted`, `setPeerThreadMuted`, `togglePeerMarkedUnread` | swipe | list: engine calls, with the removing-item hint |
| `deletePeer`, `deletePeerThread`, `setPeerThreadStopped/Pinned/Hidden`, `updatePeerGrouping`, `toggleArchivedFolderHiddenByDefault`, `hidePsa` | swipe, menu | controller (section 11) |
| `activateChatPreview` | long press, VoiceOver "More", right-click | controller (section 12) |
| `openStories` | avatar ring, archive ring | controller |
| `openForumThread` | topic pill | list resolves the peer, then `peerSelected` |
| `openCommunity`, `ungroupCommunity`, `openWebApp` | community rows, bot OPEN | controller |
| `openSideListAllThreads` | side list "All Messages" | controller |
| `openStorageManagement`, `openPasswordSetup`, `openPremiumIntro`, `openPremiumGift`, `openPremiumManagement`, `openActiveSessions`, `performActiveSessionAction`, `performBotConnectionReviewAction`, `openBirthdaySetup`, `openStarsTopup`, `openPhotoSetup`, `openAccountFreezeInfo`, `openUrl` | **the header notice panel**, through the current list's interaction (`CLCN:1519-1578`), not rows | list pushes screens or forwards to the controller |

**Opening a chat** (`CLC:1233-1395`): one async hop to read the peer's cached data; a forum shown as topics opens inline
beside the root list (or as a pushed topic list elsewhere), a second tap on the open one closes it; otherwise
`navigateToChatController` with `.removeOnMasterDetails` on root and the parent group; PSA/proxy rows carry their promo
info. A host's `interceptPeerSelection` (the side list) takes the tap instead. The row stays highlighted until the push
completes.

---

## 6. The header

The header is ComponentFlow at its upper levels: `ChatListNavigationBar` (`NB`) → `ChatListHeaderComponent` (`HC`) →
`NavigationBarComponent` (the title row with glass capsule buttons) with the stories strip `StoryPeerListComponent` (`SPL`)
under its buttons; folder tabs are `HorizontalTabsComponent` inside `HeaderPanelContainerComponent`. The leaves are older:
the search field (`NavigationBarSearchContentNode`), the notice panel (a `ListViewItemNode` driven standalone), the gift
auction accessory panel and the side list's avatar button.

### 6.1 Title and buttons

- **Root and archive**: the title is drawn by the stories strip (`SPL:1541-1623`), never by `ChatListTitleComponent`: the
  node always passes a story subscriptions value, empty when there are no stories (`CLCN:1803-1815`). It shows
  "Chats"/"Archived Chats", or "Connecting…", "Waiting for network…", "Updating…" with a spinner, the proxy shield, the
  passcode lock and the emoji status. Network status changes are announced to VoiceOver (`CLC:7757-7785`).
- **Buttons**: root has Edit on the left and Compose (accent) on the right, plus the story camera and proxy buttons by
  state; archive has Edit on the right. Edit turns into a bold Done. Folder reordering shows Done. Forum and Saved
  Messages lists get a chat-style title (`ChatTitleComponent`) and their own buttons from `updateForum` (`CLC:7787-7910`);
  the side list adds an avatar button (opens the profile) and a "more" menu.
- **Back**: drawn by `ChatListHeaderComponent` from the previous navigation item.

### 6.2 Stories strip

Fed from `storySubscriptions` (root) or the archive's (archive), with own-story upload progress; the order is frozen
while the strip is on screen so avatars do not jump (`CLC:766-788`, `allowAutomaticOrder`). Collapsed, the avatars sit
in the title row; pulling down expands them into a 96 pt row (section 7). A tap opens the story viewer (which transitions
from and back to the strip's avatar, and re-expands the strip on close), or the camera for the user's own item without
stories. Long press (`CLC:3090-3396`) opens a menu: own item — Add Story, Saved Stories, Archived Stories; channel or
group — Add Story (with the permission), Open Channel/Group, Archive/Unarchive stories; user — Open Chat, Open Profile,
Notify On/Off, View Anonymously (stealth mode), Archive/Unarchive stories (with undo toasts). A one-time tooltip names
the first three story posters (`CLC:2169-2230`). `scrollToStories` expands the strip programmatically (title tap,
notifications, closing the viewer).

### 6.3 Folder tabs

`HorizontalTabsComponent` with a lens that follows the pager's progress (section 8); the selected tab changes through
state with a 0.45 s layout. Tap switches with a 0.35 s spring; tapping the selected tab scrolls to top. Badges come from
`chatListFilterItems` (`TabBarChatListFilterController.swift:11-225`). Long press opens the folder menu
(`tabContextGesture`, `CLC:818-1136`, presented in the global overlay below the tab): for a folder — Edit Folder, Add
Chats (with the per-folder premium limits), Read All (when unread), Mute All/Unmute All (folders of at most 200 chats,
with a toast), Show Unread, Share (folders made only of chosen chats), Remove Folder; for All Chats — Edit Folders, Show
Unread and the folders tip; with more than one folder, Reorder Tabs. A folder beyond the free limit opens the premium
limit screen instead. Edit mode shows the tabs with delete badges and lets them be dragged; Done commits the order. The premium folder limit appears on swipe and on tapping a locked tab. Show Unread mode
adds a panel under the tabs (only when tabs exist).

### 6.4 Panels and notices

`HeaderPanelContainerComponent` stacks: the **notice** (root only, at most one, in priority order: review login → bot
connection review → password → account freeze → low Stars balance → set photo → premium grace → Xmas gift → premium
discount → today's birthdays → set birthday → server link; each with its tap, close and buttons), the **media playback**
panel, the **live location** panel and the **Show Unread** panel. Above the list, per page: the shared folder's "N new
chats available" panel and, in forums, "Report spam and leave"; both stay pinned to the collapsing header. The gift
auction accessory panel comes from `TelegramBaseController`.

---

## 7. Scrolling and the header

The header follows the list through one call, `ChatListNavigationBar.View.applyScroll(offset:allowAvatarsExpansion:)`
(`NB:454`), made from every list offset change and every layout (`CLCN:1912-1977`).

- **The offset** is ListView's `visibleContentOffset()`: the distance of the first row's top from the top inset, negative
  when pulled down; `.unknown` when the first row is not materialised (treated as fully scrolled), `.none` with no rows.
  The header entry (3.4) keeps the first row always present. The list starts at offset 54: the search field starts folded
  (the side list starts with it shown) (`CLCN:2012`, `257-270`).
- **Search field fold**: offsets 0…54 fold the field into the title row (`ChatListNavigationBar.searchScrollHeight`).
- **Short lists still scroll**: the root list keeps a minimal scroll height of `visibleSize + 150` (54 + 96;
  `keepMinimalScrollHeightWithTopInset`, `CIN:86-88`) so the field and the stories can fold away on a short list.
- **Stories expansion**: with `allowAvatarsExpansion` (the drag started at the top, or a programmatic expand), negative
  offsets open the strip: fraction `clamp(-offset / 96, 0…4)`. It **unlocks** at −65 and relocks at −61 (hysteresis), with a
  tap haptic on unlock and a very light impact on relock, only for finger-driven changes with stories present. Once a drag
  from the top passes −1, ListView's `tempTopInset` becomes 96 (`CLCN:272-281`, `300-333`): the 96 pt becomes scrollable
  content, so the pull tracks the finger down to −96 and rubber-bands only beyond (derived, not measured); scrolling past
  +4 removes it.
- **Release**: a slow fling (|v| ≤ 0.8) that would end inside 0…54 or inside the strip's range is stopped
  (`shouldStopScrolling`, `CLCN:2428-2452`), and the end of scrolling snaps (`CLCN:2474-2504`): the field to 0 or 54 at
  the midpoint 27; the strip to fully open (−96) when unlocked, else closed.
- **Overscroll actions while dragging** (`CLCN:2353-2472`), once per drag: past the strip's second stage (1.19) the focused
  story opens with a haptic, unless hidden rows can be revealed; hidden rows (archive, General topic) are revealed at the
  strip's first stage (0.5), or at −40 without stories or in the inline list (section 9).
- **Pinned tint**: the header's edge effect takes the pinned colour while pinned rows are under it
  (`pinnedScrollFraction` = bottom of the last visible pinned row / top inset; `CLN:3343-3382`); pulling down above pinned
  rows shows the pinned background (`keepTopItemOverscrollBackground`, `CLN:3618-3658`).
- **Scroll to top**: the status bar tap snaps the header open (0.3 s `.slide`) and scrolls the list (or the search results,
  or the inline list). A re-tap of the Chats tab (`CLC:474-521`, after `ready`): search active → close search; at the top
  (within 55 pt) → close the inline forum, else go to the first folder; otherwise reset the strip and scroll to top.
- **Timing**: finger scroll immediate; strip unlock 0.35 s / lock 0.25 s with a bounce on unlock; programmatic expand 0.3 s
  `.custom(0.33, 0.52, 0.25, 0.99)`; header content changes 0.45 s spring; story subscriptions 0.4 s spring.

---

## 8. The folder pager

`ChatListContainerNode` (`CLCN:57-1220`) pages between folders on the root list.

- **Pages**: at most three exist (current and its neighbours, `CLCN:1170-1183`); neighbours load only after the screen
  has appeared. Only the current page has callbacks set, so a neighbour visible mid-swipe is inert. During a swipe every
  other page is scrolled to match the header's fold (`adjustScrollOffsetForNavigation`, `scrollToNavigationBarOffset`), so
  switching never moves the header. Selection and edit state are mirrored to all pages.
- **Recognizer**: an `InteractiveTransitionGestureRecognizer` (`CLCN:559-615`), never simultaneous, and every other pan
  (the list's scroll, a row's reveal) waits for it to fail. Allowed directions at touch-down: none unless there is more
  than one folder or story posting is available (and no call); root only; none when the list is pulled past the strip;
  while the list is moving only towards the next folder; one folder → only from the left edge (the camera); disabled in
  edit mode. It fails at once on movement towards a disallowed side or when vertical movement dominates (2 pt).
  **Where the list is a tab and the tab bar takes swipes** (`TabBarController.takesSwipesBetweenTabs`: compact width,
  the horizontal bar), the swipe away from the other folders at the first and the last folder is the tab bar's swipe
  between tabs, and so is every swipe without folders (`ChatListControllerNode.tabBarSwipeAllowedDirections`); the
  pager then has none with one folder and no rightward direction at the first folder, so it never opens the camera
  there. Elsewhere (regular width, iPhone Duo's vertical bar, a list that is no tab) the rules above stand, and so
  they do everywhere while the server's killswitch `ios_killswitch_disable_tab_swipe` is set (any value): the tab bar
  then takes no swipe and loads no tab ahead of one (`TabBarControllerImpl.swipesBetweenTabsDisabled`, read at every
  swipe).
- **Who wins a horizontal swipe** (derived from code):

| Folders | Start | Row | Winner |
|---|---|---|---|
| more than one | middle of the screen | closed | pager |
| more than one | left or right edge zone (width/6, 22–80 pt) | closed | the row's swipe |
| any | anywhere | already open | the row |
| first folder, posting available | middle, rightward | closed | pager → story camera; in a tab that takes swipes, the tab bar → the previous tab |
| one | left edge, rightward | — | story camera; in a tab that takes swipes, the row's swipe |
| one | middle | — | the row; in a tab that takes swipes, the tab bar |
| last folder | middle, leftward | closed | pager (rubber band); in a tab that takes swipes, the tab bar → the next tab |

  On pushed lists (archive, forums) the navigation back swipe applies instead: from anywhere over rows without leading
  options, only from the 16 pt edge over rows with them, never over an open row.
- **Drag**: the page follows the finger; past the first or last folder it rubber-bands
  (`start + (1 - 1/(o·0.4/600 + 1))·600`). Past the non-premium folder limit the swipe cancels and the premium limit screen
  opens. Release: any velocity above 10 pt/s in the direction of travel decides, else half the width; settle 0.45 s spring;
  a swipe can interrupt a settle mid-flight. A folder switch dismisses all undo toasts.
- **Story camera**: a rightward swipe on the first folder opens the camera interactively
  (`storyCameraPanGestureChanged/Ended`, `CLC:6655-6703`), flying the result into the strip; with an active live stream a
  30 pt swipe offers to continue the stream instead.

---

## 9. Hidden archive and hidden General topic

With "archive hidden by default", the archive row is an entry laid out with **zero height** (alpha 0, blur 8, below other
rows, content bottom-aligned while it grows; `CLI:4415-4473`). The hidden General topic in a forum works the same way.
Revealing animates the height (0.4 s spring) with alpha and blur; `dynamicVisualInsets` returning zero
(`CLN:3384-3391`) makes the row grow downward and push the chats down rather than grow under the header.

Reveal: the overscroll rule of section 7, once per drag, with a medium haptic (`revealScrollHiddenItem`,
`CLN:3458-3485`). Re-hide: when no hidden-capable row is in the visible window any more (`CLN:2939-2945`), when the user
hides the archive, and after hiding/unhiding General. The archive row's swipe toggles hidden-by-default (toast "Archive
hidden/revealed", 3 s), and the archive avatar plays an animation after archiving (`playArchiveAnimation`).

---

## 10. Edit mode, selection, reorder

### 10.1 Edit mode

Entered by Edit, "Select" menu items, or a two-finger selection gesture; left by Done, completion of a toolbar action,
opening or closing an inline forum, or removing the current folder. Edit shows checkboxes and reorder handles, disables
the pager, hides the story/compose/proxy buttons on root, dims the details pane on iPad (0.5 s spring), and lays out with
0.2 s easeInOut. The title stays as it was (the "N selected" title is computed and discarded; section 19).

### 10.2 Selection and the toolbar

Taps toggle up to 100 chats (topics in a forum). The **two-finger pan** (`CLN:4214-4521`): exactly two touches within
200 pt, 5 pt vertical to begin; the first row decides select or deselect; rows crossed are toggled, moving back un-toggles
them, returning to the start reverts all; within 50 pt of the edges after 0.45 s the list auto-scrolls
`15 · min(1, 0.15 + d²)` pt per frame. The toolbar (`CLC:7400-7490`, actions `CLC:4876-5303`; on root it replaces the
tab bar, elsewhere the node draws a glass toolbar; appears with 0.4 s spring): root — Read All (no selection) or Read,
Archive (hidden in folders that include archived chats; disabled for 777000 and Saved Messages), Delete; forum — Read,
Delete; archive — Read, Unarchive, Delete; a forum the user has not joined — Join / Apply to Join. Deletes and archives go
through the undo flow and apply to every loaded page.

### 10.3 Pinned reorder

In edit mode pinned chats (and pinned topics where the user may pin) show a handle; the drag is ListView's
(`ListViewReorderingGestureRecognizer`, `LV:620-890`): begins on the handle without a long press, haptic on begin and on
each accepted move, a floating shadowed copy follows the finger, targets checked every 25 ms ignoring moves under 4 pt, at
most one request per 0.2 s, edge auto-scroll 6 pt/frame (×1.5 after 2 s). The list never moves rows itself:
`reorderItem` (`CLN:3126-3286`) writes the new pinned order (`reorderPinnedItemIds`, or the forum's pinned topics) and the
new order comes back through the data (animated, 3.5). A promo row as target means "first". Saved Messages sub-chats do
not reorder.

### 10.4 Folder reorder

From a tab's menu ("Reorder"), or edit mode: the tabs take their editing look, the list dims, the tab bar is disabled; a
tap anywhere or Done ends it and writes the order.

---

## 11. Delete, archive, clear: confirmation, undo, commit

### 11.1 Pending removal

Every deferred removal (chat, topic, sub-chat, bulk) follows one state machine (`CLC:6187-6289`, `6053-6124`,
`6133-6190`, toolbar `5152-5592`):

1. **Confirm** (alert or action sheet: delete for me / for everyone, leave, clear history, delete as creator; bots get
   "stop and block"; `deletePeerChat` `CLC:5365-5697`, `maybeAskForPeerChatRemoval` `:6228`).
2. The id goes into `pendingRemovalItemIds` (the row disappears, animated) or `pendingClearHistoryPeerIds` (the row stays
   with no messages and no counters).
3. An undo toast (5 s) appears; any toast already on screen is committed first so two never coexist.
4. **Commit** (timeout, leaving the screen, a folder switch, the next toast): the engine call runs; the id leaves the
   pending set when it completes. **Undo**: the id leaves the set and the row comes back, animated; nothing reached the
   server.

Single-row flows hide the row only in the current page's list (`updateState(onlyCurrent: true)` copies only edit state and
selection to the other pages); bulk toolbar flows hide it on every page. Archiving shows "Chat archived" with undo (the
toast is dismissed if the chat's row is inserted again).

### 11.2 Other row actions

Archive/unarchive (`archiveChats` `CLC:6113`, `updatePeersGroupIdInteractively`), hide PSA, mute/unmute (with the mute
submenu presets in menus), mark read/unread, pin/unpin with the premium limits (`.pins`, `.chatsPerFolder`,
`.pinnedSavedPeers`), topic close/reopen/hide, sub-chat delete, community ungroup.

### 11.3 The removing-item animation hint

Because data-driven changes do not animate (3.5), every user action brackets its data change with
`setCurrentRemovingItemId(id)` … `setCurrentRemovingItemId(nil)` (`CLN:1499-1517`; 36 call sites). The id is stored at
once; clearing is delayed 0.5 s (generation-checked) because the action's completion and the view update arrive in
either order. While set, that row's appearance or disappearance animates (for example a muted chat leaving an
"unmuted" folder).

---

## 12. Context menus and previews

`activateChatPreview` (`CLC:1725-1858`) builds a `ContextController` per row kind and trigger (long press with a peek,
pointer right-click at a location, VoiceOver "More" without a gesture):

- **Chat**: a `ChatController` preview (or the profile for Saved Messages shown as topics, the community view for a
  community, a forum preview as a nested `ChatListControllerImpl(previewing: true)` or as a thread), extracted from the
  row's `contextContainer`. Opening from the preview hands it over (`dismissPreviewing`).
- **Chat menu** (`chatContextMenuItems`, `CCM:84-612`), in order: Add to Contacts (non-contact users); Remove from
  Folder (inside a folder) or Add to Folder (a submenu of eligible folders with a Back item, premium limits per folder);
  Mark as Read, or Mark as Unread (not for forums or joined channels; neither for communities); Pin/Unpin (premium limit
  screens by location); Mute/Unmute (not Saved Messages); Delete, or Ungroup for a community. Items that need a chat-list
  group are absent for chats not in the list.
- **Archive row menu** (`archiveContextMenuItems`, `CCM:20-50`): Mark All as Read (when unread), Hide/Unhide Archive.
- **Topic menu** (`chatForumTopicMenuItems`, `CCM:614-991`): Pin/Unpin (manage topics), Mark as Read (when unread),
  Mute (a submenu: 1 h / 8 h / 1 d / 7 d, custom, sound on/off, customize, forever, each with a toast) or Unmute,
  Close/Reopen, Delete, Select. The topic pill on a forum's chat row shows the same without Pin and Select.
- **Others**: sub-chat menu (`chatListSubChatMenuItems`, `CCM:1040-1085`), the folder tab menu (6.3), the Chats tab
  icon menu (`CLC:6321-6451`: Edit Folders or Add Folder, All Chats, then each folder with its unread badge; locked
  folders open the premium limit screen), and the ads info menu (search).
- Promo rows have empty menus; an empty sub-chat menu cancels the gesture; loading rows refuse it.

`chatContextMenuItems` takes a `ChatListControllerImpl?` and calls its `deletePeerChat`, `archiveChats` and
`ungroupCommunity`.

---

## 13. Search

`ChatListSearchContainerNode` (`SCN`) is a separate component with three other hosts (peer selection, the profile's
Saved Messages, the community view). The chat list hosts it through a `SearchDisplayController`:

- **Activation** (`CLC.activateSearch`, `CLC:4616-4704`, entry points: the header field, the tab bar search, hardware
  Tab, the downloads accessory, Music from the player, side-list topic tags): debounced 0.6 s, waits for the list's
  `contentsReady` and a root `tailChatListView`; hides the tab bar and the navigation bar (0.4 s spring), takes the header
  placeholder's content view into the search bar (a view handoff, not a snapshot), moves the field to the status bar,
  fades the title row out (0.14 s) and the panels, fades the background in (0.2 s), relayouts with a 0.5 s spring, hides
  the lists from VoiceOver.
- **Deactivation** reverses it, in this order: clear the header's active search, relayout the header, show the
  navigation bar, then run the search controller's deactivate (the morph reads the placeholder's frame from that relayout).
- **Callbacks into the screen**: open peer/message (through `interceptsSelection`), context menus (through
  `chatContextMenuItems`), forum and community previews, ad info, dismiss.
- **Inside**: tabs Chats (Topics in a forum), Public Posts (hashtag queries), Channels, Apps, Posts (not in forums),
  Media, Downloads (when there are downloads), Links, Files, Music, Voice; recent searches and top peers, recommended channels and apps, global and hashtag posts (paid global search), message
  search with date and peer suggestions, message selection (delete, forward, share), the downloads manager, the music
  player panel. Every pane is a `ListViewImpl` except the media grid; message results and loading rows are
  `ChatListItem` rows driven by a `ChatListNodeInteraction` in search mode.

---

## 14. Other modes

### 14.1 Inline forum

Tapping a forum on root (when it shows as topics) opens its topic list inline (`setInlineChatList`, `CLCN` 5.6):
the main list collapses to a 72 pt avatar strip (inline navigation, 4.1) while the topic list slides in (0.5 s spring;
out 0.4 s); the header crossfades to the forum's title and blends the two lists' offsets; the edge colour blends; a
rightward swipe over the topic list closes it; a tab re-tap or a tab switch closes it; "Report spam" closes it. The inline
list's top inset is swapped without moving content.

### 14.2 Side list

`isSideList` (a chat's side column on iPad and Duo; `ChatControllerSideList.swift:115`): forum or saved-messages
locations, the "All Messages" row, highlight plates following the open chat, topic icon tags in the search accessory,
`interceptPeerSelection` from the host, no global search filters.

### 14.3 Open-chat highlight and keyboard

`updateSelectedChatLocation(_, progress, transition)` (`CLN:4140-4156`) marks the open chat on every page (iPad split).
Key shortcuts (`CLC:4784-4874`): ⌥↑/⌥↓ previous/next chat and ⌥⇧↑/⌥⇧↓ previous/next unread
(`getRelativeUnreadChatListIndex`; the list scrolls the target to the centre, flashes it and opens it); ⌘N compose; ⌘L
lock; Tab and Esc toggle search; ⌘0 and ⌘⌥0 Saved Messages; ⌘1–⌘9 folders; ⌘⌥1–⌘⌥9 the n-th chat.

---

## 15. Empty and loading states, suggestions

- **Loading**: `ChatListShimmerNode` (skeleton built by laying out sample `ChatListItem`s) under the list; it fades out
  over 0.3 s as the list fades in (`CIN:102-214`).
- **Empty** (`ChatListEmptyNode`, added inside the list, fading in): subjects folder (with or without "Edit"), forum
  (create topic), archive, chats (new message); Show Unread with nothing unread ends the mode instead; an emptied archive
  pops itself.
- **Empty intro** with the contacts suggestion on a new account (3.4); "Contacts" header Hide persists.
- The empty list tooltip and the server suggestions of 2.2.

---

## 16. Accessibility

Rows: one element with label, value and custom actions (4.6). The list: VoiceOver's three-finger scroll pages by the
visible height and announces "VoiceOver_ScrollStatus" (`LV:5547-5612`, `CIN:331-333`); non-current pages are hidden from
VoiceOver (`CLCN:189-192`); turning VoiceOver on scrolls to top; network status changes are announced.

---

## 17. Pieces reused from elsewhere

Used as they are, not described in detail here: `HorizontalTabsComponent`, `HeaderPanelContainerComponent`,
`MediaPlaybackHeaderPanelComponent`, `LiveLocationHeaderPanelComponent`, the gift auction accessory panel,
`NavigationBarComponent` internals, `EdgeEffectView`, `StoryComposeLayer`, `UndoOverlayController`, `ContextController`,
the folder settings screens (`chatListFilterPresetListController`, `chatListFilterPresetController`), `PremiumLimitScreen`.
Forum lists subscribe to their group call through `GlobalControlPanelsContext(groupCalls:)` (`CLC:343-362`), but the
screen renders only the notice, media and live-location panels from that state (verified by grep).

---

## 18. How the screen connects to the app

### 18.1 Public surface

- **The `ChatListController` protocol** (`submodules/AccountContext/Sources/ChatListController.swift:12-38`) and its
  outside users: `location` (forum settings, `NavigateToChatController`), `lockViewFrame` (the passcode lock icon's start
  frame, `AppDelegate.swift:1143`), `interceptPeerSelection` (the side list), `isSearchActive` (the voice chat overlay),
  `activateSearch(filter:query:)` (global search, the Search home-screen shortcut), `activateCompose()` (the Compose
  shortcut, `tg://compose`), `maybeAskForPeerChatRemoval` (profile "Delete chat", through the cast below),
  `navigateToFolder` (adding a folder from a link), `openStoriesFromNotification`, `resetForumStackIfOpen` (forum
  settings), `activateEdit()` (`tg://chats/edit`, the side list's Select), `openEmojiStatusSetup()`
  (`tg://chats/emoji-status`). `deactivateSearch`, `openStories(peerId:)` and `playSignUpCompletedAnimation` have no
  outside callers.
- **Public members of the class used from outside**: `effectiveLocation` (a forum open inline counts as already open),
  `isSideList`, `subChatRemovalConfirmed/Undone`, `listContentsReady`, `sideListMoreAction` (the side list host),
  `hasPendingStories`, `storyCameraTransitionOut()`, `scrollToStories(peerId:)` (the story camera flow in
  `TelegramRootController`), `setInlineChatList` (the back-button stack menu), `activateSearch(query:)` (open a forum with
  message search), `static openMoreMenu` (the forum-as-messages "more" menu in `ChatController`), `static
  sharedPreviousPowerSavingEnabled` (shared with `ChatController`), `updateNavigationCustomData` (iPad: the chat open in
  the detail pane), `resolveChatListNavigationTarget` (`CLC:8027-8048`; delete chat from a chat or a profile).
- **Display hooks the hosts call**: tab bar (`tabBarItemContextAction`, `tabBarDisabledAction`,
  `tabBarActivateSearch/DeactivateSearch` (also `tg://chats/search`), `scrollToTop`/`scrollToTopWithTabBar`, the tab item
  and badge, copied across an account switch), toolbar (`setToolbar`, `toolbarActionSelected`), navigation
  (`navigationBarTransitionSource`, `navigationExpansionSource`, `placesNavigationButtonInSideColumn`,
  `navigationStackConfigurationUpdated`), `keyShortcuts`, and the side list host's direct use of the view lifecycle.

### 18.2 Finding the screen

No code outside ChatListUI casts to `ChatListControllerImpl`. What it reached the concrete type for is on protocols that
both `ChatListControllerImpl` and `ChatListV2Screen` conform to:

| Protocol | What depends on it |
|---|---|
| `ChatListController` (`previewing`, `effectiveLocation`, `inlineChatListLocation`, `setInlineChatList`, `activateSearch(query:)`) | `NavigateToChatController.swift:86-109` popping to a forum already on the stack or open inline; "All Chats" in the back-button menu collapsing the inline forum (`PeerInfoChatMenus.swift:43`); "View as topics" finding the open list (`openMoreMenu`) |
| `ChatListController` (`hasPendingStories`, `storyCameraTransitionOut()`, `scrollToStories(peerId:)`) | the story upload loop and the camera closing into the stories row (`TelegramRootController.swift:771-814`) |
| `ChatListController` (`isSideList`, `listContentsReady`, `sideListMoreAction`, `subChatRemovalConfirmed/Undone`) | the chat side list (`ChatControllerSideList.swift:115-195`) |
| `ChatListMenuHost` (`ChatListMenuHost.swift`) | Delete, Archive, Ungroup and topic Select from the context menus (`chatContextMenuItems(... chatListController: ChatListMenuHost?)`, `archiveContextMenuItems`, `chatListSubChatMenuItems`) |

`resolveChatListNavigationTarget` (`CLC:8032`) finds either screen through `ChatListController`: "Delete chat" from a
profile and from a chat.

Type checks against the protocol (`is ChatListController`) work for any conformer (`TelegramRootController.swift:300`,
`SharedAccountContext.swift:2047-2062`, `ForumSettingsScreen.swift`, `ChatFolderLinkPreviewScreen.swift`,
`OpenResolvedUrl.swift:966`, `VoiceChatOverlayController.swift:430`).

### 18.3 Other users of the list and the row

`ChatListNode` also runs the share/forward picker (`PeerSelectionControllerNode.swift:250`, with the same pager), the
folder and privacy pickers (`ContactMultiselectionControllerNode.swift:194`) and the profile's Saved Messages pane
(`PeerInfoChatListPaneNode.swift:166`), in `.peers`/`.peerType` modes with `ContactsPeerItem` rows, additional
categories and top peers. `ChatListItem` is also built by search, the shimmers, the community view, the profile's personal
channel (Profile v1 and v2), quick replies, business messages, in-chat search results and the theme and text-size
previews. `ChatListShimmerNode` is used by the profile pane.

---

## 19. What is tied to ListView

**List-agnostic** (pure data or reusable components): `chatListViewForLocation` and the folder predicates,
`ChatListNodeEntry`/`chatListNodeEntriesForView`, the input signals and typing, the mode filter, the animation-decision
rules, empty-state classification, preload selection, `reorderItem`'s server logic, `ChatListNodeInteraction` and its
handlers, `ChatListNodeState`, `chatListItemStrings`, `ChatListItemContent`, the swipe option builders, the header
components, search, the toolbar, the undo flows, the menus (apart from their preview sources).

**ListView-bound**: the transition format (mirrored indices, ListView options and direction hints), `ListViewItem` rows
and their node lifecycle (`asyncLayout`, `selected(listView:)`, `headers()`, `animateInsertion/Removed`,
`isReorderable`), the opaque transaction state, `displayedItemRangeChanged`, `visibleContentOffset` and its
known/unknown/none states, `tempTopInset`, `keepMinimalScrollHeightWithTopInset`, `keepTopItemOverscrollBackground`,
`dynamicVisualInsets`, `scrollToOffsetFromTop`, `shouldStopScrolling`, `didEndScrolling`, `isTracking`/`isDragging`/
`isDeceleratingAfterTracking`, `forEachItemNode` users (pinned fraction, hidden-row detection, highlight, archive
animation, tooltip probe), the reorder gesture, `preventsTouchesToOtherItems`, tap highlight timing, the selection pan's
point-to-row lookup and `scrollWithDirection`, the scroll indicator, VoiceOver page scrolling, the 500 pt preload margin
that defines paging's loaded range, and callers that receive a `ChatListItem`, its `contextContainer` node or the
`ChatListItemNode`'s `avatarNode` (previews, story transitions).

---

## 20. Bugs, quirks and dead code

Recorded as the code behaves. Whether a replacement keeps each one is a decision, not a default.

**Bugs**
1. `ChatListNodeState ==` returns `false` when `foundPeers` are **equal** (`CLN:380`, *verified*): every `updateState`
   republishes and re-runs the entries and diff pipeline.
2. `selectChat(.index(i))` (⌘⌥1–⌘⌥9) reads `items[9 - i - 1]` guarded only by `items.count > i`: out of bounds with fewer
   than 9 chats (`CLN:4126-4127`).
3. `reloadFilters`' fallback `(0 ..< index - 1)` skips the previous tab and traps for `index == 0` (`CLC:3967`, inferred).
4. Forum topic rows never report their swipe as open, and the archive row is always built with
   `hasActiveRevealControls: false`: any update closes their open swipe, including the one their own Mute causes, and can
   cancel a drag (`CLI:5937`, `6155`, `6166`; `CLN:818`, `1143`).
5. The removing-item hint is left set after bulk topic delete and `commitDeletePeerThread`'s insert; bulk undo sets it
   twice instead of clearing; bulk chat delete never sets it (`CLC:4974`, `5362`, `5432`).
6. A pending folder page is never cancelled: when it loads it becomes current, overriding a later choice
   (`CLCN:983-1024`).
7. With an active live stream, a leftward swipe on the first folder does not follow the finger but still switches on
   release (`CLCN:680-688`).
8. The visible-row windows for re-hide, story refresh and counters are `max(0, first - 1) ..< last`: one row above
   included, the last visible row excluded (`CLN:2908`).
9. `maybeAskForPeerChatRemoval`: the alert's Cancel never calls `completion(false)` (`CLC:6000`).

**Quirks**
- Edit mode's "N selected" and reordering titles are computed and never stored (`CLC:7526-7571`; only the final `else`
  assigns `chatListTitle`, `CLC:7708`; *verified*). The title stays "Chats".
- Single-row pending removal hides the row only on the current folder page (11.1).
- The date has no refresh timer ("Yesterday" goes stale); the date reads `messages.first`, the preview `messages.last`.
- The archive row's story ring is set only on the current page's list (`CLC:2143-2149`).
- Search stays enabled in edit mode; the Show Unread panel shows only when folder tabs exist.
- The General topic is never offered "Close" (`CLI:986-988`, empty `if`).
- Search: Channels and Apps tab rows bypass `interceptsSelection`; `search(filter:query:)` sends Apps, Posts and Public
  Posts to Chats; the field's activity spinner never shows.
- Forum and Saved Messages titles show no typing or network status.

**Dead code** (no effect today)
- `HoleEntry` has no producer (*verified*); `ArchiveIntro` is never appended, but its signal still marks the archive intro
  dismissed on the first archive open; the storage notice (`!"".isEmpty`, `CLN:2178`); the passcode tooltip
  (`!"".isEmpty`, `CLC:2360`); `pollFilterUpdates` and the interaction's `openChatFolderUpdates`/`hideChatFolderUpdates`
  (the live panel is `CIN:227-249`); `enqueueHistoryPreloadUpdate`; `isNavigationInAFinalState` (always true); the
  `didEndScrolling` re-hide; `ChatListNodeEntryId.Notice`.
- The chat menu's Archive/Unarchive item: `archiveEnabled` requires the peer to be both Saved Messages and not Saved
  Messages (`CCM:179`, `390`; *verified*).
- `tabContextGesture`'s `.extracted` branch (its only caller passes `sourceNode: nil`); `tabsNode` paths in `NB` (every
  host passes `nil`, *verified*); `ChatListFilterTabContainerNode` serves only the peer picker.
- `storiesInset` is always 0; `isManuallyLocked` is always false; `crossfadeStoryPeers`, `hintUpdatedStoryExpansion`,
  `ignoreStoryUnlockedScrolling`, `onStoriesLockedUpdated` are never consumed.
- `updateNavigationMetadata`, the controller's `navigationBar` (always nil); `dismissSearchOnDisappear` (never set);
  `hasTabs`; several disposables never set; `transitionViewForOwnStoryItem`, `scrollToStoriesAnimated` and
  `playSignUpCompletedAnimation` have no callers.
- Row: `.forum` pin keys, `unreadCount.mutedCount`, `ChatListStatusNodeState.progress`, `PeerData.hasFailedMessages`,
  `requiresPremiumForMessaging`, `ChatListPresentationData.disableAnimations`.

---

## 21. Constants

| Value | Meaning | Where |
|---|---|---|
| 50 / 80 / 5 | initial window, navigation window, rows from either end that move the window | `CLN:2957-2964`, `Loc:256`, `CLN:2889` |
| 54 | search field fold height | `NB:17` |
| 96 / 150 | stories row height; root minimal scroll inset (54 + 96) | `NB:17-23`, `CIN:87` |
| −65 / −61 | stories unlock / relock | `NB:673-699` |
| 0.5 / 1.19 | strip overscroll stages: reveal hidden rows / open the focused story | `SPL:1040-1047` |
| −40 | reveal hidden rows without stories | `CLCN:2399` |
| −1 / +4 | stories temporary inset on / off | `CLCN:274`, `288` |
| 0.8, 27 | slow-fling stop; search snap midpoint | `CLCN:2429`, `2487` |
| 55 | "at top" for a tab re-tap | `CLC:474-521` |
| 0.45 s spring | pager settle; tab selection layout | `CLCN:744-819` |
| 0.35 s spring | tab tap switch | `CLCN` |
| 600, 0.4 | pager rubber band asymptote and coefficient | `CLCN:673-678` |
| 10 pt/s | pager release velocity threshold | `CLCN:748-767` |
| width/6, 22–80 pt | edge zone for the pager and row swipes | `CLCN:559` |
| 0.4 s spring | ListView insertion and height animations, row content changes, hidden archive reveal | `LV:7`, `CLI:4466` |
| 0.25 s / 0.2 s | row fade in / out | `CLI:6084-6095` |
| 0.08 s / 0.3 s | tap highlight / long press | `LV:5080`, `5129` |
| 25 pt / 10 pt | row swipe begins horizontal / fails vertical | `ItemListRevealTouchGestureRecognizer.swift:28-57` |
| 2 touches, 200 pt, 5 pt; 50 pt, 0.45 s | selection pan; its auto-scroll zone and delay | `CLN:4352-4515` |
| 25 ms, 4 pt, 0.2 s, 6 pt/frame | reorder checks and auto-scroll | `LV:792-890` |
| 100 | selection limit | `CLN:1528` |
| 30 | preloaded chat histories | `CLN:3610` |
| 5 s, 10 chats, 5 chats | contacts suggestion throttle and threshold | `CLN:2275-2298` |
| 0.5 s | removing-item hint clear delay | `CLN:1511` |
| 5 s / 3 s | undo toasts for removal and archive / archive hidden or revealed | `UndoOverlayControllerNode.swift:176-226` |
| 0.6 s | search activation debounce; delayed dismissal of a server suggestion after opening it | `CLC:4635`, `CLN:1908` |
| 0.3 s `.slide` | header snap on scroll to top | `CLCN:2341-2345` |
| 0.3 s | shimmer fade-out | `CIN:207` |
| 2 s, 1 s | empty-list tooltip delay; forced password setup delay | `CLC:2592`, `2802` |
