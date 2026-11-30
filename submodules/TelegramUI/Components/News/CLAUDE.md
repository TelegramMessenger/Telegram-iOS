# News tab

The News tab (`NewsScreen`) draws its own header (`NewsHeaderView`) over two CoreList feeds (For you, Added) of
`NewsFeedPostComponent` rows. Pure decisions (row geometry, refresh model, swipe rules) live in `NewsFeedSupport`,
which has a host-free `ios_unit_test` (`//submodules/TelegramUI/Components/News/NewsFeedSupport:NewsFeedSupportTests`,
run via `Make.py test --target`).

## News follows the feed API's switch

`isNewsFeedEnabled` takes `apiIsAvailable` (default `newsFeedApiIsAvailable`, which is TelegramCore's
`TELEGRAM_NEWS_FEED_API`; `submodules/TelegramApi/CLAUDE.md`, "Parking an API") and is false while it is, before
`news_feed` and Premium. With the feed API parked the tab, the channel bar's News states and the title's mute badge are
gone for every account; `NewsScreen` is still created, like the hidden Calls tab, and never loads, so no feed context
starts. The app's News code has no `#if`: it compiles and its tests run in either build; the parameter exists so the
tests can pin the app-config rule as it applies with the API.

## Compact / Expanded posts (2026-10-23; the header's switch 2026-11-24)

The header's switch, where the "…" button was, and the last section of the "…" menu, which a long press on the tab
bar's item shows, switch every post row between **Compact** (channel line, up to three lines of text, thumbnail) and
**Expanded** (a feed as in Threads/X). The choice is `NewsFeedSettings.displayMode` (`TelegramUIPreferences`, shared
data key `newsFeedSettings`), read by `NewsScreenNode` and applied to both feeds and search results through
`NewsFeedItemEnvironment.displayMode`.

**Search results highlight their query** (`NewsFeedPostComponent.searchQuery`, set by `NewsSearchContentNode` to the
query the shown results answer). A compact row does what the chat list's results do (`ChatListItem`): its text starts
just before the first match behind an "…" when the match is more than 24 characters in (`newsSearchSnippetStart`,
`newsPreviewTextSuffix`), and every match (`findSubstringRanges`) is drawn in `chatList.messageHighlightedTextColor`. An
expanded row's bubble gets the chat's own in-message search highlight
(`ChatMessageFeedItemActions.searchTextHighlight` → `ChatControllerInteraction.searchTextHighightState`); a match
below Show more is marked once the text is expanded.

