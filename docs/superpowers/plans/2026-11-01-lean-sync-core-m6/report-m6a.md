# M6a report: read state (and M6's Part 0)

The plan (`../2026-11-01-lean-sync-core-m6.md`, approved 2026-11-01 with O-6 and R-6 in decision 0): Part 0 on both
paths and M6a, the read-state machine on the core path, are done. M6b (the outbox machine) is next, after its addendum.
The ledger (`ledger.md`) has each step's evidence.

1. **Part 0, both paths, each RED first:**
   - Read state: a failed push is retried with the account's backoff until the server has the mark (R-1); no writer
     overwrites a local mark ahead of the server's, and the reconcile is no longer erased (R-2, R-3); the manager's
     retries back off (R-4); validation backs off, ends on a definite answer and for a missing peer (R-5); thread,
     topic and saved-dialog reads are persisted and pushed until the server has them (R-6).
   - Outbox: "mark all read" of reactions and poll votes keeps other threads' entries (O-1); the pinned saved chats' sync
     backs off instead of hanging (O-2); the stories loops start an entry only if it is not running (O-3); chat
     folders move their stored base only with calls that succeeded (O-4); a failed sticker-pack fetch keeps the stored
     items (O-5); every operation-log loop retries a transient error and drops an entry only on a definite answer,
     logged (O-6).
2. **The machine** (`SyncCore/ReadState/`): a slot per chat or thread, push or validate, at most three at once, the
   most recently changed first; a validate that finds the server behind pushes; backoff that frees the slot; a definite
   answer ends the slot.
3. **The proofs** (`Proofs/ReadState/`, about 3,300 lines, standard axioms, nothing trailing): no step lowers a local or
   a server read mark; a commit over a newer local mark writes nothing; a local mark ahead of the server always has its
   push stored; from any reachable world every slot ends with the server at or past its local mark (no extra
   hypothesis).
4. **The core path** (`SyncCoreReadStateExecutors.swift`): pushes and validations sent once (the machine retries); the
   commit guarded by the store's local mark, writing from the host's own record of the answer.
5. **Found by the read-state truth sessions and fixed (both paths):**
   - Postbox let an older incoming read lower the local mark when the top message was outgoing (owner: "never lower").
   - A topic's record write (the channel's topic reset, pages, resolves, chat-list pages, the account reset) lowered a
     local topic read ahead of the server's; a local forum read marked topics read past the read (owner: "Fix both").
   - The oracle flags a lost read only over a message the server still has unread, for chats and topics (owner:
     "prefer correctness").
6. **Gate** (final-1101-1550): green: truth 300/300 and 100/100 on both paths, both suites 1097 tests, PostboxTests
   249, model diff, world runs, debug build, flips 1-200 on both.
7. **Simulator** (F2DEBEEA): the core path launches and opens chats and comment threads as before; no read push could be
   exercised there (an anchored open marks nothing read on either path, and the UI cannot be driven in this session).
   Covered by the host tests and the truth sessions. Override Off, checked; shut down.
8. **Open:** the core's size budget at 768 KiB (730 KiB measured, the standing instruction); the SwiftPM copy not
   regenerated; secret chats' read push errors stay as they were on the old path; the saved stickers / GIFs / recents
   `.sync` pulls still retry definite answers (M6b); M6 not pushed.
