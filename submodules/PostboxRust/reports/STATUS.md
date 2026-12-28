# Postbox rewrite readiness

[Current coverage by domain](progress.md) · [Uncovered lines](misses.csv) · [Trace index](../resources/corpus.csv) · [Regression tests](../tests/regressions.rs)

## Verification on December 28, 2026

**The rewrite is blocked.** The [run log](verification.txt) records the instrumented Swift Debug probe at `6e7316a65a86d12d545fa9186b83a8bedae25709` on arm64 macOS. The [baseline](../resources/baseline.csv) verified 244 Swift sources, the Postbox manifest and the synthetic peer fixture. No production code changed.

All 6,629 Rust conformance tests passed, including the comparator control. The [catalog](../resources/corpus.csv) has 6,628 distinct request sequences, 30,685 steps and 6,684 fresh store sequences. All 6,621 checksums from the preceding audit matched, including all 6,575 traces at the pinned revision. The 212 isolated Swift diagnostics passed separately. All four unchanged intended-outcome regressions failed.

The [raw run](progress.md) covered 53,105 lines from conformance cases and another 610 from diagnostics, for **53,715 of 54,819 mapped Swift lines (97.99%)**. The [adjusted view](adjusted.md) excludes 1,082 missed lines, leaving 22 missed out of 53,737 eligible lines (99.96%). Neither percentage measures behavior. Strict coverage fails with 1,104 missed lines, 264 missed functions and 808 missed regions. LLVM emitted no branch counters.

The [reference inventory](../resources/references.csv) links 652 Swift declarations from 81 files to 534 distinct Rust cases. Its 648 reviews and four benchmark workloads are source mappings. The Rust cases ran. XCTest execution and benchmark timings remain unmeasured. Some older adapters own fixture setup or compare two implementations internally, so a named mapping alone cannot certify independent assertions for every observation.

The [API inventory](public-api.md) has 2,078 declarations. Of 1,132 executable declarations, 1,127 have explicit links to 301 named Rust tests. Another 946 declarations have no executable body in this inventory. The [overload ledger](../resources/api_evidence.csv) gives each declaration an observation or a reason for withholding credit. The [per-test counter check](api-profiles.csv) found execution at 1,098 declaration lines and 29 body or accessor entries. Seven tests sharing case identifiers required isolated replay and checksum verification. Counters can disprove an incorrect link. Only a review of the inputs and expected values establishes what Rust actually asserts. Nine verifier tests check overload identity, missing observations and unsupported links.

The strict API check still fails for five empty declarations. The [no-op tests](../tests/domains/noop_invariants.rs) invoke Table.clearMemoryCache, ageMemoryCache and beforeCommit and SqliteValueBox.beginStats and endStats separately. Each checks binary and compact tables, unchanged metadata, silent logging, a present and absent key inside a transaction and two committed values after restart. Omitting an empty method would also pass these checks. All five remain unverified in the denominator.

## Portable maintenance and failure cases

