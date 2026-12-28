# Reference run on December 27–28, 2026

The implementation under test is TelegramCore tree `a7449d315b1c19a110b715d5a279b8ea30bf07f6` at `32c67f0439d687ab81fb288ec40ca7df5f9d5e8b`. The inventory verification matched all 1,591 files across 520 packets. No Rust replacement has been measured.

## Rust-driven measurement

The linked suite has 3,294 Rust tests in 418 modules. Each module passed on macOS in its latest verified batch. One LeanSyncCore topic list case timed out once under load and then passed three times alone.

The simulator ran part of this suite. In the latest run 264 of 266 tests passed. The two failures came from test timing: a reply arrived before the fetch was disposed, and two reachability streams started at different moments. Both tests were corrected and pass on macOS, but have not run again on the simulator. Modules without platform differences still await their simulator run.

The simulator measurements recorded 167,081 of 203,451 instrumented TelegramCore lines (82.1235%) with hits in 758 files. This total joins several runs of the same production sources.

An earlier batch had 727 tests, and all of them passed on macOS and the simulator. That suite includes 1,325 ordinary fixture records across 59 suites and explicit Rust scenarios for account state, user and group models, peer caches, channel permissions, offline pin requests, channel boosts, folder synchronization, invite links, forum topics, reactions, web views, story updates, message actions, sticker searches, poll requests, gifts, Stars, payment forms, cached peer refreshes, translations, invitations, reply threads, communities, story lists, admin logs, contact sync, multipart transfers, web previews, themes, enqueue and resend, quick replies, group calls, browser settings, peer photos, authorization, memberships, peer operations and statistics, bot menus, temporary messages, history import, sparse lists, standalone sends, store receipts, view tracking, both sync hosts, auctions, sticker installation, pending delivery, interactive reads, story viewers, peer reports, peer data, feed pagination, message search, message updates, pending uploads, call broadcasts and rosters, gift mutations, entities, media files, structured documents, polls, composer edits, reply records, secret state and suggested posts.

That earlier batch recorded 77,346 lines (38.0170%). Only the bridge entry ran in the 747 fresh processes. The [Rust-only inventory](rust-gaps.csv) excludes prior Swift test profiles and standalone extracts. Another 35 ordinary records passed on macOS in the separate audio transcription target. This leaves 248 ordinary records awaiting linked verification. All ten macOS-only Rust transcription tests passed, including request and update ordering, early completion, and error delivery. These results do not change the simulator line counts. Use this measurement to track progress toward portable contracts. Lean coverage is reported separately below.

Two earlier macOS runs with three concurrent hosts had intermittent failures. The malformed CDN redirect case observed a third identical master request where two were expected. The story folder mutation case timed out waiting for a state emission. A subsequent three-host simulator run also timed out in three payment cases and story pagination. The channel invitation trace now waits for the asynchronous membership refresh before checking its exact bytes. All 658 tests passed with two concurrent hosts on each platform. The later 727-test batch passed with two concurrent hosts on macOS and four on the simulator. The intermittent timeouts and duplicate multipart request remain open for investigation.

The original 1,179 macOS methods passed independently across 169 classes after sharing the observer functions with Rust. Their hits are excluded from the Rust-only inventory.

## Standalone and historical Swift measurements

| Check | Result |
|---|---|
| Cargo integration tests | 292 passed in debug and 293 in release, including one shared corpus traversal per build |
| Debug replay | 1,608 ordinary cases, 21 traps and 2 exceptions passed twice |
| Optimized replay | 1,608 ordinary cases, 16 fallbacks and 2 exceptions passed twice |
| Comparator | Seven tests passed. A deliberately failing candidate also failed the Rust test as expected. |
| Linked SwiftPM | 1,179 tests passed, including macOS audio file validation |
| Linked simulator package | 1,178 tests passed. The package alone covered 101,701 of 203,451 instrumented source lines (49.988%). |

