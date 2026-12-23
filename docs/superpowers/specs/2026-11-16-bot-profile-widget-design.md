# The bot's profile page as a widget — client design

Draft for approval, 2026-11-16. Worktree `.claude/worktrees/bot-profile-widget`, on origin/master `439b04477b`.

## 1. Intent

A bot can now show its widget full screen in place of its profile: the same HTML (4 KB after zlib), the same limits
and SDK v1 as a widget in a message. The server team's notes list what a client does; upstream widget-sandbox's
`bot-profile` branch (`733594c`, the feature is commit `fcb001d`, on top of v0.6.5) is the framework side and the
contract: `docs/sdk-v1.md` §2.17, §2.19, §5.15, `docs/integration.md` "The bot's profile page", `docs/decisions.md`
"The bot's profile page", conformance `auto/46`–`48`, the dev app's `?surface=profile`. This client already shows
widgets in messages through its own runtime (`WidgetRuntime`) and host (`MessageWidget`); this design adds the profile
page to both and to the profile screen.

Why: it is a server feature that ships across clients. A bot set up through BotFather (Edit Info ▸ Bot Profile ▸
Widget) shows it to users, before Start only for whitelisted bots.

## 2. The contract, in short

- `userFull.bot_profile_widget` (`botProfileWidget`: `payload`, `can_query`, `background_query`, `public_data` with
  `public_data_hash`, `chat_data`). No field: the normal profile.
- `updateBotProfileWidget bot_id widget?` comes at Start, block, unblock and "Delete and stop"; no `widget`: the normal
  profile. `updateBotProfileWidgetData bot_id chat_data` is the bot's new chat state, passed to the page as `setData`.
- `bots.getProfileWidgetPublicData bot hash` polls the shared state as `messages.getWidgetPublicData` does (the first
  hash from `userFull`); `bots.getProfileWidgetQueryAnswer bot query_type data` answers the widget's requests.
- Bot side only (the client never calls or handles them): `updateBotProfileWidgetQuery`,
  `bots.editProfileWidgetData`, `bots.editProfileWidgetChatData`.
- **The API side is on master already** (`66b6445bee`, the macOS team's, 2026-11-15): the schema with its ids,
  `BotProfileWidget` on `CachedUserData`, both update arms, the engine's calls (6.4). This design builds on it.
- The widget is told `surface = profile` and gets the server's flags as they are: before Start none (no requests, so no
  viewer and no wallet), after Start `can_query` and `background_query`. No chat type on a page. Two safe-area layers
  (the device's edges, and the client's chrome inside them, no corners), `viewportHeight` (the whole area edge to edge),
  width = the screen's. The page is at least the viewport tall and at most 4000 px (provisional), scrolls with the
  profile, has no resize anchor. Storage is keyed by (account, bot). Any change to the payload or the flags re-creates
  the host; a state change does not.
- The renderer (ours): `surface` and `deviceSafeArea` reach the runtime; the root variables `--tg-safe-area-inset-*`
  and `--tg-viewport-height`; `env(safe-area-inset-*)` is the sum of both layers; the UA layer from the branch's
  `profile.json` pads the body on all four sides.

## 3. Goals, non-goals, anti-goals

Goals:
- A bot whose cached full user carries a profile widget opens as that widget, full screen, on the new profile screen,
  before and after Start, with requests, polling, the wallet and storage working as the contract says.
- Bubble widgets behave exactly as before (every existing suite and the transport equality gate stay green).
- The page runs wherever a bubble's widget runs: in the app or in the runtime extension, as `ios_widgets_isolation`
  places it, under the same limits, budget and kill switch.
- `auto/46`–`48` pass on the profile screen through a debug path.

Non-goals:
- The old profile screen (`PeerInfoScreenImpl`, behind `ios_killswitch_disable_profile_v2`): it keeps the normal
  profile. So does the Settings tab.
