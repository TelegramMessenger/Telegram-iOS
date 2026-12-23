# News post preview: text selection and scrolling (2026-11-30)

## Intent

A long press on an expanded post (and on any sponsored post) opens a context menu whose preview is the post on a card
(`NewsPostPreviewController`, the design of 2026-11-27). Today that card is a still picture: the post is laid out
whole, clipped to the room above the menu with a 42 pt fade of the card's colour, and the card takes no touches.

The user wants (2026-11-30) to **select text in the card**, as in a chat message's context menu, and to **scroll the
card** when the post is taller than the room it has. Taken as the why (the user's playback accepted, the why not
corrected): reading a long post and taking a piece of it without leaving the feed.

## Goals

- The card scrolls vertically when the post is taller than the card; it stays as tall as it is today (the room above
  the menu, `NewsScreen.previewCardMaxHeight`).
- Text in the card can be selected as in a chat's message menu: hold a word 0.3 s to select it, drag the knobs, and the
  selection's menu offers Copy, Select All, Translate, Share and Look Up. **Share works on a partial selection too**
  (the user's answer, 2026-11-30): the share screen gets the selected text.
- **Reading in the card counts toward the post's read** (the user's answer, 2026-11-30): while the card is open, the
  post's read is the card's, as `whole`, and scrolling and selecting in it are the read's input.
- Copy and Share follow the message's copy protection, as in chats (`message.isCopyProtected()`).
- Sponsored posts' cards behave the same (their card is the same controller).

## Non-goals

- No Quote in the selection menu: it replies in a chat, and the feed has no composer.
- Nothing else in the card acts: links, mentions, photos and videos, the gallery, Show more, inline buttons, reply
  headers, spoilers' taps. A tap on the card does nothing but clear a selection.
- The compact row's preview (the channel's chat at the post) is unchanged.
- The menu's own actions are not hidden while text is selected (chats do not hide theirs either: the
  `updateDistractionFreeMode` hook exists but nothing sets it).
- No feed event for the selection's Copy, Share or Translate: no `EngineFeedAction` fits a piece of text, and a new one
  needs the server first (the builder's call, told to the user). Opening the card sends no `expand` either: it is a
  preview, not the user's Show more.

## Anti-goals

- The card must not navigate anywhere under the open menu (a link or a photo opening from a touch meant to scroll or
  select).
- The long press that opens the menu must not also start a selection or a scroll: the menu's own drag (from the press
  into its actions) keeps working as today.
- A scroll must not turn into a selection: a drag that lasts longer than 0.3 s on text scrolls, it does not select.
- A short post (shorter than the card) behaves exactly as today apart from selection: no scroll bounce feel that moves
  the post.

## Constraints

- The card is a `.controller` context-menu source (`NewsPostPreviewContentSource`). The menu passes touches into a
  controller preview only with `passthroughTouches` (`ContextControllerExtractedPresentationNode.ControllerContentNode
  .hitTest`, `ContextControllerImpl`'s hit test); the compact preview already uses it and scrolls.
- The card hosts the chat's real bubble (`SharedAccountContext.makeChatMessageFeedItem`, `ChatMessageFeedItemActions`).
  The bubble's text content nodes create their selection (`TextSelectionNode`) in
  `updateIsExtractedToContextPreview(true)` (`ChatMessageTextBubbleContentNode.swift:1649`; rich messages likewise),
  which needs, from the item's `ChatControllerInteraction`: `chatControllerNode()` (the root view for the selection
  menu), `presentGlobalOverlayController` (the selection menu above the context menu) and `performTextSelectionAction`.
  The feed's interaction stubs all three today (`SharedAccountContext.swift:2916`, `:2967`).
- `TextSelectionGestureRecognizer` (0.3 s hold) sits on the selection view, which hit-tests to itself over the whole
  text and its knobs; it scrolls an enclosing scroll view while a knob is dragged (`enableAutomaticScrolling`) and
  cancels the scroll's gesture when a knob is grabbed. A pan that recognizes fails it (it grants no simultaneity), so a
  scroll does not become a selection.
- The bubble keeps its own gesture recognizers (the item view's tap / long tap): with touches reaching the card they
  would see touches over the text too.
- The chat's actions are the reference for Copy, Share, Look Up and Translate (`ChatControllerImpl`'s
  `performTextSelectionAction`, `ChatController.swift:4656`).
- iOS 26 draws automatic edge effects on a scroll view under glass; News's helper scroll views hide them
  (`NewsHorizontalStripView`).

## Approaches

Chosen by the user (2026-11-30): **A**.

- **A. The chat's own selection in a scrolling card.** The card's post sits in a scroll view, the menu passes touches
  to it, and the bubble in the card turns on the same text selection a message gets in its chat menu, with the feed's
  interaction hooks wired. Formatting, custom emoji and quotes stay the card's.
