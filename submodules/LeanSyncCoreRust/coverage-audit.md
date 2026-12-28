# SyncCore behavioral and generated C audit

## Current run at 3c1574a8b6

See [the behavioral register and verification protocol](BEHAVIOR.md). The new compiled sweep executed 1,513 Rust tests in 188 targets. Its 1,769 fresh profiles cover 62 generated production modules. Independent isolated runs verified all 62 module witnesses. The 702 definitions comprise 666 called exact entries, 25 additional called initializers, ten static values and the Handle type alias. The 394 called reduced-arity symbols overlap those categories.

LLVM recorded 196,156 of 227,927 lines, 5,481 of 8,561 functions, 14,874 of 15,814 branch outcomes and 33,341 of 40,442 regions. Compared with the reproduced 1,477-test baseline, Account/Step added 26 lines and two ownership directions. One/Hold, One/Launch and One/Step added one repeated initialization direction each. The other 58 module summaries were unchanged. All prior compiled Rust traces matched the baseline. The subsequent ten clock tests retained the same generated branch, line, function and region totals.

[The source and generated branch inventory](BRANCHES.md) accounts for all 945 original misses and the 940 remaining directions across 939 conditions. No gap is certified unreachable. Only generated production modules enter this measure. Scheduler comparison code, observations and model drivers stay outside it.

## Historical reference

The following sections describe the earlier run, including its then-open Swift ARC and integrated page observations. The tested revision is `6e7316a65a86d12d545fa9186b83a8bedae25709`, with TelegramCore tree `faaffc5de61b912e874dcf7095f407a725a71514`. Lean 4.36.0 built a private copy. The 343 Lean files, toolchain file and two production C host inputs matched [the source hashes](sources.json). The only extra local Lean files were the two generated SwiftPM exports. The host build regenerates them. The set of 62 Lake roots agrees with the source inventory, generated files and LLVM export.

**Behavioral completeness is unproven.** [behavior.csv](behavior.csv) identifies a test and an unverified area for every production module. Each of the 62 tests passed in a separate process with its own profile. Each isolated profile recorded a non-initializer call in the selected production file. The `Core.lean` witness invokes the actual generated `lp_SyncCore_SyncCore_Handle_null___boxed` through the host and verifies that the persistent default retains its identity, has no payload and never releases an object. A module can have a hit even when a test misses the behavior of interest.

## Execution evidence

- The earlier full Lake build at this pin completed all 667 jobs. The log records 195 proof modules, 16 SyncCore test modules, 18 model test modules, eight scheduler comparisons and their harness, and the binding fixtures. The original `Model.Tests.HistoryWorldTests` took 2,259 seconds. These build jobs are separate from the Rust test counts. This follow-up rebuilt SyncCore and Model in a fresh private copy (183 jobs). It did not repeat the 667-job build, run a separate axiom check or build the application.
- The compiled run passed 1,334 Rust tests in 158 Cargo targets, with zero failures, ignored or filtered tests. It used 150 Lean probe sources and one separate production-host executable. The coverage merge had 1,332 profiles. Batching and sharing probe calls make process counts different from test counts.
- The final interpreter sweep passed 1,334 tests in 158 targets with zero failures, ignored or filtered tests. I compared the executed target and test identifiers with the final compiled run and found identical sets. The nine host tests build and run native code in both modes. I checked both private and live copies against all 346 final hashes, and the host builder checked the private copy again before compiling.
- The [host tests](tests/host.rs) port the cross-thread handle and startup-order scenarios. They also check a live handle across callback registration, callback replacement attempts, a creator retain held across worker consumption, a drop before registration, a null payload and UTF-8 round trips after retaining a string. Rust checks callback counts, thread identity, object identity and timing. The executable links the real host, generated core and index exports and the original Lean modules. Other probes retain the null sentinel. A separate retained-state test verifies three consecutive pushed resets for each startup order. Dropping effects keeps the source alive. Dropping state releases it exactly once.
- The [world replay](tests/world_replay.rs) executes all 3,400 concrete actions from the original 13 sessions without passing a seed to the adapter. The fixture holds inputs only. Rust checks store progress, queue order, token transfers, rejected actions and restart behavior. The [shorter traces](tests/world.rs) assert exact frames for both startup states, retry saturation, intervening receives before installation, holds and cap timing. The original seeded model runs remain as supplemental checks. Rust verifies their raw vectors and bounds, while the model supplies its own predicates and quiescence procedure.
- The eight original scheduler comparisons reported equality for compared moves. The refresh comparison replaced 70 excluded inputs with inert timer events. [audit_refresh](tests/audit_refresh.rs) checks all six orderings of a due trigger, failure and retry timer at four lease expiry positions, plus retry replacement while held. These target the excluded behavior in the current machine. They do not establish scheduler equivalence for those 70 inputs.
- [audit_counters](tests/audit_counters.rs) covers batching, duplicate visibility, repair timers, retry saturation, queued versions and replay order. [audit_sched](tests/audit_sched.rs) covers failed commits, cancellation order, slot aliases, batching and zero-duration timers. [audit_writes](tests/audit_writes.rs) checks guarded and raced writes, confirmation limits, reset order and ID boundaries. [audit_sequence](tests/audit_sequence.rs) supplies 600 span cases around integer representation boundaries. The [refresh catalog test](tests/refresh_payload.rs) queues every entry in reverse under hold and asserts release and refill order.
- The seven `retain_cov_*` tests now check 115 input cases in both ownership modes. Rust checks each of the 230 results against explicit expectations before comparing the pair byte for byte. Expectations include ordered sends, commit and retry stages, queue positions, anchor writes, per-space operations, timer deadlines, hold rules, token consumption and generated effect order. The original retained-input integrity checks remain. One also retains its full state and effect equality checks. Rust checks selected fields independently, so an identical error in two unasserted fields could still pass. The retained observations use Lean formatting. These tests do not prove the runtime allocated every value uniquely.
- [Mixed queues](tests/mixed_queues.rs) covers 240 saturated arrival and timer histories and 12 retry, replacement and capacity histories. [Repeated resets](tests/mixed_resets.rs) checks two peer and account traces in both ownership modes with late, duplicate, canceled and wrong-stage completions. [Competing expiry](tests/mixed_expiry.rs) checks six orders each of foreground, idle and priority cap, and refresh hold, period expiry and lease expiry.
- The replay now exposes 2,800 priority or integrated frames including 110 priority frames under hold, 71 integrated frames with kept reads and 200 integrated frames without stored state. Rust checks cap ownership, pre-login silence, channel membership and matching running reset reads. The original 13 sessions never entered the current-page phase. The additional `current_page_requires_both_chain_end_and_page_even_when_the_cap_fires_first` test drives all six permutations of page, chain end and cap in 14-step scripts. It checks the ordered channel rows, transition to current, duplicate-cap rejection and idle. The integrated model's separate current-page path, all histories outside these bounds, and model-driven quiescence remain open.

