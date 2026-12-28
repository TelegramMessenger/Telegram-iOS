# Full offline linked run, December 28, 2026

**4,427 of 4,427 passed in one run.** Exact discovery and execution matched the 4,420 [original IDs](../current/evidence.csv) plus the [seven additions](snapshot.json). No retries or supplemental profiles contributed. The instrumented Swift bundle in `.build/bounded-90ee/swiftpm` had the same SHA-256 before and after the run.

| Phase | Passed | Nonempty profiles |
|---|---:|---:|
| Ordinary, five threads | 4,397 | 5,187 |
| Traps, one thread | 29 | 322 |
| Real idle deadline, 1,222.90 seconds | 1 | 1 |
| Total | 4,427 | 5,510 |

The [receipt](full.json) records exact ID and outcome digests, prior failures, phase exits, observation and launch digests, and coverage totals. All phases exited zero. Each launch index matched a raw profile. Counts matched per suite, including the trap adapter's per-input launches. The two expected ordinary range aborts produced continuous profiles and the expected fatal diagnostics instead of serialized batches. Each isolated profile recorded one hit on each of PendingMessageManager.swift lines 1561 and 1562. The strict merges consumed every raw file once.

The [line ledger](full-lines.csv) records 201,498 hits of 203,567 instrumented TelegramCore lines (98.9836%), with 2,069 misses. Nine of 865 source files lacked instrumentation. There were 31 untrusted counters, including five in Network/MultipartUpload.swift at lines 347–350 and 368. Line coverage cannot establish behavioral completeness or candidate parity.

All six distinct failures from the [original](../current-results.md), [fill](../fill/README.md) and [isolation](../isolation/README.md) full runs passed this time. Those failures remain recorded. The [independent bounded schedules](../bounded/README.md) still have seven failures in 28 concurrent checks. Three slow subscriber schedules delivered termination before dropping. Three coalesced folder schedules and one immediate folder schedule lost the pull. This run did not rerun those supplemental schedules or resolve those ordering gaps.

Run `python3 -B Roadmap/contracts/full.py` from TelegramCoreRust to verify the compact record. Collection used `Roadmap/measure.py "$r" linked` with a fresh scratch directory, the shared SwiftPM directory linked at `$r/swiftpm`, and the existing offline sandbox with loopback only for the ordinary HTTP fixture. The [streaming exporter](../fill/stream.py) merged completed ordinary launches in batches of 300 and finalized after all three results were written. Collection checked the raw merge lists, then retained the compact receipt and line ledger.
