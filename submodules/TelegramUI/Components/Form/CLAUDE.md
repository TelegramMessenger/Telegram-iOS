# Form screens (ComponentFlow)

`FormScreen` is the one ComponentFlow screen that every settings-style form is drawn by: a bar, then sections of a
header, a card of rows and a footer, on CoreList's scroll engine. It replaces the ItemList screen family
(`ItemListController` + `ItemListUI`'s items) screen by screen, so that the app's forms look and behave the same and
can later be changed in one place. Design: `docs/superpowers/specs/2026-12-18-componentflow-form-screens-design.md`;
the pilot's plan: `docs/superpowers/plans/2026-12-18-componentflow-forms-1-pilot.md`; slice 2a's (actions, checks, the
bar, animated updates): `docs/superpowers/plans/2026-12-18-componentflow-forms-2a-actions-checks-bar.md`; slice 2b's
(the switch variants): `docs/superpowers/plans/2026-12-19-componentflow-forms-2b-switch-variants.md`; slice 3a's (the
event path, footer links, the info row, action icons, title badges):
`docs/superpowers/plans/2026-12-19-componentflow-forms-3a-info-links-debug.md`; slice 3b's (the slider row, a switch's
icon and detail, disabled rows that report taps): `docs/superpowers/plans/2026-12-19-componentflow-forms-3b-sliders-switches.md`.

**No screen builds its own scroll view, list or row look.** A screen describes its content; `FormScreen` lays it out,
and `formRowComponent` (`FormScreen/Sources/FormRowRendering.swift`) is the only place a row kind is drawn. A row kind
the form lacks is added there, for every screen, not drawn by the screen that needs it. `ItemListUI` is deleted once
the last ItemList screen is ported.

Ported so far:

- Settings ▸ Privacy and Security (`SettingsUI/Sources/Privacy and Security/PrivacyAndSecurityController.swift`, its pure
  rules in `Settings/PrivacyAndSecurityModel`);
- Log Out options and Delete Account options (`SettingsUI/Sources/LogoutOptionsController.swift`,
  `DeleteAccountOptionsController.swift`);
- a group's chat history for new members and a contact's phone label (`PeerInfoUI/Sources/GroupPreHistorySetupController.swift`,
  `PhoneLabelController.swift`);
- a mini app bot's settings (`Settings/BotSettingsScreen/Sources/BotSettingsScreen.swift`; its bot list is still
  ItemList);
- Privacy and Security ▸ Data Settings and Passcode Lock (`SettingsUI/Sources/Privacy and Security/DataPrivacySettingsController.swift`,
  `PasscodeOptionsController.swift`; the passcode entry before it and the setup screens are not form screens), Archive
  Settings (`SettingsUI/Sources/ArchiveSettingsController.swift`, a modal; DEBUG link `tg://debug/archive_settings`) and
  Notifications ▸ Reactions (`SettingsUI/Sources/ReactionNotificationSettingsController.swift`);
- Settings ▸ Data and Storage (`SettingsUI/Sources/Data and Storage/DataAndStorageSettingsController.swift`) and
  Notifications and Sounds (`SettingsUI/Sources/Notifications/NotificationsAndSoundsController.swift`);
- Debug Settings itself and its Accounts page (`DebugSettingsUI/Sources/DebugController.swift`,
  `DebugAccountsController.swift`; DebugSettingsUI no longer depends on ItemListUI). A text that sat between rows
  ends a form section, so the rows after it are a section of their own (`DebugControllerEntry.formSectionId`);
