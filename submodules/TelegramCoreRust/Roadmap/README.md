# TelegramCore rewrite readiness

The release goal is one reversible adapter switch. Freeze what callers observe today, run the identical inputs against Rust, and require identical outputs, effects and durable state. A Rust implementation can change its internal structure without changing the fixtures.

## Rust test policy

Write each new scenario in Rust, including its setup, ordered actions, expected values and assertions. Use the [TelegramCoreRust](../README.md) bridge and [LeanSyncCoreRust](../../LeanSyncCoreRust/README.md) probes only to invoke the current implementations and return observations. Existing Swift tests can identify behaviors to port. A worker must deliver a runnable Rust test to claim those behaviors.

Track the current macOS SwiftPM run through [rust-gaps.csv](rust-gaps.csv) and Lean through [coverage.csv](../../LeanSyncCoreRust/coverage.csv). Use the [measured Rust results](RESULTS.md) for progress updates. Keep historical Swift profiles out of both measurements. A line hit alone cannot close a packet. The historical simulator baseline is in [gaps.csv](gaps.csv). Keep [unreachable branches](../BLOCKERS.md) in the raw totals pending review.

**Status** — Inventory created at parent revision `b46c9710736a395bc97f3624475cfdfddbde6b32`. The historical coverage reference is `submodules/telegram-ios` at `6e7316a65a86d12d545fa9186b83a8bedae25709`, subtree `submodules/TelegramCore` at tree `faaffc5de61b912e874dcf7095f407a725a71514`. The [channel lookup fix](concurrency.md#channel-lookup-fix) updates four source pins on top of `49217956da`. The [story reaction fix](concurrency.md#story-reaction-delivery-fix) updates the story list source pin on top of `406897232a`. Historical coverage remains separate. Rust parity is unmeasured. The fixture corpus is under review.

## Overall progress

Run `python3 -B progress.py` here to reproduce the percentages from both Rust coverage reports. The command rejects missing or duplicate rows and changes to either baseline denominator. Review any instrumentation changes before updating the denominators.

Report the two module percentages alongside one weighted line metric. Sum `rust_hits` in the TelegramCore inventory and `lines_hit` in the Lean inventory. Divide by the sum of `lines` and `lines_total` from those same files. Use the latest verified runs and round only the final percentages. Leave uninstrumented files listed as gaps.

This metric mixes instrumented Swift source lines and generated C lines from Lean. Code generation affects the weight of each module. Report branch outcomes, behavior checks, and candidate parity separately. A passing focused test changes the verified line metric only after a fresh coverage run.

## Start here

1. Read [the pilot](PILOT.md). Dispatch PIN and FORMAT independently. Use [the coordinator guide](OPERATIONS.md) for every handoff.
2. [files.csv](files.csv) assigns one primary packet per tracked file, with content digest and line count. [tasks.csv](tasks.csv) gives each task its prerequisites, model and deliverable. Join M0202, T0202 and V0202 to packet 0202. Preserve leading zeros. To verify a clean snapshot from the repository root, extract `git archive 6e7316a65a:submodules/TelegramCore` into an empty directory and pass that directory to `python3 -B submodules/TelegramCoreRust/Roadmap/queue.py verify`.
3. Run `python3 -B queue.py` here for status and the first 12 eligible tasks. The queue is a local planning tool. A coordinator dispatches workers and records evidence. No background runner is installed.

## What 100% means

| Inventory | Files | Required evidence |
|---|---:|---|
| Swift in Sources | 865 | Every declaration and decision mapped to cases, including private code and feature flags |
| Tests | 297 | Discover actual test IDs, helpers, skips, variants and assertions. Link existing evidence before adding cases |
| SyncCore | 364 | Distinguish executable Lean, models, proofs, bindings and tools. Link proof assumptions to boundary tests |
| FlatBuffers and FlatSerialization | 61 | Schema evolution, generated artifact provenance, legacy reads, round trips and byte compatibility |
| Build and guidance | 6 | Resolve target membership, defines, generated inputs and documented invariants |

Dependency implementations such as Postbox, TelegramApi and transport have separate owners. Test their observable interactions with Core, including real disposable storage. Include app-facing compatibility probes through TelegramCoreBackend. Report those separately. Inventory generated runtime code after building. Never include documentation or proof text as executed code.

For each target, platform and variant publish numerator, denominator, missing IDs and raw report for each metric separately. Require all applicable obligations to pass.

- **Structural** — 100% of executable lines, functions, regions and branch outcomes. Reconcile source lists with coverage exports, including files with zero hits. If instrumentation lacks branches, enumerate guards, short circuits, switch arms, thrown errors and early exits with stable decision IDs and paired witnesses. Label manual evidence separately. Missing measurements remain unknown.
- **Behavior** — 100% of the reviewed contract catalog, valid and invalid state transitions, error mappings, persistence versions, cancellations and effect orders. Enumerate finite domains exhaustively where feasible. Record bounds for generated inputs, scheduler interleavings and retry counts. Test each boundary below, at and above. Include combined conditions where each operand can independently change the outcome.
- **Sensitivity** — Every critical seeded defect must fail the intended assertion. Report killed, surviving, invalid and independently proven equivalent mutations separately. Any unexplained survivor, flaky result, unexpected skip or untested configuration blocks sign-off.
- **Parity** — Every frozen case passes twice from clean state on the reference and candidate, with zero unexplained differences. Run candidate-native structural coverage separately. A missing adapter operation fails the run.

Keep the full denominator visible. Record unreachable or unsupported items with source evidence, owner and review date. An exception leaves a gap in the original goal. Finite tests cannot certify every possible input or concurrent execution. State the tested bounds whenever publishing a percentage.

## Execution milestones

**1. Establish the reference.** PIN verifies an isolated full dependency checkout and manifest. BUILD uses the pinned repository's Bazel targets under `//submodules/TelegramCore:` named `TelegramCoreTests`, `TelegramCoreTestsLeanSyncCore`, `TelegramCoreTestsOneMachine` and `TelegramCoreTestsSwiftIndex`. Preserve each BUILD environment, record discovered, executed, failed and skipped IDs, toolchain, defines and profile artifacts. Keep manual benchmarks separate. SwiftPM alone omits model inputs. FlatSerialization sources and Lean SwiftPM outputs need generation, and the generator can touch sibling Postbox. Run only inside the private dependency tree.

**2. Prove the harness.** FORMAT and REPLAY define a language-neutral reader and reference capture. PILOT requires the four cases in the pilot table and negative controls. Mapping can proceed in parallel after PIN. Prioritize sequencing, durable writes, authorization, sends, network cancellation and payment amounts.

**3. Expand and challenge.** Complete each packet under the guide. Review groups of up to 20. JOIN merges compatible profiles only, audits missing IDs and runs integrated scenarios. Include offline send → retry → duplicate acknowledgment → restart, account removal during download, two-account cache isolation, interrupted migration and rollback, and sync holes after offline deletion. Assert state after every step.

**4. Freeze and switch.** FREEZE signs off the versioned manifest, fixture digests and replay command. SWAP requires a candidate behind the same adapter, read-only shadow comparisons on cloned stores, and old → new → old reopen tests. Never issue duplicate real side effects. Flip one selector in an isolated host, force restart mid-write, revert the selector and verify no lost IDs, duplicate sends or unreadable records. EXIT requires the independent audit above and an archived rollback transcript. Product rollout is a separate decision.

See the [verified reference run](RESULTS.md) for measured counts and toolchain differences.
