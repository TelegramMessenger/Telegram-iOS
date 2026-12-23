# Settings v2: design

2026-11-20. Branch `settings-v2` from origin/master `94136a2d58`, worktree `.claude/worktrees/profile-v2`.

## 1. Intent

Rebuild the Settings tab as a new ComponentFlow screen with profile v2's look and profile v2's scrolling. Today the tab
is the old profile screen in a settings mode, `PeerInfoScreenImpl(isSettings: true)`, built by `TelegramRootController`
(`submodules/TelegramUI/Sources/TelegramRootController.swift:244`).

**Why.**
- The user's words, 2026-11-20: "implement settings v2 screen. Follow how profile v2 works", then "Use profile v2's
  look and CoreList scrolling".
- Earlier, 2026-11-13, they took Settings out of the profile v2 project: "we should probably write a new settings
  screen. It really doesn't have much in common with profile screens".
- Not stated by the user, so it is only context: the tab is the last user of `PeerInfoScreenImpl`. Every profile already
  opens on v2 when profile v2 is on. Once Settings v2 is done, the old 38.5k-line screen can be deleted.

**The parity list** is `docs/superpowers/reports/2026-11-10-profile-v2/Q-settings-inventory.md` ("Q"). It was written
on 2026-11-13 for a Settings built *on* the profile screen, and is copied onto this branch from the history branch
`worktree-profile-v2`.
- Its inventory of today's tab (§0–§10) holds.
- Its §11 ("what v2 already has, and the gaps") assumed the profile screen as the base. Read it as a list of pieces
  to reuse, not as the plan.
- Since its pin (`7b9f194672`), master changed the Settings sources in two places:
  - `e777572b6c`: Money's "unavailable" now refreshes the app configuration once before saying so
    (`PeerInfoScreenSettingsActions.swift` `.wallet`).
  - `abe752b998`: the account preview's `makeChatListController` call gained `isSideList: false`.
- Q's file names `SI`/`STA` are now `PeerInfoSettingsItems.swift` and `PeerInfoSettingsTabActions.swift`, in
  `PeerInfo/PeerInfoScreen/Sources/`.

## 2. Decided by the user (2026-11-20)

1. **Profile v2's look and CoreList scrolling.**
2. **What someone sees.** The user approved this playback ("Looks good"):

   ```
    (QR)                              (Search)(Edit)
                  ·  gifts orbiting  ·
                     (  avatar  )        colour backdrop + pattern
                   Name ⭐
            +phone • @username             Lv 12
    ╭ Set Emoji Status · Change Colour · Photo  ╮
    ╭ ⚠ suggestion (when the server sends one)  ╮
    ╭ Other account · Add Account (2+ accounts) ╮
    ╭ My Profile · Money · Proxy                ╮
    ╭ mini apps                                 ╮
    ╭ Saved Messages · Calls · Devices · Folders╮
    ╭ Notifications · Privacy · Data · Appearance · Power · Language ╮
    ╭ Premium · Stars · GRAM · Business · Send a Gift ╮
    ╭ Passport  ·  Ask a Question · FAQ · Features ╮
   ```

   - **Header.** The same header My Profile has in v2:
     - the avatar drawn into the Dynamic Island as the page scrolls;
     - the pull that opens the photo;
     - the account's colour and pattern;
     - its gifts on orbits;
     - the story ring, emoji status and level;
     - the music island when the account has music.

     Two things stay as today's Settings. The line under the name is "+phone • @username", with its copy menu. A tap on
     the emoji status (or the Premium star) opens the status picker. No row of glass buttons. QR, Search and Edit are
     in the bar as v2's glass bar buttons.
   - **Rows.** Today's rows in today's order and with today's conditions, in v2's cards. Nothing below the last card:
     Settings has no tabs.
   - **Scrolling.** The page on CoreList's engine as in profile v2:
     - the header and gifts move on the render server;
     - a re-tap on the tab scrolls to the top;
     - nothing is chained below the page.
   - **Edit.** Inline, as today. The header becomes the name fields and the photo. The rows are My Profile v2's edit
     page plus Add Another Account and Log Out.
   - **Kept as today.**
     - the search results, opened from the bar;
     - the tab icon, its badge and the long-press account switcher;
     - every screen the rows open.
   - **Rollout.** Off by default, behind Debug Settings ▸ "Settings v2 [Restart App]" and a server killswitch, as for
     chat list v2. The switch takes effect at the next launch. Deleting `PeerInfoScreen` is a separate step, on the
     user's word.
