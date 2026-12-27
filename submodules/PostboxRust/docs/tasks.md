# Task board · implementation in progress

[Current evidence](../reports/progress.md) · [Priority work and blockers](../reports/STATUS.md) · [Mandatory acceptance gates](acceptance.md)

| Follow-up | Assigned to | Required result |
|---|---|---|
| R01 | F01 and Q02 | Expand [behaviors.csv](../resources/behaviors.csv) to public API and persistence inventory. Audit unresolved reference rows. Recheck the [12 unmapped sources](../resources/no-counters.csv) whenever the mapping changes. |
| R02 | F02 and F06 | Type the implemented protocol, validate malformed commands and add typed failures, sequence IDs and drain acknowledgements. |
| R03 | F04 and Q01 | Add implementation mutants, seeded shrinking, replay and per-domain sequence budgets. Persist mutation score and all survivors. |
| R04 | F05 and Q03 | Verify profile identity and stale-build rejection. Investigate new-store t19 diagnostics. Check additional build configurations. |
| R05 | D02 and D03 | Interrupt after commit before acknowledgement and at every upgrade boundary. Verify both directions of data exchange. |
| R06 | Q04 and Q05 | Give an independent team only the approved portable artifacts. Require a candidate-only run without Swift, then compare both directions of interoperability. |

All fifteen domains have measured execution. The [trace index](../resources/corpus.csv) records the exact cases. The [line backlog](../reports/misses.csv) assigns each file to its domain. No domain has passed the full rewrite acceptance gates.



Use task IDs as work assignments. Each row has one primary worker. Astra 6.3 Medium handles contract decisions and reviews. Sol 6.2 High handles focused implementation and test batches. Use Fast service when available. Keep a single writer for shared interfaces, the build manifest and each inventory. Domain agents own only their Rust case modules and synthetic fixtures. Submit protocol needs to F02 before changing shared types.

## Wave 1 · Start here

| ID | Owner | Needs | Deliverable and acceptance |
|---|---|---|---|
| F01 | Astra | — | Freeze scope, revisions and metrics. Compare runtime discovery with [references.csv](../resources/references.csv). Flag all missing and conditional tests. |
| F02 | Astra | — | Specify typed Backend, trace v1 and failure schema from [contract](contract.md). Reject unknown operations and validate the nine P01 records. |
| F03 | Sol | — | Prove isolated Swift host build and real disk open, queue-bound release and fresh-process reopen. Record reproducible commands and dependency hashes. |
| F04 | Sol | F02 | Build Rust process runner, fake backend and exact comparator. Inject all six contract perturbations and show six failures at the intended fields. |
| F05 | Sol | F01, F03 | Instrument Swift. Reconcile [sources.csv](../resources/sources.csv) against compiled inputs. Reject a missing file, missing profile, zero denominator and stale build. |
| F06 | Sol | F02, F03 | Implement preferences commands, deterministic barriers and restart. No assertions or expected values in Swift. |
| F07 | Astra | F04–F06 | Run P01 twice, review any surprises, freeze the first approved trace and publish measured coverage. Block broad rollout until the negative control fails correctly. |

## Wave 2 · Domain assignments

All D tasks depend on F07. Run independent teams in parallel. The [inventory](../resources/sources.csv) assigns primary responsibility for missed lines. Other teams may exercise the same source through public operations. Seed cases below establish minimum examples. Each team must also close its full source and behavior inventory.

