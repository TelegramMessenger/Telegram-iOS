# Production Postbox transaction checks

The [scope register](scopes.tsv) links the 12 Index and Writes entries in [behavior.csv](../behavior.csv) to 23 Rust tests. An offline run and an independent replay used 52 fresh SQLite stores, 93 reopens in new processes, 212 transactions and 570 observed index decisions per run. The [raw observations](observations.jsonl) preserve every input group, ordered rule name, callback and returned value. The [receipts](receipts.json) give counts and a digest per test. Only process-local store names are normalized to creation order.

## What ran

The existing PostboxRust index probe uses one in-memory transaction per move. [build.py](build.py) reuses its seed, move constructors and signal wait with the original 15-second deadline. It generates a private executable package under `.build/Core` that links the local TelegramCore and Postbox Swift packages with test visibility. The generated fixture adds a channel namespace, groups commands, and invokes the production writer entry points. The executable uses Postbox's Lean index rules. The verifier compares all 62 generated SyncCore C modules to the pinned Lake build after renaming the package symbols and runtime initializer, and compares the two generated Swift bindings byte for byte.

Each Rust store owns a unique directory. The probe opens a disk-backed SqliteValueBox with automatic removal on error disabled and strict error handling enabled. The Postbox instance uses its temporary test mode, bypassing normal application startup, migration and background maintenance. Each group runs inside one Postbox transaction. Rust checks that the body finishes before both registered afterCommit callbacks, that they run in registration order and that the result follows them. Reads inside a group observe the writes so far. Later groups observe committed data. Reopening starts a fresh process on the same path. The Rust harness removes each store on drop.

| Rust checks | Observed boundaries |
| --- | --- |
| [Index bounds](tests/index_bounds.rs) | Overlapping closes, anchors bounded by holes, thread mark clipping, interactive clears, parent history start and thread clear across commit boundaries |
| [Index store](tests/index_store.rs) | Repeated IDs, conflicting thread and tag assignments, missing rows, retagging, upper and in-order writes, exact hole ranges and ordered decisions |
| [Fill and conflicts](tests/writes_fill.rs) | Both orders of two differently tagged copies of one ID in one batch, four send-time positions and both page orders, guarded and stale pages, segmented thread closes, partial confirmations, candidate and answer version races, received deletion and moved-channel retention |
| [Other writes](tests/writes_reset.rs) | Dialog tops, reset passes with current and past answers, captured channel state, previous-state intervals, topic resets, unlisted users and channels |

Rust supplies synthetic messages for peer 17, cloud namespace 0, the guard facts, confirmation batches, reset arguments and the ordering of each writer call. The Swift adapter calls the actual `provedFillDecide`, `historyFillAnswerToStore`, `provedFillApply`, dialog, reset, previous-state, topic and thread writers. It captures stable versions from the store for in-flight races. The account reset's private orchestration needs a Network and fetched chat list. Rust schedules its pass boundaries, top stores and received-deletion call explicitly. A reset pass alone skips stores and deletion by production design. One test observes that isolated behavior and another runs the separate received deletion before the tail close.

The checks observe projected rows, tags, thread IDs, text, marks, anchors, holes and named decisions. They do not inspect every internal table or observe every emitted primitive individually. Full network ingestion, concurrent processes, crash recovery, arbitrary duplicate histories, application startup and candidate parity remain open. The original strict module gate retains all 62 open scopes. These receipts add bounded transaction evidence for 12 of them. They contribute no generated-C profile counts.

Fresh databases emitted 104 SQLite diagnostics for missing table `t19` across 52 creations, matching the known fresh-store diagnostic in the PostboxRust status report. They are recorded separately from test failures. The negative controls change the returned callback order, rule order, reopened row, reintroduced hole or ghost ID. Each must fail at its designated Rust equality check. These are observation mutations.

## Verify

From LeanSyncCoreRust, read-only verification requires just Python.

```sh
python3 -B Transactions/verify.py
```

To replay, use the [existing offline reference preparation](../BEHAVIOR.md#reproduce) on SnapBackSSD with Lean 4.36.0, a local Cargo cache, the checked-out SwiftPM generated sources and Xcode. If the reference was already prepared, run only the last command.

```sh
export LEAN_TOOLCHAIN="$HOME/Library/Caches/TelegramBuild/Lean/lean-4.36.0-darwin_aarch64"
export PATH="$LEAN_TOOLCHAIN/bin:$PATH"
python3 -B checks/reproduce.py all
python3 -B Transactions/verify.py --run
```

The verifier builds the adapter offline and runs each target using `cargo test --manifest-path Transactions/Cargo.toml --locked --offline --test TARGET -- --test-threads=2`. It checks the pinned Lean, generated C, TelegramCore and Postbox source inputs, test sources and fixture dependencies. It rejects missing tests, ignored or filtered cases, missing stores, changed observations, failed controls and mismatched hashes. See `.build/txfull.log`, `.build/tx-diagnostics.log` and `.build/tx-FAULT.log` during a run. For reviewed input changes only, update the scope map, freeze the register using `--freeze` before measurement, then use `--record` followed by a new `--run`.
