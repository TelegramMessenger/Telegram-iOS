# Rust tests for Postbox

**Decision to make before the rewrite** · Can a replacement open our existing data, perform the same operations and produce precisely the same observations?

The CTO wants tests precise enough to make a later rewrite straightforward. Put every test case, expected result, generator and assertion in Rust now. Use the current Swift implementation as the first system under test. A replacement earns compatibility by passing the same frozen suite. The rewrite itself is a separate project.

The PostboxRust package exposes only the PostboxRustTests test target. It imports the sibling Postbox module and launches the Rust suite. TestSupport builds the isolated Swift probe for each run. From the repository root, run `cd submodules/PostboxRust` once before using the commands below.

| Folder | Contents |
|---|---|
| [tests](tests/README.md) | Rust cases, domain matrices and diagnostic checks |
| [resources](resources) | Frozen inputs, expected checksums, test catalog and source reviews |
| [reports](reports/STATUS.md) | Coverage results, verification log and rewrite readiness |
| [docs](docs/roadmap.md) | Roadmap, protocol, tasks and acceptance criteria |
| [scripts](scripts) | Rust build script and tools for discovery, coverage and verification |
| [SwiftTests](SwiftTests) and [TestSupport](TestSupport) | SwiftPM test entry point and isolated probe |

## Find and run a case

The [domain guide](tests/README.md) links the Rust models, input combinations, focused examples and known regressions. From this package, use `./run.sh list` to browse and `./run.sh test` to run a selection without collecting full coverage.

```sh
./run.sh list message_matrix mutation=undo persistence=reopen
./run.sh test message_matrix::case_tied_undo_remove_unicode_reopen
```

## Read coverage

The [raw report](reports/progress.md) includes all mapped Swift lines. The [adjusted report](reports/adjusted.md) shows both percentages per domain and explains each excluded range. A skip reduces only the adjusted denominator. It never adds a hit or changes the strict gate.

Run `./run.sh coverage` to refresh both reports. To rebuild the adjusted table from existing measurements, run `python3 -B scripts/baseline.py && cargo run --locked --example adjusted`. The [skip register](resources/skips.tsv) ties each comment to source lines and the reviewed file fingerprint. Review callers and remove obsolete skips when the baseline changes. The report rejects overlapping ranges, changed fingerprints and lines outside the measured misses.

## Check rewrite readiness

Run `python3 -B scripts/verify_references.py` to validate the [Swift test review](resources/references.csv) against the source declarations and Rust behavior IDs. Each partial match names the missing assertion or setup. Gaps have no mapped case. The strict mode requires a match for every declaration. These labels describe a source review and do not measure XCTest execution.

Run `python3 -B scripts/mutations.py` to check whether selected Rust assertions detect changes to failed sends, anchor persistence, ID and thread scans, append rollback, lease cleanup, scan completion, legacy tag repair, pending action summaries, unread counts, preference storage and notifications, message deletion, forwarding metadata, SQLite recovery, migrations and encoding. It builds a temporary source copy, checks the original behavior and applies one change per build. A crash or compilation failure fails the run. The score covers only these 28 changes.

## Write a test

Add a Rust `#[test]` in [tests/domains](tests/domains) with the setup, operations and expected results. The [message tests](tests/domains/messages.rs) show how to check reads after edits and a restart. The shared `check` function runs each case in a fresh store and compares every reply. The [regression tests](tests/regressions.rs) assert the intended behavior for known bugs separately.

JSON carries requests and replies between processes. The runner exports temporary traces for checksum verification and deletes them when the run finishes. To inspect a change, build the probe with `./run.sh`, then run the following commands from this package.

```sh
export POSTBOX_EXPORT="$(mktemp -d)"
export CARGO_TARGET_DIR="$PWD/.build/postbox-conformance/rust"
export POSTBOX_SWIFT="$PWD/.build/postbox-conformance/swift/debug/PostboxProbe"
LLVM_PROFILE_FILE=/dev/null cargo test --locked --test conformance
python3 -B scripts/report.py "$POSTBOX_EXPORT" resources/corpus.csv
```

Review any differences in the Rust cases and exported steps. After approving a deliberate change, run `python3 scripts/report.py "$POSTBOX_EXPORT"` and `python3 -B scripts/index.py` to update the catalog. Only a complete conformance run can supply the catalog.

## Run the suite

```sh
swift test --build-system native
./run.sh coverage
./run.sh regressions
./run.sh strict
```

