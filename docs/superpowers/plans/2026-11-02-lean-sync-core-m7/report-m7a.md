# M7a report: priorities

The plan (`../2026-11-02-lean-sync-core-m7.md`, approved 2026-11-02 with decision 3 rejected: no foreground poll) is done
for M7a, with the owner's follow-up rulings. The ledger (`ledger.md`) has each step's evidence. Core path only; the old
path is unchanged (its timeline matches the baseline).

1. **The policy:** every catch-up the existing triggers start (launch, `updatesTooLong`, a gap, a new session) holds
   background work (preload, resets of channels off the first page, background outbox tags, read-state validations)
   until `chatListCurrent` or 10 s after the chain began. A held want is kept and given back at release; running work
   runs on. Nothing polls on foreground (owner).
2. **`chatListCurrent`:** the chain has committed, no chat-list hole lies above the root list's 20th entry, and every
   first-page channel has no reset or poll owed or running. Channels the catch-up names too long count as first page
   until their reset commits (owner: "play it safe"; a stopgap until the server sends their top message id and date).
   The core path's "Updating..." title clears there; every other `isUpdating` consumer waits for idle as before.
3. **The machine and proofs** (`SyncCore/Priority/`, `Model/PriorityWorld.lean`, `Proofs/Priority/`): a held step sends
   a subset of the unheld step's requests and keeps every want; `chatListCurrent` is sound; release within the cap, then
   each domain's own liveness. Standard axioms, nothing trailing (AxiomCheck 9617 theorems). The hold is a `held`
   parameter of each machine's step, so every M3-M6 machine and theorem is unchanged (owner: "Accept").
4. **Owner's follow-up rulings, each RED first:** an open chat's revalidation is visible; a core that is never
   launched never holds; an outbox entry with a negative log index is given back at release; tests that reach the two
   reviewer fixes' collisions.
5. **Measurements** (truth timeline, 20 ms per answer, p50, baseline -> after): the server's first page at launch:
   core small 0.059 -> 0.060 s, core large 0.086 -> 0.085 s; `updatesTooLong`: small 0.089 -> 0.088 s, large
   0.118 -> 0.131 s in one run against the single baseline run; interleaved A/B against the baseline's host code shows HEAD 5 ms earlier (load noise, about +-15 ms between runs). No background request before `chatListCurrent`; the
   cap never fired. Fresh login: the first chat-list request goes 1 ms after getState with nothing held before it; top
   20 stored at 0.046 s (small) and 0.106 s (large), as on the old path.
6. **Gate** (final at 8a08f45a78): green: truth 300/300 and 100/100 on both paths, both suites 1132 tests,
   PostboxTests 251, model diff, world runs, debug build, flips 1-200 on both.
7. **Simulator** (F2DEBEEA): launch holds, the chain ends, background work is released 0.7 s after launch and the
   preloader starts after it; the chat list renders. Override Off, checked; shut down.
8. **First root page of 50** (owner: "Make it 50 then the rest", both paths): the large fresh login's top 20 stored 30 ms sooner on both paths (core 0.107 -> 0.079 s, old 0.090 -> 0.068 s).
9. **Later rounds (owner's rulings):** the account reset's page asks 50 too (both paths); the timeline measures round trips (answers released in rounds; deterministic, 0 of 120 depths differ between runs); a chat below a reset's page that gets a message was left unlisted for good when its one chat-info request failed (truth old large 63; any page size; both paths): the request now retries until a definite answer; on the core path a difference slice's channel resets start when it commits (superseding M3's chain-end rule; 9649 theorems, nothing trailing), so core large launch and updatesTooLong reach the page, `chatListCurrent` and idle in 2 round trips, as the old path. Final gate (6c424147f3) green; simulator: the slice's reset went out before the chain's end, then `chatListCurrent`, release, idle.
10. **Open:** `updateChannelTooLong`'s last_msg_id / last_msg_date replace the stopgap after master's TelegramApi merge (designed in the plan);
   the SwiftPM copy not regenerated; the core at 801 of 832 KiB; M7b (store before resolving) needs its addendum; M6
   and M7 are not pushed.
