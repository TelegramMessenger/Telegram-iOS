# Rewrite acceptance contract

[Current execution report](../reports/progress.md) · [Open defects and next tasks](../reports/STATUS.md) · [Trace checksums](../resources/corpus.csv)

The replacement team receives the Rust suite, fixture data, protocol, compatibility decisions and storage specification. It must be able to implement the supported behavior without consulting Swift source. The test team keeps the reference implementation separately. A reviewer must demonstrate this handoff on a complete domain before scaling it to the full rewrite.

## Mandatory release gates

1. **Inventory.** Assign every public operation, persisted format, view and failure policy a stable behavior ID. Reconcile the register with Swift API discovery, source inventory, existing tests and actual built configurations. Mapped lines without assertions, diagnostic-only public behavior, unknown platform coverage and unresolved exceptions block completion.
2. **Independent expectations.** Freeze golden inputs and outputs under version control with a digest, reviewer, provenance and decision record. Include exact field order for stable encodings, byte lengths, boundaries, absence, errors, notification multiplicity, ordering and silence. Cross-check with explicit rules or an independent model. Never copy a Swift output directly into an expectation on failure.
3. **Generative tests.** For each stateful domain require at least 1,000 deterministic sequences across multiple seeds in the extended run. Include empty, duplicate, boundary, adversarial ordering, failure and restart cases. Retain the seed and shortest reproducer for each mismatch. Publish the number of sequences separately from the number of operations.
4. **Mutation tests.** Seed faults in isolated implementations and response streams. Include missing, extra and reordered events, byte corruption, stale reads, dropped writes and false success. Every specified fault must fail at the expected case and step. Explain equivalent mutants independently. The comparator self-test alone cannot satisfy this gate.
5. **Recovery.** Interrupt writes before commit, after commit before acknowledgement, at each upgrade boundary and during file replacement. Verify atomicity and preservation of prior committed rows on fresh-process reads. Exercise concurrent readers, low disk space and repeated retries. All inputs and keys are synthetic.
6. **Replacement.** Run the frozen corpus on Swift, candidate and both, then on the candidate without Swift installed. Compare case lists and digests. For each shared schema test Swift → candidate → Swift and candidate → Swift → candidate using separate copies. Verify bytes, logical state, errors and events. Never downgrade the only copy.
7. **Sign-off.** Zero unexplained differences, zero missing behavior cases and zero uncovered executable Postbox lines across agreed configurations. Report branch availability, raw omissions, coverage of the replacement and unresolved decisions separately. The CTO approves any change to the agreed scope.

## Protocol implemented by the pilot

The executable receives two arguments, an isolated database directory and create or reopen. Rust provides a finite UTF-8 JSON Lines batch on stdin and reads one JSON object per line from stdout. The process exits after EOF. Each request has version 1, a case string, a one-based step and an op array. Return only version, case, step, status "ok", reads and events. Preserve array order and duplicates. No expectation is passed to the child. Rust compares complete JSON values, ignoring object member order. A batch has a 35 second timeout and an 8 MiB post-exit reply limit. Only trusted test inputs are supported. Unknown operations fail the process.

| Case | Rules |
|---|---|
| P01 | Follow contract.md and the [Rust preference case](../tests/domains/preferences.rs). A restart acknowledges disposal, ends a batch and starts a fresh process with the same directory. Watches end at restart. |
| P02 | Watch replaces the active watch. Unwatch drains and disposes it. Scan returns precommit values in binary key order including duplicates. Keyed reads see pending writes. Replay each watched mutation in order and emit one final snapshot if any mutation changed a watched value. Compare Rust BTreeMap state with Swift for 512 transactions from seed 0x504201. |
| P03 | Interrupt takes a key and value in hex. Set inside the transaction body and immediately exit 77 without a reply. All preceding replies must exist. Reopen and verify the previous committed value. This interruption occurs before the preference cache flush. |
| C01 | Encode takes a signed Int32 and valid UTF-8 bytes in hex. Return one hex record. Decode takes that independent record and returns the number, string and explicit-nil indicator. Field names n, s, z each have one-byte length 01 and ASCII key. Tags 00, 04, 0b denote Int32, string and nil. Use little-endian Int32 values and byte lengths. Preserve U+FEFF, embedded zero and empty text. |
| T01 | Register two afterCommit callbacks. Return the ordered log body, first, second, result, next. Checking transaction disposal itself remains open. |

Next protocol tasks include typed error replies, event stream sequence IDs, explicit cross-queue drains, replayable minimized failures, bounded input handling and incompatible-version rejection. A passing pilot does not certify those capabilities.
