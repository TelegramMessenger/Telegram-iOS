# Postbox rewrite readiness

[Current coverage by domain](progress.md) · [Uncovered lines](misses.csv) · [Trace index](../resources/corpus.csv) · [Regression tests](../tests/regressions.rs)

## Verified run on 28 December 2026

[Verification log](verification.txt) · [Behavior register](../resources/behaviors.csv) · [Source fingerprints](../resources/baseline.csv)

All 6,151 Rust conformance tests passed against the unchanged Swift probe. The 6,150 request sequences contain 29,975 steps across 6,205 fresh stores. All 6,137 earlier sequence checksums matched. The four separate regression tests still fail.

The [raw report](progress.md) counts 52,908 lines from ordinary tests (96.51%). All 195 [Swift guard tests](../tests/swift_guards.rs) passed. They added 546 lines for a combined 53,454 of 54,819 (97.51%).

The [adjusted report](adjusted.md) excludes 940 lines with [documented reasons](../resources/skips.tsv) for this Debug build. It counts the same 53,454 executed lines against 53,879 eligible lines (99.21%). There are 425 remaining misses. These include the 60 lines behind the unsafe migration cursor, platform failures and unresolved input conditions. No Swift source was commented out or modified.

The strict gate still counts all 1,365 missed lines, 298 missed functions and 980 missed regions. LLVM emitted no branch counters.

The 13 new Rust cases check pre-epoch albums, storage size clamping, unread totals, collection search ordering, overlapping preference subscriptions, associated peers and generational cache expiry. RT08 deliberately sends a negative resize in a synthetic store to test defensive behavior. The seven new peer and cache cases also match previously partial Swift assertions.

C18 checks leading byte-order marks using the existing byte-based coding operations. The message adapter drops a leading mark in JSON input, so M06 checks embedded marks, emoji, NUL and empty text after reopening. Leading marks in message storage remain unverified.

## Rewrite checks

The [source review](../resources/references.csv) maps 315 of 652 Swift declarations to matching assertions. Another 257 have partial coverage and 80 have no mapped case. Run `python3 -B scripts/verify_references.py --by-file` to see the remaining gaps or use `--strict` to require complete mappings. XCTest execution remains unmeasured.

The baseline includes the upstream failed-send fix at 44e94c7772. The [fresh chat list test](../tests/domains/chataudit.rs) verifies that a later successful message preserves an earlier failure until the failed row is removed. The [clear cases](../tests/domains/index.rs) check that deleting scheduled messages or a migrated group leaves the active chat intact.

Run `./run.sh test edge_review` for database replacement, journal recovery, IPC delivery, isolated transaction changes and legacy tag repair. The [open tests](../tests/domains/storeaudit.rs) use disposable stores and a synchronous logger to move the original directory between two open attempts. The [owner checks](../tests/swift_guards.rs) compare both files with snapshots after the isolated assertion.

A synthetic thread tag with no reverse mapping exposes a difference. The [Swift index](../tests/domains/spaces.rs) skips unknown tags while adding holes to the remaining spaces. The [Lean index](../tests/guards/index.rs) traps on an unknown tag. The occurrence of this inconsistent metadata during normal operation is unproven. The [IPC test](../tests/domains/storeedge.rs) reserves descriptors because the current writer uses the inner open result as flags. It checks the eight bytes under a writable allocation only.

The seven [range-read cases](../tests/domains/tags.rs) reproduce all TransactionMessageRangeReadTests assertions after reopening. They check exact ID order across dates, tags and threads, including a deep range below the newest 1,000. The [media cases](../tests/domains/medialast.rs) check append rollback, successful retry and the cleanup watermark after simultaneous open and removal failures. The [cleanup tests](../tests/domains/purge.rs) also isolate each failure while removing a second file and check the exact retry time.

Run `./run.sh test cleanup_parity` for the 16 cleanup and migration cases. The [lease tests](../tests/domains/leasenext.rs) force purge and competing requests between lookup and publication. The [migration tests](../tests/domains/media_checks.rs) distinguish a disappeared file from a denied lookup and verify source and destination bytes after a failed write.

All 43 declarations in MessageHistoryAnchorTests and 35 in MessageCountersMaintenanceTests now have matching Rust cases. The [anchor tests](../tests/domains/index.rs) verify callback counts, explicit none across a process restart, a local ID update and open-view delivery. The [counter tests](../tests/domains/counters.rs) cover changes in holes, pending actions after a timestamp change and membership changes caused by media updates alone.

The [recovery cases](../tests/domains/recovery.rs) reopen 40 phase snapshots across plaintext and encrypted stores, with and without a live write-ahead log. Each copy must retain 300 exact values and a search result, finish rotation and clean up its export. The smaller failure fixtures remain partial matches where they omit those assertions. The new [history cases](../tests/domains/index.rs) check thread gaps, tagged pages, fill marks and duplicate delivery. The [guard tests](../tests/guards) exercise failures during database reopen, stale tag indexes, malformed stories, cache eviction and duplicate chat entries.

