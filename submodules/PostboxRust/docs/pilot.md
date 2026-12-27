# Pilot evidence · 27 December 2026

[Current execution report](../reports/progress.md) · [Open defects and next tasks](../reports/STATUS.md) · [Trace checksums](../resources/corpus.csv)

**Six tests passed** on macOS arm64 with Swift 6.4.2 and Cargo 1.96.1. The pilot drives the actual checkout through public Postbox APIs. Rust owns the inputs, observations to expect and failure checks. The adapter opens encrypted synthetic stores with a minimal seed. It does not use TelegramCore account data.

| Case | Evidence | Limit |
|---|---|---|
| P01 | Nine steps, duplicate watch keys, read-your-writes, precommit scan, exact emission and silence assertions, fresh-process reopen | One watched key |
| P02 | 512 generated transactions in four child processes, compared to an independent ordered-map model | One deterministic stream with six keys |
| P03 | Exit 77 inside the transaction. A new process returns aa instead of the interrupted ff | Before preference flush only |
| C01 | Four fixed records, checked separately in both directions, including Int32 limits, U+FEFF, empty and embedded NUL | Three field types |
| T01 | Two callbacks run in registration order after the body and before the result and next transaction | No explicit check of the internal disposed flag |
| H01 | Rejected missing and altered events, stale reads, wrong step, reordered reads and incomplete or extra replies | Comparator controls only |

**Fault demonstration.** A temporary proxy forwarded actual Swift observations except that it dropped P01 step 5's repeated snapshot. The Rust test failed at P01/5 with expected [{"01":"bb"}] and actual []. The final key value was unchanged. This demonstrates sensitivity to missing events. Implementation-level mutation coverage remains open.

**Switch rehearsal.** Candidate-only and both modes passed with the same Swift executable standing in for a candidate. This proves process selection and reuse of the cases. No independent replacement has been tested.

**Measurement.** A clean run produced nine normal process profiles. The interrupted child receives no credit. The build input list matched all 244 inventoried Swift files. The preliminary Debug baseline is 3,939 covered out of 54,819 mapped source lines (7.19%), with 50,880 missed. An earlier run covered 3,937 (7.18%). The only difference was Postbox.swift lines 4940–4941, the diagnostic for transactions lasting over 10 ms. This timing-dependent path can fluctuate while assertions stay identical. See [coverage.csv](../reports/coverage.csv). The script counts each file and line number once using LLVM show. Raw LLVM function summaries can count the same source line repeatedly. Twelve files without mapped counters are listed for review. They contain declarations, protocols, imports or empty content in this revision. A missing profile or changed source set blocks the pilot report. This is not a cross-platform or release sign-off.

**Diagnostics to retain.** Fresh synthetic stores log a missing t19 table during initialization. That ID maps to peer notification settings. The exercised operations passed, but the cause and relevance to notification tests remain open. SwiftPM warns about the existing ManagedFile dependency path to SSignalKit and deprecation of its native build-system option. The test host routes library diagnostics to stderr to preserve the reply channel.

**Transport finding.** Sending a leading U+FEFF as a JSON string lost that scalar on input. C01 now sends the input string as UTF-8 hex. The originally expected bytes pass unchanged. Keep the exact byte checks when extending string cases.
