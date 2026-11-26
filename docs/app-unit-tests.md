# App-side unit tests

What each app-side test target pins, and what it shows about running app code in a test process. Run one
with `Make.py test --target <label>` (root `CLAUDE.md`, "Running tests").

`//submodules/TextFormat:TextFormatTests` covers the mention/date link codecs.

`//submodules/Postbox:PostboxTests` covers `SqliteValueBox` and individual Postbox tables directly against an in-memory
value box, using `@testable import Postbox`; add new Postbox regression tests under `submodules/Postbox/Tests/`.

`//submodules/ListSectionHeaderNode:ListSectionHeaderNodeTests` pins the list section header's width split (#281): the
action (chat search's scope switch, "Show More", "Clear") keeps its full width at the trailing edge and the title is
cut with an ellipsis 8 pt before it; without an action the title keeps its old width.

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
over wired headphones, where it stays an item of its own. And it pins the output state the app log reports on every
route change (`audioSessionOutputStateDescription`: category, mode, options, outputs, hardware volume) and the route
change reasons it names.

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
a user id. It also covers the profile's pure layout and policy helpers (expanded avatar, expansion policy, gifts grid,
navigation buttons and items, profile music, side insets, the tab strip) and `ProfileV2RoutingTests`: which peers map
to which Profile v2 kind (`ProfileV2Kind`, a community maps to none) and that only the kinds the branch has taken over
(`profileV2TakenOverKinds`) open the new screen. `ProfileEntryTests` cover how the profile was entered
(`ProfileEntry`, a secret chat keeping only generic and media opens), the entry's initial tab (only one the data has:
an absent tab would never resolve) and the expansion's policy (a push within 8 pt, a close from anywhere, neither while
the in-profile search is open). Since slice 1c, `ProfileNavigationFlagsTests` pin the v2 profile's bar keys for a user
through today's button sets (Search on Files, Music, Links and Saved, More on Media, Sort on Gifts, Done while
selecting, never Edit), and `ProfileEntryTests` the tag each tab's Search searches (`profileSearchTag`). Since the
async opening (2026-11-12), `PeerInfoAvailablePanesTests` pin the tabs' all-or-nothing rule (no tabs while any kind is
still loading before the first full load, then all of them at once), the story list's rules (a list never cached keeps
today's screen waiting and reads as no stories on v2; v2 skips the list's states from before its local read,
`isCacheRead`, so a cached list is in the first data and a late subscriber never waits for the server), what Posts
appearing does to the open tab (today's screen opens Posts; v2 keeps the open tab, except for a story album's entry until
the user switches tabs), when such an entry, its Posts arriving after the first data, pins the page to Posts
(`profileAwaitsLatePostsPin`, `profileLatePostsPinStep`: Posts becoming the open tab pins, the user's tab change or
swipe ends the wait) and which tabs take a coloured profile's colour (all but the chat panes). `ProfileOpeningTests` pin that only the latest profile open is current
(`ProfileLatestOnlyGate`, so a double tap opens one profile) and which peers have a profile screen
(`profilePeerHasInfoScreen`: not a community, which opens its chat).

`//submodules/TelegramUI/Components/PeerInfo/ProfileMotion:ProfileMotionTests` (slice 2b) pins Profile v2's motion clock, stepped by hand without a display link: a spring lands exactly on its target and reports it once, each step equals Display's closed-form `NavigationTransitionSpring.advance`, a retarget keeps the velocity, the released stretch's smooth spring never passes the rest, Reduce Motion takes every spring's bounce away, the stretch settles within 0.05 pt and the expansion within 0.0005, `set` stops a channel without its completion, and a long frame advances at most 0.05 s.

