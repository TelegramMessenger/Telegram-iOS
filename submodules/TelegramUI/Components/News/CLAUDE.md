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

**News opens on the feed shown last** (the user, 2026-12-03; the account's since layer 237, below "News's saved
settings"): a tab tapped is saved, and a new screen reads it once and shows that page at once (`restoreStoredTab`),
before it is ready: `NewsScreen.ready` also waits for the read, so the other feed never shows first. A tab tapped before
the read stands. Only the feed shown asks the server (below, "Pinch, row swipes…": the feeds' held requests).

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
- **The name line's badges.** A channel's third-party verification icon (`verificationIconFileId`, #370) goes left of
  its name, after the avatar, in both modes, as the chat header and the chat list draw it: the verified check's 16 pt,
  3 pt before the name (`newsNameLineStart`), tinted with the accent in Compact (as the chat list) and with the name's
  colour in Expanded (as a bubble's author line). The verified check, a translation's badge and the time follow the
  name; the name truncates before any of them. A sponsored post shows neither the icon nor the check.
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
  several share the 270 pt height; a video shows its thumbnail with "▶ 0:12", as the compact row does, plays in place
  (below) and opens the viewer) and gives the bubble a copy of the message with the rest of its media, which the chat's nodes draw
  and play as in a chat (the feed item gets the user's autoplay settings, and each item node is told it is
  `.visible`). Left in the bubble, a video would sit above the text, as in a chat, while the photos sit under the
  text in the gallery. The reactions and comments-thread attributes are stripped as well, and the row draws
  neither: the feed shows no reactions line and no comments pill, by design. The gallery is a full-width scroll
  view whose content starts at the column, so scrolled content passes under the avatar's column. It is the only
  `UIScrollView` in the feed's rows, so it hides UIKit's automatic edge effects (iOS 26): sliding under the header's and
  the tab bar's glass as the list scrolls, it would get a soft blur at its edges that rides with the row. A gallery photo
  is a `TransformImageNode`, so the media viewer zooms out of it and back into it (`NewsGalleryTransition` →
  `OpenChatMessageParams.transitionNode`), as from a chat's photo.
- **The gallery's videos and GIFs play in place, every one** (the user, 2026-12-03; `NewsGalleryVideoPlayer`, over the
  item's poster), muted, as a chat's media bubble plays its own, **but past the chat's rule**: the chat plays only what
  auto-download fetches in full (the channel preset's video size limit, 10 MB on Wi-Fi by default), the feed plays any
  video the autoplay switches allow (`energyUsageSettings`; `newsInlineVideoPlayback`, NewsFeedSupport, tested). A file
  on disk or auto-downloaded in full (the auto-download settings for channels on the network now,
  `NewsMediaAutoplaySettings`, which the screen keeps current) loops whole and is fetched while on screen, as in the
  chat. **Anything else streams and loops its first two minutes** (`newsInlineVideoStreamedLoopDuration`; the player
  seeks back to 0, to within its half-second tick: `endTimestamp` is not implemented by the content node;
  `TG_NEWS_DEBUG_LOOP_SECONDS=8`, a debug launch variable, shortens it to show the loop in a recording), fetching only
  the ranges it plays (`fetchAutomatically` off gates only the complete download); an adaptive video always streams
  (`HLSVideoContent`; the smallest quality's file with `ios_inline_hls_v2` off). A file that cannot stream (no
  `supportsStreaming`, or under 384 KB, `isMediaStreamable`) and is not auto-downloaded stays still: it would have to
  download whole first. Never: secret media, a concealed spoiler until revealed, a sponsored post (its picture is its
  link). A GIF loops and a video loops without sound; "▶ 0:12" counts down the time left while it plays, as the chat's
  badge. **It plays only while on screen**: the list tells every loaded row what of it is in the viewport inside the
  window on each frame it moves and after each pass (`NewsFeedListView.updateMediaVisibility`), so the 600 pt preload
  margin, a page off to the side, a screen out of the window and the feeds under the search's results (`isCovered`)
  play nothing, and the strip's own scrolling counts too. **A tap hands the player to the viewer**: one content id
  (`.message(stableId, fileId)`) and `.automaticPlayback` (`NewsGalleryTransition.playsInPlace`), as from a chat's
  playing video. A mode morph carries the poster; the video shows again where it lands. Not as in the chat: no
  4-second preload under `.prefetch` and no preload of an adaptive video's first seconds (both need the Postbox
  handle), and nothing is saved to Photos. The post's card does not play. The compact thumbnail (82 pt) stays still, as
  a chat list's previews do. The bubble's own media (round videos, a link preview's video) follow the feed item's fixed
  `.contact` / `.cellular` auto-download inputs (`makeStandaloneChatMessageItem`) and the chat's rule.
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
  pass: the chat's text draws a frame after its layout. **The band fades as one picture** (`allowsGroupOpacity` on
  its clip): the app ships with `UIViewGroupOpacity` off, and without it the backing and the snapshot on it take the
  alpha one by one, so the lines both drawings share lost a fifth of their ink halfway and came back, a blink
  (measured 2026-12-07). A bubble with anything under the text (media, an inline keyboard, a fact check) or above
  it, or a link preview, **crossfades in place** (`expandsInPlace`): there the cut need not be drawn as the start of
  the whole text (with its preview the bubble lays the whole text out narrower than the cut's text-only bubble,
  rewrapping a paragraph or a URL and moving every line under it: `ChatMessageBubbleItemNode` lays every content node out
  at the smallest width limit any of them reports, `maximumNodeWidth = min(…, maxNodeWidth)`, and a preview drawn large limits it to its
  media's 300 pt plus its insets, so the text wraps at 315 pt instead of 332 on a 402 pt row; inline thumbnails, videos
  and documents set no limit, and rows under 386 pt are never capped), so the old
  picture (the bubble, Show more, the preview bubble) fades out as one on the row's colour over the new content at
  full strength, drawn synchronously, each pixel going straight from old to new, while the bubble's clip grows from
  the old picture's bottom with the gallery and the rows below. On a tinted row, a width change and the reverse (no
  UI), what was there still fades out as a snapshot over the new content fading in (`fadeOutSnapshot`), which dims
  what both share halfway. Crossfading every Show
  more would dim the lines both drawings share and fade the new ones in at once, past the row's growing bottom.
  **A long expansion animates only what ends on screen** (`heldGrowth`, `newsShowMoreHeldGrowth`): before the pass
  the list hands the post its bottom (`NewsFeedListView.prepareTextExpansion`; the list's bounds, under the glass tab
  bar, not its inset edge), and the pass's layout leaves out the growth that would carry the revealed text's bottom
  past it. The gallery, the row's end and the rows below travel at most to the screen's bottom on the spring, and the
  rest is laid out at once when it ends (`releaseHeldGrowth`: a row self-update, `.immediate`, which CoreList anchors
  at the top edge), everything that jumps already below the screen. A drag beginning meanwhile releases it first
  (`willBeginDragging`), since the scroll would bring the held layout up, and the list runs the released rows' pass
  there and then (`releaseHeldTextExpansions`, `applyChanges(transition: .immediate)`): the row's own request is a pass
  on the next turn, and until then the drag's first move showed the cut text with the next row right under it (a
  link-preview post in search, three frames at 120 Hz). The clip stops at the held edge, where the held gallery begins,
  until that layout (unclipped, the text ran on under the gallery for a frame). Before,
  the rows below crossed a post's whole growth on the spring, most of it in its first frames; a 1500 pt reading list
  now moves its gallery 545 pt, to the screen's bottom (2026-12-07). A hold is armed only by the animated update that
  toggles the text, kept by the pass's second measure, and dropped by a collapse, a width change or a switch to
  Compact, none of which asks for a layout of its own. The rows below stay loaded through the pass: the list's margin
  grows by their travel (`prepareHeightChange`). Without that, a pass that only reconfigures rows carries nothing out
  of CoreList's window, and they would vanish in the first frame. Only the list on screen animates, the others take the change at once;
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
  does not begin where the bubble owns the long press. **A long press on a link opens the chat's link menu** (2026-12-07):
  the same code as a chat's (`makeChatLinkContextMenu`, `ChatControllerOpenLinkContextMenu.swift`), reached through the
  feed item's `longTap` (`openChatMessageFeedLongTap`) and `ChatMessageFeedItemActions.linkMenu`, which the screen sets
  (`NewsScreenNode.expandedContent`). The link is lifted out of the bubble (the bubble's own lifted node) under a blur,
  kept inside the list's viewport; Open, Open in Browser / Open in App (by the account's browser settings and
  exceptions, always confirmed, its "always" choice storing the domain's exception), Copy Link (Copy Email for a
  `mailto:`) and Add to Reading List. Its alert and toast present in `.window(.root)`, whatever context the menu asks
  for: the screen has no `.current` one, and a toast presented there never shows. Open is the row's own open of the
  link, so it reports `open_link` / `open_iv` as a tap does; Open in Browser / Open in App reports the same once
  confirmed (a chat reports neither from its menu); a sponsored post's report nothing. Reads stop while the menu is open, as a chat's `canReadHistory` does.
  **A long press on a mention, a hashtag or a phone number opens the chat's menu for it too** (2026-12-08), built by
  the same functions as a chat's (`ChatEntityContextMenus.swift`, over a `ChatEntityContextMenuHost`): a mention's
  Send Message / Open Group / Open Channel opens the peer as the row does (`ChatMessageFeedItemActions.openPeer`, so it
  reports as a mention's tap), its peer row pushes the profile; a hashtag's Search pushes the hashtag search in the
  post's channel (public posts too for a public channel), as a chat's Search does there; a phone number's calls are
  the account's (`requestCall`), Call via Carrier the system's `tel:`, Add to Contacts pushed on News's navigation,
  Invite to Telegram the system's composer. Their taps still do nothing (above). A long press on a bank card, a date, a
  timecode, a TON address or a bot command opens nothing, and the post's card opens no menu (`linkMenu` nil).
  **The menu shows a preview of the post, not the row** (the design of 2026-11-27; `NewsScreen.openPostMenu`, both
  through a `.controller` source that grows out of the row, `NewsPostPreviewContentSource`): a compact row's is the channel's chat at the post (the chat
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
  (`contextMenuEnded`), unless a new press has begun meanwhile (`isPressing`). The press scales `pressScaleView` (the
  row's old `.extracted` lift, unused since the design of 2026-11-27, was deleted on 2026-12-08). A press that opens
  the menu is ended twice (the source view's `.ended(0)` at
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
  the travel, so the search opened over rows still on their way (2026-11-30). **"Where the rows are drawn" is row 0's
  presentation layer** (`drawnScrollOffset`, 2026-12-04), not CoreList's `presentedFrame(of:)`.
  - **Why not `presentedFrame`:** it samples CoreList's animation model, which counts from the pass's submission. Core
    Animation starts the pass's animations at its commit, after the pass's own work.
  - **Measured on the simulator:** a scroll to the top loading expanded rows synchronously spent 52 ms in
    `applyChanges`. The model's row 0 ran about 55 ms ahead of the screen, up to 320 pt, so the search still unfolded
    over posts sliding in.
  - **When the follow ends:** once the drawn rows have landed too (`newsViewportFollowIsOver`, NewsFeedSupport,
    tested).
  - **Elsewhere:** CoreList's `presentedFrame` leads the screen by a heavy pass's commit delay in every host; its own
    comment promises at most a frame.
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

## For you opens by the time away; a cached feed opens still (2026-11-11; the time away 2026-12-16)

Opening the feed decides For you where Added revalidates, each only while its page is the one shown
(`NewsScreenNode.openShownFeed`; 2026-12-03): `didAppear`, the app coming to the foreground with News on screen, and
selecting the tab (`NewsForYouFeedBinding.open`, `AddedFeedContext.revalidate`). **For you opens by how long it was not
shown** (the server's developer, 2026-12-16; `newsForYouOpening`, NewsFeedSupport, tested; spec
`docs/superpowers/specs/2026-12-16-news-for-you-freshness-design.md`):

- **Under 10 minutes** (`NewsForYouOpening.keepInterval`): as it was, where it was.
- **Under an hour** (`replaceInterval`): as it was, with For you's New posts pill at once, before any request. The pill
  stays until a pull, Reload Feed or a fresh feed takes its offer (`offersFreshFeed`, in memory); a later open that keeps
  the feed leaves it up.
- **An hour or more** (or no time stored: the first open after the update): **a fresh feed**. The stored posts never
  show: the skeleton stands in from the page's first frame (`reload`, as Reload Feed's) and the list goes to its top
  (`replacementBegan`) until the fresh batch replaces the feed whole (`ForYouFeedContext.refreshReplacing`: the
  `refresh` flag's 100 posts, `forYouReplacementItems`; the old feed's posts are gone from the list and the cache).
  The skeleton ends at the first state with the batch's posts: the context reports `.replaced` before it pushes that
  state, and the binding settles the reload then (`NewsReloadTracker.settle`), since it takes no state before its
  messages are read and may never see the refresh running. Only the fresh feed's answer ends it (`beginHeld`: the
  feed's loads say nothing), since a refresh it did not send (Reload Feed's, out offline) may land under it before its
  request leaves: ending there showed the stored feed (the review of 2026-12-17).
- **Only an offer, never a swap, on a return** (`mayReplace` false): Back from a screen pushed over News (a channel
  opened from a post: `NewsScreen.viewDidDisappear` passes `pushedOver`, the navigation's top no longer News's tab bar
  controller; `NewsPushReturn`, used up at `didAppear` and ended by leaving the tab, so a push popped while another tab was
  selected leaves no return behind) and a foreground return with a viewer or the in-app browser
  over News (`isCovered`) stop at the pill: the rows under someone coming back to them stay.
- **The pill's tap brings a fresh feed the same way** (`takeFreshFeed`). It is asked for at the tap (the user,
  2026-12-16), not ahead. **Offline, or a batch without posts, keeps the feed**: the request is waited for while the
  connection is up (online or updating, `newsConnectionIsUp`), up to 30 s, and given up after 5 s without a connection,
  counted from the request at the earliest and reset by a reconnect (`newsForYouReplacementWait`, asked again at the time
  it names and at every change of `account.network.connectionStatus`). Given up, the request is cancelled
  (`cancelReplacingRefresh`, its late answer dropped) and the rows come back with the pill (`.kept`), which fades in
  with the rows' cascade, on its first row's delay (`newsPillAppearDelay`, `NewsFeedListView.cascadeElapsed`), not
  about 150 ms ahead of it. That fade is keyed `opacity`, so a hide takes it over as any alpha transition: an immediate
  one removes it, an animated one fades from what it shows (keyed apart, it kept the pill showing over the model's 0, and
  an animated hide began at the model's 1, a flash; the reviews of 2026-12-17). A wait cut at
  5 s whatever the connection (the first build) dropped slow but working links' answers, and every tap took another
  batch.

"Not shown" is News off screen, on Added, or the app in the background; a viewer, the in-app browser, a sheet or the
search over For you leave it shown (`NewsScreenNode.updateForYouShown` → `noteShown`). The time it stopped is stored with
the feed (`FeedCacheKind.forYouShown`, read with the stored feed: `State.lastShownTime`), wall clock so time asleep
counts. The rule waits for the stored feed (`.wait`: the first open usually comes before it), and a pending open is
decided in the binding's state observer before its rows reach the list, so a cold launch an hour later never shows a
frame of stored posts. A feed without posts is left to its first load (`.firstLoad`), and what holds the rows (a pull and its
snapshot, Reload Feed's skeleton, a fresh feed) keeps the feed (`.keep`, `newsForYouOpeningIsBusy`); a refresh nothing
waits for any more (Reload Feed's, out offline past its skeleton) does not, and a fresh feed takes it as its own if it is
still out when the fresh feed's request leaves (one landing before merges under the skeleton). An open
while For you is still shown (Added tapped and For you again before the tabs' shutter swapped them) keeps it too: its
last stop measures no time away. **The skeleton goes in before the page's first frame, the request only once it is
shown**: `prepareOpen` (`didEnterHierarchy`, `UIApplication.willEnterForegroundNotification`, a tap on the For you tab
before its layout) decides and may put the skeleton in; `open` (`didAppear`, the app active again, the tab's page
shown) sends the request on a later turn (the context pushes its state synchronously, which must not happen mid-layout
or inside the binding's own state observer). A tab swipe that only peeks at News sends nothing; its skeleton waits off
screen for the page's next showing, without a timer (nothing is asked of the server until then). A fresh feed asked
while News's requests are still held (loaded, never shown) waits with them, its caller's completion kept apart from the
held start (`ForYouReplacementAsk`, tested): a cancel before they go answers `.kept` and leaves the start nothing to
send. Before, the cancel answered nothing and the start still replaced the feed later (the review of 2026-12-17; no
caller cancels before the requests go today). The ask owns the hold's kept start, so its tests run it against a real
`FeedRequestHold` and count the requests it sends; the context's and the binding's wiring has no test (the context needs
an `Account`, NewsScreen has no test target). Under a fresh feed's skeleton a pull ends at once, and Reload Feed and the bottom
edge do nothing: the batch decides the feed. A debug build launched with `TG_FOR_YOU_KEEP_SECONDS=<n>` /
`TG_FOR_YOU_REPLACE_SECONDS=<n>` (`SIMCTL_CHILD_` on a simulator) moves the two intervals.

Until 2026-12-16 an open refreshed For you (the first time after launch, then ten minutes after its last refresh) and
put the batch above the rows, sliding in at the top or under a pill counting its posts above the screen
(`NewsForYouOpenRefresh`, `NewsForYouNewPosts`, `newsForYouOpenBatchSlidesIn`, all removed): the old feed was never left.

Both pills (`NewsNewPostsPillComponent`) are accent glass with the accent's foreground text, as the media picker's Send
pill (2026-12-03; panel glass with accent text before).

**Added's "↑ N new" reads the language pack's plain text where the pack has no plural forms for it**
(`newsPackPlainCountFormat`, NewsFeedSupport, tested; 2026-12-07). `News.NewPostsCount` was a plain string until
2026-11-10 (d9d118cfc2) and the translation platform still has it so ("Новых: %@" in Russian), while the generated
plural accessor reads only `_1` … `_any` and falls back to the bundled English: Russian showed "↑ 40 new" beside "↑
Новые публикации". Once a pack has the plural forms the accessor reads them. A plain text without the count's argument
is another string under the same name and is not used (`Passport.Scans` is "SCANS" in the same packs), which is why
this is the pill's own rule and not the generator's.

Every refresh's request carries `feed.getForYou`'s `refresh` flag; load-more's and search's do not
(`requestForYouBatch`). Unlike Added's revalidation a refresh is not idempotent: every one takes a batch the server never
hands out again (100 posts, `forYouRefreshBatchLimit`; load-more takes 40). A pull's and Reload Feed's put it above the
rows and push as much off the bottom of the stored top 300 (`forYouSnapshotLimit`; a pull's may then replace the feed,
below); a fresh feed's replaces the feed. The context runs one refresh at a time (a fresh feed asked during one takes it
as its own) and drops a `loadMore()` while it refreshes, so the node asks the bottom edge again when a refresh ends
(`forYouWasRefreshing`): a list resting at its bottom would otherwise sit there with nothing loading.

**A pull that brings at least 40 new posts replaces For you** (2026-12-11, the user: drop the feed cache and replace it
with the new contents when there are enough new posts). Its batch lands on top as every refresh's does
(`mergingForYouRefresh`, which also notes the batch's messages, `keptIds`, when 40 of its posts are new; repeats of old
posts count for nothing). The reveal plays as before, the old posts sliding down under the new ones; once its transition
has run (`NewsScreenNode.revealPullRefresh`) the binding hands the context the posts of the rows the list draws
(`drawnItemIdentities`: under the header's and the tab bar's glass too, which the read viewport leaves out; a "Post
hidden" panel stands for its post, `newsFeedRowPostIdentity`; `replaceFeedAfterPull` →
`ForYouFeedContext.replaceWithLastRefresh(shownMessageIds:)`), and the context keeps only the batch's posts and the
interests block, where the list has them, dropping the rest from the list and the stored feed
(`forYouItemsReplacedByRefresh`). **Only when every post it drops comes after the last post drawn**
(`forYouReplacementOnlyDropsBelowScreen`; none drawn: no replacement): then only rows below the screen go, and nothing
on it moves whichever row the list's pass keeps in place. A post dropped above the screen, even one wholly under the
header, can be the row the `.automatic` pass anchors to, and the rows on screen would jump up by its height (the review
of 2026-12-12, for a pull's result revealed into a list scrolled down meanwhile). A result that arrives while the feed is
read among or below its old posts keeps them, as every feed did before. Recorded on Simulator C (2026-12-11, the threshold at 10):
265 posts, then 39, dropped below the screen after the reveal had settled, no frame changing but the pinch hint's loop,
and scrolling to the cut feed's end loaded more as before; with this rule (2026-12-12) a pull at the top replaced 348 posts with 100, nothing moving, and a pull scrolled two flings down while it loaded was refused, the flings decelerating evenly through its reveal and the refusal (old posts were on screen there, which the first rule refused as well: the case the rule adds, kept repeats on screen below dropped posts, is checked by `FeedEntryGroupingTests` only). **The batch's repeats stay**: a pull's 31 items repeated 20
posts of the open's refresh 20 s before, and dropping them left the feed 11 posts (the first build); kept, the same kind
of pull left 30 (69 → 30). A refresh forgets the last one's replacement as it begins; Reload Feed (even one chosen
during a pull, `pullMayReplace`) only prepends, but a pull takes over a refresh still out as its own (a reload's waiting
offline), whose batch may then replace. The threshold is
`forYouReplacingRefreshMinimumPosts`, a load-more's batch, not tuned. What refreshes brought: on the evening of
2026-12-11 31 items several times (pulls a minute apart, 11 of the second's posts new) and 101 once; on 2026-12-12
101 items at an open and at two pulls 18 s and 105 s after it. So a pull may replace or only prepend, by the server's batch. A debug
build launched with `TG_FOR_YOU_REPLACE_MIN_POSTS=<n>` (`SIMCTL_CHILD_` on a simulator) replaces from n new posts.

**A cached feed opens without an animation when it is read in time.** Off screen, neither list shows its skeleton
before its stored posts are read (For you's `didLoadSnapshot`, `NewsForYouListStatus.awaitingSnapshot`; Added's
`AddedFeedContext.State.didLoadSnapshot`, set once its cache entry is read, with or without a window): the list is
blank for that read, and the stored posts then appear as they are. **On screen it shows the skeleton instead**
(`NewsListSkeletonFloor`, from `NewsScreenNode.didEnterHierarchy`; 2026-12-07): the read outlasted the tab bar's wait
on a device as the app launched, and the page stood blank, not even a skeleton, until the posts appeared. The posts
then replace the skeleton as a load's do. **Only before a page's first content**: the floor latches once it is decided,
since Added's `hasDecidedFirstContent` is false again while a new window's messages load (a revalidation, a live post),
and unlatched it flashed the skeleton over Added's posts and cascaded them back in (the first build of this, on the
simulator). The skeleton's fade and the rows' cascade (`setShowsSkeleton`, which
cascades only rows that replace a skeleton) are otherwise left to loads from the network: an empty cache, Reload Feed,
Added's jump to the newest. An expanded post's floating avatar, which is no part of its row, fades and rises with the
row it sits on (`newsCascadeAvatarRow`, on the avatar's own layer: the attachment view's alpha and frame are
CoreList's); until 2026-12-07 it showed at once, before its post. **For you's first read shows its top posts first** (`newsForYouStoredHeadPostCount`, 20:
`NewsForYouFeedBinding.messages`, `newsForYouResolution`): the stored feed's 300 posts have about 410 messages, 322 ms
to read on the Mac simulator, against a few dozen for the top 20; the rest follow below the screen. Meanwhile the
bottom edge loads nothing from the server (`loadMoreAtBottom`); a later state (a refresh, a load) shows whole only. For you's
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
- **The channel bar's offer depends on where the chat was opened** (the user, 2026-12-03). A channel neither joined nor
  in News offers "+ Add to Chats" (the join, muted, as the menu's Add to Chats), and "+ Add to News" only in a chat
  opened from For you: its rows, a compact row's preview tapped open, a post's forward header, mention, link or reply
  header, a sponsored post's link (`NavigateToChatControllerParams.opensFromNewsForYou`, `ChatController`'s and
  `ChatControllerInteraction`'s `opensFromNewsForYou`, `newsChannelBarAction(opensFromForYou:)`). Every navigation into
  the chat sets it, as the recommendation visit, so a chat opened again from elsewhere offers Add to Chats; the preview
  sets it on the chat it makes, which a tap pushes itself. A peer opened from the media viewer over a post does not.
  A channel in News or joined shows its state wherever it was opened. Add to Chats tapped while a Remove from Chats
  waits behind its toast takes the removal back, as the toast's Undo does.
- **Add to News is followed by Add to Chats for 3 seconds** (the owner, 2026-12-09; `NewsChannelBarAddToChatsOffer`,
  `NewsChannelBarPending.offersAddToChats`, tested). From the tap the island rolls to "+ Add to Chats" where it would
  show "Added to News", under the same sliding glare as the dye into "Added to News" (a change between two painted
  contents glares over the paint: `NewsIslandDye.at(_:fromPaint:toPaint:)`), then settles there; a removal or a join
  shows as before it. Its tap joins, as the "Added to
  News" menu's Add to Chats (muted, its toast in place of Add to News's), and is taken while Add to News is still out
  (outside `acceptsTap`): the bar shows "Added to Chats" at once and the join goes after Add to News's answer, so the
  light join can never land after it. An Add to News that fails or opens a join web view drops the offer and that join.
  Closing the chat before Add to News's answer drops the join too (the bar owns Add to News's request).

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
  `FeedRequestHold`). **Only the feed shown asks the server** (the user, 2026-12-03): a feed's requests (its page, its
  sponsored posts, For you's interests: `refreshInterestCategories`) go out the first time its page is shown, News
  appearing on it or a tap on its tab (`releaseRequestsIfNeeded(page:)`), and the first release resumes event
  reporting; the other feed shows what it has stored until then. Before, the first `didAppear` released and refreshed
  both: a cold open sent For you's and Added's six requests together. The tab's menu releases only the feed it acts on
  (Mark All as Read Added's, Reload Feed the page shown's), without counting as an open. News shows as itself (reads, the opening's request, feed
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
  or 4 for a list kept at its top (all its rows travel downward), Show more the post's hidden lines, at most a screen. A shrinking one
  also runs an immediate pass **with the items handed over again** (CoreList skips a pass with nothing changed before
  it builds a window), so the rows it will pull in are laid out first, in their old layout: the switch to Compact 4
  screens. A margin already that wide (a switch flipped back mid-flight)
  changes nothing, so no extra pass re-bases rows in flight. The cost is laying out several expanded bubbles below the
  screen synchronously before an Expanded → Compact morph.
- **Compact text is secondary-coloured**: the preview reads grey; the post reads in full, black, once expanded. It is
  set in 20 pt lines (15 pt on 20, `lineSpacing` 0.18, the design of 2026-11-27) with its first line 1 pt lower than
  the header line's foot, so three lines make a 98 pt row, as tall as one with a thumbnail (`NewsPostRowMetrics`
  `textTopOffset`, `textBottomInset`).

## Text size and Dynamic Type (2026-12-03)

The feed follows the app's text size (Settings ▸ Appearance ▸ Text Size, which follows the system's Dynamic Type
while "Use System Text Size" is on; a system size changed in Settings reaches the screen as new presentation data
when the app comes back to the foreground, which is also how to see it on a simulator after `xcrun simctl ui <udid>
content_size …`):
`NewsFeedTypography` (NewsFeedSupport, tested) scales every design value by the size's base over 17, rounding fonts down as the
chat list does and lines that hold text up.
- **Lists' or chats' size.** Compact rows, the feedback panel, the status rows, the interests block and the search's
  empty state take the lists' size (`NewsFeedTypography(lists:)`). An expanded post's channel line (name, views,
  time, chevron, the "Ad" badge) takes the chats' (`NewsFeedPostExpandedContent.typography`), as the bubble's text
  below it does.
- **What grows with the text:**
  - the compact header line (22 pt by design) and its avatar (16 pt) (`NewsPostRowMetrics.headerHeight(_:)`,
    `avatarSize(_:)`, `textTop(_:)`), with the text starting under the line;
  - the expanded channel line (18 pt by design, `NewsExpandedPostMetrics.headerHeight(_:)`);
  - interest chips;
  - the feedback panel's choices.
- **What keeps its size:** the 82 pt thumbnail, the expanded 36 pt avatar and the gallery, the header (tabs, search,
  island) and the New posts pill. A compact row with a thumbnail grows past 98 pt when its text needs it.
- **The mode morph** scales the compact text from its own size to the bubble's (`textScale`).
- **The skeleton** is measured at the lists' size, cached by it.
- **Rows rebuild on a size change.**
  - **The screen:** `NewsScreen` passes new presentation data on when the theme, the strings or either text size
    changed. It used to pass only theme and strings changes, so a text size alone never reached a loaded feed.
  - **The lists:** `NewsScreenNode.updatePresentationData` rebuilds both lists (`updateLists`) and an open search's
    results.
  - **The rows:** every row component compares its typography.

## The interests block (2026-11-27)

"What are you interested in?" is centred in the channel name's font (15 pt semibold) over the category chips in rows
centred on the block (`NewsChipsBlockComponent`, two passes: every chip measured, then wrapped): 30 pt chips, the
emoji and a 13 pt semibold title in the accent colour on its 8 % tint (filled when selected, unchanged), 6 pt apart
both ways, the title 10 pt from the top, the chips 11 pt under its line and 12 pt above the foot. In Expanded the post
above it ends with a separator from the row's 16 pt inset, as a compact row's (`separatorFromEdge`), not under the
content column: that is the design's line between a post and a block that is not one.

## For you's pinch hint (2026-12-05)

A row in For you whose card loops two fingertips pinching a schematic post into the other layout, over "Pinch in to
collapse the list" (Expanded) or "Pinch out to expand the list" (Compact): `NewsPinchHintComponent`, owned by For you's
binding as `NewsPinchHint`. Its rules, the designer's motion spec and the loop are `NewsPinchHint.swift` (NewsFeedSupport,
tested).

- **Where**: after the first post in Expanded, the second in Compact (`newsPinchHintRowIndex`: posts count, not ads,
  the prompts or the interests block; a post's ad goes with it, so the hint follows the ad); none with fewer posts. A
  mode switch moves it and swaps its card in the morph pass (CoreList moves the row). Like the interests block it is no
  post: no feed position, not in the skeleton, no read metrics, nothing for ads' placement or the New posts pill. Unlike
  it, the post above keeps its own separator (from the content column in Expanded), as in the mockup.
- **When** (`NewsPinchHintState`): until a pinch switches the feed's mode (on either page; the header's switch and the
  menu do not count), the row leaving in that pinch's morph pass; and for at most three visits. A visit counts once per
  News visit (until `leftTab`), the first time the row is half on screen with For you shown and News on screen
  (`noteForYouPinchHintSeen`, the folders prompt's rule); the third stays until its visit ends. Both facts are the
  account's notices (`newsPinchHintPinched` 96, `newsPinchHintVisits` 97, a counter), read as the screen starts; nothing
  shows before. Clear Tips and `TG_NEWS_RESET_SETTINGS=1` reset them (`resetNewsPrompts`).
- **The card is the spec's table** (`NewsPinchHintSpec`, the page "Pinch to Zoom", its Detailed variant: compare values
  with the page, not with the clips recorded from it): 160 × 96 pt, radius 18, every element's frame, radius and opacity
  in both layouts, the fingertips on a 31° line through the centre between ±52 and ±12 pt, 20 pt trails from accent 0 to
  30 %, 44 pt ripples. One 3.5 s cycle: touch 0.38 s, the move 0.72 s on cubic-bezier(0.45, 0, 0.2, 1) (the clips' dots
  follow it within 0.003), lift 0.3, hold 1.3, fade out 0.2, a jump to the start while invisible and a 0.2 s fade in,
  rest; the first cycle after 0.5 s. The colours are the page's light and dark pairs, by the theme's dark appearance, not
  the theme's accent.
- **Render server only**: each layer gets one repeating key-frame group (`NewsPinchHintTimeline.makeLoop`), all begun at
  one moment converted to each layer's time, with the start state as the model (no backwards fill: the ripples' first
  frame would show). The loop restarts only when the direction or Reduce Motion changes or the row enters the window
  (Core Animation drops it on the way out): CoreList updates rows often. Reduce Motion (the app's or the system's) shows
  the end state, fingertips down at their end points and the trails at full length.
- **The row**: the card 8 pt under its top, the caption 8 pt under the card (15 pt semibold in a 22 pt line, centred,
  `NewsFeedTypography(lists:)`; the card keeps its size), 12 pt under it, then its separator, inset as the posts' of
  the mode (`separatorFrame`: from the 54 pt content column in Expanded, from 16 pt in Compact; the user, 2026-12-06):
  146 pt at the default size. VoiceOver: one element, the caption. The clips put the card 16 pt under the separator above (the
  spec says 8). A row first laid out inside an animated pass takes its frames at once.
- **Recording it**: a debug build launched with `TG_NEWS_PINCH_HINT=1` (`SIMCTL_CHILD_TG_NEWS_PINCH_HINT=1` for `simctl
  launch`) shows the hint whatever the notices say, through pinches, and stores nothing.

## News's saved settings (layer 237, 2026-12-05)

The server keeps News's settings per account (`EngineFeedSettings`, TelegramCore's `TelegramEngine/Feed/FeedSettings.swift`,
cached whole from every answer that carries them, `updateForYouSettings` from other sessions too). The server's notes:
`docs/superpowers/specs/2026-12-05-news-layer-237-server-notes.md`; the plan: `docs/superpowers/plans/2026-12-05-news-layer-237-settings.md`.
The rules below are `NewsFeedAccountSettings.swift` (NewsFeedSupport, tested).

- **The tab News opens on** is the cached `openAdded` once the device has the account's settings, the device's
  `NewsFeedSettings.selectedTab` until then (`newsStartPage`), read once as the screen starts. `feed.getSettings`
  (`refreshSettings`) goes out once, with News's first held requests (`releaseRequestsIfNeeded`); a tab it names that
  differs moves News there by the restore's path, only while the user has not picked a tab on this screen and no tab
  switch or search is under way (`newsServerTabPage`). Nothing else moves the tab: a later change of the cache (another
  session's `updateForYouSettings`, a feed page's answer) is never read for it. **Only the user's tap saves a tab**
  (`setSelectedSegment` → `saveSelectedTab`: `feed.setSelectedTab` and the device's setting); the restores, paging,
  search and refreshes never do. A tap cancels a `getSettings` still out, whose answer would store the old tab after the
  tap's. The start page is known before its feed asks (the cache), so the first feed's requests go out beside
  `getSettings` rather than after it, as the notes would have it.
- **Hiding a channel.** "Don't show posts from ‹channel›" (the "Post hidden" panel, `NewsPostFeedbackChoice
  .hideChannel`) calls `setChannelHidden(hidden: true)`; its posts leave the current For you at once and stay gone for
  the screen's lifetime even when the call fails. The stored feed leaves them out from the choice
  (`ForYouFeedContext.setChannelPostsHidden`; `forYouSnapshotItems`'s `droppingPeerIds`, tested), so a relaunch does not
  bring them back (it did until the review of 2026-12-17). They go back there when the server refused every hide of the
  channel and took none since its last Unhide (two panels of one channel can each choose it), as it still sends them,
  and when the settings sheet's Unhide is taken with no hide of the channel out; with one out, its answer decides
  (`NewsChannelHideRequests`, tested; hiding is idempotent on the server, so a second hide fails only as any request
  can). **Best effort on order**: the screen hears of an Unhide only at its answer, and the requests are not chained (no
  dependency tag), so the server may run a hide and an Unhide of one channel out together in either order and answer in
  another; the stored feed may then keep or leave out the channel's posts against the server's state. The screen's calls
  to it and to the context have no test (NewsScreen has no test target, the context needs an `Account`). No
  `hide_channel` feed event goes out for it (the notes). The server keeps at most 1000 hidden channels and removes none
  by itself: `HIDDEN_CHANNELS_LIMIT` shows a toast saying to show one in News again first
  (`News.HideChannel.LimitReached`); another failure, the generic error toast.
- **A disliked post stays out of the stored feed** (the review of 2026-12-17): the "Post hidden" panel lives in memory
  (`NewsPostFeedbackController`), so a relaunch showed the post again from the stored feed. "Not interested" marks the
  post as it is cast (`ForYouFeedContext.setPostDisliked`, from the panel's vote in `NewsScreenNode`): the stored feed
  leaves it out (`forYouSnapshotItems`'s `droppingMessageIds`, an album by any of its messages, tested), stored at once,
  while the list keeps it for its panel. Marked at the cast, not the answer: an Undo queued behind a dislike still out
  would otherwise mark a post back on screen, and a dislike that never reaches the server still hid the post on screen.
  **Its Undo takes the mark back once the server took the like** (answered `true`, and no dislike of the post cast
  since waits: the queue names the post as the like ends, `NewsPostVoteQueue.finished(answered:)`'s `restoredPost`,
  tested; `sendVote` applies it, untested), so the stored feed follows the server: a like that never lands leaves the
  post out after a relaunch, as the server still has it disliked (the review of 2026-12-17; the mark went at the Undo
  before). The marks are the screen's: a new screen reads a stored feed without the posts.
- **A dislike drops the unseen tail** (the server's developer, 2026-12-16): once the server took "Not interested"
  (`feed.dislikePost` answers `true`; `NewsScreenNode.forYouDislikeEnded`), For you's rows below the last one the list
  draws go (`dropUnseenTail` → `ForYouFeedContext.dropUnseenTail`, `forYouTailCut`): posts, and the interests block
  unless it is drawn itself, from the list and the cache, so the next batch follows the dislike. **No load-more goes out
  while a dislike waits to be sent, for its answer or for the answer's cut a turn later** (`NewsPostVoteQueue
  .holdsLoadMore`, `dislikeEndHandled`, which the bottom edge and the status rows' Retry ask:
  `NewsForYouFeedBinding.holdsLoadMore`): sent between two dislikes it was cancelled by the second's answer, its batch
  taken from the server and lost. **One asked for meanwhile is remembered and shows as loading** (`NewsHeldLoadMore`,
  tested; the status rows read it as `newsForYouListStatus`'s `awaitsLoadMore`, the loading row over Retry's): it goes
  once the dislike's answer is handled and no other holds it (`loadMoreHoldMayHaveEnded`, after the cut, which may have
  sent it already), or is dropped by a pull or a fresh feed. Before, a Retry tap showed nothing until the dislike
  landed, offline for as long as the connection was gone (the review of 2026-12-17). No timeout sends it under the hold:
  it would be cut with the tail. **A refresh in flight holds it too** (`NewsHeldLoadMore.isHeld`): the feed refuses a
  load-more while it refreshes, so a Retry tap or the bottom edge during Reload Feed's refresh (out offline past its
  skeleton) showed nothing; it now shows as loading and goes at the first state the binding takes that is not refreshing
  (`stateMayEndHold`). A pull's refresh does not hold it: its result may replace the feed once revealed, dropping a
  batch that landed before, so a Retry under a pull is refused and not waited for, as before (`feedAccepts`; the bottom
  edge is asked again when the refresh ends, `forYouWasRefreshing`). One the feed would refuse for good (exhausted,
  already loading) is not waited for. **Both decisions read the feed's state as it is now**
  (`ForYouFeedContext.currentState`), not the binding's copy, which waits for its messages and may lag a cut (the review
  of 2026-12-17). These rules are `NewsHeldLoadMore`'s and tested. What the feed itself requires besides no refresh in
  flight (and its requests released) is `ForYouFeedContext.State.acceptsLoadMoreBesidesRefresh` (tested), which
  `loadMore()`'s own guard reads too (untested: the context needs an `Account`). The binding reads `isHeld`'s and
  `feedAccepts`' inputs (the feed's state, the dislike's hold, the pull) in one place, `loadMoreInputs`, which has no
  test, and neither have its calls (nor `stateMayEndHold`'s, from the state the binding took). A load-more already out
  when the dislike was cast is cancelled at its answer and sent again at once unless another dislike is still to come
  (`forYouDislikeOutcome`, tested), also at the feed's end with nothing below to drop (`.nothingBelow`), so its loading
  row never leaves. The list asks its bottom edge again when the cut's state lands (`rechecksForYouEdgeAfterCut`:
  CoreList reports an edge only on entering it), or at once when the answer changed nothing and no dislike holds the
  load-more (the edges it refused meanwhile). Not while a pull or a fresh feed holds the rows. Hiding a channel cuts
  nothing (its posts already go).
- **Added's sources prompts** (`NewsAddedSources`, rows at Added's top, `NewsChipsBlockComponent` as the interests
  block): "Include N archived channels here?" (Yes / No) while N > 0, the saved `excludeArchive` is off and the account
  has not answered it; Yes saves `excludeArchive: false`, No `true` (folders nil: kept). Then "Show channels from these
  folders:", a chip per folder News offers (below, "Channel counts") and per selected one, selected = the saved
  `filterIds` (none: every channel); a chip toggles
  its folder and saves the whole list a second after the last tap (`[]` when none is left, never nil). It follows the
  archive question once that is answered or not asked (no archived channel on the device, or the archive already left
  out: the user's "then" read so the folders question is not lost for them), and shows from the first time its row is
  half on screen with Added shown until News leaves its tab (`leftTab`): Added opens at its read mark, often far below
  its top, so being in the rows is not being seen. "Answered" and "shown" are the account's notices
  (`ApplicationSpecificNotice.newsAddedArchivePromptAnswered…` / `newsAddedFoldersPromptShown…`, kept by
  `engine.notices` in the account, not the device's notices); the answer is stored once its save went through (a failed
  save asks again). Nothing shows before the settings, the counts and the notices are read: never on the defaults.
- **Saves** go out one at a time, each reading the sources when it is sent: the server rewrites `exclude_archive` with
  every save, so a chip tapped while No's save is out sends No's answer. One that changed the sources (the archive's
  flag, or the folders as a set) reloads Added once the queue is done (`reloadForSources`: the rows stay until the new
  window replaces them), and the new window opens at the list's top, where the prompt is, unless the user scrolled
  meanwhile. A failed save shows the generic error toast and the saved values again. The prompt heads every list but
  the skeleton (the empty and error rows too: a folder picked may leave Added without posts); it has no feed position.
  A prompt coming or going while Added rests at its top shows there (the `.automatic` anchor).
- **Channel counts** (`TelegramEngine.Feed.channelCounts`): no API counts channels, so TelegramCore counts the broadcast
  channels **stored on this device** in the chat list's archive (those added to News aside: they are in Added anyway)
  and in each folder, by the folder's channel rules as the folder's chat list applies them, recomputed when the folders
  change. Chats the device has not loaded are not counted. **A folder of unread chats only ("Exclude Read") is never
  offered** as a source, in the sheet or the folders block (`showsUnreadOnly`, `newsOffersSourceFolder`; the user,
  2026-12-05): what it holds changes with every read. Folders that exclude muted or archived chats are offered. A
  selected one keeps its toggle or chip (the saved selection's, so it stays until a change is saved), so that it can be
  turned off.
- **For you's translation** (`NewsForYouTranslation`, owned by the For you binding; its rules are
  `NewsForYouTranslation.swift` in NewsFeedSupport, tested). On while the saved `forYouTranslateToLanguage` is set; For
  you only: never Added, search results (the server matched their query in the original), ads or the interests block.
  - **Languages** are detected on the device (`NLLanguageRecognizer` over the text without links, mentions, hashtags and
    code, its first 256 characters; nothing under 10 characters; a supported language at even odds or better), once
    per message and text, and compared normalized (`normalizeTranslationLanguage`: "pt" for "pt-BR"). A stored
    translation is matched by its `toLang` against the target as saved, as the engine stores it.
  - **What is asked**: the messages of the posts near the screen (`newsTranslationWindow`: those on screen, 3 above, 12
    below), an album's one by one, with text in a language that is neither the target nor excluded and nothing stored
    for the target, scanned after each For you pass and when its visible rows change, skipped while neither the window,
    the feed nor what the scan decides by (the settings, the notice, the exclusions picked, an answer) changed. One
    `translatePosts` at a time (the engine batches it, 20 posts / 32,000 characters); its answer takes the next. A message is asked once per target and text (`NewsTranslationRequests`): never again while
    in flight or once answered without a translation, since the engine reports neither failure nor an empty result;
    again if a translation it got was replaced since. A change of target or turning it off drops the request in
    flight, whose late answer would replace the new language's translation (the engine keeps one per message).
  - **What shows** (`newsPostItem` through `NewsFeedItemEnvironment.translatePost`): a message whose stored translation
    is into the current target, in a language neither the target nor excluded, shows the translation's text and
    entities (the entities' attribute replaced in place), so compact, expanded with its Show more cut and the long
    press's card all read it; the rules are the current ones (exclusions picked on the chips apply before their save),
    so a change of language, exclusions or off (another session's `updateForYouSettings` too) applies to the rows at
    once and a translation stored under other settings never shows. The stored messages stay the post's for sharing,
    feed events and its chat. The name line shows "RU → EN" (`NewsTranslationBadgeView`, the secondary colour on its
    10 % pill, after the name and its verified badge in both modes, moved by the morph's pass; VoiceOver hears
    "Translated from Russian to English" after the name). **Show Original** / **Show Translation** in the post's menu
    switch one post for the screen's lifetime.
  - **A translated post opens its channel translated, for that visit** (the user, 2026-12-17; design
    `docs/superpowers/specs/2026-12-17-news-chat-translation-visit-design.md`). The row's tap and a compact row's chat
    preview hand the chat a `ChatTranslationVisit` (AccountContext: the channel, the post's language, the feed's target
    as saved) when the row shows the translation or shimmers for it (`newsChatTranslation`, NewsFeedSupport, tested),
    with Premium and chat translation available (`newsChatTranslationVisit`); a post switched to Show Original, links,
    mentions and reply headers in a post open the chat as before. The visit applies over the chat's stored translation
    state (TranslateUI's `chatTranslationLanguages`, `chatTranslationStateShown`, tested), to that channel's own history
    only (`chatTranslationVisit(_:forPeerId:threadId:)`: a controller switching its location in place leaves it), so the
    post shows the translation the feed stored at once, under the same `toLang` ("pt-BR" stays "pt-BR", which the chat's
    exact comparison needs), and the rest of the channel translates as a chat does. **The post keeps it through the
    chat's history fill**: a server copy of a stored message keeps its translation while the text, its entities and a
    rich message's page's blocks are unchanged, the copy's blocks taken as Postbox stores them (an embedded post with no
    webpage decodes with a zero id): compared as a whole, the page also differs by its photos' refreshed file references
    and its views. A text's translation is kept when it is not empty (one that is the text itself stays: a text already
    in the target comes back as itself, and dropped it shimmered and was asked for on every fill), a rich message's (its
    page, stored with no text) whatever its text, on a copy that has a page and when the page has blocks, a poll's not (`keptTranslation`, TelegramCore's seed
    `mergeMessageAttributes`, which Postbox now hands both texts; `TranslationMergeTests`). An edit update or a feed
    page's copy keeps it on the same terms (`mergedServerMessageUpdate`, `ServerMessageMergeTests`). Until 2026-12-18 the
    fill kept text translations only, and a rich post opened translated showed its original under the shimmer until it
    was asked again. Before, the fill that opens the channel at the post stored the server's copy without it, and
    0.7 s after the push the post showed its original under the translating shimmer for 2 s, until the chat's and the
    feed's requests brought it back (recorded on Simulator C, 2026-12-17). Nothing is stored for the visit: the same channel
    opened from Chats later is as it was. It passes over Translate Entire Chats off and the app's Do Not Translate, as
    the feed's choice. The bar's actions act on the visit and store as they always do: Show Original turns it off (the
    bar stays, showing the original, and its Translate turns the visit on again; ended, the chat fell back to its stored
    state, which showed another stored language for a pass, or took the bar away with nothing stored), a language
    retargets it, Do Not Translate ends it (`chatTranslationVisit(_:afterBarAction:)`, tested). The bar shows for a
    visit, on or off, whatever the post's language (`chatTranslationBarShows`, tested: the stored state's rule hides it
    for a post in the app's language while off), and the bar of a thread switched to in place leaves the visit from its
    first update (the history hands the content data the visit as set, and the content data matches it to its own
    location: matched by the history's, the bar's first state after the switch still had it). **The media viewer**
    opened from the chat shows captions in the history's language, the visit's while it lasts
    (`OpenChatMessageParams.translationVisit`, TranslateUI's `chatTranslationViewerLanguage`, tested; read once, as the
    stored state always was); the profile reads the stored state. **The pinned
    message translates into the history's target** (`ChatPresentationTranslationState.messagesToLang`, TranslateUI's
    `chatTranslationMessagesLanguage`, tested): normalized, a "pt-BR" visit's panel asked for "pt", stored it over the
    feed's "pt-BR" and the history asked again, each replacing the other's (the review of 2026-12-17). It asks once while
    its request is out (`ChatTranslationRequestGate`, tested: message, language, text and a rich message's page blocks, so
    a page edited with the same text is asked again): the history fill re-stores the
    pinned message, and the panel's next request cancelled the one already sent, so the server translated a rich message
    twice per fill (Simulator C's log, 2026-12-17). The message menus (Copy, Speak, a rich message's copy, a summary's) take the
    stored translation under that language too: under the bar's `toLang` they missed a visit's "pt-BR" and a target the
    normalization renames (the review of 2026-12-17). **A compact row's
    chat preview opened by a tap shows the bar**: a preview (`.standard(.previewing)`) follows the chat's translation
    state as the chat does, and only the bar waits for the tap (`ChatControllerNode`'s `hasTranslationPanel`, and the
    report panel's inset for it); the tap turns the preview into the chat in place, which subscribed to nothing again, so
    the chat showed translated with no bar to show the original (this held for the chat list's previews too). The
    avatar's long press opens its menu once the tap made the preview the chat (`updateInfoAvatarContextAction`, on the
    controller's mode as it is: the content data, made in the preview, kept it off), and so do the overscroll to the
    channel's next unread channel and the gift suggestion (`ChatControllerImpl.ContentData.updateMode`: made in a
    preview, the content data armed neither). **The
    visit reaches the history however soon it is set**: the history and the bar combine the stored state with the visit
    on the main queue, the visit subscribed to there as well (TranslateUI's `chatTranslationStateWithVisit`, tested; the
    bar subscribes from a background queue, where the visit's promise would hand over a value older than one set on the
    main queue meanwhile). Combined where each comes from, a pair made
    on Postbox's queue before the chat set its visit (milliseconds after the history subscribed; a preview's nearly
    always) was queued for the main queue and landed after the visit's pair, which `deliverOn` runs at once there: the
    chat showed the original under a bar saying Show Original, until it closed (recorded on Simulator C, 2026-12-17).
  - **While a translation is on its way the text shimmers**, as a translated chat's messages do (the user, 2026-12-06):
    a message the last scan found pending (`NewsTranslationRequests.isPending`: to translate, asked or still to ask, not
    answered without a translation) whose row does not show that translation yet, in a language the current rules
    still take, makes its post's `pendingTranslation` the target (`NewsShownPost`). The scan publishes the set and a
    change lays For you out again; a row's pass only looks it up (it detects nothing). Nothing shimmers before the
    settings are read (no rules, no target). Compact: the chat's `ShimmeringLinkNode` under each line
    (`TextNodeLayout.lineRangeRects`, line by line: `rangeRects` over the whole of a text cut to three lines answers
    nil, having no end edge), grey in both modes (the user, 2026-12-07: `ShimmeringLinkNode.grayscaleColor`, black at
    0.06 in light, as light as the chat's accent tint, white at 0.1 in dark, as the chat's), inside the text
    component's view so it rides the morph and the fades, in a view-backed ASDK container (the node starts its shine from the node
    hierarchy). Expanded: the bubble is the chat's, given the target as its `translateToLanguage`
    (`ChatMessageFeedItemActions`) and the same grey (`ChatMessageItemAssociatedData.grayscaleTranslatingShimmer`, which
    the text and rich-data nodes read), so its text node shimmers until a translation into it is stored (the link
    preview's bubble after Show more gets none); that node now refreshes its shimmer's rects and colour on every
    layout, so Show more (and in a chat a width change) moves the shimmer with the lines, and a theme change while it
    shows recolours it (it kept the colour it was made in: white on white after dark to light;
    `ShimmeringLinkNode.color` now recolours its ground, where it used to paint the whole node). When the translation lands the text turns at
    once and the shimmer fades out over it, on the old lines' rects as a chat's does (recorded 2026-12-07 in both
    modes: no frame of the original without it). In Expanded the header's badge can lead the bubble's new text by a
    frame or two (the bubble lays out on its own pass); the text still shimmers then. The long
    press's card does not shimmer. To see it, a debug build launched with `TG_NEWS_DEBUG_TRANSLATING=1` reads no
    stored translation and sends no request, so every post it would translate stays pending.
  - **A post switching between its original and its translation animates as a chat's message takes its translation**
    (the user, 2026-12-07): a translation landing, Show Original / Show Translation, the rules changing. For you's pass
    runs on Show more's spring (`displayModeTransition`, with `prepareHeightChange` for a screen either way) when
    `newsForYouTranslationSwitchAnimates` says so: a post on screen switched (`NewsForYouTranslation.takeSwitchedPosts`,
    noted in `shown`: target and translated messages, an album's second message included), the pass's rows are the
    same, nothing moves the list and For you is shown; any other pass stays immediate. In an animated update of the
    same mode whose shown text changed (`switchesText`), the row crossfades on the chat's durations
    (`crossfadeContents`: out 0.12 s, in 0.1 s): Compact a snapshot of the text over the new one, which takes its
    bounds at once; Expanded the content's crossfade (`textSwitches`, beside Show more's), the bubble drawn
    synchronously first. The badge fades with the text; the shimmer leaves with the snapshot. The header's name,
    verified mark and time do too when they move (`placeHeaderPiece`, snapshots taken before their components update):
    the badge comes and goes in one step, and the time sliding over its place on the spring, or a name narrowing for it,
    crossed it for 0.1 s (recorded 2026-12-07). The rows below ride the spring.
  - **The prompts** at For you's top (`NewsForYouTranslationPrompts`, rows like Added's: no feed position, out of the
    skeleton, the `.automatic` anchor only while For you rests at its top): "Translate posts in other languages into
    ‹language›?" (Translate / Not Now) while translation is off, the account has not answered
    (`ApplicationSpecificNotice.newsForYouTranslatePromptAnswered…`) and a post near the screen was in a language
    neither the target nor one the user reads (the app's Do Not Translate: its list, else the app's and the device's
    languages). The language is the app's message Translation target (`translationTargetLanguage`: the language last
    picked in the Translation sheet, else the app's), supported or English. Not Now is the answer at once; Translate
    saves the target with it alone excluded (the notes' "flags = 3") and is the answer once that went through (a failed
    save asks again, with the generic error toast). The prompt stays while that save is out, its taps ignored, and the
    chips take its place in one pass when it answers, for that visit (`leftTab` ends it): "Don't translate posts
    in", chips for the target, the feed's detected languages (most messages first), the excluded ones and popular
    ones, eight in all, fixed as they first show, then "Other ›" (the Do Not Translate picker). A tap applies at once
    and saves the whole list with the current target a second after the last change, one save at a time.
  - **Pickers** (`newsTranslationLanguagePicker`, for the settings sheet too): Do Not Translate (checkmarks) and
    Translate To (one, closes on a tap), an ItemList pushed as a modal sheet with an X, a search field over the
    supported languages by name in the app's language and their own, or code. They save nothing: the caller does.
  - **Asking again**: Debug Settings ▸ Clear Tips resets News's prompts (`resetNewsPrompts`). A debug build launched with
    `TG_NEWS_RESET_SETTINGS=1` resets them too, puts Added's sources back and then turns For you's translation off with
    no exclusions; it runs when Added is first shown on that launch (`NewsAddedSources.start`).

- **The News Settings sheet** (`NewsSettingsScreen`, slice 4; its rules are `NewsSettingsSheet.swift` in
  NewsFeedSupport, tested). The gear at the header's leading end (`NewsHeaderView.updateButtons`' `leftButton`,
  `Camera/Settings`, shown while `isNewsFeedEnabled`) is a circle of the switch's size as far in from its edge, so the
  centred island keeps 10 pt from both with no change to `newsHeaderGeometry` (tested); on iPhone Duo both go into the
  side column, the gear first, or both stay in the row when the column is too short for two (neither overflows), which
  the island's geometry asks `sideColumnItemsLayout` about. The sheet is a `ResizableSheetComponent` pushed as `.flatModal`: a modal container takes
  the focus, so News' reads end while it is open; the pickers are pushed over it. **It is pushed only once the device's
  values it shows are read** (`newsSettingsSheetData`, a few milliseconds; another tap meanwhile does nothing): the sheet
  slides in by the height of its first layout (`ResizableSheetComponent.animateIn`), and pushed first it laid out with
  no sections, sliding in from about 100 pt below its place, mid-screen (the user's report, 2026-12-05). What arrives
  once it shows (the first Hidden Channels page, interests or settings fetched) grows it on a spring.
  - **Sections show once their values are read**, never on the defaults: Interests (the cached categories as
    `NewsChipComponent`s; the sheet fetches them as it opens, since only For you's first showing does otherwise), Show in
    Added ("Archived Channels", on = `!excludeArchive`, then a toggle per folder News offers or selected,
    `newsSettingsFolderRows`: on = in `filterIds`; every toggle off is `[]`, every channel, the user's rule, and
    a deleted folder's id leaves the list with the first folder toggled), Translation ("Translate Posts", on = a target;
    turned on it takes the saved target, else the prompt's language, `newsDefaultTranslationTarget`, keeping the list;
    Translate To and Do Not Translate, the codes joined, only while on), Hidden Channels. The device's channel counts are the
    subtitles ("N channels"). The settings are fetched as it opens only when none are cached.
  - **A row shows the saved value** (the cache, followed while the sheet is open) until the user changes that section
    there (`NewsSettingsField`); a chip selection picked in a feed and not saved yet is not shown.
  - **Saving.** Every way out (the X, a tap outside, a swipe) runs one close, which hands News the sections the user
    changed that differ from the cache as it is then (`newsSettingsChanges`, lists as sets) and the cached settings.
    Each goes by its own call (`NewsScreenNode.saveSettings`): the interests (`setInterestCategories`, which fails when
    the server refuses them, through For you's binding, which drops its chips' pending selection; each such save runs
    to its end apart from the chips' saves, so a chip tapped right after the close cannot cut it short and lose the
    toast); the sources whole
    through `NewsAddedSources`' queue (after a prompt's save still out; a change reloads Added once it was shown); then
    the translation (`setForYouTranslation`: the target, nil off, and the list only when it changed), after the sources'
    answer because each answer is stored whole. "Settings saved" (`.info`) shows only once every call went through, the
    generic error toast otherwise, and nothing when nothing changed (`newsSettingsSaveOutcome`). A choice saved there
    answers the feed's prompt asking it: the archive's flag the archive question, the folders the folders block, the
    translation the Translate prompt (their notices).
  - **Hidden Channels** (`NewsHiddenChannelsList`): the first page (offset "", 50) as the sheet opens, the next with the
    previous `next_offset` once the content's end is within 400 pt of the visible area's bottom, checked on every scroll
    and layout (rows Unhide took out load more), one at a time; a failed page is asked again only from the user's scroll.
    Rows: avatar, name and subscribers (`EngineFeedHiddenChannel.subscriberCount`, the answer's `participants_count`; no
    subtitle without one) and an Unhide pill, a `ListActionItemComponent` with an interactive custom accessory
    (`PeerListItemComponent` hosts its accessory with interaction off). **Unhide acts at once**: the row leaves and the
    count drops (the section goes with the last row); a failure puts the row back where it was, with the generic error
    toast. The current For you still hides a channel hidden on this screen (the rule above); the next feed is the
    server's.

## Sponsored posts (2026-11-27; the server's since layer 236, 2026-11-30)

For you and Added show sponsored posts as post rows (`NewsFeedAd`, `newsAdItem`): a message with an `AdMessageAttribute`
whose author is the sponsor. Each feed asks `feed.getSponsoredMessages` (For you with `for_you`, Added without) through
its `FeedSponsoredMessagesContext` (TelegramCore, `TelegramEngine/Feed/`), and its binding places the answer's ads through
a `NewsFeedAdsModel` (design: `docs/superpowers/specs/2026-11-30-news-feed-ads-layer-236-design.md`).

- **The context** is held with its feed: nothing is published or asked for until that feed is first shown, so News
  built beside the selected tab sends nothing and places no stale ads. The release publishes the feed's last answer if it is
  under 5 minutes old (the item cache, `FeedCacheKind.sponsoredMessages`), then asks the server; one request at a time
  (a refresh while one is in flight does nothing); a failed request publishes no ads. The answer is parsed by the channel
  ads' parser (`sponsoredMessageEntries`), and each ad becomes a post of its sponsor (`toFeedMessage(index:)`: the ad's
  `photo` as the sponsor's picture, its `media` as the post's, one id per ad of an answer).
- **When a feed asks**: For you at a fresh feed (an open's or the pill's), a pull and Reload Feed; Added at a pull, Reload Feed and a jump to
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
  `open_post` (the row's tap, a tap on a compact row's chat preview), `forward` with kind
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
