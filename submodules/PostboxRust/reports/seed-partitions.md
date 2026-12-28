# Seed partitions on the current Swift implementation

This review covers the operations modeled by the 15 [seed generators](extended-review.md). It examines empty state, duplicate input, boundaries, adversarial order, invalid input, failure and restart separately. One witness establishes a particular outcome. It cannot establish all inputs, every public overload, unmodeled errors or replacement parity.

The [partition register](../resources/outcome_gaps.csv) records 99 checked cells, six unsupported cells and zero unresolved cells within this review. The 46 supplemental schedules passed with 210 steps, 20 process reopens and 2,963 rejected changes to responses. Of these cells, 98 link to supplemental schedules and one links to existing conformance tests. The 15,000 generated sequences independently passed with 141,703 steps and 768 reopens. Their receipt ledger matches the previous run byte for byte. The three real migration interruptions and two simulated file-damage tests passed separately.

## Evidence map

| Models | Review of prior generator and public contract | Rust schedules |
|---|---|---|
| D01–D04 | [28 decisions](../resources/part-core.csv) | [Coding, storage, upgrades and preferences](../tests/seeded/part_core.rs) |
| D05–D10 | [42 decisions](../resources/part-social.csv) | [Holes, indexes, read state, chats, operations and peers](../tests/seeded/part_social.rs) |
| D11–D15 | [35 decisions](../resources/part-content.csv) | [Partial files, stories, collections, history and utilities](../tests/seeded/part_content.rs) |

Each row gives the specific check, a one-based witness step where applicable, and its rationale. The [witness table](partition-witnesses.csv) records the actual operation and reads. A single step may witness several outcomes. For example, D06 reads exactly 1,000 IDs after exceeding the range cap. D03 reopens a store after migrating it and checks the version, client ID, preference bytes and conversion flag. D11 checks sparse ranges and actual bytes across close, reopen and reset. A failure can be a rejected update, missing result or an unchanged state after a failed operation. A missing key does not establish an operating system error. D02 passes synthetic errno values to the existing counter helper. It also closes an uncommitted database and checks the actual persisted rows.

The [Rust runner](../tests/seed_partitions.rs) uses a new synthetic store per schedule. The [shared process driver](../tests/seeded/runner.rs) sends only operations and identifiers. Rust compares the complete ordered response against independently constructed values. It replaces each read leaf, including empty containers, and each events array and status in turn. The same comparator must detect each change. Each original response is restored and checked before recording. The [catalog](../resources/partition-models.csv) binds the operations and expectations by digest. The [verifier](../scripts/seed_partitions.py) checks the exact matrix, catalog order, observations, reopen counts, control paths and witness steps. The [receipts](partition-receipts.csv) count each schedule once.

The D04 interruption row uses two existing [Rust conformance tests](../tests/conformance.rs). P03 exits 77 during a write and reads the previous value at step 3. P05 exits 78 after commit and reads the new value, a preserved neighbor and an absent key at step 4. Both require a fresh process. The verifier separately checks these two receipts against reversed commit outcomes. They contribute two witness rows for one partition and zero supplemental schedules. Neither exit is represented as a successful adapter reply.

## Limits

Six of the 105 reviewed cells have no corresponding recoverable outcome in these models. D01 coding and D15 in-memory utilities have no persistent state. Invalid ranges in D06, tag or index overflow in D09 and unrepresentable peer IDs in D10 violate preconditions or checked conversions. D15 search assumes sorted input and the typed dictionary defines no invalid-input rejection. These six cells earn no runtime credit. D04 accepts opaque preference bytes, so its invalid-data check verifies exact preservation. The wider [obligations](../resources/outcome_gaps.csv) remain independent.

## Failed development run

The [first pilot](partition-pilot-failures.json) passed 12 domain tests and failed three. Each record retains the attempted schedule, expected and observed evidence, and zero-based failure index. No failed run contributes to the result.