3. **Approach A** (§4): a separate Settings screen in the ProfileScreen module that shares one header implementation
   with profile v2. Profile v2's header is pulled out of its screen view first and checked with K2 recordings of
   profile v2 before Settings uses it.
4. **After the builder check** (the user's answers, 2026-11-20):
   - **The shared core lands early.** Once its before/after check passes, it goes to master on its own, pushed only
     when the user says. Settings is then built on master's version. Later profile v2 changes land in the core
     directly.
   - **The gifts' open review findings are fixed first.** These are from the baked motion, `eee9d53423`, pushed
     before its fix pass:
     - I1: gifts that change during a page motion are lost by a later re-record;
     - I2: a grab during a bake commits alone and pops the drops.

     They get their own commit before the "before" recordings, so the move starts from fixed code. The 12 minors stay
     deferred. The fixes are worked out in the handoff note: keep the ids change on the bake and `setIds` after
     `restore`; `endMotion` lays the drops out in its own transaction. Their `Final:` lines are in the plan's ledger,
     `.superpowers/sdd/2026-11-18-profile-gifts-baked-motion/progress.md` (git-ignored, in this worktree).
   - **K2's Profile v2 flag** is off; the user turned it off to test the old screen. It may be turned on for the
     recordings, and must be turned off again afterwards.

## 3. Goals, non-goals, anti-goals

**Goals**
- Parity with today's tab (Q §0–§9), with the exceptions in §6.
- The look and motion of profile v2's My Profile page: the same code, not a copy.
- The flag and killswitch (§4.8), and every outside caller (Q §1.2) working with either screen.

**Non-goals**
- The screens the rows open, and the search results' list and cells.
- The tab bar itself.
- Deleting `PeerInfoScreen`.
- A new design for anything Settings shows beyond what profile v2 already draws.

**Anti-goals** (a failure even if Settings works)
- **Any change to profile v2's behaviour from the extraction:** its look, its motion, the gifts' bake, the chat →
  profile expansion, the scroll chain into the tabs, edit mode.
- **A second copy of the header or its per-frame pass.** Header fixes must land once.
- **Settings-only branches inside `ProfileScreenComponent`.**
- **A Settings tab that holds up launch.** It is built synchronously at app start and must not wait for data.

## 4. The shape

### 4.1 Modules and files

- **`SettingsScreen` in the ProfileScreen module**
  (`submodules/TelegramUI/Components/PeerInfo/ProfileScreen/Sources/Settings/`). It has its own controller
  (`ViewControllerComponentContainer`, as `ChatListV2Screen` is a tab root), component, data, rows, actions and
  tab-bar contract. Living in the same module, it uses profile v2's views as internal types, with no public API.
- **Pure rules in a new `SettingsModel` module**, beside ProfileModel, with host tests (the way `ChatListV2Model` sits
  beside the chat list v2 screen). It holds:
  - the section and row list from the data's facts;
  - the suggestion priority (Q §4.2);
  - the account limits (Q §1.4);
  - the tab badge (Q §1.3);
  - label formatting (Devices, Proxy, balances);
  - the switch's decision.
- **The shared page core** (§4.2) is new files in the ProfileScreen module. `ProfileScreenComponent.View` and the
  Settings view both use it.

### 4.2 The shared page core (the first slice)

"The header" in the user's choice is more than one function. Profile v2's screen view
(`ProfileScreenComponent.swift`, the view is lines 494–5957) moves its header through:
- the page scroller and its pull, release and touch rules;
- the per-frame pass `applyHeaderMotion(state:writer:)` in its three writer modes;
- the bake;
- the photo and its toggles;
- the island suck-in;
- the pattern;
- the gift orbits with their intro and bake;
- the music island, the club and the balance pill;
- the pocket and the top dimming;
- the content shift;
- the cards' backdrop sampling;
- the avatar upload overlay, story ring and avatar taps;
- the header's edit-mode switch.

From the view's method list this is roughly 2,000–2,500 of its ~5,500 lines (an estimate). It also includes stored
state the profile's layout reads.

**The rule.** One implementation of the header and the page's motion. A profile and Settings each plug into it:
- **Both supply** the content below the header (the cards) and the header's inputs.
- **Only the profile adds:**
  - the tabs and pane container, their pin and look switch;
  - the chat wallpaper;
  - the expansion loan;
  - the action buttons;
  - the info card;
  - selection;
  - the late posts pin.
- **Core and profile meet at:**
  - the pane's pinned fraction;
  - the search and editing flags;
  - the loan's hold;
  - the content-shift views;
  - the scroll chain's link;
  - the pass's `afterLayout` card resampling.

**Checked before Settings uses it.** The core lands as its own commit with profile v2's behaviour unchanged.
- **Tests:** profile v2's existing tests (ProfileModel, ProfileMotion, `ProfilePageScrollerTests`).
- **K2 recordings, before and after, read frame by frame:**
  - a push open;
  - the chat-title expansion and its return;
  - a fling and a caught fling;
  - the pull to the photo and back;
  - the suck-in into the island;
  - gifts orbiting through a settle;
  - a music profile (@monk) with the club;
  - edit mode in and out;
  - the scroll chain into the Media tab;
  - a context menu close (the lift).
- **Bake cost** (`TG_PROFILE_BAKE_LOG=1`): no worse.

### 4.3 Construction and data

- **Synchronous.** `TelegramRootController` builds the screen at launch, as today. It shows the header from the
  account peer as soon as that is known, and the cards when the data arrives. Today shows only the header until data
  (Q §1.1). Profile v2's `ProfileScreen` init is `async` and awaits data. Settings does not.
- **`ready`** fires on the first data and the avatar, as today (Q §1.1).
- **Data.**
  - The source is `peerInfoScreenSettingsData` (PeerInfoData) with the inputs today's controller and node give it
    (Q §2): accounts, sessions, notification exceptions, privacy, archived packs, `hasPassport`, and the stars and TON
    contexts with `load(force: true)`.
  - It returns `PeerInfoScreenData`. The header's snapshot comes from `ProfileSnapshotAdapter`'s My Profile branch.
    Only the status line differs (§2).
  - The rows come from the data through `SettingsModel`.
- **Liveness as today** (Q §2's table). A row that today reads `context.currentAppConfiguration` at layout (Money,
  Contacts, payments, Q §10 #19) may read the data's live `appConfiguration` instead (§6).

### 4.4 Rows and taps

- Every row of Q §4.1–§4.9 with its condition, label, badge and tap.
- **Taps** go through a Settings action router in profile v2's style (`ProfileActionRouter` plus handlers over an
  environment).
- **Push styles.** Each destination keeps today's style (Q §4.11). The trim push matters on iPad, where it replaces
  the detail.
- **Row kinds the card kit lacks** (Q §11 gap 5):
  - the account row: avatar, name, unread badge; a swipe reveals Logout, a long press shows the chat-list preview;
  - the "NEW" pill after a title;
  - the accent title badge;
  - an icon that loads later (mini apps);
  - the suggestion card: title, markdown text, warning style, links.

  They are built as card rows. Settings uses them, and nothing stops profile v2 using them later.
- **Animated sections.** A section that appears or disappears animates when the user caused it: a suggestion
  dismissed, an account added or removed, a bot added. Data traffic applies at once.

### 4.5 The tab-bar contract

All of Q §1.3–§1.6 and §11 gap 2:
- **The tab item:** title, icon or the primary account's avatar with other accounts, badge, VoiceOver, animation,
  `ringSelection`.
- **The account switcher:** the long-press menu, `tabBarItemContextActionType = .always`, Add Account with its limit.
- **The debug tap:** `tabBarItemDebugTapAction`.
- **Search from the tab:** `tabBarActivateSearch`.
- **Scroll to top** on re-tap.
- **The tab bar** hidden in edit mode and search.
- **The bottom:** inset and edge effect.
- **Cmd+0** opens Saved Messages.
- **No custom navigation data**, and the `willMove`/`didMove` behaviour.

The empty `updateBackgroundAlpha` behaviour (Q §10 #1) is not ported.

### 4.6 The outward contract

- **`TelegramRootController` holds the tab through a protocol.** Its three `is PeerInfoScreenImpl` checks (`openAppIcon`,
  `openContacts`, `openSettings`) and ChatController's five `as? PeerInfoScreenImpl` casts (accepting a suggested
  photo, Q §1.2) become checks on that protocol or on the stored reference. Either screen satisfies it. The `.accept`
  overloads and `parentController` that the accept toast reads are part of it.
- **The shared caches move out of the screen.** `getPrivacySettings()`, `getNotificationExceptions()` and the 2FA data
  (Q §1.2) move into a small service that `TelegramRootController` owns. Both screens write and read it. Profile v2's
  spec planned the same (its §4.6).
- **Outside callers:**
  - `openSettings(edit:)`;
  - `openBirthdaySetup`;
  - `openPhotoSetup` and `openAvatars`;
  - `openEmojiStatusSetup`;
  - `tg://settings/search` (and the other `tg://settings/…` links);
  - the chat list's photo suggestion.

  Each reaches the new screen with today's effect.

### 4.7 Search and edit

- **Search.** The bar's Search and `tabBarActivateSearch` open today's `SettingsSearchContainerNode` through profile
  v2's `ProfileSearch` host:
  - a Settings kind;
  - the eight inputs, with the FAQ preloaded;
  - the four presentation modes;
  - the long-press Copy Link.

  The results' list is today's, unchanged.
- **Edit.**
  - **Enter:** inline, from the bar's Edit, `openSettings(edit: true)`, or `openBirthdaySetup` (enters with the
    birthday picker open).
  - **Header:** from the core's edit mode, the same as My Profile v2's.
  - **Rows:** My Profile v2's edit sections (`profileMyProfileEditSections` and its rows), then Add Another Account
    with its Premium-aware comment, then Log Out.
  - **Leaving:** Done saves through My Profile v2's save; Cancel drops the drafts. The tab bar comes back either way.

