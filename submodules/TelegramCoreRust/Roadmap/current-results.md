# TelegramCore reference at 3c1574a8b6

**Behavioral sign-off is blocked.** One linked test failed, two ordinary profiles were empty, and the source review is incomplete. No replacement implementation ran. No behavioral percentage is supported.

[Reproduction commands](current-verification.md) · [Execution ledger](current/evidence.csv) · [Packet inventory](current/packets.csv) · [Recorded digests](current/receipt.json)

## Execution

| Reference or check | Result | Scope |
|---|---:|---|
| macOS linked | 4,419 of 4,420 passed | 4,389 of 4,390 ordinary, 29 of 29 trap tests, 1 of 1 real idle deadline |
| Original stress IDs after the delivery checkpoint | 126 of 126 passed | Three rounds of 42 exact IDs at eight threads |
| Rust standalone Debug | 302 of 302 passed | 1,678 fixture records passed twice across 73 suites |
| Rust standalone Release | 304 of 304 passed | 1,673 fixture records passed twice across 73 suites |
| Focused simulator | 13 and 29 passed | Three desktop-only IDs listed as ignored by the simulator, excluded from the 42 passes |
| Python verifier and runner | 33 passed | Discovery, partitioning, fixture and trace checks, missing counters and rejected results |

The [fixture ledger](current/evidence.fixtures.csv) distinguishes 1,695 distinct IDs from the two configuration counts. Of those, 1,325 match the 59 linked replay contracts. Extract measurements cover 7,255 of 7,801 Debug lines and 7,302 of 7,801 Release lines in a sample of 100 source files. These counts overlap the main source set. The [simulator ledger](current/simulator.csv) records test results without per-test response digests. Its independent profile covered 8,907 of 203,492 instrumented lines and reached all 92 historical legacy-event coordinates.

### Failures and controlled schedules

- The five-thread ordinary run exited 101. `z4_sparse::lean_core_keeps_placeholders_when_fill_closes_nothing` exceeded the 20-second completion wait in `LinkedZ4Sparse.swift:193`. The trace did not serialize. The failing wait is shared by both fills. The log cannot identify which completion was late. The same ID passed alone in 22.50 seconds overall. The original failure stands.
- Two separate [Rust schedules](sparse_checks.rs) passed against the same compiled reference. After an RPC error the next fill issued the same exact request. Its completion remained pending until the empty answer was released. With two overlapping fills, the duplicate completed first, both placeholders remained visible, one RPC was sent and both callbacks ended at one. [Observations](current/sparse.json) include the failed ordinary diagnostic and the three supplemental traces. These checks do not determine the timeout's cause.
- The [initial observations](first-failures.json) preserve an unconstrained search failure and two stale source-location checks. The first stress run passed 125 of 126. The revised search observes delivery on a live companion list before opening the held reply and still requires the reaction on the target's first loaded page. The original 42 IDs then passed all three rounds. Eight stale trap locations were updated to the current source with the exact trap messages retained. The superseded partial linked run contributes no passes or profiles.
- The [channel schedules](current-concurrency.md) distinguish a pushed hash of 4,294,967,362 from stored hash 1 on retry. The old exclusion leaves a newer object intact even with equal hashes. [Story checks](story-contracts.md) cover owner release, album cache invalidation and page isolation. [Worker checks](network-contracts.md) cover queueing, cancellation, late replies, reuse and disposal. The original real deadline test took 1,221.32 seconds.

## What the assertions establish

[Six confirmed findings](current/documents.csv) have nine explicit Rust test links. These reproduce repeated paid-reaction requests under different IDs, conference plain-text fallback, cached invitation flags derived from dates, two range failures, payment authorization without an account switch and a missing music report. They characterize the reference. Server-side billing and production impact were never tested.

Two additional [payment cases](account_checks.rs) use an authorization reply without a future token. They read the payment state, await Postbox authorization, then sample the account manager on both sides of another Postbox read. With contact sync disabled, the existing current record stays current. With sync enabled and no prior record, the current record remains absent. [Captured data](current/payment.json) covers these checkpoints only. The earlier fixture's timed pause is unnecessary in these schedules.

The [first-leaf sensitivity sweep](current/sweep.csv) changed one observed value after requiring the Rust inputs to match the captured inputs. Of 4,420 linked IDs, 3,655 rejected the change at an assertion, 647 accepted it, 74 failed elsewhere, 12 diverged on unchanged replay, 29 use a separate trap protocol and three lacked a serializable passing trace. These categories sum to 4,420. A survivor can represent a field outside the assertion's intended scope. None is silently promoted to a pass.