- `swift test --build-system native` or `./run.sh` runs the Rust conformance suite against Swift, checks the trace checksums and reports ordinary line coverage.
- `./run.sh coverage` also exercises coding, migration, history, SQLite and collection failures in isolated Swift child processes. Each child is expected to terminate at a specific source location. The [coverage report](reports/progress.md) shows ordinary coverage separately from the combined total.
- `./run.sh regressions` checks the intended outcomes for four known Swift defects. Those tests currently fail.
- `./run.sh strict` runs the combined coverage and regression checks. It fails on incomplete Swift reference mappings, missed lines, functions or source regions, or when branch coverage is missing or incomplete.

The [measurement details](reports/metrics.json) come from the instrumented Swift build. Lines are counted once per source line, even when multiple functions or specializations overlap. LLVM reports functions and source regions separately. The current Swift toolchain emits no branch counters for Postbox, so branch coverage is unknown.

For a focused repeat, run `./run.sh targets`. It runs the named Swift-backed Rust cases for the [original 46 lines](resources/targets.csv) separately, checks their trace checksums, verifies child profiles and writes [per-case hits](reports/individual.csv). It fails on any lost expected hit. It leaves the full coverage report unchanged. Full runs also write [the 46 results](reports/target-results.csv) directly from the complete profile. Neither view removes lines from the denominator.

The [Swift runner](scripts/parallel.py) starts the database timeout and scheduled maintenance cases alongside the rest of the suite. It checks that the two groups cover every discovered Rust test exactly once, validates both pass counts and uses one trace directory for checksum verification. The five-minute lock deadlines remain unchanged.

Allow at least five minutes and 12 GB of temporary disk space for a full coverage run. The runner keeps the merged profile and removes raw counters after a successful report. Use `POSTBOX_KEEP_RAW=1` to retain the individual profiles. Two separate child processes hold a database lock until the production 300-second timeout. The owner must still open and read the committed row. A standalone migration must return SQLite busy and leave that row intact. The cache test waits one five-minute maintenance interval. A fourth case verifies the scheduled 30-second media cleanup. Only these four tests receive longer child deadlines. Set `POSTBOX_ISOLATED_BUILD=1` for an independent build directory when running concurrent checks.

The [reachability review](reports/reachability.csv) accounts for every missed line, including unresolved inputs. Start with [measured progress](reports/progress.md), [rewrite readiness](reports/STATUS.md), [Rust tests](tests/conformance.rs) and the [trace catalog](resources/corpus.csv). The [behavior register](resources/behaviors.csv) maps each case to its Rust source. The [original pilot](docs/pilot.md) is historical.

Requires the prepared checkout with generated Lean bindings, SwiftPM, Xcode command-line tools, Python 3 and Cargo. The helper builds in the package’s .build/postbox-conformance directory. Test stores are temporary. Set POSTBOX_CANDIDATE to an absolute executable path and POSTBOX_BACKEND to candidate or both for replacement testing. No replacement was supplied or verified.

## Working set

| Open | Use |
|---|---|
| [Roadmap](docs/roadmap.md) | Milestones, build route, risks and the 100% decision |
| [Test contract](docs/contract.md) | Protocol, precision rules, first full example and failure checks |
| [Task board](docs/tasks.md) | Assignments, dependencies, exact scenarios and exit criteria |
| [Source inventory](resources/sources.csv) | One owner per Swift source, with empty measurement fields for the baseline |
| [Reference inventory](resources/references.csv) | Map each existing Swift test declaration to Rust cases or an explicit disposition |
| [Preferences](tests/domains/preferences.rs) | Rust operations and expectations for commit events and reopen |

## Baseline · 27 December 2026

Checkout `/Volumes/SnapBackSSD/Private/Telegram/public_macos` at `b46c9710736a395bc97f3624475cfdfddbde6b32`. Paths below refer to `submodules/telegram-ios/submodules/Postbox` at `32c67f0439d687ab81fb288ec40ca7df5f9d5e8b`.

- 243 tracked Swift source files and 65,319 physical lines. One additional local generated source brings the initial audit to 244 files. Physical lines measure size only.
- 85 tracked Swift files under Tests. A static scan found 652 test declarations in 81 files, including four benchmark-named methods. Discovery, execution and coverage remain unmeasured.
- Postbox schema 25, with 13 registered upgrades from 12 through 24. The SwiftPM manifest exposes the library. Bazel declares tests and benchmarks separately.

**Proposed meaning of 100%** · Require zero missed executable Swift lines from Rust-driven runs, plus zero uncovered agreed behaviors. Report branches, regions, functions and platform gaps separately. The original request does not specify the metric. Confirm it before anyone calls the work complete.