The [decoder cases](../tests/domains/adapted.rs) require a valid control decode before rejecting corrupted lengths and counts. They compare the complete 3 MiB middle chunk on round trip. The [history cases](../tests/domains/index.rs) check holes, stored IDs and anchor changes in Swift, Lean and checked modes. The previous [mutation run](../scripts/mutations.py) detected all 28 selected faults through assertion mismatches. The sample does not establish a module-wide mutation score.

The [reachability review](reachability.csv) partitions missed lines by source and reason. It flags confirmed unused helpers, explicit traps, assertion paths and the unsafe migration alongside unresolved gaps. Entries marked open, private comparison, duplicate repair, timeout, race or fault, descriptor dependent and fault injection still need investigation. The [domain reviews](../resources/reviews.csv) record evidence for previously unresolved lines. Some are now covered. A proposed test or fixture in the review is only credited when its line executes. Nothing in this file alters the denominator. Source line references apply to the pinned revision. Review the classifications after any baseline change.

The Swift baseline binds the manifest, 244 sources and the synthetic peer fixture by SHA-256. Review changes before explicitly updating the baseline by running `python3 scripts/baseline.py --record`. The original pilot documents are historical. The [progress report](progress.md) and [coverage table](coverage.csv) update on each successful Swift conformance run.

## Follow-up on the 46 unresolved lines

**36 of the 46 lines executed.** The [fixed target list](../resources/targets.csv) comes from the open rows of the 619-test run. The [full-run results](target-results.csv) count observed execution. The [isolated case report](individual.csv) shows which tests reached the lines independently. No branch receives credit for a source review.

The new tests distinguish three outcomes after an interrupted checkpoint. A matching write-ahead log can restore a committed row with its exact ID and text. A database with an empty main file can pass the low-level probe while a query for the table fails. A denied WAL open must propagate the transient error. These fixtures use throwaway stores. They make no assertion about user data.

The ten remaining lines have the following constraints.

| Swift source | Lines | Evidence or missing input |
|---|---|---|
| Coding | 2010 | Swift Foundation supplies a nonnil base address on this SDK even for empty Data. The empty input reaches the short-length guard instead. |
| SqliteValueBox | 1823 | The initializer reads page_size from SQLite. This build returns an integer. The nil fallback would need an absent or nonnumeric result after successful prepare. |
| SqliteValueBoxReencryption | 627–628 | The bundled integrity check emits text. No normal SQL NULL diagnostic was identified. |
| SqliteValueBoxReencryption | 637–639 | An exceptional integrity diagnostic would need a controlled failure inside the private temporary-file check. |
| SqliteValueBoxReencryption | 735 | A valid first page followed by SQLITE_NOTADB on the immutable schema read remains unverified. The partial-checkpoint fixture returns SQLITE_CORRUPT directly. |
| TimeBasedCleanup | 311 | The fast directory-stat call fails on the synthetic directories available here. The fallback executes. |
| TimeBasedCleanup | 593 | Teardown invalidates the timer on its serial queue. The callback captures the owner weakly. No callback after teardown was reproduced. |

These are still missed lines. Some require a different environment or a failure-injection mechanism. A proof of full reachable coverage remains outstanding.

## How to interpret the result

Each percentage counts distinct Swift source lines with positive execution counts divided by distinct mapped lines in the instrumented macOS Debug build. Every source in the inventory must match the SwiftPM build list and the checkout. Files with no counters stay listed. No failed regression or interrupted process gets coverage credit. Queue timing, dictionary iteration, randomized index selection and logging can move the count slightly between runs. Each report uses the latest complete run. No union across runs is used. The [12 files without counters](../resources/no-counters.csv) contain declarations, imports or no code. The reporting script checks that list on each run.

Rust sends each operation without its expectation. It compares complete JSON replies, including array order, nulls, missing keys, and empty event sequences. JSON object key order is immaterial. Some probes collect callbacks in reads. The adapter uses public and internal Postbox APIs and the checkout's synthetic peer fixture. It runs against temporary databases without account data. A passing case proves only the observations it checks. Most scenarios capture current behavior. The intended behavior of known defects needs a separate decision.

Each row in the behavior register uses its fully qualified Rust test name as its unique ID. Short case labels are local to their traces. For example, RG01 through RG06 are used in both the range and index-rule modules. Identify a replay by its file, store sequence and step.

The Rust tests define the inputs and expectations. The runner exports temporary traces for checksum verification and removes them on exit. The authoritative checks also include Rust predicates, such as the size relationships in D02-query-size and the exit code and reopen check in P03. One additional Rust test deliberately damages replies to check the comparator. The hash manifest detects fixture drift. Review both the test code and the affected trace before updating any hash.

## Blockers for an exact rewrite

