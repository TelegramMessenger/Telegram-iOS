# Settings v2, plan 2: the Settings screen — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build the Settings tab as a new screen on the page core, with profile v2's look and CoreList scrolling and
parity with today's Settings tab, behind "Settings v2 [Restart App]" and a server killswitch.

**Architecture:**
- A `SettingsModel` module holds the pure rules: the sections and rows from the data's facts, the suggestion's
  priority, the account limit, the tab's badge, the labels, and the switch's decision. Tests run on the Mac.
- `SettingsScreen` (controller) and `SettingsScreenComponent` (view) live in ProfileScreen's `Sources/Settings/`:
  - the view hosts `ProfilePageCore` (`ProfilePageCoreHost`);
  - the controller serves it (`ProfilePageCoreController`);
  - the header comes from `core.layOutHeader`;
  - the rows are `ProfileSectionStackView` cards;
  - the taps go to today's destinations through a port of today's `openSettings(section:)`.
- `TelegramRootController` builds the new screen when the switch is latched on.

**Tech Stack:** Swift, UIKit, ComponentFlow, the page core (plan 1), TelegramCore signals, Bazel via `Make.py`.

**Spec:** `docs/superpowers/specs/2026-11-20-settings-v2-design.md` (§2, §4.1, §4.3–§4.8, §5 slices 3–7).
**Parity list:** `docs/superpowers/reports/2026-11-10-profile-v2/Q-settings-inventory.md` ("Q", re-pinned 2026-11-20).

## Global Constraints

- Plan 1's Global Constraints apply: git, K2 rules, the rules for new code, no change to profile v2's behaviour.
- **Today's Settings stays the default.** With the switch off nothing changes. `PeerInfoScreenImpl(isSettings: true)`
  is untouched.
- **The new screen's rows and taps follow Q exactly:** conditions, labels, badges, taps and push styles. Exceptions
  are only spec §6's.
- **No `UILabel`** in new views. Text is `MultilineTextComponent` or the card kit's.
- **The tab is built synchronously at launch.** Nothing on the launch path awaits data.
- **K2 checks never commit** (Q §9.1 never-tap list, §9.2 stop points):
  - never tap an account row;
  - never tap Keep, Set Up, Log Out, Add Account, a purchase or Done after touching a field.

## Review Focus

1. **The switch flipped on an account with other accounts:** the tab avatar, its badge and the long-press switcher
   (Q §1.3–§1.4). Task 4's K2 check, with a second account if K2 has one; otherwise ledgered as unchecked.
2. **The tab re-tapped while the page glides:** scroll to top halts the flight first. Task 3's K2 check.
3. **`tg://settings/edit` and `tg://settings/search` with the new tab:** the outside callers reach the new screen.
   Task 6's checks.
4. **Data arriving late** (a cold start): the header shows, the cards fade in, no row flickers between states. Task 3
   records a relaunch.
5. **Edit mode's Done after no change and Cancel after a change:** the drafts are dropped, and the tab bar comes back.
   Task 5's check (Cancel only; Done never after touching a field).

---

### Task 1: `SettingsModel`: rows, suggestions, limits, the badge, the switch

**Files:**
- Create: `submodules/TelegramUI/Components/Settings/SettingsModel/BUILD`
- Create: `submodules/TelegramUI/Components/Settings/SettingsModel/Sources/SettingsRows.swift`
- Create: `submodules/TelegramUI/Components/Settings/SettingsModel/Sources/SettingsSwitch.swift`
- Create: `submodules/TelegramUI/Components/Settings/SettingsModel/Tests/SettingsModelTests.swift`

**Interfaces** (public):
- **`struct SettingsFacts`.** Everything Q §4 conditions on, as plain values (no Postbox and no
  `PresentationStrings`):
  - the account: Premium, emoji status, username, phone, photo;
  - the suggestion (Q §4.2);
  - the other accounts (id, name, unread);
  - proxy: servers and the active one;
  - wallet: available, balance;
  - stars and TON balances;
  - the bots shown in Settings (id, short name, NEW);
  - passport;
  - sessions: other-session count, whether QR login is on;
  - news feed on, contacts warning, notification warning;
  - Premium disabled, frozen account;
  - power saving;
  - the language name.
