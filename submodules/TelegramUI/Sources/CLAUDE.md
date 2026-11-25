# TelegramUI/Sources — agent notes

## ChatHistoryListNode composition

`ChatHistoryListNodeImpl` (`ChatHistoryListNode.swift`) **composes** `ListViewImpl` (`submodules/Display/Source/ListView.swift`)
rather than inheriting it: an `ASDisplayNode` wrapper holding `private let listView: ChatHistoryListViewBackend`, with a
narrowed surface (the `ChatHistoryListNode` protocol in `AccountContext` plus curated forwarders) instead of the full
`ListView` API. The custom item-delete animation duration reaches the list through `ListViewImpl`'s
`getCustomItemDeleteAnimationDuration` closure hook.

`ChatHistoryListViewBackend` is a chat-specific protocol declaring exactly the members `ChatHistoryListNodeImpl` uses on
its list view. It lives in a module of its own with the CoreList backend
(`submodules/TelegramUI/Components/Chat/ChatHistoryListViewBackend`, made by `makeCoreListChatHistoryBackend`), so the
widget harness hosts the chat's own list. Two implementations:
- `ListViewImpl`, through a retroactive `extension ListViewImpl: ChatHistoryListViewBackend {}` in that file, which keeps
  `Display` free of chat concepts.
- `CoreListChatHistoryBackend` (`CoreListChatHistoryBackend.swift` in that module), on `CoreVirtualListView` in
  `submodules/TelegramUI/Components/CoreList/` (engine, animation model, demo/test project: its
  [`CLAUDE.md`](../Components/CoreList/CLAUDE.md)). Keyed on message `stableId`, it **always backs the rotated
  history** (`makeListView(rotated:useCoreListBackend:)`), and a profile tab's embedded chat (Saved, Polls: top-down,
  linked under the profile page's scroll chain); the other `rotated: false` lists that share the initializer keep
  `ListViewImpl` unless Debug Settings `coreListChatBackend` forces it on. Read the choice from
  `ChatHistoryListNodeImpl.usesCoreListBackend`; don't re-derive the policy.

**A chat's look is one rule**: `resolveChatLook` (TelegramPresentationData's `ChatLook.swift`), which covers chat themes,
the chat's own wallpaper, the bubble-free mode, forced values and the theme picker's previews. The chat screen and
Profile v2's chat tabs both call it. An embedded chat can show a wallpaper its host owns
(`ChatControllerParams.externalWallpaper`). It then never inserts, lays out, retints, fades or animates that node
(`ChatControllerNode.ownsBackgroundNode`): bubble and service backgrounds are its only use of it.

Its architecture, the identity-rotation invariant and its open items (per-item animation selectivity,
`stationaryItemRange` bounds; topic-header stacking is implemented but not runtime-verified) are in
[`docs/chat/corelist-chat-history-backend.md`](../../../docs/chat/corelist-chat-history-backend.md).

Contract rules:
- The protocol deliberately does **not** refine `Display`'s `ListView`, though most members overlap: the chat surface
  owns its contract.
- A new `self.listView.<member>` access needs the member added to the protocol (the build checks).
- Construction-only config (`rotated`) is set on the concrete `ListViewImpl` inside the private `makeListView` factory
  before the upcast, so it stays off the protocol; do the same for anything set once at construction. Most other knobs
  (`preloadPages`, `experimentalSnapScrollToItem`) are set at lifecycle points (`viewDidAppear`, post-snapshot animation
  completions); hoisting them into `makeListView` changes behavior.
- `transaction(stationaryItemRange:)` is load-bearing: `.Reload`/`.HoleReload` pass `(0, Int.max)`, the send-animation-v2
  insertion path `(maxInsertedItem+1, Int.max)`.
- **Prefer intent-named members to raw `ListView` state.** A pair of raw members is a pair a backend can half-implement
  (a plausible stub type-checks) or half-sample (two reads from different moments of one animation), and `listView.view`
  is a view a backend can host differently. Current instances:
  - `didInteractivelyDragFromTopOrigin`, not the `trackingOffset`/`beganTrackingAtTopOrigin` pair (private to
    `ListViewImpl`); the chat's keyboard-dismissal snap-back depends on it.
  - `maintainsUnreadItemAlignment`, one parameter rather than measure-then-reapply, because the two halves straddle the
    pass's inset change. The chat layer cannot do it itself: `itemNode.index` is `public internal(set)` to `Display`, so
    it is always nil for a hosted node.
  - `itemNodeFrame(_:)`: `ListViewItemNode.frame` is list-space only on `ListViewImpl`, so every chat-layer geometry read
    goes through the backend.
  - `settledContentOffsets()` returns both offsets in settled geometry, because its one consumer compares them; the
    thresholds stay in the chat layer. There is no separate bottom-offset member.
  - `scrollGestureHostView` (below).