Both Rust suites also check the same 300 sequence classifications using a shared expectation table. It covers cursors and endpoints from 0 through 4, counts from 0 through 5, and both values of the prior-hole flag. Swift also checks a combined span crossing zero.

The macOS suite passed in one process and in 169 separate class runs. The isolated runner verified every discovered method by name. Five more runs of the theme class passed after changing temporary store cleanup. The earlier SQLite assertion remains on the review list.

These counts overlap. Do not add them. The 70 replay suites exercise selected ranges in 89 files. They hit 6,587 of 6,860 measured lines in debug and 6,624 in release. Of the 236 unhit optimized lines, 221 are in the composer extracts. See [review items](../BLOCKERS.md) for earlier gaps. None are subtracted from the totals. The full simulator export measured 854 of 864 tracked Swift files. Line hits do not establish branch, persistence, transport, timing or implementation parity.

The linked package alone hit at least one line in 501 source files and every instrumented line in 81. Standalone Rust contracts are portable across candidate executables. Direct XCTest assertions on Swift types still need a compatible binding or corresponding portable fixtures for the rewrite.

Twelve composer records check UTF-16 edits, quote boundaries, checklist splits, code and pull quote line breaks, off-axis tables and details, caret offsets, and entity retention. The standalone adapter uses placeholder types for media and buttons. Only the linked test exercises real media files and button labels during custom emoji resolution.

Twelve saved-tag fixtures run through both the Swift module and the Rust replay. They check legacy hashes, reaction precedence, ordering, title presence, count bounds and malformed records. The offline store test also checks the RPC payloads and local changes after a rejected title update.

The 98 ordinary notification sound fixtures check all 31 built-in cloud mappings in both directions, signed identifier boundaries, unknown identifiers, local sound tokens, equality and fallback behavior. The linked module and standalone Rust suite replay the same records. An additional unknown stored type asserts in debug and falls back to the default cloud ringtone under optimization.

The 21 shared secret chat state cases exercise layer edits, operation indices, session comparison, and ordered key selection. The same observation function runs in both the extracted reference and linked module. Linked Postbox tests also inspect persisted bytes separately because model equality can ignore stored fields.

Browser settings tests check explicit and absent deletion targets, duplicate domains, hash invalidation, signed 64-bit fields and typed JSON decoding from Rust. Linked tests verify stored preferences, cache-first emissions, frozen account responses, update ordering and exact request bytes.

The upload test passed in 12 additional isolated simulator processes with the main file response scheduled 100 ms after the thumbnail acknowledgment. These repeats do not contribute to coverage. See the review list for the unresolved concurrent case.

Seven shared reply records check packed identifiers, legacy quote flags, nullable fields, binary poll options and task precedence against the typed adapter and linked Postbox. Four additional debug cases run in isolated processes and require a checked integer conversion trap. The Rust candidate must report the corresponding failure without crashing.

Suggested post records use the same observation function in the standalone reference and linked tests. The fixtures cover conflicting decision flags, minimum scheduling time, explicit null storage and both currencies. A fractional TON amount triggers a debug assertion. With optimizations the stored fraction survives, while the outgoing amount has no fractional field. The additional release-only Rust test locks that difference.

## Observations to review

- A topic needs a top message for Postbox to keep its metadata. Setting bundled modern sound 3 on an existing topic produces cloud ringtone ID 5078299559046677211 on reload. The notification request uses that cloud ID. The fixture verifies the saved thread, its parent chat and all five request payloads.

- The transcription cache and application collection zero both use ID 64. The namespace suite preserves that numeric overlap. Actual key conflicts depend on how callers use these collections.
- Decoding cached groups preserves the inviter but leaves it out of the derived peer set. The cached group legacy fallback test deliberately supplies an incompatible theme payload. Postbox logs a decoding diagnostic and then reads the legacy theme.
- An on-demand statistics graph loses its token on round trip. Updating an image's partial reference drops emoji markup. These are recorded behaviors, pending a decision on whether future code should preserve them.

## Environment

