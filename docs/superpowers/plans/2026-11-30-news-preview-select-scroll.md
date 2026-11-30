# News post preview: text selection and scrolling Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** The expanded post's long-press card scrolls when the post is taller than it, its text can be selected as in a
chat's message menu, and reading in it counts as the post's `whole` read.

**Architecture:** The card's post goes into a scroll view and the menu passes touches to the card, whose hit test lets
through only the selection's view and the scroll view. The feed's chat bubble gains the hooks its text selection needs
(`ChatMessageFeedItemActions.textSelection`) and a switch that turns that selection on outside a context menu. While
the card is open, its list's `NewsReadMetrics` reads the card instead of its rows.

**Tech Stack:** Swift, AsyncDisplayKit, ComponentFlow, ContextUI, Bazel (`Make.py`).

**Spec:** `docs/superpowers/specs/2026-11-30-news-preview-select-scroll-design.md`

## Global Constraints

- Nothing in the card acts but the scroll and the selection: links, media, the gallery, Show more, inline buttons,
  reply headers. The long press's drag into the menu's actions works as today.
- Selection menu: Copy, Select All, Translate, Share (also for a partial selection), Look Up; no Quote. Copy and Share
  follow the message's copy protection as in chats.
- No new feed event; no `expand` for the card. The card's read is role `whole`; ads' cards read nothing.
- The card keeps today's height (`min(contentHeight, maxHeight)`); the 42 pt fade of the card's colour shows only while
  more is below; the scroll view hides UIKit's automatic edge effects (iOS 26).
- Chats, the compact preview and every other `ChatMessageFeedItemActions` client behave exactly as before
  (`textSelection` is nil for them).
- AccountContext must not import TextSelectionNode: the feed's selection action is an AccountContext enum.
- Build: `Make.py build --continueOnError` (root `CLAUDE.md`); tests: `Make.py test --target
  //submodules/TelegramUI/Components/News/NewsFeedSupport:NewsFeedSupportTests`.

## Review Focus

- A drag on text held longer than 0.3 s before it moves: it must scroll, not select (checked on the simulator, Task 4).
- The bubble's own tap recognizer on a link inside a selection: must not open the link (Task 4 on the simulator; the
  card's actions are no-ops as a second line).
- A selection whose knob is dragged past the card's bottom: the card scrolls and the selection follows (Task 4).
- The menu closing while a selection's own menu is up: the selection's menu goes with it, nothing left floating (Task 4).
- A relayout of the card's bubble (a spoiler revealed by the selection, `requestUpdate`): the selection stays available
  (Task 3's apply-path rule; Task 4 on the simulator).

---

### Task 1: The card's read entry

**Files:**
- Modify: `submodules/TelegramUI/Components/News/NewsFeedSupport/Sources/NewsFeedAnalytics.swift`
- Test: `submodules/TelegramUI/Components/News/NewsFeedSupport/Tests/NewsFeedAnalyticsTests.swift` (create if missing)

**Interfaces:**
- Produces:
  ```swift
  public struct NewsPreviewRead: Equatable {
      public let messageId: EngineMessage.Id    // the row's read subject's message id
      public let contentHeight: CGFloat         // the post's height in the card
      public let cardHeight: CGFloat            // the card's visible height
      public let scrollOffset: CGFloat          // the card's content offset
      public init(messageId: EngineMessage.Id, contentHeight: CGFloat, cardHeight: CGFloat, scrollOffset: CGFloat)
  }
  public func newsPreviewReadMetricsEntry(_ read: NewsPreviewRead, recommendation: EngineFeedRecommendation?) -> MessageReadMetricsTracker.VisibleMessageEntry
  ```
  Visible range `[clamp(offset, 0, contentHeight), min(offset + cardHeight, contentHeight)]`, `postHeightPx =
  contentHeight`, `viewportHeightPx = cardHeight`, attribution `EngineFeedAttribution(recommendation: recommendation ??
  EngineFeedRecommendation(messageId:id:nil,rank:0), role: .whole)` (as `newsReadMetricsEntries` builds its fallback).

- [ ] **Step 1: Write the failing tests:**
  - `testACardReadIsWhole`: `role == .whole`, `postHeightPx == 900`, `viewportHeightPx == 400` for content 900, card
    400, offset 0; visible `0..<400`.
  - `testTheVisibleRangeFollowsTheScroll`: offset 300 → visible `300..<700`; offset 600 → `600..<900`; a bounce past
    the top (offset −20) → `0..<380`.
  - `testAShortPostIsWhollyVisible`: content 250, card 250, offset 0 → `0..<250`.
  - `testTheRecommendationIsCarried`: a recommendation with id 7, rank 3 → the attribution's; nil → rank 0, no id.
- [ ] **Step 2: Run** the NewsFeedSupport tests. Expected: FAIL to compile (`NewsPreviewRead` undefined).
- [ ] **Step 3: Implement** the struct and the function.
- [ ] **Step 4: Run** them. Expected: PASS, the four tests listed in `test.log`.
- [ ] **Step 5: Commit** `git commit -m "News: the post card's read entry"`.

### Task 2: The feed bubble's text selection hooks

**Files:**
- Modify: `submodules/AccountContext/Sources/AccountContext.swift` (`ChatMessageFeedItemActions`)
- Modify: `submodules/TelegramUI/Sources/SharedAccountContext.swift` (`makeChatMessageFeedItem`, ~2812–2970)
- Modify: `submodules/TelegramUI/Components/Chat/ChatMessageItemView/Sources/ChatMessageItemView.swift`
- Modify: `submodules/TelegramUI/Components/Chat/ChatMessageBubbleItemNode/Sources/ChatMessageBubbleItemNode.swift`
- Modify: `submodules/TelegramUI/Components/Chat/ChatMessageTextBubbleContentNode/Sources/ChatMessageTextBubbleContentNode.swift`
  (~1649) and the rich message's content node's selection setup (`ChatMessageRichDataBubbleContentNode`): a feed
  bubble's selection (`item.associatedData.hostHandlesGestures`, set only for the feed's items) gets
  `enableQuote = false` and `enableShareForPartialSelection = true`

