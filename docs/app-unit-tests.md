# App-side unit tests

What each app-side test target pins, and what it shows about running app code in a test process. Run one
with `Make.py test --target <label>` (root `CLAUDE.md`, "Running tests").

`//submodules/TextFormat:TextFormatTests` covers the mention/date link codecs.

`//submodules/Postbox:PostboxTests` covers `SqliteValueBox` and individual Postbox tables directly against an in-memory
value box, using `@testable import Postbox`; add new Postbox regression tests under `submodules/Postbox/Tests/`.

`//submodules/TelegramCallsUI:TelegramCallsUITests` drives `SharedCallAudioContext` through a fake
`ManagedAudioSession` (implementable from outside through `ManagedAudioSessionControl`'s public closure initializer).
Creating the context builds a real tgcalls audio device, which is fine in the simulator test process. It also pins
where the group call header puts its "speaking" line (`VideoChatTitleComponent.View.layoutActivityStatusNode`, with a
real `ChatTitleActivityNode`; the component itself needs `PresentationStrings`).

`//submodules/TelegramAudio:TelegramAudioTests` covers pure `ManagedAudioSessionType` helpers such as
`voiceMessageRecording(beginWithTone:pauseMusicOnRecording:)` (the mapping for the Data & Storage "Pause Music While
Recording" toggle), and the **holder-precedence policy of the real `ManagedAudioSessionImpl`**: it is constructible in
the test process; push with `manualActivate` and never touch the control, so the process's `AVAudioSession` is left
alone. The rule pinned there: a `.voiceCall` holder is never displaced, not even temporarily, by a recording that mixes
with other audio, because deactivating it makes `PresentationCall` drop its audio-session control. The recorder
(`ManagedAudioRecorder`) needs a live `MediaManager` and real audio units, so keep session-policy decisions in testable
helpers rather than in it. It also pins how a call classifies the audio route into the outputs of its audio menu
(`audioSessionOutputs(route:hasLoudspeaker:)` and the Headphones selection `audioSessionWiredHeadsetInput(route:)`,
over `AudioSessionRoute` snapshots, since `AVAudioSessionPortDescription` cannot be constructed): a wired headset's
microphone is part of "Headphones", except while a Bluetooth device is the output or the built-in microphone is in use
over wired headphones, where it stays an item of its own.

`//submodules/TelegramUI/Components/Chat/ChatTextInputPanelNode:ChatTextInputPanelNodeTests` covers the legacy
composer's Text Size metrics (`ChatTextInputFontMetrics.swift`) against a real `ChatInputTextView` measurement. The
panel links into a test bundle only because `LegacyComponents` declares `MediaPlayer`.

`//submodules/TelegramUI/Components/Chat/ChatMessageTextBubbleContentNode:ChatMessageTextBubbleContentNodeTests`
covers where a sent text's node starts its flight from the input field (`sendTransitionTextOffsetY`): past one line
with its last line on the field's (bottom of the field), a single line crossfading with its first line on the field's.
It also pins that toggling a collapsible quote fails the gestures around the bubble, as a spoiler reveal does: the
bubble's recognizer would otherwise report the tap as one on the message, which dismisses the keyboard.

`//submodules/TelegramUI/Components/PeerInfo/PeerInfoPaneNode:PeerInfoPaneNodeTests` covers
`peerInfoMessageChatDestination`, the chat that shared-media "View in Chat" opens. It is the chat the media tab
*lists* — neither the peer the profile describes (a secret chat's profile describes the user, so use `data.chatPeer`)
nor the chat the message is stored in (a supergroup's tab lists its pre-migration basic group's messages, which open in
the supergroup). A user's profile opened from a channel's direct messages lists that channel's thread, which is opened
directly: `navigateToForumThread` addresses a topic by an Int32 message id and cannot reach a monoforum thread keyed by
a user id.

`//Telegram/NotificationService:NotificationServiceTests` covers the notification service extension's naming of the
recipient account when several are signed in (`NotificationRecipientAccount.swift`); with "Show Notifications From All
Accounts" off only the current account notifies, so its notifications are not named. On iOS 15+ the system draws a
communication notification's title from the sender `INPerson`'s `displayName` and hides `content.subtitle`, so anything
the title must show goes into the sender's name. `NotificationContent` is private, so keep such decisions in testable
helpers. It also pins which media a push attaches (`notificationMediaAttachment`): none for a stored message whose media is
under a spoiler, self-destructing or paid, not even the payload's `attachb64`, since a photo does not say it was sent
under a spoiler; that decision is TelegramCore's `Message.hidesMediaInNotifications`
(`MessageHidesMediaInNotificationsTests`), which also leaves the in-app notification banner without a thumbnail.

A peer's placeholder avatar (the gradient circle with its initials) takes its colour from one rule,
`AvatarPlaceholderColors` (the peer's name colour, then its id), which `AvatarNode` and every extension that draws one
use: the notification service extension, the Siri intents extension (the widgets' chat picker) and the chat widgets.
`NotificationServiceTests` pins the rule against `AvatarNode`'s `calculateAvatarColors`; `//Telegram:IntentsExtensionTests`
and `//Telegram:WidgetExtensionTests` render each extension's placeholder and read its gradient back
(`AvatarPlaceholderColorsTestSupport`). A placeholder cached by its letters is keyed by its gradient too
(`avatarPlaceholderCacheKey`).

`//submodules/TelegramUI/Components/Chat/EditableTokenListNode:EditableTokenListNodeTests` covers
`EditableTokenListPeerAlias`, the one decision a chat picker's token (e.g. Add Chats for a folder) uses for both its
title and its avatar, so a Saved Messages token draws the Saved Messages icon rather than the account's photo.
`PresentationStrings` cannot be built in a test process (it asserts without the app bundle's
`PresentationStrings.data`), so the alias is strings-free and the title stays in `ContactMultiselectionController`.

`//submodules/TranslateUI:TranslateUITests` covers how a chat's translation state is keyed. Whether to translate and
into which language (`ChatTranslationPeerChoice`) is the peer's, shared by its own chat and every thread (forum topics,
comment threads), so enabling or disabling it in one topic applies to all; the detected source language stays each
location's own. A monoforum's threads keep their own choice, being conversations with different users. Topics translated
before the choice was shared enable the peer the first time one of them is shown (no API lists a peer's stored topics,
so this is lazy). A topic already in the target language is shown untranslated, offering the base language, so its bar
never disappears; "Do not translate" in one topic keeps the others translating, while in a chat without topics it turns
the chat's translation off as it always did.
It also covers the message Translation sheet's starting language (`translationTargetLanguage`): the language last picked
in its "To" menu (`TranslationSettings.translateToLanguage`, app-wide, kept across launches), unless the menu does not
offer it or the text is already in it, and otherwise the app's language as before. That stored language is the sheet's
own, separate from a chat's choice above: the sheet's "Translate Entire Chat" hands its language to the chat, and the
chat's bar never changes the sheet's. Translating text being written (the composer's input) neither reads nor stores it.

`//submodules/TelegramUI/Components/TextProcessingScreen:TextProcessingScreenTests` covers the title row of the AI
Translation / restyle sheet's text areas (`TextProcessingTextAreaLayout`): the title (with its language disclosure
arrow) is truncated before it reaches the Emojify toggle on the row's trailing side, and the copy button, anchored to the
text's bottom edge, keeps its top 2pt below the row: an empty result's container is raised that far rather than letting
the button cover the toggle, while one line of text already clears the row and keeps its height.

`//submodules/TelegramUI/Components/ChatTitleView:ChatTitleViewTests` covers `chatTitleLeadingIconsLayout`, the
placement of the icons before a chat header's title: a secret chat's lock next to the name, and a third-party
verification icon to the left of the lock, never on top of it.

`//submodules/TelegramUI/Components/Chat/ChatHistoryListViewBackend:ChatHistoryListViewBackendTests` drives the real
CoreList chat backend (`CoreListChatHistoryBackend`, through `chatHistoryTransaction`) with rows whose nodes are bare
`ChatMessageItemView` subclasses, built synchronously as the chat's are. It pins which rows are told they arrived
(`animateArrival`, from which a received dice rolls): those inserted at the newest edge in a pass with `.AnimateInsertion`,
never a chat's first population, older history loading in, a pass without it (an animated scroll down to the newest
messages included) or the fast send.

`//submodules/TelegramUI/Components/InteractiveTextComponent:InteractiveTextComponentTests` covers
`InteractiveTextNode`'s layout of a truncated line (a story caption's "Show more", a collapsed quote): custom emoji
past the cut are not laid out, the last one before it keeps its own place, and a link's highlight across the cut starts
at the link. CoreText reports offset 0 for all of them, which put an emoji over the line's first word.

`//submodules/TelegramUI/Components/VideoMessageCameraScreen:VideoMessageCameraScreenTests` covers the round video
message camera's placement helpers (`VideoMessageCameraLayout.swift`): on iPhone Duo the preview kept above the chat's
input panel and the trailing buttons clear of the status corner, and on every phone the touches that reach the panel
above a bot keyboard, which the window does not report as input.

`//submodules/PeerAvatarGalleryUI:PeerAvatarGalleryUITests` covers `avatarGalleryUserEntries`, the one builder both
user-gallery paths use. Slot 0 is the peer record's current photo, but `photos.getUserPhotos` keeps its order when an
older photo is made the main one again (the server swaps a copy under a **new photo id** into that photo's place), so
the builder looks the current photo up in the list and moves it to the front (a personal photo moves the contact's
current public photo instead; a current photo the list does not contain gets its own slot). Drawing it over whatever
the list starts with shows it twice and hides that photo. Because of the new id, `_internal_updatePeerPhotoExisting`
copies the chosen photo's downloaded sizes to the returned photo's files (the returned photo's sizes and its
`photo_small`/`photo_big` ("a"/"c") are byte-identical to the chosen photo's), and the same transaction sets
`TelegramUser.photo` from the returned photo, because the result's user list does not carry it for the account itself;
otherwise every avatar downloads the photo again.

`//submodules/GalleryUI:GalleryUITests` covers `UniversalVideoGalleryItemControls`, the buttons a gallery video shows
beside its scrubber. Secret media (view-once and timer media, which `SecretMediaPreviewController` shows with
`isSecret`) gets neither picture-in-picture nor the settings menu, as on Android; the item node also never sets up
native picture-in-picture for it, which closes the other ways in (the swipe that dismisses into PiP, ⌘P, a caption
link, automatic PiP on leaving the app).

`//submodules/TelegramUI/Components/Chat/ChatSendStarsScreen:ChatSendStarsScreenTests` covers the paid-reaction sheet's
"Top Senders" (`ChatSendStarsTopPeers.swift`): the message's top reactors, most Stars first, with the account's own entry
merged in and only then cut to three (`chatSendStarsLeaderboard`, the view's merge). Cutting before the merge lost a row
when the own entry could not be drawn. An anonymous sender needs no stored peer, the account's own included ("Show me in
Top Senders" off), whatever peer id it carries. The server sends only the top three plus the account's own entry, so a
sender to name whose peer is not stored would leave the sheet with two: `chatSendStarsMissingTopPeerIds` names them, and
`ChatSendStarsScreen.initialData` then refetches the message's reactions (`TelegramEngine.Messages.refreshMessageReactions`,
which stores the response's users and chats, as the throttled poll of visible messages does) before building the list.
No test covers that networked path.

`//submodules/TelegramUI/Components/PeerAllowedReactionsScreen:PeerAllowedReactionsScreenTests` covers the taps of a
channel's "Available reactions" field (`EmojiListCaretMenu.swift`), which behaves as a text field: a tap places the
caret, a tap on the shown caret opens the Select / Select All menu (a tap that closes the menu does not reopen it), and
"Select" takes the reaction right of the caret, or the last one at the end of the field.

`//submodules/TelegramUI/Components/PeerInfo/PeerInfoRatingComponent:PeerInfoRatingComponentTests` covers where the
profile level badge draws its number (`ratingBackgroundImage`): centred by the glyphs' visible bounds, measured in
the rendered image at 3x, for 1, 7, 8, 11, 88, 100 and 999. The badge shapes are app-bundle SVGs that a test process
does not have, so the image holds the number alone.

`//submodules/MediaPlayer:UniversalMediaPlayerTests` drives a real `ChunkMediaPlayerV2` (wait for
`MediaPlayerNode.videoLayer`, which the node creates asynchronously, before constructing it) from an `.externalParts`
promise. With no parts the player stays buffering, so the clock only moves on a seek; a part backed by an empty
`TempBox` file lets it run, because buffering is decided from part times alone. It pins the end of playback: the player
keeps a 0.1 s end tolerance for HLS chunks that do not line up with the declared duration
(`ChunkMediaPlayerV2.endTolerance`; do not remove it), so a video no longer than that is at its end from position 0 and
is not played — its clock never moves, even on a later `play()`. Looping one would seek to where the clock already is,
and that no-op `seek` re-runs the end check synchronously until the stack overflows.

`//submodules/UndoUI:UndoUITests` covers `undoOverlayHorizontalLayout`, the undo toast's panel and text widths. A
chat's presentation context carries its history list's side insets (the safe insets, left and right swapped), so the
context's left inset widens the toast's margin less the Duo's side strip; with equal side insets the metrics are the
previous ones.

`//submodules/SearchBarNode:SearchBarNodeTests` covers `SearchBarTokenFieldLayout`, where a search field's tokens (a
forum's avatar, a filter) stand against its field editor. UIKit keeps an empty field's caret 8 pt clear of the editor's
left content inset (the tokens' width), so the editor rests at `-(inset + 8)` and the tokens are laid out 8 pt left of
their container to start at the clipping edge there; every offset the field sets itself is that rest or steps towards
it, since at `-inset` the first token is cut by 8 pt and UIKit leaves it so while the field holds text. A field without
tokens keeps its zero offset.

`//submodules/TelegramUI/Components/Chat/ChatSideListPanel:ChatSideListPanelTests` covers
`ChatSideListWindowPresence`, which keeps the chat side list's view out of the window while the list is closed. The
panel is made, closed, as soon as a chat with a side list appears, and lays the list out past the chat's right edge; in
the window there its rows count as visible to it, so their animated emoji kept playing all the time the chat was open.
The list joins the window before it moves on screen and leaves once a close has finished sliding (a layout pass at the
closed position completes at once while the slide still runs). The panel itself needs `PresentationStrings`.

`//submodules/TelegramUI/Components/PeerInfo/AccountPeerContextItem:AccountPeerContextItemTests` covers
`AccountPeerContextItemTitleLayout`, where an account row of the account switcher menu draws its name and the badge
after it (emoji status or Premium star). A name too long for the row is not truncated: it is clipped and fades out over
32 pt on an eased curve (alpha `(1 - t)²`), a left-to-right one up to the badge, fully transparent at its leading edge,
the badge keeping its place after the longest name that fits; a right-to-left one keeps its start next to the badge and
fades out on the left. A name that fits has no fade.

`//submodules/TelegramUI/Components/DCTMultiAnimationRendererImpl:DCTMultiAnimationRendererImplTests` covers
`itemFrameAdvance`, how the emoji and sticker keyboard's renderer moves an animation on per tick of its fixed 60 Hz (30
Hz in Low Power Mode or on two cores) timer: it plays at the item's own frame rate, also when a frame's end falls
between ticks (a 24 fps video sticker, 2.5 ticks a frame, played 1.67x as fast when the tick was compared with the time
left of a frame instead of with its duration).

`//submodules/ShareItems:ShareItemsTests` covers `shareItemGroupingKeys`, which items the share extension sends as
albums: several photos and videos, several music files or several other files get one key per 10, in order; a GIF
(converted to an animated mp4, so checked before videos), sticker, round video, voice message, location or text item is
sent alone and ends the album before it. `standaloneSendEnqueueMessages` sends each run of
one key as one `messages.sendMultiMedia` (`StandaloneSendGroupingTests` in `//submodules/TelegramCore:TelegramCoreTests`
pins that with a scripted server).

`//submodules/TelegramUI/Components/ChatControllerInteraction:ChatControllerInteractionTests` covers
`chatIsOpeningMedia`, the window in which a chat ignores further taps on its media (`isOpeningMedia`) after one opened
it. A gallery appears only once its first item is ready (up to 2 s), so it stays blocked until the gallery reports it
is on screen (at most 4 s); an open that reports nothing is released after 1 s, as before. It also covers
`chatHistoryMaxVisibleReadIndex`, the newest message a chat reads from the rows on screen: a row under the top inset
does not count, one starting up to 100 points above it does, and in a thread (a forum topic, a reply or monoforum
thread) a row holding a non-cloud message is left out. And `chatHistoryEndScrollLandsAtNewestMessageTop`, where the
go-down button lands: at the top of a newest message taller than the visible area (between the list's insets) none of
which is on screen yet, or not loaded yet; at the end once any of it is on screen, once the first tap has landed, for
one that fits, and for a live draft (a streamed reply still coming in). A day's first message is measured without its
date header's space (`chatHistoryMessageFrame`), for the fit too, as the scroll to an anchored post is.

`//submodules/ReactionSelectionNode:ReactionContextGeometryTests` covers the reaction bar's pure geometry (`Geometry/`,
linked without AccountContext), among it `reactionContextBackgroundContentBounds`, what the reaction panel's background
(the glass) covers. Its tail's circles widen it only when the tail is shown: a hidden tail can point well past the panel
(a story's input row, wider than iPhone Duo's landscape card), and the glass reached out to it. Circles under the panel
give the same bounds as before. `reactionContextContentClipDelay` and `reactionContextContentClipFollowsBar` time an
opening picker's content: it opens on its own a frame or two after the glass bar's scheduled start, and restarts on the
bar's animation only for a bar that starts before that. Content that waited for a bar delayed by a busy main queue left
an empty bar for up to 2 s (#207, the Saved Messages tag picker under the "Forwarded to Saved Messages" toast).

`//submodules/ContactsPeerItem:ContactsPeerItemTests` covers `ContactItemHighlighting`, the Contacts list's highlight of
the chat a split view's detail pane shows. When the split goes away (folding iPhone Duo) it clears the selection with no
chat and progress 0; a progress without a chat must count as no selection in progress, or every row on screen takes
`1 - 0` as its highlight and stays gray, and a pressed row shows none.

`//submodules/PeerInfoUI:PeerInfoUITests` covers `channelVisibilityUsernameReleasedBySave`, which decides whether
saving Channel/Group Type asks first: only a save that clears the chat's editable username (switching to Private, or
emptying the link field) releases it for anyone to take; an already-private chat, private → public and a rename are not
asked, and collectible usernames, only deactivated, are never named. It also covers `channelVisibilityPrivateConfirmationMarkdownText`,
which sets the link the alert names in bold: `t.me/<username>`, the username alone in a translation without `t.me/`,
and a range outside the text leaves it plain.

`//submodules/TelegramUI/Components/EntityKeyboard:EntityKeyboardTests` covers `EntityKeyboardSideInsets.swift`, the
emoji / stickers / GIFs keyboard's placement beside the Duo's side strip: the grid and the centred controls (group
headers, the GIFs / Stickers / Emoji switcher) centre on the band between the side insets, and the side strips the pack
rows are clipped by; with equal side insets the old expressions come out exactly. The clipping itself is checked on
the Duo simulator.

`//submodules/PasswordSetupUI:PasswordSetupUITests` covers `twoFactorDataInputHorizontalLayout`, the bands of the
2FA data input screen per Duo posture: content, bottom button, and the text actions that take the hidden button's place
(in the fields' row in Settings, in the button's frame in the login flow); with equal side insets all are the previous
ones.

`//submodules/ItemListUI:ItemListUITests` covers `itemListDisclosureLabelConstrainedWidth`, the room an
`ItemListDisclosureItem` row leaves its trailing value after the title: the legacy reserve by default, or the
`minimumLabelSpacing` a row names (Data and Storage's usage rows use 6pt, so «Использование трафика» and a compact
size share a 390pt line; on 375pt and narrower the value truncates). Titles are never shortened for the value.

`//submodules/LegacyMediaPickerUI:LegacyMediaPickerUITests` covers `DocumentPickerPresentation`, which tells when the
system document picker of `legacyICloudFilePicker` ("Select from Files") is gone without a word to its delegate. The
picker is presented over an invisible full-screen host that leaves only through the picker's callbacks. UIKit holds the
picker's presentation back for up to 3 s, and a dismissal on the root controller meanwhile cancels it silently: the app
lock does that when the app goes inactive with passcode auto-lock on, as for the Face ID prompt of a Files app locked with
Face ID (#40, read from the code, not reproduced). The host then stayed and took every touch. A picker not on screen
counts as lost only past that limit (or at once when UIKit released it), so one still held back is never cancelled. A
`UIWindow` cannot be used in this hostless test process: it traps at exit, when UIKit invalidates its screen-based scene,
so the picker-on-screen case has no test.

`//submodules/TelegramUI/Components/RichTextEditorMediaView:RichTextEditorMediaViewTests` covers
`MediaChromeLayout`, where the article editor's glass media buttons go: a tile's "…" keeps clear of the
container's "+" and layout toggle (#28), checked over the real album layouts (`MosaicCellFrames`).

`//submodules/TelegramPresentationData:TelegramPresentationDataTests` covers the theme settings' storage and the
bubble-free mode's themes. With bubbles on, the stored bytes are master's (captured before the bubble-free fields
existed). No builtin raw value an older build does not know reaches `"t"` or `"theme_v2"`, which older builds and both
extensions force-unwrap at launch. The bubble-free theme is built and recoloured as the app does. Building a
`PresentationTheme` works in the test process (`makePresentationTheme` takes a `MediaBox` on a temporary directory);
`PresentationStrings` does not, so no `PresentationData` and no theme names in these tests.
It also covers `dataSizeString`'s `compact` format ("48 МБ", "131 МБ", "27,2 ГБ", "1 ГБ" for 1000 MB), with a
`DataSizeStringFormatting` built from plain `FormattedString`s instead of the app's strings.

The RichTextEditor SwiftPM package keeps its own suite (`swift test` / `Scripts/iostest.sh`). MtProtoKit's suite
(`//submodules/MtProtoKit:MtProtoKitTests`) also runs on macOS: `swift test` in `submodules/MtProtoKit` (the package's
test target puts the module's private headers on its search path).

Most modules still have no tests.