### 4.8 Rollout switch

- **The flag:** `ExperimentalUISettings.settingsV2`, a Debug Settings row "Settings v2 [Restart App]", off by default.
- **The killswitch:** `ios_killswitch_disable_settings_v2`; any value turns v2 off.
- **Latched once at launch** for the primary account, with the last server value remembered until the server's
  configuration arrives, as `ChatListV2Switch`/`ChatListV2SwitchMemory` do
  (`ChatList/ChatListV2Model/Sources/ChatListV2Switch.swift`).
- `TelegramRootController` builds one screen or the other.
- **Independent of the profile v2 flag.** Settings v2 draws with profile v2's code either way. Its My Profile row opens
  whichever profile the profile v2 flag selects.

## 5. Slices, in order (the builder may split them further)

0. **Re-pin Q** at the branch's base; note the deltas in its header (§1 lists the known ones).
1. **The gifts' I1 and I2** (§2.4), each with a test that fails first, in their own commit.
   - **Flag on:** turn K2's Profile v2 flag on.
   - **Check the fixes on K2:** a grab mid-bake, gifts arriving during a page motion.
   - **Record the "before"** of §4.2 on this build.
2. **The shared page core** (§4.2):
   - profile v2 unchanged;
   - checked as §4.2 says against slice 1's recordings;
   - flag off: turn K2's Profile v2 flag off again.

   Then it is proposed to the user for master on its own (§2.4), and Settings builds on what lands.