- All [1,325 fixture changes](current/fixture-faults.csv) were rejected by the matching Rust equality checks. The 59 unmodified controls passed.
- All [14 targeted changes](current/controls.txt) were rejected and ten unchanged controls passed. Reversing retry precedence, erasing a replacement peer, comparing hashes instead of identity and retaining the obsolete peer each failed separately.
- Two [supplemental Rust assertions](trace_checks.rs) rejected ten individual discussion and call changes. [Request counts](request_counts.rs) pin 59 captured scenarios from 48 additional survivors. They check zero calls as well as repeated sends. All 517 single added-request controls were rejected. These expectations were selected after inspecting the reference output. They are regression checks, independent of the original sweep totals.
- The [RPC checks](rpc_checks.rs) matched 1,555 method maps across 1,256 tests and validated 4,523 packet constructors against the local TL schema and the existing help.test constant. Every one-bit constructor change was rejected. Thirty method entries expose only counts. The constructor check says nothing about the remaining payload fields.
- The two range failures unwind before ordinary serialization. [Separate continuous profiles](current/range-profiles.json) record each exact fatal error and a single hit at both lines 1561 and 1562 in PendingMessageManager.swift. These profiles are diagnostic only.

## Source scope

The committed TelegramCore tree is `36dead14b7773ce586cce1d6747e0e354a560d28`. The [freeze](freeze.json) fingerprints the local manifest, generated bindings, test inputs and discovered IDs. The [source inventory](source_inventory.py) checks 1,593 tracked files in 521 packets. The 865 Swift contract files are distinct from 364 model, 297 baseline, 61 codec and six build files. Regenerating the catalog produces 170,199 review prompts, including 12,490 public and 21 open tokens, 2,922 guard exits, 23,365 returns, 185 throws, 125 destructors and 291 documentation rows. Lexical prompts can contain false positives and miss implicit behavior. Review prompts are not independent semantic outcomes.

The [reviewed contracts](outcomes.tsv) cover 17 linked IDs. [Witnesses](witnesses.tsv) identify assertion text in the corresponding Rust functions for 46 source prompts. The strict verifier flags 170,153 prompts without these witnesses, 4,403 linked IDs outside that reviewed set, 2,068 open historical reviews and 765 unresolved first-leaf probes. These quantities overlap. The other test locations are static assertion candidates. No complete inventory exists yet for all API outcomes, lifecycle transitions, persistence boundaries, operating-system faults, concurrency schedules or alternate build configurations.

## Diagnostic line measurement


The strict exporter rejected two zero-byte ordinary profiles. A separate diagnostic merge used the 5,178 nonempty ordinary profiles plus the idle profile. It retained the timed-out process's available counters. This produced **200,946 of 203,567** instrumented lines. Adding the 322 separately measured trap profiles raised that to **201,495 of 203,567** (98.9822%). There are 856 instrumented Swift files and nine omitted files. Thirteen invalid counters were treated as zero, all outside tracked TelegramCore sources. The [measurement record](current/measurement.json) preserves binary digests, phase commands, exits, omitted files and invalid counters.

The [coordinate comparison](current/locations.csv) retains all 2,063 historical missed lines and nine omitted files. The file and line mapping includes 18 shifted lines. Of the old misses, 2,062 remain and one now has a positive counter at StoryListContext.swift line 532. Ten new misses bring the current total to 2,072. [Per-file line ranges](current/linked-lines.csv) preserve the diagnostic result before any supplemental runs.

### Separate checks of the ten new misses

| Source | Rust expectation | Evidence limits |
|---|---|---|
| BotWebView.swift 1279 | An absent peer returns an empty loaded page. The subsequent valid peer consumes the only reply and emits the exact revenue-sort request. | The missing peer cannot consume a scripted reply. |
| GroupCalls.swift 2690 and 2692–2694 | Reset emits only the invite-link flag. A subsequent mute response updates the same live context to version 6, source 891 and volume 220. | The profile shows the reset callback ran. Its empty update has no separately observed downstream effect. |
| FeedInterests.swift 71 | A failed earlier selection of 1,2 leaves a later successful selection of 2,1 intact. Both requests carry the full ordered arrays. | The measured interleaving reached the guard. The adapter lacks a gate for the first error, so this ordering is not guaranteed on every run. |
| SimBindReporter.swift 186 | Applying state before the reporter has inputs, with two foreground events between applications, starts no report and sends no status RPC. | This exercises a deliberately unstarted reporter. |
| ManagedAutoremoveMessageOperations.swift 118–120 | Both delete and media-clear workers remove only the stale due timer for missing message 42 and expose the future entry for 43. The absent message stays absent. | A test-only adapter seeds an orphan directly in an isolated timestamp table. This simulates an inconsistent store and cannot show that normal writes create one. |

[Three linked cases](location_checks.rs) and [their observations](current/focused.json) use the existing compiled bundle. [Three additional state cases](state_checks.rs) use a separate XCTest bundle with a [thin observer](StateObservations.swift) linked to the same SwiftPM objects. [State results](current/state-final.json) report the observed callbacks and counters. All ten locations have separate positive diagnostics. None of these profile hits changes the earlier denominator or removes an entry from the missed list.

Run `python3 -B Roadmap/verify_record.py` for the compact receipt. It validates the source and ledger digests, exact IDs, supplemental locations and fixture evidence, then returns nonzero for the failed sparse test and incomplete measurement. The [full verifier](verify_current.py) also reports missing semantic reviews. Keep the unresolved API, platform, lifecycle, persistence and concurrency questions open before considering rewrite parity.