These invariants are **compiler-invisible** and break the app's primary scroll surface silently:

- **The π rotation stays on the wrapper** (chat is bottom-up). The wrapper keeps `transform = π` and a `rotated` flag; the
  child `listView` gets only `rotated = true` (identity transform). `historyNode.view`/`.layer` are the rotated surface,
  so rotation-coupled code (hitTest coordinate conversions, the blur `drawHierarchy` flip, the dust/delete layer, `.layer`
  animations, the overscroll-overlay and snapshot-slide reparenting) stays on `self`, the wrapper.
- **Only scroll-surface concerns go to the child.** Gesture recognizers (the selection pan; external taps via
  `addContentGestureRecognizer`) attach to `self.listView.scrollGestureHostView`, the view the scroll pan is on (under
  CoreList two levels below `listView.view`, on the scroll engine's content host), to share its simultaneity
  environment. UIKit collects a touch's recognizers from the hit view upward and both backends'
  `gestureRecognizerShouldBegin` enumerates `pan.view.gestureRecognizers`, so an ancestor silently breaks
  `ChatControllerNode`'s previewing-mode `hitTest` fallback (no scrolling) and the two-touch selection pan's deferral (a
  selection drag scrolls). Scroll-view access goes through `bounces`/`contentHeight`/`setTopContentInset(_:)`; there is
  no raw `scroller` on the backend.
- **`let _ = self.view` in `init` is load-bearing.** `enqueueHistoryViewTransition` gates the history dequeue on
  `isNodeLoaded`; without the eager load, off-screen nodes (created during thread switches) never become ready and
  `reloadChatLocation`'s completion never fires.
- **Item nodes are one level deeper** (item → child `listView` → wrapper); any `.supernode` chain through the history node
  must count it. `ChatMessageTransitionNode` converts item rects up `supernode?.supernode?.supernode?.view` so the
  wrapper's rotation applies; a missing hop mirrors effect-burst overlays ~180°.
- Child geometry is set in `updateLayout` via `transition.updateFrame(node: self.listView, …)`; nothing relies on
  ASDisplayNode's automatic `layout()`.

## Message send transition (`ChatMessageTransitionNode`)

The send animation (`ChatMessageTransitionNode.swift`) takes its timing from one
`ChatMessageTransitionNodeImpl.AnimationParameters` preset per chat, picked when the chat's node is created.
**The default is `.bezier`**: 0.3 s on two cubic beziers, no scale. `.spring` is opt-in behind Debug
Settings ▸ "Chat: spring send animation" (`ExperimentalUISettings.springSendAnimation`; reopen the chat after toggling).

Under `.spring` the vertical axis, the horizontal axis and the bubble scale each run their own
`ContainedViewLayoutTransitionCurve.customSpring`, tuned through the `SpringParameters` constants on
`ChatMessageTransitionNodeImpl`:
- A text message squashes from 100% to `scaleDipScale` on one spring and returns to 100% on another, as additive
  `transform.scale` phases paired with anchor-keeping position offsets. Remove all four together on completion, or the
  bubble blinks at 90% for a frame.
- `CALayer.makeAnimation` time-scales a spring to settle within its duration, so only the damping ratio shapes a curve.
  The preset's `duration` is the one speed knob; a text message's horizontal spring runs `textHorizontalDuration`, half
  of it.
- When animating a layer directly with these curves, pass `timingFunction: curve.timingFunction` as well as
  `mediaTimingFunction`: the latter is nil for springs and the default silently falls back to ease-in-out (the mic
  button's sent-message decoration is one such consumer). For a bezier the non-nil `mediaTimingFunction` wins, so the
  same call serves both presets.

**A sent message flies under the navigation bar and the header panels below it** (pinned message, translation, the
topics strip), past its first frames when its source is drawn over them. The line is the top of
`getContentAreaInScreenSpace`, which `ChatControllerNode.sendTransitionContentAreaInScreenSpace()` puts below the panels
(both transition nodes it makes, the first and the one an in-place topic switch makes, use it).
- Text, stickers and voice fly inside their item node, under those panels; the portal that mirrors them above the input
  panel at the start (`portalClippingView`, in `overlayContainerNode`) is clipped at the line. A source above that line
  (a tall input field under two or more panels, a sticker high in the expanded sticker panel) is drawn over the panels
  where the message takes off: the edge starts at the source's top, the reply panel's while one flies too, and moves
  down to the line on the message's vertical curve (`animateClipping(fromSourceMinY:)`), so the first frame is not cut
  flat. That top is read in window space from the source itself: a rect inside the item node is where the message
  renders while the list scrolls, which model geometry (`convert(_:to: nil)`) cannot map back to the screen.
- Media and round videos fly among the chat's history, in the transition node itself (above the history, below the
  panels, in window coordinates: their sources' frames are), and a portal of them in a global overlay shows them above
  everything, the screen they are sent from included, clipped at the line (`overlayPortalClippingView`). Above the line
  the message is under the panels' glass, as it is once it lands; clipping a copy in the overlay alone would have it pop
  in under the glass as it lands. **A portal renders nothing of a source drawn above it** (measured: a `_UIPortalView`
  below its source in the same window stays empty), so the message cannot fly in the overlay with its portal in the
  chat; every portal in the transition is above its source. The overlay portal fades in at 0.12 s as the overlay copy
  used to; the copy in the chat does not fade, so under the glass the message shows from the first frame. Media starts
  at the line: the media editor has closed by the time its preview takes off, and the attachment sheet has slid below
  the panels (a cell in its top row loses only what the panel covers). A round video's camera starts at its own top,
  as above (not recorded: the simulator has no camera).

**A sent text of more than one line is drawn once, from the first frame of the flight**
(`ChatMessageTextBubbleContentNode.animateFrom`). The input field and the bubble wrap the text at different widths, so a
crossfade of the two shows the text over itself: past one line the bubble's text replaces the input field's snapshot
at once. Its text node draws off the main thread, after the frame it first appears in, so the transition draws it on
the spot (`InteractiveTextNode.displayContentsImmediately()`), or a tall text flies in an empty bubble. A text of one
line in the bubble still crossfades from the snapshot as it always has, also when the narrower input field wrapped it.
The portal mirror above the input panel shows the same bubble at the same place, so it adds no copy of its own.
Past one line the bubble's text also starts with its **last** line on the input field's last line (the bottom of the
field, which a tall text is scrolled to), not its first on the field's first: the bubble's wider lines are fewer, so
first lines kept together leave an empty band under the text, lines high for a tall text, that it slides down to
close over the flight (`ChatMessageTextBubbleContentNode.sendTransitionTextOffsetY`). The one-line crossfade keeps the
first lines together.

**Invariant: the history list scrolls on the bubble's vertical curve**, or the new bubble drifts against its neighbours.
- `ChatControllerLoadDisplayNode` passes the preset's `verticalListCurve` to `ListViewScrollToItem` (`.Custom` with the
  bubble's control points under `.bezier`, `ListViewAnimationCurve.CustomSpring` under `.spring`);
  `listViewAnimationDurationAndCurve` maps `.customSpring` to it, not to the system `.Spring`; `ListViewImpl` builds the
  scroll through `CALayer.makeAnimation`, configured exactly like the content springs.
- `ContainedViewLayoutTransitionCurve.solve(at:)` samples the real spring for `.customSpring` (one cached
  `CASpringAnimation` per parameter set), so display-link consumers follow it too; the animated gradient wallpaper
  clamps the overshoot.
- CoreList holds it too: `CoreListChatHistoryBackend` maps `ListViewAnimationCurve.CustomSpring` (scroll and size/inset
  passes) and `ContainedViewLayoutTransitionCurve.customSpring` (item transitions) to
  `CoreListTransition.Curve.customSpring`, which emits the same `CASpringAnimation` Display builds (Float-quantized
  parameters, `duration = settlingDuration`, linear timing, settle mapped onto the pass as `speed`). Its model
  `solve(at:)` is the closed-form oscillator, pinned against CA's solver in `CustomSpringParityTests`, with **no
  overdamped branch** on purpose: Display never sets `allowsOverdamping`, and while it is `false` CA renders any damping
  ratio above 1 as critically damped.
- The reverse bridge (CoreList curve → ComponentFlow `Curve`, for item internals) degrades `.customSpring` to `.spring`:
  ComponentFlow has no custom spring.

## Reads while the app opens a tapped notification

The chat left open when the app went to the background must not read what arrived meanwhile when a notification for
another chat brings the app back (it is on screen only until that chat replaces it). `ApplicationChatReadHold`
(`ChatControllerInteraction`, driven by `AppDelegate`) holds every chat's reads, app-wide, as
`TelegramApplicationBindings.chatReadsHeld` in `ChatController`'s `canReadHistory` combine:

- from `sceneWillEnterForeground` until a main-queue turn after `sceneDidBecomeActive`;
- from the notification response, when a chat is on screen (`ChatControllerImpl.isOnScreen`: viewDidAppear until
  viewWillDisappear has switched the history's reads off), until every such chat has left the screen, the open lands on
  one of them showing the notification's chat and topic, or opens nothing (`openChatWithPeerId`'s completion), a newer
  open supersedes it, or 15 s pass (`NotificationOpenChatReadHold`, beside `ApplicationChatReadHold`).

**Not the navigation's completion:** a push reports synchronously, before the pushed chat is ready, so the chat left
open would read in between. The chat that replaces it reads only from its own viewDidAppear anyway. Screens that cover
the chat rather than replace it (the story viewer, a sheet) do not make it disappear, only lose focus: while held, that
counts as leaving, and its history stops reading until it is in focus again (`setHeldByNotificationOpen`), so it does not
read behind them once the hold ends. A topic switch in place unbinds the old thread's history node
(`ChatControllerNode`); its landing releases the hold only if the notification's topic is on screen when it reports,
otherwise the chat leaving or the timeout does. A history node is bound to the chat's reads only while the chat is on
screen (`isOnScreen`): at the swap and in `setupChatHistoryNode`, which runs after a synchronous swap; otherwise
viewDidAppear or the return of focus binds it.

It relies on iOS handing the response over before activation or in the same turn, unverified on a device when written;
the `chatReadsHeld` / `notification open` log lines next to `isActive` show the order.

## A non-contact's chat before it is accepted (suspicious peer)

While a user's chat shows the report/block panel (`PeerStatusSettings` `canReport`/`canBlock`; the one
predicate is `CachedUserData.isSuspiciousPeer`), their incoming messages are untrusted until the panel is
dismissed or the account sends them a message:

- Links, mentions, hashtags and cashtags, emails, bank cards and TON addresses show as plain text
  (`MessageTextEntity.isShownFromSuspiciousPeer`, also in a link preview's text; `instantPageForSuspiciousSender`
  for rich messages). A link preview opens nothing and has no button.
- Buttons are not shown: reply-markup rows, rich inline pills and button rows. A link-styled rich button keeps
  its label as plain text.
- Their emoji status is hidden in the chat title, in the panel's "is a mark for Premium" note and in the
  profile header, including the cover and colours of a collectible status.
- Reads are not held: their messages, mentions and reactions are marked read and seen as in any other chat.

Non-obvious:

- **Sending clears the flags locally.** `enqueueMessages(transaction:)` drops `canReport`/`canBlock` for a
  non-scheduled send; Add Contact stays. `users.getFullUser` rewrites the settings on every refresh, so if the
  server keeps those flags after a reply, the state returns on the next refresh. Unverified (needs a second
  account); the fallback is `hidePeerSettingsBar` on send, which also drops Add Contact.
- **The rich transform keeps every block's index.** A button row stays with no buttons, which lays out to
  nothing and adds no spacing. Block paths are rich-quote node ids, and quotes are built from the stored page.
  Removing an inline pill drops its label from its node's text, so such a message cannot be partially quoted
  while the state lasts.
- Private chats only. Chat list rows, search, and groups or channels with a report panel are unchanged.

## A chat the server marked as spam (layer 235)

`PeerStatusSettings.Flags.spam` is one mark with two sources: `peerSettings.spam` (the chat's settings) and
`dialog.spam` (`applyFetchedDialogSpamMarks`, so a chat list row has it before the settings were ever fetched). It
shows the SPAM badge in chat list rows (`EngineChatList.Item.isSpam`) and the chat title, and turns the report panel
into the spam bar (info line, Block User / Not Spam).

- **The bar needs another flag as well** (`canReport`, `canBlock` or `autoArchived`; the server sets `autoarchived`
  with `spam`): the close button (`dismissPeerStatusOptions`) clears every flag but `spam`, so the badge stays and the
  bar does not come back. Only Not Spam (`reportPeerNotSpam`, `messages.reportNotSpam`) clears the mark.
- Not Spam applies the server's effect locally at once (main list, default notification settings, no mark) and then
  fetches the user's settings again for the bar the server leaves.