3. **Settings at rest behind the flag:**
   - synchronous start;
   - header;
   - every row of Q §4.4–§4.9 with its taps and push styles;
   - the tab item without the switcher;
   - scroll to top;
   - the flag and killswitch.
4. **Accounts, suggestions and mini apps:** the new row kinds; the tab's long-press switcher and badge.
5. **Search and edit mode.**
6. **The outward contract:** the protocol, the cache service, and every Q §1.2 caller checked against both screens.
7. **Parity sweep:**
   - Q's list against both screens on K2;
   - iPad, iPhone Duo (reserved corners and the side inset, `docs/iphone-duo-layout.md`) and landscape;
   - VoiceOver;
   - Reduce Motion;
   - Night mode;
   - an account without a username, without a phone, and with a second account (if K2 has none, say so; do not add
     one).

**Verification.**
- **Tests:** `SettingsModel`'s host tests and profile v2's suites.
- **Build:** the app's debug build.
- **Motion and looks:** K2 recordings read from frame sheets (`AGENTS.md`, "Visual features and animations").
- **No local release build** (root `CLAUDE.md`).

## 6. Where Settings v2 differs from today, on purpose

Calls made here; each is the builder's to revisit if it costs parity.
- **The header is My Profile v2's** (§2). The exceptions are the status line and the status picker.
  - **Today's Settings has, and v2 keeps:** the "Public Photo" label on the expanded fallback photo (Q §3), as a
    parity item.
  - **Today's Settings never shows, and v2 shows:** the balance pill and the music island. They follow My Profile
    v2's rules.
  - **Avatar long press:** today's Settings has none; it behaves as My Profile v2's does.
