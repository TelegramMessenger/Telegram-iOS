# Settings v2: parity with today's Settings (2026-11-20)

Settings v2 (`ProfileScreen/Sources/Settings/`) against today's `PeerInfoScreenImpl(isSettings: true)`, item by item
from the inventory `docs/superpowers/reports/2026-11-10-profile-v2/Q-settings-inventory.md` (Q). Branch `settings-v2`;
plan 1 (the shared page core) and plan 2 (the screen), with an independent review and parity sweep of each, and one
fix pass after the second. Off by default: Debug Settings ▸ "Settings v2 [Restart App]".

## At parity

| Q | Area | How v2 does it |
|---|---|---|
| §1.1 | Built at launch as the last tab, held by the root controller, `parentController` | `TelegramRootController` builds `SettingsScreen` when the launch latch says so; the tab is found by identity |
| §1.1 | `ready` on the first data | `SettingsScreen.ready` |
| §1.2 | `tg://settings`, `edit`, `search`, `emoji-status`, `profile-photo` (with the chat list's upload toast), the birthday privacy screen's "add birthday", `openAvatars`, the privacy and exceptions caches | the `PeerInfoScreen` members; `openAvatarSetup` passes `completedWithUploadingImage` through the photo setup |
| §1.2 | The chat's accepted suggested photo or video (and the legacy editor's) | `SettingsTabScreen` (AccountContext), adopted by both Settings tabs |
| §1.3 | The tab item: title, icon (holiday variant), animation, the primary account's avatar with other accounts, "!" or the unread total, VoiceOver, back title | `settingsTabItemSignal` (the image stays nil until it arrives) |
| §1.4 | The long-press switcher, Add Account's 3/4 limit, switching | `tabBarItemContextAction`, `settingsAddAccountLimit` |
| §1.6 | Toasts committed on disappear and before a presentation, the picker dismissed, the expanded photo reset when the tab is left, re-tap scrolls to the top, personal channels and the QR preheat on appear | `SettingsScreen` overrides |
| §2 | The data (`peerInfoScreenSettingsData` with its inputs) | `startData` |
| §3 | Name, "+phone • @username" and its copy menu, marks, the status picker from the status or the star (1 s throttle, current status, expiry title), the rating level, the gifts on orbits (grab, spin, a gift's screen and its Share to Story), the colour or collectible pattern, the avatar's own stories, the photo (expand, gallery, "Public Photo" on the fallback), the pull, no avatar long press, QR (temporary rule, expansion from its capsule), Search, Edit | the page core plus the Settings host's taps |
| §4 | Every row, in today's sections and order, with today's titles, icons, labels and badges ("NEW", "!", balances, Devices, Power Saving, Language, proxy); the suggestion notices and their actions; other accounts (tap, swipe → Log Out, long press → menu over that account's chat list); mini apps with their icons and "NEW" | `SettingsModel.settingsSections` and `SettingsRowBuilder` |
| §4.10-4.11 | Every destination and its push style (trim push, plain push, navigate, FAQ, Add Account, Premium management), frozen checks | `openSettings` |
| §5 | Search: today's `SettingsSearchContainerNode` with its eight inputs, the FAQ preloaded, its four presentation modes, Copy Link, the tab bar hidden | `SettingsSearch` |
| §6 | Edit mode inline: the photo button ("Cancel upload?" while uploading) and names, My Profile's sections (bio and privacy, birthday and picker, phone, username, colour, personal channel, chat automation), Add Another Account and its Premium-aware comment, Log Out; Done saves, Cancel drops; the tab bar hides | `SettingsEditPage` with `ProfileMyProfileEditPage` (shared with profile v2) |
| §7 | No tabs; the bottom edge over the tab bar | the page core's host without tabs; `bottomEdgeEffectView` |

## Deliberate differences (ledgered)

- The collapsed bar keeps the name and the status line: profile v2's look, which the user asked for, not today's
  subtitle fading away.
- Over a coloured look every card row takes the card style's colours (Log Out included).
- The photo setup flies into the avatar only through `completedWithUploadingImage`'s view (the chat list's toast);
  otherwise no fly-in onto the avatar (profile v2's Decision 3).
- Row changes caused by the data (a suggestion dismissed, a mini app or an account added or removed) animate with
  profile v2's spring; value changes apply at once.
- The gifts are live from the start (a tab never opens with a push).

## How it was checked on K2

- The real switch: Debug Settings ▸ "Settings v2 [Restart App]" on, a relaunch opens Settings v2; off, today's again.
- The page at rest and scrolled, the collapsed bar, edit mode (Edit, `tg://settings/edit`, Done untouched, Cancel),
  search (`tg://settings/search`), the QR screen, the copy menu, the status picker (`tg://settings/emoji-status`), the
  tab's switcher, Privacy ▸ Profile Photos ▸ Set Public Photo (the picker), the pattern, the bottom edge.
- With a DEBUG hook (`TG_SETTINGS_V2_FAKE_ROWS=1`): the suggestion notice and an other-account row (swipe to Log Out,
  a tap closing the reveal, a tap switching), in the card's colours over a coloured look.
- VoiceOver: the accessibility tree of the whole page (every row a button with today's label and value, "Attention
  required" on Notifications, the account's unread count, the "NEW" pills).
- Night: the simulator's appearance switched to dark and back; the page re-renders in the dark variant.
- Landscape (the scene rotated through `requestGeometryUpdate`; AXe takes the rotated coordinates, and a drag at x 60,
  inside the left safe inset, scrolled nothing while one over the cards did): today's and Settings v2 side by side, at
  rest, scrolled and collapsed. The bar keys sit in the same places, and the cards span the same x range in both
  screenshots (about 100–774 pt of 874). Settings v2's cards start lower, below profile v2's header. Rotating back to
  portrait while scrolled keeps the layout, and edit mode lays out in landscape.
- Cancel after a change (landscape): the last name cleared with the field's clear button, then Close. Edit mode is
  left, the name stays "Ali F", and edit mode opened again shows "F". Today's Cancel saves nothing and asks nothing
  either (PIS:1761, only `.done` saves). AXe's typed text reaches neither screen's name fields on K2 (today's and
  Settings v2's alike), so the change was a clear, not typing.
- A search query: K2's Russian layout types Cyrillic, so "Privacy" was inserted through lldb (`insertText:` on the
  first responder). Settings v2 lists "Privacy and Security" and "Privacy Policy". The first opens Privacy and
  Security, and Back returns to the results with the query kept. Today's screen does the same, step for step.
- The collapsed bar (found in these checks, fixed): the status line ran under the Search key, losing its last
  character. The title's room assumed two 44 pt icon keys on each side, while Settings has QR alone on the left and
  Search and a text Edit key (55 pt), 12 pt apart, on the right. Settings now measures its keys on both sides
  (`SettingsBarKeys.titleRoomInsets`, `profileTitleRoomInsets`). The docked title (name and status line) stays centred
  while it fits the room between them and otherwise slides into that room (`ProfileCollapse.titleShift`), as a
  navigation bar's title does. A status line wider than the whole room shrinks to fit it. The first fix faded the
  status line instead; the user ruled against hiding it ("The docked title horizontal position should be shifted to
  accommodate for the header button space"). On K2 the docked title slides 15 pt left and shows the whole
  "+971 … • @ali_11123" line. Profile v2's room stays centred, so its title does not move.
- Accent icons over a coloured look (the user's note): Change Emoji Status, Change Profile Color, Set Profile Photo and
  Add Account's plus were black or blue, while their titles were white. The card tints an icon by multiplying, so it
  needs white artwork; the rows now pass white copies (`settingsWhiteIcon`). Over the standard look they stay the accent
  blue.
- The status bar over a coloured look (the user's note): white now, as profile v2's (`profileStatusBarIsLight`). A tab's
  style reaches the screen only through its tab bar controller, which Settings now updates while it is the shown tab.
  In a regular-width split (iPad, the Duo unfolded in landscape) the page is only the master column, and the split
  re-decides the style (it flipped back to dark on the iPad), so there it stays dark, as today's (the user: "Keep it
  dark"). Where the page is not light, the style is the theme's (white over a dark theme), as profile v2's: checked on
  K2 in dark appearance, at rest, in search, after search, in edit mode and after it, all white.
- The docked title, frame by frame (a slow drag recorded on K2, `tools/animation_sheet.py`): the line shrinks and
  slides left as it docks and never runs under Search. At its closest (one or two frames, half-way through the
  morph) the end of "@ali_11123" meets the circle's lower-left edge without crossing it. In the 320 pt master column
  (the Duo unfolded in landscape, through `axe hinge`/`axe rotate`) the room between the keys is 117 pt, so the docked
  status line shrinks to about 70% to fit, still legible; "Ali F" keeps its size.
- A cold start's first frames: Settings v2 launched fresh, and `tg://settings` opened 6 s later. Screenshots taken
  back to back from 0.6 s after the link were kept only if a top-left sample was not the light chat list's white; all
  four passed. The first already shows the whole page (header, bar keys, cards, rows). The next three differ from it
  only in the Settings tab icon's selection animation, which today's plays too. Opened 3.5 s after launch, the link
  did not switch tabs: the app was not ready for links yet.
- iPad (iPad Pro 11-inch, portrait and, rotated by the user, landscape; the user cleared the install): Settings v2 in
  the master column (320 pt in portrait, about 403 pt in landscape) beside the empty detail, as today's. Header, bar
  keys and cards fit the column; docked, the title stays clear of Search. Privacy and Security opens as the detail's root (a close key, no back), and Data and Storage then replaces
  it rather than stacking: the trim push. Today's opens its destinations the same way.
- iPhone Duo (the user cleared the install, and unfolded and rotated it from the Simulator window), folded: portrait
  and both landscapes, side by side with today's. QR and Search sit in
  the bar's side column, Edit in the row, the tab bar in its column, the cards in the band, the same as today's. In
  folded portrait the collapsed bar keeps "Ali F" and its status line, which fits beside Edit alone. That needed a
  fix: the side column takes QR and Search, so the title's room counts only Edit (`profileBarRowKeyWidths`, as profile
  v2's count does). Unfolded, in landscape: the split, Settings in the master column, as today's; docked, the title
  clear of Search. Unfolded, in portrait: the bar's trailing keys stay clear of the status island beside it, 134 pt in
  from the edge, and the docked title ran under Search. Fixed: the room's right edge adds that inset
  (`navigationBarTrailingButtonsInset`, `profileBarKeysExtent(widths:trailingInset:)`). Touches do not land on the
  unfolded screen, so the page was scrolled through lldb (`accessibilityScroll:`).
- A real second account (the Duo has two): its row with avatar and unread badge (68), the tab's avatar and badge, and
  the tab's long press, which lists Add Account, this account and then the other, as today's does (dismissed). The
  account row's own long press (the user cleared one, on the folded Duo): it opens the other account's chat-list
  preview with "Mark All as Read" and "Log Out", today's `accountContextMenuItems`. It was read from the
  accessibility tree without a screenshot and dismissed outside the menu; the account did not change.
- The flows no simulator account can run (the user chose a code review plus DEBUG fakes): a fresh reviewer (opus)
  compared Settings v2 with today's, line by line, for a chat's accepted suggested photo or video (the legacy editor's
  video included), the chat list's photo suggestion and its upload toast, the public photo, and an account without a
  birthday. Its three Important findings are fixed:
  - While another tab shows, a tab bar keeps only its shown tab in the hierarchy, so Settings v2 had no navigation or
    window. The chat list's photo suggestion opened nothing, and an accepted suggestion showed no spinner and no toast
    in the chat. Today's falls back to its `parentController` there. Settings v2 now does the same, through
    `ProfileActionEnvironment.fallbackNavigationController` (push, present, the spinner, the toast). The photo viewer
    behind the toast falls back to the main window, as today's.
  - An accepted suggested video, and a public video, said "photo": the video strings now
    (`Conversation_SuggestedVideoSuccess`, `Privacy_ProfilePhoto_PublicVideoSuccess`).
  The rest was found equivalent: the uploads (photo, video, markup, the legacy editor's adjustments and entities,
  timestamps), the ring, the toast's Settings link, the fly-in, the public photo's set, remove and alert, an account
  whose only photo is the public one, and every no-birthday rule. The on-screen picker still opens (checked on K2:
  Set Profile Photo, closed untouched). The off-screen fix was observed with DEBUG
  `TG_SETTINGS_V2_OFFSCREEN_PHOTO_SETUP=1`: 8 s after launch, with Chats shown and Settings v2 without a navigation
  ("has navigation false" in the log), the chat list's photo suggestion opened the picker (read from the accessibility
  tree, no screenshot: the chat list is behind it), and Close closed it. The accepted suggestion's spinner and toast
  were not run (they need a chat's suggestion).
- An account without a birthday (DEBUG `TG_SETTINGS_V2_FAKE_NO_BIRTHDAY=1`; Done saves nothing under it): the Birthday
  row reads "Add" with its privacy comment, and a tap opens the picker on 1 January with no year and Remove Birthday,
  as today's. The picker's text took the theme's dark colour over the coloured card; it now takes the card's
  (`BirthdayPickerComponent.Theme(presentationTheme:textColor:)`, shared with profile v2's My Profile).
- Reduce Motion: today's Settings reads only the app's own Reduce Motion, for the tab icon's animation
  (`animationName = isAvatar || reduceMotion ? nil : "TabSettings"`, PIS:6992). Settings v2 has the same expression
  (`SettingsScreen.swift:197`), so this was checked by reading the code. The system Reduce Motion is read only by the
  shared page core (profile v2's motion, covered by ProfileMotionTests), which today's screen does not have.

## Covered otherwise, and what stays open

- A chat's accepted suggested photo, run end to end on K2 (2026-11-20; the user had Peter suggest a photo to K2's
  account and opened the chat). With Settings v2 active and off the screen (the chat shown), Set as My Photo showed
  the spinner over the chat, then the "Photo updated / You can change it in Settings." toast over the chat (the
  off-screen fix), and the photo was set: Settings v2's avatar shows it, and Set Profile Photo became Change Profile
  Photo. It ran twice; the first time the toast was missed by an accessibility-tree poll (toasts are not in the tree),
  the second time a screenshot caught it. Not run: the toast's Settings link (by code and review), a suggested video
  and the legacy editor's video (by review).
- The review's minors: two are fixed to today's. An upload accepted before Settings was ever opened now shows its ring
  once Settings is opened (`SettingsScreen.pendingAvatarUpload`, applied on the first layout). Shown on K2 with DEBUG
  `TG_SETTINGS_V2_FAKE_PENDING_UPLOAD=early` (an accepted upload's start at 40 % from the screen's init, nothing
  uploaded): "page built false" at the start, the ring on the avatar once Settings opened, gone when it ended. With
  `=1` (3 s after launch) the page already exists on K2 (built at startup), and the ring shows the same way. The public photo's
  emoji editor starts from the shown photo's emoji (`profileEmojiEditorStartsFromCurrentPhoto`, test
  `test_publicPhotoEmojiEditor_startsFromTheShownPhoto`). Shown on K2 with DEBUG `TG_SETTINGS_V2_FAKE_EMOJI_PHOTO=1`
  (the shown photo as one made from an emoji, on a green-to-blue background): Privacy ▸ Profile Photos ▸ Set Public
  Photo ▸ Use an Emoji opened the editor on that background, not the first default; closed without setting anything.
  From the `tg://settings/privacy` link, Set Public Photo does nothing in today's and in Settings v2 alike: the link
  builds the Privacy screen without the callback that only the Settings row passes. Ruling: today's picker Delete drops the main photo from the
  header until a reload; Settings v2 keeps it, as the server does (copying that would copy a bug).
- Covered by the accessibility tree, by the user's decision: VoiceOver driven gesture by gesture needs a device
  (simulators have no VoiceOver); every row's label, value and trait, the pills and the unread counts were read
  from the tree.
- Deferred minor: the facts read the app configuration at layout (Q §10 #19 reproduced).
- Deleting today's `PeerInfoScreenImpl` Settings mode is a separate step, on the user's word.
