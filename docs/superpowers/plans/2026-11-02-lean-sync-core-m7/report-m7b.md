# M7b report: store before resolving

The addendum (`../2026-11-02-lean-sync-core-m7.md`, "M7b", approved 2026-11-03 with the owner's rulings) is
implemented; the ledger (`ledger.md`) has each step's evidence. **The final gate is green** (`final-1103-1821`, at
25cee15a9d, after the one-level fix; item 13; the earlier one, `final-1103-1538` at 33a5471021, item 11).

1. **Part 0, both paths (approved old-path change):** the resolve stages that dropped a failed request for good (D1-D5,
   D8) ask again after a transient error until the server answers; a definite answer ends one, logged. D6 reproduced
   and is fixed on both paths (a reply target deleted while its request was in flight is not stored again).
2. **The refs machine** (`SyncCore/Refs/`, `Model/RefsWorld.lean`, `Proofs/Refs/`): keys per peer and kind, generations,
   at most three in flight, visible follow-ups first and the oldest first within a class (owner: "Visible first
   (Recommended)"), a hold through the priority machine. Safety (registered, never resurrected, no overwrite, at most
   three) and liveness (every want synced; a refs-class want is not starved). Standard axioms, nothing trailing. Size
   limit 896 KiB (owner, A12).
3. **The core path stores first:** commits write at once and register what their messages reference as persisted
   follow-ups (`PreferencesKeys.pendingSyncReferences`, in the commit's transaction); skeletons show until a follow-up
   lands. The two A2 exceptions still resolve before the commit (an unknown topic's thread info, chat infos needed for
   listing). C10 removed on the core path; history follow-ups and topic retries are the machine's (A8); the extension
   resolves inline and persists its leftovers (A6), runs no fills. The old path is unchanged except where approved.
4. **Owner's later rulings, each RED first, both paths:** the account reset keeps a queued local pin of a chat its
   answers omit (seed 118; "Fix on both paths (Recommended)"); the old path's pinned-chats sync resolves its top
   messages' references inline ("Fix old path too (Recommended)").
5. **Round trips** (truth timeline, before -> after, core path; the old path matches "before"):

   | shape, case | page | chatListCurrent | idle | first background | refs |
   |---|---|---|---|---|---|
   | small, launch / tooLong | 3 -> 2 | 3 -> 2 | 3 -> 2 | 4 -> 3 | 1 -> 1 |
   | large, launch / tooLong | 3 -> 2 | 3 -> 2 | 3 -> 2 | 4 -> 3 | 2 -> 3 at launch, 2 (max 3) on tooLong |
   | reset, both shapes (chain 3 -> 2) | 3 -> 2 | 4 -> 3 | 4 -> 3 | - | 3 -> 4 |
   | fresh login | 1 | 2 | 2 | - | 1 |

6. **Truth server:** the A10 check (an unresolved reference at rest is a loss; core, non-flip sessions), kills between a
   commit and its follow-up (`killDuringFollowUp`; a plain kill on old-path launches), the timeline's references.
7. **Gate** (`final-1103-0726`, at 292fe1deb6): lean, model diff 1000/1000, world runs, truth core large, old small, old
   large, TelegramCoreTests 1153, debug build, flips 1-200 on both (with the extension): green. PostboxTests: one timing
   assertion under load, 251/251 alone. **Not green:** truth core small 299/300 (seed 242) and the core suite's
   TruthFlipTests (no extension) seed 178.
8. **The owner's last rulings, each in its own commit:** seed 242, harness: the pinned answer lists a pinned chat with
   no messages ("Server includes it"; 16195f0023); seed 178, harness: the root page names a non-empty archive
   (`dialogFolder`), the model the same (3a4cb867df), and product, both paths, RED first: the reset drops a queued pin
   of a chat the archive's page holds ("Reset sees the archive (Recommended)"; efb86bd4cb), seed 118's test green.
9. **Final gate** (`final-1103-1241`, at efb86bd4cb): lean, model diff 1000/1000, world runs, PostboxTests 251, truth
   core small 300/300, core large 100/100, old small 300/300, old large 100/100, TelegramCoreTests 1154, debug build,
   flips 1-200 on both (with the extension): green. **One failure:** the core suite's TruthFlipTests (no extension) seed
   108, `wrongPinned (app [channel301], server [])`, which passes alone 6 of 6 and passed in the previous gate.
10. **Seed 108** (owner: "Fix on both paths (Recommended)"; 33a5471021, RED first): the account reset re-included a
    listed chat with its stale pinning index, which `setPinnedItemIds` could not take off once the chat list's entries
    were removed, so a pin another device dropped (push lost) stayed. The reset now re-includes with no pinning index
    when its answers carry the pinned chats, and the server's list (or the merge, with a change queued) sets the pins.
    The sent-then-killed race (`killAfterPinnedReorder`, 00e7296fa5) was already right: the kept pin is sent.
11. **Final gate** (`final-1103-1538`, at 33a5471021), all green: lean 4 passed; model diff 1000/1000; world account
    20000/20000, channels 2000/2000; PostboxTests 251; truth core small 300/300, core large 100/100, old small 300/300,
    old large 100/100; TelegramCoreTestsLeanSyncCore 1159 and TelegramCoreTests 1159, 0 failures; debug build 0
    errors; flips 1-200 on both (with the extension) failing=0. Before it: the core suite's flips 1-200 (no extension)
    twice, failing=0 (108 ok); flips 178, 118, 14, 82, 99, 171 and core small 242, 239, 271 ok.
12. **For the owner:** TRUTH_PARALLEL simulators could not be deleted (permission); shut down:
    D580D2EC-9AC8-4C07-8698-A76CAFC977DF, C8EE04A8-C849-4890-A35A-F286A540DA0B, 924FE7C6-42A6-490A-8219-20DFECE9D044,
    ABC8E940-2D69-43A5-9B61-F33665BC0068.
13. **One level** (owner, 2026-11-03: "One level (Recommended)"; 25cee15a9d, RED first in b6a55b3552): the simulator
    check at 33a5471021 found a target a follow-up stored registering its own reply target, so reply chains were walked
    one round trip a link (22 follow-ups at launch, one chain of 12 links). A follow-up now stores its targets without
    registering what they reference, as the old path does; a target shown later in its chat gets its references
    through that chat's history fill. Lean unchanged (registration is an environment step of `RefsWorld`). The
    reference timeline (core small 1-100, large 1-30, `timeline-m7b-onelevel/`) is unchanged: the same reference
    requests (large: launch 44, tooLong 5, reset 43) and round trips, problems=0, since the truth world's replies
    target a thread's top, which replies to nothing. Final gate (`final-1103-1821`, at 25cee15a9d), all green: lean 4
    passed; model diff 1000/1000; world account 20000/20000, channels 2000/2000; PostboxTests 251; truth core small
    300/300, core large 100/100, old small 300/300, old large 100/100; TelegramCoreTestsLeanSyncCore 1160 and
    TelegramCoreTests 1160, 0 failures; debug build 0 errors; flips 1-200 failing=0 on both. Simulator (F2DEBEEA,
    19:36-19:37, the gate's debug build): core path on, the catch-up held background work and released it at
    `chatListCurrent` 1.2 s after launch; nothing new to catch up (0 new messages, one channel reset), so no follow-up
    was registered. The 16:54 chains were all walked then and their targets are stored, so this account cannot replay
    them; the one-level case rests on the test. Override Off, checked by the next launch; F2DEBEEA shut down.