- **`enum SettingsRow: Equatable`.** One case per row of Q §4.1–§4.9, carrying its label and badge values:
  - `.setEmojiStatus(hasStatus:)`, `.profileColor`, `.photo(hasPhoto:)`, `.setUsername`;
  - `.suggestion(SettingsSuggestion)`, `.account(SettingsAccount)`, `.addAccount`;
  - `.myProfile`, `.wallet(balance:)`, `.proxy(state:)`;
  - `.bot(SettingsBot)`;
  - `.savedMessages`, `.recentCalls`, `.contacts(warning:)`, `.devices(label:)`, `.chatFolders`;
  - `.notifications(warning:)`, `.privacy`, `.dataAndStorage`, `.appearance`, `.powerSaving(isOn:)`,
    `.language(name:)`;
  - `.premium`, `.stars(balance:)`, `.ton(balance:)`, `.business`, `.sendGift`;
  - `.passport`, `.askQuestion`, `.faq`, `.features`.
- `enum SettingsSection` in Q's order: `edit, phone, accounts, myProfile, apps, shortcuts, advanced, payment, extra,
  support`.
- `func settingsSections(_ facts: SettingsFacts) -> [(SettingsSection, [SettingsRow])]`, with empty sections left out.
- **The suggestion:** `enum SettingsSuggestion { case gracePremium, validatePhone(String), validatePassword,
  setupPassword }` and `func settingsSuggestion(serverSuggestions: [String], hasPassword: Bool?) -> SettingsSuggestion?`.
  The raw values are TelegramCore's `ServerProvidedSuggestion` ids, and the priority is Q §4.2's.
- **The account limit:** `func settingsAccountLimitReached(accounts: [(isPremium: Bool, isTest: Bool)], currentIsPremium:
  Bool, currentIsTest: Bool) -> Bool` (Q §1.4: 3, or 4 with Premium; test accounts not counted).
- **The tab's badge:** `func settingsTabBadge(notificationWarning: Bool, suggestion: SettingsSuggestion?,
  otherUnread: Int32, showsOtherAccounts: Bool) -> SettingsTabBadge`, with `enum SettingsTabBadge { case none,
  attention, count(Int32) }` (Q §1.3; "!" for validatePhone and validatePassword only).
- **The Devices label:** `func settingsDevicesLabel(otherSessions: Int?, qrLoginEnabled: Bool) -> SettingsDevicesLabel`,
  with `enum SettingsDevicesLabel { case empty, scanQR, count(Int) }`.
- **The switch:** `enum SettingsV2Switch { static func opensV2(debugFlag: Bool, killswitchPresent: Bool?, remembered:
  Bool?) -> Bool }` and `final class SettingsV2SwitchMemory` (UserDefaults, per account, the last killswitch value),
  as `ChatListV2Switch`/`ChatListV2SwitchMemory` do.

- [ ] **Step 1: Write the failing tests.** One per rule:
  - `testEditRowsFollowPremiumAndUsername`
  - `testOneSuggestionByPriority`
  - `testAccountsSectionOnlyWithOtherAccounts`
  - `testWalletRowNeedsAvailabilityAndShowsBalanceAboveACent`
  - `testProxyRowNeedsServers`
  - `testContactsRowOnlyWithTheNewsFeed`
  - `testPaymentRowsFollowPremiumDisabledAndBalances`
  - `testPassportOnlyWithValues`
  - `testAccountLimitThreeOrFourWithPremiumTestsNotCounted`
  - `testTabBadgeAttentionOnlyForPhoneAndPassword`
  - `testDevicesLabel`
  - `testSwitchOffWithKillswitchOrWithoutFlag`
  - `testSectionsInQsOrderWithoutEmptyOnes`

  Values come from Q §4 (for example, the wallet's threshold is 10 000 000 nano).
- [ ] **Step 2: Run them to see them fail** (`./build-input/bazel-9.2.0-darwin-arm64 test
  //submodules/TelegramUI/Components/Settings/SettingsModel:SettingsModelTests`; a host `swift_test`, as
  ChatListV2Model's). Expected: compile failure.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run them to see them pass.**
- [ ] **Step 5: Commit:** "Settings v2: the Settings model (rows, suggestion, limits, badge, switch), with tests".

### Task 2: The switch, the flag, and the screen's skeleton in the tab

**Files:**
- Modify: `submodules/TelegramUIPreferences/Sources/ExperimentalUISettings.swift`: add `settingsV2`, as `chatListV2` is
  added (default false, coding key, init, equality).
- Modify: the Debug Settings controller: a "Settings v2 [Restart App]" row after "Chat List v2". Find it by grepping
  for `chatListV2`.
- Modify: `AccountContext.swift` (TelegramUI): remember the killswitch per account, where
  `ChatListV2SwitchMemory` is written. Key `ios_killswitch_disable_settings_v2`.
- Modify: `submodules/TelegramUI/Sources/TelegramRootController.swift:244`: build `SettingsScreen` when the switch is
  latched on, else today's.