`//submodules/TelegramUI/Components/PeerInfo/ProfileModel:ProfileModelTests` covers Profile v2's pure model, which
imports neither AccountContext nor PresentationStrings: the backdrop gradient (Electric Purple against Figma, ±1/255)
and the status colour; the header geometry at rest against the prototype's numbers on a 402 × 874 iPhone (rebased on
the bar's row, two-line names, side insets, a narrow band); the name's line breaking; a user's info and action rows
in today's order and conditions; the badge's precedence and the gift colours' `Int32`; and the info card's style
over a coloured backdrop, with the prototype's contrast claims (labels ≥ 3.5:1, values ≥ 3.7:1). Since slice 1b it
also covers the user's actions as values: the Mute button's result and menu, the More menu's items and conditions in today's order, the auto-delete and clear-history
submenus, each row's tap, menu, tip and icon action (`profileRowInteraction`), the action rows' actions, the reaction
rows, the bio's collapse (3 lines, 4 when exactly 4), the calls card's title and the leading cards' place in the
header geometry. Since slice 1c it covers the tabs' interactions as values: the message menus of a list row and a grid
preview (`profileMessageMenu`: Copy Link on rows only, which conditions hide Forward in each, Select hidden on rows while
searching, Delete's options replacing the menu and naming the message's own peer, no Delete while that peer is unknown) and
the selection panel's delete
sheet (`profileDeleteSheet`, "for me" for a broadcast channel); the selection toggle (a deselect with no selection
enters an empty one) and the copy-protection tip's peer (a plain user gets the secret-chat text); the Media tab's More
menu (zoom limits, the calendar, the photo/video toggle's transitions) and the Gifts tab's Sort menu and filter rules;
and when a tab's rect off screen pins the tabs (`profilePaneRectNeedsPinning`).

Since slice 2b `ProfileModelTests` also pin the pull (`ProfilePull`: the prototype's resistance, the 120 pt expand
and 50 pt collapse each time the finger crosses them, one pan that opens, closes and scrolls on from the page's top, a
fling's prediction in pull distance, a scrolled page passing the top both ways, a touch on a returning stretch), the
expanded photo's pose against the prototype's numbers (`profilePhoto`: the circle to the band's square, its corners,
tail and over-photo fraction, the 170 pt shift, the stretched circle of G's stretch-60, and on a page that scrolls on
while it closes the round avatar's circle and the island's suction fading in, `profileSuctionVisibility`), the photo's fit and its sideways-only pager (`profilePhotoGesture`), the open's start on the photo
(`profileStartsExpanded`), the rubber band past a page's end where it has no pin and the clamp at the tabs' pin,
the stretched avatar in `profileCollapse`, the header's true rest pose
(`profileHeaderIsAtRest`: only there may a layout animate the moved titles) and the avatar's taps only unscrolled
(since slice 2c part of `profileAvatarTap`); `ProfileMotionTests` the driver's frame interval from the display link's target
timestamps; `PeerInfoPaneNodeTests` route a chat's avatar tap to v2.

Since slice 1d it covers layout beyond a portrait iPhone, each rule with a `*_402Portrait_unchanged` case. The content
band (`profileContentBandInsets`) is the cards' 674 pt centred column on wide layouts, each iPhone Duo posture's side
strip and iPad's; the buttons' columns never overlap on a narrow band. The scroll offset survives a size change or a
card arriving above the tabs (`profileContentOffsetAfterRelayout`: a pinned page stays pinned). The bar's row has a
centre before the bar lays out (`profileRowCenterFallback`, with the bar's height `profileBarHeight`). The status bar's
style follows iPhone Duo's status block (`profileStatusBarIsLight`), and the Saved tab's search keeps clear of the
unfolded screen's status island (`profilePaneNavigationContentWidth`). Three of today's behaviours are pinned too: a
row's VoiceOver actions (`profileRowAccessibilityActions`: the icon and "more" inside a row, with its menu), an action
row's height for the app's text size (`profileActionRowHeight`) and an "also" username acting on a tap only
(`profileAdditionalUsernameAction`).

Since slice 1e it covers a user's remaining rows and header items. The leading cards come in today's order (unofficial,
community, calls, personal channel) and the business rows after the note. Business hours are open or closed across the
week, an interval may cross the week's end, and the days after today are listed. The location row has its map side,
tap and menu, and the verification footer never shows in reaction mode. The header shows the Balance pill from 0.1 TON
(`profileShowsWalletBalance`) and "when?" unless Premium is disabled; the hidden-community status keeps its first
component. Birthday confetti is decided once per page (`profileBirthdayConfettiDecision`), the cover takes today's
colour direction (`profileColorLook`) and the name's three marks keep today's precedence (`profileBadges`) and centre
with it (`profileNameLineMinX`). A tap on the marks never reveals a status the header hides (`profileBadgeTap`), and the
personal channel's avatar offers VoiceOver the action its tap performs (`profileChannelAvatarAction`). The hours are
read in the business's zone, not the phone's (`profileBusinessWeekNow`, `profileTimezoneOffsetMinutes`,
`profileDayMinute`). The pills' header geometry has a `test_headerPills_402Portrait_unchanged` case and a 382 pt one.

Since slice 2a it covers the header's scroll-collapse (`profileCollapse`, F §3.7) on the prototype's 402 × 874 frame:
the avatar is drawn into the island from the first point of scroll by 135 (its centre, radius, the bridge's softness
and the shading at scroll 8, 67.5 and 135 are pinned; since slice 2b, no 8 pt hold), and rides the page where there is no island (`profileIslandRect`: the
cutout, else a status-bar pill in the band just above the screen, else none). The name locks at the chat pill's line (79.2, the status at
95.9) and scales to the 17 pt title, a mark's offset shrinking with it; a one-line name only scales while it fits the
bar's room, two lines crossfade into the one-line title. The collapsed scroll is 166 for one line, 200 for two, 198
with the Balance pill. A release's hidden stop is below the buttons too (265, 299, 297; the collapsed scroll without
buttons), and a page without tabs can reach it (`profileContentHeight`; with tabs, the collapsed scroll). The open tab's
status fades in as today's (`profilePaneStatusFade`). A release inside the header's range settles at rest or hidden at
the collapsed scroll's half, never past the page's end (`profileScrollSnap`, whose settle the page runs on the motion
clock and holds on the page, `profileSettleOffset`); from above the hidden stop UIKit's own glide decides where, and
near the pin it pins, both on UIKit's deceleration. ProfileMotionTests pin the settle's channel. The titles take
their pose from the scroll less the expanded photo's shift (`profileTitleScroll`), so a title that reached the bar
stays there while the photo closes on a page that scrolls on. Since slice 2c the round avatar's rules are pinned too:
its tap opens stories first, then expands the photo where it fits, else opens the gallery, unscrolled only
(`profileAvatarTap`); the story ring counts the stories after `maxReadId` and draws inside the avatar at 108 pt and
0.9 at 120 (`profileStoryRing`, `ProfileStoryRingMetrics`); the long press reports the photo or video, none for a
personal photo, keeping the menu open for the reasons (`profileAvatarMenu`). DisplayTests
pin the iPhone 18 Pro's island (`DeviceMetricsCutoutTests`).

Since slice 3a `ProfileModelTests` pin a contact's edit mode. Edit is offered to a contact, an unknown status counting
as one, never to a deleted account or (until slice 4) a bot (`profileCanEdit`); the bar shows Edit at rest and X with
the checkmark while editing (`profileNavigationFlags`), and the note's menu offers Edit only where the profile edits.
The edit rows come in today's sections (`profileUserEditSections`: the support user gets Delete Contact only, the note
needs the user's cached data, Suggest Date of Birth needs no birthday and no paid messages). As today's, the note
field takes the data's note whenever it changes, a typed draft included (`profileNoteTakesUpdate`), and a note's
entities compare in any order (`profileSameElements`). Done's decision is `profileContactSave`: nothing changed
leaves, both names empty is refused only when something changed, a last name alone saves, and the name and the note
save apart. The edit page's soft edge fades in over 20 pt from the top (`profileEditPocketAlpha`), and a focused field
scrolls to sit with 16 pt around it between the bar and the keyboard, a field taller than the room keeping its end
(`profileEditFocusOffset`). Since slice 3b they pin the contact's photo rows: Suggest Photo with cached
data and no paid messages, Set or Change Photo (Change with a personal photo or a custom upload running), Reset under
the same condition, titled by the original's video flag or else the personal photo's (`profilePhotoResetTitle`), and
the comment, none for the support user; the avatar picker's delete only over a personal photo
(`profileAvatarPickerCanDelete`); and the header's upload overlay (`profileAvatarUploadOverlay`: a custom photo's only,
at least 0.027 of the ring, indefinite while an emoji video is not uploaded, gone once the upload ends).
Since slice 4a they pin other people's bots. The cards after the info card are sections (`ProfileSection`: header,
rows, footer) in today's order, a user's being the one actions section with the verification under it, unchanged
(`ProfileSectionsTests`). A bot's rows (`ProfileBotContentTests`): the about with Add Key (an agent with no key) or Open
App and the footer under the info card; the agent's providers (active and tappable only among several, Add Another
while a provider is not connected); the permissions (the emoji status by the bot's flag or a request, the others
requested or allowed); the trailing rows (Restart Bot when blocked, Report, then the verification or Add to Group with
the managed-by or Add to Group comment); the affiliate program last. A footer or the providers' card moves the rows
after it behind the permissions, as today's cursor; the about block keeps today's nesting (none of it without an
about, a note, a web app or the agent's button) and needs the cached data; fake and scam bots get the bots' warnings;
a reaction's rows replace the bot's. The rows' taps and menus (`ProfileBotRowInteractionTests`: a single provider's tap
opens its menu) and the More menu (`ProfileBotMenuTests`: Share Bot with a username, the privacy policy's precedence,
`/settings`, `/help` and `/privacy` in the commands' order, none of a user's items but Translate, Auto-Delete, Report
and Clear Messages). Stop's presence is today's `peerInfoHeaderButtons`, which no test target reaches.
Since slice 4b they pin a bot the account owns. At rest (`ProfileBotContentTests`): the admin footer in place of the
web app's, no affiliate card and no Report, Bot Settings first in the trailing card, and the Balance section with a row
per currency that has revenue; none of it in reaction mode. Edit is offered only for such a bot (`test_canEdit_ownBotOnly`,
`ProfileV2RoutingTests`' `test_takenOver_ownBots`). Its edit page (`ProfileBotEditTests`): today's sections in order
(Username and the affiliate program where the app configuration allows it, Verify Accounts for a verifier, BotFather's
rows, Delete Contact for a contact, then the community's rows by its link and membership); each row's action and
BotFather's start payloads; Done leaves when nothing changed, refuses an empty name and a changed description over the
account's limit, and saves only what changed; without the bot's editable info it falls back to a contact's save or
leaves. The photo (`ProfileAvatarUploadTests`, `ProfileAvatarTests`): the bot's own photo uploads on the avatar as a
custom one does, and the editing avatar opens the gallery with photos and the photo setup without. The previews tab
(`ProfileBarMenusTests`; `PeerInfoPaneNodeTests`' `ProfileNavigationFlagsTests`): More only with previews to edit, its
items' order and conditions, and Done while previews are selected or reordering.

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

`//submodules/TelegramUI/Components/Chat/ChatEmptyNode:ChatEmptyNodeTests` covers where the empty private chat's greeting
sticker comes from (`chatEmptyNodeGreetingSticker`, #308): the prefetch manager's preloaded sticker, or a random
greeting sticker when that is nil (it is until the first one is prepared, which a chat opened at launch from a t.me link
precedes), shown as soon as the greeting stickers are stored.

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
input panel (also when its layout reports no corner blocks) and the trailing buttons clear of the status corner, on its
unfolded landscape the flip and flash buttons in the chat's pane beside the chat list, while an iPad keeps them at the
window's edge (c/68104, #276), and on every phone the touches that reach the panel above a bot keyboard, which the
window does not report as input.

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

`//submodules/TelegramUI/Components/Stories/StoryContainerScreen:StoryContainerScreenTests` covers when the ••• menu of
a channel's or group's story offers "Live Settings" (`storyContextMenuOffersLiveSettings`): only for a live stream, and
only to an admin who can post stories. A photo or video story has no stream call to configure, so the item did nothing.
It also covers the side area beside the story (`storyViewerSideAreaContains`): left or right of the iPad card (and
iPhone Duo's unfolded one) or of the folded Duo's band, from the story's right edge on. There the backdrop or the strip
takes the touch: its taps go to the previous or next story and its vertical swipe drives the story's dismiss pan
(#269); on the story and above or below it the story's own views take it. One finger drives that pan at a time
(`storyViewerDismissPanIsDrivenElsewhere`): a pan on the story or beside it does not start while the other one drives,
and the recognizer that drives is never refused, so a second finger on the story gets the answer it always had (a
refusal failed the pan mid-drag and could leave the story paused) and a phone without the backdrop or the strip keeps
its behaviour. In the folded Duo's strip (`storyViewerSideStripTakesTouch`, #258) the viewer takes every touch, so none
reaches the chat list behind it, and none inside the band or without one.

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

`//submodules/UrlHandling:UrlHandlingTests` covers the `t` parameter of t.me message links (`hTmeParseDuration`),
through `parseFullInternalUrl(context:url:)` and `parseInternalUrl(context:query:)`, the parses without a shared
context. A chat parses its inline URL buttons' t.me links while laying them out, so a `t` that does not parse or lies
outside `0...Int32.max` seconds is dropped, never trapped on: the link keeps everything else and has no timecode. It
also pins that an `@id` link takes only a positive user id: a negative one that does not fit `Int32` has no
`PeerId.toInt64()` form, which opening it needs. A `t.me/bg` link keeps `intensity` only in `-100...100` and
`rotation` only in `0..<360`: a background link's preview takes `abs(intensity)` while it lays out.

`//submodules/TelegramUI/Components/Stories/StoryFooterPanelComponent:StoryFooterPanelComponentTests` covers
`storyFooterCountSegment`, the one segment every counter of the story footer (views, reactions, reposts) is drawn with:
`countString`'s compact form, "151.1K" and "1.2M", never the full integer.

`//submodules/TelegramUI/Components/MediaScrubberComponent:MediaScrubberComponentTests` drives the media editor
trimmer's `TrimView` (a real view with `defaultDarkColorPresentationTheme`) through a drag of the trimmed selection,
feeding every intermediate range back through `update` as the editors do: the selection moves with the finger, 1:1 in
the strip's points, measured from the range it had when the finger went down, and stays clamped to the video's ends.

`//submodules/SearchBarNode:SearchBarNodeTests` covers `SearchBarTokenFieldLayout`, where a search field's tokens (a
forum's avatar, a filter) stand against its field editor. UIKit keeps an empty field's caret 8 pt clear of the editor's
left content inset (the tokens' width), so the editor rests at `-(inset + 8)` and the tokens are laid out 8 pt left of
their container to start at the clipping edge there; every offset the field sets itself is that rest or steps towards
it, since at `-inset` the first token is cut by 8 pt and UIKit leaves it so while the field holds text. A field without
tokens keeps its zero offset.

`//submodules/AttachmentUI:AttachmentUITests` covers the attach sheet's caption panel opting out of the window's
interactive keyboard drag (`attachmentPanelConfigureCaptionPanelView`): a selection-handle drag that starts on the
caption must not drag the keyboard and the panel with it (#287). The test applies it to a modelled sheet (a grid view
above a caption panel view), hit-tests from its root and asks `doesViewTreeDisableInteractiveTransitionGestureRecognizer`
of the hit view, as `Window1` does. It cannot build a real `AttachmentPanel` (that needs an `AccountContext`), so the
call in `loadTextNodeIfNeeded` is checked on the simulator, not by the test.

`//submodules/WebUI:WebUITests` covers the glass of a Mini App header's back and "…" buttons over a header colour the
app sets (`webAppHeaderButtonsGlass`, #301): the header's own colour a step lighter on a dark header and a step darker
on a light one, dark exactly when the header's title is white, with glyphs of the title's colour. `WebAppController`
itself needs an `AccountContext`, so passing it to the bar (`updateNavigationBarTheme`) is checked on the simulator.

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
date header's space (`chatHistoryMessageFrame`), for the fit too, as the scroll to an anchored post is. And
`chatSubjectOffersQuickReplies`: a chat's scheduled messages offer no quick replies (a quick reply is sent at once, never
scheduled), the chat itself does (#259). And `chatReplyThreadSendDefaults`, what a message sent in a reply thread
falls back to without a thread or reply of its own: a forum topic or comment thread replies to its root message, while
a Saved Messages or channel Direct Messages (monoforum) sub-chat, keyed by a peer id, names its thread and replies to
nothing; media sent in a Direct Messages sub-chat without a reply had no thread and failed (#264).

`//submodules/ReactionSelectionNode:ReactionContextGeometryTests` covers the reaction bar's pure geometry (`Geometry/`,
linked without AccountContext), among it `reactionContextBackgroundContentBounds`, what the reaction panel's background
(the glass) covers. Its tail's circles widen it only when the tail is shown: a hidden tail can point well past the panel
(a story's input row, wider than iPhone Duo's landscape card), and the glass reached out to it. Circles under the panel
give the same bounds as before. `reactionContextContentClipDelay` and `reactionContextContentClipFollowsBar` time an
opening picker's content: it opens on its own a frame or two after the glass bar's scheduled start, and restarts on the
bar's animation only for a bar that starts before that. Content that waited for a bar delayed by a busy main queue left
an empty bar for up to 2 s (#207, the Saved Messages tag picker under the "Forwarded to Saved Messages" toast).

`//submodules/TelegramUI/Components/ContextControllerImpl:ContextControllerImplTests` covers `PortalTransitionStaging`,
which hands a message's content between the chat and its context menu: the open stages it from the chat and settles it
into the menu, the dismiss stages it from there and settles it back. Staging moves only the content's view, so content
staged straight from the chat (a dismiss tapped before the open had settled) still has the chat's node as its parent,
and `addSubnode` would leave its view in the staging's wrapper, which is then removed: the message vanished from the
chat and its area stopped taking touches until the item was recycled (#290).

`//submodules/ContactsPeerItem:ContactsPeerItemTests` covers `ContactItemHighlighting`, the Contacts list's highlight of
the chat a split view's detail pane shows. When the split goes away (folding iPhone Duo) it clears the selection with no
chat and progress 0; a progress without a chat must count as no selection in progress, or every row on screen takes
`1 - 0` as its highlight and stays gray, and a pressed row shows none.

`//submodules/ContactListUI:ContactListUITests` covers `contactsNavigationButtons`, the Contacts screen's navigation bar
buttons: no sort button while the list shows no contact (the "Invite Friends" and permission rows are not contacts), and
the button kept until the list has its first contents. `ContactListNode` publishes `hasContacts` before the list's
transaction, whose completion can set `ready` and start a push that holds the bar as it is.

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

`//submodules/ItemListPeerActionItem:ItemListPeerActionItemTests` covers `itemListPeerActionTitleConstrainedWidth`,
the room an `ItemListPeerActionItem` row gives its title: up to 12pt before the row's right inset, as
`ItemListPeerItem`'s titles end, so a long title ("Create Group with [Name]" in a profile's Groups tab, #279) truncates
inside the card instead of running past its edge.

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
