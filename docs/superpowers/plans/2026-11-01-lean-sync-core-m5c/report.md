# M5c report: topic lists

The plan (`../2026-11-01-lean-sync-core-m5c.md`, approved 2026-11-01 with L-9) is done: decision 0's fixes on both
paths, the topic lists' machine with its world, safety and liveness, the core path's host, and the truth server and the
model diff extended to forums and saved dialogs. The ledger (`ledger.md`) has each step's evidence.

1. **Both paths (decision 0), each RED first:** `SAVED_DIALOGS_UNSUPPORTED` is an empty last page (it hung, and a
   channel's topic reset with it: L-1); `savedDialogsNotModified` is a page that keeps the boundary (L-2); a failed
   page is asked again with the account's backoff (L-3); adding a saved-messages index view tracks its hole at once
   (L-9, Postbox).
2. **The machine** (`SyncCore/TopicList/`): one page per peer, at most three at once, the most recently wanted first;
   a page's left-out stored topics confirmed by id before it commits; backoff that frees the slot; cancel.
3. **The proofs** (`Proofs/TopicList/`, about 4,260 lines, standard axioms, nothing trailing): a topic-list step leaves
   the M3 world as it was; a commit over a moved boundary writes nothing; a commit removes only threads the server
   deleted, and no step drops a topic the server has or lowers a read id; every server topic is stored or below its
   boundary, always; with a view, a list becomes complete with every server topic stored; and, from the top with
   nothing of the topic lists in flight, clean (no stored topic the server deleted). Found by the proofs: the world's
   account reset kept answered pages (the host's reset epoch already writes them nothing; the world now models it);
   the clean theorem needs its quiet start (a page answered before a topic was created and deleted can strand it; the
   world models no deletion update).
4. **The core path** (`SyncCoreTopicListExecutors.swift`): the commit guarded by the account resets, the stored
   boundary and the answer's age; messages through D2 and the recent edits; each record merged (read ids never lowered,
   the stored unread count kept while the stored record has read further: L-5); deleted topics removed after their
   confirmation (L-6; a saved dialog's cloud messages deleted by id, which the owner confirmed); a forum page's pts to
   the channel machine (L-7).
5. **Found by the truth sessions and fixed:**
   - Both paths: a forum thread whose info request failed (a push asks twice, a fill, a chat-list page) was stored
     without it and never asked again, so the topic stayed out of its list. Owner's option 1: the threads are kept
     pending (persisted) and `managedForumThreadInfoRetries` asks again with the backoff until answered.
   - Core path (not shipped): removing a deleted saved dialog with `clearHistory(threadId:)` removed every hole of the
     saved messages, so other dialogs' unloaded messages were never asked for; now deleted by id.
   - The harness: `converge()` now waits for pending thread infos.
6. **Gates:** the final gate (final-1101-0820) green: truth 300/300 and 100/100 on both paths, both suites 1031 tests
   (two old-path failures only under the truth runs' load, both passing alone), model diff, world runs, debug build,
   flips 1-200 on both.
7. **Simulator** (F2DEBEEA, 08:49-08:51): the account's forums' lists fill on both paths; a reset forum (`twochannel`)
   opened on the core path fills page by page and renders its topics (pins, unread counts); the old path makes the
   same requests. Override Off, checked; both sims shut down. Not seen on the simulator: the saved-messages list (no
   link at hand), deleted-topic removal and the pts handoff (the host tests and truth sessions cover them).
8. **Open:**
   - The core's size budget raised to 704 KiB (678 KiB), under the standing instruction.
   - The SwiftPM copy not regenerated (elan's v4.34.1 absent here).
   - Monoforums are not in the truth server.
   - The suite's flip at seed 177 showed `unlisted self` once under load.
   - M5c is not pushed or merged.