- Create: `Sources/Settings/SettingsScreen.swift`: the controller, built synchronously with the context.
- Create: `Sources/Settings/SettingsScreenComponent.swift`: the view, hosting `ProfilePageCore` and showing the header
  from the account peer.

**Interfaces:**
- `public final class SettingsScreen: ViewControllerComponentContainer, PeerInfoScreen`:
  - `init(context: AccountContext)`;
  - the protocol's members, as today's screen serves them (Task 6 completes them).
- **The latch:**
  - `latchSettingsV2(context:) -> Bool`, called once from `ApplicationContext` for the primary account, as
    `latchChatListV2` is;
  - `TelegramRootController` reads it through `SharedAccountContextImpl`.

- [ ] **Step 1:** Add the flag, the Debug row and the memory.
- [ ] **Step 2:** Add the latch, and use it in `TelegramRootController`.
- [ ] **Step 3: The skeleton.** The tab item is today's: title, icon, no avatar yet. The view installs the core; the
  header shows the account's name and avatar from `context.engine.data` (no `PeerInfoScreenData` yet).
- [ ] **Step 4: Check.** Build. On K2, flag on, relaunch: the Settings tab shows the v2 header. Flag off, relaunch:
  today's tab.
- [ ] **Step 5: Commit:** "Settings v2: the flag and killswitch, and the new screen's skeleton in the tab".

### Task 3: Settings at rest: the data, the rows, the taps

**Files:**
- Create: `Sources/Settings/SettingsData.swift`:
  - the inputs today's controller and node give `peerInfoScreenSettingsData` (Q §2): accounts, sessions, exceptions,
    privacy, archived packs, `hasPassport`, the stars and TON contexts with `load(force: true)`;
  - its signal → `SettingsFacts` + the header's `ProfileSnapshot` through `ProfileSnapshotAdapter`'s My Profile
    branch. The status line is "+phone • @username" (Q §3), and the subtitle's copy menu comes in Task 6.
