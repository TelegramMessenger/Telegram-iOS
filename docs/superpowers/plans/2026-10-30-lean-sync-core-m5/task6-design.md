# M5 Task 6: history fills on the core path, the design

The machine decides (Task 1): which hole is filled for whom and when (wants, one fill per key, the 20 s pause, the
backoff), the request's bounds, what an answer closes, the confirmation's plan, the commit. The host executes and guards
(Task 3's ruling: the commit is guarded by what the host observed itself). The old path stays byte-for-byte: everything
below is extracted from `fetchMessageHistoryHole` (`Holes.swift`) and called unchanged by it.

## Extractions (the old path calls them as today)

- `HistoryFillRequestKind`: the request-kind switch's facts per `(peer, peerInput, space)`: `getReplies`,
  `getSavedHistory`, `getHistory`, unread mentions / reactions / poll votes, tag search, reaction custom tag,
  `getRecentLocations`, or unavailable (today's `.never()`: the sub-peer missing, a tag the host cannot map).
- `historyFillOldBounds(kind, direction, count)`: today's per-kind bounds and `minMaxRange` (the old path only);
  `historyFillRequest(kind, bounds)`: the `Api.functions` call from bounds. The core path passes the machine's bounds
  (`getHistory`'s rule for every kind, H-e).
- `HistoryFillAnswer` (`parseHistoryFillAnswer`): the answer's store messages with the channel pts attribute, peers,
  the space-filtered ids, the server's count / offset / inexact, the topics.
- `historyFillFilledRange` (today's `filledRange` and strict indices from the answer): the core path computes it beside
  the machine's `closed` and commits only when the machine's range lies inside it (the host guard, Task 3).
- `storeHistoryFill(…, confirmation:)`: today's `store` (storeAndCloseHole, the follow-ups, the redraws) with
  `closedRange` and `filledRange` as parameters.

## The core path

- **Entries.** `ManagedMessageHistoryHoles` on the core path feeds wants instead of starting fills: each view entry
  becomes a core `Entry` (key: the peer, the thread, the space interned by the host per session; the direction, the
  count, the shape: `aroundInfers` for a direct no-thread everywhere Cloud fill, `sparseAround` for a thread, a sub-peer
  or a custom tag, `implicit` for live locations, `reconciles` from `historyFillReconciles`). The host keeps the shown
  entries by the core entry (M4's `shownChatListHoles`); an entry no view shows any more is unwanted. A preloader's and
  a thread's sources come in Task 8.
- **`send`.** The request built once, sent once (no `historyFillRequestRetryingTransientErrors`: the machine backs off),
  its error classified (transient: 5xx, flood; definite: the rest); an unavailable kind answers `unavailable`. The
  answer is parsed and boxed (`SyncCoreHistoryPageBox`: the parsed answer, `sentAt`, `answeredAt`, the key's gap epoch
  at sending, the entry, Swift's `filledRange`) and crosses as `.page(content: box, ids:, total:, offsetIdOffset:,
  inexact:)`; `messagesNotModified` crosses as a page without ids.
- **`readCandidates`.** Today's reconciliation candidates over the box's `filledRange`, with their versions, kept in
  the box; the ids inside the machine's range cross back.
- **`confirm`.** `confirmStoredMessages` once (Task 7), the confirmation kept in the box; the gone ids cross back.
- **`commit`.** Guarded in the write's own transaction: the key's gap epoch unchanged since sending (H-d: an account
  reset or a channel's too-long gap counted in its own transaction), the machine's range inside Swift's `filledRange`,
  and on a confirming chat every candidate inside the range confirmed. A guard that fails writes nothing (`guarded`); an
  answer too old to store writes only its confirmation (`stale`); otherwise `storeHistoryFill` with the machine's range
  (`applied`).

## Gates

- Extraction: the old path's suites green unchanged (`HistoryFill*Tests`, `ManagedHistoryHoles*Tests`, the confirmation
  tests, the truth server on the old path).
- Core path: `TelegramCoreTestsLeanSyncCore` with the core's history executors on; Swift tests of the guards.