- Debug Settings' Crash Logs and Speech Models (`DebugSettingsUI/Sources/CrashReportsController.swift`,
  `SpeechModelsDebugController.swift`), and the DEBUG-only Form Gallery (`FormGalleryDebugController.swift`, Debug
  Settings ▸ Form Gallery, or `xcrun simctl openurl <sim> tg://debug/form_gallery`; Debug Settings itself is
  `tg://debug/settings` in a DEBUG build), which shows every row kind, switch variant and bar button on local state,
  for checking a change to the form on a simulator; its Opposite Theme switch draws the content in the theme opposite
  the app's (the bar and status bar must follow it). Its SWITCHES section has a switch that asks first (an alert; OK
  turns it off), a locked one (a toast), one with a subtitle whose row opens a menu (from the subtitle, or from the
  switch with the subtitle off) and a disabled asking one that must do nothing. Its ROWS have a badge row, ACTIONS two
  rows with an icon (one disabled, its icon grey), CHECKS a footer link with an empty target (a toast, as
  Notifications' footer), and INFO an info card whose close removes it ("Show Info Card" brings it back). Since 3b
  ROWS has a "Dimmed Row" (a disabled disclosure; "Enable Dimmed Rows" turns it and the dimmed slider on), SWITCHES
  an "Icon and Detail" switch and a "Disabled, Reports Taps" one (a toast from the row and the switch), and SLIDERS
  stops, titled stops, a continuous slider, a dimmed one and a "Custom Stop" switch that adds and removes the stops
  slider's last stop in place;
- Settings ▸ Data and Storage ▸ Power Saving (`SettingsUI/Sources/Data and Storage/EnergySavingSettingsScreen.swift`;
  its slider mapping in `EnergyUsageBatteryLevel.swift`). A DEBUG build launched with
  `TG_DEBUG_POWER_SAVING_THRESHOLD=<1…100>` (`SIMCTL_CHILD_…` through `simctl launch`) shows that threshold instead of
  the stored one, so the disabled rows can be checked on a simulator without changing the setting;
- Data and Storage ▸ Auto-Download ▸ Using Wi-Fi and Using Cellular, and their four media categories
  (`AutodownloadConnectionTypeController.swift`, `AutodownloadMediaCategoryController.swift`; the data usage stops
  and the size slider's table in `AutodownloadDataUsage.swift` and `AutodownloadSizeSlider.swift`, host-free and
  tested in `SettingsUITests`). Save to Photos still draws ItemList's `AutodownloadSizeLimitItem`, which reads the
  same table.

## Modules

- `FormLayout` (no UIKit; host tests): the spacing table (`FormSpacing`, `formPlacements`), a section's run of entries
  (`formSectionRuns`), the side margin (`formListBaseMargin`).
- `FormScreen`: the content types (`FormContent.swift`), one block per header, row or footer (`FormBlockComponent`),
  content to CoreList items (`FormListItems.swift`), the list (`FormListView`), the screen component
  (`FormScreenComponent`) and the controller (`FormScreen`, a `ViewControllerComponentContainer`).

## Content

A screen builds a `FormScreenContent` from its state on every change, as an ItemList screen built its entries, and hands
`FormScreen` a `Signal<FormScreenContent, NoError>`; the form diffs it (rows keep their views while their ids stay).

- `FormScreenContent`: `presentationData` (the bar takes its theme too), `title`, `backTitle`, `leftButton`,
  `rightButton`, `animateChanges`, `sections`.
  - `FormBarButton(content:style:action:)`: content `.close` or `.done` (the bar's glass icons, ItemList's `___close`
    and `___done`) or `.text`; style `.regular`, `.bold` or `.activity` (the spinner; `FormBarButton.activity` for
    short). A side keeps its item while its look stays and runs the latest content's action; an item it replaced
    or dropped, which the bar may show for a moment, runs nothing (each item has a target of its own,
    `FormBarButtons`).
  - `animateChanges`: what the screen passed as ItemList's `animateChanges`. When true a change animates as ItemList's
    did (rows fade in and out, the rows below slide, a spring of 0.4 s); the first content, and a theme or text size
    change, apply at once. Texts never animate their size: they are laid out at once and placed.
- `FormSection`: `id`, optional `header`, `rows`, optional `footer` (`FormText`: `.plain` or `.markdown`, bold and
  links drawn as ItemList's footers), `footerLinkAction: ((String) -> Void)?`. With an action a footer's links take
  taps: the action gets the link's target (`""` for an empty `[text]()`, Notifications' "iOS Settings" link), the link
  highlights while pressed, the footer reads as a Link, and VoiceOver's activation runs it with the first link's
  target. Without one the links are drawn but take nothing. A section's equality sees whether it has an action, not
  which; the list runs the latest content's.
- `FormRow`: `id` (unique in the screen), `tag` (what a focus request names), `kind`:
  - `.disclosure(FormDisclosure)`: title, value text, `detail` (text under the title on as many lines as it needs,
    ItemList's `.multilineDetailText`, `.detailText` and `additionalDetailLabel`; beside a value (Notifications'
    categories, Save to Photos) it stops 10 pt short of it, and the value is centred on the row, on the arrow's line,
    as ItemList's; VoiceOver reads it with the value; the icon keeps the component's placement, centred in the row's
    first 60 pt, so on a taller row it stays near the title, where ItemList centred it except beside a multiline
    detail), leading icon, icon after the title, `titleBadge` (a pill 5 pt after the title, as ItemList's "NEW",
    medium 11 on `itemCheckColors`; the title truncates before it; read "title, badge"), `isEnabled`, action; without
    an action it is a static value row (no arrow, no highlight, read as text). A disabled one (Auto-Download's media
    rows while it is off) keeps its arrow, draws its title in `itemDisabledTextColor`, has no highlight, ignores taps
    and reads as dimmed;
  - `.action(FormAction)`: a title in the accent, destructive or disabled colour, no arrow (ItemList's
    `ItemListActionItem`); a disabled one has no highlight and reads as dimmed, but a tap still runs it, as ItemList's.
    An optional `icon` sits in the icon slot (16, the title at 62); the screen passes the plain image, and the form
    tints a disabled action's icon in `itemDisabledTextColor`, once per icon and colour, so the row stays equal across
    updates;
  - `.checkbox(FormCheckbox)`: title, `isChecked`, action; the check before the title (ItemList's `.left` checkbox), the
    title at 62 either way, centred in the row at every text size, read as "selected" when checked;
  - `.toggle(FormToggle)`: title, `isOn`, `isEnabled`, `mode`, `icon`, `subtitle`, `detail`, `updated`, `action`,
    `activatedWhileLocked`, `activatedWhileDisabled`; VoiceOver reads it as the system switch ("switch button, on"),
    not ItemList's "On"/"Off".
    `mode`:
    - `.regular`: the switch takes touches and reports them to `updated`; with an `action` a tap on the rest of the
      row runs it (Reactions' audience menu), and VoiceOver's double tap still flips the switch;
    - `.asksFirst` (ItemList's `enableInteractiveChanges: false`): the switch takes no touches; a tap on the row, or
      VoiceOver's double tap, calls `updated(!isOn)`, and the screen asks before it changes anything. A screen whose
      switch asks only one way passes `isOn ? .asksFirst : .regular` (Data Settings' frequent contacts);
    - `.locked` (ItemList's `displayLocked`): the lock knob; a tap on the row runs `activatedWhileLocked` (ItemList's
      `activatedWhileDisabled`), typically a Premium offer.
    A disabled asking or locked switch does nothing; the asking one reads as dimmed, the locked one as plain text (the
    component's lock style has no switch reading; no screen draws a disabled locked switch yet). An enabled one reads
    as enabled although its switch takes no touches, and VoiceOver's double tap does what a tap on the row does
    (decision 9's change to `ListActionItemComponent`, which reaches every screen that draws a non-interactive switch
    with a row action: a channel's post suggestions, Business ▸ Location, the wallet's passcode screen and the admin
    actions sheet's locked permissions). `subtitle` (ItemList's `text:` with `textColor: .accent`) is one accent
    line under the title, read after it ("title, subtitle"). `detail` (Power Saving's explanations) is secondary
    text under the title on as many lines as it needs, read the same way; with both, the subtitle shows. `icon` sits in
    the icon slot (the title at 62); the component keeps the icon and the switch in the row's first 60 pt, by the
    title, where ItemList centred them on a taller row.
    `activatedWhileDisabled` (ItemList's `activatedWhileDisabled` with `enabled: false`, Power Saving's tooltip): a
    disabled `.regular` switch with it makes the whole row, switch included, the target, with no highlight, and the
    switch never flips; VoiceOver's double tap runs it too (`ListActionItemComponent.accessibilityActivate` runs a
    disabled switch's row action, the one change 3b made there; every other disabled switch has no row action, so it
    still does nothing). A disabled switch row of any mode reads as disabled as a whole, as a disabled disclosure or
    action does: the component dims the switch, the form draws the title and a subtitle in `itemDisabledTextColor` and
    the icon at 40% (`formFadedIcon`, one copy per icon), and a detail keeps its secondary colour (ItemList faded the
    whole row under the card's colour at 60%; the user's call, 2026-12-20);
  - `.slider(FormSlider)`: `content` `.stops(labels:selectedIndex:markPositions:)` (ItemList's data usage and battery
    level pickers; an index outside the labels shows the nearest stop) or `.continuous(position:lowerBoundLabel:
    upperBoundLabel:)` (the size limit), `title` (centred over the track, one line between the end labels, truncated
    before it reaches them; without one each stop's label sits over its stop), `isEnabled`, `accessibilityLabel`,
    `updated` (`.stop(Int)` or `.position(CGFloat)`). Drawn by `ListItemSliderSelectorComponent(preferNative: true)`,
    88 pt: the native slider on iOS 26, the legacy one before. One adjustable element: the label, and the title (or
    the selected stop's label) as the value; axe reports a native slider's value as its number. A disabled one is drawn
    dimmed, takes no drag and reads as dimmed. A drag that starts on the thumb stays with it; one that starts on the
    track and moves vertically scrolls the list;
  - `.info(FormInfo)`: ItemList's `ItemListInfoItem` in a card (Notifications' permission warning,
    `FormInfoComponent`): a destructive 22 pt "!" badge at (16, 19), the title (medium, the base size, at most two
    lines) at (46, 20) stopping short of the close, the text (regular, base × 16/17) from x 16, 9 pt under the title,
    and 17 pt below it; an optional `close` (`FormInfo.Close(accessibilityLabel:action:)`, the screen passes
    `Common_Close`) is a 32 × 32 button at (width − 42, 14). No tap, no highlight. VoiceOver reads one text,
    "title\ntext", then the close; the text is a view over the whole card under the close button, with no explicit
    element list, so a touch on the close finds the close (an explicit list made the text win VoiceOver's hit test);
  - `.custom(AnyComponent<Empty>)`.
- `formSections(entries, section:, element:)` groups a screen's existing entry list into sections, each entry mapped
  to a `FormElement` (`.header`, `.row`, `.footer(_:linkAction:)`, whose link action becomes the section's
  `footerLinkAction`). A header must be its section's first entry and a footer its last, and a section may not recur
  after another (each asserts in a debug build). A row id seen before is reported (`onDuplicateRowId`, an assertion
  by default) and left out, the first kept.

## Porting an ItemList screen

Keep the screen's data handling (its state, signals, arguments and actions); only the presentation changes. Privacy and
Security's port (commit `c40d83262f`) is the worked example.

1. The entry enum drops `ItemListNodeEntry` and keeps its cases, `==`, `<` and `stableId`. Its
   `item(presentationData:arguments:) -> ListViewItem` becomes `formElement(...) -> FormElement`, case for case:
   section header → `.header`, text item → `.footer(.plain/.markdown)`, disclosure → `.row(.disclosure)` (a
   `.multilineDetailText` label → `detail`), switch → `.row(.toggle)` (`enableInteractiveChanges: false` → `.asksFirst`,
   `displayLocked` and `activatedWhileDisabled` → `.locked` and `activatedWhileLocked`, an accent `text:` → `subtitle`,
   `action:` → `action`, `enabled: false` with `activatedWhileDisabled` → `isEnabled: false` and
   `activatedWhileDisabled`, an icon → `icon`, a secondary multi-line `text:` → `detail`), a disabled disclosure
   (`enabled: false`) → `isEnabled: false`, action item → `.row(.action)`, `.left` checkbox → `.row(.checkbox)`, a
   settings slider (a stops picker, a size limit) → `.row(.slider)` with its index or position mapping moved into a
   host-free function the screen and a test share. Every row keeps its tag, and its closures keep their bodies, even when they capture data the row
   does not show (Two-Step Verification's access configuration): the list runs the closures of the latest content's
   row at tap time, because a row equal in everything but its closures keeps its views.
2. Rules that decide which rows exist and what they say, when they are more than a lookup, move into a pure model
   module with host tests (`Settings/PrivacyAndSecurityModel`), and the entries function calls them. Odd behaviour of
   today's screen is kept and noted, not fixed in the port.
3. The controller's signal maps to `FormScreenContent(…, sections: formSections(entries, section: { AnyHashable($0.section.rawValue) }, element: { $0.formElement(…) }))`.
   Navigation buttons become `leftButton`/`rightButton` (`.icon(.close)` → `.close`, `.icon(.done)` → `.done`, the
   `.activity` style → `.activity`), built in the same emission so their actions capture what ItemList's did.
   `animateChanges` is what the list state passed (ItemList's default was true).
4. The `ItemListController` (or its subclass) becomes `FormScreen` (or `class …Impl: FormScreen {}`), built with
   `(context:, content: signal, focusTag:)`, or `(sharedContext:, content:)` for a screen that opens without an
   account. `didAppear` and `didDisappear` are there. Dead ItemList plumbing goes with it.
5. A menu anchored on a row's value (or a switch row's subtitle) uses `controller.rowValueView(tag:)` as its source
   view (one over the whole row, `controller.rowView(tag:)`) and `controller.setRowHasContextMenu(tag:, true/false)` to
   dim what it opens from while it is open, both through `[weak controller]` closures set after the controller exists.
6. Any `afterTransactionCompleted` focus code goes: `focusTag` scrolls the row into view and flashes it.
7. `import ItemListUI` goes; nothing from ItemList may remain (`PresentationResourcesItemList`, which is
   TelegramPresentationData's, is fine). Add the screen's module deps on `FormScreen` (and its model).

Then compare it on a simulator against the ItemList screen (rows, values, every destination, menus, focus from
Settings search, VoiceOver, dark, landscape, the largest text size).

## Look and spacing, and where they live

- **Between sections** (`FormLayout/Sources/FormPlacement.swift`, `FormSpacing`), ItemList's
  `itemListNeighborsGroupedInsets`: 24 above a first card, 31 above a first header; 35 after a card; after a footer,
  23 + px to a card, 30 + px to a footer-only section, 42 to a header.
- **Inside a section**, `ListSectionComponent`'s: header → card 7, card → footer 8 − px, header → footer 7.
- **Side margin** (`FormMargins.swift`): 16 on a phone, the cards capped at 674 wide, widened for safe insets and
  reserved corners by `ContainerViewLayout.listSideMargins(base:)`.
- **Rows** are `ListActionItemComponent`s (the components' look: icon at 16 in the card, text after an icon at 62,
  separators after the text, ending 16 short of the card's edge). The title and value are one `FormTitleComponent`:
  the title is laid out first, the value takes what is left less 10 pt (ItemList's split), truncates, and is dropped
  when not even an ellipsis fits.
- **Header and footer text** is inset 16 and laid out in ItemList's widths: the card's width less 20 (header, one
  line) and less 30 (footer).
- **Text sizes** (`formBaseFontSize`, `formHeaderFontSize`): ItemList's table, copied so `FormScreen` does not depend on
  ItemListUI.
- **Bar**: the page colour under the bar's edge (`blocksBackgroundColor`), as `ItemListController`. The bar and the
  status bar follow the content's presentation data, which may differ from the app's: any change of it updates the bar
  (strings too), and the status bar takes the content's theme. The container gives the status bar the app's style on
  each app presentation update, just before it calls `navigationBarPresentationData(for:proposed:)`, so `FormScreen`
  puts the content's style back there.

## Focus, lookup and menus

- `FormScreen(context:content:focusTag:)`: a tagged row out of view is scrolled to the bottom of the visible band (at
  once when it comes with the first content, as ItemList's screen arrived pre-scrolled; with a spring when it turns up
  later), a visible one stays put, and either is flashed once in `itemSearchHighlightColor`. A press highlights in
  `itemHighlightedBackgroundColor`; both hide the separators next to the row.
- `rowValueView(tag:) -> UIView?`: what a menu of the row opens from (`FormBlockComponent.View.menuAnchorView`): a
  disclosure's value text (Passcode Lock's auto-lock), a switch row's subtitle (Reactions' categories), or its switch
  when it has none; the row's view when there is none (a long title left the value no room, or another kind), so the
  menu still opens. `rowView(tag:)`: the row's whole view (Crash Logs' report menus).
- `setRowHasContextMenu(tag:_:)`: dims that anchor while a menu is open; a row without one shows no change.
- **One event path.** A block reports what happened as a `FormBlockEvent` (`.tap`, `.toggle(Bool)`, `.close` from an
  info card, `.link(String)` from a footer link, `.slider(FormSlider.Value)` from a slider) with its identity (a row's id, a footer's section id), and
  `FormListView.dispatch(identity:event:)` runs the latest content's closure for it: a row's by `rowsById`, a footer
  link's by `footerLinkActionsBySection`.
- Taps and switches: the kinds' closures (`FormDisclosure.action`, `FormAction.action`, `FormCheckbox.action`,
  `FormToggle.updated`, `.action`, `.activatedWhileLocked` and `.activatedWhileDisabled`, `FormSlider.updated`,
  `FormInfo.Close.action`, `FormSection.footerLinkAction` and `FormBarButton.action`) take no part in equality
  (a toggle's equality does see whether it has an `action`, `activatedWhileLocked` or `activatedWhileDisabled`, and a
  disclosure's whether it has an `action`, which changes what the row does), so the list keeps the latest content's
  rows by id and runs their closures (`formRowComponent` takes the list's late-bound pair). A block
  view replaces its row view when the row's component type changes (a `.custom` row).
- The controller's `scrollToTop` scrolls back to the first row.
- A hardware keyboard's Escape goes back (`FormScreen.keyShortcuts`), as `ItemListController`'s did, except on a tab's
  root. Over the Settings tab nothing else handles it: the tab's root has no Escape (the chat list's closes what covers
  it, so a check over the Chats tab passes without this).

## Tests

- `//submodules/TelegramUI/Components/Form/FormLayout:FormLayoutTests` (host `swift_test`): the spacing table, section
  runs, margins.
- `//submodules/TelegramUI/Components/Settings/PrivacyAndSecurityModel:PrivacyAndSecurityModelTests` (host): the pilot
  screen's row rules.
- `//submodules/TelegramUI/Components/Form/FormScreen:FormScreenTests` (`ios_unit_test`, `Make.py test --target`): the
  blocks' corners, separators, insets, widths, title/value split, detail text, checkboxes, title badges, the info
  card's layout, footer links (an empty target is still a link) and accessibility (`FormBlockComponentTests`); each
  kind's component, the switch's modes, subtitle and row action, an action's icon (and its disabled tint, made once),
  and the equality of toggles, actions and info rows (`FormRowRenderingTests`); the bar's buttons (`FormBarButtonsTests`); Escape (`FormKeyShortcutsTests`);
  which content changes animate (`FormTransitionTests`); content to items, repeated row ids left out, a footer link's
action reaching its section (`FormListItemsTests`); the list's focus, highlight, menu anchors
  and dimming (a switch row's subtitle or switch), scroll to top, animated passes (inserts fade, rows slide, texts
  never animate their size, rows removed mid-animation leave no ghosts once faded), a kind change under one id, the
  latest content's closures (an info card's close, a footer link's action with its target), the info card's VoiceOver
  structure and that it takes no tap, and what a row tap and VoiceOver's activation do on an asking, locked or disabled
  switch
  (`FormListViewTests`, which runs a row's tap by performing its button's targets: the test process has no
  `UIApplication`, so `sendActions(for:)` delivers nothing). The bar's theme, the status bar and `didDisappear`
  need a shared context and are checked on a simulator (the Form Gallery and its Opposite Theme switch). CoreList
  passes run synchronously only with `.immediate`, so the list's `focusScrollTransition` and `scrollToTopTransition`
  are set to it in tests. 3b added a switch's icon and detail, the disabled switch that reports taps (its row action,
  no highlight, the switch never flipping, a tap on the row or switch running the latest content's closure), the
  disabled disclosure (grey title, its arrow, no highlight, taps ignored until enabled), the disabled switch row's
  grey title and subtitle and faded icon (made once), and the equality of both.
- `//submodules/TelegramUI/Components/Form/FormScreen:FormSliderTests` (`ios_unit_test` with a bare test host app,
  `FormScreen/TestHost`): everything that puts a native slider in a view: the slider row's component, a stop past the
  end, the title kept clear of the end labels and never cut, the ticks following a stop count that changes in place,
  a disabled slider turned off in place and read as dimmed,
  the native slider never storing its traits, equality, and in a list (`FormSliderListTests`) the slider keeping its
  view and reporting to the latest content, and surviving a run loop turn. They cannot run in the hostless
  `FormScreenTests`: an iOS 26 `UISlider` in a view leaves UIKit a commit handler that force-unwraps the hostless
  process's nil display configuration and traps it on the next run loop turn (`docs/app-unit-tests.md`).
- `//submodules/SettingsUI:SettingsUITests`: the ported screens' pure mappings (Auto-Download's data usage stops with
  and without Custom, the size slider's table both ways). `//submodules/ComponentFlow:ComponentFlowTests`
  (`ComponentAccessibilityListTests`): a disabled switch's row runs its row action on VoiceOver's activation.

## Not there yet

Each is added, for every screen, by the first port that needs it: search, reordering, swipe actions, editing (text
fields, selection lists), empty states and toolbars.