- Text selection on a page; hover; anything SDK v1 does not have.
- Any change to how a bot's profile is reached (links and search still open the chat).
- Bot-side methods.
- **Reaching what the page hides** (the user, 2026-11-16: out of scope for now): the shared-media tabs, Groups in
  Common, Gifts and the previews; the bot's description and link; the Mini App permission switches; the owner's rows
  (Bot Settings, balances) and edit mode. A profile opened for one of those (`ProfileEntry` `.media`, `.gifts`,
  `.groupsInCommon`, `.reaction`, `.group`) shows the page like any other open. The widget has no VoiceOver support; a
  VoiceOver user gets the header and the button.
- QuickJS `fbc91d8`, which the same upstream branch pins: separate work (the user), not a dependency of this one.

Anti-goals (a failure even if it works):
- A bubble that changes in any way.
- A page that holds tiles for its whole 4000 pt document (about 60 MB at 3x).
- A widget that can stop the profile from scrolling vertically, or take a tap meant for the header or the button.
- A page that waits on the network to open (the profile's rule: the first frame has only what is cached).

## 4. What the user decided

- **The widget is the whole page.** While a page shows, the profile's own content (avatar header, info card, rows,
  tabs) is gone. Over the widget there is only a fixed header (back, the bot's name, ⋯) and a bottom button, each on
  its own backing, taps ours. The header never collapses.
- **The bottom button.** Before Start: **Start**, which sends `/start` as the chat's Start does
  (`engine.messages.requestStartBot(botPeerId:payload: nil)`) and keeps the user on the page; the server's
  `updateBotProfileWidget` then re-creates the widget with its new flags. After Start: **Open App** when the bot has a
  main mini app (`botInfo.flags.contains(.hasWebApp)`, opened as the profile's Open App opens it today,
  `ProfileBotHandler.openApp`), otherwise **Message**, which opens the chat. "Before Start" is the chat's own rule
  (`chatDisplaysBotStartButton`: the chat with the bot is empty, or the bot is blocked), guarded by the server's flag
  (6.4). For a blocked bot the button is the chat's **Restart** (`Bot_Unblock`) and does what the chat's does
  (`ChatControllerReport.swift`, `unblockPeer`): unblock, then start.
- **Approach A** (below).

## 5. Approaches

The runtime work (surface, the device layer, the viewport variable, the `env()` sum, the UA layer, page bounds, no chat
type on a page) is the same in every approach. They differ in the host.

- **A. One host, two surfaces. Picked.** The shared host (`MessageWidgetInstance`, `MessageWidgetView`, the core and
  both transports) gains a surface. On a page: heights from the viewport to 4000 instead of 50…600, no resize anchor,
  tiles drawn only near the visible part, touch rules for a page (no message menu, no swipe-to-reply, the profile's
  scroll view in the chat's place). A page view owns one instance and reuses the bubble's request, wallet and link code,
  moved into shared helpers, calling the `bots.*` methods. It touches the bubble's paths, which must stay identical;
  every later fix to the hard parts (waits, CPU limits, stops, multitouch, claims, the extension's supervisor) lands in
  both.
- **B. A separate page host** on the runtime session, leaving the bubble alone. It copies about 1,000 lines of the
  instance's task, wait, visibility and stop logic plus the touch recognizer, the parts with the most documented traps,
  and the copies drift. Not picked.
- **C. A chat bubble node inside the profile.** Dropped: it brings message ids, the message menu, the date pill and the
  600 cap, all of which a page must not have.

## 6. Design

### 6.1 When the page shows

The new profile screen (`ProfileScreen`) shows the page for a bot while all of these hold, and the normal profile
otherwise. It is a live state, not a choice made at open: any of them changing while the screen is open switches it
in place, both ways (no snapshot cross-fades: the navigation bar rule "no still copies" applies).

- The bot's cached data (`CachedUserData`) has a profile widget.
- `MessageWidgetAvailability.renderingEnabled` (the widget kill switch off; not `isolate-or-disable` without the
  extension).
- The widget can run: it decodes, has not failed to start or stopped for this payload, and is not held by the
  runtime extension's budget (6.6).

A first open with no cached data opens the normal profile and switches to the page when the full user lands (the
profile never waits on the network). **Call:** opening a bot whose cached data has a widget forces a full-user refresh
(`AccountViewTracker.forceUpdateCachedPeerData`), past the 5-minute throttle of ordinary opens, so the page is the
current one each time the profile opens, as §5.15 asks; a changed payload or flags re-create it when it lands.

### 6.2 The screen

```
┌────────────────────────────┐
│ 9:41      ( island )   ▮▮▮ │ ← device layer top: the widget runs under the status bar
│ ‹        BotName        ⋯  │ ← header on its own backing: content layer top
│                            │
│       widget document      │   ≥ the viewport, ≤ 4000 pt; the profile's scroll view
│                            │   scrolls it; no inner scrolling
│ [          Start         ] │ ← button on its own backing: content layer bottom
│ ────────(home bar)──────── │ ← device layer bottom
└────────────────────────────┘
```

- **Header** (the user, 2026-11-16: "a custom header, similar to what we do in chat, with a central island"): the
  bar's own glass back and ⋯, and between them a glass island on the bar's row with the bot's name and status, the
  chat's title pill's size, glass and type; under them the profile's soft top edge over the widget, not a band. On
  iPhone Duo the back button goes in the side strip (Duo rule 1).
- **The chat's expansion** (the user's asks of 2026-11-16 and 17): the chat's pill and the island coincide, so the page
  grows out of the island and shrinks back into it. Through the flight the title and status hold their places (no
  knock); where the pill is alone (a press at the open's start, the close's landing) the pill and its labels lift and
  land as the regular profile's do. The island's glass fades with the page's background, so only one glass draws the
  pill. The chat's avatar button stays in the bar and morphs into ⋯ and back. Under a swipe back the chat's labels ride
  the card with the page's. (`holdsHeader`, `keepsCompanionInBar` in NavigationExpansionTransition.)
- **Button** (call: the chat's glass Start button, `SolidRoundedButtonNode(glass: true)`, 50 pt): anchored at the
  bottom, spanning the strip with `bottomEdgeSideInsets()` (Duo rule 3). Its label changes only with the phase.
- **The ⋯ menu** in page mode: today's bot More menu (`profileUserMoreMenu` with `ProfileBotMenuFacts`: Share Bot,
  the privacy policy, the Settings / Help / Privacy commands, Translate, Auto-Delete, Report, Clear Messages), plus what
  the page hides from the header and rows: Mute / Unmute, Stop Bot / Restart (the header's `.stop`), Add to Group when
  the profile offers it, and **Message** when the button is Open App. Nothing in it leaves the page for the normal
  profile (§3). Order and separators follow `profileUserMoreMenu`; the additions go in its leading group.
- **Scrolling:** the page's own scroll view (`ProfileWidgetPageScrollView`, over the normal profile's, which stays
  laid out and hidden) holds the widget; its content height is the widget's, at least the viewport. **Call:** the
  scroll view bounces at both ends with the widget's canvas colour behind it (`MessageWidgetView.canvasColor`).
- **The layers** (in points = CSS px), passed at creation and changed only on a rotation, a window resize or a new
  button label:
  - device layer: **call**: what a full-screen Mini App gets as `safe_area_changed` (`WebAppController`'s
    `customInsets`: top `navigationBarStatusBarHeight`, compact beside the Duo's status island; left and right the
    safe insets less the side strip; bottom the home indicator's `intrinsicInsets.bottom`), so a page and a full-screen
    Mini App keep clear of the same edges;
  - content layer: top the header's height below the status bar, bottom the button's area above the home indicator,
    left and right 0 (the header and the button do not cover the sides), corners 0;
  - `viewportHeight`: the container's height from the layout, never `UIScreen` (on the Duo `UIScreen.main` is the cover
    screen while unfolded);
  - the width: the container's, with no cap.
  Every Duo posture in `docs/iphone-duo-layout.md` must give sides from the layout (folded portrait has a right inset of
  84 in portrait), reducing to the plain phone's numbers with equal side insets and no reserved corners.
- **Theme** (call): the bubble's theme keys (`MessageWidgetChatTheme`'s set), with the colours of the profile's page
  background and list text rather than a chat bubble's, so `bg_color` is the page behind the header and the button.

### 6.3 The widget's context, state and storage

- **Context** (`MessageWidgetContext`, in `WidgetCoreValues`) gains `surface` (`.message` by default, `.profile`). A
  page: `surface .profile`, `isCopy` false, `canQuery` / `backgroundQuery` from the cached widget's flags, no chat type,
  the account's user as viewer and the wallet availability as a bubble computes them (the runtime drops both without
  `canQuery`), `isPreview` false. The context is part of the instance's key, so a flag change re-creates the widget; so
  does a new payload.
