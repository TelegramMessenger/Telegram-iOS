# Message widgets (`messageMediaWidget`)

A widget message carries `messageMediaWidget width:int height:int payload:bytes` (layer 233): a bot's size anchors and
the widget's HTML, compressed by the server: a zlib stream (PHP's `gzcompress($html, 9)`; gzip before widget-sandbox
v0.1.3). It is the only way widgets are delivered. TelegramCore stores it as `TelegramMediaWidget` (Postbox keys `w`,
`h`, `p`, and since widget-sandbox v0.2 `f` (the server's flags), `cd`/`pd` (the bot's states, kept as the UTF-8 of the
TL `string`s since the 2026-10-27 schema), `ph` (`public_data_hash`) and `wi` (`widget_id`), each absent when unset;
`html()` inflates zlib or gzip, checking the header first, with no size check of its own; a local message is
compressed as the server does, zlib at level 9, through the SDK's `zlib`, never Compression's `COMPRESSION_ZLIB`, which
is raw deflate);
`ChatMessageWidgetBubbleContentNode` draws it as a live widget in a bubble of its own, the message's text as its
caption below. The authority is widget-sandbox, vendored at tag v0.6.5 in `third-party/widget-sandbox` (`corpus/`,
`conformance/`, `stress/`; v0.3.0 brought strict limits, the finger rule, held requests, `openTelegramLink` and the
stress kit, v0.4.0 the time over the widget, the content safe area, v0.5.0 the wallet, v0.6.0 the launch's limits and
the heavy-box paint limit, v0.6.1 to v0.6.4 QuickJS's security fixes, which `third-party/quickjs-ng` is merged with,
v0.6.3's and v0.6.4's renderer exhaustion attacks, answered in the litehtml fork's edits 200 to 205, and v0.6.5 the
nesting-depth cap); the client's spec is
`docs/superpowers/specs/2026-10-19-message-widgets-v0.1.0-client-design.md` (milestones V1–V6; §8, §9 and §10 hold this client's v0.1.1, v0.1.2 and v0.1.3 decisions), and v0.2's (the bot's
state, the message context, requests) is `docs/superpowers/specs/2026-10-26-message-widgets-v0.2-design.md`. The runtime, `WidgetRuntime`, has its own record:
[`docs/message-widgets-native-runtime.md`](../../../../docs/message-widgets-native-runtime.md). Code:
`submodules/TelegramUI/Components/MessageWidget/{MessageWidget,MessageWidgetRendering,WidgetRuntimeIOS,WidgetRuntime}`
and `…/Chat/ChatMessageWidgetBubbleContentNode`.

On by default, by user decision, with no Debug Settings flag. `chatMessageWidgetRenderingEnabled()`
(`MessageWidgetAvailability.renderingEnabled`) is false only while the app config carries
`ios_killswitch_disable_message_widgets` (`MessageWidgetKillSwitch.isEngaged`, set once per app configuration by
`AccountContextImpl`, because `getAppConfigValue` is expensive), or carries `ios_widgets_isolation` =
`isolate-or-disable` where the runtime extension is missing (below). Then, or when the payload
does not decode or the widget fails to start, the bubble shows the shared "please update" pill
(`UnsupportedContentPill`) inside a normal bubble (so the caption keeps its bubble) and no date. When the kill switch
flips with a chat open, its setter posts `MessageWidgetAvailability`'s change and a bubble whose last pass answered
the gate differently asks for its own relayout, because nothing else lays out a widget whose size never changes
(`WidgetHarnessAvailabilityTests`). The chat list and forward panels show the caption, or "Widget" when there is none
(`MessageContentKind.widget`). None of what follows shows up as a build error:

- **Size** (`MessageWidgetBubbleSize`). Width 0 is the bubble's width; any other width is clamped to 200…the
  bubble's. A widget message's bubble has no share button beside it and may take the chat's full width
  (`ChatMessageBubbleItemNode`: `allowFullWidth`, as a channel post's; the user, 2026-10-26), so a width-0 widget
  spans the list but for the bubble's edge and content insets, past the narrow maximum (`maximumWidthFill`, the list
  less 36 pt on a phone) that a bubble without the full width keeps
  (`WidgetHarnessSizingTests.testAWidgetBubbleHasNoShareButtonAndTheFullWidth`). Height 0 is the widget's own: 160 pt until it reports, then the reported height clamped to 50…600 and
  cached per message with its resize anchor (`MessageWidgetHeightCache`, 4,096 messages) so scrolling back does not
  jump; any other height is
  clamped to 50…600 and clips the widget. The runtime clamps what it reports to 50…600 too (`WidgetTreeRenderer`), and
  to a fixed height under it: the node passes it on every main-thread pass (`MessageWidgetRegistry.maximumHeight` →
  `MessageWidgetInstance.maximumHeight`, applied on its next `layout`; an anchor edit keeps the runtime and changes
  it), so the document ends at the clip and a stopped widget's badge, drawn at the document's bottom, stays visible.
- **Which edge stays put** (`TelegramWidget.setResizeAnchor`, sdk-v1 §2.12 and §5.6, integration.md; widget-sandbox
  v0.1.3). A widget chooses the edge of its bubble that stays put on screen when its auto height changes: `top`, the
  default, grows the bubble downward (what is below it moves), `bottom` upward (what is above it moves). The runtime
  keeps the latest (`HostState::resizeAnchor`, checked by the vendored SDK policy's `checkResizeAnchor`) and the
  snapshot carries it with the size (`MessageWidgetInstance.resizeAnchor`, `MessageWidgetRegistry.resizeAnchor`).
  The chat keeps that edge, **but at its bottom the chat stays at its bottom** (the user, 2026-10-28, replacing
  2026-10-24's "The anchor should win if scrolled to bottom too"): there a top-anchored widget grows upward, as a
  bottom-anchored one does, until its row's top reaches the screen's top inset (the navigation bar's side, the list's
  bottom inset), which it then keeps, the rest of the growth going downward and the chat leaving its bottom by it. A
  top already past the inset has reached it, so it stays and the widget grows downward (the user's call: the inset is
  a ceiling, never crossed); a shrink at the bottom keeps the bottom. "At the bottom" is the settled list at its newest
  end, an overscroll hold included. **While the list holds a pinned row** (the user's message while a bot streams its
  reply, until a drag or until the chat holds a jump to another message, which ends the pin: under a held jump the
  widget's edge wins, the user's call of 2026-10-29, `testUnderAPinnedPostAHeldJumpLetsAWidgetKeepItsEdge`; CoreList's
  `holdsPinnedRowAtBottomEdge`) there is no resize target at all: every pass re-places
  that row, so a target that moved it would see it jump back on the next pass. The pin anchors the pass and every
  widget grows away from it, a bottom anchor included (`testUnderAPinnedPostATopAnchoredBubbleKeepsItsTop`,
  `testUnderAPinnedPostABottomAnchoredBubbleLeavesThePinInPlace`). A resize target never arms the pin
  (`CoreListScrollTarget.pinsRow` false): aimed at a released pin's row, it would arm it again
  (`testAResizeDoesNotPinAReleasedPinnedPostAgain`). Three rules around it,
  also the user's: a widget's **first height** after the 160 pt placeholder with nothing cached is placed as any new
  message is (at the bottom the chat stays at its bottom); the list **clamps at its ends** (a shrink that would need
  space past the end moves the edge instead); a bubble **off screen** leaves the screen still. The path: the widget
  node's `resizeAnchor`, decided by `MessageWidgetBubbleSize.resizeAnchor` from the last layout and the registry's
  `runState` (the widget's own edge once it has reported, else the cached one: a widget that has not run never chose;
  nil for the first height, a fixed height and an update that leaves the height as it is; a start that failed is a
  change, to the pill) → `ChatMessageItemView.resizeAnchor` → `ChatHistoryListViewUpdateItem.resizeAnchor`
  (from `ChatHistoryListNode.requestMessageUpdate`, not when it scrolls to the message) → the CoreList backend's
  `keepingEdge(of:anchor:)`, a pass-scoped scroll target placed from the row's new height. The list keeps what is on
  the screen-bottom side of a changed row by itself, a bottom anchor's edge; the target is set for both anchors, since
  a held jump re-places its own row instead. A row below the screen keeps the lowest visible row. **A target ends a
  held jump and stops momentum**, so there is none while the finger is down or the list decelerates (during a flight
  the settled frames are its destination: the rest of the fling would jump there), the list's own placement deciding
  then, and none for an update that changes no height (the bubble's re-layouts). A real change on screen releases a
  held jump; its row moves with its side. ListViewImpl ignores it. **While the height animates** the widget's clip, mask and tail follow the bubble's own
  animation (the widget never shows past the bubble's edge), a bottom-anchored widget's view rides the clip's bottom,
  and its old tiles sit on the anchored edge until the new ones are drawn (`MessageWidgetView.tileOffset`). A
  top-anchored widget growing upward at the chat's bottom stays laid from the clip's top: its picture rises with the
  bubble's top and the new part is uncovered at the bottom, which stays (recorded on the harness 2026-10-28: the caption
  under it still within 0 pt, the widget's top and the posts above it moving together). A chat that
  fits the screen cannot scroll, so there the list's own placement decides. `WidgetHarnessResizeTests` (Tier 1,
  `Fixtures/resize/`), `testAtTheBottomTheFaqGrowsUpward` and `testAFlingPastAResizingWidgetKeepsItsMomentum`
  (Tier 2) cover it.
- **The widget fills its bubble** (sdk-v1 §5.1): the bubble adds no padding
  (`ChatMessageWidgetBubbleContentNode.bubbleInset` = 0; the widget's body margin, the text tokens' padding, is the
  inset), clips at its own radii (`chatBubbleCorners`, the auxiliary radius where merged) and is square where the tail
  joins. Below a document shorter than the bubble the view paints the canvas colour (runtime record, "The tree carries
  the canvas colour"). The tail continues the widget's bottom-corner colour (sampled with each tile draw,
  `WidgetFrame.bottomLeftColor`/`bottomRightColor`) through `chatBubbleMediaCorner`'s mask, as a photo's does; a
  transparent corner leaves the bubble's own. The date sits where a photo's does, 8 pt from the edges. Check in the
  widget harness with `-widget-caption off` and `-harness-side incoming`: the harness draws no outgoing gradient
  bubble (it has no wallpaper backdrop). **Except directly under the bubble's header** (a forward's "Forwarded from",
  "via @bot", a reply; issue #179), with or without a caption below: there the widget sits inside the bubble as a photo
  does, padded by a photo's insets (`underHeaderInsets`), its radii the bubble's less that padding (concentric), its
  tail corner at a photo's padding. Filling the bubble, the widget spans its whole frame, a point past its outline on
  each side: with the bubble's own colour showing above it, under the header, that reads as a card of its own over a
  bubble that ends at the header. A caption above the widget (`invert_media`) leaves it filling the bubble, and so does
  bubble-free mode, whose card outline is drawn outside the content. Harness: `-harness-forwarded on`,
  `testUnderAForwardHeaderTheWidgetSitsInsideItsBubble`.
- **A bubble with a gradient is one colour** (sdk-v1 §5.1, widget-sandbox v0.6.2): a bubble whose theme fill has more
  than one colour, none translucent (the outgoing bubble of many themes), is painted over its whole size (header,
  caption, reactions) in the `bg_color` the widget is told, the gradient's average, so a widget that paints its own
  background in it meets the bubble with no edge as the chat scrolls. The widget node declares the colour
  (`messageWidgetBubbleFill`, `ChatMessageBubbleContentProperties.bubbleFill`) and the bubble's backdrop paints it in
  place of the wallpaper's portal (`ChatMessageBubbleBackdrop.solidFill`), under the bubble's mask, outline and
  highlight. A translucent fill, a bubble of one colour and the pill of a widget that may not run keep the theme's
  drawing. Check on the simulator with Debug Settings ▸ "Insert widget conformance set" under a gradient theme.
- **The time over the widget is its content safe area** (widget-sandbox v0.4.0, sdk-v1 §2.17, §5.12). With no caption
  below the widget (none, or one shown above it, `invert_media`) the bubble draws the date over its bottom right corner,
  as on a photo, and tells the widget what it covers (`MessageWidgetContentSafeArea`, through the registry each pass):
  `bottom`, the pill's height plus its 8 pt margin on both sides, and `cornerRight`, its width likewise (34 and 67 pt for
  a plain date), the pill in the middle of its box as upstream's reference draws the time; clamped to 64 and 200, the
  most the runtime keeps. The date is on the right in every interface direction here, so `cornerLeft` stays 0; the corner
  assumes the widget fills the bubble (centred in a wider one, its true corner is narrower). With a caption below, all
  0. The date's layout comes before the widget's pass, so the boot has it and the first height has the band
  (`MessageWidgetInstance.contentSafeArea`, read by `layout`; a change is a waited `.layout` task, an equal value
  nothing, as is any change to a frozen widget, so it changes only with the bubble's layout: a caption edited
  above or below, "edited", a wider views count; `testACaptionEditChangesTheBandOnce`). The widget sees
  it as `env(safe-area-inset-*)`, the `--tg-content-safe-area-*` root variables, the UA layer's body padding (an
  unstyled widget is that much taller; a full-bleed one sets `body { padding: 0 }`) and `TelegramWidget.contentSafeAreaInset`
  with `contentSafeAreaChanged` (runtime record, "The safe areas and the profile page"; `env()` in an SVG attribute that is no CSS
  value, a `stroke-width`, is the renderer's own, as upstream keeps it). The date, and the box around it (`timeCorner`:
  the pill with its margins on both sides, within the widget), are the bubble's, never the widget's: the content node
  takes touches there (`hitTest`), its tap action is `.none` (a reaction button of the date keeps `.ignore`) and it
  claims no drag, so swipe-to-reply asks the widget nothing (asking presses it early). The box, not just the pill: a
  long press's activation, the tap recognizer's own 0.3 s long tap and a tap's up all convert the down point through the
  press's shrink, several points toward the corner (the runtime record's v0.4.0 divergence 12). The box is anchored at the pill, so
  in a bubble wider than a fixed-width widget it covers only the part of the widget the pill is near, and it is nil
  without a date (a widget that failed to start). While the bubble is lifted (the context menu) nothing shrinks and the
  text selection takes touches there, its end knob included. Left open: a touch begun just inside the box's inner edge
  can still drift out of it under the shrink when the pill is wide against the widget (an incoming 200 pt widget with
  views and "edited", or on iPad; computed 2–5 pt, not measured, not reproducible in the harness). The harness:
  `WidgetHarnessSafeAreaTests`, posts with `captionAbove`, `WidgetHarnessListHost.replaceCaption`.
- **The bot's profile page is a surface of the same runtime** (widget-sandbox's `bot-profile` branch `733594c`, vendored
  before a tag; sdk-v1 §2.17, §2.19, §5.15; the client design is
  `docs/superpowers/specs/2026-11-16-bot-profile-widget-design.md`). `MessageWidgetContext.surface` (`.message`, the
  default, or `.profile`) reaches the runtime through `-[WRSession setContextCopy:…surface:]`; the runtime's surface table
  is generated from `profile.json`'s `tables.surfaces` (`wr::profile::surfaceGeometry`). On a page:
  `TelegramWidget.surface` is `'profile'`, the widget has no chat type whatever is passed, `setResizeAnchor` checks its
  argument and does nothing, both safe-area layers keep any finite value >= 0 (two decimals; the content corners 0),
  and `--tg-viewport-height` is the page's whole area (0 < h <= 4000). **The device's edges are a second layer**
  (`MessageWidgetInstance.safeArea`, `.setSafeArea`, `-[WRSession setSafeAreaTop:right:bottom:left:]`): the root's
  `--tg-safe-area-inset-*` (always set, `0px` in a bubble), `TelegramWidget.safeAreaInset` and `safeAreaChanged`, applied as
  the content layer is (`HostState::setSafeArea`). `env(safe-area-inset-X[, fb])` is the sum,
  `calc(var(--tg-safe-area-inset-X,0px) + var(--tg-content-safe-area-inset-X[, fb]))` (a unitless 0 fallback written `0px`,
  an empty one left out; `CSSPolicy.cpp` `rewriteEnv`), and the UA layer pads the body by the sum on all four sides, so a
  bubble draws as before. **The context goes in before either layer and the viewport** (`MessageWidgetCore.boot`): each is
  checked against the surface, so a page's header past a bubble's 64 is kept
  (`PageSurfaceTests.testAPageHeaderPastABubblesRangeSurvivesTheBoot`). `--tg-viewport-height` is a root declaration, not
  the renderer's viewport (`RenderOptions::viewportHeight` stays 0). The conformance cases `auto/46`–`48` run on a page:
  the DEBUG channel insertion and the harness's automatic set leave them out (`MessageWidgetMessageKind.isProfile`,
  `ConformanceManifest.loadProfileSet`). Tests: the runtime's `ProfilePageTests`, `DeviceSafeAreaTests`,
  `SafeAreaCSSTests`; `PageSurfaceTests`; the equality gate's page pass over `corpus/safe-area`.
