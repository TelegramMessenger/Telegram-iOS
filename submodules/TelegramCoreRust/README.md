# TelegramCoreRust

This package contains tests only. The Swift implementation remains in the sibling TelegramCore package. Keep the same inputs and expected observations when a Rust implementation becomes available.

See [LeanSyncCoreRust](../LeanSyncCoreRust/README.md) for the Lean decision core and [measured results](Roadmap/RESULTS.md) for both packages.

See [current verification](Roadmap/current-verification.md) for the strict source and Rust evidence checks, [controlled concurrency results](Roadmap/current-concurrency.md) for the two channel credentials and search timing, and [historical gap reconciliation](Roadmap/current-gaps.csv) for the original 2,063 misses and nine files without counters. The historical line totals are separate from behavioral readiness.

## Run Rust tests against the compiled module

All new behavior expectations belong in Rust. The linked bridge receives only inputs and returns observations. Keep expected values, ordering and failure decisions out of the Swift bridge. Existing XCTest suites remain a separate characterization baseline. A Swift-only assertion still needs a Rust contract before it can count toward the rewrite.

With the same generated dependencies as TelegramCore, build the test bundle with `TELEGRAM_CORE_BRIDGE=1 swift build --build-tests` using a worktree-local scratch path. Set `TELEGRAM_CORE_LINKED_BUNDLE` to the absolute path to the resulting TelegramCoreRustTests.xctest. The bridge uses XCTest as a host for the linked module. Run only the registered suites in this mode. Missing observations or an unknown suite fail the Rust test.

```sh
cargo test --locked --features linked --test linked --test composer --test reply_record --test secret_state --test suggested_post
```

For the macOS reference or a candidate implementing audio file transcription, also run `cargo test --locked --features linked --test transcription`. This exercises the macOS-only production validator, error mapping and asynchronous resolver. The `transcription-stream` input supplies ordered request responses, pushed updates and errors. Output rows preserve the ID, text and pending flag followed by one completion or error. Keep this run separate from the simulator line inventory.

The linked target replays the supported ordinary records from 59 suites. Each suite pins its record count. The explicit filters in `tests/linked.rs` identify operations still requiring an extracted reference, such as simulated login-key sealing failures. The files under `tests/linked/` add Rust-defined scenarios independent of the fixture directories. Use byte arrays for input text that must preserve a leading U+FEFF because Foundation's JSON reader can strip it. The poll option test sends literal UTF-8 bytes and expects the decoded string to retain the marker.

Suites whose name ends in `_wait` use real production delays. Most have a 300-second timeout. The `linked-netmore_idle_wait` probe waits 1,220 seconds for a 20-minute idle timer and has a 1,320-second timeout. To run that one concurrently with the ordinary suite, filter on `--exact netmore_manager::idle_worker_expires_while_a_busy_target_retains_its_worker` in a separate process and use the matching `--skip` filter in the other process. The simulator runs standalone, without system services such as the file type database, so a test must not depend on them.

Suites whose name ends in `_traps` send one input per process. The expected observation is `{"trap": [file, line, message]}`, taken from the stop of a debug build. A crash in API serialization has no file or line, so both are null. A candidate must stay alive and return exactly `{"failure":"<suite>.<case>"}`. Drop the `linked-` prefix from the suite and use the input’s `case` or `item` name. Append `.oneMachine` for inputs with `single: true` and `.<session>.<action>.<id>` for the rekey state cases. For example, the uninitialized logger case expects `{"failure":"x6_values_traps.uninitialized_logger"}`. The Swift file, line and diagnostic remain mandatory for the reference.

Some bindings observe the Swift code through reflection, replaced system methods or log lines. A candidate has to return the same observations for those suites in its own way.

