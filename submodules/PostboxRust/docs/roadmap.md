# Roadmap and release criteria

[Current execution report](../reports/progress.md) · [Open defects and next tasks](../reports/STATUS.md) · [Trace checksums](../resources/corpus.csv)

The [rewrite acceptance contract](acceptance.md) is mandatory for this roadmap. A team given only the specification, fixtures and Rust tests must be able to build and verify a compatible replacement. The pilot demonstrates the first slice. Its [measured results](pilot.md) are separate from the remaining milestones.

## 1 · Establish the denominator

Freeze both revisions in [README](../README.md), the generated binding digest, compiler, SDK, target triple, build flags and dependency versions. Compare the build input list with [sources.csv](../resources/sources.csv) each run. Detect newly generated or untracked Swift inputs as well as removals. Keep separate records for generated, conditional, declaration-only and empty files. Require a reason and reviewer for every file without counters. Missing instrumentation blocks the report.

Start with macOS Debug. Record disabled paths by build condition. Add applicable release and platform runs for distinct paths before claiming whole-module coverage. A platform-limited report names its platform. Keep SQLCipher, Lean C, SwiftSignalKit, test helpers, the host app and Rust runner outside the Swift Postbox number. Preserve the existing Swift suites and run them separately as regression evidence.

## 2 · Prove one complete vertical slice

Build a standalone test executable linking the real local Postbox and SwiftSignalKit products. Use a dedicated SSD build directory. Check the Lean inputs against `../TelegramCore/SyncCore/generate-swiftpm.sh` before building. Regenerate in an isolated build area if stale. Check import restrictions and the repository Swift size rule before landing adapter code. Keep fixtures synthetic and local. No app launch or account access.

Try Debug SwiftPM with `-Xswiftc -enable-testing -Xswiftc -profile-generate -Xswiftc -profile-coverage-mapping`. Verify the flags reach Postbox itself. Reuse the setup patterns in `Tests/PostboxFixture.swift` and `Tests/MessageHistoryTableFixture.swift`. They import XCTest. Keep test assertions out of the adapter. If fixture dependencies prevent a standalone link, use a dedicated test host to replay the same Rust commands. Preserve the protocol in either build route.

Use in-memory storage for fast isolation and real `openPostbox` for disk checks. Release resources on the owning queue. For reopen, start a new process with the same synthetic parameters and deletion on error disabled on reopen. Only initial creation in a new empty temporary directory uses owner mode. Reopening a fixture over a retained value box cannot prove persistence. See checkout-relative `tools/engine/Tests/EngineTests/TestPostbox.swift` and `PostboxReleaseTests.swift`.

**Exit** · P01 passes twice from clean state. A deliberately suppressed event fails at step 5. A fresh process reads the expected data. A real Postbox method appears in the profile and an intentionally omitted source breaks the coverage check. Record build and runtime costs before scheduling the full suite.

## 3 · Expand with independent teams

Run the [task board](tasks.md) in waves. Specify expected observations before running the implementation. Map every reference row to one or more case IDs, a duplicate with a pointer, a benchmark or a documented unresolved gap. Match runtime test discovery to the static list. Record skips and conditional cases, including the second-volume media migration case gated by `MEDIABOX_HFS_ROOT`. Do not count a benchmark as a correctness assertion.

Maintain a behavior register with ID, domain, source symbol, supported inputs, observable output, failure semantics, Rust case IDs, platform and reviewer. Derive it from public entry points, stored formats, view update types, recovery decisions and the reference inventory. For every risk add boundary, empty, duplicate, failure and restart variants where meaningful. Add deterministic generated operation sequences and reduce every mismatch to a stable regression.

## 4 · Close gaps with evidence

1. Set a fresh `LLVM_PROFILE_FILE=<run>/<shard>/%p-%m.profraw` for Swift children only. Verify normal process exit and profile production. Track intentional crashes separately because a crash may lose counters. Never infer coverage from an exit signal.
2. Merge matching profiles with `xcrun llvm-profdata merge -sparse`. Use `xcrun llvm-cov show` for unique file and line counts and cross-check with `export` and `report` against the exact instrumented executable and all relevant linked objects. Reject stale profiles, missing shards, unresolved paths and mismatched binary IDs. Filter by canonical Postbox Sources paths and reconcile with the inventory.
3. Compute covered executable lines divided by total executable lines from merged counts. Require a positive denominator and **zero missed lines**, without rounding or averaging file percentages. Keep separate configuration reports and identify conditionally omitted paths. Record functions, regions and branches where supported. If branch measurement is unavailable, mark unknown and add explicit decision cases.
4. Require every approved behavior to have executed and passed, including silence and failures. Reject unexpected skips, retries masking flakes, missing expected events, infrastructure failures and outstanding discrepancies. Track Swift-specific diagnostic cases separately from portable cases.
5. For every gap assign an owner and show the uncovered location. Try a reachable public trace, then an internal diagnostic or controlled fault. If unreachable, publish the raw gap and request a scope decision. No silent exclusions, automatic fixture updates or coverage obtained by running legacy Swift assertions.

**CI proposal** · On each change run the pilot, affected domains and a coverage regression check against the last accepted baseline. Nightly run all shards, disk recovery, fixed random seeds and cross-process tests. Before sign-off repeat from clean inputs with shuffled execution order. Retain per-case results, reduced failures, profiles, source manifest and reviewer decisions. A passing incremental gate alone never certifies 100%.

## 5 · Rehearse the replacement

Run the identical portable corpus in Swift, candidate and comparison modes. Verify fixture hashes and test IDs match. Exercise Swift write → candidate read/update → Swift reopen and candidate write → Swift read/update → candidate reopen on disposable database copies for schemas both advertise. Compare decoded records, stable encoded bytes, ordering, events and error categories. Test upgrades on separate copies and restore the pre-upgrade copy for rollback. Never let an older binary open the only copy of a newer schema.

Require zero unexplained differences and explicit decisions on known defects. Run the candidate alone without Swift installed where supported. Measure candidate implementation coverage independently. Swift-only internal probes do not become replacement requirements. This milestone remains pending until a candidate exists.