- **Q §10's bugs that the new structure removes for free are not reproduced:**
  - #8: the mini-app icon fetch is started once per bot, not per layout;
  - #11: no search before data strands the tab bar;
  - #19: live configuration reads;
  - #1: the empty tab-bar alpha.
- **Kept, because they change behaviour:** the three account-limit rules (#16), the search's skipped frozen checks
  (#18) and the suggestions' dismiss timing (#9). Each is listed for the user, not fixed here.

## 7. Constraints

- **Rules from the root and profile v2 guides:**
  - no `UILabel` in new views (`MultilineTextComponent`; tint colour animates);
  - the system font with standard kerning (no `.kern`);
  - no `import Postbox` or `.postbox` in new files (`PostboxImportCheck.py`);
  - iPhone Duo's reserved corners read from the layout, never hard-coded.
- **The CoreList and profile v2 guides' traps apply** (`CoreList/CLAUDE.md`, `ProfileScreen/CLAUDE.md`):
  - every key the pass writes is written at every vertex;
  - read the state, never model layers, per tick;
  - offset writes during a drag keep the drag.
- **K2** (E643A78E-DB62-4DA4-9F54-BD0836F434AF) is a real signed-in account shared with the user.
  - Q §9 lists what must never be tapped (9.1), where to stop (9.2) and what to only open and back out of (9.3).
  - Check the screen before every tap.
  - Never capture the chat list.
  - Never Delete, Report, send, vote or pay.
  - Install only on K2 (and the iPhone 18 Pro simulator 3A36B4F5).
- **Git:** commit on `settings-v2`. Never push unless the user asks; slices 1–2 are proposed for master on their own
  (§2.4). Never stage the dirty `tgcalls` and `wallet-engine` gitlinks.

## 8. Left to the builder

- **The exact cut of the shared core** (§4.2): its types, files and interface, and how the profile's view and Settings'
  view hand it their parts. The rules in §4.2 bind; the shape does not.
- **Code layout:**
  - the layout of `Sources/Settings/`;
  - which card-kit types the new row kinds extend;
  - the Settings action router's handlers.
- **The tab-root protocol's name and members**, and the cache service's shape.
- **Animation of sections** beyond §4.4's rule (durations, curves): today's 0.4 s spring is the reference.
- **The order inside slices 3–7**, and further splits.