**Interfaces:**
- Produces (AccountContext):
  ```swift
  public enum ChatMessageFeedTextSelectionAction {
      case copy(NSAttributedString)
      case share(String)
      case lookUp(String)
      case speak(String)
      case translate(String, [MessageTextEntity], canCopy: Bool)
  }
  public final class ChatMessageFeedTextSelection {
      public let rootNode: () -> ASDisplayNode?                 // what the selection's menu converts into
      public let presentInGlobalOverlay: (ViewController, Any?) -> Void
      public let perform: (ChatMessageFeedTextSelectionAction) -> Void
      public init(rootNode:presentInGlobalOverlay:perform:)
  }
  // ChatMessageFeedItemActions: `public let textSelection: ChatMessageFeedTextSelection?`, init parameter defaulting to nil.
  ```
- Produces (ChatMessageItemView): `open func setTextSelectionAvailable(_ value: Bool)` (no-op); the bubble node overrides
  it: stores the flag, calls `updateIsExtractedToContextPreview(value)` on every content node, and its apply path passes
  `contextSourceNode.isExtractedToContextPreview || flag` where it passes the source's flag today (~5882), so a relayout
  keeps the selection. It does not touch the context source nodes (their mask modes stay).
- In `makeChatMessageFeedItem`, with `actions.textSelection` non-nil: `chatControllerNode` returns its `rootNode()`,
  `presentGlobalOverlayController` calls `presentInGlobalOverlay`, `performTextSelectionAction` maps
  `TextSelectionAction` → `ChatMessageFeedTextSelectionAction` (`.quote` ignored: never offered). With it nil, all three
  stay as today.

- [ ] **Step 1: Implement** the types, the item view method and the bubble override, and the wiring.
- [ ] **Step 2: Verify** BUILD → `Build completed successfully`; `git grep -n "ChatMessageFeedItemActions("` shows every
  existing call site compiling unchanged (the parameter defaults to nil).
- [ ] **Step 3: Commit** `git commit -m "Feed bubble: text selection hooks"`.

### Task 3: The scrolling, selectable card