- B. A real chat preview (the compact row's): scrolls already, but shows the chat around the post, not the card;
  unclear whether a chat preview allows selection.
- C. A plain-text view with the system's selection over the post's text: loses custom emoji, quotes and the bubble's
  look; the card would no longer match the row it grew from.

## The design

### Scrolling

- `NewsPostPreviewNode` puts the post's view in a vertical `UIScrollView` filling the card; its content height is the
  card's measured height (`contentHeight(width:)`). The card's height is unchanged:
  `min(contentHeight, maxHeight)`.
- A post that fits does not scroll (`alwaysBounceVertical` off) and shows no fade.
- The bottom fade (42 pt of the card's colour) shows while there is more below and fades out over the last 42 pt of
  the scroll; no top fade.
- The scroll view hides UIKit's automatic edge effects (iOS 26) and shows the standard vertical indicator.
- The card's source passes touches (`passthroughTouches: true` for the card's `NewsPostPreviewContentSource` in
  `NewsScreen.openPostMenu` and `openAdMenu`).

### What the card answers

The card's hit test lets through only two things: the selection's view (`TextSelectionNodeView`, the text and the
knobs) and the scroll view. Every other view in the post is never the hit view. The bubble's own recognizers must not
act: the card's bubble gets no-op actions (`ChatMessageFeedItemActions` whose `openUrl`, `openMessage`, `openPeer`,
`openInstantPage`, `navigateToMessage` do nothing), and the bubble's tap / long-tap recognizers must neither act nor
hold back the selection's 0.3 s hold (the builder verifies on the simulator; if they do, the card turns them off for the
preview's bubble).

### Selection

- When the card appears, its bubble's content nodes are told they are in a context preview
  (`updateIsExtractedToContextPreview(true)`), which creates their `TextSelectionNode`. How the card reaches them
  (a method on `ChatMessageItemView`, or through the bubble's `mainContextSourceNode`) is the builder's.
- `ChatMessageFeedItemActions` gains what the selection needs (names the builder's):
  - the root view the selection menu converts into (the card's view, or the window);
  - presenting the selection menu above the context menu (a global overlay, as chats do);
  - the selection's actions: Copy (`storeAttributedTextInPasteboard`), Share (the share screen with the text), Look
    Up (`UIReferenceLibraryViewController`), Translate (the chat's translate screen with the text and its entities).
- `TextSelectionNode` settings in the card: `enableQuote = false`; `enableCopy` and `enableShare` follow copy
  protection as in chats; `enableShareForPartialSelection = true` (as `BrowserInstantPageContent` sets it), so a part
  of the text can be shared; `enableTranslate` on. Share and Translate close the context menu first, as chats do for
  Share.
- Spoilers: a selection over a hidden spoiler reveals it, as in chats (the text node already does this).

### Reads

Today, with the menu open, the row underneath keeps its read: News is not covered by a context menu, the row's role
stays (`cut` for a cut post although the card shows the whole text), and nothing in the card is the read's input, so
the read stops gaining active time 15 s after the long press (`MessageReadMetricsTracker`).

- While the card is open, the list the row belongs to (For you, Added or search: its `NewsReadMetrics`) reads the card
  instead of its rows: one entry, for the card's post, from a pure function in NewsFeedSupport (beside
  `newsReadMetricsEntries`) taking the post's message id, the card's content height (the post's height), the card's
  height (the viewport) and its scroll offset (the visible range), and the post's recommendation, with role `whole`.
  The rows under the menu are not in view.
- The card's scroll, a hold that starts a selection and a knob's drag report user activity to that read
  (`reportUserActivity`).
- The tracker keys a phase by its attribution, so the row's read (`card` or `cut`) ends when the card takes over and
  the card's (`whole`) begins, as a Show more's role change does today. When the menu closes, the list reads its rows
  again.
- A sponsored post's card reads nothing, as its row does (`readMetricsSubject` is nil for ads).
- `whole` is an existing role: nothing new for the server.

### News

- `NewsScreen.openPostMenu` / `openAdMenu`: the card's source passes touches; the selection's actions are performed
  by the screen (`NewsScreenNode` presents the share and translate screens and the toast for Copy, as for other
  actions).
- The News guide (`submodules/TelegramUI/Components/News/CLAUDE.md`, the menu paragraph under Compact / Expanded)
  records the scrolling card, the selection and what stays inert.

## Testing

- NewsFeedSupportTests: the card's read entry (role `whole`, the visible range from the scroll offset and the card's
  height, a post shorter than the card wholly visible, the recommendation carried).
- No unit test target covers the card itself. Verified on the simulator (the granted iPhone 18 Pro): a long post's
  card scrolls and its fade goes at the end; a short post's card does not scroll; holding a word selects it; Share on
  part of the text shares that part; the app log shows the card's read sent as `whole` when the menu closes; dragging the
  knobs past the card's edge scrolls it; Copy puts the text on the pasteboard; Share and Translate open their
  screens; a tap on a link, a photo or Show more in the card does nothing; the long press's drag into the menu's
  actions still selects an action; a drag on text longer than 0.3 s scrolls and does not select. Recorded frames for
  the scroll and the fade.

## Left to the builder

- How the card reaches the bubble's content nodes; the new `ChatMessageFeedItemActions` members' names and shape.
- Whether the bubble's recognizers need turning off in the card (verify first).
- The scroll indicator's insets.