The [offline SwiftPM recipe](Roadmap/verification.md) covers the simulator without downloading tools. For a Bazel simulator build, add `--@build_bazel_rules_swift//swift:per_module_swiftcopt=@@//submodules/TelegramCoreRust:TelegramCoreRustTestsLib=-DRUST_REFERENCE` to the instrumented Bazel build. Use the resulting simulator bundle, set `TELEGRAM_CORE_SIMULATOR` to an existing simulator UDID and set `TELEGRAM_CORE_PROFILES` to a fresh empty worktree-local directory. Run the same Cargo command with `-- --test-threads=1`. Cargo tracks `TELEGRAM_CORE_SIMULATOR` at build time. A nonempty value marks the three macOS-only transcription cases in the linked target as ignored on the simulator. Run through Cargo when switching targets so it rebuilds those attributes. Merge only the raw profiles from that directory using llvm-profdata, export LCOV from that bundle using llvm-cov and run the following commands.

```sh
python3 -B coverage_report.py --output rust.json rust.lcov
python3 -B Roadmap/gaps.py --rust-only rust.json Roadmap/rust-gaps.csv
```

To exercise a future executable, unset the linked bundle, simulator and profile variables. Set `TELEGRAM_CORE_CANDIDATE` to the executable and run `cargo test --locked --features linked`. The candidate takes the suite name as an argument and exchanges JSON lines. This path requires no Apple test host. Use the ordinary standalone suite separately for comparisons with extracted Swift code.

## Run the Rust contracts

From this directory, use a current Rust toolchain, Python 3.9 or newer and Xcode on macOS. The reference uses the sibling Swift sources at the recorded revision.

```sh
cargo test --locked
cargo test --locked --release
cargo test --locked --test messages
TELEGRAM_CORE_CANDIDATE=/absolute/path/to/adapter cargo test --locked
```

The files in `tests/` group explicit inputs, calls and expected results by domain. `tests/common/mod.rs` selects either the pinned Swift probes or an executable implementing the protocol below. `tests/corpus.rs` also replays ordinary JSONL cases and adds the optimized fallbacks in release mode. Cargo also checks failure objects when a candidate is selected. Use the Python runner for isolated crashes, strict protocol checks and repeated execution. The Cargo target contains no replacement implementation. The Rust tests can run against a candidate without Xcode.

[Historical dispositions](Roadmap/unreachable.csv) record prior simulator hypotheses. See [current results](Roadmap/RESULTS.md) for remaining risks and measured gaps. [Suspected problems](Roadmap/FINDINGS.md) lists behavior that the tests pin but that looks wrong.

See the [roadmap](Roadmap/README.md) for the source inventory, work assignments and acceptance criteria. A green replay covers only the selected operations. See [Rust-only gaps](Roadmap/rust-gaps.csv) for the independently measured linked Rust batch.

## Run the linked tests

From the repository root, use the configured simulator build environment for TelegramCore. Select an existing booted simulator by its identifier.

```sh
bazel test --ios_multi_cpus=sim_arm64 \
  --test_arg="--destination=platform=ios_simulator,id=$UDID" \
  --test_env=REUSE_GLOBAL_SIMULATOR= \
  //submodules/TelegramCoreRust:TelegramCoreRustTests
```

The SwiftPM target is also named TelegramCoreRustTests. It requires the same generated FlatSerialization, Lean bindings and local dependencies as TelegramCore. There is no library product yet. XCTest imports TelegramCore with testing enabled and exercises the real models, algorithms and Postbox codecs. Tests load the ordinary cases from bundled resources. A test that selects zero fixtures fails. Some fixtures require a scripted clock, network or database and are only exercised in the standalone runner.

The offline privacy and session tests use scripted transport replies and isolated Postbox stores. Cache tests use temporary files. Keep TMPDIR under the worktree. The directory report test also requires TELEGRAM_CORE_TEST_HOME to point to a dedicated fixture home containing Documents and Library/Caches. It skips unless both system search paths resolve under that home. Set HOME and CFFIXED_USER_HOME for the test process and pass the equivalent SIMCTL_CHILD_ variables to simctl spawn. Never point the fixture home at a real profile.

## Replay from this directory

```sh
python3 -B -m unittest test_runner test_coverage test_traps
python3 -B run.py
python3 -B run.py --release
python3 -B run.py sequence batches currency reference
python3 -B run.py --candidate /absolute/path/to/adapter
```