- **The widget's API can be parked** (`TELEGRAM_BOT_PROFILE_WIDGET_API`, on at layer 235;
  `submodules/TelegramApi/CLAUDE.md`, "Parking an API"). While `botProfileWidgetApiIsAvailable` is false no bot opens on
  its page; Debug Settings ▸ "Open widget profile page" still shows one, and the page's queries fail.
- **The page's host is the profile screen** (`ProfileScreen/Sources/ProfileWidgetPage.swift`, made and kept by
  `ProfileScreen.updateWidgetPage` while the bot's `CachedUserData.botProfileWidget` is there; the normal profile's view
  stays laid out under it, hidden, and gives the ⋯ menu its facts). It is made in `displayNodeDidLoad` with the first
  data, after its stored area is read (the push's `ready` waits for that read), so a push opens on it and the chat's
  expansion lands on it (`ProfileWidgetPageExpansionDestination`: the chat's title and status cross into the page's;
  the chat's avatar button stays in the bar, whose own morph turns its capsule into ⋯ and back, `keepsCompanionInBar`).
  **It opens painted**: its first layout waits on main, past the turn's cap, for the boot and the first tiles, up to 1 s
  in all (`MessageWidgetInstance.layoutPainted`, `ProfileWidgetPage.firstFrameTimeout`; the user's call, 2026-11-17), so
  the transition that shows it starts with the widget laid out and painted (8–28 ms on the simulator, either engine);
  past the timeout it opens on the placeholder and lays out again when the widget lands. A widget missing from the first
  data still opens the normal profile, which switches to the page when the data lands. Its header is a chat's: the
  profile's soft top edge, and a glass island on the bar's row with the name and the status, the chat title pill's size,
  glass and type (the user's ask), between the bar's back and ⋯. The loan says so (`holdsHeader`): the chat's pill and
  the island coincide, so the expansion holds the labels at their places through the flight with no knock, and where
  the pill is alone (a press at the open's start, the close's landing) the pill and its labels lift and land as the
  regular profile's do (`ExpansionHeldHeaderTests`). The island's glass fades with the page's background, so it is gone
  whenever the pill moves on its own: labels moving against the island's still glass read as the header jerking.
  Under a swipe the chat's labels ride the card with the page's. A payload or flags change
  makes it again; state reaches the running widget (`update(state:publicDataHash:)`). Its renderer ceiling is
  `WidgetTreeRenderer.pageMaximumHeight` (4000), and it draws all of its tiles as a bubble does, up to ~60 MB for a full
  page at 3x. Storage is keyed by (account, bot) (`MessageWidgetStorageStore.Key.Owner.botProfile`), one preference entry
  per bot (`messageWidgetBotProfileStorage(botId:)`) with an index for Clear Cache; the store keeps a page's area from
  its first preload, so a page made again after a Clear Cache starts empty though its screen read the area once.
  Polling of the bot's shared state (`requestBotProfileWidgetPublicData`) runs in the page while the widget wants it;
  shown again, the page polls when the last answer's poll is due (on a clock that counts sleep), not at once. A widget
  that fails (no decode, a failed start, a stop) leaves the normal profile for that (account, bot, payload, flags) on
  every screen until the app restarts or the payload, the flags, the placement or the engine change
  (`ProfileWidgetFailureMemory`, ProfileModel); a placement or engine switch remakes an open page in place, as the
  registry boots its widgets again (`ProfileWidgetPageHost`). Touches: a sideways drag the press claims fails the back
  swipe and the page's scroll (`ProfileWidgetPageScrollView`); while a page is shown the screen's view carries the
  chat's lock (`MessageWidgetChatLockRecognizer`), so a held control leaves the header, the button and the rest of the
  page inert but the page's scroll; the rest is the bubble's policy without a message menu. The wallet is the bubble's
  (`MessageWidgetWalletCalls`, `MessageWidgetWallet.perform`, public in ChatMessageWidgetBubbleContentNode), its window
  pushed over the profile. The page's edges are a full-screen Mini App's (`navigationBarStatusBarHeight`,
  the safe sides, the home indicator); its button spans `bottomEdgeSideInsets()`. **Debug path** (DEBUG builds): Debug
  Settings ▸ "Open widget profile page" picks `auto/46`–`48` (`widgetProfilePageDebugCases`), and the next bot profile
  opened shows it before Start in place of the server's widget, its button inert, its storage in memory
  (`MessageWidgetProfilePageDebug`).
- **Widgets exist only where the bubble lays out on main.** A widget's instance and the height cache are main-thread
  only, so the node boots and queries a widget only in a main-thread pass. The chat history's CoreList backend lays
  out on main; `ListViewImpl` (other lists, an embedded chat's among them) lays
  out off main except in a `.Synchronous` transaction, so there the bubble keeps its placeholder or cached height and
  shows no widget until a main-thread pass. The widget harness hosts the chat's CoreList backend
  (`makeCoreListChatHistoryBackend`), never `ListViewImpl`.
- **Off main, on a pool of two threads.** `MessageWidgetCore` (its `WRSession`, `WidgetTreeRenderer`,
  `WidgetTileDrawer`) runs only inside the widget's tasks on `MessageWidgetPool` (two 8 MB threads, a serial queue per
  widget, no thread pinning: QuickJS re-reads its stack top on every entry); `MessageWidgetInstance` (main) applies
  the `WidgetSnapshot` each task ends with, in task order. Main never calls into a core. It queues a task and waits
  within one cap per run-loop turn: 20 ms of wall time over every waited task, never a verdict
  (`MessageWidgetWaitPolicy`, `MessageWidgetTurn`, reset at `beforeWaiting`).
  A task not done goes on, and its snapshot is applied later from the handshake's mailbox, before anything newer. The
  handshake's `drain()` is not re-entered: a task run while it applies (a snapshot asking for its draw) mailboxes its
  result behind the ones still to apply.
  **Only the size is on the critical path** (by user decision): a snapshot carries size and state, never tiles;
  applying one with `needsDraw` queues a `.draw` task main never waits for, which draws the changed 128 pt tiles in
  parallel (`WidgetTileDrawer`), so a size change can show the old tiles for a frame. The one exception is a profile
  page's first layout (`layoutPainted`: its waits end at a deadline of their own, not the turn's cap, and it waits for
  a draw too; `LayoutPassTests`' painted-layout tests). A boot not done is the offered
  width × 160 pt (`MessageWidgetInstance.placeholderHeight`); its late snapshot moves `layoutVersion` so the bubble
  lays out again (a late start failure too, which then shows the pill). Taps always wait and carry their permission;
  timer ticks and frames wait unless the widget is hidden or demoted (a timer, wake or frame task whose steps spend more
  than 10 ms of the widget thread's CPU, `MessageWidgetInstance.demotionCpuMilliseconds`, demotes it for good; boots
  and taps never do, and the boot lifecycle's own steps, its scripts and its load, do not count for their first two
  slices of CPU in all wherever they run, the boot task's own included, the core's wakes once the boot task has spent
  its slice:
  `WidgetSnapshot.bootCpuMilliseconds`, `MessageWidgetCore.bootDemotionExemptionSlices`). Keyed tasks (`timer-<id>`, `wake`, `frame`, `visibility`, `width`, `draw`) replace one still
  queued, and one frame task is in flight at a time. **The display link outlives a frame by four idle ticks**
  (`MessageWidgetFrameClock`): re-created for every frame, it ran a widget whose frame snapshots main applied after
  their tick (a demoted one's) at the display's 120 Hz, since a new link's first tick is the next refresh, and the
  others at the link's own 60 (the stress kit on an iPhone Air, 2026-10-31). Tests run each widget on a pool of its
  own with `.unbounded` (each wait ends with its task); background-path tests pass a capped policy and hold a task
  with `gateNextTaskForTesting()` (never with `.unbounded`: main would wait for a task that waits for main).
- **The layer-tree codec** (`WidgetRuntime/Sources/Render/LayerTreeCodec.h`; the runtime extension's wire format for
  what a session publishes, which `ExtensionWidgetCoreTransport` decodes). One `TreeEncoder` per session
  (`-[WRSession encodePublishWithChangedRects:error:]`, given the rects the core took: `changedRects` takes them)
  and one `TreeDecoder` per widget (`WRTreeDecoder`). A message carries the flattened tree whole, or "unchanged"; text as
  UTF-8 with its `font_description` (the decoder makes the font again after `css::policy::reduceFontFamilyText`); the
  glyph runs as recorded (only the dump and `samePaint` read them); `calc()` lengths as their trees; images and canvas
  snapshots as BGRA pixels, sent once (both sides hold exactly the images the last tree referred to). **The decoder is
  the trust boundary**: every read is bounded by `CodecLimits`, any violation refuses the whole message, and numbers are
  finite except a rect's ±infinity, never NaN. It also bounds what a tree costs the painter, the paint cost the runtime
  bounds in the app: the pixels a widget's images hold across messages (`heldPixelBytes`, 112 MiB), Isolated layers
  nested (`isolatedDepth`, 4), a `calc()`'s largest value (`calcMagnitude`, 10⁷ px), and the paint limit, at twice the
  runtime's, each category against its own count (`filters` 32, `blurredShadows` 256, `backdrops` 4; Groups are not
  counted: a disabled button's dimming and an SVG shape's opacity are Groups the runtime does not count), which a tree
  past is decoded without its effects, `DecodedPublish::overPaintLimit` / `WRDecodedPublish.overPaintLimit` set for good
  (the app is to stop the widget, as the runtime stops its own). A new field in the tree goes into the writer, the
  reader and `Tests/TreeEquality.h`, and a new count gets a limit with its test in `LayerTreeCodecLimitsTests`. Tests:
  `WidgetRuntime:WidgetRuntimeCodecTests` (every kind, every limit), `:WidgetRuntimeCorpusCodecTests` (every corpus
  publish round-trips exactly), `:WidgetRuntimeCodecFuzzTests` (run it with its header's sanitizer flags) and
  `WidgetRuntimeIOS`'s `LayerTreeCodecIOSTests` (decoded trees paint identical pixels) and `HostileTreeTests` (trees
  a compromised extension could send, painted).
- **The core's transport.** `MessageWidgetInstance` reaches its core only through `WidgetCoreTransport`
  (`WidgetCoreTransport.swift`): a `WidgetCoreTask` value per task and a `WidgetSnapshot` back, with a touch's press and
  a test's evaluation in it. A read with no snapshot (`documentElementAttribute`, `documentImage`, `stressStats`) is a
  protocol query. The core's wakes arrive on main as a key and a token (`onWakeDue`) and run as `.wake` tasks. A task's
  storage commits are posted to the transport's `commitSink` before its snapshot is returned, so they reach the host
  ahead of the snapshot's bridge calls. Something new the instance asks of the core is a new task case or protocol
  query, never a closure, and a value that crosses is `Codable` in `WidgetCoreValues`.
  - **The core lives outside this module**, in two UIKit-free modules of `WidgetRuntimeFramework` that the runtime
    extension links too: `WidgetCoreValues` (the tasks, setup, snapshot, theme, context, state, storage, bridge calls,
    press: Foundation and CoreGraphics only, so the protocol's host test builds on macOS) and `WidgetCoreKit`
    (`MessageWidgetCore` with its task switch, `execute`, the drawer, the pool, `WidgetWakeScheduling`).
    `MessageWidget` re-exports both (`MessageWidgetCoreExports.swift`) and keeps the old names as typealiases
    (`MessageWidgetInstance.Theme`, `BridgeCall`, `StorageCommit`).
  - **Two transports.** `InProcessWidgetCoreTransport` runs the core on the pool; `ExtensionWidgetCoreTransport` runs
    it in the runtime extension over a `WidgetExtensionChannel` (`XPCWidgetExtensionChannel`: the host's session,
    awaited on the widget's pool queue, never main) and keeps what main needs itself: the tree decoded from each reply's
    publish into its own `WidgetTreeRenderer` (an "unchanged" message republishes the held tree, dropping its effects at a
    paint stop), the tiles its own drawer makes, the size, `needsDraw`, the frozen badge, the kind and sequence, and the
    core's wakes timed on main's run loop from the reply's list (at most one, keyed `wake`: anything else ends the
    widget). The width and the frame are the app's; the height is the publish's content height, clamped as in the app.
    A live reply without a publish (the extension could not encode its tree) ends the widget (`render-internal`), and main
    waits at most 2 s for a query's answer from the extension (`extensionQueryTimeout`). A widget ends on the app's side
    (frozen with its badge, failed to start before its first publish) when a publish is refused (`render-internal`) or
    the decoder's paint limit is passed on a widget the extension calls live.
  - **Where a widget runs is the server's** (`MessageWidgetIsolation.placement`, any thread): the app configuration's
    `ios_widgets_isolation`. The widget switches are process-wide and each account has its own configuration, so every
    live non-temporary `AccountContextImpl` sets its own (`MessageWidgetAppConfiguration`, removed with the context) and
    the strictest applies: the kill switch if any account engages it, the strictest mode, the log if any asks; a
    temporary context's default configuration set them all off. `off`, absent or a value this build does not know, the
    app; `isolate`, the extension where there is one, else the app; `isolate-or-disable`, the
    extension where there is one, else the pill. There is one on iOS 26 and later when the app embeds
    `<bundle id>.WidgetRuntime` (`Extensions/*.appex`), and not for an iPhone app on a Mac or (from iOS 26.1) on
    visionOS. Debug Settings ▸ "Widgets in the runtime extension" (`usesExtension`) puts widgets there whatever the
    server says, only where it exists. Under `extension` nothing falls back to the app: an extension that cannot start
    or is stopped for the session shows the pill; under `disabled` a widget's transport never starts
    (`UnavailableWidgetExtensionChannel`), whoever makes it. The registry's key holds the placement (read once per pass),
    so a change boots each running widget again once under the new one; the bubble lays out again when its last
    main-thread pass's placement is not the current one (`laidOutPlacement`), and an inline result's preview
    (`MessageWidgetPreviewNode`) runs its pass again and checks the gate. `MessageWidgetAvailability.noteChange` always
    posts on a later main-queue turn, so a configuration's settings all land before any bubble lays out (a pass between
    the kill switch and the mode booted widgets in the app). **Telemetry**: while the configuration carries `ios_widgets_isolation_log`, the extension
    path's deaths and verdicts, hangs, held boots, evictions, failed starts and refusals go to the app's log
    (`MessageWidgetIsolationLog.sink`, `Logger` tag "MessageWidget"): a held boot once a hold, refusals as one line a
    reply, the extension's own text cut at 200 UTF-16 units. Tests: `IsolationTests`, `RegistryTests`' flips,
    `ExtensionLogTests`, the harness's `WidgetHarnessIsolationTests`.
  - **The extension's limits, budget and deaths** (`MessageWidgetExtensionSupervisor`, a lock-guarded state machine the
    transports consult on their queues; it never waits). The extension's cores run every slice, quota and window on
    `CLOCK_UPTIME_RAW` (`MessageWidgetCore`'s `cpuClock: .uptime`, `-[WRSession useUptimeClockForCpu]`: the thread's
    CPU clock reads 0 there on a device), and the app's demotion reads a task's round trip as it measured it, the boot's
    claimed exemption capped at that and at two slices in all. **The budget**: every reply carries the extension's
    `phys_footprint` (a close's once its widget is gone and its pages returned; clamped to 2⁴⁰ on arrival, so a forged
    one cannot overflow the sums); a boot goes when the footprint, plus
    8 MB for each admitted boot whose widget has not reported yet and 8 MB for it, fits 28 MB, else it is held (the
    bubble keeps its placeholder) until a close or a report makes room; past 28 MB the off-screen widget seen longest ago
    whose extension widget runs is evicted, one at a time (an eviction that cannot act, or whose widget goes, is over),
    never one on screen. **A death** is the session ending under a request (that widget is the death's
    suspect: the host resends only `ping`, `selfTest` and `open` to a new process) or a reply from another process than
    the widget's; each dead pid counts once, and a new one wakes every widget. A process last heard from before the app
    last became active may have died while it was not: found after, it is counted for nothing and blames no one. An open
    that finds no process that answers (`interrupted`, `timedOut`) is a failed launch, counted as a death is, so an
    extension that cannot start ends in the pill after the third. **A hang** is a task past 5 s
    (`taskTimeout`): the app sends `.exit` (answered on the session's queue; the extension `_exit`s after the reply) and
    pings until another process answers (`exitTimeout`, 3 s); the hung widget is the suspect. Verdicts: innocents reboot
    at once; suspects one at a time, on probation until their first reply (a later death meanwhile is the suspect's
    alone); a suspect a second time is frozen with "The widget stopped the widget runtime"; three deaths in 60 s of
    activity, or an extension that ignored `.exit`, give every widget the pill for the session and launch nothing again; a
    death while the app is inactive blames no one and boots nothing until it is active
    (`MessageWidgetApplicationState.isActiveOnAnyThread`). A death empties the budget. A reboot always runs on a wake of
    the transport's own, never inside the task that found the death. A widget its runtime stopped (or that failed to
    start) is ended for good, its extension widget closed: no death or eviction boots it again. The host never launches
    the extension for a `.close`, an `.exit` or a query. **While held, evicted or dead a
    transport is parked**: it answers every task itself, `.live` (never `.frozen`, which the instance latches with the
    badge), its tiles stay, and it boots again on a wake of its own (`extension-boot`; `extension-evict` closes),
    replaying the boot with the current width, theme, visibility, reduced motion, safe area, state and maximum height and
    the storage as committed, under a new extension widget id with a fresh decoder, drawer and call guard. Tests:
    `ExtensionSupervisorTests`, `ExtensionBudgetTests`, `ExtensionDeathTests` (the in-memory channel's `kill`, `footprint`,
    its replies' pids), the harness's `WidgetRuntimeExtensionTests` on the real extension (DEBUG probes: a widget whose
    source holds `WidgetExtensionService.abortWidgetMarker` or `hangWidgetMarker` aborts or hangs it at a touch;
    `ignoreExitInput` as a self-test makes it ignore `.exit`). Measured on the simulator: 14–19 MB with the harness's
    widgets. **The renderer's process-wide caches outlive every widget** (LiteHTML's fonts with up to 4,096 laid-out
    lines a size and weight, its raster cache): the fork empties them on memory pressure or a second after its last
    container goes, neither of which comes in the extension, where widgets close and open one after another, so they
    grew with every widget it ever laid out (10.8 MB idle to 30 MB with one widget at a time over the corpus). A close
    that leaves the footprint past 9 MB empties them (`WRSession.purgeSharedCaches`, twidget edit 207); the corpus then
    stays at 15–19 MB. **Each widget in the extension holds a share of its 35 MiB** (`WRLimitPolicyExtension`, which the
    extension's cores take: `MessageWidgetCore`'s `cpuClock: .uptime`): canvases of 777,600 pixels together
    (`wr::Limits::extensionShare`: 1080×720, a full-width 240 pt canvas at 3x, the corpus's charts included; past it the widget stops, "Canvas limit
    exceeded", as the app's strict 2048² does) and 4 MiB of decoded images (`CoreTextRenderHost`'s cap; past it an image
    is not decoded), where the app allows 2048² and 24 MiB. A canvas costs the extension about three times its pixels
    (its bitmap, its snapshot, the encoder's copy) and two more while a publish crosses XPC, so one 2048² canvas was far
    past the limit, and two 1024² ones killed it on a device. The equality gate takes the same canvas stop at either max
    as one outcome. **The release check** (`MessageWidgetExtensionReleaseCheck`), through the real extension: (1)
    every document booted (its hold waited out), drawn, run for real frames and timers, tapped on a 3×3 grid, drawn
    again and hidden, eight alive, a sample also in the app for the cost; (2) more 1024²-canvas widgets than the budget
    holds, which must evict and boot again when shown; (3) on a device, a write through a freed block that must end the
    process (`WidgetExtensionProtocol.useAfterFreeWidgetMarker`, hard mode's positive control). It passes with every
    document read and run, one process from first to last (a closing ping included), no death under any request, none
    failed to start, never booted or stopped by the app, evictions made and undone, and the tag fault seen when asked;
    a document its own runtime stopped is reported, not failed. `ExtensionReleaseCheckTests` (the in-memory extension,
    killed or forged) show it can fail; the harness runs it over its corpus (`WidgetExtensionReleaseCheckTests`); a
    DEBUG build runs it at launch over a corpus copied into Documents, with widgets in the app (it shares the
    extension): `xcrun devicectl device copy to --device <udid> --domain-type appDataContainer --domain-identifier
    ph.telegra.Telegraph --source third-party/widget-sandbox/corpus --destination Documents/widget-corpus`, then
    `xcrun devicectl device process launch --console --terminate-existing --device <udid> ph.telegra.Telegraph --
    -widget-extension-release-check` (the `--`: devicectl reads a dash argument before it as its own); the report is
    printed and written to `Documents/widget-release-check.json`. Keep the phone unlocked and its screen on for the ~8
    minutes it takes: a locked screen suspends the app, and the check with it, until the phone is unlocked again. It is
    DEBUG-only: a release candidate is checked with a debug build of its commit.
  - **The app checks every reply again** (`WidgetCallGuard`; the runtime's own checks through `WRPolicy`, widget-sandbox's
    vendored `sdk_policy.h`): a privileged call (`openLink`, `openTelegramLink`, `copyText`, a request or wallet call on
    a press) spends one press the app delivered (a finger's at its release, a mouse's at its down) within 10 s; requests
    and wallet calls pass the request gate as the policy decides on what the app knows, timed at the start of the task
    that made them, as the runtime times them (slack for the XPC trip: 4.5 s for the background interval, 11 s for the
    wallet grant); a hide applies after that task's own calls (the runtime hides in a task of its own behind what it had
    queued), and a background request that could also take a press leaves the press to a call that needs one. Links
    (as the runtime normalised them), request data, a wallet call's JSON and label, copy text, haptics, storage commits
    (4 KB, every byte counted, no key twice) and the selection (runs inside the text, `length + 1` carets, node offsets
    bounded, every coordinate, caret and transform component finite and within 10⁷) keep their shapes, each string checked whole (`WRPolicy` takes its UTF-8 bytes: a NUL
    inside does not end it); a preview passes no call; diagnostics are cut at 8,192 UTF-16 units, above the runtime's own.
    What fails is dropped with an `extension-refused` diagnostic, and a refused request or wallet call is answered to the
    extension at once (failed, a wallet call rejected), since the runtime holds every later one of the widget's until it
    is. A reply with more than one request or wallet call ends the widget (`extension-error`): the runtime's gate keeps one
    in flight until its answer task. `ExtensionGuardTests` plays a forging extension; the equality gate counts the honest
    calls it passes.
  - **The equality gate**, `MessageWidgetCorpusTests`' `TransportEqualityTests`: every corpus document through both
    transports (the in-memory channel, `ExtensionTestSupport.swift`) on one virtual clock
    (`MessageWidgetCore.mediaTimeForTesting`, which a session's timers follow too; a pinned page clock,
    `WidgetCoreSetup.pinnedPageClock`; `cpuClockFactoryForTesting`, a clock per session) gives the same snapshots,
    trees, tiles (with the frame's colours), wakes and storage commits, over a script of 30 frames, 4 finger taps and a
    mouse click, a background poll's interval, hiding, a width, the theme, the safe area, reduced motion, a maximum
    height, a state change and a request's outcome, with every gate of the context open and each request and wallet call
    answered (24 cross the guard, none refused). A tile drawn differently is painted again serially from each side's tree,
    and those must be equal: a draw paints its tiles in parallel, and a tile so drawn was seen to differ from the same
    tree painted serially (the cause is open; the tiles share process-wide caches such as LiteHTML's raster cache). The tree
    dump prints numbers to 6 significant digits (`%g`), so equal dumps are not exactly equal trees; the serial paints are
    the comparison. A pinned clock pins the time origins too (`HostState::rebaseTimeOriginForTesting`, from
    `setMonotonicClockForTesting:` and `pinClockForSelfTest:`): read with the session from the real clocks, they put two
    runs' `performance.now()`, animations, canvases and countdowns milliseconds apart. A difference prints the first tree
    line that differs, with the control's.
- **A hostile message must not crash, freeze or exhaust the app, and its limits are widget-sandbox's, on the widget
  thread's CPU clock** (the user, 2026-10-30: "move closer to the upstream", exact parity; **on JSC, the default engine,
  only where script calls a binding**: a runaway that calls none holds a pool thread for good, which the user accepted
  on 2026-11-18 with JSC's public API; it never stops, so the restart policy never counts it, and its bubble scrolled
  away and back boots it on the other thread: one such message freezes every widget until a relaunch, though main goes
  on; the spec is
  `docs/superpowers/specs/2026-10-29-message-widgets-cpu-clock-limits-design.md`). The values are upstream's
  `LIMIT_DEFAULTS` (`wr::CpuLimits`, `MessageWidgetCpuLimits.product`), in every build and under both limit policies:
  - **a task's slice, 500 ms of CPU.** Every runtime step (an event, a timer, a frame, each boot script and the
    load, a width or theme change's task) runs in one, whatever the JS quota has left (widget-sandbox v0.6.0,
    `CpuBudget::decide`; time a task spends past the quota is a debt, at most one more quota, that holds the next
    deferrable tasks). Past it the widget stops, uncatchably, with upstream's "CPU limit exceeded: more than 500 ms of
    continuous execution (<where>)" (`StopReason::Cpu`). A wall-clock backstop,
    max(10 × slice, 5 s), stops a step whose thread is starved;
  - **the JS quota, 300 ms per 1000 ms window, and the main-thread window, 100 ms per window** (the host's work for
    the widget: its layout queries' time and upstream's modelled cost of its operations, 0.025 ms an op and 0.002 ms a
    canvas command). Past either, deferrable tasks (timers, frames, viewport, resize, theme, bridge) wait apart until
    the retry time, which `nextTimerDeadline` includes; events and taps still run, and the `cpu-throttled` diagnostic
    says so in upstream's words. Our renderer's other flushes are measured but charged to no window: upstream's
    renderer is the browser's (the plan's Task 6 ruling; `EventLoop::endStep` is the one line to revert);
  - **layout queries, 128 per task and 1000 ms of their time** (v0.6.0): past either the widget stops ("Layout query
    limit exceeded: more than 128 layout queries in one <kind> task" / "… blocked the renderer for more than 1000 ms …").
    A query counts as upstream's shim counts its round trips (`Runtime::countQuery`): an answer is cached by its
    question (an element's box metrics, its rect, rects, computed style or one custom property, an SVG method, a point)
    until the next operation, box answers surviving operations that are all box-neutral inline properties; a host
    change drops them all; `getAnimations()` always counts; an element outside the document and `innerWidth` ask
    nothing; `matchMedia` and canvas measuring are native here and count nothing.

  The parse is ours: it runs outside any slice, bounded by gumbo's count limits (`wr::ParseLimits`), and the client
  adds no source-size check of its own (the server bounds the payload, widget-sandbox integration.md). The slice is
  read in QuickJS's interrupt handler, at the stock 10,000 polls, never inside our renderer's scopes (a flush's time is
  not the slice's). **Native code is not interruptible** (the user's call: exact parity): a builtin that does not poll
  (a `trim` of 4 MB, BigInt division, a generic `join` of `{length: 2**40}`) runs to its end, and the stop lands at the
  next poll, so one hostile message can hold one of the pool's two threads for as long as that call takes. Once a stop
  latches on QuickJS nothing is catchable by script (quickjs-ng change 10), so no `try`/`catch` keeps a loop going. A session's
  memory limit is 8 MiB under the strict policy, 64 MiB under compat (`WRSession`, from `wr::Limits`); a memory stop is
  fatal. One core task's drain runs at most 256 steps (`maximumStepsPerTask`) and stops once its steps have spent a
  slice of CPU (`cpuLimitMs`; the step that crosses it runs to its own end), and so does the boot's own loop in
  `WRSession` (the rest of the lifecycle runs on wakes), so a widget that keeps a task runnable leaves the pool thread to
  the others between drains: a chain of follow-ups inherits its root's kind, and a boot's, an event's or a visibility
  change's is never deferred by the JS quota (the final review's I1, the fix wave's I-A); a chain of timers or frames
  is, too. A down whose task the touch's drains do not reach is `.unanswered` (`WRSession.pressDownPending`), as
  when main's wait ends first, never the claim of the press before it (the fix waves' I-B); a widget the drains stopped
  answers none, the bubble's. `getAnimations()` flushes
  as a layout query does (`layoutForQuery`): its time is the query's, it always counts, and past the limits it stops at
  that flush (upstream's is a host query too, `query({q: 'anims'}, false)`, and ends the operations batch as ours does). The CPU
  windows read the host's clock at a step's admission and record the step at its end, as upstream does
  (`EventLoop::quotaNow`). **Script our renderer runs is the widget's**: the
  style-change step settles CSS animations' promises, which reads a `then` a widget may define, so it runs in a
  `Runtime::ScriptScope` (checked against the slice, counted as JS), a width, theme or reduced-motion change's flush
  is a step of its kind that no window defers (`EventLoop::flushForHostChange`: its own slice and operations batch,
  follow-ups of its kind, recorded as a step), and script reaching a poll anywhere else inside a render scope still meets the wall backstop
  (the final review's C1). Where a runaway stops depends on the device and its
  load, as upstream's does: tests use the harness's fake clock (1 ms per interrupt check, the product's slice by
  default; `wr_test::ScopedProductSlices`, `stopAfter`) or, in Swift, a wall-clock-as-CPU fake (`useWallTimeAsCpu`),
  and compare costs on the thread's CPU clock (`wr_test::threadCpuMs`), never by a count. `CpuSliceTests`,
  `CpuQuotaTests`, `StopGuardTests` (the memory limit, the uncatchable stop and the count caps still stop),
  `//third-party/widget-sandbox:CpuBudgetTests` (the vendored `CpuBudget`), `LimitsTests` through the app (runaways
  stopped with upstream's message, on the real clock) and `:WidgetRuntimeNoWorkUnitsScanTests` (the deleted work-unit
  API does not come back) pin it.
  **Corpus check:** `//submodules/TelegramUI/Components/MessageWidget/MessageWidget:MessageWidgetCorpusTests` (size
  large, ~7 min) boots every widget-sandbox corpus file except `attacks` (`out-of-profile` included: the runtime must
  boot what the profile leaves out without stopping), taps a 4×6 grid and runs 1.2 s of timers and frames on the
  product's limits; it fails when an honest widget's largest step passes 125 ms (a quarter of the slice), its JS passes
  75 ms a second while it runs on, or it is throttled. `MessageWidgetTests` runs the `attacks`. Four files are
  exempt: the Hang button (`11-live-scripts/15-pixel-bare`, a runaway, stopped) and the Buggy button (`17-pixel-bare`,
  throws on purpose), per widget-sandbox's README; upstream's throttling demo (`16-pixel-bare`) and
  `12-motion-lab/09-mo-bare` (the grid's 24 taps a second of layout queries pass the main-thread window, as upstream
  charges them), from the throttle checks only. Three are expected stopped by v0.6.0's paint limit once the grid has
  pressed them (`CorpusTests.pastThePaintLimitOnceTapped`: the palette's shadowed chips, the shop's opacity fade, the
  analytics bars' dimming; the runtime record's v0.6.0 note 7). `knownGaps` lists, by message, the uncaught errors that are APIs not
  built yet.
  **Bounds:** the render limits (elements, form controls, `<style>` and text bytes, …) are `WidgetRuntime`'s, in the
  runtime record's "Limits". A message has one widget (registry path `[]`).
- **widget-sandbox v0.3.0's limits are counts, and the strict policy stops a widget past one** (`wr::Limits`,
  `Runtime/Limits.h`; the table with each cap's site is the runtime record's "Limits"). Under `strict`, the default
  (`MessageWidgetLimitPolicy`, passed to `MessageWidgetInstance` and `WRSession`): a text value of 32,768 UTF-16 units,
  48K of document text, an attribute or inline style of 8,192, 10,000 operations per batch (upstream's shim sends a
  flush's difference, so: a node's first insertion 2, a later insertion or removal 1, a move in one batch 1 in all, an
  attribute or a text changed in a batch 1 however often, a property of an inline style that predates the batch 1 each
  (a new style 1 in all), nothing for a node inserted in the same batch or removed from a tree outside the document (a
  fragment's), a sole text replaced by `textContent` 1, a canvas drawn on 1; a batch is a task, a frame, or what a layout query flushes), 400 CSS
  rules and 32 `@keyframes`, canvases of 2048² pixels together, (v0.6.0) 2000 nodes in the document (elements,
  Texts, Comments) and (v0.6.5) 1024 levels of nesting (`<html>` 1, `<body>` 2, each of those nodes a level), both
  counted in one walk when a batch is applied, whatever it changed, before the journal is asked
  (`RenderTree::checkDocumentNodes`), stop the widget (`StopReason::Limit`), its reason upstream's text ("Ops limit
  exceeded: …", "Node limit exceeded: …", "Nesting depth limit exceeded: …"), which
  `WRSession.stopDetail` carries to the badge's dead reason; a stop before the first publish freezes with the badge
  alone, never the pill. A renderer call (`scrollTo`, `scrollBy`, `scroll`, the scroll offsets' setters, pointer
  capture, ResizeObserver's observe and unobserve) is one operation (v0.6.0; nothing scrolls here, the calls change
  nothing else). 4,000 commands to one canvas in a task throw a `RangeError` (10,000 before v0.6.0); 64 timers, 64 live script
  animations (CSS animations are not counted), 4 KB of storage and an 8 MiB heap are the other strict counts, and a
  `data:` image claiming more than 1024² pixels (its header read, `Host/DataImageSize.cpp`) is the placeholder under
  either policy. `compat` keeps the old values and never stops; the stress kit's measure pass and tests of the
  renderer's worst case run under it (`wr_test::ScopedLimits`). The time limits are upstream's too (above).
- **At most 16 heavy boxes, 2 of them with backdrop-filter** (widget-sandbox v0.6.0, `limit.paint-heavy` and
  `limit.paint-backdrop`, strict only). A box is heavy with a blurred box-shadow, a filter, a backdrop-filter or opacity
  below 1 (but a disabled or pressed `<button>`'s: its own dimming), or while an animation of one of them runs. Our
  renderer counts on its computed style (`Render/PaintPolicy`, a port of upstream's `paint-policy.ts` run against its
  fixture; `RenderTree::countPaint` with a `PaintLedger`): at the end of every flush that restyled something (the
  restyled elements' subtrees, what the style-change step's own script changed and what a Text's change restyles
  included), after a theme, width, safe-area or reduced-motion change (every box), and when an animation of the rule
  starts or ends (CSS animations and transitions by their events, script animations while they run, synced while any
  is tracked or still counted); a frame that only moves animated values counts nothing. Only elements in the document
  enter the ledger (removal purges a subtree from it), and a box hidden by `display: none` keeps its running animations' count for when it is
  shown again (ours run on through `display: none`, where a browser cancels and restarts them). Past either the widget stops with upstream's reason
  ("Paint limit exceeded: 17 boxes with shadows, filters or transparency (max 16)" / "… boxes with backdrop-filter
  (max 2)") and the `paint-limit` / `backdrop-limit` diagnostic (`Runtime::stopForPaint`); the frame that passed the
  limit is its frozen frame, drawn without the effects (`WRTree.drawsEffects` false: `LayerTreePainter` draws no
  transparency, a box at opacity 0 not at all, no filter, no backdrop, no blurred shadow and no pseudo-element's
  shadow: twidget edit 119 marks a `::before`'s or an `::after`'s). An `<svg>` is one box here: its shapes have no box
  of their own and count nothing (a divergence). `HeavyBoxTests`, `PaintPolicyTests`,
  `LayerTreePainterTests.testAFrameWithoutEffectsDrawsNone` and `testAFrameWithoutEffectsDrawsNoPseudoElementShadow`.
- **The stress kit** (`MessageWidgetStress`, widget-sandbox `stress/`, CLIENTS.md): the widget harness's `-widget-stress
  measure|production` and DEBUG builds' Debug Settings ▸ "Run widget stress kit (measure)" and "(production)" run its
  127 widgets in a stand-in bubble and write a run file (`run.schema.json`) into the app's Documents (the Debug Settings
  entry shares it). The run files the maintainers ask for come from devices: no debugger, low power mode off, the device
  cool.
- **The master sheet ends in the renderer's UA layer** (widget-sandbox `profile.json` `tables.uaStylesheet`, generated
  into `ProfileTables.inc` with each `:where(X)` written as X and its `@layer tw-ua{…}` kept): root font and colour from
  the theme and text tokens, the body margin as the padding token, defaults for headings, lists, tables, quotes, `pre`,
  links (no underline) and `<button>`. Its `user-select: none` on the root makes text unselectable until the widget
  writes `user-select: text` (D18; profile 1's value sets, `css.values`, hold for every property that has one); such
  text selects in the lifted bubble ("Text selection" below). The bubble passes text tokens from the chat's message text
  (`messageWidgetTheme`: Text Size, line height 1.3, the text bubble's insets as padding), so a Text Size change alone
  is a theme change that lays the widget out again. In the master a `@layer` is an origin above litehtml's own rules
  whatever their specificity, and `revert` skips it (twidget edit 41), as a browser rolls an author layer back to its UA
  sheet; author rules win over all of it. Then comes the host sheet, the spec renderer's root CSS
  (`RenderOptions::hostCSS`, `RenderHost.h`): `html { display: flow-root; position: relative; min-height: 0 } head {
  display: none } body { display: block }`. The layer puts positional rules (`body>:first-child`, `td:last-child`) and a
  fractional line height (1.35) into every document; patching stays cheap and exact because a rule positional in its
  subject alone re-matches only the touched parent's other children, or those of an element whose `::before` or
  `::after` comes or goes, each sheet counting what its pass of a build would (twidget edits 42, 120), and the touched
  parent itself only when it has a `::before` or `::after` whose place such a rule with a type-less subject reads under
  a parent of its tag (edit 124: the layer's `body>:first-child` and `body>:last-child` reach only a `<body>` owner); a
  `::before` or `::after` matched with its owner in place counts the owner's children as a build's pass does (edit 122),
  a subtree inserted under an element whose generated content comes or goes in the commit is matched again (edit 123),
  and an attribute's or a pseudo-class's reach compares an element's `::before` and `::after` with it (edit 125); and
  the layer mirror repaints content moved by a fraction of a pixel rather than framing it (`LayerMirror::moved`). Test
  oracles that build a document beside the env read `env.render().options()` (its root declarations, which the layer's
  `var()`s need), never the construction's.
- **Visible = bubble visible ∧ view in a window ∧ app active.** The list's visibility is geometric (a chat under a
  pushed screen keeps it) and the app stays alive in the background during calls and audio, so the instance also
  follows its view's `didMoveToWindow` and `MessageWidgetApplicationState`, fed by one subscription to
  `applicationBindings.applicationIsActive` (`feedMessageWidgetApplicationState`). Hidden, a widget gets no frames and
  1 Hz timers.
- **Reduce Motion is the system's.** `MessageWidgetInstance` reads `UIAccessibility.isReduceMotionEnabled` when it is
  made and follows `reduceMotionStatusDidChangeNotification`; the runtime answers `prefers-reduced-motion` in `@media`
  and `matchMedia` from it (`WRSession.setReducedMotion:`, set before the boot for the first layout;
  `HostState::setReducedMotion` after it, which reports the lists whose answer flipped).
- **The renderer is twidget's litehtml fork** (Telegram for macOS's renderer, vendored in `third-party/twidget/`).
  `:litehtml_fork` (not `:litehtml`: APFS case collision with `:LiteHTML`) lays out the document `WidgetRuntime`'s
  `RenderTree` builds from its DOM. The ObjC++ `LiteHTML` layer is reused only through `LHHostSupport.h`
  (`LHHostContainer`, one `LHContainer` driven without an `LHDocument`): `WidgetRuntimeIOS`'s `CoreTextRenderHost`
  supplies fonts, text and ImageIO decoding, and `LayerTreePainter` the CoreGraphics drawing. Every local edit is
  numbered in `third-party/twidget/VENDOR.md`. Re-syncing: re-copy from twidget, re-apply VENDOR.md's edits, run both
  suites.
- **Rendering follows Chromium's answers, as widget-sandbox's conformance set encodes them**, held by the harness's
  ratchet. Its one partly is upstream's: a `data:` PNG in `auto/05-colour-backgrounds-b` is corrupt from its sixth row,
  which Chromium leaves transparent and ImageIO draws black. Right-to-left covers `direction`, `dir` (`auto`
  included) and each line's bidi order from our UAX #9 (`WidgetRuntime/Sources/Render/Bidi.cpp`,
  `document_container::bidi_levels`), not floats, absolutely positioned static positions or table columns. A
  `calc()` mixing a percentage with a length is a counted tree in `css_length` (16 bytes) of at most 64 nodes, because
  a cached declaration's one tree is evaluated for every element it styles at every layout. What still differs: the
  runtime record's "Rendering fidelity".
- **Intl's locale data is widget-sandbox's iOS glue, never ICU's formatting API.** The runtime keeps ECMA-402's option
  handling and asks `Host::intl` for everything locale-dependent, with the request upstream's shim sends; the session
  delegate (`MessageWidgetCore`'s `session(_:intl:)`) answers through `WidgetSandboxIntl`
  (`third-party/widget-sandbox/ios/`, Foundation only). App Store review rejects libicucore's
  `unumf_*`/`udat_*`/`ucol_*`/`ubidi_*`: they link, but only what the SDK's `unicode/*.h` declare is public.
  `build-system/Make/ICUImportCheck.py` fails `Make.py build` on any other libicucore import; bidi is our UAX #9
  (`WidgetRuntime/Sources/Render/Bidi.cpp`). **A request's unicode extension keeps only the keywords its constructor
  reads, with values from conservative tables** (`intl::resolveLocale`, ECMA-402 ResolveLocale). Upstream's shim sends
  the tag whole. In its glue, though, an unknown numbering system (`en-u-nu-bogus`) makes Foundation's relative
  formatter trap, crashing the app, and an extension breaks the plural rules (widget-sandbox VENDOR.md). The glue
  applies what is kept on iOS 16 and later. **A glue change or a new table value must keep `WRIntlExtensionTests`
  green**: it runs every call a widget can make with every CLDR numbering system, calendar, hour cycle and collation on
  iOS, and a trap there is the app's crash. The runtime record's Intl section has the protocol and the divergences.
- **Swift reaches the runtime only through `WRSession`**, on the widget's queue, one call at a time. It catches what
  C++ throws, latches `failed` and drops the runtime; every later call answers its empty default. A stop or failure
  after the boot published freezes the widget, and **a frozen widget is a picture**: `WidgetTreeRenderer` keeps its
  last tree and draws the badge over it in CoreGraphics at the bottom LEFT (a captionless widget's bubble draws its
  date pill at the bottom right, over the widget; sdk-v1 §5.7); the height is latched, touches are ignored, and a new
  width clips it rather than reflowing it. A snapshot's width is the layout width (`WidgetTreeRenderer.documentSize`),
  not the content's natural width; its height is the content's, rounded up and clamped to 50…600.
- **Tile rule.** `MessageWidgetView` shows 128 pt tiles whose `contents` are `CGImage`s made by a `.draw` task, each
  `WidgetTreeRenderer.image(rect:scale:)`: `LayerTreePainter` into a bitmap context of its own. Never paint the tree
  inside `CALayer.draw(in:)`: `LHContainer`'s box-shadow code converts offsets through the CTM and assumes an identity
  base CTM, which a layer backing context at 2x/3x lacks (shadows vanish). Tile memory follows the widget's area
  (≤ ~8 MB for 360×600 pt at 3x), whatever the CSS. The view's own layer has transparent 1x1 contents so touches
  arrive on iOS 26/27 (see "iOS 26/27 windows and touch delivery" in the root `CLAUDE.md`).
  A tile paints the whole tree clipped to its rect, on a GCD worker (`concurrentPerform`), whose stack is 512 KB:
  `LayerTreePainter` enters nested layers on an explicit stack, recursing only into a filter drawn with its effects and an
  Isolated layer (the container's callbacks), so a tree 1,024 layers deep paints (`testADepth1024TreePaintsOnASmallStack`);
  a recursion per layer is 576 B or more in a debug build. It opens at most 16 transparency layers at once
  (`kMaxTransparencyLayers`, the runtime's heavy boxes): deeper Groups paint at full opacity, or not at all at 0, since
  an SVG's `<g opacity>` counts nothing against the paint limit and each level inside an `<svg>` composites its whole
  raster. A background's tiles stop at 10,000, and at 10,000 rows (twidget edit 206). **A draw's tiles share one `WREffectStore`** (twidget edit 64):
  each filter and backdrop result is made once per draw, only for the tiles it touches, and the bottom corners'
  colours are read from the drawn tiles (`WidgetTileDrawer.draw`); a store kept past its draw keeps its images. A box
  shadow with a blur past 24 device pixels is one low-resolution raster, whatever its sub-pixel position or rotation
  (edit 65); a smaller one is painted by every tile its ink reaches. On an animated widget, blurred effects are still
  the frame's cost (the runtime record's "Measured", paint cost per frame). **Measure paint cost in the widget
  harness's app process**: the hostless test processes have no Metal device and paint no CSS filter.
- **Every flush after the boot is incremental**: a patch of litehtml's render tree published as mirror operations. The
  runtime builds its litehtml document once, at the boot (`RenderTree::build`), and has no other build: a path that
  cannot patch hands the change to the next (the text and attribute path, the structure path, its walk of the cut), and
  a refusal at the last is an inconsistency that stops the widget with a `render-internal` diagnostic
  (`RenderTree::stopInternally`), as is a report the mirror cannot place (`LayerMirror::Inconsistent`). The fork never
  re-creates its render tree after the boot: a block-level child of a block formatting context inserted or removed is
  linked or unlinked alone (twidget edit 89), and so is a child of an inline context or of an inline (a paragraph's
  text, a `<span>`, a decorated block's `textContent`: edit 95) and a floated or positioned one (edit 96), or restyled
  to another box (shown, hidden, made a flex box, floated or positioned: edits 92, 101; a paragraph's or a `<span>`'s
  child too, a `<span>` shown or made an inline-block: edit 116), a table's row inserted into or removed from a row
  group (the grid made again in place: edit 100) and a row group or a caption into or from a table (edit 113), a block
  context's other children beside an unchanged run of table parts outside a table, whose anonymous table is kept (edit
  112), and a flex container's child inserted, removed or restyled to another box (an anonymous wrapper made or dropped
  with it: edit 102), a run of a block formatting context that changes gets a new anonymous block around its kept pieces
  (edit 109: a span inserted, a block made inline), a child moved within its parent keeps its element, render items and
  layers (edit 110: a list re-sorted by `appendChild`; `RenderTree::flushStructure` keeps its entry), and a block
  container whose children flip its formatting context gets a new item holding its children's items as they were (edit
  106), a restyle, text or structure change inside a `display: none` subtree that no id reaches (an SVG-named element
  bearing one at or above it, or below a restyled element, an element bearing one brought, taken or moved, or an id the
  session changed: an `<svg>` draws by reference only through an id) replaces nothing (edits 97, 117), a restyle that
  changes no box keeps every item (paint, geometry, text metrics, an animation, a background longhand: edits 63, 93; a
  corner radius, whose overflow clip and backdrop the mirror computes again throughout the restyled subtree: edit 104),
  the element's `::before` and `::after` included when they print and match as they did (edit 98), each that does not
  made again and linked alone (edit 114; a counted element's compared once the counter run has printed it: edit 118),
  and so does an attribute only selectors read (a data attribute, `title`, `role`, `aria-*`, `hidden`'s value, …) set,
  changed or removed, which reaches the render only through the rules that match on it and `attr()` (edits 103, 107),
  and a restyle whose refused properties are only the outer box's (`display`, `float`, `position`) when the box comes
  out as it was (edit 108), a `<table>`'s own restyle on those terms (edit 111); under a theme or a custom property
  changed on its declarer, what an element reads through `var()` keeps it only where a kept restyle would (edits 99,
  105), a change inside an `<svg>` changes none (a shape's attributes or style, structure or text there, and the svg's
  own attributes unless they change its box; an `<a>` there, or a `::before` that comes, goes or prints otherwise, still
  replaces: edits 94, 98; the svg is one leaf item that paints what it holds), any other patch replaces the render
  subtree of its nearest boundary in place (edit 74), and the mirror re-places what they bring, a re-placement keeping
  the layers of every render item it keeps (`LayerMirror`'s file comment). A patch's time is the renderer's, never the
  widget's slice (above). `:WidgetRuntimeCorpusIncrementalTests` runs every corpus document and fixture (one build each,
  no inconsistency), and the randomized oracles (`testRandomEditsMatchARebuild`, `testOpsMatchAFreshMirror`) fail on any
  flush that builds or stops the widget. A fork predicate's refusal names its reason (twidget edit 76). A patch equals a
  fresh build in its style bytes too (what the session removed charges nothing at the commit, twidget edit 121; the
  runtime oracles' totals, `totalsMismatch`, compare them), and the elements it restyled reach the style-change step
  (CSS transitions) as a build's elements do. A patch near a cap cuts where a fresh build would: both hand the caps out
  in one order, counting only what renders (the runtime record's "A patch cuts where a build cuts").
- **The runtime opens nothing; the app asks Telegram's server for a widget in exactly two ways** (widget-sandbox v0.2;
  the user's decision, `docs/superpowers/specs/2026-10-26-message-widgets-v0.2-design.md` §4.A). Both requests go only
  to Telegram's server, carry only the bot's data and never a URL, and `openLink` always prompts.
  - **`messages.getBotWidgetQueryAnswer`** answers a widget's `TelegramWidget.request`, and (v0.5.0) reports a wallet
    call's outcome to the bot (the wallet below; its query type says which). The runtime's request gate (the
    vendored policy's `RequestGate`, `HostState::decideRequest`) admits it only in these cases:
    - on a tap, where the message's server flags say `can_query`;
    - without a tap, in the bot's private chat when the server sets `background_query`: one when the widget appears on
      screen, then at most one per 5 s while it stays visible. **One made while the widget is off screen waits for it to
      appear** (widget-sandbox v0.3.0, the gate's `Held`): it keeps its data and the in-flight slot and is sent from the
      task that shows the widget (`HostState`'s `setVisible(true)` → `RequestGate::show` →
      `TelegramWidget::sendHeldRequest`); a widget destroyed first sends nothing.

    One request is in flight at a time.
  - **`messages.getWidgetPublicData`** is polled for a widget on screen that has a `widget_id` and has called
    `watchPublicData()`: one message per `widget_id`, at the period the server returns.
  - **One way out.** Widget JS reaches native code only through the generated bindings, none of which resolves a URL.
    The only way out is the bridge (`MessageWidgetCore.bridge`):
    - `openLink` behind its prompt, `openTelegramLink` as a link in the message's text opens (below), one per tap;
    - `request`;
    - a wallet call (v0.5.0), on a tap or the gate's grant;
    - `copyText`, on a tap;
    - `watchPublicData`;
    - haptics.

    A preview (an inline result not sent yet) posts only `ready`. SDK v1 has no `sendMessage` (sdk-v1 §2.10).
  - **Loads.** Profile 1 decides the renderer's copy first (below): its hooks drop a remote `url()` declaration and an
    `@import` before any load is asked for, and `scanAttributes` turns a refused `<img src>` into the 48 px
    placeholder. An image's state is a browser's (widget-sandbox v0.2.3):
    - from a `src` change until its `load` or `error` fires from a task, it is pending: not complete, no natural size,
      drawn as nothing on a canvas, `null` from `createPattern`;
    - a newer `src` replaces the pending event;
    - a script's image loads before it is inserted, and a parsed one a script takes out before the window's load
      still loads; one of a `<template>`'s contents loads once moved into the document;
    - `width` / `height` are the rendered content size while the image is rendered (a layout query; while pending, 0
      for a dimension the CSS leaves auto), else the attribute, else the natural size;
    - at the window's load, an image whose `src` a handler changes fires once, for its new `src`.

    Behind it the runtime's litehtml container, `WidgetContainer`, is the boundary: it accepts only
    `data:` images of the profile's types (PNG, JPEG, GIF, WebP) and the placeholder, and refuses and counts every
    other load (`WRSession.refusedLoads`). `CoreTextRenderHost` decodes those under the image policy
    (`LHHostContainer::createImage`: ImageIO's sniffing, ≤ 4096 px a side and 16 Mpx; the placeholder, the one SVG it
    is handed, through `LHCreateSVGImage`) and keeps at most 24 MiB of decoded pixels alive per session
    (`kMaxDecodedImageBytes`): an image whose raster would pass what is left is refused before it is drawn
    (`createImage`'s `maxPixelBytes`). The app installs no script loader, so every external `src` is `script-skipped`.
  - **The runtime itself.** Nothing in `WidgetRuntime` may open a URL, a file or a socket
    (`:WidgetRuntimeNoIOScanTests`, a text scan); `InstanceTests.testAttackCorpusRequestsNothing` drives the attack
    pages under a recording `URLProtocol` and requires no request.
  - **The prompt.** A widget's `openLink` (≤ 4 KB) asks "Open link?" in the chat whatever the URL: the bubble passes no
    `message:` (a verified author skips the prompt) and sets `OpenUrl.forceConcealed` (`parseUrl` clears `concealed`
    for t.me, Telegram's other hosts and `tel:`). `ChatController`, `PeerInfoScreen` and the admin log
    (`ChatRecentActionsControllerNode`, which otherwise never asks) honour the flag, and `ChatController`'s
    link-options preview (`performOpenURL`, which fetches a preview of the URL) ignores such a link; the other
    `ChatControllerInteraction`s open nothing or show list items, not bubbles. A new opener of `OpenUrl` must honour
    it too. **`openTelegramLink` has no prompt of its own** (widget-sandbox v0.3.0): the bubble opens it as the message's
    own t.me link (`controllerInteraction.openUrl(OpenUrl(url:, concealed: false, message: item.message))`), so the
    chat's handling of t.me links decides, as for a link in the message's text; the runtime admits only t.me,
    telegram.me and telegram.dog URLs there (`Links.cpp`). `WidgetHarnessLinkTests` (`Fixtures/open-telegram-link.html`).
- **The message's context and state** (widget-sandbox v0.2). The bubble hands the registry the message's context
  (`messageWidgetContext`, `MessageWidgetMessageContextBuilder.swift`: the media's `isCopy` / `canQuery` /
  `backgroundQuery` as the server set them, the chat's type, the account as `viewer`) and its state (the media's
  `chatData` / `publicData`) on every main-thread pass. The context is part of the registry's key, so a context that
  changes (the server's flags on an edit) re-boots the widget; the state never is: a new state reaches the running
  widget through `setState` (its `chatDataChanged` / `publicDataChanged` events), never a re-boot, so a bot's edit
  keeps the widget's own state. The rules:
  - **The chat type is the peer's, mapped as upstream's.** `.user` and secret chats are `private`, a legacy group
    `group`, a channel `supergroup` or `channel` by its info; a chat with no peer has none.
  - **The viewer is the account's user, or id-only.** The chat history's first transition waits for
    `associatedData.accountPeer` (`ChatHistoryListNode` combines it in), so its passes have it. A list that passes none
    gets an id-only viewer (`item.context.account.peerId`), which the policy accepts. The viewer is part of the
    context, hence of the key, so a change to the account's own name, username or Premium restarts every widget on
    screen once.
  - **No network marker** (the user, 2026-10-29: "remove the network access icon/pill next to the date from all widgets
    even if they access network"; a recorded divergence from sdk-v1 §5.11). No widget shows one, `can_query` or not,
    and nothing in the widget area is the bubble's but the date and the corner box around it (the time over the widget,
    above; `testNoNetworkMarkerEvenWithCanQuery`).
  - **`copyText` copies only where the widget's text selection may** (the same `copyAllowed`: the chat's
    `isCopyProtectionEnabled`, the message's `isCopyProtected()`, verification codes excepted), and always says what
    it copied (`displayUndo(.copy(text:))`), so a widget cannot show one text and copy another unnoticed. Where copying
    is forbidden nothing reaches the pasteboard and the chat's own copy-protection notice shows instead.

  `WidgetHarnessStateTests` (Tier 1, `Fixtures/widget-state.html`) covers the state, an edit, the absent marker and the
  copy.
- **A request reaches the bot from the bubble** (W2). The bubble sends each admitted `request` through
  `MessageWidgetNetwork.requestAnswer`, whose default is `engine.messages.requestBotWidgetQueryAnswer`.
  `MessageWidgetRequests` holds each on a disposable of its own until its outcome reaches the widget. The rules:
  - **Exactly one outcome.** The engine's call maps the server's errors as the tag says (`WIDGET_RESPONSE_TIMEOUT` a
    timeout, `FLOOD_WAIT_*` a rate limit, anything else a failure) and fails a request still unanswered after 30 s.
  - **Flood waits are not waited out** (`automaticFloodWait: false`). Otherwise a short one would be waited out
    silently and the guard would fire first.
  - **A local message never reaches the server.** Its request fails at once (the DEBUG insertion's posts).
  - **Requests in flight are cancelled** when the node shows another message (its widget is destroyed) and with the
    node. A late answer reaches nothing, since a destroyed instance ignores `completeRequest`.
  - **The harness replaces the seam** (`WidgetHarnessNetworkTests`, `Fixtures/widget-request.html`). The engine's call
    is pinned in TelegramCore (`WidgetQueryRequestTests`), and the cancellation in `MessageWidgetRequestsTests`.

- **The wallet** (widget-sandbox v0.5.0, sdk-v1 §2.18, §5.13; the user's decisions of 2026-10-30 and 2026-10-31; the plan
  `docs/superpowers/plans/2026-10-30-message-widgets-v0.5.0.md`, its ledger's rulings). A widget pays
  (`TelegramWidget.wallet.sendTransaction`, TON Connect's transaction) or signs (`wallet.signData`, TON Connect's
  payload) through Gram Wallet, and `request(data, { wallet: true })` gives its bot the user's wallet card. The rules:
  - **Who has it.** The context's `wallet` (`MessageWidgetWalletAvailability`, per account and per owner, set by
    `AccountContextImpl`, whose release clears only its own answer: an older context of the account released after a
    newer one answered leaves the newer answer) is
    the app configuration's `wallet_available` ∧ a wallet context (the main app) ∧ a wallet this device can sign for
    (`WalletContext.widgetWalletReady`). The last is the user's call and a divergence from §5.13: without a signing
    wallet here `TelegramWidget.wallet` is null, so a widget never makes the server create a wallet. The context is
    part of a widget's key: the wallet set up or removed re-boots the widgets on screen once (the bubble's availability
    observer compares `laidOutWallet`; `testTheWalletSetUpReachesAWidgetOnScreen`).
  - **The runtime** checks every argument as upstream's shim does and runs the gate's grant (the runtime record's "The
    wallet"); a call that passes is `BridgeCall.wallet` with the checked TON Connect JSON
    (`MessageWidgetWalletCall`), answered through `completeRequest` with `.rejected` / `.badRequest` among the outcomes.
  - **The bot of the message** asks (`messageWidgetBot`): the via bot, else the author if a bot, else a forward's
    original author if a bot; none, `FAILED`. Its avatar, name and `@username` are the window's header; its id the
    signature's domain `bot<bot_id>`. Nothing the widget says reaches the window. **A channel post a bot sent names no
    bot** (its author is the channel, and the media carries no bot id), so its wallet calls are `FAILED` with no window:
    an open question for the maintainer (the bot's id on `messageMediaWidget`).
  - **The window is the TON Connect one** (`WalletTransferScreen` through `makeWalletTransferScreen`, pushed on the
    chat's navigation): `requester` puts the bot's avatar in its header and names it under the title
    (`WalletRequesterLineComponent`: the name on one line, shortened with an ellipsis to what `· @username` leaves it;
    when that is not even a few letters, `@username` alone, shortened in the middle only when even it does not fit, so
    its `…_bot` end stays; the name in the secondary colour, the username in the accent, so a long name, or one that
    reads like another username, neither pushes the real one off nor looks like it; the request's `domain` is
    `@username`, or the name when there is none), and `ignoresTouchesFor` (0.8 s, `MessageWidgetWalletWindow.ignoresTouchesFor`: counted from the
    push, the sheet's 0.22 s slide-in leaves about 0.58 s once it is in place, within §5.13's 0.5–1 s; measured on the
    iOS 27 simulator with Debug Settings ▸ "Show widget wallet window", which also showed the shield taking a Confirm tap
    and a dim tap on iOS 27) lays a clear shield over the
    whole window that swallows every touch, so the second tap of a double tap over the widget neither confirms nor
    reaches the chat behind the sheet (switching the window's interaction off would let it fall through). A dApp's window
    passes neither. Binary and cell payloads show its warning. **The window holds its call**
    (`MessageWidgetWalletWindowLifetime`, an associated object of the screen): a window that goes any way but its own
    buttons (an account switch, a navigation stack replaced) ends its call as declined, freeing the one-window flag and
    the widget's gate; once Confirm has begun it ends nothing, the send's own outcome does.
  - **A transaction goes out the wallet's own way** (the user: `wallet.sendTransfer`): `WalletContext.prepareWidgetTransaction`
    checks it against the wallet as a TON Connect wallet would, emulates it (`previewSend`) and registers a prepared
    transfer of all its messages (no gasless); `submitWidgetTransaction` sends it with `submitTransfer`, and the bot's
    query carries the server's message hash (`updateSentWalletTransaction`), never a local one, with the device's
    wallet that sent it (`userWallet`: address, balance, and since v0.6.0 its public key and StateInit, as a
    signature's: with the wallet's backup off it can be another wallet than the profile's card). The hash goes as the
    wallet's API returns it; sdk-v1 §5.13 says 64 hex digits while the Android team reports the server takes base64
    only (upstream's known issue, to settle with the server). A signature is the TON
    Connect signing path's, for `bot<bot_id>`, and the query carries TON Connect's `SignDataResponse` with the card's
    public key and StateInit (`userWallet.state_init`).
  - **Outcomes:** a decline (or a cancelled passcode) `REJECTED`; the wallet's refusal before the window (expiry, another
    network or sender, a testnet or malformed destination, cells) `BAD_REQUEST` with no window. An emulation whose trace
    failed or did not finish opens the window with its warning, as a dApp's does. **A short balance offers the top-up**
    (§5.13; the user, 2026-10-31): the engine's preview refuses a transaction the balance cannot cover with its fees, so
    no window can show it (a dApp gets only a generic alert); `MessageWidgetWalletWindow.offerTopUp` shows the wallet's
    "Not Enough Grams" alert over the chat, whose Top Up pushes the wallet's receive screen, and the call is
    `BAD_REQUEST` at once (`WidgetWalletFailure.insufficientBalance`), so the user pays again with a new tap. After the
    confirmation a short balance does the same, only an expiry is still `BAD_REQUEST`, anything else `FAILED`, the
    window closed first so it shows no alert of its own. The query's own failures map as a request's. **A send whose server reply is lost** (`.submissionUnknown`: the transfer accepted
    with no `sentTransfer`) answers `FAILED` and asks the bot nothing, though the transfer may resolve later: §2.18's
    "may have been sent", which the bot settles from the chain by the card's address; reporting it once the wallet
    resolves it is a follow-up.
  - **The coordinator holds the call, not the bubble** (`MessageWidgetWalletCalls`): the bot's query that reports a
    payment is never cancelled with the bubble (`MessageWidgetRequests.cancelAll`), so money that moved always reaches
    the bot; a late answer reaches nothing. One wallet window at a time in the app: a call while one is up is
    `REJECTED`.
  - **Seams:** `MessageWidgetWallet.perform` (the window and the wallet; the harness's mock wallet) and
    `MessageWidgetNetwork.requestAnswer`, which takes the query type. `MessageWidgetWalletCallsTests` (the coordinator),
    `WalletWidgetCallsTests` (the wallet's pure parts), `WidgetHarnessWalletTests` (Tier 1, `Fixtures/wallet/pay.html`)
    and the runtime's `WalletTests` pin it; the window's look and its touch delay are checked on a device or the
    simulator, not by a test.
- **A shared widget's state is polled while it watches on screen** (W2; design §4 calls 3–4, upstream integration.md).
  The bubble subscribes to `MessageWidgetNetwork.pollPublicData` (default `engine.messages.pollWidgetPublicData`)
  exactly while all of these hold:
  - its message is a cloud message with a `widgetId`;
  - the widget's `MessageWidgetInstance.wantsPublicDataPolling` is true: it watches and is effectively visible, so not
    off screen, out of the window (a pushed screen) or with the app in the background.

  `onPublicDataPollingChange` (delivered on a later main-queue turn, as `onBridge` is, so never inside the layout pass
  before the bubble takes its item) and each applied item re-evaluate the subscription. TelegramCore's
  `WidgetPublicDataPolling` (held by `AccountViewTracker`; timing in the pure `WidgetPublicDataPollingState`):
  - polls one carrier per widget id: the first poll at once, with the hash of the state the message carries
    (`public_data_hash`, 2026-10-27 schema) or 0, then after each answer's period (5–3600 s), 30 s after a failure;
  - writes a new state into the stored widget of every registered message, so the bubble hands it to the widget through
    `setState` as any edit does, and records it as the message's edit (`recordMessageEdit`), so a history fill in
    flight does not write the older state back;
  - **never writes over a message's own state on registration.** Hashes are not ordered, so a message whose hash
    disagrees with the id's may carry the newer state. The disagreement owes a full poll (hash 0): at once, or after
    the poll in flight if that one answers "not modified", or when a widget comes back on screen while it is still
    owed. Its answer is written to every registration, and no message's hash is adopted until it goes. Only a message without a hash (stored before the 2026-10-27 schema) gets
    the id's latest state at once;
  - makes a widget back on screen within its id's period wait for the next poll.

  Pinned by `WidgetPublicDataPolling*Tests` (TelegramCore), `StateTests.testPollingInterestFollowsVisibilityAndWatching`
  and `WidgetHarnessNetworkTests` (`Fixtures/widget-watch.html`).
- **Forwards** (W2; design §4 calls 8, 10; tgw-format.md "a forward is a copy", "never forwarded without its author").
  - **The echo is the copy the server will make.** A forward's local echo, and the forward preview, show the widget as
    `TelegramMediaWidget.forwardedCopy()`: `isCopy`, no `canQuery`, no `backgroundQuery`, no chat state, its shared
    state and widget id kept (`EnqueueMessage`'s `forwardedMediaForLocalEcho`). Without this the echo of an original
    booted as a non-copy with the source's queries and chat state. The server's message brings its own flags (a live
    copy's `can_query` depends on `fwd_allow_queries`, which the client cannot see); the context changes, so the widget
    restarts once.
  - **The sender's header stays under "hide sender names"**, as for dice: the echo (`forwardKeepsSenderHeader`), the
    preview (`ChatControllerNode`), and the option itself is not offered for a selection of widgets and dice
    (`chatForwardOptions`, `PeerSelectionControllerNode`). The send path keeps the echo's header, so dropping it there
    would lose it until a refetch.
- **An inline result that is a widget is a preview** (W3; sdk-v1 §2.16, design §5 W3; the row shape is the user's,
  2026-10-27).
  - **The result.** `botInlineMessageWidget` parses to `ChatContextResultMessage.widget`: the widget with the result's
    state and no flags (a result is not a message), and its text. Sending it enqueues the widget as the echo's media
    (no queries). The server's message replaces the echo with its own flags, so the widget restarts once. A secret chat
    cannot carry a widget: the result sends its text alone, or nothing.
  - **The preview.** `MessageWidgetPreviewNode` (the bubble's module) runs the widget as a preview:
    - a registry of its own, keyed by the result: another result is another widget;
    - context `isPreview`, so no viewer and no chat type;
    - no storage and no bridge;
    - no touches: the node takes none, so a tap selects the result;
    - the app's language and stopped label, as the sent bubble has;
    - a widget only while on screen: the list's preload rows run none, a row leaving the screen stops its own, and a
      row shown again boots afresh, so a fling through many widget results runs only the visible ones. On screen is
      anywhere in the panel but behind the keyboard: in the room above the vertical list's first result (its top
      inset), which rows scroll up into, and under the input panel's glass (the user, 2026-10-29), which rows show
      through. The list is CoreList, whose visible rect counts its insets as visible; `visibleRectInsets` ends it at
      `ChatInputContextPanelNode.coveredBottomInset`, the part of the panel's bottom inset the keyboard (or the chat's
      own input, else the home indicator's strip) covers, which the chat sets before each layout. A row wholly inside
      the home indicator's strip with no keyboard up does not run. `ListViewItemCoreListHostTests` (the band, and
      `ListViewImpl`'s visibility formula on the hosted node), CoreList's `VisibleRectNotificationTests`;
    - a late snapshot (a boot past the pass's wait, a new height, a failure) re-runs its pass on a later main-queue
      turn, as the bubble's relayout does, so a late boot is not left at the 160 pt placeholder;
    - a widget that failed to start is remembered and never booted again for that result, when the failure lands
      while the row is on screen (a slow parse failing after the row left is parsed again on the next show).
  - **The vertical list.** A row with the result's title and the widget at its sent bubble's width and its own height,
    scaled down past `MessageWidgetPreviewLayout.maximumListHeight` (240 pt). The panel keeps each reported height, by
    result id, and re-lays that row out from it with no animation; a row scrolled out and back in is a new view, whose
    widget starts at that height. Ids are the bot's own, so the heights are dropped when results come from another
    bot (the panel stays for any list-presented results). A fixed height reports nothing. The list is CoreList with the
    chat's render-server scrolling (`.keyframe`, the user's call of 2026-10-29), its rows the `ListViewItem`s they were
    (`ListViewItemCoreListHost`: the item's own node, `ListViewImpl`'s tap highlight and selection), a short list
    stacked above the input panel (`stacksFromBottom`).
  - **The gallery strip.** A cell the size of an image result's widest crop, with the widget fitted inside and no peek.
  - **Layout off main.** The gallery strip lays out off main (the vertical list on main, in CoreList's pass), so a row's
    layout uses only the anchors and the height passed in, and the widget boots in the item's apply. A height report arrives one main-queue turn after the pass, never inside
    a list's apply.
  - **Elsewhere.** With the kill switch engaged, a widget result draws as any other result.
  - **The Mini App share preview** (`WebAppMessagePreviewScreen`) draws the message the result sends, in the chat's
    widget bubble with its text and buttons. The bubble runs any widget under `ChatPresentationData.isPreview` as a
    preview: context `MessageWidgetContext(isPreview: true)` (the runtime lets it post only `ready`, gives it no input
    and an empty storage it never keeps), no storage sink and no height cache, since every standalone preview message
    has the same made-up id. A taller widget is cut off at `MessageWidgetPreviewLayout.maximumBubbleHeight` (240 pt),
    never scaled (the user's call): the limit is the widget's `maximumHeight` too, so its document ends at the cut
    (`bubbleHeightLimit`, `testAStandalonePreviewCutsATallWidgetOffAt240`). Its standalone item is outside any list, so
    it marks its message node visible itself and passes `makeChatMessagePreviewItem(requestUpdate:)`, which the
    bubble's `requestMessageUpdate` (a new height) reaches; the screen then lays the preview out again (a version bump
    makes the item unequal) and the sheet follows its content's size (`followContentSizeChanges`). With the kill switch
    engaged the bubble shows the pill.
  - **Tests.** Pinned by `ChatContextResultWidgetTests` (TelegramCore), `MessageWidgetPreviewLayoutTests` and
    `WidgetHarnessPreviewTests` (`Fixtures/preview/widget-preview.html`). The two panels live in TelegramUI, which has no
    test target.
- **A widget's storage is in its message's derived data** (`DerivedDataMessageAttribute["widgetStorage"]`,
  `MessageWidgetStorage`; by user decision), so it goes with the message, the chat and the account by itself. Three
  traps: an area with no entries is written as one, never removed, because Postbox's attribute merge re-appends a
  `DerivedDataMessageAttribute` an update leaves out; the area is one flat `[String]` (keys and values alternating),
  because Postbox's Codable adapter has no nested containers and an array of arrays traps when decoded; and the key
  must not be `"widget"`, which development builds used for widget sources in another shape. Writes never come from
  the admin log (synthetic ids that can name a real message) or a preview (`messageWidgetStoragePersists`); their
  areas are kept in memory under keys of their own (`Key.persists`) so they never become a real message's starting
  state. A widget keeps the commit sink it was made with, so a recycled node cannot store its areas under the next
  message; the sink is per stable id and follows the message's id, because a sent or forwarded message renders under
  its local id first and its widget keeps running when the cloud id replaces it.
- **The runtime is `WidgetRuntime`**: a C++ DOM over a JavaScript engine (nodes are the engine's objects, bindings
  generated from WebIDL by `build-system/WidgetIDL`), parsed by our gumbo fork (`third-party/gumbo`, changes 1–13),
  rendered by feeding litehtml the DOM and published as a `LayerTree`, plain data that outlives its document and the
  runtime. `MessageWidgetCore` drives it inside the widget's tasks. What SDK v1 still needs (the release checks, V6)
  is in the client spec's milestones. Its sharpest facts:
  - **The engine is replaceable, and QuickJS stays in its backend.** The runtime reaches its engine only through the
    engine layer, `WidgetRuntime/Sources/Engine/` (`Cx` and the value API, `Value`/`Local`/`Held`/`Root`, the
    `MemoryAccount`, the runtime's own `String` and name table, `EngineHooks`); our QuickJS fork is the backend every
    widget runs on, `Sources/Engine/QuickJS/` (Bazel: `WidgetRuntimeQuickJS`, the only target that depends on
    quickjs-ng), and JavaScriptCore the second, `Sources/Engine/JSC/`, compiled into every build Make.py makes,
    the uploaded ones too (`--define=wr_engine_jsc=1`: JSC ships, the user's decision of 2026-11-17), **on public API
    only** (the user, 2026-11-18: no execution time limit, no rejection callback; `build-system/Make/JSCImportCheck.py`
    fails a release build importing anything the SDK's JavaScriptCore headers do not declare),
    each by `EngineKind` (`Engines.cpp`); its differences are `WidgetRuntime/Tests/JSC/Expectations.md`. **Which engine a widget
    runs** (`MessageWidgetEngine`, any thread): in the app, JSC by default (the user, 2026-11-17), QuickJS when the app
    configuration's `ios_widgets_engine` is `quickjs` for any live account (the server's override, so a rollback takes
    effect; `jsc`, absent or unknown is the default) or Debug Settings ▸ "Widget engine" says QuickJS, and nothing else
    changes it (the user): a widget on JSC where JSC cannot run (`WRSession.jscAvailable`: a build without it, or a debug
    build without its test-only private function) fails to start, never runs QuickJS instead. Isolation decides first:
    the extension always runs QuickJS (`ExtensionWidget` passes it whatever the setup says). The registry's key holds
    the engine with the placement, so a flip re-boots each widget in the app once on the new engine and leaves those in
    the extension alone; the bubble lays out again when its last pass's engine is not the current one (`laidOutEngine`).
    `WidgetCoreSetup.engine` carries it to the core and `WRSession`'s `engine:`; a widget's stop and an in-app widget's
    failed start reach the isolation log with it. Each account's vote comes from the one builder its tests use too
    (`MessageWidgetAppConfiguration.Switches(lookup:)`). **On JSC a stop is cooperative and rejections are untracked**:
    the runtime's check runs only at a binding call, a native job or an entry's return, so a runaway that calls no
    binding (`for (;;) {}`) is never stopped and holds its pool thread for good, and `unhandledrejection` never fires
    (the runtime record's "The JSC backend"; `WidgetRuntime/Tests/JSC/Expectations.md`). A test whose widget runs away
    so pins QuickJS (`MessageWidgetTestCase.runsOnQuickJS`; the corpus and attack scans skip such files on JSC). Tests:
    `EngineTests`, `WRSessionJSCTests` (every session case on JSC, a collection's lifetime among them) and the matrix,
    all manual:
    `WidgetRuntimeIOS:WidgetRuntimeIOSTests_iOS<version>` for each installed iOS from 18.6,
    `MessageWidget:MessageWidgetCorpusTests_JSC` (the corpus check on JSC, iOS 27.0: `WR_TEST_ENGINE=jsc`, budgets
    printed, D12) and `MessageWidgetCorpusBootTests_JSC_iOS<version>` (its boot on the others). `build-system/Make/QuickJSImportCheck.py` fails, on every `Make.py build` and `test`,
    any file under `MessageWidget/` outside `Sources/Engine/QuickJS/` and `Tests/QuickJS/` that includes QuickJS or
    names its API (`JS_*`, `JSValue`, `qjs::`, …), with no allowlist; JavaScriptCore is held to `Sources/Engine/JSC/`
    the same way. New runtime code and tests use `Cx`; the runtime record's "The engine layer" has the rest.
  - **gumbo's reconstruction re-clones attribute values**, so parse memory is bounded by attribute *bytes* (8 MiB);
    counting attributes alone lets a 256 KB document peak at 486 MB.
  - **A stop is final.** A CPU or layout-query stop, a count cap, out-of-memory or an internal failure latches the
    runtime; an allocation
    refused at the memory limit latches it inside QuickJS's allocator (fork change 9). From then on nothing is
    catchable by script, every poll site throws (fork change 10), and no step calls into JS, because QuickJS cannot
    drop queued jobs.
  - **Profile 1 is enforced on the renderer's copy, never on the DOM**: the DOM keeps what the widget wrote, while
    litehtml gets elements as `markup::renderTagFor` decides (kept, an inert span or div with `data-tg-tag`, or
    dropped with its subtree), attributes as `markup::renderAttribute` decides in `scanAttributes` (an external
    `a[href]` becomes `#` plus `data-tg-link`; a tap still reads the DOM's href), CSS through twidget edit 29's hooks
    answered by `css::policy` (keep, augment, rewrite or drop; `CSS.supports` agrees), images by one predicate
    (`imageSourceKept`) in layout and the DOM, and the strict text and node budgets in tree order. Each rule is one
    decision that the build, the patches and the render input read alike. litehtml's master, UA and host sheets are
    parsed once per process and cached, so the hooks pass them through whole (`trusted_styles`); every cache is keyed
    on the container's `sanitizer_key`. **Hooks are pure functions of their text and post no diagnostics** (litehtml
    caches their answers by text). There is no focus (`focus()` is a no-op). Record and divergences: the runtime doc's
    "Profile enforcement (V4)".
  - **The flush is atomic**, and the first one is in `boot`, after the parse and before any script, so a first script
    that never ends still leaves the parsed markup laid out. Its only script is the style-change step's (a `then` a
    widget defined, read as animations' promises settle), run in the step's slice (above).
- **Lifetime.** A widget lives as long as its bubble shows the same message (`MessageWidgetRegistry`, keyed by path +
  source + the message context + where it runs, never its state; a new message stable id destroys it; a widget that failed to start
  is remembered, not re-booted). Height changes ride the layout (`reportedHeight`, then the height cache) and
  `requestMessageUpdate`.
- **Touches** follow widget-sandbox's shared gesture policy (sdk-v1 §5.5; the C++ copy, `twidget/gesture_policy.h`
  in `third-party/widget-sandbox/gesture/`, whose `claimOf` and `GestureArbiter` the runtime runs, thresholds included:
  slop 10 px, hold 500 ms, double tap 300 ms / 40 px, a 20 px leading strip). **Every tap and double tap over a live
  widget is the widget's**, on every element: `tapActionAtPoint` answers `.ignore`, so the bubble's tap recognizer fails
  at the down, and the quick reaction stays outside the widget (the caption, the time); the runtime sends `dblclick`
  after the second click. **A hold is by touch-action**: a press whose target or an ancestor up to `<html>` is
  `touch-action: none` claims it (`MessageWidgetPress.hold`): `hasLongTapAction` keeps the bubble's context gesture
  off, and the runtime sends `contextmenu` at 500 ms. Any other press's hold is the message's menu, at the chat's own
  timing (`ContextGesture`, not the policy's 500 ms: the user, "it should be as it is now"), and the menu taking the
  bubble (`willUpdateIsExtractedToContextPreview(true)`) ends the widget's touch with `pointercancel`
  (`MessageWidgetView.cancelTouches`); a press held 500 ms within the slop makes no click either way. A press starting
  in the widget's leading 20 pt claims nothing, whatever its touch-action. `takesTaps` (`TapState::takesTaps`: a
  listener on the press's path, the document's and the window's included, activation behaviour outside a disabled
  control, or a drag claim) now decides only whether the widget's recognizer recognizes at the touch's end, which fails
  the chat's own taps waiting on it (the keyboard's dismissal). The context gesture asks only at the touch's down,
  before the widget's recognizer has the touch, and UIKit decides which of the touch's recognizers hears it first: a
  question that finds no press starts it there and the recognizer adopts it (`MessageWidgetView.pressClaimsHold`,
  `MessageWidgetTouchRecognizer.pressAnswerOrBegin`), and while the touch is down its press answers wherever the
  question comes from (the press animation scales the bubble, so a held finger's point drifts). **The widget view takes touches
  through `MessageWidgetTouchRecognizer`, never `touchesEnded`:** a recognizer above the bubble recognizes every tap
  and cancels the touched view's touches, so a view-level widget sees began → cancelled and never clicks. The
  recognizer cannot be prevented by a tap, can be by a pan, and recognizes on the touch's end. A tap makes no `click`
  on or inside a disabled form control, as in browsers. **A finger's `pointerdown` is no gesture** (widget-sandbox
  v0.3.0's finger rule): a touch's or a pen's down carries no activation, so a link, request, copy or haptic from its
  handlers is refused; the gesture counts from the release (`pointerup`, `click`). A mouse's `pointerdown` still carries
  it (`Taps.cpp`, its `PressScope`). **A `contextmenu` carries none**, a finger's claimed hold or a mouse's secondary
  click (upstream numbers gestures for clicks, presses and releases only, and a call carries its own event's), so no
  link, copy or request comes from a hold before the finger lifts (`ActivationTests.testAContextMenuIsNoGesture`).
- **iPad pointers** (a trackpad or mouse: the user, "we should include it if possible for iPads with a trackpad"). A
  `UITouch` of type `.indirectPointer` presses as the policy's mouse (`MessageWidgetPointerKind`: `pointerType:
  'mouse'`, `mousedown`/`mouseup`, its button from `UIEvent.buttonMask`): there is no hold menu and no swipe, so its
  press answers `hold` and the horizontal claim whatever its touch-action (`MessageWidgetCore.touch`), and a press that
  claims its hold takes the touches at its down, failing the context gesture and the swipes above; a vertical drag
  still scrolls the chat. A secondary click claims holds only where a finger would (`none`: the widget's
  `contextmenu`); elsewhere its end opens the message's menu (`MessageWidgetView.onSecondaryClick` →
  `ChatMessageBubbleContentNode.secondaryTap` → the bubble's own secondary-tap path), since the bubble's tap
  recognizer, which handles secondary clicks elsewhere, fails over a live widget. The bubble's questions carry no
  touch: where the pointer last hovered (a pointer-only `UIHoverGestureRecognizer`) they get the mouse's answer and
  start nothing (`MessageWidgetPress.pointer`), so the press starts with the pointer's touch and its real button;
  elsewhere they start a finger's press, which a pointer's touch retracts before pressing again (`.retracted`,
  `WRPointerPhaseRetract`: a cancel to the widget, while the runtime restores its gesture arbiter as it was before that
  press, so a double click it came between is still one; a cancel proper ends a double tap, as the policy says). A
  mouse's secondary click where no hold is claimed is the message's menu from its down: the widget's press ends there
  with `pointercancel` (the policy's verdict's cancel, which a touch gets from the host's own recognizers). A press the widget did not answer in time (`.unanswered`, a busy game) claims its hold. No
  hover events reach the widget. XCUITest has no pointer: `TouchRecognizerTests` and `WidgetHarnessGestureTests` cover the host's side, a
  device the rest.
- **Several fingers** (the user: a game played with two thumbs). Each finger is its own pointer, up to five
  (`MessageWidgetTouchRecognizer.maximumTouches`, the runtime's `kMaxPointers`; another is ignored whole): its own
  pointer id (counting up per press), `pointerdown`, moves and `pointerup`/`pointercancel`, the first finger down while
  none is the primary, and only the primary clicks. In the runtime each press keeps its own target, capture, canceled
  defaults, `:active` entry (`UserActions`, removed by its own press's end or its element leaving the document; `:hover`
  follows the primary) and activation (`HostState::endPress` forgets a press's, so fingers can lift in any order).
  With one finger everything above holds unchanged. With two or more, the rules are the user's:
  - **The chat steps back**: a finger that lands while another is down, when either press claims its hold
    (`touch-action: none`, a game's control), takes the touches for the widget until every finger has lifted: the recognizers above fail (as for a
    claimed drag, but the chat's own pans until a finger moves sideways: see "The chat always scrolls" below), and every
    question the bubble asks meanwhile answers as the widget's (`tookTouches`, forgotten when
    the host takes the touches). `TapLongTapOrDoubleTapGestureRecognizer`, set to `.failed`, ends its highlight and stops
    its long-tap timer at once (a `state` observer keyed on the value set; a long tap it cancelled itself on a drift
    still reports), where UIKit would reset it only after every finger had lifted. A finger that slides sideways off
    its control, past the widget's edge too, stays the widget's. Two fingers landing in one event adopt the press the
    bubble's question started for one of them, whichever order UIKit hands them over.
  - **While the chat drags, no finger does anything**: a finger that lands while a pan above the widget has begun (the
    list's, swipe-to-reply, the back swipe) starts no press, nor does the bubble's early question for it, and a pan
    that begins while fingers are on the widget ends them as cancelled (the widget's recognizer on its next move; the
    lock for a held control, which may not move). Only a pan is a drag (`isChatDrag`): the bubble's tap waiting for a
    double tap leaves a single finger as it always was.
  - **A held control makes the rest of the chat inert**: while a finger's press claims its hold, the widget holds
    `MessageWidgetTouchLock`, and `MessageWidgetChatLockRecognizer` on `ChatControllerNode`'s view (the history,
    the panels and the top bar) makes every finger landing elsewhere in the chat inert until it lifts, even after the
    control's finger lifts: it fails what the finger reaches (cancels what has already begun there; the chat's own pans
    only once the finger moves sideways, so it still scrolls the chat), cancels it in its view and delays its
    `touchesBegan` while the lock is held (no highlight). Another widget in the chat is elsewhere too: it starts nothing while one
    holds the lock (`MessageWidgetTouchLock.isHeld(elsewhereThan:)`). The lock lifts on every end path, the widget view
    leaving its window included; a claimed drag and the chat-drag check spare the lock recognizer, and neither
    recognizer prevents the other. The system keyboard is a window of its own, out of the lock's reach.
  `WidgetHarnessUITests`' multitouch tests drive all of it (`Tests/WidgetHarness/Fixtures/multitouch.html`,
  `performFingers`).
- **Text selection is the lifted bubble's** (sdk-v1 §2.4, §5.10; the user, 2026-10-22: as in a text or rich bubble,
  Copy only, the widget keeps running). Lifting the bubble into its menu (`updateIsExtractedToContextPreview`) calls
  `MessageWidgetView.setExtracted(true)`: the widget keeps running and drawing but takes no input (a cancel still ends
  the press the lift interrupted), main waits for none of its tasks, and after every publish a `.selection` task
  exports what it lets the reader select (`RenderTree::selectableText` → `WRSession.selectableText` →
  `MessageWidgetSelectableText`). The export is the host's work: never waited for, outside the widget's slices, and it
  never stops or demotes the widget; it is linear in the text (`testTheSelectableExportIsLinear`). The bubble puts a `TextSelectionNode` over a `TextNodeProtocol` adapter of the
  export (`MessageWidgetTextSelectionAdapter`, swapped in place, since the node keeps its text node for good), as the
  rich bubble does its page. A selection follows the Text nodes its ends are in across exports, widened to whole
  characters, and is dropped when either goes; its menu stays where it appeared and Copy reads the live selection; the
  menu is Copy and Select All, and where the chat forbids copying nothing selects. One selection per bubble: a content
  node that begins one resigns the others' (`ChatMessageBubbleContentNode.resignTextSelection`, from
  `ChatMessageBubbleItemNode`). **Every un-lift path removes the overlay and dismisses its menu** (both extraction
  hooks, the widget replaced, stopped or turned into the pill): the overlay takes every point of the widget. A point
  within 4 pt of a word's glyphs hits it. Harness: `-harness-menu hold`, the `selectionMenu`/`copy` events,
  `WidgetHarnessUITests`' selection tests and `WidgetHarnessSelectionTests`.
- **The chat always scrolls** (the user, 2026-10-23: "widgets should not be able to prevent vertical scrolling,
  ever"; widget-sandbox v0.1.3's decision G2 since). A vertical drag is never a widget's, whatever it declares: the
  shared policy's `claimOf` never claims `y`, and its arbiter gives a vertical move to the chat even after a hold the
  widget won (`MessageWidgetCore` keeps only `x` regardless), and
  nothing on the widget's side stops one. When the widget takes the touches (a second finger, or a pointer press that
  claims its hold) or the lock takes a finger,
  every recognizer above fails as before but the pans inside the chat's view (`MessageWidgetTouchLock.chatView`, the
  lock recognizer's: the history's scroll, a bubble's swipe-to-reply); those wait for each finger's first 4 pt
  (`claimDistance`): sideways, they fail too (swipe-to-reply needs 10 pt), vertically they are left to begin
  (`MessageWidgetTouchRecognizer.failsAbove(_:pans:chat:)`). A pan on the chat's view or above it (the navigation's
  back swipe, which begins at 2 pt) fails at once. Each keeps pans out by exclusion (`canPrevent`) only once a finger
  went sideways (`preventsPans`): before, the widget's recognizer beginning for two fingers would fail every pan still
  possible, the chat's scroll included; from then, it is what keeps out a pan beginning in the same touch event, which
  failing it from inside that event does not (a claim sets it before beginning the recognizer, or a fast drag swipes
  to reply). The scroll then ends the widget's fingers as cancelled: the widget's recognizer on its next move, the
  lock for a held control. A horizontal
  claim fails the chat's pans with the rest, so after a finger went sideways the chat does not scroll until every
  finger lifts (UIKit fails a recognizer for the whole touch sequence): direction is decided by the first movement.
- **Drags are decided per press** (sdk-v1 §5.5). The runtime answers each press's claim once its down task has run
  (`TapState::claim`, `WRSession.gestureClaim`), by the policy's `claimOf` over the touch-action of the target and its
  ancestors up to `<html>`: `none` anywhere claims `x` and the hold, a value without a horizontal pan `x` (`pan-x`
  claims nothing), never `y`; a canceled `pointerdown` or `touchstart` claims `x`, never the hold; a press in the
  leading 20 pt nothing. Touch-action is read before the handlers run, as browsers fix it at touchstart. The host takes
  `x` and the hold only (above). Without `x`, a drag is the chat's (the list scrolls, swipe-to-reply and the back swipe
  work) and the widget's touch ends as cancelled. A horizontal drag on a claimed press begins the recognizer at 4 pt
  (`claimDistance`), which fails every recognizer still possible above it but the pans: exclusion alone does not,
  because `ContextGesture` recognizes alongside anything that is not a pan. For a press that leaves its hold to the
  bubble (`pan-y`) the non-pans, the menu's long press among them, fail only once the finger passes the policy's 10 pt
  slop (`dragSlop`, `sparesUntilSlop`), so a hold that drifted short of it is still the message's menu
  (`testAHoldOnPanYAfterASmallSidewaysDriftOpensTheMenu`). **4 pt, not the policy's 10:** the list's
  pan begins at about 10 pt and took a claimed drag whose decision came there too
  (`testAClaimedHorizontalDragIsTheWidgets`); the runtime still tells a tap from a drag by the 10 px slop, whoever holds
  the touch. **The head start alone is not enough, so the list's pan asks too**: a fast swipe, or a main thread that
  stalled, delivers the first move past both 4 and 10 pt, the pan begins in that event before the recognizer has seen
  the move, and the recognizer, finding the chat dragging, cancels its press. The CoreList chat backend's
  `scrollPanShouldBegin` stays off a mostly sideways move (`dx >= dy`, the recognizer's own test) whose touch a view
  under its starting point takes (`takesHorizontalDragTest`, set on the widget view to
  `MessageWidgetView.takesHorizontalDrag(at:)`: the press claims `x` and its finger is undecided or taken sideways; it
  starts nothing, unlike `claimsHorizontalDrag(at:)`). A finger decided vertical answers false: the chat always scrolls
  (`testAFastClaimedHorizontalDragIsTheWidgets`, `TouchRecognizerTests`).
  **The back swipe and swipe-to-reply ask in their own `touchesBegan`, before the widget's recognizer has the
  touch**: `interactiveTransitionGestureRecognizerTest` and swipe-to-reply's `shouldBegin`
  (`ChatMessageBubbleContentNode.claimsHorizontalDrag(at:)`) start the press themselves
  (`MessageWidgetView.claimsHorizontalDrag(at:)`) and the recognizer adopts it; a claimed press keeps the back swipe to
  the screen's edge. Swipe-to-reply cancels the bubble's long press when it begins
  (`ChatMessageBubbleItemNode.swipeToReplyGesture`): its beginning does not fail `ContextGesture`, and on the CoreList
  chat the menu opened 0.23 s into every swipe over a widget. `WidgetHarnessUITests` drive all of it
  (`Fixtures/touch-drag.html`).
- **Local widget messages, for development** (DEBUG builds). Debug Settings ▸ "Insert widget conformance set" posts
  widget-sandbox's conformance channel (`conformance/channel.json`, parsed by `MessageWidgetChannel`, each widget
  followed by its reference pictures) to Saved Messages as Local-namespace messages through
  `engine.messages.debugInsertLocalWidgetMessages(peerId:posts:)` (`LocalWidgetMessages.swift`: nothing is sent,
  pictures are tagged like sent ones). "Insert widget games" posts the client's game examples
  (`Fixtures/11-tetris` to `14-pacman`, `WidgetGamesBundle`), to play with several fingers. Replying to or forwarding
  such a message is not supported (its local id and local media mean nothing to the server).
- **The runtime extension (iOS 26+; runs widgets while the server's switch or Debug Settings' says so).** `WidgetRuntimeExtension/` is an ExtensionKit
  extension, `<app bundle id>.WidgetRuntime`, with the Enhanced Security entitlements (memory tagging enforced: no
  `soft-mode`, which only reports) that boots widgets in a sandboxed process of its own (design:
  `docs/superpowers/specs/2026-11-12-message-widgets-enhanced-security-extension-design.md`). The app reaches it through
  `MessageWidgetExtensionHost` (async, never waited on from main: launched on first use, one XPC session; after the
  extension dies a `ping`, `selfTest` or `open` is resent once to a new process, any other request fails `interrupted`)
  with the requests of `WidgetExtensionProtocol`. `widget_runtime_extension`
  (`extension.bzl`) makes it for a host: the bundle, its entry point bound to `<host>.widgetRuntime`, and the host's
  `Extensions/<app>.appexpt`, a structured resource the host lists in `resources` (Xcode's extension-point generator is
  not used; the extension's Info.plist names the point by hand). The extension is arm64 (no pointer authentication), and
  its Info.plist must say so (`UIRequiredDeviceCapabilities` `arm64`, in `extension.bzl`) and carry a
  `CFBundleDisplayName` (`display_name`; Telegram's is "Telegram"), or App Store validation refuses the whole upload.
  **In Telegram the runtime is `WidgetRuntimeFramework`** (`Telegram/BUILD`): `TelegramUIFramework` links it for the
  in-app widgets and the extension links it and nothing else of Telegram, since `TelegramUIFramework`'s data alone would
  take ~7 MB of the extension's ~35 MB limit. Its export list and the extension's pattern list: `Telegram/CLAUDE.md`.
  The widget harness's extension carries its own copy (`widget_runtime_extension` without `frameworks`). Telegram embeds
  the extension only when the build configuration has `WidgetRuntime.mobileprovision`
  (`telegram_has_widget_runtime_extension`, written by Make.py); the match repository has it (development, ad hoc, App
  Store), the enterprise and open-source configurations do not, and their builds are the in-app path. The harness always
  embeds it. ExtensionFoundation and XPC's Swift overlay are weak-linked (`MessageWidget`'s `linkopts`), so iOS 15 still
  launches. Its service (`WidgetExtensionService`, protocol version 3) hosts widgets by id (`open`, `task`, `wake`,
  `close`, two queries, and `exit`, which ends the process): each the app's `MessageWidgetCore` on its own queue in the extension's pool (two 8 MB threads),
  answered from that queue (the entry point accepts `XPCReceivedMessage`s and replies later), with its wakes recorded
  for the app to time and its storage commits collected into the reply. Debug Settings ▸ "Widgets in the runtime
  extension", `WidgetRuntimeExtensionTests` (harness, Tier 1: fixtures through the real XPC, a boot while it starts) and
  DEBUG Debug Settings ▸ "Widget extension self-test" (or the DEBUG launch argument `-widget-extension-self-test`, which
  prints its result) use it; widgets run in the app unless the server's switch says otherwise. To build without the extension where the profile exists: set
  `telegram_has_widget_runtime_extension = False` in `build-input/configuration-repository/variables.bzl` (put it back
  after) and run bazel with Make.py's command line, since Make.py rewrites that file. The self-test pins the page's
  clock and `Math.random` (`WRSession.pinClockForSelfTest:seed:`), so the extension's boot and the app's compare equal.
  Traps: rules_apple writes `<name>_entitlements.entitlements`, so an entitlements target named `<name>_Entitlements`
  is the same file on APFS; the simulator neither sandboxes the extension nor enforces its ~35 MB memory limit, and
  its CPU clocks read 0 only on a device: check those on hardware.
- **The widget harness** (`Tests/WidgetHarness`, its own [`CLAUDE.md`](../../../../Tests/WidgetHarness/CLAUDE.md))
  hosts the real chat bubbles (`ChatMessageItemImpl` → `ChatMessageWidgetBubbleContentNode`) over the composer
  harness's loginless app context, with the conformance set, the corpus or its fixtures, and a readout
  (`harness.readout`) that Tier 1 reads in process and Tier 2 (XCUITest) out of process. Develop and regression-test
  widget behaviour there, on Simulator A, never Simulator C.
- **Tests.** `Make.py test --target //submodules/TelegramUI/Components/MessageWidget/MessageWidget:MessageWidgetTests`
  (incl. `BubbleSizeTests`, `ChannelTests`, fixtures 01–05 within 4 pt of WebKit; `Fixtures/` holds examples 01–10),
  `…/MessageWidget:MessageWidgetCorpusTests` (the corpus check above), `…/WidgetRuntimeIOS:WidgetRuntimeIOSTests`,
  `//third-party/twidget:TwidgetRenderingTests`, `//submodules/TelegramCore:TelegramCoreTests`
  (`TelegramMediaWidgetTests`, `LocalWidgetMessagesTests`), `//submodules/ChatListUI:ChatListUITests` (the preview
  text), the Intl glue alone on the host (`./build-input/bazel-9.2.0-darwin-arm64 test
  //third-party/widget-sandbox:WidgetSandboxIntlTests`); the harness: `./build-input/bazel-9.2.0-darwin-arm64 test //Tests/WidgetHarness:WidgetHarnessTests
  //Tests/WidgetHarness:WidgetHarnessUITests`; host: `./build-input/bazel-9.2.0-darwin-arm64 test
  //third-party/twidget:TwidgetForkTests //third-party/twidget:TwidgetLitehtmlSmokeTests
  //third-party/quickjs-ng:QuickJSSmokeTests //third-party/quickjs-ng:QuickJSHostTests
  //third-party/widget-sandbox:CpuBudgetTests` (not `//third-party/twidget:all`: it includes the iOS test).
  `WidgetRuntime`'s own host suites (`:WidgetRuntimeTests`, the WPT runner, the render gates, the gumbo and twidget
  fork tests) are in the runtime record's "Tests".