The [failure protocol](../docs/contract.md#portable-failure-replies) assigns three error IDs. Swift must terminate with the exact diagnostic and no protocol reply. Rust maps that observation to the ID and checks it against the test expectation. Running the same Swift probe as a candidate rejected all three traps, and a second negative control rejected all three empty successful exits. No replacement implementation was available.

| Case IDs | Independent observations |
|---|---|
| [ERR-STRICT-BEGIN, ERR-RAW-ENC, ERR-RAW-DEC](../tests/domains/portable_errors.rs) | Strict BEGIN on a locked database reports transaction.begin.busy. The standard JSON encoder and decoder separately report raw_object.encode.unsupported and raw_object.decode.unsupported. The original Swift guards still run. |
| [PORT-media-retention-finite and PORT-media-retention-unlimited](../tests/domains/portable_media.rs) | With 48-hour and one-hour thresholds, the setter removes both three-day fixtures and the one-day short-lived fixture when size is limited. Unlimited size preserves all short-lived fixtures. Rust checks on-disk bytes and cache records, including fresh controls. |
| [D02-checkpoint-main-file](../tests/domains/portable_wal.rs) | With writer auto-checkpointing disabled and both connections live, independent main-file copies return 001180fe before and 002280ff after checkpoint. The live handle reads 002280ff before the checkpoint. |
| [D02-valuebox-release, D11-storage-release, D04-postbox-release](../tests/domains/portable_hooks.rs) | Rust checks the raw per-connection pager byte counts fall on release and rise on reread. Exact data must match before and after, including both media indexes on the Postbox call. The Swift observer relies on test-only reflection of the pinned private layout. |
| [D02-mapping-sync](../tests/domains/portable_hooks.rs) | Rust checks the Darwin errno sequence EINVAL, clear, EINVAL, clear, EINVAL across sizes 0, 1, 0, 4096, 0. The observer clears errno immediately before each synchronize and snapshots it on return. Omitting the call in a disposable adapter left all five observations clear and failed the Rust assertion. This establishes an invalid submission on empty mappings. A clear errno cannot demonstrate successful submission or durability. |
| [D04-released-timer](../tests/domains/portable_hooks.rs) | The fixture retains the real timer and its completion through test-only reflection. Rust observes the committed draft and live owner, owner release, then safe callback return with no resurrected owner. This forces the callback order without waiting for a scheduler race. |
| [D11-open-files](../tests/domains/portable_hooks.rs) | Only fixture names emitted by the actual logger are retained. Snapshots follow two opens and two closes, including a filename with spaces. |

The WAL and four maintenance cases also passed ten consecutive focused runs each. This tests the measured pager behavior on the current build. It does not establish a process-wide memory reduction.

## Added behavior checks

| IDs | Rust assertions |
|---|---|
| [REV-tx-global-namespace, REV-tx-notice-concatenation, REV-tx-custom-hole-reset](../tests/domains/api_tx.rs) | Namespace-selective global lookup and deletion, equivalent split notice keys, and the differing initialization flags after resetting custom-tag holes and reopening. |
| [REV-history-story-id, REV-history-copy-forward](../tests/domains/api_history.rs) | Packed and signed identifiers and explicit removal of populated forward info. |
| [REV-media-dotted-paths, REV-media-cache-overwrite, REV-media-fetch-random-access, REV-media-fetch-sequential, REV-media-contexts](../tests/domains/api_media.rs) | Suffix handling, canonical cache bytes and size, requested range versus contiguous prefix, shared listeners and disposal. |
| [REV-credentials, REV-key-probe, REV-notice-cache, REV-entry-equality](../tests/domains/api_values.rs) | Independent length failures, optional error codes, stale clean notice versus a fresh reader, byte identity and history hash relationships. |
| [REV-peer-wire, REV-peer-sets, REV-cache-keys, REV-collection-order, REV-membership](../tests/domains/api_values.rs) | Ordered and duplicate peers, dictionary identity, key bytes and collection ties, and subscription replacement. |
| [REV-operations, REV-timed-action, REV-range-count, REV-chat-state, REV-hole-space, REV-hole-order](../tests/domains/api_values.rs) | Tag widths, task identity, marked unread, Codable state, default masks, pin retention and contact-sensitive media equality. |
| [REV-RAW-ENC, REV-RAW-DEC](../tests/guards/current_bugs.rs) | Unsupported standard JSON coding of raw objects must terminate at the exact Swift source locations. These diagnostics stay outside the portable catalog. |
| [ORDR01–02](../tests/domains/ordering_review.rs) | Signed identifier and timestamp boundaries, anchor comparison matrix, tag isolation and exclusive cursors through ties and a hole before and after reopening. |
| [ORDR03–04](../tests/domains/ordering_review.rs) | Version 22 to 23 rekeying with overlapping source and destination keys, signed timestamps, exact bytes and progress at 199 and 200 rows. |
| [STORE-REVIEW-ROLLBACK and STORE-REVIEW-COPY](../tests/domains/storage_review.rs) | Uncommitted rename, writes and copies roll back together. A conflicting copy preserves the existing row and later copies still work. |
| [STORE-REVIEW-INTERRUPT-INSERT and STORE-REVIEW-SCHEMA-DAMAGE](../tests/domains/storage_review.rs) | An interrupted new preference stays absent across a process boundary. A damaged schema page survives reader and migration attempts byte for byte. Restoring the original file permits another durable write. |
| [D02-fts-duplicates](../tests/domains/queries.rs) | Duplicate search rows, ignored global tag filter, scoped tags, early stop, repeated removal and persistence. The probe sorts matches, so raw callback order remains unverified. |
| [CURBUG-ALBUM and CURBUG-NAMESPACE](../tests/domains/current_bugs.rs) | Reopened album halves disagree with point lookup. Invalidation keys compare less in both directions across namespaces, with equality and peer-order controls. |
| [CURBUG-VACUUM and CURBUG-ARCHIVE-PIN](../tests/guards/current_bugs.rs) | Successful standalone vacuum before the exact same-handle trap. The archive move must produce either nine correct replies or two correct replies followed by the exact step-three trap. Twelve focused runs yielded six of each. |
| [P04](../tests/conformance.rs) | Two writers and a final reader observe an update and deletion across two restarts. In both mode, ordinary restart cases additionally alternate executables on the same store in both directions. Routing alone was checked with two wrappers around Swift. No replacement executable was supplied. |

## Rewrite checks

[Migration discovery](migrations.md) verified all 13 transitions from 12 through 25, 11 chain and recovery cases and three lifecycle guards. [Storage discovery](storage-format.md) linked 22 cases to 14 coding tags, 35 table entries and four layers. The execution log records the actual runs. The inventories cannot establish that every persisted value, interruption point or corruption pattern has been exercised.

The baseline includes the upstream failed-send fix at 44e94c7772. The [fresh chat list test](../tests/domains/chataudit.rs) verifies that a later successful message preserves an earlier failure until the failed row is removed. The [clear cases](../tests/domains/index.rs) check that deleting scheduled messages or a migrated group leaves the active chat intact.

Run `./run.sh test edge_review` for database replacement, journal recovery, IPC delivery, isolated transaction changes and legacy tag repair. The [open tests](../tests/domains/storeaudit.rs) use disposable stores and a synchronous logger to move the original directory between two open attempts. The [owner checks](../tests/swift_guards.rs) compare both files with snapshots after the isolated assertion.

A synthetic thread tag with no reverse mapping exposes a difference. The [Swift index](../tests/domains/spaces.rs) skips unknown tags while adding holes to the remaining spaces. The [Lean index](../tests/guards/index.rs) traps on an unknown tag. The occurrence of this inconsistent metadata during normal operation is unproven. The [IPC test](../tests/domains/storeedge.rs) reserves descriptors because the current writer uses the inner open result as flags. It checks the eight bytes under a writable allocation only.

The seven [range-read cases](../tests/domains/tags.rs) reproduce all TransactionMessageRangeReadTests assertions after reopening. They check exact ID order across dates, tags and threads, including a deep range below the newest 1,000. The [media cases](../tests/domains/medialast.rs) check append rollback, successful retry and the cleanup watermark after simultaneous open and removal failures. The [cleanup tests](../tests/domains/purge.rs) also isolate each failure while removing a second file and check the exact retry time.

Run `./run.sh test cleanup_parity` for the 16 cleanup and migration cases. The [lease tests](../tests/domains/leasenext.rs) force purge and competing requests between lookup and publication. The [migration tests](../tests/domains/media_checks.rs) distinguish a disappeared file from a denied lookup and verify source and destination bytes after a failed write.

All 43 declarations in MessageHistoryAnchorTests and 35 in MessageCountersMaintenanceTests now have matching Rust cases. The [anchor tests](../tests/domains/index.rs) verify callback counts, explicit none across a process restart, a local ID update and open-view delivery. The [counter tests](../tests/domains/counters.rs) cover changes in holes, pending actions after a timestamp change and membership changes caused by media updates alone.

The [recovery cases](../tests/domains/recovery.rs) reopen 40 phase snapshots across plaintext and encrypted stores, with and without a live write-ahead log. Each copy must retain 300 exact values and a search result, finish rotation and clean up its export. The new [history cases](../tests/domains/index.rs) check thread gaps, tagged pages, fill marks and duplicate delivery. The [guard tests](../tests/guards) exercise failures during database reopen, stale tag indexes, malformed stories, cache eviction and duplicate chat entries.

The [decoder cases](../tests/domains/adapted.rs) require a valid control decode before rejecting corrupted lengths and counts. They compare the complete 3 MiB middle chunk on round trip. The [history cases](../tests/domains/index.rs) check holes, stored IDs and anchor changes in Swift, Lean and checked modes. The historical [mutation report](mutations.md) lists 90 selected mismatches. This audit did not rerun mutation testing.

The [reachability review](reachability.csv) partitions missed lines by source and reason. It flags confirmed unused helpers, explicit traps, assertion paths and the unsafe migration alongside unresolved gaps. Entries marked open, private comparison, duplicate repair, timeout, race or fault, descriptor dependent and fault injection still need investigation. The [domain reviews](../resources/reviews.csv) record evidence for previously unresolved lines. Some are now covered. A proposed test or fixture in the review is only credited when its line executes. Nothing in this file alters the denominator. Source line references apply to the pinned revision. Review the classifications after any baseline change.

The Swift baseline binds the manifest, 244 sources and the synthetic peer fixture by SHA-256. Review changes before explicitly updating the baseline by running `python3 scripts/baseline.py --record`. The original pilot documents are historical. The [progress report](progress.md) and [coverage table](coverage.csv) update on each successful Swift conformance run.

## Skip review and original targets

The original report excluded all 1,108 misses. Removing eight entries returned 23 lines to the denominator. REV-media-contexts also reached StorageBox.swift lines 81–83 via the real logger, so the obsolete three-line exclusion was removed. The remaining 1,082 [exclusions](../resources/skips.tsv) still require platform and source review. A fingerprint match cannot prove unreachability.

### Eight reviewed groups

D04-released-timer exercised one of the 23 lines in unmodified Postbox. The remaining 22 lines have separate experiments on a disposable copy. Run `python3 -B scripts/faults.py` from this package. The [runner](../scripts/faults.py) checks the baseline, copies the Swift sources, inserts test dependencies only in the copy and runs a distinct Cargo target. [Rust](../tests/faults.rs) requires exactly one expected fault marker for each injected process, none for controls and one complete reply per operation. All 14 cases passed. The copied profiles are grouped by injected condition and discarded with the workspace. They contribute zero lines to coverage and zero cases to the portable catalog.

| Pinned locations | Observed behavior and remaining limitation |
|---|---|
| Postbox.swift 4141 | D04-released-timer runs the unmodified weak completion on the original queue after owner teardown. Deinitialization cancels the scheduled timer. Natural delivery during cancellation remains unproven. |
| MediaBoxContent.swift 166–167 | [export-close](../tests/faults/io.rs) closes the real export descriptor once and supplies an invalid descriptor to the final close. The failed export preserves both source and prior target, removing the temporary file. A live descriptor reporting delayed writeback failure requires OS support. |
| MediaBoxEncryptionMigration.swift 268–274, 281, 286–287 | [clock-ctime](../tests/faults/clock.rs) holds the first ctime steady and controls the retry clock. Two equal timestamps reject the probe. An advance succeeds only with the same inode. Replacing it through the real afterWait callback fails and leaves the probe directory empty. Local renames normally advance ctime immediately. |
| MediaBoxEncryptionMigration.swift 566–567 | [migration-sync](../tests/faults/io.rs) supplies an invalid descriptor to fsync after writing and truncating staging. There is one failed migration, no commit, unchanged plain bytes and metadata, and no staging file. A real late sync error on a valid local descriptor is unavailable. |
| MediaBoxFileCipher.swift 285, 321 | [pread and pwrite](../tests/faults/positional.rs) receive EINTR before progress and after two bytes. Rust checks every offset, length, return, payload and surrounding byte. A local seekable file does not reliably block for a signal. |
| MediaBoxFileContextV2Impl.swift 796–797 | [overlap-sync](../tests/faults/io.rs) changes only the descriptor used for fsync after a successful overlap rewrite. The failed sync preserves the ciphertext, decrypted bytes, range map and metadata and leaves no rotation file. Earlier write or rename failures cannot establish this branch. |
| TimeBasedCleanup.swift 223–225 | [clock-dirent-unknown](../tests/faults/clock.rs) supplies DT_UNKNOWN and lets lstat classify real entries. The symlink target survives untouched. The directory loses only its expired file, retaining the threshold-equal file. The local filesystem reports concrete entry types. |
| TimeBasedCleanup.swift 311 | [clock-dirstat-fast](../tests/faults/clock.rs) supplies a real flag-zero query result for the first request. Rust checks allocated blocks times 512 and no fallback request, plus both failed requests on a missing directory. Native fast queries returned ENOTSUP on this volume. |

The [full run](target-results.csv) reached 41 of 46 original targets. The 15 [isolated cases](individual.csv) reached 36. Full-run misses include Coding.swift:2010, SqliteValueBoxReencryption.swift:627, SqliteValueBoxReencryption.swift:628, TimeBasedCleanup.swift:311, TimeBasedCleanup.swift:593.

## How to interpret the result

Each percentage counts distinct Swift source lines with positive execution counts divided by distinct mapped lines in the instrumented macOS Debug build. Every source in the inventory must match the SwiftPM build list and the checkout. Files with no counters stay listed. Regression failures and incomplete process profiles receive no credit. The three portable failure cases require verified Swift diagnostics and complete continuous profiles. Queue timing, dictionary iteration, randomized index selection and logging can move the count slightly between runs. Each report uses the latest complete run. No union across runs is used. The [12 files without counters](../resources/no-counters.csv) contain declarations, imports or no code. The reporting script checks that list on each run.

Rust sends each operation without its expectation. It compares complete JSON replies, including array order, nulls, missing keys, and empty event sequences. JSON object key order is immaterial. Some probes collect callbacks in reads. The adapter uses public and internal Postbox APIs and the checkout's synthetic peer fixture. It runs against temporary databases without account data. A passing case proves only the observations it checks. Most scenarios capture current behavior. The intended behavior of known defects needs a separate decision.

Each row in the behavior register uses its fully qualified Rust test name as its unique ID. Short case labels are local to their traces. For example, RG01 through RG06 are used in both the range and index-rule modules. Identify a replay by its file, store sequence and step.

The Rust tests define the inputs and expectations. The runner exports temporary traces for checksum verification and removes them on exit. The authoritative checks also include Rust predicates, such as the size relationships in D02-query-size and the exit code and reopen check in P03. One additional Rust test deliberately damages replies to check the comparator. The hash manifest detects fixture drift. Review both the test code and the affected trace before updating any hash.

## Blockers for an exact rewrite

| Reproducer | Evidence | Decision or next action |
|---|---|---|
| `album_should_rejoin_after_separator_is_deleted` | After deleting message 2, lookup returns the album [1,3]. The live and fresh views still show two groups. HB06 records the discrepancy. | Decide which grouping the replacement must show. The regression requires a single album. |
| `vacuum_should_succeed_after_size_query` | Querying size and vacuuming on the same handle traps at SqliteValueBox.swift line 2667. | Investigate the lifetime of the page-count statement. Preserve the same-handle test alongside the passing reopen scenario. |
| `pinned_folder_should_survive_archive_move` | The regression triggered the duplicate-index trap at ChatListViewState.swift line 1130. | Replay repeatedly after fixing the ordering issue. A single pass cannot clear this defect. |
| `unequal_namespaces_must_not_each_precede_the_other` | Two invalidation keys for the same peer in namespaces 0 and 1 both compare less than the other. TG05 freezes both booleans. | Restore strict ordering in InvalidatedMessageHistoryTagsSummaryTable.swift line 23 before relying on sorted results. |
| Upgrade 18 to 19 | Source inspection shows an eight-byte lower-bound key at line 36 of PostboxUpgrade_18to19.swift, aliased at line 51, with writes at offsets 8 and 12 at lines 107–108. | The populated-history guard `p1histmig_upgrade_18to19` verifies the Debug assertion at ValueBoxKey.swift line 56. Empty history upgrades normally. Successful populated migration remains blocked. |
| Adapted single-value coding | AdaptedPostboxEncoder.swift line 93 and AdaptedPostboxDecoder.swift line 180 lead directly to precondition failures. The corresponding containers have unimplemented methods. | Define supported behavior or remove obsolete code before requiring normal execution through these paths. Keep all measured lines in the denominator. |

Fresh synthetic stores emit SQLite diagnostics about missing table t19. The suite also exercises intentional error paths. Investigate diagnostics separately before release. There is no test result for other platforms or release builds.

## Compatibility decisions found in the expanded suite

- REV-tx-custom-hole-reset explicitly closes the seeded regular range before adding 12–13. Both custom ranges disappear after reset and restart, but the initialization flags are false for the plain tag and true for its masked variant. The masked writer uses 25 bytes at MessageHistoryMetadataTable.swift line 137. The cleanup scan requires 21 at line 527. This records observed behavior and leaves intended semantics open.
- REV-notice-cache verifies that the clean notice object still returns cafe after the backing row changes to beef and clearMemoryCache runs. A fresh object returns beef. NoticeTable.swift line 87 only checks for pending changes.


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
2. Resolve the regressions above with the Postbox owner. Keep compatibility fixtures and intended behavior distinct during each fix. Review the unverified API inventory and check that each source mapping has independently specified Rust observations. Include termination after commit before acknowledgment and interruption during page writes.
3. Publish portable command schemas and storage fixtures. Separate internal diagnostics from required external behavior. Exercise each portable contract against deliberately faulty implementations and reject surviving mutations.
4. Run the same Rust expectations against an independently built replacement. Exchange databases in both directions, including upgrades, crash recovery and byte-level checks. Require zero unexplained differences and all [acceptance gates](../docs/acceptance.md).

No production source was modified. The strict command checks line, function and region coverage, branch measurement, reference and public API evidence, migration and storage inventories, and intended regression outcomes. Release approval also requires the outstanding behavior audit and replacement rehearsal.
