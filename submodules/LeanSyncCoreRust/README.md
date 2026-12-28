# LeanSyncCoreRust

This Cargo package tests the Lean decision core linked into TelegramCore. Production stays in `../TelegramCore/SyncCore`. Rust tests in `tests/` supply inputs and compare observations with explicit expectations. Some older tests check only relations or model invariants. The Lean adapters under `Probes/` call the original functions. There is no replacement library yet.

## Current behavioral audit

See [the frozen register, bounds and reproduction steps](BEHAVIOR.md). The dual-mode runner checks all Cargo tests and compares executed Rust assertion sites and counts. The real Swift ARC driver requires Swift, Clang and the macOS SDK in addition to Lean and Cargo. The [guard register](guard-evidence.tsv) links all 1,830 source guards to Rust fixtures, expected outcomes and executed assertion sites, with zero unmapped guards. Run `python3 -B checks/guard_map.py` to verify it and add `--strict` to reject every unmapped entry. A candidate needs the case-sensitive protocols for all `Guard*` and `Branch*` probes, the extra ChatList, ReadState and TopicList observation modes and the `Arc`, `WorldBounds`, `CounterWorld` and `PeerBounds` protocols. The Host protocol also accepts `race` once after startup, registering a primary, alternate and null callback behind one barrier.

[Generated branch review](BRANCHES.md) accounts for every original missed direction and the observed changes. Run `python3 -B checks/branches.py` to verify the saved inventory.

Run `python3 -B audit.py verify` to check recorded evidence and `python3 -B audit.py strict` for the behavioral completeness gate. A failing strict check means there are open scopes. Use `python3 -B checks/reproduce.py all` with fresh build directories for new measurements.

## Run

Use the toolchain in the sibling `lean-toolchain` file (Lean 4.36.0 for this pin), Python 3.9 or later and a current Rust toolchain. Put the pinned Lean bin directory first on PATH. The host tests also need a system Clang and pthreads. On macOS the host builder uses the active Xcode SDK. From this directory run the following.

```sh
python3 -B run.py
cargo test --locked --test sequence
python3 -B run.py --full
python3 -B run.py --release
```

The runner checks the source hashes including the C host and its header, copies the Lean sources to `.build/reference` and builds SyncCore, Model and SchedEquiv there. The differential guard checks use SchedEquiv’s input generators and scheduler adapters. Full mode also builds the original SyncCore and Model test modules, binding fixtures and proofs. Release mode optimizes the Rust test binary. The reference interpreter still runs the same Lean definitions. If using a preexisting private source copy, pass `--reference /absolute/path/to/SyncCore`. The source digests must match. Plain Cargo uses the default build directory or an explicit LEAN_PATH.

The Rust sequence suite also loads the JSONL expectations from TelegramCoreRust for the common natural-number domain, using the already normalized span and classification. Negative Swift numbers are outside this domain. The independent large-number cases exercise Lean values beyond the host integer width.

A reference created before the host files were pinned lacks those two inputs. Use a fresh `--reference` directory in that case and point `coverage.py --build` at its `.lake/build` directory. Normal local SwiftPM generation writes two additional files under `.swiftpm-work/gen`. Only those two named exports are ignored when checking Lean sources. The host tests regenerate both exports from the pinned specifications.

## Candidate protocol

```sh
SYNC_CORE_CANDIDATE=/absolute/path/to/adapter cargo test --locked
```

The first argument is the case-sensitive probe stem. The interactive `Guardworld stream` protocol accepts one newline-delimited JSON command on standard input, returns one flushed JSON response, and repeats until EOF. It supports both world initialization and Rust-selected transitions. See [the driver](tests/guard_world.rs) and [the adapter](Probes/Guardworld.lean). For the other modes each remaining argument describes one independent scenario, sometimes a sequence of state transitions. The Host protocol below uses one process for one sequence. Write exactly one UTF-8 line per argument, including empty lines, in order. Exit successfully. The test compares exact effects, state projections, IDs and ordering. Read each domain test and probe together for its input syntax. This path requires no Lean toolchain.

### Host and world inputs

`Host` starts a fresh process for each test. Each argument is one action. The three initialization actions `postbox`, `core` and `other` select a null, primary or alternate release callback. The actions `make`, `retain`, `drop` and `push` create a handle, add a reference, release a reference or transfer one reference into a pushed reset consumed on another thread. The `keep` action steps a pushed reset on the current thread, drops the effects and retains the resulting state until `end`. The `default` action calls the pinned generated boxed default twice and returns `default=same/empty` with both identity and null-payload observations. The `empty` action creates a handle with a null payload. The `string=` prefix carries a UTF-8 string with no embedded null. The host returns the borrowed bytes in lowercase hex after one retain and release. Each response contains the cumulative primary releases, primary releases on the creator thread, alternate releases and last released identity match, separated by slashes. Initialization and creation prepend their result code or identity check. A matching payload has identity 1, a null payload 0 and an unexpected pointer −1. Rust asserts every step. The payload is an opaque C identity. The production host and both generated export modules run against the pinned shared Lean runtime.