**Files:**
- Modify: `submodules/TelegramUI/Components/News/NewsScreen/Sources/NewsPostPreview.swift`
- Modify: `submodules/TelegramUI/Components/News/NewsFeedComponents/Sources/NewsExpandedPostContentView.swift`
  (`NewsFeedPostExpandedContent` gains `textSelection: ChatMessageFeedTextSelection?`, passed into the slot's
  `ChatMessageFeedItemActions`; when non-nil, each slot's item view gets `setTextSelectionAvailable(true)` once laid out)
- Modify: `submodules/TelegramUI/Components/News/NewsScreen/Sources/NewsScreenNode.swift` (`previewCard`: the card's
  `textSelection`, its actions performed by the screen)
- Modify: `submodules/TelegramUI/Components/News/NewsScreen/Sources/NewsScreen.swift` (`openPostMenu`, `openAdMenu`:
  `passthroughTouches: true` for the card)

**Interfaces:**
- Consumes: Task 2's `ChatMessageFeedTextSelection`, `ChatMessageFeedTextSelectionAction`.
- Produces (`NewsPostPreviewController`): `var onScroll: ((NewsPreviewGeometry) -> Void)?` and
  `var onUserActivity: (() -> Void)?`, where `NewsPreviewGeometry` is `(contentHeight: CGFloat, cardHeight: CGFloat,
  scrollOffset: CGFloat)`; `onScroll` fires once laid out and on every scroll; `onUserActivity` on a drag, a selection
  beginning and a knob's drag.

- [ ] **Step 1: The card.** `NewsPostPreviewNode`: the post in a `UIScrollView` (content height `contentHeight`,
  `alwaysBounceVertical` off, automatic edge effects hidden), the fade's alpha from the distance to the end (1 while ≥
  42 pt remain, 0 at the end); `hitTest` returns a `TextSelectionNodeView` it finds under the point, else the scroll
  view, else nil.
- [ ] **Step 2: Selection.** `previewCard`'s content gets a `ChatMessageFeedTextSelection`: `rootNode` the card's node;
  `presentInGlobalOverlay` the screen's `presentInGlobalOverlay`; `perform`: copy →
  `storeAttributedTextInPasteboard` and the copy toast; share → the menu dismissed, then the share screen with the
  text (`ShareControllerParams(subject: .text)`); look up → `UIReferenceLibraryViewController` as chats; speak → as
  chats (`speakText`); translate → the menu dismissed, then `presentTranslateScreen` (TranslateUI) with the text,
  entities and `canCopy`. (No Quote and partial Share come from Task 2's content-node rule.)
- [ ] **Step 3: Verify** BUILD → `Build completed successfully`.
- [ ] **Step 4: Commit** `git commit -m "News: the post card scrolls and its text can be selected"`.

### Task 4: The card's read, docs, and the simulator check

**Files:**
- Modify: `submodules/TelegramUI/Components/News/NewsScreen/Sources/NewsReadMetrics.swift`
  (`func setPreview(_ read: NewsPreviewRead?)`; while non-nil, `update()` sends `[newsPreviewReadMetricsEntry(read,
  recommendation: self.recommendation(read.messageId))]` instead of the rows' entries)
- Modify: `NewsScreen.swift` / `NewsScreenNode.swift` (opening a card for a row: that row's list's `readMetrics`
  takes the card's geometry from `onScroll`, `reportUserActivity` from `onUserActivity`; `setPreview(nil)` when the
  menu closes, where `contextMenuEnded` already runs; ads skip all of it)
- Modify: `submodules/TelegramUI/Components/News/CLAUDE.md` (the menu paragraph: the scrolling, selectable card, what
  stays inert, the card's `whole` read)

**Interfaces:**
- Consumes: Task 1's `NewsPreviewRead`, `newsPreviewReadMetricsEntry`; Task 3's `onScroll`, `onUserActivity`.

- [ ] **Step 1: Implement** the preview read and its wiring.
- [ ] **Step 2: Verify.** BUILD → `Build completed successfully`; NewsFeedSupportTests pass. On the granted simulator
  (`3A36B4F5-C2D0-41AA-8203-E46EA58CD43D`, whole-`.app` copy, md5 check), recording the card:
  - a long post's card scrolls; its fade is gone at the end; a short post's does not scroll;
  - holding a word selects it; dragging a knob past the bottom scrolls the card and extends the selection;
  - Copy puts the selection on the pasteboard; Share on a partial selection shares that part; Translate and Look Up
    open their screens;
  - a tap on a link, a photo or Show more does nothing; a drag held > 0.3 s on text scrolls and does not select;
  - the long press's drag into the menu's actions still picks an action;
  - closing the menu with a selection up leaves nothing floating;
  - the app log (`[ReadMetrics]` or the tracker's sends) shows the card's read as `whole` after the menu closes.
- [ ] **Step 3: Commit** `git commit -m "News: reading in the post card counts as the post's read"`.