### Isolated Swift ownership check

A temporary Swift executable used the unmodified `Sources/State/Core/LeanSyncCore.swift` (SHA-256 `959b3fb0d1231fe827310d4dd0ebc6a61596009b994361e69585567d1ede0846`), the generated Swift and C bindings, the production C host and the instrumented objects. It ran without a profile, account or application. An initial prediction that clearing the Swift input would release its source failed. The returned state still owned it. A separate Rust checker ran both direct startup and startup after a null callback, with three fresh states per process. In each cycle the weak reference stayed live after clearing the caller's reference, after `syncCoreStep` with a pushed reset and after clearing the input. It became nil at state teardown and the deinitialization count advanced exactly once. Both startup orders passed. The persistent C host test asserts this same release boundary.

This one-off check used `swiftc -swift-version 5 -profile-generate` with the shared Lean runtime and a temporary module map for `LeanSyncCoreC`. Its Swift and Rust drivers and profiles were isolated and removed. It is outside the Cargo count, coverage merge and 346-file manifest. The original C worker-thread case still uses an opaque C payload. Cross-thread Swift deinitialization, concurrent registration and the trimmed application runtime remain unverified.

## Source declarations

The current sources contain 702 column-zero `def` declarations. The runner resolves their namespaces and matches exact Lean 4.36.0 symbol spellings within the owning generated file. Of these declarations, 666 had a called entry with the matching name, 25 more had a called initializer, and 10 were exported as static constant data. `SyncCore.Handle` is a type alias with no matching executable entry. The `___redArg` column records reduced-arity implementations separately. These overlapping counters must not be added. Blank columns indicate absent symbols and zero denotes a present symbol with no calls.

This lexical inventory only describes the current file layout. It does not enumerate constructors, instances, opaque declarations, local functions, proofs, inlined expressions or distinct behaviors. In particular, an entry may execute through setup or a diagnostic test alone. See `source-definitions.csv` in the measurement directory for names, Lean line numbers and call counts.

## Generated C

The [per-module report](coverage.csv) includes every compiler helper in the 62 files. It excludes adapters, host C, runtime headers, model drivers and proofs. Coverage used unoptimized generated code and the same Rust assertions as the interpreter path.

| Metric | Hit | Total | Unhit | Coverage |
|---|---:|---:|---:|---:|
| Lines | 196,094 | 227,927 | 31,833 | 86.03% |
| Functions | 5,481 | 8,561 | 3,080 | 64.02% |
| Branch outcomes | 14,864 | 15,814 | 950 | 93.99% |
| Regions | 33,331 | 40,442 | 7,111 | 82.42% |

Relative to the preceding 1,325-test measurement, the boxed default covers eight more lines, one function and two regions in Core. The One coordinator gained 16 lines, two branch outcomes and two regions. The 62-file denominator is unchanged. Additional reference-count paths can be affected by how a probe formats results. None of these increments measures behavioral completeness.

### Independent gap checks

