# TelegramCore reference results

## Controlled event ordering at 3c1574a8b6

[Focused verification](bounded/README.md) passed 27 of 34 launches. Three subscribers observed call termination before dropping and four folder checks lost a queued pull. Twelve independent sponsored-message checks passed and 15 altered observations were rejected. The strict verifier reports the seven failures. The previous full run remains separate.

## Isolated schedules at 3c1574a8b6

[The latest linked run](isolation/README.md) recorded 4,418 of 4,420 passes. Independent schedules reproduced missing call states, a call crash and lost folder pulls. Exact TL checks confirmed a fixture width error. The strict gate remains red.

## Linked follow-up at 3c1574a8b6

[The follow-up](fill/README.md) records 4,417 of 4,420 linked passes. Both sparse completions passed and all 5,503 raw profiles were nonempty. The strict gate rejects call confirmation, folder-log cleanup and secret-chat creation failures.

## Earlier run at 3c1574a8b6

[Current results and evidence](current-results.md) record 4,419 of 4,420 linked passes, all three eight-thread stress rounds, both standalone configurations and the focused simulator run. Behavioral sign-off remains blocked. The following results describe earlier revisions.

## Story reaction delivery fix

The [controlled schedules](concurrency.md#story-reaction-delivery-fix) reproduced a fast read losing its value when completion overtook delivery on the list queue. Both original reaction tests and the new ordering test passed ten focused rounds, **30/30**. The [three eight-thread rounds](story-reaction-fix.csv) passed **126/126**, including all 41 prior tests and the new contract each round.

## Channel lookup fix

The [offline comparison](concurrency.md#channel-lookup-fix) reproduced the two expected failures before the fix. Afterward the unchanged strict test, six controlled schedules over ten rounds and 66 related checks passed. All 60 channel executions passed in the [three eight-thread rounds](channel-lookup-fix.csv). The wider run passed **121/123**. Two story-list assertions failed on a missing reaction in that earlier run. Historical coverage totals below have not been recomputed.

## Unstored channel follow-up before the fix

[Three controlled schedules](concurrency.md#unstored-channel-lookup-before-account-replay) passed **30/30** repeated executions. The channel send consults Postbox before account replay can persist the usable peer from a push. With a missing or hashless peer, it returns unavailable without sending a request. Replay then stores the hash but no request follows by the second drain. A usable stored peer fetches the exact difference from PTS 1. This reproduced the production ordering defect. The original strict test failed twice in the [wider run](channel-lookup.csv), which passed **112/114** executions across 38 IDs. No other test failed. Discovery rose to 4,407 tests including 4,368 linked. The focused profiles remain separate from the full-run totals.

## Focused concurrency follow-up

[Controlled schedules and commands](concurrency.md) explain the original thumbnail, progress and pinned-list discrepancies. The seven focused tests passed 70/70 executions across ten concurrent rounds. The paired story subscription test also reached the weak-owner return at `StoryListContext.swift:532` in isolation. The wider four-module run passed **102/105** executions. In every round, `core_chan::a_push_for_an_unstored_channel_asks_its_difference_from_pts_one` timed out. A separate serial pass does not resolve this failure. The original test remains strict. Diagnostics reached a production input-channel lookup failure before any channel request.

Cargo discovered 4,404 tests across six targets, including 4,365 in the updated linked target, three more than in the full run below. The follow-up executed 35 distinct tests under load. The earlier full-run counts and [raw gaps](rust-gaps.csv) remain a separate measurement. No follow-up hits were folded into that profile.

## Full verification on December 28, 2026

The source pin is `6e7316a65a86d12d545fa9186b83a8bedae25709` with TelegramCore tree `faaffc5de61b912e874dcf7095f407a725a71514`. All 1,593 clean archive entries matched the 521 packets. The checkout's local TelegramCore package warning override was preserved. The SwiftPM runs used Xcode 27.2 on arm64, a macOS 12 build target and a 27.2 simulator. See the [offline commands](verification.md).

**Behavioral readiness remains unquantified.** The source catalog has no complete decision and outcome inventory. A line can cover a guard without exercising both results. The checked-in gaps retain every instrumented line. Neither the simulator, standalone extracts nor any previous run contributes hits to the macOS measurement. No candidate implementation ran.

**All 4,401 discovered macOS Rust contracts passed across attempts.** Five first-run failures are detailed below. No macOS tests were ignored. All 856 instrumented production files had hits. Nine additional files had no counters.

| Current macOS SwiftPM profiles | Hits | Lines | Misses | Line coverage |
|---|---:|---:|---:|---:|
| Ordinary contracts and retries | 200,985 | 203,597 | 2,612 | 98.7171% |
| Including isolated Debug traps | 201,534 | 203,597 | 2,063 | 98.9867% |

The [raw inventory](rust-gaps.csv) gained 23 line hits and lost one compared with the previous union. In this full run the new miss at `TelegramEngine/Messages/StoryListContext.swift:532` was a weak-owner return after subscription delivery. Its earlier hit is evidence against treating that timing as impossible. Of the 2,063 misses, 1,967 match historical dispositions and 96 match the [additional review](review.csv), including this new miss. Neither list excludes any line. The historical matches include 1,231 labeled dead code, 477 impossible type, 181 released owner, 29 race, 18 other platform, 12 Debug, 12 system failure, six crash guard and one long timer. The remaining one in the timer range is a weak-owner return. The labels do not prove unreachability.

Two additional cases recovered four lines missing in an intermediate run. `engine_invite_edges::an_absent_peer_or_admin_finishes_the_first_invitation_page_without_an_rpc` checks both lookup failures and an empty loaded page with no request. `input_cache_eviction::fresh_group_media_does_not_block_expiration_of_its_old_story` checks that the story expires while fresh media and the current story stay in storage and on disk. All eight invitation edge tests and four cache tests passed. The focused disk-read failures and a 24-test serial selection also passed.

### Disposition of the previous 2,085 misses

[Reconciliation](reconcile.py) verifies every Swift source digest and packet and checks range counts against the raw 203,597-line denominator. On the original macOS inventory, 1,979 misses match the historical [catalog](unreachable.csv). Another 114 catalog lines were outside the original miss set. Its descriptions remain hypotheses. In particular, the long timer was testable and a released owner can be observed between queues. The [additional review](review.csv) maps all remaining 106 misses to current call sites and Rust test identifiers. A linked test listed next to an unhit branch exercises its surrounding behavior.

| Original misses | Evidence |
|---:|---|
| 92 | The [statistics](stats-audit.md) and [telemetry](telemetry-audit.md) contracts check suppression on macOS and positive effects on the simulator. All 92 locations had positive simulator counters. They comprise 49 statistics, 24 reporter, seven recording policy, one network initialization, five split test and six app log lines. |
| 3 | `history_preload::releasing_the_manager_before_delayed_items_arrive_prevents_fetches` and `z1_exec_misc::teardown_between_outbox_completion_and_queue_delivery_drops_deferred_notifications` reached the delayed list, dispatch and outbox guards. The latter compares release against a surviving owner and records order, chosen log indices and lifetimes. |
| 6 | `x6_values_traps::crashes_on_impossible_values` checks the uninitialized logger assertion at line 120. Debug abort credit after that line cannot prove fallback behavior. The separate optimized Rust extract `unregistered_reads_create_distinct_silent_redacting_loggers` tests the fallback. |
| 5 | Two post-error removal lines in the multiplexed manager, one missing pending-message context, one file-system fast path and one encrypted result from the unencrypted transcription uploader. See [review.csv](review.csv) for preconditions and [transcription tests](transcription-audit.md) for the observable RPC errors. |

The simulator ran two disjoint selections of 13 and 29 tests. All 42 passed, including a SwiftPM CloudData availability check. CloudData is absent from this graph, so its constructor remains untested. The two selections hit 8,878 of 203,522 simulator lines. The network statistics file had 75/75 hits and the reporter 153/157. The first scheduled report ran after a real minute. The 15-minute recurrence, simultaneous reporting by multiple accounts, a released Postbox during flush and an interrupted regular-file write remain open.

### Files with no macOS counters

| Source | Inspection and related evidence |
|---|---|
| `ApiUtils/EncryptedMediaResource.swift` | Only a decryption protocol. `secureid_files::a_secure_file_resource_describes_its_location_and_decrypts_with_the_access_context` exercises a conformer. |
| `MacOS/GroupReturnAndLeft.swift`, `TelegramEngine/Messages/FeedHistory.swift` | Empty. |
| `State/Sync/DifferenceOutcome.swift` | Six enum cases without executable bodies. Related consumers include `core_exec::slices_are_continued_and_channels_too_long_are_recorded_as_owed_and_reset` and `z3a_state_mgr::fetch_difference_handles_consecutive_too_long_auth_key_duplicated_and_slice_race`. Consumer branch completeness is open. |
| `SyncCore/SyncCore_TelegramMediaResource.swift`, `TelegramEngine/Peers/OpaqueChatState.swift` | Protocol declarations. Conformer serialization and equality need separate evidence. |
| `TelegramEngine/Stickers/InlineStickers.swift`, `Utils/StringFormat.swift` | Imports only. |
| `TelegramEngine/Utils/TempBox.swift` | Aliases for Postbox types. `enginemore_storage::buffered_fetch_delivers_one_temporary_file` checks one consumer. |

### Discovery and skips

The historical [XCTest matrix](matrix.csv) has 2,365 IDs. The default, LeanSyncCore, OneMachine and SwiftIndex columns record 258, 30, 26 and 273 skips respectively. Six IDs had only supplemental passes, comprising three ProvedHistoryWrites benchmarks and the long server-model, session and world-seed runs. A source scan of `func test…` declarations by enclosing class or extension found all matrix IDs and 17 additional names. Seven belong to AudioFileTranscriptionTests, seven to LeftOutArchiveTests, two to ChatListHoleFillTests and one to FirstLaunchBatchTests. This scan of 2,382 declarations is neither XCTest discovery nor a rerun. The corresponding Rust evidence includes `transcription::stream`, `z9_transcription` and `archive_recovery`. The first-launch archive test now checks both `core` and `oneMachine` for 400, 500 and −500, including exact state tuples, dialog and pinned page requests, difference and filter bytes, transport policy, stored messages, holes and recovery.

Cargo now identifies the three simulator skips explicitly via `--ignored --list`. They are `acct_sync::a_pushed_transcription_is_published_on_the_desktop`, `z3e_transcription_wait::only_an_unanswered_transcription_times_out_and_a_pending_one_without_updates_stays_open` and `z9_transcription::macos_audio_file_transcription_updates_upload_rpc_and_languages`. The separate transcription target is macOS only. No simulator early return counts as a desktop pass. Candidate failure observations now use stable case IDs, while reference tests still check exact Swift locations, diagnostics and process termination.


### Execution evidence

The six targets discovered 4,401 macOS contracts. The linked target contributed 4,362, composer four, reply_record five, secret_state ten, suggested_post four and transcription 16. The four-thread ordinary run passed 4,363 of 4,368. One restored statistics contract, two new missing-input and cache contracts, the idle timer and 29 serial crash contracts ran separately. Each distinct ID counts once across retries.

| First-run failure | Observation and follow-up |
|---|---|
| `core_chan::a_photo_post_in_a_channel_difference_keeps_its_inline_thumbnail` | Missing thumbnail bytes under concurrency. The same assertion passed in two serial runs. |
| `r5_review::editing_a_cloud_message_with_a_secretly_pre_uploaded_document_sends_the_text_without_media` | An extra progress 100 event preceded completion. The unchanged contract passed serially. |
| `story_more_lists::a_cached_profile_list_shows_pins_in_their_order_then_newest_first` | Observed three pinned-list requests instead of two. The serial rerun passed. See the later controlled schedules above. |
| `resources_engine::http_data_returns_only_successful_bodies_and_encodes_the_url_unless_preserved` | The sandbox denied binding the local server. The same test passed with loopback access. |
| `r7_folders::foreign_entry_in_the_folder_log_is_dropped_before_the_pull` | The pull timed out both under load and serially. The fixture now supplies the online status for its mock connection. Three consecutive runs passed without changing the assertion. |

After the bridge rebuild, all 177 selected linked tests and 16 transcription tests passed. The real `netmore_manager::idle_worker_expires_while_a_busy_target_retains_its_worker` run took 1,223.82 seconds. It checked reuse before expiry, reacquisition after expiry and retention on another busy target. Twelve of the 13 lines previously labeled long-timer ran. Line 404 would require the manager to disappear before its weak callback. The full run also reached request removal on lines 372–373. Which subscriber disposal wins is still timing dependent.

All 104 standalone source fingerprints matched. The 73 replay suites ran every input twice. Debug passed 1,678 cases and covered 7,255 of 7,801 sampled lines across 100 files. Release passed 1,673 and covered 7,302 of 7,801. The separate Cargo runs passed 302 Debug and 304 Release tests. All 20 Python harness tests passed. Counts across these workflows overlap.

## Earlier measurement at `6493349cc1`

The reference at `6493349cc16897e8e7dbd1287448898c7cd6be46` has TelegramCore tree `faaffc5de61b912e874dcf7095f407a725a71514`. The clean archive matched 1,593 files in 521 packets, including 865 Swift sources. Compared with `32c67f0439`, 13 production files and four upstream test files changed. Cargo discovered 4,349 tests in the linked target, including nine in `archive_recovery`. The six Cargo targets passed all 4,382 distinct tests across the initial run and serial reruns. The initial ordinary run passed 4,345 of 4,353. Five archive assertions needed to distinguish the Postbox hole sentinel and the note-only fixture. The chat-list fixture now expects the failed-message mark on the first load as well as subsequent loads. The loopback HTTP test required local socket access. The channel-difference test timed out under concurrency and passed serially. Four trap tests exposed shifted assertion locations. After verifying each site, all 29 trap tests passed serially. The 19 Python harness tests also passed.

| macOS SwiftPM profiles | Hit lines | Instrumented lines | Coverage |
|---|---:|---:|---:|
| Ordinary Rust contracts | 200,963 | 203,597 | 98.7063% |
| Ordinary and debug trap contracts | 201,512 | 203,597 | 98.9759% |

All 856 instrumented Swift sources had hits. Nine more have no counters. Of the 2,085 missed lines in that run, 1,979 overlap the [source dispositions](unreachable.csv) and 106 fall outside them. The largest remaining groups outside that catalog are NetworkStatsContext (49) and NetworkTelemetryReporter (24). The catalog also contains 114 lines outside the current miss set, including platform differences and lines credited by abort profiles. Never subtract its counts from the raw denominator.

The totals combine compatible LCOV exports for the same production sources, including the initial attempts and corrected reruns. After routing the transcription contracts through public engine entry points and adding preload media equality assertions, the two affected modules passed all nine tests and added 11 lines to the union. The weighted figure from `progress.py` is 397,582 / 431,524 (92.13%). It includes the existing Lean generated C measurement of 196,070 / 227,927 (86.02%), which was not rerun.

The linked run used Xcode 27.2, SwiftPM on arm64 macOS and the local macOS 12 deployment override. The offline simulator build lacked the pinned CMake 4.1.2 archive for flatc. This measurement excludes simulator profiles, standalone extracts and the historical XCTest baseline. The ordinary and trap runs share the same production tree. Trap profiles can credit statements after an abort. Keep the ordinary count alongside the union. The historical [dispositions](unreachable.csv) describe source constraints, including branches on other platforms. They do not classify every current miss. In particular, macOS disables legacy app-log events in `AppLogEventCollection.allowsLegacyEvents`, bypassing the network statistics and telemetry paths.

| Behavior | Rust contracts under `tests/linked/` |
|---|---|
| Root commit on archive failure, transport policy, retry limits, durable note, probe backoff, priority and recovery after reopen, reset and first launch | `archive_recovery.rs` |
| Bounds for wire and stored ranges, cloud constructors, secret layers 46/73/101/144 and translation diffs | `entities.rs`, `msg_apiutils.rs`, `secret_in_layers.rs`, `translations.rs` |
| Decimal strings and numbers at and beyond signed 32-bit limits, retaining the message and its valid entities | `calls_message_crypto.rs` |

The isolated macOS SwiftPM Debug bundle passed 65 tests serially across those six modules. Its LCOV export recorded 215 added or replaced source lines, including 171 instrumented lines. The tests hit 169 of those 171 (98.83%). Every changed file had hits. The only misses were `State/LeftOutArchive.swift` lines 52–53. SwiftSignalKit forwards an error only if the retry predicate rejects it or the attempt limit is reached. This probe accepts every error and has no attempt limit. The two lines remain in the denominator.

To repeat the focused run, set `TELEGRAM_CORE_LINKED_BUNDLE` to the instrumented bundle and `TELEGRAM_CORE_PROFILES` to an empty directory. From TelegramCoreRust run

```sh
cargo test --locked --offline --features linked --test linked -- archive_recovery:: calls_message_crypto:: entities:: secret_in_layers:: msg_apiutils:: translations:: --test-threads=1
xcrun llvm-profdata merge -sparse "$TELEGRAM_CORE_PROFILES"/*.profraw -o focused.profdata
xcrun llvm-cov export "$TELEGRAM_CORE_LINKED_BUNDLE/Contents/MacOS/TelegramCoreRustPackageTests" -instr-profile=focused.profdata -format=lcov > focused.lcov
python3 -B coverage_report.py --changed-since 32c67f0439 --output focused.json focused.lcov
```

Sum `covered` and `instrumented` under `changed_files` for the changed-line ratio. The top-level summary counts the whole module. Use a checkout whose production files match the profiled binary.

All 103 extract fingerprints matched. The 72 standalone suites include 19 new entity records and 26 archive records. Each mode replayed every applicable case in two fresh processes.

| Mode | Cases passed twice | Unique extract lines hit | Offline Rust tests passed |
|---|---:|---:|---:|
| Debug | 1,676 | 7,233 / 7,768 | 301 |
| Release | 1,671 | 7,270 / 7,768 | 302 |

The extracts sample 99 files. Archive test doubles expose retry arguments, preference writes and hole selection. Only the linked run exercises actual timers, durable storage and the module together. Keep the two coverage measurements separate.

## Historical reference run on December 27–28, 2026

All figures and source locations below refer to the earlier tree. They exclude the new archive recovery file and cannot establish coverage for the current tree.

The implementation under test is TelegramCore tree `a7449d315b1c19a110b715d5a279b8ea30bf07f6` at `32c67f0439d687ab81fb288ec40ca7df5f9d5e8b`. The inventory verification matched all 1,591 files across 520 packets. No Rust replacement has been measured.

## Rust-driven measurement

The linked suite has 4,277 Rust tests in 625 modules. The tests hold the inputs, order and expected values. Thin Swift bindings only call the compiled module.

| TelegramCore lines on the simulator | Lines | Share |
|---|---:|---:|
| Instrumented | 203,451 | 100% |
| Hit by Rust tests | 201,332 | 98.96% |
| Not hit, with a reason | 2,119 | 1.04% |
| Not hit, without a reason | 0 | 0% |

All 854 instrumented files have hits. Ten more files have no instrumented code. The total joins several runs of the same production sources. The Rust-only inventory at that revision excludes earlier Swift test profiles and standalone extracts.

The historical unreachable.csv lists the lines that no test reaches, with a category and a reason for each range:

| Category | Lines | Meaning |
|---|---:|---|
| dead-code | 1,233 | No caller, or an earlier check always wins |
| impossible-type | 477 | The types cannot hold the needed value |
| released-self | 182 | The owner is released and its work disposed first |
| crash-guard | 106 | Follows a check that stops the process in a debug build |
| race | 29 | Needs an ordering or a chance value that no test controls |
| other-platform | 27 | Runs only on another system or version. The macOS run covers three of these |
| long-timer | 13 | A fixed 20-minute delay |
| system-failure | 12 | Needs the system's random source to fail |
| debug-only | 12 | Needs a launch argument, or runs only in release builds |

These add up to 2,091 lines. Another 28 lines are hit, but the coverage report leaves them out because their counters overflow. The reasons come from reading the source. A second reader checked the dead-code, impossible-type, race and long-timer groups, and every line shown to be reachable got a test. The reasons written with the crash checks had no second reader.

Suites whose name ends in `_traps` check the places where a debug build stops the process. Each input runs in its own process, and the test expects the file, line and message of the stop. The profile is written continuously, so the lines up to the stop count. The compiler also marks the lines after a stop as run. They are not counted here unless another test runs them.

A line hit alone does not prove that every outcome is checked.

The 14 modules with crash checks were added later and ran on the simulator separately: all 30 tests passed.

The complete suite last ran on the simulator before that with eight tests at a time. Of 4,308 finished tests, 4,306 passed. The two failures came from timing under that load. One had a cause in the test, which is fixed. The other, `a_push_for_an_unstored_channel_asks_its_difference_from_pts_one`, passes alone and its cause is not known. An earlier full run had one more failure of this kind, in `editing_a_cloud_message_with_a_secretly_pre_uploaded_document_sends_the_text_without_media`. Use at most four tests at a time.

Two transcription modules run only on macOS. [FINDINGS.md](FINDINGS.md) lists behavior that looks wrong. The tests record it as it is now.

The older notes below describe earlier runs.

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

The [LeanSyncCoreRust package](../../LeanSyncCoreRust/README.md) measured 196,070 of 227,927 generated C lines (86.02%) across all 62 production modules and 14,860 of 15,814 branches (93.97%). All 1,287 Rust tests passed. These include real Lean model worlds and state-machine decisions, separate from simulator host integration. Keep this denominator separate from Swift. No candidate implementation has been evaluated. The [coverage audit](../../LeanSyncCoreRust/coverage-audit.md) explains the lines that stay unhit.

The tests include exact diagnostic representations and ordinal mappings for generated Lean constructors. These are separate from network encodings. The [coverage notes](../../LeanSyncCoreRust/README.md) explain how compiler specialization affects the results.

The full Lake run completed all 667 build jobs for SyncCore, SyncCoreTests, ModelTests, SchedEquiv, Proofs and BindingsFixture. This includes the long HistoryWorldTests run and 195 proof modules. Existing lint warnings were present. The optimized Bazel build also passed the proof axiom check. These results do not add hits to the generated C profile.