| ID | Owner | Test assignment and first acceptance case |
|---|---|---|
| D01 | Sol | **Coding.** Encode n as Int32(-42), s as é and z as explicit nil in order. Expect little-endian hex `016e00d6ffffff01730402000000c3a9017a0b`. Decode independently. Cover empty arrays, next-field visibility, BOM, duplicate keys, wrong types and truncated input in isolated children. See Coding.swift and PostboxCodingArrayTests. |
| D02 | Sol | **ValueBox and recovery.** Compare binary and signed Int64 key ranges with a Rust ordered map in both directions, strict bounds and limits. Check absent versus empty, setOrIgnore, delete and interrupted writes. EPERM leaves open-failure count 0. Owner EIO attempts 1 and 2 preserve data, third permits cleanup. Success clears count. Check non-owner safety and WAL recovery using SqliteValueBoxRecoveryPolicyTests and SqliteValueBoxKeyRotationTests. |
| D03 | Astra | **Schema.** Build 13 synthetic fixtures for starting versions 12–24. Verify each registered step, standalone 21→22, complete chain, failure retry and second open at 25. For 24→25 see below. Include fresh, future, unsupported and temporary stores. |
| D04 | Astra | **Transactions and subscriptions.** Extend P01. From TransactionAfterCommitTests require body → first callback with closed transaction → second callback → result → next transaction. Test cancellation, empty writes, concurrent registration, combined views and second-handle first table creation. Check external refresh per view. Include notices and synthetic keychain entries. |
| D05 | Sol | **Holes and anchors.** In initialized empty everywhere space add 0…3 then 4…7. Expect 1…7. Remove 3…5 and expect 1…2 plus 6…7. Vary peer, thread and tag independently. Compare initial open over a hole with an existing view retaining entries. |
| D06 | Sol | **Tag and derived indexes.** Move calls-tagged message 7 from timestamp 1007 to 400 below a hole at 500. Expect only removal at 1007 and an empty calls index. Exercise local, global and custom tags, summaries and invalidations. Compare Swift and Lean decisions with independent expected rows. See MessageHistoryTableGlobalTagsTests. |
| D07 | Sol | **Read state and counters.** Forum 700 has topic unread counts 3 and 0 and peer count 7. Clear only the forum flag. Expect thread-aware output 1 then 7. Compare incremental counts to a fresh Rust recount after inserts, deletes, reads and reopen. See ForumReadCountersViewTests. |
| D08 | Sol | **Chat list.** From ChatListFilteredViewPinnedReaddTests seed 801/802/800 at 1000/1500/1600. Root pins 800 and 802. Exclude 800, admit via cached data, add message 2 at 3000. Expect ascending [801,802,800], one 800 row with message 2 and no folder pin. Cover moves, archive and pagination ties. |
| D09 | Sol | **Queues.** Same tag, automatic A/B/A produces local and merged pairs (0,1),(0,2),(1,3). Limit 2 yields [1,2], A-only [1,3]. Remove A/0, expect [2,3]. Test colliding peer-local updates, pending actions, failed and unsent transitions, timestamps and reopen. |
| D10 | Sol | **Peers.** Watch user 600 and commit associated secret chats 610 then 611. Expect {}, {600:[610]}, {600:[610,611]}. Cover reassignment, contacts, name token updates, stale cache misses, presence, drafts and notification settings. See AssociatedPeerIdsViewTests. |
| D11 | Astra | **Media and files.** Write four-byte chunks at 8, 0, 4. Expect contiguous sizes [0,4,12] and bytes 1…12. An 8 MiB write capped at 4 MiB fails with no complete file and zero mapped bytes. Reject a 100-byte claim on 10 bytes. Preserve a 40-byte claim on 100. Test retry, purge, expiry, deduplication and reference removal. See MediaBoxIncrementalDataTests and MediaBoxFileContextV2 suites. |
| D12 | Sol | **Stories.** Story 1 live, 2 close-friends expiring at 100, maxSeenId 1. Expired IDs at 99 and 100 are [] and [2]. Clear list, expect no top expiry and story 2 still readable by ID. Check legacy rows, subscription deduplication and namespace isolation. |
| D13 | Sol | **Lists and cache.** Start [A,B,C], move updated B to front, insert D at cap 3. Expect [B′,A,C] then [D,B′,A]. Compare keyed lookup and live view after reopen. Test collection isolation, duplicate IDs, eviction, aging and promotion. |
| D14 | Astra | **History.** Insert same ID at timestamp 100 twice, then at 200. Check index operations insert, existing, remove-old plus insert-new. Expect exactly one current row at 200. Exercise edits, deletes, thread isolation, saved messages, grouping, search, anchor windows and late associated messages. |
| D15 | Sol | **Utilities.** Compare sorted traversal, insertion, replacement, deletion and lookup against Rust reference collections after every operation. Include empty, singleton, duplicate and boundary inputs. Use stable hash vectors where persisted. Keep private representation checks diagnostic. |

### Two high-risk review points

- **D03** · In PostboxUpgrade_24to25.swift seed archive membership in table 9 with type 1. Table 8 unmapped inclusion 2 becomes 0. Mapped inclusion 2 becomes 1 with zero pin and absent minimum timestamp followed by group LE32. Inclusion 3 preserves pin and optional minimum timestamp. Check metadata version 25, empty markers in table 10 at 08 and table 59 at 0000000100000000 before cached startup consumes them. Check normal rebuilt state separately.
- **D11 and D14** · Read Postbox/CLAUDE.md on shared media removal. Compare removal for one embedded occurrence and for two references to shared media. Keep any observed defect separate from the intended invariant. D11 owns the stored representation and D14 owns the resulting message views.

### Copyable worker assignment

> Take Dxx from tasks.md and all matching [sources.csv](../resources/sources.csv) rows. Read the relevant Swift symbols and [references.csv](../resources/references.csv) entries. Return a case list with precise inputs, expected reads, ordered events, errors and restart state. Classify portable and diagnostic cases. Implement only your Rust case module and fixtures after F07. Provide the replay command, test IDs, a deliberately broken observation caught by the suite, raw coverage delta, outstanding gaps and proposed reference mappings. Never edit production code or bless a mismatch to pass.

Split D04 into lifecycle and views, D11 into resources and file recovery, and D14 into tables and views once shared commands stabilize. Assign a different reviewer to each. Cap concurrent disk tests using the measured pilot footprint. Give every child its own directory, key material and profile output.

## Wave 3 · Integration and sign-off

| ID | Owner | Needs | Exit evidence |
|---|---|---|---|
| Q01 | Sol | F07, then each D | Run seeded model sequences with reproducible scheduling. Shrink a failing sequence and replay it as a fixed case. |
| Q02 | Astra | D01–D15 | Reconcile all reference dispositions, behavior IDs and raw missed lines. Assign a follow-up per unresolved gap. Independently review expected values and fault detection. |
| Q03 | Sol | Q01, Q02 | Run clean CI matrix twice with shuffled cases. Archive manifests, reports and per-step failures. Prove an omitted shard and unexpected skip block completion. |
| Q04 | Astra | Q03 | Sign off Swift coverage only against the agreed [criteria](roadmap.md). Publish raw misses and blockers if any remain. Freeze the portable corpus and its digest. |
| Q05 | Astra | Q04, replacement available | Run both directions of disk interoperability, both-backend comparison and candidate-only mode. Require identical case IDs and unmodified expectations. Record every divergence before switching. |
