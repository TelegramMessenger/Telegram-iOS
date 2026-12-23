# M6b report: the outbox

The M6b addendum (`../2026-11-01-lean-sync-core-m6.md`, A1-A6, approved 2026-11-01) is done: the outbox machine runs the
operation-log loops on the core path, with its world, safety and liveness, and the truth server judges the outbox on
both paths. The ledger (`ledger.md`) has each step's evidence.

1. **The machine** (`SyncCore/Outbox/`): the addendum's per-tag table as Lean data (key, coalescing, cancel, delay,
   merge, background); one request per slot, at most three at once, the oldest ready first, background tags only when
   nothing else waits; coalescing in memory (the store keeps every entry until a commit names it); transient failures
   back off and free the slot; a definite answer commits a logged rejection.
2. **The proofs** (`Proofs/Outbox/`, about 2,500 lines, standard axioms, nothing trailing): `no_lost_change` (every
   local change is stored, reflected by the server, or definitely rejected) rests on the host's record of each answer,
   whatever the machine does; liveness: from any reachable world, every slot ends synced, with no extra hypothesis.
3. **The core path** (`SyncCoreOutboxExecutors.swift`): the operation-log loops through the machine; a commit removes
   exactly what its request carried.
4. **Both paths, by the owner's rulings, each RED first:**
   - Pinned chats: a server list keeps a queued local change and re-bases it ("Keep local, re-base").
   - Drafts: newer wins ("Newer wins").
   - Grouped peers (old path): the archive loop sends its batches one at a time, in log order ("Fix old path").
   - P1: a channel reset filters its top messages through the recent deletions and edits.
   - P2: a local clear records the whole range 1...top as deleted, so a fill in flight writes nothing under it.
   - P3: no fetch stores a message whose deletion, or whole-chat clear, is queued, until a definite refusal drops the
     entry ("Fills skip queued deletes"; the clear part "Keep it").
   - P4 and seed 165: a chat-list page keeps the stored folder of a chat whose archive move is queued, or whose folder
     changed after the page was requested ("Keep local folder", "Skip folders changed since request"; an in-memory
     per-chat mark in Postbox).
   - P5: a stored message on the record of recent deletions still validates.
5. **The harness:** the outbox in the truth server and the model diff; the oracle judges pins as the three-way merge
   makes them (owner: "prefer correctness"); a failing report prints the outbox's changes by clock, the refusals and the
   server's copies; both suites' bazel timeout raised to eternal (the flip test alone takes 9 minutes).
6. **Gate** (final at 8417e8b294): green: truth 300/300 and 100/100 on both paths, both suites 1120 tests, PostboxTests
   251, model diff, world runs, debug build, flips 1-200 on both.
7. **Simulator** (F2DEBEEA): the core path launches, ends its chain and renders the chat list (pins, the archive, a
   draft). No outbox change could be driven there (no UI tools in this session). Override Off, checked; shut down.
8. **Open:**
   - The core's size budget at 832 KiB (783 KiB measured), under the standing instruction.
   - The SwiftPM copy not regenerated.
   - P1-P4's intermediate commits were not built one by one (a spare worktree needs every submodule); the final tree
     contains them all and passed.
   - Pushes are not counted as "told", so drafts made elsewhere are never judged; folders, stories, stickers and pinned
     saved chats are not in the truth server.
   - M6 not pushed or merged.