- Create: `Sources/Settings/SettingsRowViews.swift`: `SettingsRow` → `ProfileSectionStackView` rows (today's icons from
  `PeerInfoSettingsItems.swift`, the labels' text and badges).
- Create: `Sources/Settings/SettingsActions.swift`: a port of `PeerInfoScreenSettingsActions.swift`'s
  `openSettings(section:)`.
  - Each destination keeps today's push style (Q §4.11).
  - The FAQ cache and the Tips are included.
  - The node's promises become the screen's.
- Modify: `SettingsScreenComponent.swift`:
  - lay out the header (`core.layOutHeader`, `reservesButtonsBand: false`, no buttons);
  - lay out the cards below;
  - the host's members (no tabs: pinned fraction 0, no pin, no chain);
  - the bottom inset over the tab bar;
  - scroll to top.

- [ ] **Step 1:** The data, and the header from the snapshot.
- [ ] **Step 2:** The rows and their taps (all Q §4 rows except accounts, the suggestion and the bots, which are
  Task 4's).
- [ ] **Step 3: Check on K2.**
  - Record a relaunch onto the tab (data arriving).
  - Open each destination once and back out (Q §9.3: open, look, back out).
  - Re-tap the tab while the page glides.
  - Ledger which rows K2 shows.
- [ ] **Step 4: Commit:** "Settings v2: Settings at rest (data, header, rows and their destinations)".

### Task 4: Accounts, the suggestion, mini apps, the tab's avatar and switcher

**Files:**
- Create: `Sources/Settings/SettingsAccounts.swift`. A port of `PeerInfoSettingsTabActions.swift`:
  - the switch;
  - logout with its alert;
  - the chat-list preview with Mark All As Read and Logout.
- Modify: `SettingsRowViews.swift` with the new row kinds (spec §4.4):
  - the account row: avatar, name, unread badge, a swipe that reveals Logout, a long press that shows the preview;
  - the suggestion card;
  - a bot row with a later-loading icon and a NEW title badge.

  These extend the card kit (`ProfileSectionStackView`'s row contents).
- Modify: `SettingsScreen.swift`:
  - the tab item's avatar and badge (today's `PeerInfoScreen.swift:6819-6952`, including the cold-start launch avatar
    from `6c8e6d6b9e`);
  - `tabBarItemContextActionType = .always` and the switcher's menu;
  - the debug tap.

- [ ] **Step 1:** The rows.
- [ ] **Step 2:** The tab item and the switcher.
- [ ] **Step 3: Check on K2.**
  - The rows K2 has (Q §9.4).
  - The long-press menu (dismiss only).
  - Never tap an account, Keep, Set Up or Add Account.
- [ ] **Step 4: Commit:** "Settings v2: accounts, the suggestion, mini apps, the tab's avatar and switcher".

### Task 5: Edit mode

**Files:**
- Create: `Sources/PageCore/ProfileMyProfileEditPage.swift`. My Profile's edit rows and facts move out of the profile's
  view (`myProfileEditFacts`, `myProfileEditRow`, `myProfileCommentText`) so both screens build them. This is a move,
  with K2's S10 re-recorded for profile v2.
- Modify: `SettingsScreenComponent.swift`:
  - **Entering:** inline. The core's header edit (`ProfileEditFieldsView` for the names, the photo button).
  - **Rows:** My Profile's edit sections, then Add Another Account with its Premium-aware comment, then Log Out.
  - **Leaving:** Done saves through `ProfileEditSession.saveMyProfile`; Cancel drops the drafts.
  - **The tab bar** is hidden while editing.
  - **The switch's slide:** `core.animateEditSwitchScroll`.
- Modify: `SettingsScreen.swift`:
  - `activateEdit()`;
  - `openBirthdaySetup()`, which enters edit mode with the picker open.

- [ ] **Step 1:** The move, with profile v2's S10 re-recorded.
- [ ] **Step 2:** Settings' edit mode.
- [ ] **Step 3: Check on K2.** Edit, then Cancel: in, out, the tab bar's return. Never Done after touching a field.
- [ ] **Step 4: Commit(s):** "Profile v2: My Profile's edit page shared (a move)", then "Settings v2: edit mode".

### Task 6: Search, the outward contract, the header's Settings-only taps

**Files:**
- Modify: `ProfileSearch.swift`. A Settings kind hosting today's `SettingsSearchContainerNode`:
  - the eight inputs, with the FAQ preloaded;
  - the four presentation modes;
  - Copy Link.
- Modify: `SettingsScreen.swift`:
  - **Search:** `tabBarActivateSearch`.
  - **The protocol:** `PeerInfoScreen`'s members, today's semantics. `privacySettings`, `twoStepAuthData` and
    `notificationExceptions` are the screen's promises (TRC's caches keep reading them).
  - **Outside callers:** `openEmojiStatusSetup`, `openBirthdaySetup`, `openAvatarSetup`, `openAvatars`,
    `updateProfilePhoto`/`Video`, including the `.accept` mode ChatController uses.
- Modify: `TelegramRootController.swift`. The three `is PeerInfoScreenImpl` checks become identity checks against
  `accountSettingsController`.
- Modify: `ChatController.swift`. The five casts go through a new `SettingsTabScreen` protocol in AccountContext
  (`updateProfilePhoto(_:mode:uploadStatus:)`, `updateProfileVideo(...)`, `parentController`), which both screens
  adopt.
- Modify: the header's Settings-only taps:
  - the status line's copy menu (copy phone / username);
  - the emoji status and Premium star open `EmojiStatusSelectionController`;
  - the QR key in the bar (`temporary` rule, Q §3).

  These are host taps (`pageCoreHeaderTapped`), no core change.

- [ ] **Step 1:** Search.
- [ ] **Step 2:** The protocol and the outside callers; TRC and CC.
- [ ] **Step 3:** The header's taps and the bar's keys.
- [ ] **Step 4: Check on K2.**
  - `tg://settings/search`, `tg://settings/edit`, `tg://settings/profile-photo` (open the picker, cancel);
  - the copy menu (dismiss);
  - the status picker (dismiss, never pick).
- [ ] **Step 5: Commit:** "Settings v2: search, the outward contract and the header's taps".

### Task 7: Parity sweep

**Files:**
- Modify: whatever the sweep finds.
- Create: `docs/superpowers/reports/2026-11-20-settings-v2-parity.md`. Q's list against the new screen: done, a ruled
  difference (spec §6), or not checkable on K2 (with why).

- [ ] **Step 1: Walk Q §0–§10 on K2** with the switch on, plus iPad, the iPhone Duo simulator if granted, landscape,
  VoiceOver labels and Night mode.
- [ ] **Step 2:** Fix what differs (TDD where a model rule is wrong).
- [ ] **Step 3: Notes.** Add a `CLAUDE.md` beside `Sources/Settings/` (what the screen is, its switch, how it hosts the
  core), and list it in the root guide's subsystem list.
- [ ] **Step 4: Commit:** "Settings v2: parity sweep and notes".
- [ ] **Step 5:** Final whole-branch review, and report to the user.
