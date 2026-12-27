# Coordinator runbook

Use GPT-6.3 Astra Medium for specification and independent review, GPT-6.2 Sol High for mapping and implementation. Select Fast when exposed and record the actual tier. Keep one coordinator as the only ledger writer. Start with four pilot workers, then fill available slots with independent packets. For 12 slots reserve two for review and one for integration. Bound build concurrency by disk and memory, and serialize shared generation.

## Dispatch

Run `python3 -B queue.py`. The output is a dependency check and a preview of eligible work. Select any open row whose prerequisites are done. Append a claim to events.csv before dispatch and rerun the check. Use a unique worker ID and a dispatch reference in evidence. For example, the first event could be `PIN,claimed,astra-01,dispatch-001`. Replace examples with real receipts. The ledger accepts open → claimed → done or blocked. Return blocked or claimed tasks to open under the original owner with the reason before reassignment. A done entry points to the reviewed report. Verify evidence manually. The script checks ordering and owners, without launching agents or certifying results.

Send this brief with the matching rows from files.csv and all upstream reports.

> Own only the assigned task and its evidence directory. Verify the pin and read existing tests first. Return the exact operation IDs, evidence paths, commands, variant, observed totals, missing cases and next dependency. Report blockers immediately. Never regenerate expected values to make a failure pass. Use synthetic inputs and offline adapters only. Keep code, private checkouts, generated files, caches, logs and temporary files inside this worktree. No shared checkout changes, account access, commits or pushes.

Give each worker a private worktree-relative evidence directory under `runs/<run>/<task>/`. Assign exclusive test paths before editing. Route shared harness changes through REPLAY's owner. Follow repository size rules, prefer data-driven fixtures and preserve existing assertions. Keep tool homes, scratch paths and build outputs private. Stop a build if tool isolation cannot be guaranteed.

## Packet acceptance

- **M** produces obligations.csv with file, symbol, decision or transition ID, variant, precondition, stimulus, expected observations, current test ID, gaps and owner. Trace cross-file behavior to one primary owner. Split oversized files by symbol into child assignments recorded in the packet report. Resolve all children before closing the parent.
- **T** produces cases, runner results, uncovered IDs and a reproduction command. Contract packets exercise behavior. Baseline packets map existing assertions to reusable cases and explain skips. Model packets run differential traces and check proof assumptions against host conversions. Codec packets verify old and new readers, malformed inputs in isolated harnesses and stable re-encoding. Build packets reconcile defines, target membership and documented rules. Attach evidence for nonexecutable classifications.
- **V** uses a different worker. Derive expectations independently, repeat clean runs, perturb one meaningful outcome per critical decision and prove the test detects it. Reject weak assertions, ignored events, shared expected-value logic and uncontrolled clocks. Return defects for repair under the still-open review before accepting. Record every retry.
- **G** reconciles packet reports against source hashes. Before JOIN check that every obligation has an owner, no baseline test disappeared and no dependency was counted twice.

Collect heartbeats at each milestone and every 15 minutes during active execution. At two missed intervals check the worker and pending builds before reclaiming. Confirm the old writer stopped first. On failure preserve the seed and artifacts, isolate the failing configuration, and retry once from clean state. Escalate persistent failures with the smallest reproducer. Publish counts by state, oldest blocker, coverage gaps, replay differences and next ready tasks after each wave.

## Refresh

For the same pin run `python3 -B queue.py verify PATH` against a pristine export of the TelegramCore subtree. Extra generated files fail the comparison. For a new revision copy queue.py into a new private plan directory with a header-only events.csv and run `python3 -B queue.py generate PATH`. Compare by path and digest, since packet numbers may shift. Reopen affected consumers and rerun the pilot. Keep previous evidence immutable.

## Refresh the line backlog

Use only compatible profiles built from the same source snapshot. From the package directory, run the following with the six LCOV exports in a private results directory. Use the four configurations and the additional seeded run for the reference tests. Add the new package last.

```sh
python3 -B Roadmap/queue.py verify ../TelegramCore
python3 -B coverage_report.py --output "$results/baseline.json" "$results"/{default,LeanSyncCore,OneMachine,SwiftIndex,seeds}.lcov
python3 -B coverage_report.py --output "$results/combined.json" "$results"/{default,LeanSyncCore,OneMachine,SwiftIndex,seeds,linked}.lcov
python3 -B Roadmap/gaps.py "$results/baseline.json" "$results/combined.json" "$results/gaps.csv"
```

The CSV joins source hashes and packet owners to inclusive uncovered line ranges. The new_hits column measures lines added to the existing suite union. A file without line counters stays omitted. Check each omitted source manually. Before assigning the next worker, inspect zero-hit files and the largest remaining gaps, then check dependencies in the queue. Even a file with every line hit still needs separate branch and behavioral review.

## Check discovery and skips

Save complete XCTest console logs. Inspect runs separately if the test bundles were built with different module names. Run this command from the package root with logs for the four reference configurations, the seeded selection and the optimized benchmark selection.

```sh
python3 -B Roadmap/variants.py "$results"/{default,LeanSyncCore,OneMachine,SwiftIndex}.log --extra "$results/seeds.log" --extra "$results/benchmarks.log" --output "$results/matrix.csv"
```

An empty supplemental column means the test was outside that selection. The script rejects duplicate results, incomplete logs and totals inconsistent with the XCTest summary. Never combine release profiles with debug profiles. When LLVM counters exceed the signed 64-bit range, coverage_report.py lists them under untrusted_counters and keeps those lines unconfirmed unless a valid positive hit exists in another profile.

## Fast offline checks

Build the linked macOS test bundle once. From TelegramCoreRust run selected classes in separate XCTest processes, with one temporary home and log per suite. Use a private output path in the worktree. The module invocation prevents Roadmap/queue.py shadowing the Python standard library.

```sh
python3 -B -m Roadmap.groups "$bundle" --out "$results/groups" \
  --xctest "$DEVELOPER_DIR/usr/bin/xctest" --jobs 4 \
  PrivacyModelContracts SessionModelContracts GroupCallNetworkContracts CacheUsageContracts
```

Each group must report at least one test, match the requested class and finish with no skips or failures. Inspect each test.log for diagnostics. Use the fast run to isolate failures. The complete linked run in one process still checks shared state, and only the combined compatible simulator profiles update the Swift coverage report.

For full macOS isolation, capture the test list from the same SwiftPM build and scratch directory as the bundle. Run the command below with that list in `$results/tests.log`. The inventory check rejects duplicate identifiers, missing classes, unexpected methods, incomplete runs, skips and failures.

```sh
python3 -B -m Roadmap.groups "$bundle" --out "$results/groups" \
  --xctest "$DEVELOPER_DIR/usr/bin/xctest" --jobs 4 --inventory "$results/tests.log"
```

Always report a single-process failure separately even when every isolated class passes. The SQLite journal setup issue is tracked in [the review list](../BLOCKERS.md).