The isolated reference build used Xcode 27.2, Bazel 9.4.0 and a reused arm64 simulator on runtime 27.2. The source pin requests Xcode 27.1 and Bazel 9.2.0. Local compatibility options included `--noincompatible_disallow_empty_glob`, `--linkopt=-fprofile-instr-generate` and per-module Swift compiler flags `-Wwarning,ImplicitStrongCapture` for Postbox and TelegramCore. No production file was patched. The SwiftPM run used generated dependencies in a private copy and the local macOS 12 deployment override. SwiftPM warned about SSignalKit paths and the newer XCTest libraries. This run does not verify deployment on macOS 10.13.

Use the [runbook](OPERATIONS.md) to regenerate line gaps. The reference suites and the package share code paths. Only a union of compatible profiles can measure the total.

## TelegramCore simulator runs

All four configurations executed the same 2,365 discovered methods on the same existing simulator. The default ran through Bazel. The other three ran the identical instrumented XCTest bundle with the environment from their BUILD targets. The [matrix](matrix.csv) records the outcome by test.

| Configuration | Passed | Skipped | Failed |
|---|---:|---:|---:|
| Default | 2,107 | 258 | 0 |
| LeanSyncCore | 2,335 | 30 | 0 |
| OneMachine | 2,339 | 26 | 0 |
| SwiftIndex | 2,092 | 273 | 0 |

The four configurations cover 60,825 unique instrumented Swift lines. Their union with TelegramCoreRust covers 139,458. The three opt-in runs of ServerModelDifferentialTests.testModelAgreesLong, TruthSessionTests.testRandomSessionsLong and WorldRunTests.testWorldRunsLong all passed with MODEL_SEEDS, TRUTH_SEEDS and WORLD_SEEDS set to 1-20. They add 103 unique lines to both measurements.

The three manual history benchmarks passed on the existing simulator under optimization. All 2,365 methods have at least one passing result across the four configurations and six supplemental cases. This measures test execution only. The optimized build used swift.enable_testing and a per-module -DDEBUG for TelegramCore because the included SimBind tests reference queueForTesting. These runs do not establish release performance.

The [gap inventory](gaps.csv) includes the seeded runs in the baseline. It lists every tracked source and its unhit ranges. The baseline hits 60,928 lines. The new package adds 78,633 for a total of 139,561 of 203,451 (68.5969%). Of 864 Swift sources, 118 have every instrumented line hit, 546 have partial results, 190 have no hits, and 10 have no counters.

We count unique file and line pairs in LLVM DA records. Compiler function summaries can count one line many times across specializations. The six exports contain 114 counters outside the signed 64-bit range in Utils/Log.swift and ApiUtils/TelegramUser.swift. Those observations cannot establish hits. Independently valid hits still count. Generated sources, dependencies, optimized benchmarks, probes and separate macOS results are outside this simulator metric. Repeated SQLite diagnostics and the two debug benchmark crashes are in [the review list](../BLOCKERS.md).

## Lean SyncCore

The [LeanSyncCoreRust package](../../LeanSyncCoreRust/README.md) measured 192,488 of 227,927 generated C lines (84.45%) across 62 of 62 production modules and 14,724 of 15,814 branches (93.11%). All 759 Rust tests passed in each of three configurations. These include real Lean model worlds and state-machine decisions, separate from simulator host integration. Keep this denominator separate from Swift. No candidate implementation has been evaluated.

The 1,251 tests include exact diagnostic representations and ordinal mappings for generated Lean constructors. These are separate from network encodings. The [coverage notes](../../LeanSyncCoreRust/README.md) explain how compiler specialization affects the results and how to generate the inventory of uncalled functions.

The full Lake run completed all 667 build jobs for SyncCore, SyncCoreTests, ModelTests, SchedEquiv, Proofs and BindingsFixture. This includes the long HistoryWorldTests run and 195 proof modules. Existing lint warnings were present. The optimized Bazel build also passed the proof axiom check. These results do not add hits to the generated C profile.