- **State:** `chat_data`, `public_data` and `public_data_hash` live in the cached widget. A change to them reaches the
  running page through `setState`, never a re-creation: from a new full user with the same payload and flags, from
  `updateBotProfileWidgetData` (chat data) and from polling (public data).
- **Storage** keyed by (account, bot), apart from the bot's messages' storage, kept across Start, re-creation and payload
  changes. `MessageWidgetStorageStore`'s key gains a bot-profile kind next to the message kind. **Call:** persisted in a
  per-account application-specific preference (bot id → the flat keys-and-values area, as `MessageWidgetStoredArea`
  stores it), cleared by the same Clear Cache path that clears message areas (`clearAll`). The builder may choose
  another Postbox home under the same rules (per account, survives restarts and full-user refetches, cleared with the
  rest).

### 6.4 TelegramCore and the network

What master has (`66b6445bee`), used as it is; TelegramCore's public API changes in place where the page needs more
(root CLAUDE.md, rule 10), and nothing is kept beside it:

- the schema with the server's ids; `BotProfileWidget` (`TelegramEngine/Peers/BotProfileWidget.swift`: the flags, the
  payload as the server compressed it, the two states as UTF-8, the hash) on `CachedUserData`
  (`withUpdatedBotProfileWidget`), parsed from `userFull` in `UpdateCachedPeerData.swift`;
