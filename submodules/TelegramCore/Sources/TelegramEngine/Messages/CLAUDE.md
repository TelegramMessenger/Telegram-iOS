# TelegramEngine/Messages — agent notes

How a history fill stores, forum fills, skeletons and the News feed open: `../../State/CLAUDE.md`.

## Opening a post's comments (one round trip)

A channel post's comments, a `?comment=` link and a group reply thread each open after one round trip.

- **`getReplies` goes out beside `getDiscussionMessage`, not after it.** `messages.getReplies(peer: channel, msg_id:
  post)` answers with the discussion group's comments (`.threadFromChannel`); a group thread is requested by its own
  id.
  - `replyThreadOpenPlan` decides what to send from the head's stored `ReplyThreadMessageAttribute`. The anchor is the
    link's comment, else `read_max_id`, else the oldest 40.
  - `replyThreadReconcile` keeps the fill only when `getDiscussionMessage` names the same thread and anchor; otherwise
    the sequential fill runs, cache first.
  - "Same thread" differs by target (`replyThreadFillMatchesServerThread`). A post's fill matches unless its comments
    name another thread. A group thread's fill matches only when the thread the client chose is the server's: an empty
    answer names no thread, and a `.direct` fill has already closed holes on the thread it asked for, so treating an
    empty answer as a match closes every hole of the real thread on disk.
  - Both are pure and tested (`ReplyThreadOpenPlanTests`).
- **On the core path (`usesLeanSyncCore`) the opener's fill is the history machine's** (M5b's decision 2,
  `docs/state-sync.md`): its fill an `opener` want awaited through `fillOpenerHole`, its closes the machine's guarded
  commit, `getDiscussionMessage` retried on transient errors. The machine keys a fill by group and thread, so the fill
  goes beside `getDiscussionMessage` only when both are known locally (`replyThreadCorePlan`, I-4), as a `.groupThread`
  fill of that thread; a cold open is `.sequential`. A parallel fill that ends for good on the server's thread and anchor
  ends the open as not available, as the sequential one does, rather than ask the same entry again after its pause.
  A comment link to an uncached post is always `.sequential` there (no stored reply info, so no thread), and its post
  fetch still goes in the first turn (M-1): the chat's preload (`preloadReplyThreadInfo`) waits for the post before the
  push, so fetching it after the opener cost a round trip. A reopen at the same anchor does not wait out the machine's
  20 s pause of the last opener fill's entry: a new opener want ends it (M-2).
  What follows here about the `.threadFromChannel` fill and the opener's own closes is the old path.
- **An open thread's view takes its holes from the store, as they change** (both paths). The view's holes are
  `ReplyThreadHistoryContextImpl`'s `state.holeIndices`, kept by `ReplyThreadHoleTracker` (apart from the context so the
  truth server's thread views run it): every change of the thread's stored holes or newest message
  (`PostboxViewKey.messageHistoryThreadHoles`) gives them again, up to the thread's newest comment known (the open's
  `maxMessage`, or a newer one stored since), the opener's filled holes left out while the store still holds them. So a
  hole the machine or a fill closed leaves the view at once (F-2: it stayed and was asked again every 20 s), and a
  comment stored out of order above missing ones, holed below by its store (rule 31), waits for the fill instead of
  standing beside the last one loaded. Tests: `ReplyThreadHoleTrackerTests`, the truth server's `TruthThreadView`.
- **The view's first poll asks the thread nothing again.** A discussion group the account is not in has no anchor, so
  its first poll's too-long answer holes every space from 1. The opener's fill raised the thread's fill mark to its
  page's newest comment (`raiseHistoryThreadFillMark`), so the thread's hole starts above it, above what the view
  takes (`ReplyThreadHoleTracker`'s clip at the newest comment known): no second `getReplies`
  (`testATooLongAnswerAfterTheOpenersFillAsksTheThreadNothingAgain`).
- **A `.threadFromChannel` fill cannot close its own holes**, because it does not know the thread id. The opener
  removes its full `removedIndices` on the server's thread, exactly what a `.direct` fill of the same answer closes.
  Those indices are `IndexSet` ranges, half-open: a close runs to `upperBound - 1` (`replyThreadCloseFilledHoles`;
  closing to `upperBound` closed the next comment's hole unloaded, M5b's decision 0, T-1).
- **A cached reopen sends `getDiscussionMessage` alone.** The cache probe needs the post's thread id. It takes it from a
  cached comment (the anchor or the newest), else from the group's copy of the post, found by the post's date and its
  `SourceReferenceMessageAttribute` (`cachedDiscussionThreadId`). Keep the second lookup: a long thread opened at its
  oldest end has neither comment cached, and without it every later reopen sends an extra `getReplies`.
- **`getDiscussionMessage` is sent before the probe runs.** The probe runs beside it and only decides whether
  `getReplies` goes out too.
- **The fill's `pts` is the group's**, so `ChannelMessageStateVersionAttribute` is stamped as for `.direct`.
- **The thread context's own `getDiscussionMessage` is skipped** within 30 s of the opener's
  (`RecentDiscussionMessageFetches`); both returned the same read state in every case measured.
- **A comment link fetches its thread once.** The resolver fills around the linked comment and hands the thread to
  `openMessageReplies(resolvedThread:)`, which only preloads. A post that is not cached is fetched in the same turn.
  Its page above a thread loaded to its top earlier is stored with the comments between them holed in the thread
  (Postbox's `.Fill` below its page), so the view asks for them once instead of showing the page beside the last
  comment loaded (`testACommentLinksPageAboveUnseenCommentsIsNeverShownBesideTheLastLoaded`).
- **Debug builds have three measurement aids:**
  - `-resetCommentsCache <username/post,…>` clears those posts' discussion groups at launch.
    `-resetCommentsCacheDropPosts` also drops the posts and leaves a hole in their place; without the hole the channel
    reads the post as never having existed.
  - `-debugOpenUrl <url>` opens a link through the universal-link path.
  - The `ReplyThreadOpen` log tag times each step. The `[MT] … add request` lines show what reached the wire.

## A chat list window over a hole (`EngineChatList`)

Postbox samples a chat list window from its top down to its first hole, so a window's entries are that hole (its lowest
entry) and the chats above it. A window at the top of the list (`laterIndex == nil`) shows those chats and is loading
only when it has none (a hole at the very top: a fresh store, the archive after a reset); a top page shorter than the
screen's 50-entry window (a first launch's 46 chats for `limit: 50`) shows at its write, not after the next page fills
the hole below it. The account reset's hole sits at its page's lowest chat's own index, so that one chat shows with the
next page. Any other window shows the chats below its first hole, as before. Tests: `ChatListShortFirstPageTests`
(`Tests/StateSync`, both paths).

## Marking a whole chat read from the chat list

The swipe, "Mark as Read" and reading a folder read up to the **server's** newest message, not the newest stored one
(`_internal_readPeerHistoryToTopInteractively`). The read state keeps the dialog's `top_message` as `maxKnownId`, and its
count includes that message even when this device never stored it; a read short of it leaves it unread on the server,
which answers with `still_unread_count` (or the validation the push runs) and the chat comes back unread (issue #98).
Postbox clears the count for such a read: an interactive read past the newest stored message and at or past
`maxKnownId` reads every counted message (`MessageHistoryReadStateTable.applyIncomingMaxReadId`); tests in
`Tests/StateSync/ChatListMarkReadTests.swift` and Postbox's `MessageHistoryReadStateTableTests`.