| Reproducer | Evidence | Decision or next action |
|---|---|---|
| `album_should_rejoin_after_separator_is_deleted` | After deleting message 2, lookup returns the album [1,3]. The live and fresh views still show two groups. HB06 records the discrepancy. | Decide which grouping the replacement must show. The regression requires a single album. |
| `vacuum_should_succeed_after_size_query` | Querying size and vacuuming on the same handle traps at SqliteValueBox.swift line 2667. | Investigate the lifetime of the page-count statement. Preserve the same-handle test alongside the passing reopen scenario. |
| `pinned_folder_should_survive_archive_move` | The archive move triggered the duplicate-index trap at ChatListViewState.swift line 1130 in 7 of 12 isolated reruns. | Replay repeatedly after fixing the ordering issue. A single pass cannot clear this defect. |
| `unequal_namespaces_must_not_each_precede_the_other` | Two invalidation keys for the same peer in namespaces 0 and 1 both compare less than the other. TG05 freezes both booleans. | Restore strict ordering in InvalidatedMessageHistoryTagsSummaryTable.swift line 23 before relying on sorted results. |
| Upgrade 18 to 19 | Source inspection shows an eight-byte lower-bound key at line 36 of PostboxUpgrade_18to19.swift, aliased at line 51, with writes at offsets 8 and 12 at lines 107–108. | Review and repair bounds before executing populated history. Empty history exercises reset and versioning only. |
| Adapted single-value coding | AdaptedPostboxEncoder.swift line 93 and AdaptedPostboxDecoder.swift line 180 lead directly to precondition failures. The corresponding containers have unimplemented methods. | Define supported behavior or remove obsolete code before requiring normal execution through these paths. Keep all measured lines in the denominator. |

Fresh synthetic stores emit SQLite diagnostics about missing table t19. The suite also exercises intentional error paths. Investigate diagnostics separately before release. There is no test result for other platforms or release builds.

## Compatibility decisions found in the expanded suite

- EX-CLOCK checks delayed timeout updates and compares retained counter subscriptions with newly opened views. REFRESH-EMPTY checks that an unchanged interface view reports an update. A live subscription, a forced refresh and a new query can produce different results.
- SG01 records the peer story key reader accepting prefix 00 while the writer emits 02. Decoding that emitted key in Debug would trigger an assertion. Verify intended storage compatibility before changing either path.
- TL01 covers order-sensitive reverse-index queries. TL02 fixes the multiplicity of raw tag rows across threads separately from the counts returned by a root view.
- CORE-DRAFT records that equality ignores namespace and arrival time while checking serialized attribute bytes. CORE-REINDEX covers the deferred rebuild after a fresh process opens the store.
- The two openedge tests check sender metadata and media opt-out on stale pending sends, and the repair of root and archive counters on startup.

## What the recovery cases establish

- OPEN-PLAIN starts with a synthetic plaintext preference. The first owner open reports one progress value of zero. Reopening emits no progress. Both reads return the original bytes.
- AH-STALE supplies a top-message reference after its index row was removed. The three surviving messages remain visible. CHAT-ORPHAN checks that filtered search drops a missing peer while its name is still indexed.
- FA11 restores a previous media ownership record while two messages share a resource. Rendering and enumeration temporarily omit it. After retiming message 2 and restoring the shared record, enumeration recovers but message 2 has lost the attachment. This is a synthetic inconsistent state. Its occurrence in normal use is unproven.
- HA10 replays a removal against an externally supplied message list. The combined view emits no update, requests no hole refresh and keeps the original IDs. AH-REEMIT checks that replacing the external input produces a FillHole event for both anchor APIs.
- D02-owner-timeout and D02-migration-timeout use separate isolated databases. On lock expiry the owner can read the committed row. Standalone migration returns busy, and the row survives reopening.

- CORE-TRIM fills the cache with 1,025 synthetic records, waits a full maintenance interval and verifies that all records can be read back after eviction. CORE-CANCEL clears the rebuild marker on reopen and checks it again after the scheduled transaction.

## Order of work

1. Use the largest ranges in misses.csv to add valid inputs and exact state, ordered event, silence and reopen checks. Keep reachable gaps separate from inaccessible code. Review each file without counters against the compiled source.
2. Resolve the regressions above with the Postbox owner. Keep compatibility fixtures and intended behavior distinct during each fix. Close the remaining 80 gaps and 257 partial matches in the Swift reference review. Start with media content, resource suspension and index moves.
3. Publish portable command schemas and storage fixtures. Separate internal diagnostics from required external behavior. Exercise each portable contract against deliberately faulty implementations and reject surviving mutations.
4. Run the same Rust expectations against an independently built replacement. Exchange databases in both directions, including upgrades, crash recovery and byte-level checks. Require zero unexplained differences and all [acceptance gates](../docs/acceptance.md).

No production source was modified. The strict command checks lines, functions, regions, branch measurement, reference mappings and regression tests. Release approval also requires the outstanding behavior audit and replacement rehearsal.
