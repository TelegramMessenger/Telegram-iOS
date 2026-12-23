# Q. The Settings tab: today's screen, inventoried for slice 9

2026-11-13. Spec §5.2 slice 9 moves the Settings tab off today's ASDK screen, `PeerInfoScreenImpl(isSettings: true)`, onto
a v2 screen (spec §4.9). This report was read from code only; nothing was built or run. It is slice 9's parity list, as O
was slice 7's and N slice 6's.

A §1.1 and §2.3, D §1.17 and §3, and E §1.6 map the tab at a high level. Their claims were re-read at HEAD;
corrections are marked "(A was …)". O §6.3 lists what the Settings list adds to My Profile's; this report takes that list
over.

**Pinning.** Every `file:line` is the worktree at HEAD `7b9f194672`.
- Since O's pin `7e5b1bf394`, the legacy sources changed in two places only: `PeerInfoScreenSettingsActions.swift`
  (`dd277279f3`, My Profile's entry) and three lines of `PeerInfoData.swift` (secret-chat music). So O's cites into PIS,
  PHN and AS still hold.
- A, D and E predate slice 0's moves; their line numbers are stale throughout.
- The branch's merge base with origin/master is `173b8a3821`.
- While this was written, another session had uncommitted edits in `ProfileScreenComponent.swift` (music). PSCC cites
  are HEAD's (`git show HEAD:…`); every other cited file was clean.
- "[inferred]" marks what was read but not traced to the end; "[not enumerated]" marks a list not claimed complete.

**Re-pinned 2026-11-20 at `858b81da6a`** (branch `settings-v2`, for Settings v2). The cited files changed in these
places since `7b9f194672`.

*Settings behaviour that changed:*
- **§1.3, the tab item (PIS:6783-6952),** changed in `6c8e6d6b9e`. With several accounts, a cold start used to wait
  for every account to open.
  - The avatar now comes from the primary account alone (`launchPrimaryAccountContext`, `launchAvatarPeer`) until
    `accountsAndPeers` emits. The other accounts' badge shows only then.
  - Both arrive through one signal, `avatarPeerAndOthersBadge`, under one lock, so a late launch value cannot follow
    the accounts' value.
  - The tab bar is ready once every tab has its image, which is why.
- **§4.4, Money's tap,** changed in `e777572b6c`. With `wallet_available` false, the app now asks for the app
  configuration once (5 s timeout) and shows "unavailable" only if it is still false. It guards repeats with
  `isRefreshingWalletAvailability`, and swaps `currentAppConfiguration` when the wallet turns out to be available.
- **§4.3, the account preview's `makeChatListController`,** gained `isSideList: false` in `abe752b998`. No behaviour
  change.

*Line shifts only:*
- **TRC (`TelegramRootController.swift`).** A removed import moves every cite after line 22 up by one (TRC:245 is now
  :244). The chat-list lines changed for chat list v2 cite nothing Q uses.
- **PIS (`PeerInfoScreen.swift`).** Cites shift by:
  - +1 for 418–5932;
  - 0 for 5943–6189;
  - +3 for 6190–6411;
  - +8 for 6412–6810;
  - +48 after 6837.

  6811–6836 is the tab-item code above.

*Changes that touch nothing Q cites:*
- `PeerInfoProfileItems.swift`: a bot's Invite row.
- `PeerInfoScreenDisplayGiftsContextMenu.swift`.
- PIS's other hunks: the profile tabs' unpin and the external share.
- SettingsUI: the device icons, the session screen and the theme preview. These are destinations, outside Settings
  v2's scope.

*Short names* for files Q cites by a short name:
- `SI` = `PeerInfoSettingsItems.swift`;
- `STA` = `PeerInfoSettingsTabActions.swift`;
- `PSA` = `PeerInfoScreenSettingsActions.swift`.

All three are in `PeerInfo/PeerInfoScreen/Sources/`.

**Screens.**

| Short | Screen | Defined by |
|---|---|---|
| **ST** | the Settings tab | `PeerInfoScreenImpl(isSettings: true)`, built by TRC:245, the only direct construction left (O's PSA:62 one became `pushPeerInfoController(.myProfile)` in `dd277279f3`) |
| **SE** | ST in edit mode | `state.isEditing` on ST |
| **MP** | My Profile (slice 7, on v2) | `.myProfile` through `pushPeerInfoController` (PSA:61-75) |

**Abbreviations.** PeerInfo paths are under `submodules/TelegramUI/Components/PeerInfo/`; `…/` is `PeerInfoScreen/Sources/`.

| Short | File | Short | File |
|---|---|---|---|
| PIS | `…/PeerInfoScreen.swift` | PID | `PeerInfoData/Sources/PeerInfoData.swift` |
| SI | `…/PeerInfoSettingsItems.swift` | PSA | `…/PeerInfoScreenSettingsActions.swift` |
| STA | `…/PeerInfoSettingsTabActions.swift` | AS | `…/PeerInfoScreenAvatarSetup.swift` |
| PHN | `…/PeerInfoHeaderNode.swift` | PAT | `…/PeerInfoAvatarTransformContainerNode.swift` |
| MI | `…/ListItems/PeerInfoScreenMemberItem.swift` | PAL | `submodules/PeerInfoAvatarListNode/Sources/PeerInfoAvatarListNode.swift` |
| NB | `PeerInfoPaneNode/Sources/PeerInfoNavigationButtons.swift` | PNF | `PeerInfoPaneNode/Sources/ProfileNavigationFlags.swift` |
| APC | `AccountPeerContextItem/Sources/AccountPeerContextItem.swift` | AU | `submodules/AccountUtils/Sources/AccountUtils.swift` |
| TRC | `submodules/TelegramUI/Sources/TelegramRootController.swift` | SAC | `submodules/TelegramUI/Sources/SharedAccountContext.swift` |
| TBC / TBN | `submodules/TabBarUI/Sources/TabBarController.swift` / `TabBarContollerNode.swift` | VC | `submodules/Display/Source/ViewController.swift` |
| SSI | `submodules/SettingsUI/Sources/Search/SettingsSearchableItems.swift` | SSN | `…/SettingsUI/Sources/Search/SettingsSearchItem.swift` |
| CC | `submodules/TelegramUI/Sources/ChatController.swift` | CLC | `submodules/ChatListUI/Sources/ChatListController.swift` |
| ORU | `submodules/TelegramUI/Sources/OpenResolvedUrl.swift` | ROUTE | `PeerInfoPaneNode/Sources/ProfileV2Routing.swift` |
| PSC / PSCC | `ProfileScreen/Sources/ProfileScreen{,Component}.swift` | PSI | `ProfileScreen/Sources/ProfileScreenInitialData.swift` |
| PBK / PSR | `ProfileScreen/Sources/Profile{BarKeys,Search}.swift` | PICV / PSSV | `ProfileScreen/Sources/Profile{InfoCardView,SectionStackView}.swift` |
| PBRC | `ProfileScreen/Sources/ProfileBotRowContents.swift` | PAE | `ProfileScreen/Sources/Actions/ProfileActionEnvironment.swift` |
| PMH / PAR | `ProfileScreen/Sources/Actions/Profile{MyProfileHandler,ActionRouter}.swift` | PSH | `ProfileScreen/Sources/Actions/ProfileSharingHandler.swift` |
| PME / PA | `ProfileModel/Sources/Profile{MyProfileEdit,Action}.swift` | | |

A "frozen check" is `presentAccountFrozenInfoIfNeeded`, which blocks the action on a frozen account.

Push styles (§4.11):
- **trim push:** PSA's `push` helper. It cuts the stack back to the tab bar controller, then pushes; on iPad it replaces
  the detail without animation.
- **plain push:** `controller.push`.

## 0. The flags the Settings mode reads

`isSettings` is set only by TRC:245. No `PeerInfoControllerMode` produces it, and `peerInfoScreenData` is never called
with it (PID:689-697 is A's dead `.settings` user kind). Most header checks read `isSettings || isMyProfile`; the
"ST only" column marks the ones that read `isSettings` alone.

| Where | Rule | ST only | Cite |
|---|---|---|---|
| Node | `isMediaOnly` false; header, avatar list and avatar container get the flag | – | PIS:258, :498-502, :520; PHN:294, :307 |
| Data | `peerInfoScreenSettingsData` with the node's promises; the node preloads exceptions, privacy, archived packs and 2FA configuration | yes | PIS:2225-2243 |
| Copy menu and emoji picker | `displayCopyContextMenu` and the picker-version `displayPremiumIntro` are installed only in the data branch | yes | PIS:2246-2340 |
| Not installed on ST | avatar long press, status intro, unique-gift tooltip, emoji-pack tooltip, forum link (else-branch closures) | yes | PIS:2355-2500 |
| Sections | `settingsItems` at rest; `settingsEditingItems` in edit mode | edit: shared with MP | PIS:5753, :5830 |
| Edit-section removal | the `.edit` section slides out left | yes | PIS:5816-5821 |
| Tab bar visibility | hidden in edit mode and in search | in practice | PIS:2809, :2142, :5360-5361, :5377-5378 |
| Bottom | edge effect at the intrinsic bottom inset, `contentInset.bottom`, content at least `height + 140 − bottom` | yes | PIS:5720-5725, :6058-6064 |
| Tab bar background alpha | follows the distance to the bottom (but see §10 #1) | yes | PIS:6122-6132; :7105-7108 |
| Pane expansion | always 0: no pane set, no pinned tabs | yes | PIS:6162-6163 |
| Bar row height | 60, never the form-sheet 68 | yes | PIS:6186 |
| Bar keys | `flags.isSettings`: left QR; right Search, Edit | yes | PIS:6212; NB:91-95 |
| Snapping | 0 or 140; in edit, 0 or the navigation height; no pane snap | – | PIS:6357-6390 |
| Animated relayout on data | phone/password suggestion flips and a change in the bot count | yes | PIS:2967-2977 |
| QR | `temporary` when phone discovery is off and there is no username; the bar's QR morphs | morph: yes | PIS:4850-4870 |
| Controller | stars and TON contexts, `load(force: true)` | yes | PIS:6748-6764 |
| Controller | sessions, accounts, tab-bar item, back button item | – (MP runs them pushed, O §11 #23) | PIS:6783-6952 |
| Controller | `customNavigationData` nil; no `attemptNavigation` | yes | PIS:6674-6680, :7022 |
| Controller | `willMove` / `didMove` handling; `preheatQrCode()` on appear | yes | PIS:7102-7121, :7236-7238 |
| Controller | navigation height from the bar's frame | yes | PIS:7285 |
| Controller | key shortcut Cmd+0 → Saved Messages | yes | PIS:7360-7389 |
| Expansion | never a chat → profile destination | yes | `PeerInfoExpansionPolicy.swift:12-13`; PIS:7264-7272 |
| Expansion | a source for the QR screen | yes | PIS:7244-7262 |
| Header layout | editing field height 60; no buttons; no cover animate-in; marks include Premium | – | PHN:113, :662-663, :672, :714-733 |
| Header layout | phone • @username subtitle; subtitle fades with the title; gifts-cover left inset 57; under-header alpha not driven; subtitle hit target | yes | PHN:1315-1325, :1890-1892, :2538, :2591, :2980-2984 |
| Header layout | no wallet pill | yes | PHN:695, :2107 |
| Header layout | no music (`profileMusic` needs `isMyProfile` for the account) | yes | PHN:231-233 |
| Header layout | editing fields enabled | – | PHN:745; PHE:178-183 |
| Avatar | no long press (`isGestureEnabled = !isSettings`); no first-transition animation | yes | PAT:363, :464 |
| Avatar | "Public Photo" label on the expanded photo | yes | PAL:1720-1727 |
| Avatar upload | `updateAccountPhoto` / `updateFallbackPhoto` | – | AS:867-877 |
| Save | the self branch | – | PIS:1768 |
| Personal channels | refreshed on every `viewDidAppear` | – | PIS:6498-6520, :7233 |
| Birthday confetti | off | – | PIS:6475 |

## 1. Entry and lifetime

### 1.1 Construction and ownership (TRC)

- **Construction.** `addRootControllers` builds ST as the last tab (TRC:245-253).
  - `tabBarItemDebugTapAction` pushes `debugController` (TRC:246-251). The tab bar fires it after 10 taps on the item,
    each within 0.4 s of the previous one (TBC:176-191).
  - `parentController = self`, the root controller (TRC:252), so only ST has a `parentController`. AS's `.accept`
    toast reads it (AS:940-944).
- **Ownership.** The root controller holds ST as `accountSettingsController: PeerInfoScreen?` (TRC:86, :262). It
  re-appends ST on every `updateRootControllers` (TRC:267-283).
- **Tab order.** Contacts (absent when the News tab shows), Calls, News, Chats, Settings.
- **Selected tab.** A restored legacy `SettingsController` selects the last tab (TRC:236-257). ST's own account switch
  never feeds that path, so the new account opens on Chats (§1.4).
- **Synchronous.** ST is constructed synchronously at app start. Its data arrives later, and the screen shows only the
  header until then: `settingsItems` returns `[]` while `data` is nil (SI:35-37).
- **Ready.** `ready` fires on `data != nil`, the avatar being ready, `storiesReady`, and the pane container being ready
  (PIS:6083-6097).

### 1.2 Callers from outside

| Caller | Cite | Calls | Effect on ST |
|---|---|---|---|
| `tg://settings` (empty path) | ORU:1038-1047 | `rootController.openSettings(edit: false)` | pops to root, selects the tab by `is PeerInfoScreenImpl` (TRC:944-953) |
| Search / links `edit`, `edit/first-name`, `edit/last-name`, `edit/bio` | SSI:158-205 | `openSettings(edit: true)` | selects the tab, then `activateEdit()` (TRC:955-957) |
| Search / link `search` | SSI:144-154 | `openSettings(edit: false)`, then after 0.1 s `getSettingsController()?.tabBarActivateSearch()` | ST's search (PIS:7400-7402), the only caller of it (§5) |
| Search / link `emoji-status` | SSI:314-329 | `(getSettingsController() as? PeerInfoScreen)?.openEmojiStatusSetup()` the next turn | `openSettings(.emojiStatus)` → picker (PIS:7391-7393) |
| Search / link `profile-photo` | SSI:332-345 | `openPhotoSetup` → ST's `openAvatarSetup`; on upload start, `openSettings(edit: false)` | loads the node if needed and waits 0.1 s (PIS:7163-7175) |
| Search / link `profile-photo/use-emoji` | SSI:347-365 | `AvatarEditorScreen`, then ST's `updateProfilePhoto` / `updateProfileVideo` through the protocol | ST uploads |
| Chat list's "set a profile photo" suggestion | CLC:1777-1830 | `openPhotoSetup`; the upload toast aims at ST's tab (`is PeerInfoScreen`, CLC:1798); its View → `openAvatars()` | TRC:968-972 lays ST out, then opens the gallery |
| Birthday privacy screen's "add birthday" | `SelectivePrivacySettingsController.swift:1661` | `openBirthdaySetup()` | TRC:960-962 → `updateIsEditingBirthdate(true)` + `.edit` (PIS:7395-7398) |
| Accepting a suggested photo or video in a chat | CC:1454-1530 | `accountSettingsController as? PeerInfoScreenImpl` → `updateProfilePhoto(_:mode: .accept, uploadStatus:)` / `updateProfileVideo(…mode: .accept…)` (non-protocol) | upload; the success toast's info → `parentController?.openSettings(edit: false)` (AS:940-944) |
| Privacy-settings cache | TRC:172-178; readers CC:1420, SAC:3607, :3814, CLC:6767, `BusinessLinksSetupScreen.swift:716`, SSI:4623 | `getPrivacySettings()` returns ST's node promise | written back by the Privacy screen's callback (PSA:117-118) |
| Notification-exceptions cache | TRC:176-178; SSI:4584 | `getNotificationExceptions()` | ST's node promise (preloaded, PIS:2226-2230) |
| `openAppIcon` / `openContacts` | TRC:393-406, :924-942 | select the tab by `is PeerInfoScreenImpl`, then push a theme or contacts screen | – |

`activateEdit()` callers: TRC:956 (above), plus the bar's Edit (§3).

### 1.3 The tab bar item (controller init, PIS:6783-6952)

| Item | Rule | Cite |
|---|---|---|
| Title | `Settings_Title` | PIS:6925-6936 |
| Icon | `Chat List/Tabs/IconSettings`; the Holiday variant under `useSpecialTabBarIcons()` | PIS:6919-6923 |
| Animation | `"TabSettings"`, unless the avatar shows or Reduce Motion is on | PIS:6939-6948 |
| Avatar | only with other accounts: the **primary** account's 31 × 31 avatar (3 pt inset), or its letters, drawn `.alwaysOriginal`, `ringSelection = true` | PIS:6830-6905 |
| Badge | "!" when a notification-permission warning or a `validatePhoneNumber` / `validatePassword` suggestion is present; else the other accounts' unread total (`compactNumericCountString`), only with `displayNotificationsFromAllAccounts` | PIS:6807-6828, :6926-6936 |
| Badge VoiceOver | `VoiceOver_TabBar_AttentionRequired` for "!", none for the number | PIS:6934-6936 |
| Liveness | live: presentation data, notification authorization, notice, suggestions, avatar, unread | PIS:6925 |
| Back button title | `Common_Back` for pushed screens, refreshed on a strings change | PIS:6951, :7015-7017 |

### 1.4 The account switcher

| Gesture | Behaviour | Cite |
|---|---|---|
| Long press on the tab item | `tabBarItemContextActionType = .always`, against `.whenActive` [inferred: the menu opens on an unselected tab]. TBC passes `(sourceView, gesture)` to `tabBarItemContextAction`. | PIS:6805; TBC:251-257; VC:73-77 |
| The menu | Built only when the primary account is known. Items in order: **Add Account** (`Chat/Context Menu/Add`) → `openSettings(.addAccount)`; the **current account** (`AccountPeerContextItem`, does nothing); a separator when there are others; **each other account** → `switchToAccount`. Anchored with `SettingsTabBarContextReferenceContentSource` (actions above the item) and presented in the global overlay. | PIS:7305-7357, :7421-7440 |
| A menu row | Avatar, name, then the emoji status or a Premium star after the name. A long name fades out under that badge instead of an ellipsis. No unread count. | APC:101-178 |
| Double tap | `tabBarItemHasDoubleTapAction()` is false, so the switch-to-first-other-account body is dead | PIS:7291-7303 |
| Switching | `accountsAndPeers.set(.never())`, then `sharedContext.switchToAccount(id, fromSettingsController: nil)`. The new root restores no settings controller and opens on Chats [inferred]. | STA:67-70; SAC:1958-1984; TRC:236-257 |
| Add Account (menu, list row, edit row) | Limit 3, or 4 when this account or any non-test account is Premium; test accounts are not counted. At the limit, `PremiumLimitScreen(.accounts)` is pushed on the main window's navigation controller, and its action replaces it with `PremiumIntroScreen(.accounts)`. Otherwise `beginNewAuth(testingEnvironment)`. | PSA:225-263 |

### 1.5 What identifies the tab

- **Concrete class:**
  - `rootTabController.controllers.firstIndex(where: { $0 is PeerInfoScreenImpl })` at TRC:398 (`openAppIcon`), :936
    (`openContacts` fallback) and :951 (`openSettings`).
  - `accountSettingsController as? PeerInfoScreenImpl` at CC:1454, :1462, :1488, :1524, :1530.
- **Protocol:** CLC:1798 (`$0 is PeerInfoScreen` in the tab bar, for the upload toast's arrow); SSI:321, :353, :359
  (`getSettingsController() as? PeerInfoScreen`).
- **Stored reference:** `TelegramRootController.accountSettingsController` (TRC:86); `getSettingsController()`
  (TRC:168-170).

### 1.6 Lifetime hooks

| Hook | ST behaviour | Cite |
|---|---|---|
| `viewDidAppear` | `didAppear` the next turn; refresh personal channels; `preheatQrCode()` | PIS:7226-7238 |
| `viewWillDisappear` | cancels a pending logout-confirmation text fetch; commits pending undo toasts; dismisses the emoji-status picker | PIS:7146-7157 |
| `willMove(toParent: nil)` | `movingInHierarchy`; tab bar background alpha 1 (calls `super.willMove(toParent: parent)`, D's bug) | PIS:7102-7109 |
| `didMove` | to nil: reset the header expansion after 0.1 s; else update the navigation | PIS:7111-7121 |
| `present` | commits pending undo toasts first | PIS:7140-7144 |
| Re-tap on the selected tab | `scrollToTop`: the pane container first, else the content offset back to 0, animated | PIS:6955-6957, :3020-3024; TBC:216-228 |
| Theme | the app's presentation data; the chat theme is skipped for the account | PIS:6959-6995 |

## 2. Data: `peerInfoScreenSettingsData` (PID:863-1131)

The signal is a `combineLatest` of 20 inputs (PID:999-1027). It emits nothing until every input has a value, so the rows
appear only once the controller's account and session promises have emitted.

**Liveness.** "live" means the input keeps updating while ST is shown; "once" means a single value, refreshed only where
noted.

| Input | Source | Liveness | Read by | Cite |
|---|---|---|---|---|
| `peer`, `cachedData` | `viewTracker.peerView(account, updateData: true)` | live | header; Set Username; photo titles; emoji rows; Premium gate; edit rows; rating | PID:1000 |
| `accountsAndPeers` | controller: `activeAccountsAndPeers(context)`; Int32 = that account's `renderedTotalUnreadCount` | live; frozen at `.never()` after a switch | accounts section; edit comment; tab bar | AU:10-50; PIS:6799, :7093 |
| `activeSessionsContextAndCount` | controller: `activeSessions()` + `webSessions()`, other-session count | live | Devices label; Devices and Privacy destinations; search | PIS:6783-6797, :7094 |
| `privacySettings` | node: `.single(nil)`, then `requestAccountPrivacySettings()` | once; replaced by the Privacy screen's callback | edit privacy comments; QR `temporary`; Privacy destination; search | PIS:2231, PSA:117-118 |
| `proxySettings`, `inAppNotificationSettings`, `experimentalUISettings` | `accountManager.sharedData` | live | proxy row only; the other two never read | PID:864-868 |
| `notificationExceptions` | node: empty list, then `notificationExceptionsList()` | once | Notifications destination; search | PIS:2226-2230 |
| `notificationAuthorizationStatus`, `notificationWarningSuppressed` | DeviceAccess (foreground-aware), notice key | live | Notifications "!" | PID:870-894 |
| `contactsWarning` | contacts access + notice + `synchronizeContacts` | live | Contacts "!" | PID:844-861 |
| featured packs, `archivedStickerPacks` | `featuredStickerPacks()`; node: nil, then `archivedStickerPacks()` | live / once | unused / search and the dead `.stickers` destination | PID:1006, :1035; PIS:2232 |
| `hasPassport` | `context.twoStepAuthData.hasSecretValues` | once at context start; refreshed by Privacy's `updatedTwoStepAuthData` | Passport row | PIS:2238-2241; `TelegramUI/Sources/AccountContext.swift:629-638`; PSA:123-131 |
| `appConfiguration` | `ApplicationSpecificPreference(appConfiguration)` | live | only `qr_login_camera`; the rows read `context.currentAppConfiguration` at layout (§10 #19) | PID:1041-1044 |
| suggestions | `getServerProvidedSuggestions()` (Postbox view + dismissed set) | live | `.phone` section; tab badge | PID:1009; `TelegramCore/Sources/Suggestions.swift:121-123` |
| `userLimits` | `engine.data.get(UserLimits ×2)`, picked by `peer.isPremium` | once | edit bio limit | PID:1010-1013 |
| `hasPassword` | `.single(nil)`, then `twoStepVerificationConfiguration()` | once [inferred: the request's signal was not read] | `suggestPasswordSetup` only with `.setupPassword` | PID:896-911, :1046-1048 |
| `isPowerSavingEnabled` | `automaticEnergyUsageShouldBeOn` | live | Power Saving label | PID:1014-1018 |
| `hasStories` | `PeerStoryListContext(account)` state | live | `storyListContext`, unused (no panes) | PID:913-922, :1094 |
| `bots` | attach-menu bot cache, `.showInSettings` | live | `.apps` rows | PID:926-954 |
| `personalChannel` | `peerInfoPersonalOrLinkedChannel` | live | edit Personal Channel | PID:1022 |
| `starsState`, `tonState` | controller's `starsContext` / `tonContext` (`load(force: true)` at init) | live | Stars, TON, Send a Gift rows | PID:956-967; PIS:6748-6764 |
| `businessConnectedBot` | `BusinessConnectedBot(account)`; peer `get` per id | live id, once per peer | edit Chat Automation label | PID:985-997 |
| `walletBalance` | `walletContext.state` in phase `.wallet` | live | Money label | PID:969-981 |
| `profileGiftsContext` | a new `ProfileGiftsContext(account)` per call | live | the header's gift cover only; no longer MP's (7b) | PID:983, :1116 |

**Node and controller extras.**
- Expiring stories and upload progress: live; drive the story ring.
- `requestRecommendedBots(account)`: on every creation (PIS:2660-2662).
- `refreshMessageTagStats(account)`: Saved Messages' tags, unused on ST (PIS:2631).
- `state.personalChannels`: on every appear (PIS:6498-6520).
- `context.isPremium`: read at layout (SI:288, :327).

**The app's update state is not in Settings.** No row or badge reads it. `ApplicationContext` presents
`updateInfoController` on its own (`TelegramUI/Sources/ApplicationContext.swift:591-597`).

## 3. Header: ST against MP

| Item | ST | MP (today's, O §2) | Cite |
|---|---|---|---|
| Title | `displayTitle`; collapses into the bar's title (0.6) | same | PHN:1283-1311 |
| Subtitle | "+phone • @username" (formatted phone, regular 17, white); fades as the title collapses; no pane status | the constant "online"; swaps to the pane status | PHN:1315-1345, :1548-1555, :1890-1892 |
| Subtitle long press | Copy Phone Number / Copy Username menu (`makeContextMenuController`), toasts. Expanded avatar: only the pressed one. The hit target is the raw subtitle container. | none | PHN:483-507, :2980-2984; PIS:2246-2281 |
| Marks | fake, scam, emoji status, Premium star (unless Premium is disabled), verified, bot-verification emoji | same | PHN:713-733 |
| Emoji status tap | `EmojiStatusSelectionController` anchored at the status icon, current status preselected, expiry as its top title, 1 s throttle; **a collectible status opens the picker too** (no gift view) | Premium intro / unique gift | PHN:1104-1122, :1170; PIS:2284-2340 |
| Premium star tap | the same picker | `PremiumIntroScreen(.profile)` | PHN:1042-1048 |
| Level badge | `starRating` → `ProfileLevelInfoScreen` | same | PHN:1468-1540 |
| Gifts on the cover | `PeerInfoGiftsCoverComponent` over ST's own gifts context; top-left room 57 pt (the QR key); a unique gift → `openUniqueGift` → `GiftViewScreen(.profileGift(account, gift))`, else `t.me/nft/<slug>` | same, own context | PHN:2525-2567; PIS:2505-2574 |
| Collectible cover | `.status` subject, no animate-in | animates in once | PHN:669-675 |
| Colour cover | `.peer` with `profileColor` | same | PHN:684-691 |
| Music strip / wallet pill | never | own music; pill at ≥ 1e8 | PHN:231-233, :695, :2107 |
| Avatar | 100 pt at `statusBarHeight + 22`; story ring for own stories; upload overlay | same | PHN:649, :751; PIS:2664-2735 |
| Avatar tap | own expiring stories → story viewer; else expand the photo (or the gallery when it does not fit); while uploading, cancels the upload | same | PIS:1631-1676 |
| Avatar long press | **none** (`isGestureEnabled = !isSettings`) | gallery preview + Report Profile Photo | PAT:455-464 |
| Expanded photo | bottom shadow 88; "Custom Photo / Video" on a personal photo; ST adds "Public Photo / Video" on the fallback, and on the first item a label with the public photo's thumbnail that jumps to the last item | no "Public" label | PHN:1787-1790; PAL:1711-1745, :1211-1213 |
| Pull | −32 pt expands the photo; pulling again opens the gallery | same | PIS:6288-6300 |
| Expansion morph | never a destination; the bar's QR is a source | – | PIS:7244-7272 |
| Bar keys | left **QR**; right **Search**, **Edit**. Editing: Cancel, Done. The title clears two right buttons. | right Post Story, Edit | NB:84-95; `9fb76143c7` |
| QR | `makeChatQrCodeScreen(self, temporary:)`. `temporary` when `phoneDiscoveryEnabled == false` and there is no username. From the bar: `prepareForNavigationExpansion`, then pushed as `expansionQrCodeToPush`; a second tap while preparing is ignored. | the username row's icon, never temporary | PIS:4839-4870, :7244-7262 |
| Search | hides the bar row; title alpha 0; the edge effect is `statusBarHeight + 10` tall | – | PHN:741, :852-858 |
| Scrolled state | background switch at a 0.5 step, its distance 100 pt shorter; snap 0 / 140; a background colour without pane mixing | same snap | PHN:888-900; PIS:6357-6375 |

## 4. Rows (`settingsItems`, SI:34-370)

Section order is `SettingsSection` (SI:19-32). Only non-empty sections show. Section spacing is 24 pt, and the first
section sits 12 pt lower (PIS:5727, :5756-5759). A section added during an animated layout fades in (PIS:5777-5781).
Every disclosure row has an arrow. Rows have no long press except the accounts. Row ids are not in display order.

### 4.1 `.edit`

| Row (class, id) | Condition | Icon / label | Tap | Cite |
|---|---|---|---|---|
| Set / Change Emoji Status (Action 0) | the account (`data.peer`) is Premium | `Settings/SetEmojiStatus`, or `EditEmojiStatus` with a status | `.emojiStatus` → `headerNode.invokeDisplayPremiumIntro()` → the picker (§3), sourced at the credibility view (§10 #6) | SI:51-69; PSA:281-282; PHN:509-511 |
| Change Profile Colour (Action 1) | same | `Premium/BoostPerk/CoverColor` | `.profileColor` → `editingOpenNameColorSetup` → frozen check → `UserAppearanceScreen` (plain push) | SI:71-73; PSA:283-284; PIS:4125-4134 |
| Set Photo or Video / Change Profile Photo (Action 2) | always | `Settings/SetAvatar`; the title follows `profileImageRepresentations` | `.avatar` → `openAvatarForEditing()`: frozen check, picker, Delete when photos exist (§6.1) | SI:44-49, :76-78; PSA:55-56; AS:506-560 |
| Set Username (Action 3) | no username | `Settings/SetUsername` | `.username` → frozen check → `usernameSetupController` (trim push) | SI:80-84; PSA:220-224 |

### 4.2 `.phone`: one suggestion, by priority

| Suggestion | Rows | Taps | Cite |
|---|---|---|---|
| `.gracePremium` | Info 0, warning style, **hard-coded English** title and markdown text; Action 1 "Restore Subscription" (English) | `.premiumManagement` → `openExternalUrl(subscriptionManagementUrl)`, external unless `tg://` or `?start=`; nothing for an empty URL | SI:87-91; PSA:292-301 |
| `.validatePhoneNumber` (the user branch) | Info 0 `Settings_CheckPhoneNumberTitle(phone)` + markdown text; Action 1 `Settings_KeepPhoneNumber(phone)`; Action 2 `Settings_ChangePhoneNumber` | a link → `openFaq(Settings_CheckPhoneNumberFAQAnchor)`; **Keep → `dismissServerProvidedSuggestion(validatePhoneNumber)` at once**; Change → `.phoneNumber`: frozen check, `PrivacyIntroController(.changePhoneNumber)`, proceed → `replaceTopController(ChangePhoneNumberController)` | SI:92-104; PSA:208-219 |
| `.validatePassword` | Info 0 (links do nothing); Action 1 Keep Password; Action 2 Try Entering Password | **Keep → dismiss `validatePassword` at once**; Try → `.rememberPassword` → `TwoFactorDataInputScreen(.rememberPassword)` (modal in large layout); success → dismiss `validatePassword` | SI:105-113; PSA:270-280 |
| `.setupPassword` and no password | Info 0; Action 2 Set Up | `.passwordSetup` → `makeSetupTwoFactorAuthController` (trim push) **and dismiss `setupPassword` 0.6 s later, whether or not it is set up** | SI:114-120; PSA:145-154; PID:1046-1048 |

### 4.3 `.accounts`: only when another account exists

| Row | Content | Tap | Swipe | Long press | Cite |
|---|---|---|---|---|---|
| Each **other** account (Member, `.account`) | avatar, name, generic height, no status line; label = the account's unread total when > 0 (`.badge`) | `.open` → `switchToAccount` (§1.4) | reveal **Logout** (`Settings_Context_Logout`, destructive; `availableActionsForMemberOfPeer` with no peer gives `.logout`) → `logoutAccount`: `logoutConfirmationText`, then "Log out?" alert, Cancel / Log Out → `logoutFromAccount` | `accountContextMenu`: a context preview of that account's **chat list** (temp context, `previewing`) with **Mark All As Read** (when unread; **acts at once**) and **Logout** (→ the same alert) | SI:122-147; MI:166-215; STA:18-107; PID:2576-2580 |
| Add Account (Action 100, plus icon) | – | `.addAccount` (§1.4) | – | – | SI:149-151 |

With one account, Add Account is only in the edit list and the tab menu.

### 4.4 `.myProfile`, `.wallet`, `.proxy`

| Row | Condition | Label / badge | Tap | Cite |
|---|---|---|---|---|
| My Profile (Disclosure 0) | always | – | `.profile` → `pushPeerInfoController(.myProfile)` in a main-actor `Task`, plain push (v2 MP since 7b; A was "a new `PeerInfoScreenImpl(isMyProfile:)` with Settings' gifts context") | SI:154-156; PSA:61-75 |
| Money (Disclosure 0) | `WalletConfiguration.isAvailable` (`context.currentAppConfiguration`) | the wallet balance when > 10 000 000 nano (0.01), padded to 2 decimals, TON style; **"NEW" pill after the title, always** | `.wallet` → `makeWalletScreen` (trim push); unavailable → toast `Wallet_Unavailable` | SI:158-178; PSA:310-315 |
| Proxy (Disclosure 0) | `proxySettings.servers` non-empty | enabled with an active server: Telegram / Web / SOCKS5; else Disabled | `.proxy` → `proxySettingsController` (plain push) | SI:180-197; PSA:59-60 |

### 4.5 `.apps`: mini apps shown in Settings

| Row | Content | Tap | Cite |
|---|---|---|---|
| Each attach-menu bot with `.showInSettings` (Disclosure, id = the bot's id) | title `shortName`. Icon: the `.iOSSettingsStatic` icon at 30 × 30 through `renderAttachAppIcon`; its fetch is started on **every** build of the list (§10 #8). Title badge "NEW" (accent) for `.notActivated` or `.showInSettingsDisclaimer`. | `openBotApp`: maximize a minimized web app of that bot from `.settings`. Else, `.notActivated` / disclaimer → `webAppTermsAlertController` → accept → `acceptAttachMenuBotDisclaimer` and/or `addBotToAttachMenu(allowWrite)` → open. Open = `standaloneWebAppController(.settings, fullSize, forceHasSettings)`, flat modal, pushed; an "added" toast 0.3 s later on install. | SI:200-225; PIS:3062-3173 |

### 4.6 `.shortcuts`

| Row (id) | Condition | Label / badge | Tap | Cite |
|---|---|---|---|---|
| Saved Messages (1) | always | – | `navigateToChatController(.peer(self))`; also Cmd+0 | SI:227-229; PSA:78-87 |
| Recent Calls (2) | always | – | `CallListController(.navigation)` (trim push) | SI:230-232; PSA:88-89 |
| Contacts (21) | `isNewsFeedEnabled(currentAppConfiguration)`, i.e. when News took Contacts' tab | red "!" when `contactsWarning` | `ContactsController(.navigation)` (trim push) | SI:233-238; PSA:90-91 |
| Devices (3) | always | sessions unknown: "". QR login on: "Scan QR" with no other session, else count + 1. Off: "" or count + 1. | `recentSessionsController(active, web, websitesOnly: false)` once sessions are known | SI:240-253; PSA:92-100 |
| Chat Folders (4) | always | – | `makeFilterSettingsController(modal: false)` | SI:254-256; PSA:101-103 |

### 4.7 `.advanced`

| Row (id) | Label / badge | Tap | Cite |
|---|---|---|---|
| Notifications and Sounds (0) | red "!" + VoiceOver attention when `shouldDisplayNotificationsPermissionWarning` | `notificationsAndSoundsController(exceptionsList)`; needs `globalSettings` | SI:258-266; PSA:104-107 |
| Privacy and Security (1) | – | `privacyAndSecurityController`. Its callbacks write back `privacySettings`, `blockedPeers`, `hasTwoStepAuth` and the 2FA data. Public photo set / remove → `openAvatarForEditing(.fallback)` / `openAvatarRemoval(.fallback)`. | SI:267-269; PSA:108-144 |
| Data and Storage (2) | – | `dataAndStorageController` | SI:270-272; PSA:155-156 |
| Appearance (3) | – | `themeSettingsController` | SI:273-275; PSA:157-158 |
| Power Saving (6) | On / Off | `energySavingSettingsScreen` | SI:277-279; PSA:285-286 |
| Language (4) | the language's `localizedName`, else `Localization_LanguageName` | `LocalizationListController` | SI:281-284; PSA:159-160 |

### 4.8 `.payment`

`isPremiumDisabled` comes from `PremiumConfiguration` over `context.currentAppConfiguration` (SI:286-287).

| Row (id) | Condition | Label | Tap | Cite |
|---|---|---|---|---|
| Telegram Premium (100) | `!isPremiumDisabled \|\| context.isPremium` | "" | `makePremiumIntroController(.settings)` (plain push) | SI:288-292; PSA:161-163 |
| Your Stars (102) | `starsState` and (`!isPremiumDisabled \|\| balance ≠ 0`) | the balance when ≠ 0 | `makeStarsTransactionsScreen(starsContext)` | SI:293-309; PSA:302-305 |
| My GRAM (103) | `tonState` with balance ≠ 0 | the TON balance | `makeStarsTransactionsScreen(tonContext)` | SI:310-326; PSA:306-309 |
| Telegram Business (104) | as Premium | "" | frozen check → `makeBusinessSetupScreen` | SI:327-331; PSA:287-291 |
| Send a Gift (105) | `starsState` and (`!isPremiumDisabled \|\| stars > 0`) | "" | frozen check → `contactBirthdays` (take 1) → `makePremiumGiftController(.settings(birthdays))` (plain push) | SI:332-338; PSA:164-176 |

There is no "Gifts" row: a user's own gifts are MP's tab. The cover's gifts are §3's.

### 4.9 `.extra` and `.support`

| Row (id) | Condition | Tap | Cite |
|---|---|---|---|
| Telegram Passport (extra 0) | `hasPassport` | `SecureIdAuthController(.list)` (plain push) | SI:341-345; PSA:183-184 |
| Apple Watch (extra 1) | `hasWatchApp`, hard-coded false: **never** | `watchSettingsController` | SI:346-350; PID:1072 |
| Ask a Question (support 0) | always | Alert with no title, `Settings_FAQ_Intro`: **FAQ** → `openFaq()`; **OK** → `supportPeerId()` (requested at tap) → push `ChatController(support)` (trim push) | SI:353-355; PSA:187-203 |
| Telegram FAQ (1) | always | `openFaq()`: `cachedFaqInstantPage` (lazy, `setupFaqIfNeeded`), a loading overlay after 0.15 s, then `openResolvedUrl(.instantView(…, anchor))`, pushed | SI:356-358; PSA:204-205, :319-360 |
| Telegram Features (2) | always | `openTips`: a loading overlay, `resolvePeerByName("TelegramTips")`, then `navigateToChatController` | SI:359-361; PSA:206-207, :362-381 |

### 4.10 Destinations no row reaches

The `PeerInfoSettingsSection` cases are listed at PIS:167-205.
- `.edit` → the bar's Edit path (PSA:57-58).
- `.stories` → `PeerInfoStoryGridScreen(.saved)` (PSA:76-77).
- `.stickers` → `installedStickerPacksController` with the preloaded archived packs (PSA:177-182).
- `.watch` → the dead row (PSA:185-186).

### 4.11 Push style per destination

| Style | Destinations |
|---|---|
| Plain push (`controller.push`) | proxy, profile, premium, premiumGift, passport, logout, bot apps, the Privacy-dependent avatar flows |
| Trim push (PSA:24-53; its loop compares the node with a controller, D's bug, still at PSA:34) | stories, recentCalls, contacts, devices, chatFolders, notifications, privacy, passwordSetup, dataAndStorage, appearance, language, stickers, watch, the support chat, phoneNumber, username, rememberPassword, powerSaving, businessSetup, stars, ton, wallet |
| Navigate | savedMessages, tips (`navigateToChatController`) |
| Other | FAQ (`openResolvedUrl` push); addAccount (main window or new auth); premiumManagement (external URL) |

## 5. Search

### 5.1 Triggers

- **The bar's Search key** (NB:93; PIS:2159-2160).
- **`tabBarActivateSearch()`** (PIS:7400-7406). Its only caller is the `search` searchable item: `tg://settings/search`,
  which runs `getSettingsController()?.tabBarActivateSearch()` 0.1 s after selecting the tab (SSI:144-154).
- **There is no tab-bar search button.** TBN shows one only for a `tabBarSearchState` (TBN:322-337), and nothing calls
  `updateTabBarSearchState` (VC:278, :786).

### 5.2 Activation and dismissal (PIS:5126-5383)

- The bar row hides.
- `setupFaqIfNeeded`.
- Only with `globalSettings` (§10 #11): `SearchDisplayController(.navigation)`, placeholder `Settings_Search`, no
  background, glass field, holding a `SettingsSearchContainerNode`.
- The glass close replaces the slot's search icon.
- The bar goes into `headerNode.searchBarContainer` and the results into `searchContainer`.
- The tab bar hides.
- Deactivate: tooltips dismissed (commits pending undo toasts), the tab bar shown again, a 0.4 s spring relayout.

### 5.3 Inputs (PIS:5216-5223)

| Input | Value | Note |
|---|---|---|
| FAQ | the cached FAQ URL | |
| Notification exceptions, archived packs, privacy | snapshots of `globalSettings` | taken once in the search source (SSI:4288-4292) |
| `hasTwoStepAuth` | the node's promise | nil until Privacy and Security has been opened (PSA:121-122) |
| 2FA configuration | the preloaded `twoStepAccessConfiguration` | |
| Sessions | the active and web session contexts | |

### 5.4 Source

`settingsSearchableItems` (SSI:4260-4482) builds 300 item ids. The groups:
- privacy 81, data 52 (incl. `data/proxy…`), notifications 43, appearance 32;
- premium 13, edit 11, power-saving 8, profile-color 7, my-profile 7, calls 6;
- stars 5, language 5 + one per localization, folders 5, devices 5, qr-code 3;
- send-gift 2, profile-photo 2, business 2;
- one each: ton, saved-messages, passport (only with `hasTwoStepAuth`), ask-question, faq, features, privacy-policy,
  delete-account, emoji-status, search, `debug/crash_reports`;
- stickers [not enumerated].

FAQ items come from the cached FAQ page (`faqSearchableItems`). There is no Money, Contacts or mini-app item.

### 5.5 Display

| State | What shows | Cite |
|---|---|---|
| Empty query | recent items: header with **Clear** → `clearRecentSettingsSearchItems`; swipe **Delete** → `removeRecentSettingsSearchItem`. Then the FAQ items under a FAQ header. | SSN:362-427; `SettingsSearchRecentItem.swift:211-216` |
| A query | token match over the title, its alternates and the breadcrumbs after the first. Hidden items are excluded, except for the query `#all`, which lists every item, a hidden one titled by its id. Results are the settings items, then the FAQ ones; an icon only on the first of a run. | SSI:4538-4572; SSN:324-353, :431-452 |

### 5.6 Selection

- The pick is recorded as a recent (`addRecentSettingsSearchItem`), then `item.present` runs (SSN:310-321).
- `.push` → **plain** `controller.push`.
- `.modal` → presented in the window as a modal sheet; the search closes when it completes.
- `.immediate` → presented.
- `.dismiss` → the search closes.
- Cite: PIS:5156-5181.

**Long press on a result:** a context menu with **"Copy Link"** (hard-coded English). It copies `tg://settings/<id>` and
shows the link-copied toast (PIS:5183-5214; `SettingsSearchResultItem.swift:158`).

**`tg://settings/<path>`** uses the same items through `handleSettingsPathUrl` (SSI:4574-4619), with fresh inputs and
no ST.

### 5.7 Where search differs from the rows

| Item | Search | Row | Cite |
|---|---|---|---|
| Ask a Question | opens the support chat at once | the FAQ alert first | SSI:4171-4186 vs PSA:187-203 |
| Add Account | `beginNewAuth` directly, no limit or Premium screen. Listed only while `count + 1 < maximumNumberOfAccounts` (3), counting test accounts, never 4 for Premium. | PSA's 3/4 rule (§1.4) | SSI:367-382, :4270-4274; `AccountUtils.swift:7` |
| Business | `PremiumIntroScreen(mode: .business)` | Business setup | SSI:759-768 |
| Username | modal | pushed | SSI:233-241 |
| Change number | proceeds by **push** | replaces the intro | SSI:212-228 |
| Frozen checks | none anywhere in SSI | – | SSI (grep `presentAccountFrozen`: none) |
| Passport | gated on `hasTwoStepAuth` | gated on `hasPassport` | SSI:4448-4460 vs SI:341 |

## 6. Edit mode from ST

### 6.1 Entering, header, leaving

- **Entering.** The bar's Edit (`.edit` → `activateEdit`, PIS:1757-1758, :2808-2834), `TRC.openSettings(edit: true)`
  (§1.2) or `openBirthdaySetup` (§1.2, with the picker open).
- **On entry.** The tab bar hides; an expanded photo collapses; the content cross-dissolves except the bar
  (PIS:2809-2850).
- **Header.**
  - Editing avatar with a camera glyph.
  - "Set Photo" / "Change Photo" → `requestOpenAvatarForEditing(true)`: "Cancel upload?" `AlertScreen` while uploading
    (since `ad784c6ff0`), else `openAvatarForEditing`.
  - First and last name fields (enabled by `isSettings`).
  - Cites: PHE:80-197; PIS:1678-1717.
- **Avatar uploads.** O §7 applies unchanged (AS:506-560, :860-877).
- **Leaving.** Done saves (PIS:1760-1858, O §6.4); Cancel drops the drafts with no confirmation (PIS:2134-2141). Either
  way the tab bar comes back (PIS:2142).
- **Snap.** 0 or the navigation height (PIS:6357-6365).

### 6.2 Rows (`settingsEditingItems`, SI:372-576)

Sections: help, bio, birthday, info, account, logout. Its `isMyProfile` parameter is never read.

| Section | Rows | ST against MP |
|---|---|---|
| help, bio, birthday, info | O §6.2's rows exactly: the name help; the bio and its privacy comment; Birthday, picker, Remove and privacy comment; Phone, Username, Your Colour, Personal Channel, Chat Automation and its comment | same (v2 MP has them, PME:64-90) |
| account | **Add Another Account** (Action 5, accent, centred) → `.addAccount` (§1.4). Comment 6: `Settings_AddAnotherAccount_Help`, or `_PremiumHelp` when this account (non-test) or any non-test other account is Premium. | **ST only** (SI:544-563) |
| logout | **Log Out** (Action 7, destructive, centred) → `.logout` → `logoutOptionsController(canAddAccounts: true, phoneNumber)` (plain push); nothing without a phone | **ST only** (SI:565-567; PSA:264-269) |

`personalChannels` for the Personal Channel row is fetched on every `viewDidAppear` (PIS:6498-6520, :7233). The save
path is the self branch (PIS:1768-1858): the name, the bio (limit check, errors swallowed), and the birthday (flood
alert).

## 7. Panes and tabs

ST shows **no tabs**:
- The data's `availablePanes` is `[]` (PID:1088).
- The pane container and its header are at alpha 0 (PIS:5893-5904).
- `effectiveAreaExpansionFraction` is pinned at 0 (PIS:6162-6163), so the bar never shows a pane set and the background
  never mixes to the plain colour (PIS:6100-6110).

Nothing appears under the last row (Support). The content is padded to `height + 140 − bottom inset`, so the header can
always collapse, and `contentInset.bottom` clears the tab bar (PIS:6058-6064). The bottom edge effect sits over the tab
bar's band (PIS:5720-5725). `hasStories` creates a story list that no pane reads (PID:1094).

## 8. What changed since the research base (`8961b32c9f`)

**Commits on the three Settings files** (the requested `git log`):

| Commit | Date | Change |
|---|---|---|
| `dd277279f3` | 2026-11-13 (branch, slice 7b) | Settings ▸ My Profile → `pushPeerInfoController(.myProfile)`. It no longer constructs `PeerInfoScreenImpl` or shares ST's `profileGiftsContext` (PSA:61-75). |
| `aa3a52338c`, `2454c5255e` | 2026-11-10 (branch, slice 0) | moves only: PeerInfoData and PeerInfoCommon out of the module |
| `d0fee788db` | 2026-11-06 (master) | **The Contacts row gated on `isNewsFeedEnabled`** (SI:233-238); `ContactsController(mode: .navigation)` (PSA:90-91). TRC brings back a Contacts **tab** when the News tab is off (TRC:218-224, :272-274). `openContacts` selects that tab, else selects ST and pushes `pushedContactsController` (TRC:924-942). `getContactsController()` prefers the tab's (TRC:157-162). |

**Other master commits on ST's surface:**

| Commit | Date | Change |
|---|---|---|
| `7a4b3d10e2`, `4e76f87cf3`, `e25e74fea7`, `9d5705d82a`, `980a0893f6` | 2026-11-08..12 | The account switcher menu's row (APC + a new `AccountPeerContextItemTitleLayout` with tests): a Premium star no longer clips; a long name fades out under the status or star instead of an ellipsis, wider, gone before the badge. |
| `ad784c6ff0` | 2026-11-12 | "Cancel upload?" and photo removal confirmations moved from action sheets to `AlertScreen` (PIS:1678-1712; AS:759-824). |
| `9fb76143c7` | 2026-11-08 | The title clears the wider of the bar's two sets. ST's Search + Edit still clear two. |
| `93bcf02f8b`, `072170f1fc`, `bcf9f0972e` | 2026-11-08 | header status layout with an empty name; keys follow a switched pane; level-badge glyph centring |
| `338c51f8b0`, `462c06bb5c` | 2026-11-11 | TBN: a stale hardware-keyboard bar inset is cleared for every screen; the first-responder check covers every window |

**Branch commits outside PeerInfo** (from `git log 8961b32c9f..HEAD` on SSI, TabBarUI, TRC, PAL and AccountUtils):

| Commit | Change |
|---|---|
| `60d81f7f4d` (2026-11-12) | Search's `my-profile*` items open My Profile through the async `pushPeerInfoController`; `my-profile/edit` calls `activateEdit()` a turn after the push, in the same continuation. ST's own items are unchanged. |
| `164bf3a3c8` (2026-11-11) | one line in PAL for the v2 expanded photo |

## 9. Checking on K2 (a real signed-in account)

### 9.1 Commits on tap, with no confirmation: never tap

| What | Effect | Cite |
|---|---|---|
| An **account row** (tap) and an **other account** in the tab's long-press menu | switches the account at once | SI:137-138; PIS:7340-7346 |
| **Mark All As Read** in an account row's long-press preview | marks every chat read on **the other account** | STA:24-31 |
| **Keep +number** / **Keep password** (suggestion rows) | dismisses the server suggestion for good | SI:99-101, :108-110 |
| **Set Up** (password suggestion) | dismisses `setupPassword` 0.6 s after merely opening | PSA:145-151 |
| **Done** in SE after touching the name, bio or birthday (Remove included) | saves (leave with **Cancel**) | PIS:1760-1858 |
| A pick in the **emoji status picker** | sets the status [inferred: the picker's `.statusSelection` mode was not read past its construction] | PIS:2312-2339 |
| A personal channel in Personal Channel's picker | saves at once | PIS:4136-4168 |
| A **search result** `language/set/<code>` | applies the language at once | SSI:4085-4095, :4145-4160 |
| A **search result** "Add Account" (`edit/add-account`) | `beginNewAuth`, no limit | SSI:367-382 |
| A **search result** "Ask a Question" | opens the support chat, no alert | SSI:4171-4186 |
| A **search result** that applies on selection inside its screen (notification sounds, birthday, personal channel) | saves on selection | SSI:1679-1685, :4628-4641, :261-299 |
| **Any** search selection | is written to recents (local); Clear and the swipe Delete edit them | SSN:310-321 |
| **Ten fast taps** on the Settings tab item | opens Debug Settings, whose toggles act on tap | TBC:176-191; TRC:246-251 |

### 9.2 Confirms first: stop at the alert, sheet or limit screen

| Action | Stop at | Cite |
|---|---|---|
| **Add Account** (row 100, the edit row, the tab menu) | do not tap: it starts `beginNewAuth` or shows the Premium limit screen (whose action leads to purchase) | PSA:225-263 |
| **Log Out** (edit) | `logoutOptionsController`, a screen of options ending in Log Out: never its final action | PSA:264-269 |
| An account row's swipe **Logout** and the preview's **Logout** | the "Log out?" alert | STA:72-107 |
| **Ask a Question** | the FAQ-intro alert: OK opens the support chat | PSA:187-203 |
| A mini app marked NEW / disclaimer | the terms alert: accepting installs it to the attach menu | PIS:3151-3172 |
| **Restore Subscription** (grace period) | leaves the app for the subscription URL: do not tap | PSA:292-301 |
| Avatar picker's Delete; Set Photo while uploading | `AlertScreen` | AS:759-824; PIS:1678-1712 |
| Search `edit/log-out` and `delete-account` | modal logout options; `deleteAccountOptionsController`: never proceed | SSI:386-403, :4466-4478 |

### 9.3 Opens a screen that changes state inside: open, look, back out

- **Set Username; Change Profile Colour** (apply inside).
- **Set Photo:** picker, camera, editor; never confirm.
- **Change Number / Try Password:** never proceed or enter.
- **Proxy:** never toggle Use Proxy or pick a server; it can cut the connection.
- **The `.advanced` screens:** Notifications (reset all inside), Privacy (never toggle; delete account inside), Data
  and Storage (clear cache), Appearance, Power Saving, Language (a tap applies).
- **Shortcuts:** Recent Calls (a row calls), Contacts, Devices (terminate sessions; Scan QR logs in a device), Chat
  Folders.
- **Payments:** Premium, Stars, GRAM, Send a Gift (all buy), Business (toggles), Money (send).
- **Passport:** its password; delete inside.
- **A mini app** already installed.
- **QR:** share inside.
- **A gift on the cover:** `GiftViewScreen` (wear, transfer, sell).
- **My Profile:** O §10 applies.
- **SE's rows:** O §10.3.
- **Bio and Birthday privacy:** never toggle.
- **Read-only:** FAQ (Instant View), Telegram Features (the TelegramTips chat; never Join), Saved Messages,
  `ProfileLevelInfoScreen`, the copy menu (clipboard only), the search's Copy Link, the tab's long-press menu (dismiss),
  `debug/crash_reports` (Crash Logs).

### 9.4 State to read on K2 before planning

- **Accounts:** whether K2 has a second account; without one, §4.3 and the tab avatar never show.
- **Profile:** Premium; an emoji status (plain or collectible); a username (Set Username's presence); pinned unique
  gifts (cover); a star rating; own stories; the public (fallback) photo.
- **Server suggestions** present (§4.2).
- **Settings rows:** proxy servers, attach-menu bots in Settings, Passport values, wallet availability and balance,
  Stars and TON balances, News feed config (the Contacts row), notification authorization (the "!" marks).

## 10. Surprises and today's bugs

**Tab and controller**
1. **`TabBarControllerImpl.updateBackgroundAlpha` is empty** (TBC:285-286). ST's bottom-distance tab-bar alpha
   (PIS:6122-6132) and its willMove reset (PIS:7105-7108) do nothing today. A port can drop them, or decide to make
   them work.
2. The tab menu's current-account row does nothing. The double-tap switch is dead (`tabBarItemHasDoubleTapAction` is
   false, PIS:7291-7303).
3. Switching accounts from ST passes `fromSettingsController: nil`, so the new account opens on Chats (STA:69;
   SAC:1984) [inferred].
4. The tab "!" ignores `.setupPassword` and `.gracePremium`, which the list shows (PIS:6926-6933 vs SI:87-120). The
   numeric badge has no VoiceOver value.
5. `accountContextMenu` reads `accountsAndPeers` with `take(1) |> deliverOnMainQueue` into a local, then uses it on the
   next line. It works only because the delivery is synchronous on the main queue; otherwise the gesture is cancelled
   (STA:42-64) [inferred].

**Rows**

6. **Set / Change Emoji Status anchors the picker on the credibility icon view.** With a status set, the status is
   drawn in `titleStatusIconView`, so the picker's source and destination is the empty (or verified) credibility view
   (PHN:509-511, :714-733) [inferred].
7. The Premium grace block is hard-coded English (SI:88-89).
8. **Mini apps: `freeMediaFileInteractiveFetched(…).startStandalone()` runs on every `settingsItems` call**, i.e. every
   layout (SI:215). `appSettings` is read from **the account's** cached data, so it is always nil for the bot
   (PIS:3076-3079) [inferred].
9. **Set Up password dismisses its suggestion whether or not a password is set** (PSA:145-151).
10. Mixed push styles (§4.11): proxy, premium, gift, passport, logout and My Profile stack on top; the rest replace the
    detail on iPad [inferred effect]. The `push` helper's identity test compares the node with a controller (PSA:34).
11. **Search before data can strand the tab bar.** Without `globalSettings`, `activateSearch` hides the bar row
    (PIS:5142) but creates no search (PIS:5149). It still hides the tab bar, because `controller` is unwrapped at the top
    (PIS:5130-5132, :5359-5361).
    - The row comes back in the same call: the trailing layout runs the header with `isSearching` false (PHN:741).
    - The tab bar stays hidden: `deactivateSearch` returns early without a `searchDisplayController` (PIS:5367-5370),
      until edit mode's Done or Cancel shows it again.
    - Reachable only if Search is tapped before the first data [inferred].
12. The `.edit` section's slide-out (PIS:5816-5821) never runs: the section always holds Set Photo [inferred].
13. Unreachable destinations `.edit`, `.stories`, `.stickers`, `.watch` (§4.10). Loaded and unused:
    `unreadTrendingStickerPacks`, `inAppNotificationSettings`, `experimentalUISettings`, `storyListContext`;
    `requestRecommendedBots` and `refreshMessageTagStats` for the account on ST (PID:864-868, :1035, :1094;
    PIS:2631, :2661).
14. The subtitle with an empty phone becomes " • @username" (PHN:1315-1319) [inferred: accounts without a phone].
15. Relayouts are animated only for the phone and password suggestion flips and a change in the bot count. Accounts,
    grace and password setup appear without animation (PIS:2967-2977).

**Search**

16. **Three account-limit rules:**
    - PSA's 3 or 4 with Premium, test accounts excluded (PSA:225-247);
    - search's `count + 1 < 3`, test accounts counted (SSI:4270-4274);
    - search's Add Account calls `beginNewAuth` with no check (SSI:367-382).
17. **The Passport search item needs `hasTwoStepAuth`**, which stays nil until Privacy and Security is opened; `delete-account` gets
    `hasTwoStepAuth ?? false` too (PSA:121-122; SSI:4448-4478).
18. Search skips every frozen check. Ask a Question skips the FAQ alert. Business opens the Premium intro. "Crash Logs"
    (`debug/crash_reports`, English) is visible to every user. `#all` lists hidden items. "Copy Link" is English.
    (SSI:4384-4392, :4539; PIS:5192.)

**Data**

19. The Money, Contacts and payment gates read `context.currentAppConfiguration` at layout, not the data's live
    `appConfiguration`, so a config change shows only on the next relayout (SI:158, :233, :286) [inferred].
20. `hasPassport` comes from `context.twoStepAuthData`, set once at context start (`AccountContext.swift:629-638`). A
    Passport value added elsewhere shows only after Privacy refreshes it.
21. ST creates its own `ProfileGiftsContext` per data call (PID:983). After 7b it serves only the cover.

## 11. What v2 already has, and the gaps

**Reusable as is:**

| Piece | v2 source | Use for ST |
|---|---|---|
| My Profile's edit page | `profileMyProfileEditSections` / `…RowAction` / `profileMyProfileSave` (PME:64-136); facts and rows drawn with today's icons and labels by `myProfileEditFacts` / `myProfileEditRow` (PSCC:3372, :3456-3530 at HEAD) | SE's help…info sections, then append the account and logout sections |
| My Profile's edit session | `ProfileEditSession.MyProfileForm` holds the drafts (bio, birthday, the picker's state; ProfileEditSession.swift:45-75, :113-124); `saveMyProfile` is today's Done: limit check, name, bio, birthday flood alert (:147-161) | SE's drafts and Done unchanged |
| My Profile's header model | `ProfileSnapshotAdapter`'s `isMyProfile` branch: status "online", `rowContext.isMyProfile` (`ProfileSnapshotAdapter.swift:258-267`) | the place for ST's phone • @username status |
| My Profile's flows | `ProfileMyProfileHandler`: change number, username, colour, personal channel, chat automation, the privacy links (PMH:16-137) | SE's rows; Set Username and Change Profile Colour at rest |
| Avatar setup for the account | `ProfileAvatarSetup` → `updateAccountPhoto` (`Actions/ProfileAvatarSetup.swift:400-405`; 7b Task 4) | Set Photo row; SE's photo |
| Disclosure rows | `ProfileDisclosureRowContent`: icon, title, value as text, label badge, attributed (balances), image, round badge; arrow; title icon (PBRC:136-330) | most §4 rows |
| Cards and comments | `ProfileSectionStackView` (sections of rows, header, comment footer with links), `ProfileInfoCardView` (action rows with leading icons, centred action rows) (PSSV:10-80; PICV:21-66) | every section; Add Account / Log Out |
| Router | `ProfileActionRouter` + per-domain `ProfileActionHandler`s over `ProfileActionEnvironment` (push, present, toast, frozen check) (PAR:17-46; PAE:230-249) | a settings-destinations handler and an accounts handler |
| Search host | `ProfileSearch`: `SearchDisplayController` lifecycle, hosts, expansion refusal (PSR:15-60) | add a Settings kind |
| Bar keys | `ProfileBarKeys` on today's `peerInfoNavigationButtonSets` (PBK:1-141) | add the Settings flags |
| Personal channels refresh | `refreshPersonalChannelsIfNeeded` (PSC:857) | SE |
| Header pieces | level badge, gifts (orbits, slice 8a), story ring, upload overlay, photo pager | ST's header |

**Gaps (what slice 9 must add):**

1. **Synchronous construction.**
   - **Problem.** `ProfileScreen`'s public init is `async` and failable. It awaits `ProfileScreenInitialData.load`'s
     first `PeerInfoScreenData` (PSC:131-137; PSI:89-111). The only other init is internal and needs that initial data
     (PSC:139).
   - **What ST needs.** TRC builds ST synchronously and puts it in the tab bar at once (TRC:245-253). The settings
     signal waits on 20 inputs. A path that starts with no data, as today's header-only start does, is needed.
   - **Data call.** PSI hard-codes `peerInfoScreenData(isSettings: false)` (PSI:146-170). ST needs
     `peerInfoScreenSettingsData`, together with the node's promises: accounts, sessions, exceptions, privacy, archived
     packs, `hasPassport`, and the stars and TON contexts with `load(force: true)`.
2. **The tab-bar contract.** None of it exists in v2:
   - `tabBarItem` (title, icon / avatar, badge, VoiceOver, animation, `ringSelection`);
   - `tabBarItemContextActionType = .always` and `tabBarItemContextAction`;
   - TRC's `tabBarItemDebugTapAction`;
   - `tabBarActivateSearch` / `tabBarDeactivateSearch`;
   - `scrollToTop`;
   - hiding the tab bar in edit and search;
   - the bottom edge effect and `contentInset`;
   - Cmd+0;
   - `customNavigationData` nil;
   - `willMove` / `didMove`.
3. **Protocol stubs.**
   - `openEmojiStatusSetup`, `openBirthdaySetup`, `openAvatarSetup`, `openAvatars`, `updateProfilePhoto` and
     `updateProfileVideo` are empty (PSC:894-931). Today only ST's are called (§1.2).
   - `twoStepAuthData` and `notificationExceptions` are `Promise(nil)`, never loaded (PSC:39-40), and
     `getNotificationExceptions()` reads them.
   - The non-protocol `.accept` overloads for CC:1454-1530 and the `parentController` the `.accept` toast reads.
4. **Tab identification.** TRC's three `is PeerInfoScreenImpl` checks and CC's five casts must become protocol checks
   or the stored reference (spec §4.6).
5. **Rows the card kit lacks:**
   - the **account row**: avatar, name, unread badge, swipe "Logout", long-press chat-list preview. v2's
     `ProfileMemberRowContent` has no swipe options;
   - the "NEW" pill after a title (`additionalBadgeLabel`);
   - the accent title badge (`.titleBadge`);
   - an **async icon** (`iconSignal`) for mini apps;
   - the **suggestion card** (`InfoListItem` title + markdown + warning style + links).
6. **Header behaviour v2 does not have:**
   - the phone • @username subtitle and its copy menu;
   - status and star taps opening `EmojiStatusSelectionController` (v2 routes them to `openPremiumIntro`);
   - no avatar long press;
   - the "Public Photo" label (no `isFallback` / `setByYou` in v2);
   - no music strip and no wallet pill on ST.
7. **The bar.**
   - `profileNavigationFlags` has no Settings parameter (PNF:8).
   - `ProfileBarKeys.perform` drops `.qrCode` (`default: break`, PBK:113).
   - v2's QR always passes `temporary: false` and plain-pushes (PSH:251-257). ST needs the `temporary` rule and the bar
     QR's expansion source (`PeerInfoQrCodeExpansionSource`, `prepareForNavigationExpansion`).
8. **Search.** `ProfileSearchKind` has no Settings case (PNF:23-42). The `SettingsSearchContainerNode` wiring is
   missing: eight inputs, the FAQ preload, the four presentation modes, the Copy Link menu.
9. **Destinations.**
   - About 35 `PeerInfoSettingsSection` cases and the account actions have no v2 `ProfileAction`s (PA:9-259 has none).
   - `ProfileActionEnvironment.push` is a plain push (PAE:234-236); ST's trim push for iPad master-detail is missing.
   - The FAQ cache and Tips resolution are missing.
10. **SE.** Append Add Another Account (with the Premium-aware comment) and Log Out to PME's sections. Wire
    `openBirthdaySetup` (enter edit with the picker open).
11. **Expansion policy.** ST must refuse to be a chat → profile destination and keep the QR source.

**Precedent for a tab root:** the News tab is an ASDK `ViewController` (`NewsScreen.swift:29`). No ComponentFlow
`ViewControllerComponentContainer` is a tab root today [inferred from TRC:206-264].