`World` accepts one semicolon-separated action script per argument. The first word selects `fresh`, `existing`, `priority`, `one` or `oneFresh`. See [the input and observation pairs](tests/world.rs) for the wire format. Each step returns acceptance, stored and server pts, channel startup, ordered account effects, request tokens, timer tokens and queue sizes. Priority and integrated worlds also report holds and timer identities. [World inputs](tests/world_inputs.jsonl) freezes all 3,400 moves of the original 13 sessions. The inputs were expanded once from the pinned model's enabled choices, including the first-page, overtake and history selections. The file contains actions and initial conditions only. `WorldReplay` receives JSON without the provenance seed and executes the supplied moves directly through `World.next`, `PWorld.next` or `SyncWorld.next`. Rust checks ordered queue removal, effect-to-request and timer transfer, no changes after rejected moves, launch and kill behavior, and stored and server progress. Each returned frame contains acceptance, running and held flags, stored and server pts, pending account effects, requests, timers, channel effects and inbox length. Effects use the constructor ordinal and optional token. Priority and integrated replay append the phase ordinal, committed flag, page known flag, hole flag, page channel rows, optional cap token and next token. Each channel row contains its ID and, when a core is present, exclusion, running, reset demand, poll demand and held count. Priority adds outstanding timers. Integrated replay instead appends started and launch hold flags, kept reads, queued effects and running read tokens with channel IDs and reset flags.

The separate `WorldModel` protocol preserves the original seeded model regressions. It exposes raw counters, vectors and model predicates. Rust checks their lengths, bounds, totals, activity and invariant outcomes. Those seeded checks still depend on the model driver for random choices and quiescence.

### Ownership observations

The seven `RetainCov*` probes accept the existing `operation:seed` inputs. Their response has three tab-separated fields. The first two contain the unique and retained results respectively, with backslashes, newlines and tabs escaped in that order. The final flag reports whether retained values survived unchanged. The One probe additionally requires equality of the complete original comparisons in that flag. The [Rust reader](tests/common/retained.rs) checks each result independently and preserves byte equality between them. The individual Rust targets describe the selected fields, effect sequences and expected values. The larger result records use the pinned Lean representation, so a replacement adapter needs to preserve the observed text structure or provide a compatible serializer.

## Instrumented reference

After the first run, use Clang, llvm-profdata and llvm-cov from a matching LLVM toolchain. Choose a fresh output directory for each measurement.

```sh
python3 -B coverage.py --out .build/coverage-1
python3 -B verify_behavior.py --out .build/coverage-1
```

The runner writes generated.json and coverage.csv to the selected output directory. The instrumented library contains the generated C for all 62 production modules. Only those paths enter generated.json. Test adapters, model drivers, the Lean runtime and proofs are outside this denominator. Ordinary Lean probes link a null sentinel. The separate Host executable links the instrumented production objects directly with the actual C host and freshly generated bindings. Its ten Rust tests exercise release callbacks and the generated boxed default without the sentinel. The separate Arc executable exercises Swift ARC against the shared runtime. Neither executable links the application's trimmed runtime.

The [behavior inventory](behavior.csv) maps each module to one named Rust test and a residual risk. `verify_behavior.py` executes each test alone with a fresh profile and writes `witnesses.csv` outside the suite profiles. It fails if the test does not run or if no non-initializer function in the named module executes. This identifies compilation and projection gaps. A function hit alone does not prove that its output was asserted. `missed-branches.csv` lists conditions with one or both outcomes unobserved, including the generated file location and counts.

Use `unhit-functions.csv` in the same directory to assign remaining work. Each row identifies an uncalled generated function, its owning Lean module, and the first and last lines of its outer region in the generated C file. The runner checks the row count against LLVM's function totals. The span helps prioritize review. It can include blank lines, overlap other regions and omit branches in partially hit functions, so never add spans to calculate coverage.

For example, symbols containing `instRepr` generally format diagnostic output. Verify those strings independently of transition rules. Keep all compiler helpers in the raw totals, including specializations that the probe compiler may bypass.

Lean can specialize generic definitions inside a probe. Code emitted into the probe is excluded even when the definition lives in SyncCore. Generated C includes compiler helpers and specialized functions. Its percentage measures neither original Lean source lines nor proof completeness. Track its branch, function and line results separately from the Swift report and from the number of Lean modules checked. See the [joint run report](../TelegramCoreRust/Roadmap/RESULTS.md).

The equality, formatting and scheduler test helpers use `@[noinline, nospecialize]` where the compiler could otherwise emit specialized copies in a test binary. The same 388 tests passed in native coverage mode before and after that change. Measured production hits rose from 100,954 to 107,068 lines. The difference is due to code placement. No additional behavior cases were introduced in that comparison.

The three scheduler probes apply a local Lean reducibility attribute to `State.step` and `State.stepAll`. This keeps calls in the instrumented production library. With identical inputs and expectations, the 429-test suite measured 1,724 scheduler lines before this change and 5,874 after it. The other 61 module reports were identical. These 4,150 additional hits reflect where the code ran.

A separate control reran the 545 Rust tests from `e7d3bd21` with typed generic helpers for ChannelEdges, OutboxEdges, SyncEdges and WriteEdges. Passing the generated `ctorElim` function as a value keeps its production implementation visible to LLVM. The original run covered 154,669 lines and the control covered 155,485. The 816-line increase came from the helper change. In the same instrumented build, adding 33 tests covered another 2,340 lines.

## Reference measurement

See the [behavioral audit](BEHAVIOR.md) and [generated C audit](coverage-audit.md) for execution counts, coverage totals, source checks and behavioral limits, and [coverage.csv](coverage.csv) for the raw generated C counts per production module.