- SP-D02-failure step 4 returned zero counters throughout under the nested sandbox. EIO increments the persisted counter in SqliteValueBox, while EPERM leaves it unchanged. The atomic write uses an optional error path. Its exact error was unavailable. The same unmodified expectations passed in the standalone execution environment. The difference does not establish the cause.
- SP-D11-sparse step 7 observed two additional remote-zero notifications from the active status subscription across consecutive resets. The final schedule keeps the subscription and asserts both callbacks along with the local status, completion, bytes and empty reset state.
- SP-D14-history step 3 requested one entry and triggered the existing precondition at MessageHistoryViewState.swift line 1365. The minimum supported count two checks IDs 2, 4, 5 and 7, earlier cursor 1 and no later cursor. The failed count-one request stays in the pilot evidence.

The second pilot passed all 15 domain tests. The [original seed failures](seed-failures.json) and [prior timeout and SQLite findings](adapter-failures.md) remain separate. No deadline or skip list changed.

## Reproduction

From PostboxRust, run `python3 -B scripts/behavior_scope.py` and compare `python3 -B scripts/seed_partitions.py --print` to resources/partition-models.csv. With POSTBOX_SWIFT pointing to a built current Debug probe, set POSTBOX_PARTITIONS to an empty directory and run `cargo test --offline --locked --test seed_partitions -- --test-threads=3`. The complete evidence verifier also needs conformance export and observed receipts for P03 and P05. Run `python3 -B scripts/behavior_run.py` for the integrated schedule and `python3 -B scripts/verify_behavior.py <directory>` for the real Swift evidence. Adding `--strict` also rejects open obligations.

## Fresh run at 3c1574a8b6

The offline Debug run passed all 6,643 conformance tests once in three disjoint groups, 213 diagnostic guards and four unchanged regressions. The verifier checked 9,258 Swift batches plus 213 guard profiles. The 6,642 trace files contain 30,754 requests and 30,751 replies. Three intentional process exits have no ordinary reply. The request corpus, behavior register, skip ledger and comparison ledger matched their pre-run copies byte for byte. All 1,127 profile links and five no-op invariant links passed. The 90 seed and 50 page evidence controls passed separately. In disposable receipt copies the verifier rejected ff in P03 and aa in P05. The supplemental tests did not contribute profiles to the Swift line measure.

The fresh [raw measure](progress.md) was 53,692 of 54,802 mapped lines. Only MediaBoxFileCipher.swift lines 623–624 changed from missed to observed since the prior run. This is run-to-run variation in the existing suite and earns no seed partition credit. Strict coverage still reports 1,110 missed lines, 266 functions, 813 regions and no branch counters. The earlier P2C-PITR-06, P1M07 and P2MB44 findings remain unexplained.

| Evidence | SHA-256 |
|---|---|
| Behavior scope | 18859524c5bf84aa2c62306a36222a035456ad7087b49a84e7900442d8873381 |
| Swift probe | 6bf80e836535468cefa0e5602c17050bce1e88311178ff1043995171b59e254d |
| Comparison ledger | 40ec0b9a98cffb3aec9c0457900048ff7c80f775eaccd5bb1240a823ef114663 |
| Supplemental receipt ledger | 5106e68cb536ec44989ac70c990d8c3ad45568be90debbd216996e9179bcf15b |
| Witness table | 09efd6223a472c78856f4816c5513e76f35bc75d106911402af3ba77dc38fc0d |

The existing adapter controls rejected all 118 changes in 116 tests and both chat-operator changes. The group verifier also rejected 13 evidence changes. All 20 tests on a disposable modified copy passed and all 22 mapped fault sites were observed there only. The unmodified Swift verifier passed. Its strict mode rejected nine other outstanding obligations. The reference, API, migration, storage, skip and verifier checks passed. SwiftPM warned about the existing SSignalKit dependency identity conflict during local compilation.