Counting zero-execution lines in `llvm-cov show` across the production paths reproduced 31,833 lines in 58 modules. Intersecting those line numbers with the union of zero-count outer function regions accounted for 26,085 lines. The other 5,748 occur outside those regions. Adding full function spans would double count overlapping regions and include non-executable lines.

Of 3,080 unhit symbols, 1,745 have constructor eliminator names, 344 are constructor-index helpers, 445 are specializations, 281 more end in `___redArg` and 265 more end in `___boxed`. These labels describe generated names. They cannot establish reachability. The two historical review CSVs contain 3,694 distinct names together. Of the current unhit symbols, 89 are absent from that union, and 703 historical names are absent from the current unhit set.

The new branch inventory contains 949 conditions with 950 missed outcomes. The nested condition at `One/Step.c:784` has neither outcome recorded. Each of the other conditions has one missed outcome.

| Generated condition or enclosing helper | Missed outcomes |
|---|---:|
| Shared-object checks with `Shared` in the condition | 572 |
| `lean_io_result_is_error(res)` | 236 |
| `_G_initialized` | 28 |
| Specialized list formatting through `joinSep` | 70 |
| Specialized option comparisons | 18 |
| Remaining conditions | 26 |

The earlier attribution of 532 missed branches to initializer error propagation does not match the generated code. There are 236 such conditions. The earlier account of `Writes.expandRaise` also used the wrong operand. In `Writes/Fill.lean:173–177` and generated C at lines 4370–4385, the test is `anchor + 1 ≤ n` after excluding `n ≤ anchor`. It follows for natural numbers regardless of the length of the passed list. The new successor test supplies two ranges for a target of one and crosses the 64-bit boundary.

Other checked examples include the duplicated comparison of the same boolean at `Account/Sequencing.c:3154`, the paired minimum and maximum of the same list in `History/Boundary.lean:122–152`, wall-based rearming after filtering timers in `One/Step.lean:102–106`, and the constructor filters before `Counters.State.nextRequest` matches a fill or read-all. The branch report still retains those outcomes. This audit does not certify every generated reference-count path, specialization or remaining condition as unreachable.

## Reproduction

Use [the runner instructions](README.md) with Lean 4.36.0 on PATH, a matching Clang and LLVM toolchain, and a fresh output directory. Run `python3 -B run.py --full`, `python3 -B coverage.py --out .build/coverage-1` and `python3 -B verify_behavior.py --out .build/coverage-1`. The native output contains `generated.json`, `coverage.csv`, `unhit-functions.csv`, `missed-branches.csv` and the isolated `witnesses.csv`. This follow-up used `python3 -B run.py` and `python3 -B coverage.py --jobs 3 --prepare-only --out "$native"`. After recompiling the final Host and WorldReplay adapters against those objects, it ran the compiled tests with a fresh profile directory and used `coverage.py --report-only`. The isolated witnesses stayed outside the merge.

The following commands reproduce the Rust executions with offline Cargo and separate profile paths. The private Lake build must already exist for direct Cargo runs. Use a new temporary directory and set `native` to the absolute path of the output of the coverage build. The initial host compilation failed with the Lean distribution's Clang and missing system headers. The macOS runner now selects the system compiler and SDK through Xcode. In the earlier audit the first empty-payload test expected four frames for five actions. I added the missing no-release frame and repeated the suite. I discarded a measurement with reused profiles and collected the reported results in a new directory.

```sh
export CARGO_NET_OFFLINE=true LEAN_NUM_THREADS=4 RUST_TEST_THREADS=4 CARGO_BUILD_JOBS=4
cargo test --offline --locked --no-fail-fast
cargo test --offline --locked --test world_replay --test host
tmp=$(mktemp -d)
mkdir "$tmp/profiles"
CARGO_TARGET_DIR="$native/target" SYNC_CORE_PROBE_BIN="$native/bin" \
  LLVM_PROFILE_FILE="$tmp/profiles/%p.profraw" cargo test --offline --locked --no-fail-fast
```

## Changed paths

- The follow-up changed the seven `Probes/RetainCov*.lean` adapters, their seven `tests/retain_cov_*.rs` targets, `tests/common/retained.rs`, `tests/mixed_queues.rs`, `tests/mixed_resets.rs` and `tests/mixed_expiry.rs`. It also updated the host and replay paths, witness verification and reports listed below.
- Reference setup and measurement use `run.py`, `sources.json`, `coverage.py`, `verify_behavior.py`, `host.py`, `Host.c` and `tests/common/mod.rs`.
- Rust assertions and inputs are in `tests/audit_counters.rs`, `tests/audit_refresh.rs`, `tests/audit_sched.rs`, `tests/audit_sequence.rs`, `tests/audit_writes.rs`, `tests/host.rs`, `tests/refresh_payload.rs`, `tests/world.rs`, `tests/world_inputs.jsonl` and `tests/world_replay.rs`.
- World adapters are in `Probes/World.lean`, `Probes/WorldModel.lean` and `Probes/WorldReplay.lean`.
- The audit and reproduction material comprises `README.md`, `behavior.csv`, `coverage.csv` and `coverage-audit.md`.