- **The header's switch** (`NewsDisplayModeButtonComponent`, a `.custom` button of the header's
  `ChatListHeaderComponent`) shows what a tap does, not the mode on screen: the arrows point outward (Expand) in
  Compact and inward (Collapse) in Expanded, as its VoiceOver label says. A tap switches the feed at once
  (`NewsScreenNode.toggleDisplayMode` → `setDisplayMode`; there is no menu to wait for) and plays the animation into
  the new mode once: `anim_expandtocollapse` (outward to inward) into Expanded, `anim_collapsetoexpand` (inward to
  outward) into Compact (`TelegramUI/Resources/Animations`, drawn on the "…"
  animation's 30 pt grid, in its 44 pt cell). A mode rests on the last frame of the animation into it, which is the
  first frame of the animation out of it, so each change starts where the previous one ended. Both animations are
  loaded once and take turns showing: swapping one `LottieComponent`'s content would load the new animation a turn
  later and show the old one's frame meanwhile. Every change of the mode moves the arrows (the menu, the pinch), and
  only a change made with News on screen animates them (`NewsHeaderView.setDisplayMode(_:animated:)`): not the mode
  read from the settings, not under Reduce Motion, the app's or the system's (`newsDisplayModeArrowsAnimate`), and not
  off screen, where a play would wait and start when News next appears. A change during a glass hold (a chat popped
  back to News, the transition's glass still finishing above the bar) ends the hold first
  (`newsDisplayModeChangeHandsOverGlassFirst`): the hold keeps the bar's capsules out of the window, where the
  animation would stop on its end frame. A change turned back mid-animation starts the reverse one as far from its end as the first had come from its
  start (`newsDisplayModeReverseStartFrame`). A change lays out only the header's buttons: a layout pass of the whole header would cut what it animates
  meanwhile. The arrows take the bar's `buttonColor` in every theme, as the "…" animation did (`MoreHeaderButton`), the
  bar owns the switch's taps, highlight and glass, and VoiceOver names its action (Expand / Collapse,
  `VoiceOver.Common.*`: a mode's name would be heard as the mode on screen) and offers the tab bar menu's Reload Feed
  and Mark All as Read as its actions (`NavigationBarComponent.Button.accessibilityActions`): VoiceOver cannot
  long-press the tab bar's item. **The switch and the pinch wait while a tab's shutter swaps the pages**
  (`newsDisplayModeSwitchIsAvailable`): a change then would morph the page on screen and switch the other at once. The menu's choice and the stored choice
  always apply. A stored choice read while the screen's own save is out is not applied, but it still counts as the
  first read, so later changes from elsewhere morph (`NewsDisplayModeReports`). On iPhone Duo the
  switch is in the side strip, as the "…" button was (`.custom` is a column item).
- **The "…" menu** (`NewsScreen.tabBarItemContextAction`: Reload Feed, Mark All as Read, Compact / Expanded) is the
  tab bar item's; VoiceOver reaches its Reload Feed and Mark All as Read as the header switch's actions. Its Compact / Expanded items show the size icon on the left and the current mode's check on
  the right: `icon` with `iconPosition: .left`, and the check as `additionalLeftIcon`, which
  `ContextControllerActionsStackNode` lays out on the RIGHT despite its name (the rich-text editor's list items use
  the same pair).
- **One component, two layouts.** `NewsFeedPostComponent` keeps its compact layout untouched in `updateCompact`
  and adds `updateExpanded`; the avatar, channel name, badge and time are the *same* `ComponentView`s, restyled
  and moved, so a mode change is one animated CoreList pass (`NewsScreenNode.displayModeTransition`, the 0.5 s
  spring) in which their frames travel and the row's height rides the spring. `morph(from:to:transition:)` adds
  the rest: the compact text scales 15 pt → the bubble's font size and travels to the bubble's text origin while
  the bubble fades in over it, and the row's own avatar grows 16 → 36 pt while it flies to where the list has
  placed the floating one (`aimAvatarHandOff`); the reverse plays the same paths back. The list places attachments
  only after the row's update, and again at every pass and display-area change of the turn (the header's fold):
  `attachedItemsUpdated` re-aims the flight until it is committed. The floating avatar takes over in the frame the
  flight lands: in the row's slot, stuck at the header's edge, or parked at its run's end. A later post of a run
  fades its own avatar out as it grows. On a join, the own avatar slides under the run's avatar already on screen.
  Back to compact, the own avatar starts where the floating one is on screen. **The thumbnail and the gallery's
  first photo travel as one picture.** Both draw the whole picture and show it aspect-filled: the thumbnail's
  drawing covers its square with an even overflow (`newsThumbnailDrawingSize`), so at rest it is as sharp as a
  square drawing, and the gallery photo's node is `scaleAspectFill`. They take one path on the pass's spring
  (`morphFirstGalleryItem`, inside the clipping strip, which cuts only what the thumbnail covers). The thumbnail
  holds over the first 55 % and dissolves into the photo, and "▶ 0:12" rides the corner. Back to compact, the
  thumbnail stands in the photo's place with the photo's pixels, opaque, the photo hides at once, and the
  thumbnail travels home. A gallery scrolled away from its first photo, a first item that is another media, a
  panorama wider than 4:1 or a thumbnail with no image yet gets a fade. The morph's blur is everything's but the
  first photo's: blurred, the photo travelling under the thumbnail would ring it with a halo. **A morph starts
  from what is on screen** (`MorphOrigin`, read from the layers' presentation while they animate), so a switch
  flipped back mid-flight turns around where it is instead of jumping to the end of the first path. Do not give the
  two modes different item identities or component types: CoreList would replace the row instead of animating it.
  The expanded content view lays its subviews out immediately the first time (`hasLaidOut`): it is made inside the
  morph's animated pass, and its gallery, a scroll view, would otherwise grow out of a corner.
- **The end of a morph's animations is its end state.** A view's model value is what shows once the render server
  drops its animations, which happens frames before their completions run on the main thread. A completion may only
  clean up what is already invisible: a thumbnail left at model alpha 1, for a frame animation's completion to hide,
  shows for those frames, zoomed to the gallery photo's size.
- **A row clips itself while its height animates** (`clipWhileHeightAnimates`): its layouts take the new height at
  once while the host animates its frame on the pass's spring, so a growing row reveals its new content and a
  shrinking one cuts its old content (a switch, Show more). Unclipped, a growing row
  draws its new content at full height over the rows below, which ride the same spring and draw nothing behind
  themselves. The clip is lifted when the pass ends: at rest a handed-off avatar may stand partly outside the row.
  **A morphing row takes no touches until it lands** (`isMorphInFlight`, `NewsPostRevealView.suspendsInteraction`):
  no tap, highlight, long press (it would hand the avatar over mid-flight) or new swipe, and its content (links, the
  gallery, Show more), which may be drawn far from its frame meanwhile, takes none. The list's scroll and the tab bar's
  swipe still begin on it: a touch on a row whose content takes none lands on the reveal view, which UIKit asks about
  those recognizers too, so it refuses only its own.
- **The bubble container never animates its height.** The item inside is turned by π about the container's
  centre, so a height that animates shows the item above its place by the growth at first (Show more pushed the
  text up). Its origin never changes between layouts, so an immediate frame keeps the content put while the
  rows below move.
- **The bubble is the chat's own.** The expanded text, link preview, polls and files are a real
  `ChatMessageItemImpl` node from `SharedAccountContext.makeChatMessageFeedItem`, the preview factory with
  `ChatMessageFeedItemActions` (links, media, peers, Instant View, reply headers) routed to the screen. Four flags
  on `ChatMessageItemAssociatedData` make it a feed bubble: `hidesBubbleBackground` (no background, so the row's
  shows in both themes), `hidesAuthorHeader` (the row draws the channel line; without it a channel post shows the
  channel's name inside the bubble too), `hidesShareButton` (no share arrow beside the bubble) and
  `hostHandlesGestures` (the row's long press is the menu, and the bubble's tap recogniser fails on what the bubble
  does not act on: it would otherwise begin on the lift to wait for a double tap and the row's tap would never
  fire). Its **status line (views, time) is hidden by passing bubble corners with `hasTails: false`**: the text
  and link preview content nodes draw no `ChatMessageDateAndStatusNode` then (that is their own rule, no flag),
  and the row shows the views, with the chat's `Chat/Message/ImpressionCount` icon, and the time in its channel
  line. It is **not** a preview (`isPreview: false`): a preview hides a link preview's action button, and the feed
  shows Instant View. The item lays itself out for the chat's rotated list: `NewsBubbleSlot.containerNode`'s
  `subnodeTransform` turns it back (as `RankChatPreviewItem` does).
- **Bubble geometry is placed by constants, not measured** (`NewsExpandedPostMetrics.bubbleTextLeadingInset`,
  `bubbleTextTopInset`, `bubbleWidthOverhead`): an incoming bubble's text starts 20 pt into its item and 6 pt under
  its top, and the item's width is the wanted text width plus 40. The 40 is specific to channel posts: a
  broadcast channel's bubble is allowed the full width (`allowFullWidth` in `ChatMessageBubbleItemNode`), so the
  36 pt `maximumWidthFill` inset of an ordinary chat never applies, and the item takes only 3 (no share button)
  + 9 edge insets + 6 content inset + 22 text insets. Assuming the ordinary 73 let text run past the column by
  up to 33 pt. If those constants change in the bubble, the column shifts.
- **A post's buttons (its inline keyboard) stay in the bubble, under it, on the column, on glass.** The bubble draws
  them below its content's frame (`contentFrame()`), so a slot's bottom is `ChatMessageItemView.contentBottom()`:
  sized by the content's frame, a row let them hang over the next post. With `hidesBubbleBackground` the bubble lays
  them out as a chat without bubbles does, as glass capsules (in bubble mode a button's plate is drawn from the chat's
  wallpaper node, which the feed item does not have, so only its title showed), and as wide as the text column, where
  link previews also sit. Their titles and type icons take the text's colour, as without bubbles: the feed item's
  theme is the app's with that one change (`makeChatMessageFeedItemTheme`, kept per app theme so the item's theme stays
  one object; the theme's white, made for a wallpaper's plates, vanished on a light capsule). A tap on one is the
  button's (`ownsGesture`); its long press opens the row's menu (the
  feed's button menu does nothing). A cut post split around Show more keeps them on its preview part only. A sticker or
  a round video with buttons is not covered: those item nodes lay out their buttons themselves.
- **Photos and videos never reach the bubble; round videos do.** `newsExpandedPostParts` strips photos and videos
  (not `isInstantVideo`) into the horizontal gallery (`newsExpandedGalleryLayout`: one item keeps its aspect,
  several share the 270 pt height; a video shows its thumbnail with "▶ 0:12", as the compact row does, and opens
  the viewer) and gives the bubble a copy of the message with the rest of its media, which the chat's nodes draw
  and play as in a chat (the feed item gets the user's autoplay settings, and each item node is told it is
  `.visible`). Left in the bubble, a video would sit above the text, as in a chat, while the photos sit under the
  text in the gallery. The reactions and comments-thread attributes are stripped as well, and the row draws
  neither: the feed shows no reactions line and no comments pill, by design. The gallery is a full-width scroll
  view whose content starts at the column, so scrolled content passes under the avatar's column. It is the only
  `UIScrollView` in the feed's rows, so it hides UIKit's automatic edge effects (iOS 26): sliding under the header's and
  the tab bar's glass as the list scrolls, it would get a soft blur at its edges that rides with the row. A gallery photo
  is a `TransformImageNode`, so the media viewer zooms out of it and back into it (`NewsGalleryTransition` →
  `OpenChatMessageParams.transitionNode`), as from a chat's photo.
- **The avatar floats, as a group chat's gutter avatar does.** An expanded row hides its own avatar and
  publishes `NewsFloatingAvatarAttachedItem` through `CoreListComponentItem.attachedItems`, keyed by the
  channel: CoreList's run attachments (`CoreListAttachedItem`, the mechanism behind the chat's date and avatar
  headers) make one avatar for adjacent posts of one channel, clamp it into the display area while the run is on
  screen (`.overlay`, `.top`, `isFloating`) and park it at the run's end. The row learns its attachment views
  through `CoreListComponentAttachmentsReceiver` and hands each a closure returning its gallery's frame and
  scroll, so an avatar over a gallery scrolled under its column moves aside (`newsExpandedAvatarOffset`, applied
  on every stick update). Do not draw the avatar in the row again: two avatars, one of them not floating. The
  row hides the floating avatar (`updateFloatingAvatarVisibility`) only while its own stands in for it: flying into
  its place in a morph from compact (only a new floating avatar), or pressed / lifted into a context menu. It shows
  in the frame the own one hides, gliding the rest of the way if a scroll moved it meanwhile (`takeOver`). A view
  another row's flight lands on stays hidden for that row (`landingRow`). On a morph to compact it is hidden at once
  while the list fades the departing attachment out.
- **Show more.** While a post is collapsed (until Show more: `NewsScreenNode.expandedTextPosts`, per post identity,
  for the screen's lifetime) its text is cut to its first ten lines (`newsCollapsedCut`: laid out at the bubble's
  text width with its entities in the chat's fonts; `newsCollapsedTextLength` keeps its start and trims only the
  spaces and breaks ending the cut). The cut keeps the entities over the kept text (`newsCollapsedTextEntities`):
  … joins an entity running across the cut, a bare URL cut in two keeps its whole target, a mention cut in two is
  left plain, and a code block keeps its language only while it is whole (the bubble caches a block's highlight on
  the message under its text, and a cut block's would replace the whole block's). It is drawn exactly as the start
  of the whole text, so Show more changes only its last line; a cut that dropped the entities or trimmed the text's
  start would ghost its plain glyphs over the bold and link-coloured ones. Links in the cut are live. Show more
  never sits under a link preview: a collapsed message with a webpage is split (`newsCollapsedMessageParts`) into
  the cut text's bubble and a second, preview-only bubble after Show more (`NewsBubbleSlot`, one per bubble).
  Toggling it is an animated list pass (`displayModeTransition`). **Show more reveals the rest**: the bubble sits in
  `bubbleClipView`, whose height grows on the pass's spring from the cut's bottom to the whole text's while the
  bubble container stays put. The gallery, the separator and the rows below ride the same spring; Show more rides
  with them under a clip whose top is the reveal edge, so the revealed text covers it and never crosses it. Only the
  cut's last three lines crossfade (the …, a word it pushed down), on the row's colour, so the glyphs both drawings
  share stay exact (not on a fresh row's tint, nor over the swipe's surface: an opaque band would hide them), and the
  text is drawn synchronously for that
  pass: the chat's text draws a frame after its layout. A bubble with anything under the text (media, an inline
  keyboard, a fact check) or above it, a link preview, a width change or the reverse (no UI) still crossfades in
  place (`fadeOutSnapshot`: what was there fades out as a snapshot over the new content). Crossfading every Show
  more would dim the lines both drawings share and fade the new ones in at once, past the row's growing bottom. The
  rows below stay loaded through the pass: the list's margin grows by the post's hidden lines (`textExpansionGrowth`,
  `prepareHeightChange`). Without that, a pass that only reconfigures rows carries nothing out of CoreList's window,
  and they would vanish in the first frame. Only the list on screen animates, the others take the change at once;
  in search that is the search's own list.
- **An expanded row does not highlight on a press** (`highlightsOnPress`, by the row's own mode): it is read in place,
  as a post in a feed. A compact row highlights as the chat list's rows do.
- **Taps.** The row's tap leaves the gallery, Show more and whatever the bubble owns
  (`NewsExpandedPostContentView.ownsGesture`, asking the item's `ChatMessageItemView.ownsGesture`: a link, a
  mention, the bubble's media), and take the rest, the bubble's plain text included, as the space beside it; the
  row's `open()` then shows a cut post's rest first and opens a whole one in its chat. A cut post's entities are the
  bubble's, as in a whole post: a tap on a link or a mention by name opens it. A tap on an `@username` mention, a
  hashtag, a quote or code does nothing, because the feed item's `openPeerMention`, `openHashtag` and `copyText` are
  empty and the bubble still owns those taps. A tap on its plain text shows the rest, and so does a tap on a
  collapsible quote: the bubble does not own it, and its text toggles the quote as well. **The feed item has no
  `tapMessage`** (`makeStandaloneChatMessageItem` passes nil for the feed): with any closure there the bubble
  answers a tap on its plain text with an empty action of its own, so the row's tap never fires, and reply
  headers stop navigating (they are gated on `tapMessage == nil`); a reply header's tap reaches the screen as
  `ChatMessageFeedItemActions.navigateToMessage` → `NewsFeedPostExpandedContent.openMessage`, which opens the post
  once its chat's peer is known. That alone is not enough: on the lift the bubble's recogniser goes `.began`
  (`.waitForDoubleTap`) and the row's tap fails with it, so with `hostHandlesGestures` the bubble's
  `tapActionAtPoint` answers `.fail` when nothing of the bubble's is under the finger, and the row's tap recogniser
  allows simultaneous recognition with everything but a pan. The gallery strip is full width: only its items are
  its own, the space beside them is the row's. The bubble's own click-through is not used.
  **A long press is a context gesture** (`ContextControllerSourceView` around the row's content, as the chat
  list's rows): activating it fails the row's tap and the swipe, so nothing opens under the menu, and the bubble's
  own context gesture is off (`ChatMessageItemAssociatedData.hostHandlesGestures`), so it cannot race the row's. It
  does not begin where the bubble owns the long press (a link's copy / open menu). **The menu shows a preview of the
  post, not the row** (the design of 2026-11-27; `NewsScreen.openPostMenu`, both through a `.controller` source that
  grows out of the row, `NewsPostPreviewContentSource`): a compact row's is the channel's chat at the post (the chat
  list's preview of a search result: `.standard(.previewing)`, `canReadHistory` off until a tap on it opens the chat,
  which counts as `open_post` but starts no recommendation visit); an expanded row's, and every sponsored post's, is
  the post on a card (`NewsPostPreviewController`): the row's component with `isPreview` (its own avatar drawn, no
  chevron, no separator, the whole text with no Show more), laid out at the screen's width less 16 pt a side, 6 pt
  above and 4 below it, never taller than the room above its menu (`previewCardMaxHeight`: the window's safe area, as
  this screen's layout has no top inset under the tab bar, 8 pt above the card, and the menu's measured height). **A
  taller post scrolls in the card** (a `UIScrollView` with no bounce for a post that fits, UIKit's edge effects
  hidden, its indicator inset by the card's 30 pt corner radius at both ends), its last lines fading into the card under a 42 pt gradient of the card's colour that goes over the last
  42 pt of the scroll (the card and its corners stay opaque). **Its text can be selected** as in a chat's message
  menu (the design of 2026-11-30): the card's source passes touches (`passthroughTouches`), the content's
  `textSelection` (`ChatMessageFeedTextSelection`, through `ChatMessageFeedItemActions`) gives the selection its root
  (the screen's node: the selection's menu keeps to its root's bounds in the window), its menu in the global overlay
  and its actions, and the slots turn it on with `ChatMessageItemView.setTextSelectionAvailable` (the bubble keeps it
  over relayouts; its context source nodes are untouched). A feed bubble's selection offers no Quote and shares a
  part of the text (`hostHandlesGestures`); Copy and Share follow copy protection as in chats. The screen performs
  Copy, Look Up and Speak, and closes the menu before Share (the share screen with the text) and Translate (the
  system sheet where the server asks for it, `TextProcessingScreen` otherwise), as the chat does
  (`NewsScreen.dismissPostMenu`). **Nothing else in the card acts**: its hit test answers only the selection's view
  (the text and its knobs) and the scroll view, and every recogniser in the post but the selection's is turned off
  (the row's tap, the bubble's, a gallery's scrolling), so links, media, Show more and spoilers' taps do nothing; the
  card's content closures are empty besides. A hold of 0.3 s on text selects a word; a drag scrolls (the scroll's pan
  fails the selection's hold), and a knob dragged past the card's edge scrolls it.
  **The avatar is handed over on the press's first frame** (`applyPressScale`, the source view's
  `customActivationProgress`, which re-does its default scale about the content's centre): the row's own avatar takes
  the floating one's place (`handedOffAvatarFrame`, in `lensView`) and the floating one hides, so the press scales it
  with the cell; a row the floating avatar is not over shows none. A release without a menu restores it on the next
  turn (the activation follows the `.ended` at once and keeps it, `pressActivated`), and so does a release before the
  press's first progress update, which gets no `.ended` (`endPressIfReleasedEarly`); the menu's dismissal restores it
  (`contextMenuEnded`), unless a new press has begun meanwhile (`isPressing`). The row's lift machinery (an `.extracted`
  source on `contextContentView`, scaled to leave 16 pt a side, rounded to 26 pt, `finishPutBack`) is still in the row
  but nothing opens a menu with it now. A press that opens the menu is ended twice (the source view's `.ended(0)` at
  activation, then the menu's `endPressedAppearance`); the second must not re-animate the release, or the press drops
  in one frame. **The menu** (`NewsPostMenu`): For you's Interesting and Not Interested side by side, each a thumb over
  its title (`NewsVoteContextItem`, a custom row of two buttons, 72 pt with the separator's row under it: it takes taps only, not the drag from the long
  press), then Share (the Forward arrow; the share screen); Added's and search's, Share only. Show in Chat is gone: the
  row's tap and the chat preview's open the post. A long press on the tab bar's item shows the "…" menu
  (`tabBarItemContextAction`), the only place it is now (VoiceOver: the header switch's actions). The tab bar's swipe yields to a gallery that can scroll
  (`NewsFeedListView.hasHorizontalScrollingRow`), and so does the row's own swipe
  (`NewsPostRevealView.hasHorizontalScrollingContent`, asked in `gestureRecognizerShouldBegin`: the control's
  recognizer makes every scroll view's pan wait for it, the gallery's included), otherwise the gallery could never
  be scrolled.

## The feeds fly on the render server; what follows them is recorded (2026-11-20)

Both feeds decelerate with CoreList's keyframe flights (`NewsFeedListView`), which keep going through main-thread
stalls; they used `.stepped` physics so the header stayed in step. What follows the offset rides each flight
instead (design: `docs/superpowers/specs/2026-11-20-news-keyframe-scrolling-design.md`):
- **The header and the two pills are recorded** onto the active feed's flights (`MotionBake`,
  `NewsScreenNode.headerBake`): its pass runs at the flight's vertices in record mode (`applyScroll(…, mode:)`) and the
  layers' poses play as keyframes. Kinks at 0, the soft edge's ramp and the fold's end (`newsHeaderRecordingKinks`); a
  flight past them records nothing. A flight published before row 0 loaded (a fling from deep in the feed) is recorded
  on the first tick that finds row 0 (`newsHeaderRecordsOnTick`). A brake records the braked flight; a drag (but a
  trackpad's, which begins before it catches the flight: `newsHeaderRecordingEndsAtDragBegin`), the search or a change of
  the page on screen (a tab, Added's jump) ends the
  recording; a layout re-records it if its list is still the one on screen, and so does a pill appearing or resizing
  mid-flight (a recording asks for its layers once: `newsHeaderRecordingTakesPillChange`). Offset reports leave the
  header to it (`newsHeaderAppliesOffsetReport`). CoreList reports a flight's end before it publishes the flight as gone,
  so a snap started at that end is already flying, recorded, when the old flight's end arrives, which then settles
  nothing (`newsHeaderSettlesAtFlightEnd`).
- **The refresh drop has a recording of its own** (`dropBake`, over the drop alone, for a flight that passes the top:
  `newsRefreshDropPoseInput`): a fling's bounce grows it out of the island (`NewsRefreshModel.idleDropPose`). Its glass
  is a `.roundedRect` (its frames and `cornerRadius`, written at once with no layout pass, which every recording
  captures; `cornerRadii` is captured too), the sticker's
  frames are its mask's `contents` (`MotionBake.Captures.masks`, which also takes the pre-26 glass's rim). **Its glass
  stays on at every vertex** (`newsRefreshDropGlassIsOn`): the effect is no layer property, and a bounce ends with the
  drop gone, so written off at the last vertex it was off for the whole bounce; the recording's end turns it off. The
  refresh controller leaves the idle drop to it (`newsRefreshPoseIsWritten`). The CoreList demo's
  `-glassRecordingProof -glassProofRoundedRect` shows such a drop recorded and played with the main thread blocked.
- **The floating avatars' stick line** is CoreList's (`.followsFirstRow(minimum:)`, the folded header's bottom edge,
  `newsFloatingDisplayTopMinimum`, set per layout): it rides the top row through the fold and holds, in the solve and
  the flight tracks alike. Every run starts at or below the top row, so this places the avatars as a display top fixed
  at the minimum would (CoreList's `AttachmentDisplayTopTests`). With the search open it is `.insets`, written each
  frame as before.
- **The refresh pull runs on the main thread** (`newsFeedScrollsOnMainThread`): from a finger pulling past the top,
  through the release, the hold and the refresh, until the list rests with the refresh over (decided again at the
  list's rest and at the refresh's end, `NewsRefreshController.onRefreshEnded`); the refresh model is stepped every
  frame. A fling's bounce at the top stays a flight and records its drop.
- **The snap** of a half-folded search plays as the engine's animated scroll (`animateScroll`), recorded as a fling.
  Scroll to top (the tab's re-tap, either pill) stays an animated pass, and **the header follows its travel frame by
  frame**, where the rows are drawn (`NewsFeedListView.followViewportAnimation`, `newsFeedReportsSettledOffset`): on the
  pass's own spring it ran its unfold from the first frame, while its pose changes only over the last `blockHeight` of
  the travel, so the search opened over rows still on their way (2026-11-30).
- The feeds preload 600 pt (chat list v2's root list), so a fling toward the top is recorded again before the fold.
- Not yet checked on screen (News was parked when this landed): the design's criteria (the field, the pill and the
  stuck avatars within 1 pt of the content in every frame of ten flings to the top, with a stall proof; the snaps;
  a fling's bounce growing the drop; ≤ 8 ms per recording) are the first check once News runs again.

## The header's island and pills centre on the band (iPhone Duo, 2026-11-20)

The tabs island and the New posts pills centre on the band between the side safe insets (`newsBandCenter`; the
island's widest still ends 10 pt from the row's button, the Compact / Expanded switch, which took the "…" button's
44 pt cell, so the geometry kept its "more button" terms), not on the full width: beside iPhone Duo's 84 pt side strip
the full width's centre is 42 pt toward the strip (docs/iphone-duo-layout.md, rule 2). With equal insets it is the
same centre. The search field already took the side insets.

**On iPhone Duo the switch is in the side strip**, above the vertical tab bar, as Chats' buttons are: NewsScreenNode
asks `sideColumnRegion` for its place, `ChatListHeaderComponent` lays its right button into its `sideColumnView`
(`sideColumnLength`), and NewsHeaderView hosts that view in a glass container of its own at the region (as
`ChatListNavigationBar.updateSideColumn`): hidden with search open and while a transition draws the bar's glass, hit-tested
before the header's own rules (only its capsules take touches), and handed to the navigation transition
(`sideColumnFrame`). With the button out of the row the island keeps only the row's 16 pt margin from the band's edge
(`newsHeaderRowTrailingObstacleX`).

## The header's search folds as the chat list's (2026-10-28)

The search field sits 6 pt under the top row, where `ChatListNavigationBar` puts its own, and folds the same way as
the list scrolls (`newsHeaderSearchExpansion`, `newsHeaderSearchLift`): the field shrinks and fades through
the node's `expansionProgress` while the node lifts 8 pt, instead of scrolling away as a list row did. The block's
offset (`newsHeaderBlockOffset`, 1:1 up to `blockHeight`) still drives the header's bottom edge, the snap and the
pill. **The header's geometry is measured from the field while it is
whole** (`newsHeaderWholeSearchField`). The node lays its field's frame lower inside itself as it folds (y 8 → 52),
so a layout pass taken with the search folded (a tab switch away from a scrolled list, a theme change, any
container layout) would put the resting search up to 44 pt too high: behind the top row, over an empty
band above the first post, and under the refresh drop when pulled. The header's offset is in step with the list
throughout, so the re-syncs at scrolling's end and `reportOffsetOnceSettled` cannot correct
that; they stay as cheap guards. A post arriving live while Added rests at its top is another matter, and
consistent: Added's live updates keep the visible content in place (`.preserveVisibleContent` never pins the loaded
top), so the post goes in above the first row, under the header, and the search folds with the list.

## For you refreshes on opening, as Added; a cached feed opens still (2026-11-11)

Opening the feed refreshes For you where Added revalidates: `didAppear`, the app coming to the foreground with News on
screen, and selecting the For you tab (`NewsForYouFeedBinding.refreshOnOpen`). **The batch is handled as Added's newer
posts are**: it goes into the rows above what is on screen, which stays put (that one pass takes
`.preserveVisibleContent`, `updated(insertsAbove:)`; For you's default `.automatic` keeps a list resting at its top
there, which would scroll the new posts in), and For you's own pill, on a page overlay of its own
(`forYouOverlayView`, laid out with the page as Added's is), reads "↑ New posts", with no count (unlike Added's "↑ N
new"). It shows while any of the batch's posts are above the first row on screen and not scrolled to
(`NewsForYouNewPosts`): For you has no read state, so "seen"
follows Added's reading, a post whole on screen and every new post below it, and a seen post is never counted again.
Its tap scrolls to the top, as the For you tab's re-tap does; nothing is revealed, marked fresh or slid in (that is the
pull's). As with Added's live posts, a batch landing while the list rests at its top goes in under the header and the
search folds with the list.

Every refresh's request carries `feed.getForYou`'s `refresh` flag; load-more's and search's do not
(`requestForYouBatch`). Unlike Added's revalidation a refresh is not idempotent: every one takes a batch the server never
hands out again (100 posts, `forYouRefreshBatchLimit`, for a pull and Reload Feed too; load-more takes 40), puts it above the rows and
pushes as much off the bottom of the stored top 300 (`forYouSnapshotLimit`). So **an open
refreshes only the first time after launch, or ten minutes after the feed's last refresh** (`NewsForYouOpenRefresh
.interval`; `lastRefreshTime`, wall clock so time asleep counts, set by an open's, a pull's or a reload's refresh and by
the feed's first load). `newsForYouOpenRefresh` (NewsFeedSupport, tested) also waits for the cached feed (`.wait`: the
first open usually comes before it, and the context drops a `refresh()` before its snapshot), leaves a feed without
posts to its own first load (`.firstLoad`: a refresh would race it, and without the server's feed it would turn the
error row into the empty one) and needs the feed's one refresh free (none in flight, no reload, no pull). Posts still
under the pill do not hold a refresh back: the next batch joins them. An open's refresh in flight becomes a pull's or a
reload's (the context runs one refresh at a time); both clear the pill's posts (they show the feed from its top).
The start runs on a later turn (`DispatchQueue.main`): the context lives on the main queue and pushes its state
synchronously, which must not happen mid-layout or inside the binding's own state observer. The context drops a `loadMore()` while it refreshes, and an open's refresh runs while the list is read, so
the node asks the bottom edge again when a refresh ends (`forYouWasRefreshing`): a list resting at its bottom would
otherwise sit there with nothing loading.

**A cached feed opens without an animation.** Neither list shows its skeleton before its stored posts are read (For
you's `didLoadSnapshot`, `NewsForYouListStatus.awaitingSnapshot`; Added's `AddedFeedContext.State.didLoadSnapshot`,
set once its cache entry is read, with or without a window): the list is blank for that read, and the stored posts then appear as
they are. The skeleton's fade and the rows' cascade (`setShowsSkeleton`, which cascades only rows that replace a
skeleton) are left to loads from the network: an empty cache, Reload Feed, Added's jump to the newest. For you's
observer takes no state before its messages are loaded; Added's does, so a window whose messages are still loading
keeps what the list shows (`lastRowsWereLoading`): falling through, a stored window would show the skeleton (its first
load is still under way) and cascade. **`NewsScreen.ready` waits for that first content** of the page News opens on
(`hasDecidedFirstContent`, latched in `NewsScreenNode.updateReady` after a list pass), as Contacts and Calls wait for
theirs: the tab bar holds a tap on the News tab until it is ready, so a cached feed is there in News's first frame
rather than after a blank one. Capped at 0.5 s (`timeout`): the tab bar's own wait has no limit. A News the tab bar
preloaded beside the selected tab (below, "Pinch, row swipes, and what a mode switch animates") is ready before its
tab is tapped.

## Who gets News: `news_feed` and Premium (2026-11-26)

The app config's `news_feed` (a string) says who may use the feed: `enabled` every account, `premium` accounts with
Telegram Premium, `disabled` none (`newsFeedAccess`, NewsFeedSupport, tested). The server applies the same rule to every
`feed.*` method: `PREMIUM_ACCOUNT_REQUIRED` for an account without Premium under `premium`, `ACCESS_DENIED` under
`disabled`. Only those three strings count: a missing key, another type or an unknown string is no `news_feed`, and
News is off. The old key, `news_feed_enabled` (a bool or a number), is not read, and neither is `dev`: a dev account
gets News as any other.

- **One gate** (`isNewsFeedEnabled`): the tab, Add to News, the channel bar's News states, the title's mute badge,
  Settings' Contacts row, and both feeds, which are always the server's (For you from `feed.getForYou`, Added from
  `feed.getFeed`). An account without Premium under `premium` gets no tab and no upsell. There is no News without the
  server's feed: the Added page built on the device from the subscribed channels (`AddedFeedSource.localChannels`,
  `LocalChannelsFeedContextImpl`, for dev accounts the server's feed was not offered to) was removed on 2026-11-26.
- **Premium is read live.** The gate takes `isPremium`. The tab bar follows the account peer's Premium status with the
  app config (`ApplicationContext.showNewsTabDisposable`), so the tab comes and goes with a subscription. Settings' rows
  read it from their own data's account peer (`data.peer`), which rebuilds them: `context.isPremium` is set by a
  subscription that also reads the user limits, so it lands after the tab bar's, and Contacts' row would stay out while
  the tab bar had already swapped Contacts for News. **The tab bar is built with the account as stored**: it is decided
  as `AuthorizedApplicationContext` starts, from `context.isPremium`, so `AccountContextImpl` starts with the stored
  account peer's `isPremium` and the user limits for it (`AccountInitialData.premium`, read with the app config as the
  account opens), not as a non-Premium account until its subscription delivers.
- **Losing access mid-session.** The tab goes as soon as the app config or the Premium status says so. A request refused
  before that (a config not yet refreshed) shows the feed's error row with Retry; neither feed context retries a failed
  request by itself, and the list asks for more only when it arrives at its bottom edge or its posts grew.

## Spoilers: a tap reveals them (2026-11-25)

Text spoilers show the chat's dust and photos and videos marked as spoilers (`MediaSpoilerMessageAttribute`) are drawn
concealed, in both modes; a tap on one reveals it in place and opens nothing.

- **Compact text**: the row's text draws its spoilers under dust in the text's colour (`MultilineTextWithEntitiesComponent`
  `handleSpoilers`, set only for a text with a spoiler: it costs a second text layout) and takes no touches itself: the row's tap reveals at the tap (`concealedSpoilerReveal`, the dust's
  `revealAtLocation`), so the row's rules hold (an open swiped row only closes, a morphing row takes nothing), and a press
  on a spoiler does not highlight the row (`pressStartedOnSpoiler`: by the release the reveal has run). The component's
  layout (`updateLayoutFullInfo`, since 2025-10-21) makes no dust, so a concealed spoiler was a blank gap that nothing
  revealed: the row asks for it (`spoilerDust`, `layoutsSpoilerEffect`). **Only News does**: the component's other
  `handleSpoilers` clients (the reply panel, gift screens, profile v2's info card, live story chat, call messages) still
  draw blank gaps, as since that date; their dust colours and taps were never checked (live story chat's default dust is
  black over white text, the reply panel's glass copy would get dust of its own), so turning it on there is their own
  change. The component also links the dust to the revealed text on every update: a dust made by a later layout was
  unlinked, and its reveal blanked the text.
- **The expanded bubble's text** reveals as in the chat, by the text's own recognizer, which asks the bubble to be laid
  out again (`requestMessageUpdate`). The feed's item now does (`ChatMessageFeedItemActions.requestUpdate` →
  `NewsBubbleSlot.relayoutInPlace`, on the next main-queue turn, once): in place on the chat's animated update, which
  plays the reveal from the tap, **when the bubble's size holds**. A request that resizes the bubble (a quote toggled, a
  widget or a transcription grown) lays the row out again instead (`requestRowLayout`, the row's state update, which
  CoreList measures; `newsBubbleRelayout`): the row's height is the list's. Animated, so a pass in flight (a mode morph
  creating the bubbles, a widget's height arriving after it; Show more's spring) is taken up from where it is, not cut
  short. A reveal behind such a resize shows at once rather than from the tap: the row's layout updates the bubble
  without animation. Before, all of them waited for the
  row's next layout, and skipping one left a later reveal on the same bubble pending too (its measure included the
  pending size). The row's tap stays out of a concealed spoiler (`ChatMessageItemView.ownsGesture` asks the
  content nodes' `hasConcealedSpoiler(at:)`; the text's `InteractiveTextNode.concealedSpoilerContains`).
- **Photos and videos**: concealed, the picture is drawn blurred under the chat's dust above the clear one
  (`NewsMediaSpoilerOverlayNode`, the chat's `ExtendedMediaOverlayNode` structure: the dust masks its supernode, so its
  reveal cuts a growing hole showing the clear picture, then the overlay goes). The compact thumbnail's overlay sits
  inside the thumbnail (it rides its frame, alpha and hiding) and the row's tap reveals it; a gallery item's sits beside
  its photo node (the media viewer's snapshot and hiding stay the photo's) and the item's first tap reveals it, the next
  opens the viewer. A concealed picture's mode morph fades instead of travelling (`newsThumbnailSharesPicture`). The
  viewer, opened on a neighbouring album photo, shows a concealed one clear (the gallery has no spoiler handling, in the
  chat too); in the feed that counts as no reveal.
- **Checking without a spoiler post**: `TG_NEWS_DEBUG_SPOILERS=1` (a launch variable, debug builds,
  `SIMCTL_CHILD_TG_NEWS_DEBUG_SPOILERS=1` for `simctl launch`) shows every post with spoilers: its second to fourth words
  and its photos and videos, on screen only (`newsDebugSpoilered`).
- **What is kept.** Revealed photos and videos are kept per message for the screen's lifetime (`NewsSpoilerReveals`, one
  object in `NewsFeedItemEnvironment` for For you, Added and the search), so they stay revealed through layouts, rows
  recreated and mode switches, where the thumbnail and the gallery photo are one picture; an album's photos are
  revealed one by one, as in the chat. Revealed text lasts as long as its row's text does, as in the chat: the compact
  text's dust or the bubble's content node.

## Pinch, row swipes, and what a mode switch animates (2026-10-26; swipes 2026-11-24)

- **A pinch on the feed switches the modes** (`NewsFeedPinch` in NewsFeedSupport): the lists' container
  follows the fingers to 0.8 in (1.25 out), switches there, and rubber-bands past it; on release it springs back
  to 1. Out expands and in compacts, as Photos zooms its grid; a pinch toward the mode on screen only gives. Every
  animated switch of the feed (the header's switch, the menu, the pinch) taps `.medium` haptics in
  `applyDisplayMode`. The pinch first folds the search block under the top row (a
  scroll by the block's height), or the scaled feed would pass through it. That fold is the pinch's, not the user's: a
  list that rested at its top with the search open goes back to its top on the 0.5 s spring once the pinch is over and
  the list rests (no finger on it and no momentum: the list's pan rides the pinch and can outlive it), as long as it
  still rests within the fold, and the search comes back (`openSearchFoldedByPinch`, at the release or at
  `onScrollingEnded`). The scale is a `sublayerTransform` and so is about the container's centre — a translation to
  "scale about the fingers" drifts, because the transform is applied about the layer's anchor point. The pinch
  recognizes alongside the list's scroll pan but never with the tab bar's swipe between tabs, which takes one touch
  anyway, and does not begin while a tab's shutter swaps the pages (the switch's rule above). **A pinch beats a
  long press**: the rows' context source views are not exclusive-touch and take several touches (a
  `ContextControllerSourceView` is exclusive by default, which blocked a second finger landing on another row, so the
  pinch never got it and the menu opened), a row cancels its context gesture when it sees a second finger, and the
  pinch's `.began` cancels every loaded row's (`NewsFeedListView.cancelContextGestures`). **A switch of the feed's
  mode keeps each list in place in its own morph pass**, by the anchor where the list rests picks
  (`NewsScreenNode.restsAtTop`), with no scroll of News's own. **A feed resting at its top stays there**, either way:
  when its first post rests under the open search, or under the tabs with the search folded, the first row keeps its
  place and the rows below it grow or shrink downward (`.preserveVisibleContent`, whose witness is that row). The
  centred rule there would grow the rows above the centre upward and fold the search. Anywhere else **the row
  through the visible area's centre keeps its centre** (`CoreListAnchorMode.preserveCentredContent`): the row
  crossing the centre line keeps its midpoint's distance from it, and CoreList keeps the ends, so a shorter layout
  near the top rests the first row on the top inset and no gap opens below the last row. Position and height ride
  one spring, and a fling carries on. Do not re-centre with a scroll after the morph: it halts momentum, replaces
  the pinch fold's viewport track and runs on a later clock. The widening pass (`prepareHeightChange`) and the morph
  pass run in one turn; CoreList measures each row against its committed base, so the morph starts every row where
  it is drawn (`SameTransactionResumeTests`). A switch flipped back mid-flight resolves its anchor against the first
  one's settled layout, so it returns to the same picture, except where an end clipped the first: a list it brought
  to its top stays there.
- **For you's rows swipe both ways; Added's rows and search results do not swipe** (2026-11-24; until then the left
  side was a per-row Expand / Collapse, in Added too). From the row's left edge the swipe reveals Interesting
  (`newsPostLeftSwipeActions`: `feed.likePost`, the accent button), from its right edge Not Interested
  (`newsPostRightSwipeActions`: the tab's "Post hidden" flow, which dislikes the post; destructive colours, but not
  `isDestructive`, which would fill the row on a full swipe as a delete does). One option a side, so each side's full
  swipe performs it: the control performs the left side's first option and the right side's last. Either closes on the
  control's own spring and reports (`NewsPostRevealView.revealOptionSelected`); VoiceOver has both as custom actions.
  **A switch of the feed's mode closes an open row at its commit** (`closeSwipedRowsForMorph`,
  `NewsPostRevealView.closeForMorph`, in one `CATransaction` with the passes: the control renders in explicit
  transactions of its own, and one alone could show the closed row ahead of the morph). The surface and the action
  button leave with the commit, the control takes the new size and options in that same pass, and the content springs
  back from the swipe's offset on the morph's own spring (`NewsMorphMotion`; an additive position animation keyed
  `newsSwipeContentReturn`), landing with the row. Left to itself, the control would close on its slower body spring
  from 75 % of the width, its grey surface and pill over the morphing row past the commit, and the expanded layout
  would ride that slide back partly off the screen.
  **Nothing opens a row on a layout it has not taken.** `ItemListRevealOptionsItemView` resets a swipe in one frame
  when its size or its buttons change, so when such a layout reaches a row open for any other reason (an edited
  post, an expanded row measured again), `NewsPostRevealView.update` holds it back while the control is active
  (`NewsPostRevealLayout.resetsSwipe`: another size or other buttons, the control's own reset conditions, with no
  tolerance; new titles and colours go through at once), slides an open or dragged row closed for it, and hands it
  over on the next main-queue turn once the content is back at 0 and the surface has faded. Until then the row's own
  recognizers do not begin and its old buttons do nothing: a swipe would open the old buttons, laid out for the old
  height (after a shorter layout, over the next post), and an open control never reports closed, so the row would stay
  open on them. Waiting for the control to report closed instead would hold the layout until its last spring rests,
  about 1.24 s after a full swipe, where the row looks closed at about 0.7 s. The control sets
  `disablesInteractiveTransitionGestureRecognizer` on every render (true with left options), which would leave the
  tab bar's swipe only the screen's edges over every row; `NewsPostRevealView` clears it in
  `revealRecognizerAvailabilityUpdated`, which the control calls right after (cleared anywhere else, it comes back
  with the next render, and the tab bar's swipe loses the middle of a row after any swipe). Its `…Now` closure blocks
  the tab bar's swipe over an active row, as the control's does, but not over one only sliding closed for a pending
  layout. **No swipe pages between For you and Added** (since 2026-11-27, the user's call: the tabs switch them; the
  pager, its settle and the header's blend of both feeds are gone): the feeds' horizontal swipes are the tab bar's, both
  ways on either page, so News swipes to Chats and back (`NewsScreenNode.tabBarSwipeAllowedDirections`,
  `[.leftCenter, .rightCenter]`). The row keeps the chat list's rule itself (`newsRowRevealAllowed`, in
  `gestureRecognizerShouldBegin`): a swipe from a For you row's edge zones (`newsRowRevealZoneWidth`, the chat list's
  folder pager edge width) is the row's, from the middle the tab bar's; Added's rows do not swipe. The tab bar's swipe
  begins neither over the header, the search, a pinch nor content with horizontal drags of its own, and a For you
  row's edge zones are measured in the row (in landscape the tab bar's own edge zones, measured from the screen's
  edges, are not the row's). The tab bar loads News beside the selected tab ahead of a swipe, as it does any tab
  (`TabBarControllerImpl.preloadNeighbour`), so its rows are built before the swipe and not during it. Loading News
  sends nothing to the server: both feeds are created with their requests held (`requestsHeld`, TelegramCore's
  `FeedRequestHold`), and the first `NewsScreenNode.didAppear()` releases them, starts the interests refresh
  (`refreshInterestCategories`) and resumes event reporting (`releaseRequestsIfNeeded`). The tab's menu (Mark All as
  Read, Reload Feed) releases them too, without counting as an open. News shows as itself (reads, the open refresh, feed
  events) only once a swipe commits to it, not while one peeks at it (`NewsScreen.appearNodeIfShown`). The floating
  avatar sitting on a swiped row slides with it (`NewsFloatingAvatarView.swipeOffset`, set from the control's offset
  by the row it is over).
- **The header's edges end where the stuck floating avatars begin**, the folded header's bottom
  (`NewsHeaderGeometry.edgeEffectHeight`, the soft edge and the static gradient alike), as News search's edge ends
  where its results begin: an avatar stuck there is never under the blur or the gradient. The mockup ran them 28 and
  42 pt further, over the avatars; the holes once cut for them were removed with the move to keyframe flights
  (2026-11-20; which avatars are stuck is CoreList's state, which no recording of the header can read). The resting
  search field is drawn above the edges (under the pages' overlays and the tab-switch shutter), as the chat list's is.
- **Every row the switch carries across the screen morphs.** CoreList animates only the union of the old and the
  new loaded window (a screen + `preloadMargin` each), and a pass that only reconfigures rows carries nothing out of
  it: rows a taller layout pushed beyond it left with their old content, rows a shorter one pulled in were made fresh
  at their final size (no morph, a fade). Before an animated pass that changes heights
  `NewsFeedListView.prepareHeightChange(travel:preloadsRows:duration:)` (or `screens:`) raises `preloadMargin` by
  how far rows may travel, until the pass has run. A growing layout only raises it: the switch to Expanded 3 screens,
  or 4 for a list kept at its top (all its rows travel downward), Show more the post's hidden lines. A shrinking one
  also runs an immediate pass **with the items handed over again** (CoreList skips a pass with nothing changed before
  it builds a window), so the rows it will pull in are laid out first, in their old layout: the switch to Compact 4
  screens. A margin already that wide (a switch flipped back mid-flight)
  changes nothing, so no extra pass re-bases rows in flight. The cost is laying out several expanded bubbles below the
  screen synchronously before an Expanded → Compact morph.
- **Compact text is secondary-coloured**: the preview reads grey; the post reads in full, black, once expanded. It is
  set in 20 pt lines (15 pt on 20, `lineSpacing` 0.18, the design of 2026-11-27) with its first line 1 pt lower than
  the header line's foot, so three lines make a 98 pt row, as tall as one with a thumbnail (`NewsPostRowMetrics`
  `textTopOffset`, `textBottomInset`).

## The interests block (2026-11-27)

"What are you interested in?" is centred in the channel name's font (15 pt semibold) over the category chips in rows
centred on the block (`NewsInterestsBlockComponent`, two passes: every chip measured, then wrapped): 30 pt chips, the
emoji and a 13 pt semibold title in the accent colour on its 8 % tint (filled when selected, unchanged), 6 pt apart
both ways, the title 10 pt from the top, the chips 11 pt under its line and 12 pt above the foot. In Expanded the post
above it ends with a separator from the row's 16 pt inset, as a compact row's (`separatorFromEdge`), not under the
content column: that is the design's line between a post and a block that is not one.

## Sponsored posts (2026-11-27; the server's since layer 236, 2026-11-30)

For you and Added show sponsored posts as post rows (`NewsFeedAd`, `newsAdItem`): a message with an `AdMessageAttribute`
whose author is the sponsor. Each feed asks `feed.getSponsoredMessages` (For you with `for_you`, Added without) through
its `FeedSponsoredMessagesContext` (TelegramCore, `TelegramEngine/Feed/`), and its binding places the answer's ads through
a `NewsFeedAdsModel` (design: `docs/superpowers/specs/2026-11-30-news-feed-ads-layer-236-design.md`).

- **The context** is held with the feeds: nothing is published or asked for until News is first shown, so News built
  beside the selected tab sends nothing and places no stale ads. The release publishes the feed's last answer if it is
  under 5 minutes old (the item cache, `FeedCacheKind.sponsoredMessages`), then asks the server; one request at a time
  (a refresh while one is in flight does nothing); a failed request publishes no ads. The answer is parsed by the channel
  ads' parser (`sponsoredMessageEntries`), and each ad becomes a post of its sponsor (`toFeedMessage(index:)`: the ad's
  `photo` as the sponsor's picture, its `media` as the post's, one id per ad of an answer).
- **When a feed asks**: For you at its open refresh, a pull and Reload Feed; Added at a pull, Reload Feed and a jump to
  the newest. Live posts and revalidation do not.
- **Placement** (`newsAdPlacements`, NewsFeedSupport, tested): the first ad after `first_after_posts` posts (0 is read as
  1; missing, `posts_between`), then one every `posts_between` posts (missing: one ad only), counted from the list's
  first post row, in the answer's order; a slot past the last post is not filled. **An ad keeps its post once it has
  been seen** (half on screen while its feed is shown and read, the rule that reports it seen: `markAdShown`), through
  posts arriving above and newer answers, and moves to the post above if its own leaves; ads not yet seen follow the
  slots and a newer answer replaces them; a new ad keeps `posts_between` posts from a seen one. Reload Feed and Added's
  jump forget which ads were seen. Ads are in no post count: read positions, the first unread row and the New posts
  pills are counted over posts only.
- **An ad arriving in a slot on screen** goes in without moving the rows above it (For you's `insertsAbove` pass, Added's
  live-post pass).
- **The debug fixture** (`TG_NEWS_DEBUG_ADS=1`, debug builds; `SIMCTL_CHILD_TG_NEWS_DEBUG_ADS=1` for `simctl launch`)
  stands in only for a feed the server gives no ads: the design's ad after the second post, built from the first post with
  a photo, reporting nothing.
- **The row** is `NewsFeedPostComponent` (`isAd`), so it morphs between the modes as a post does: "Ad ⋮"
  (`NewsAdBadgeView`, 32 × 14 pt, "Ad" in 11 pt and three dots in the accent colour on its tint, 4 pt after the name)
  where a post shows its badge and time (Compact) or its views, time and chevron (Expanded); the name in the text
  colour; no swipe; no read metrics (`readMetricsSubject` is nil). The expanded bubble gets the message without its
  `AdMessageAttribute` (`newsBubbleMessage`): with it the chat draws its own ad (title, button) instead of the post.
  Its floating avatar is keyed by the ad, so it never joins a channel's run. Its identity is `NewsAdIdentity` (the
  opaque id), never a post's, so New posts, the read mark and the feedback flow do not see it.
- **A tap** opens the ad's link and reports the click (`markAdAction`), and so does a tap on its expanded picture (a
  media click, as the chat's; not the media viewer); a link inside its text opens as a link, with no click reported;
  **seen** is reported once per screen when the row is half on screen while its feed is shown and read
  (`reportAdViews`, `markAdAsSeen`). Nothing about an ad goes out as a feed event: its expanded bubble's Show more,
  links, media and Instant View report none (`reportsEvents` in `expandedContent`), as its message id is no post's.
- **Its menu** (a long press, over the ad's card in either mode; or a tap on "Ad ⋮", by the badge): Sponsor Info (its
  sponsor and additional info, a tap copies one), then Copy, About This Ad (`AdsInfoScreen`, `.feed`: the design of 2026-11-30, "Telegram Ads" with Private, Powerful and Easy to
  Launch and a Launch Your Ad button; its positions are the mockup's divided by the sheet's 390/402 card scale, and the
  rocket is a `paperplane` until the designer's icon comes) and Report
  Ad (`reportAdMessage`, its options in `AdsReportScreen`): the chat's ad menu without Remove Ads. Reported, or its ads
  hidden, it leaves the feed for the screen's lifetime and the feed's cache (`removeAd`, the context's `remove`).

## An animation's begin time is its layer's (2026-11-29)

A `beginTime` is in the time of the layer the animation is added to, which is media time only while no superlayer has
a `speed`, `timeOffset` or `beginTime` of its own. A delayed animation begins at
`layer.convertTime(CACurrentMediaTime(), from: nil) + delay` (`CAAnimation.newsBegin(after:on:)`, which
`NewsSpring.makeAnimation(…delay:on:)` uses), as with Display's `CALayer.animate(…delay:)`.

- **Absolute moments convert the moment itself.** The fresh glow's envelope, drift and breathing each use
  `convertTime(revealTime, from: nil)` on their own layer.
- **Copies convert from the source layer.** The glow's slide, copied from its row, uses `convertTime(_:from: rowLayer)`
  for a begin time that is already committed.
- **Never write raw time.** No `CACurrentMediaTime()` or stored media time goes into a `beginTime`. Without a delay,
  leave it at 0 and the commit resolves it on the layer's clock.
- **Convert only once the layer is in its window.** The conversion walks the superlayers, and a row's first update
  runs before CoreList adds the row to the list (it measures it first).
  - The lens, an Undo's return and the feedback panel's appear wait for the view's `didMoveToWindow`
    (`NewsInWindowAnimations`, in the same pass). A view that joins later than the appear's own window (0.3 s) is
    treated like a row made then: it stays still.
  - The cascade (loaded rows) and the glow (in the list's mirror) are already in the window when they start.
- **Clocks that only compare times stay on media time**: the island's springs, the refresh, the settled report, and
  the fresh block's alpha, which begins at the commit.
- **Delays are not scaled for Slow Animations.** `NewsSpring` runs at real speed, unlike Display's springs.
- **The header's recordings name the flight's clock.** A flight's timeline and its ticks are in the list's scroll host
  layer's time (`NewsFeedListView.flightClock`). `MotionBake.bake(_:clock:)` and `brake(to:clock:)` take that layer,
  and each recorded layer gets the begin time in its own time (`convertTime(_:from: clock)`). The default staging
  judges a launch on that clock too.

## Read metrics, recommendations and feed events

TelegramCore's layer-234 telemetry (`MessageReadMetricsTracker`, `FeedEventReporter`, `TelegramEngine.Feed.reportEvent`)
is what News drives; its names (`EngineFeedSurface`, `EngineFeedAction`) are the server's.

- **Reads.** Each list (For you, Added, search) has its own `NewsReadMetrics` (`NewsFeedListView.readMetrics`): a
  `MessageReadMetricsTracker` on surface `feed` (For you), `added` (Added, never `feed`: reads.md O3) or `search`, fed
  from the list's post rows on every visible-window change and at the end of every list pass (the first rows arrive in
  a pass that moves no window, so without it the posts on screen when News first appears start no read until a scroll), and sent per channel through
  `messages.reportReadMetrics` a second after the first finished read. Reads count while News is on screen, not covered
  by another screen, with the app in the foreground, and only in the list shown
  (`NewsScreenNode.updateReadMetricsState`): another page's posts, or a closed search's, have left the viewport.
  **Leaving ends a read, it does not pause it**: the app going to the background, News disappearing or being covered
  (the media viewer, the in-app browser, the share sheet: the tab bar forwards its focus, `TabBarControllerImpl.inFocusUpdated` →
  `NewsScreenNode.setCovered`; a sheet presented over the window takes the focus only with `acceptsFocusWhenInOverlay`,
  which News sets on its share sheet and the chat on its own) ends every read under way and sends it then; the return starts new ones for the posts in
  view (`MessageReadMetricsTracker.setIsActive`). A read open at a kill is lost (not persisted, by the owner's
  decision). **A post is in view while half of it shows**, or half of the viewport for a post taller than it; the
  viewport is the list's area no bar covers: under the header's edge as it is now (`NewsFeedListView.viewport`, `newsFeedViewport`), above the
  floating tab bar (`newsReadMetricsEntries`). The chat applies the same rule, on the posts' list-space frames
  (`itemNodeFrame`). The user's input for a read's active time is any touch on the list (`NewsTouchInputRecognizer`,
  a tap included: it resumes a parked read), a scroll, and News becoming active (opening counts, reads.md §4). A list
  that goes away ends its reads at once by releasing its
  `NewsReadMetrics` (`MessageReadMetricsTracker.endAllPhases`): the search as it closes
  (`NewsSearchContentNode.endReadMetrics`), Added's list replaced by a jump in `detach()`. Never at the list's own
  deinit, which an accessibility client can delay by minutes (the chat's case, under "The visit").
- **A read's role is the row's layout** (reads.md P1/P3): `card` (Compact), `cut` (expanded, text cut at Show
  more) or `whole` (`NewsFeedPostComponent.View.readMetricsSubject`); height and seen are the shown part's, the row's
  frame (`newsReadMetricsEntries`). A layout change (Show more, a display-mode switch) ends the read and starts
  the next, since a phase is keyed by its attribution (`MessageReadMetricsTracker`). The server must take the three
  roles before this ships. **A post's card is its read while the menu is open** (the user's call, 2026-11-30): the
  row's list reads the card instead of its rows (`NewsReadMetrics.setPreview`, `newsPreviewReadMetricsEntry`), as
  `whole`, the card's scroll offset and height its visible range and viewport, and the card's touches and scrolling
  its input (`NewsPostCardRead`); the row's `card` or `cut` read ends as the card's begins. The menu's `dismissed`
  hands the list back its rows. A sponsored post's card reads nothing, as its row.
- **Recommendations.** A `feed.getForYou` answer's `recommendation_id` and each message's rank come from TelegramCore
  (`EngineFeedEntry.recommendations`, cached with the feed). Reads carry the recommendation with the layout as role;
  Added's posts, which came with none, read with no slate and rank 0. Actions carry role `preview`
  (`newsFeedAttribution`); Added's carry none, on surface `added`. The server's writer and engine must take `added`
  before this ships. Reads are sent at most once: a refused `messages.reportReadMetrics` is not retried (reads.md O7).
- **The visit.** Opening a recommended post's channel (the row's tap; not the chat preview's, below) hands an
  `EngineFeedRecommendationVisit` to the chat (`NavigateToChatControllerParams.feedRecommendationVisit` →
  `ChatHistoryListNodeImpl.feedRecommendationVisit`): its tracker is on surface `channel` (every channel read has it),
  and while the visit lasts its entries carry the recommendation as `opened` for the post and `neighbour` for the
  channel's other posts (`EngineFeedRecommendationVisit.attribution`). Any other way into that chat sets nil, which
  ends it, and so does a return from more than 5 minutes in the background. A reply header's open is no visit. The
  `opened` post is usually still on screen when the user goes back, so its read is the one the chat's close ends:
  `ChatControllerImpl`'s deinit has the history take the reads under way from the tracker and send them
  (`ChatHistoryListNodeImpl.endMessageReadMetrics`, `endAllPhases`; the tracker's own deinit would put them into a
  subscription already gone). The history node's deinit only backs it up: an accessibility client (VoiceOver, a UI
  test driver such as `axe`) keeps a closed chat's view tree, its history node included, in UIKit's element cache
  until the next navigation, so the node can outlive the chat by minutes. While the visit lasts, `open_link`,
  `open_iv` and `open_media` from the chat go out on surface `channel` with the post's attribution, timed as News's
  are: each ends when the chat is shown again after something covered it, at the next action, or when the chat closes
  (`ChatHistoryListNodeImpl.beginFeedVisitAction`, called from `ChatControllerImpl`'s openMessage, openUrl and
  openInstantPage). There is no `open_channel` on iOS: the News row has one tap, which opens the post (`open_post`).
- **`list_view`** (reads.md N29, surface `chat_list`): a channel row with an unread post, whole on screen while the
  main chat list stands still at least 2 s, once per (channel, post) per app session; `duration_ms` is the standstill,
  `event_time` its start (`ChatListViewTracker`, fed by `ChatListNode.updateListViews`; only the current tab of the
  root list on screen in the foreground reports, `ChatListControllerImpl.updateListViewsNode`). The server does not
  take it yet.
- **Actions** (`NewsFeedEvents` → `TelegramEngine.Feed.reportEvent`, whose reporter batches, persists and retries them):
  `open_post` (the row's tap, a tap on a compact row's chat preview), `hide_channel` (the panel's "Don't show posts from…"), `forward` with kind
  `copy_link` (the share screen's Copy Link, `ShareControllerParams.onMediaTimestampLinkCopied`) or `external` (its
  system share sheet, `externalShareStarted`); a forward to a chat is the server's to see. `open_link` (kind `external`
  when the link resolves to a web page, `in_app` otherwise), `open_iv` (Instant View, a telegra.ph link in the text
  too: N16) and `open_media` (kind from
  `EngineFeedMediaKind`) are timed (`EngineFeedTimedAction`, the chat's too): held in the outbox from the tap; a screen
  over News (the media viewer, a link preview's photo too; a link's chat or sheet, which takes the focus, a toast not;
  Instant View pushed over News; the app in the background) starts its measure, and News back from under it sends it
  with the time since the tap. A drag of a list, the next action or leaving the tab (`NewsScreenNode.leftTab`) ends it
  too. Never covered, or first covered more than 2 s after the tap (audio, files, a link that only shows a toast), it
  goes without a duration: never with the reading time after it. Killed while it waits, it is sent untimed at the next
  start. Not Interested stays
  `feed.dislikePost`, which the server logs as `hide_post`; votes, reactions and joins the server sees itself.
  **`expand`** (no kind, no duration) is Show more, with the post's
  attribution. The server does not take it yet. The outbox (`FeedEventReporter`) keeps its order: a refusal (a 4xx, a bad peer
  among them) halves the batch at once, and an event refused alone 3 times is dropped (the count is saved with it);
  no answer (`false`, a 5xx, a timeout, no network) sends the same batch again after a backoff; nothing older than 1 h
  by its end is sent. A flood wait waits its X
  seconds, at least the base delay; a new action or a hold ending at 1 h does not cut it short.