- `updateBotProfileWidget` and `updateBotProfileWidgetData` applied by `UpdateInterpreter` extensions in the same file
  (the interpretation both sync paths share, `docs/state-sync.md`);
- `engine.peers.requestBotProfileWidgetQueryAnswer(botId:data:queryType:)` (the 30 s guard, `automaticFloodWait:
  false`) and `engine.peers.requestBotProfileWidgetPublicData(botId:hash:)`, which writes a new state into the cache and
  returns the period.

What the page adds:

- **The HTML:** `BotProfileWidget` inflates its payload with the helper `TelegramMediaWidget.html()` uses (zlib or gzip,
  the header checked first), moved where both reach it.
- **Requests** go through the page's network seam (6.6) to `requestBotProfileWidgetQueryAnswer`, mapped to the outcomes
  as the bubble maps its own. The runtime's request gate needs no change: its background rule reads only
  `backgroundQuery`, never the chat type.
- **Polling** (call): the loop lives in the page module, around `requestBotProfileWidgetPublicData`, while the page is
  visible and the widget watches (`wantsPublicDataPolling`): the first poll at once with the cached hash, then after each
  answer's period (5–3600 s), 30 s after a failure, sharing the pure timing (`WidgetPublicDataPollingState`) if it fits.
  No poll in TelegramCore: master's was reverted (`79a125648c`) because the macOS beta line has its own, which would
  collide when that line merges back. Each poll reads the hash from the cached widget, never the loop's last answer. A
  full-user fetch sent before a poll's answer can land after it and write the older state back; the next poll then
  sends that older hash and gets the newer state again, so it corrects itself within one period.