The native runner uses Xcode on macOS. It checks full-file SHA-256 digests in sources.json, extracts the exact one-based inclusive ranges in Replay/*/source.json and compiles them with test-only dependencies. Each adapter defines a single operation dispatcher. In-memory stores, synchronous signals, simplified identifiers, clocks, atomic containers and typed wire fields exercise local decisions. They cannot establish scheduler, persistence, binary transport or integration parity. The build and reports live in .build/replay. Atomic file tests require a writable filesystem that supports atomic replacement.

An extract may use a Swift string between source ranges to wrap an exact block in an observation function. Coverage counts only the pinned source ranges. Standalone-only cases live in `Replay/<suite>/cases.jsonl` and have Rust assertions in `tests/standalone_changes.rs` and `tests/logger.rs`. The logger extract exercises network logging switches and the optimized fallback before registration. Its debug counterpart asserts the source of the trap. Archive recovery observes the retry arguments, preference writes and hole selection through test doubles. Its timing and storage integration require the linked reference.

For a dispatcher shared with XCTest, put the observation function in `SwiftTests/TelegramCoreRustTests/Replay_<suite>.swift`, replacing hyphens with underscores. The standalone runner includes that file after the adapter and defines `STANDALONE_REPLAY`. Keep imports for the linked module inside `#if !STANDALONE_REPLAY` and use the same function body in both builds. See `secret-state` for an example.

Every suite runs in two fresh processes. The compiler profiles include adapter code. The reported line counts map back to the selected original lines only, with shared lines counted once. A filtered run replaces the reports for its mode. Always run all suites before recording totals. Keep these figures separate from linked-module coverage.

## Candidate protocol

The runner calls the candidate executable with one argument, the suite name. For standalone replay this is the fixture directory name. Linked Rust modules also use explicit suite names such as `linked-entities` and `linked-polls`. Read one JSON object per line on stdin. Write exactly one JSON value per line on stdout, in input order. Only input values go to the process. Keep diagnostics on stderr. Exit successfully at EOF. Choose the debug or release candidate binary when invoking the runner. The release flag adds the release-only inputs.

SwiftTests/TelegramCoreRustTests/Fixtures holds the shared contract. Each record has a stable id, input and expected value. The suite and operation determine the schema. Preserve decimal strings for wide integers and bit patterns, array order, duplicates, missing keys, null, booleans and numeric types. Object key order is immaterial. A missing or extra response, duplicate key, differing value, timeout or nonzero exit fails the suite.

- cases.jsonl contains ordinary behavior.
- release.jsonl contains fallbacks after debug-only assertions. Never send them through the debug reference.
- debug-traps.jsonl covers Swift assertions and preconditions in a separate child per case. For explicit assertions and preconditions the reference must terminate at the specified source line. For checked integer conversion, Swift reports a standard library location. The runner checks the process signal, empty output and the exact conversion diagnostic. These crash cases are verified in debug only. A candidate reports exactly `{"failure":"<failure kind>","id":"<fixture id>"}`. For example, `{"failure":"assertion","id":"auth.debug.unknown"}` requires no Swift source location.
- failures.jsonl contains isolated exceptional cases. On the reference Mac, non-finite JSON values raise an Objective-C exception. The runner checks both the process signal and the exception reason. Use the same failure kind and fixture ID protocol for candidate output. A crash in the candidate is a failure.

To extend coverage, identify a source decision and derive both sides of its boundary from the pinned reference. Add an independent expected observation, a case that would expose a plausible regression, and a linked XCTest where feasible. Inspect any discrepancy before updating fixtures. Never bless candidate output automatically.

## Full-module accounting

Use Bazel coverage with the same destination flags, the instrumentation filter `^//submodules/TelegramCore:` and the original targets TelegramCoreTests, TelegramCoreTestsLeanSyncCore, TelegramCoreTestsOneMachine and TelegramCoreTestsSwiftIndex plus TelegramCoreRustTests. Preserve the per-run LCOV files. Run `python3 -B coverage_report.py --output report.json first.lcov second.lcov` to union compatible profiles from the same source revision. Check omitted files and the [review list](BLOCKERS.md) before interpreting any percentage. Generated code, Lean proofs, variant-specific skips, unexecuted functions and decision outcomes need separate review.