- **The phase for the button** (call, refining §4): before Start when the cached widget has no `can_query` and the chat
  is empty (`TelegramEngine.EngineData.Item.Messages.TopMessage` for the bot's chat: none) or the bot is blocked. The
  server's flag guards the local rule: on a new device a started bot's chat may have nothing stored, and the page must not
  offer a Start that posts a visible `/start`.
- The bot-side `editBotProfileWidgetData` / `editBotProfileWidgetChatData` on master stay as they are; nothing here
  calls them.

### 6.5 The runtime (`WidgetRuntime`)

Ports of `fcb001d`'s shim behaviour; its `profile-surface.test.ts`, the safe-area and sdk-policy unit tests are the
oracle for our runtime tests.

- `surface` in the host state; `TelegramWidget.surface` (`'message'` / `'profile'`); no chat type on a page whatever the
  host passes.
- The device layer: `--tg-safe-area-inset-top|right|bottom|left` on the root (always set; 0 in a bubble),
  `TelegramWidget.safeAreaInset`, `safeAreaChanged`, a setter. Per surface: a bubble keeps v0.4.0's ranges and a device
  layer of 0; on a page every side of both layers is the client's value, any finite number ≥ 0 with two decimals, else
  0, and the corners 0.
- `env(safe-area-inset-*)` is rewritten to `calc(var(--tg-safe-area-inset-X, 0px) + var(--tg-content-safe-area-inset-X[,
  fallback]))` (a unitless `0` fallback becomes `0px`) in `css::policy`, wherever the rewrite happens today.
- The UA layer from the branch's `profile.json`, regenerated into `ProfileTables.inc` by
  `WidgetRuntime/IDL/generate-profile-tables.py`: the body padded by the sum on all four sides.
- `--tg-viewport-height` on a page only, from `viewportHeight` (0 < h ≤ 4000).
- A page's height: at least the viewport, at most 4000, a shorter document laid out in the viewport's height, as
  upstream's renderer core does it; `setResizeAnchor` checked and ignored.

### 6.6 The host (`MessageWidget`, `WidgetCoreValues`, `WidgetCoreKit`)

- **Across the transport:** the surface, the device layer and the viewport height are values in `WidgetCoreValues`
  (`Codable`), in the boot (`WidgetCoreBoot`) and as new task cases (`setSafeArea`, `setViewportHeight`), carried by
  both transports, replayed by a parked extension transport's re-boot, checked by the transport equality gate and
  covered by the extension protocol. Nothing new crosses as a closure.
- **Heights:** the 50…600 clamps (`WidgetTreeRenderer`, `MessageWidgetBubbleSize`, `MessageWidgetInstance.maximumHeight`,
  `ExtensionWidgetCoreTransport`'s clamp) become the surface's bounds; a bubble's numbers are unchanged.
- **Tiles:** a page draws all of its tiles, as a bubble does (the user, 2026-11-16, of a visible-tile window: "I don't
  see how 3 is generally possible"): up to about 60 MB for a whole 4000 pt page at 3x (a phone screen is about 14 MB).
  Tiles are the app's in both placements, so this is app memory.
- **Touches** on a page: vertical drags are always the profile scroll view's (decision G2); a horizontal drag is the
  widget's only where its press claims it, failing the scroll view's pan and the navigation's back swipe but at the
  screen's edge (the policy's leading 20 pt claims nothing); every tap is the widget's. A page has no message menu, so
  **call:** a hold is the widget's only where it claims it (`touch-action: none`), and elsewhere does nothing. Several
  fingers, the iPad pointer and the touch lock behave as in a chat, with the profile screen's view (header, button) in
  the chat view's place for the lock. No swipe-to-reply, no date or time corner, no text selection.
- **Opening painted** (the user, 2026-11-17: "wait synchronously with a generous timeout"): a bubble waits for its
  widget's size only, within the turn's 20 ms cap, and draws its tiles in a task nothing waits for. A page's first
  layout instead waits on main for the boot and the first tiles, past that cap, up to 1 s in all
  (`MessageWidgetInstance.layoutPainted`, `ProfileWidgetPage.firstFrameTimeout`), so the push or the chat's expansion
  that shows the page starts with the widget laid out and painted. Measured on the simulator: 8–28 ms on QuickJS and
  on JavaScriptCore, the tiles applied before the transition begins (they came 20–30 ms after it began before). Past
  the timeout the page opens as a bubble does, on the placeholder, and lays out again when the widget lands. What the
  widget does after its boot (a timer, a wake) is its own and is not waited for; later layouts wait as a bubble's do.
- **Visibility:** visible = the page shown ∧ its view in a window ∧ the app active; leaving the profile hides it.
- **Failures** (call): wherever a bubble would show its "please update" pill (no decode, a failed start before the
  first publish, a transport that cannot run, an extension stopped for the session), the screen shows the normal
  profile, and so does a page whose widget stops after its first publish (a limit, a crash, the extension's verdict).
  A bubble's frozen badge is drawn at the document's bottom left, which on a page is up to 4000 pt down and under the
  button, so a frozen page would look alive and ignore taps. A failure or stop is remembered for (account, bot,
  payload) until the app restarts, as the registry remembers a failed start; a new payload or new flags clear it.
- **The extension's budget:** a page whose boot the budget holds shows the normal profile until it boots, which bounds
  the case by itself. The chat under the profile is hidden, not closed, and eviction starts only past 28 MB, so a page's
  boot could be held with nothing to free it; that comes from the guide's figures, not a measurement. **Call:**
  milestone 2 measures the footprint with a chat's widgets hidden under a page first; only if a page's boot is held does
  a page's boot get to evict hidden widgets (an evicted bubble boots again when shown, as after today's evictions).
- **Shared with the bubble:** the request coordinator (`MessageWidgetRequests`), the wallet (`MessageWidgetWallet`,
  `MessageWidgetWalletCalls`: the bot is the profile's bot; the window is pushed on the profile's navigation), the link
  prompt and `openTelegramLink` (the profile must honour `OpenUrl.forceConcealed`, as the guide requires of every
  opener), `copyText` with its undo toast (**call:** allowed unless the bot's private chat is copy-protected), haptics.
  These move out of `ChatMessageWidgetBubbleContentNode`'s module into a module both use.

### 6.7 Module layout

- A new page module (call: `submodules/TelegramUI/Components/MessageWidget/MessageWidgetProfilePage`) with the page
  view, its network seam (requests, polling) and its storage key, depending on `MessageWidget` and the shared helpers,
  not on `ProfileScreen`, so the widget harness and the debug path host it without the profile's data.
- `ProfileScreen` depends on it for page mode, the chrome and the menu.
- No new framework, so the export lists need nothing by hand (`Telegram/CLAUDE.md`: they are computed).

### 6.8 Debug path, conformance, tests

- **Debug path** (call; DEBUG builds): Debug Settings ▸ "Open widget profile page" picks a conformance profile case
  (`auto/46`–`48`) or any conformance or corpus file, a phase (before or after Start) and a bot from the chat list, and
  opens that bot's new profile with the local widget in place of the server's, for that open only. Its requests fail at
  once, as a local message's do. "Insert widget conformance set" skips the cases whose header says `"surface":
  "profile"`.
- **Vendoring:** from the branch commit (`733594c`): `conformance/` (`auto/46`–`48`, `catalogue`, `manifest`,
  `channel.json`, `CLIENTS.md`), `profile.json`, `json.h`, `sdk_policy.h`; `corpus/` and `stress/` do not change on the
  branch. VENDOR.md records a branch commit, an exception to "tags only", to be re-vendored at the release tag.
- **Tests:** runtime (surface, both layers and their ranges, the `env()` sum, the UA padding, the viewport variable,
  page bounds, the anchor ignored, no chat type); the transport's values and the equality gate with a page script;
  TelegramCore (the payload's inflate helper; master's `BotProfileWidgetTests` already cover the cached widget and both
  update arms); the page module (the polling loop's timing and hash source, the query mapping); the host (page
  sizing); the harness (a page host Tier 1: heights, layers, claims, `setState`, re-creation,
  the storage key; Tier 2 for drags against a scroll view); `ProfileModel` (page-mode menu, the button's phase rule).
  On the simulator, from recorded frames: the page, its scroll, a rotation, the live switch both ways, and the Duo's
  postures; `auto/46`–`48` through the debug path.
- **The live bot:** `@sswidgetbot` on the test servers has the profile widget (the user), reached from the
  "iPhone 18 Pro" simulator (`3A36B4F5-C2D0-41AA-8203-E46EA58CD43D`), which is signed in there (the user); that
  account's chat list has the bot's chat ("SSWidgets"), so there it is likely past Start. On 2026-11-16
  `@asmico_widget_bot` ("Widget Bot", id 2201102049), another test bot, opened there by
  `tg://resolve?domain=asmico_widget_bot&profile` (no chat opened), but what it showed was cached: that build (13.2.1,
  no profile-widget code) fails to parse every full-user reply from the test server, the bot's and the account's own
  (`500 TL_PARSING_ERROR`, which `MTRequestMessageService` makes for a reply it cannot parse; §8). The app's network log records replies only as `<MTRpcResultMessage>` (updates in full), so what
  the server sends in `bot_profile_widget` is first seen with a build of this branch. Pressing Start there is one-way for
  that account's before-Start phase: ask before pressing it. The server's
  updates (Start, block, unblock) are checked on this bot; the debug path still covers `auto/46`–`48`, which are local
  files. Follow the simulator rules: open no chat with unread messages.

## 7. Milestones

The API side is on master, so there are three:

1. **Vendoring and runtime:** the branch's files, surface, both layers, the `env()` sum, the UA layer, the viewport
   variable, page bounds; the transport's values and the extension's protocol.
2. **Host surface:** heights, page touch rules, the extension's page boot, the bot storage key, the
   shared helpers, the page module with its network seam, polling loop and harness host, and the payload's inflate
   helper.
3. **Profile page:** page mode in `ProfileScreen`, the chrome, the button and its phases, the menu, Duo, the debug path,
   `auto/46`–`48` on the profile, simulator checks.

## 8. Dependencies and open items

- **First check of the plan: does master's scheme parse the test server's `userFull`?** The test simulator's build
  fails to parse every full-user reply from the test server (§6.8), so nothing has yet shown a `bot_profile_widget`
  arriving or parsing. Master's scheme has `flags2.28`, but the test server may run a newer layer. If master fails too,
  the scheme comes first.
- **QuickJS `fbc91d8`**: separate work (the user). The branch adds no attack page for it, so vendoring the branch's
  files runs no unfixed attack.
- **The macOS line's poll:** `origin/macos/beta-283510` has a TelegramCore poll of the profile widget's state. The page's
  loop stays in the app's page module, so the two never meet; if that poll comes to master, the page may switch to it.
- **Payload edits** (server team): `updateBotProfileWidget` is listed for Start, block, unblock and "Delete and stop", not
  for an edit through BotFather; the refresh on open (6.1) covers an edit until the next open either way.
- **The 4000 ceiling is provisional** upstream: it is one constant per surface here.
- **Overlap:** the replaceable JS engine (`widgets/replaceable-js-engine`, design approved 2026-11-16, its M0/M1 plans
  written) puts an engine-neutral layer under the runtime, in the files milestone 1 changes (`TelegramWidget`,
  `HostState`); whichever lands second merges the other.

## 9. The calls made in this design (check these)

1. The page only on the new profile screen; the old screen and Settings keep the normal profile.
2. A forced full-user refresh when opening a bot that has a cached widget.
3. The normal profile for every state where a bubble shows its pill, for a page whose widget stopped (until the app
   restarts or the payload changes) and for a page the extension's budget holds.
4. The ⋯ menu's contents (today's bot menu plus Mute, Stop Bot, Add to Group and Message; no Edit).
5. The header and the button reuse the profile's glass bar and the chat's glass Start button.
6. The device layer as a full-screen Mini App's; the viewport from the layout; content sides 0.
7. Theme keys as the bubble's, in the profile's colours.
8. A hold does nothing unless the widget claims it; no text selection on a page.
9. ~~The tile window's target~~: dropped (the user, 2026-11-16); a page draws all of its tiles.
10. The storage's home (a per-account preference, cleared with Clear Cache).
11. `copyText` follows the bot chat's copy protection.
12. The debug path's shape and the module's name.
13. Bounce at both ends with the canvas colour.
14. The button's phase: before Start only without `can_query`, then the chat's rule.
15. The polling loop in the page module, not in TelegramCore.
16. Eviction of hidden widgets for a page's boot only if milestone 2 measures a held page.

## 10. Left to the builder

The tile margin within the target; how the scroll view asks for tiles; the polling carrier's shape; the order of the
additions in the ⋯ menu's leading group; the page-switch animation (no snapshots); how the preference entry is
structured; the harness page host's stand-in chrome; the names of new types and tasks.
