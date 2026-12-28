# One suite, two implementations

[Current execution report](../reports/progress.md) · [Open defects and next tasks](../reports/STATUS.md) · [Trace checksums](../resources/corpus.csv)

**Rust owns the specification.** The pilot sends JSON operations through a process interface. The planned typed API must preserve these semantics. A Swift process translates requests into real Postbox calls and returns observations. Later a candidate adapter implements the same interface. No test may inspect the backend name, change its expectations by implementation, or calculate expected values by calling Swift.

After running ./run.sh, select the backend from this directory. Set POSTBOX_CANDIDATE to the absolute path of a compatible executable for candidate or both mode.

```sh
export POSTBOX_SWIFT="$PWD/.build/postbox-conformance/swift/debug/PostboxProbe"
POSTBOX_BACKEND=swift cargo test --locked --test conformance
POSTBOX_BACKEND=candidate cargo test --locked --test conformance
POSTBOX_BACKEND=both cargo test --locked --test conformance
```

The switch selects an adapter. In both mode run independently on identical fixture copies and compare each against the approved expectations and against the other. Reject missing capabilities, unknown commands and partial runs. The switch makes testing a rewrite simple. It cannot automate the rewrite.

## P01 · Preferences

The [Rust preference case](../tests/domains/preferences.rs) specifies nine operations and their expected outcomes. Rust strips `expect` before sending the request. Use a fresh disk store with no preference rows. Encode opaque bytes in lowercase hex. The watch publishes snapshots of the requested keys. Each transaction returns reads in invocation order. A replace returns the previous value observed by the update closure. A scan returns the sequence of stored values. Writes have no return slot.

| Step | Action | Reads | Complete event list |
|---|---|---|---|
| 1 | Subscribe to key 01 twice in one key list | [] | [{}] |
| 2 | Read 01, put aa, replace with bb, read 01, scan in one transaction | [null, aa, bb, []] | [{01: bb}] |
| 3 | Put bb again | [] | [] |
| 4 | Put cc at unwatched key 02 | [] | [] |
| 5 | Put aa then bb at 01 in one transaction | [] | [{01: bb}] |
| 6 | Delete 01 | [] | [{}] |
| 7 | Delete 01 again | [] | [] |
| 8 | Dispose, drain, close and restart on the same directory | [] | [] |
| 9 | Read 01 then 02 | [null, cc] | [] |

The keyed read sees the pending value. Enumeration scans stored rows before the commit. The view processes both changes at step 5, so the final snapshot repeats. A comparator that deduplicates adjacent snapshots would hide this behavior. The pilot confirmed the source-derived expectations from `Sources/Postbox.swift` (preferencesView and Transaction), `PreferencesTable.swift` (get, enumerateEntries, beforeCommit) and `PreferencesView.swift` (replay). Review the precommit scan separately as a possible implementation detail before freezing it.

## Target protocol v1

The [trace register](../resources/corpus.csv) lists the implemented operations. The pilot examples cover the original subset.

- Use framed JSON Lines over process pipes. Stdout carries only protocol records. Bound record size, step count, runtime and child memory. Reject malformed or duplicate replies, mismatched IDs, extra output and missing completion. Keep diagnostics on stderr. Rust handles process lifecycle and restart.
- Match version, case, step and status exactly. A successful P01 response includes reads and events. Expand other cases with typed error codes, stream IDs, per-stream sequence, callback events, barrier and durable state. Record a seed, clock, schema, build digest and fixture digest per run. Encode full-width integers as decimal strings when transporting domain IDs.
- Establish registration before writing. Drain the transaction queue and observer delivery queues through acknowledged barriers before asserting silence. Replay may occur before storage commits. Use completion or afterCommit as the commit boundary. Prove disk durability with fresh-process reads. Preserve ordered streams and multiplicity. Assert only defined ordering across independent streams. Use deadlines to fail hangs, never sleeps to prove silence.
- Keep absent, null, empty data, zero and absent map entries distinct. Compare ordered rows without sorting. Sort only true sets and unordered map keys. Control time, locale, timezone, IDs, scheduling and synthetic resources. Compare stable bytes exactly. Compare logical rows for encrypted databases with randomized file bytes.
- On failure report the first divergent step, expected and actual field, preceding requests, seed, build and replay command. Save only synthetic data. Reproduce with a reduced trace. Separate harness errors, implementation differences and deliberate product changes.
- Freeze approved fixtures with version, provenance, reviewer and digest. Never regenerate them automatically from the current implementation. For suspected bugs keep a characterization case, an intended outcome and a decision record. Review any change to expectations separately.

## Storage and maintenance observations

The [checkpoint case](../tests/domains/portable_wal.rs) writes an initial binary value and updates it with a second writer while automatic WAL checkpointing is disabled. Keep that connection open. Return the value from a copy of the main file alone, the value from the live store and the value from a second main-file-only copy taken after the passive checkpoint.

The [retention cases](../tests/domains/portable_media.rs) invoke the public setter and await a cache-index change. Return the ordered file bytes and index membership for each fixture before and after the scheduled scan. The unlimited size setting disables the short-lived age policy even when a finite age is supplied.

The [maintenance cases](../tests/domains/portable_hooks.rs) sample cache usage on the owning queues. The release operations return three arrays of nonnegative byte counts followed by the actual contents before and after release. The arrays are measured after the first read, after release and after rereading. The primary store, media index and cached representation index appear in that order for the Postbox operation. Each narrower operation samples one connection. Rust checks that each counter falls and then rises and verifies both content snapshots. The trace stores these relations as Boolean arrays because exact byte counts vary by implementation. Swift uses test-only reflection to get the existing database handles and queries SQLITE_DBSTATUS_CACHE_USED. Layout changes can break this observation. Open-file snapshots contain only logged fixture names, sorted independently of descriptor allocation.

## Portable failure replies

Each [portable error case](../tests/domains/portable_errors.rs) runs alone against an isolated store. A candidate returns one JSON line with the request version, case and step, status `error`, the listed `error` identifier, and empty `reads` and `events` arrays. It exits successfully. An abnormal candidate exit always fails.

| Operation | Required error | What the Swift probe executes |
|---|---|---|
| `["storeaudit","strictBusy"]` | `transaction.begin.busy` | Set strict handling before opening, hold a competing immediate transaction, then request a write transaction on the locked database. The valid strict write control is D02-audit-strict. |
| `["misc","rawCodable",true,"01fe",-9]` | `raw_object.encode.unsupported` | Pass raw bytes and signed type hash to the raw object initializer and invoke the standard JSON encoder. |
| `["misc","rawCodable",false,"5b5d",0]` | `raw_object.decode.unsupported` | Invoke the standard JSON decoder on the valid empty array. The final argument is unused for decoding. |

Swift Debug terminates at the failing operation. Rust requires a signal, no reply and a single exact recognized diagnostic before translating that diagnostic to an identifier. The diagnostic mapping is independent of the expected identifier in the Rust case. The separate Swift guards retain the original trap locations and additional inputs. These cases specify failure categories for a replacement. They do not require a replacement to reproduce Swift process termination.

## Prove the tests can fail

| Perturbation in a fake response or isolated copy | Required diagnosis |
|---|---|
| Drop the repeated event at step 5 | Missing snapshot at P01/5 despite matching final state |
| Replace the empty snapshot at step 6 with silence | Expected one event, observed zero |
| Swap two afterCommit callbacks | First differing event index |
| Change a byte in an encoded string | Offset and expected versus observed byte |
| Return stale state only after restart | Divergent persisted key at P01/9 |
| Skip a case or return success without a reply | Incomplete run, blocked sign-off |

Keep a separate Swift diagnostic suite driven by Rust for private tables, hooks and unreachable-by-public-API cases. A future backend needs only the portable operations and agreed persistence formats. Each diagnostic covering a user-visible consequence must link to a portable case.

## Cross-process commit boundaries

P05 sends `["interrupt","01","00ff","afterCommit"]`. The probe exits 78 from the afterCommit callback with no reply. The next process must observe the new bytes and untouched adjacent key. Replaying the write is silent. A later deletion emits the survivor and survives a second reopen. The three-argument interrupt still exits 77 before commit.

D04-MEDIA-LOOKUP and D04-MEDIA-DELETE use the reference media fixture with namespace 22 and a distinct process for step 3. The reader holds its original connection while Rust waits for the writer to exit. The reader's preceding reply is the writer's start barrier. The first schedule reads the new message and media before deletion. The second deletes immediately after the writer exits. Both require exactly one deletion callback, no remaining record, a replacement label after ID reuse, and the new owner after restart. These store-level equivalents of TelegramCore's AnotherProcessTablesTests use synthetic media and do not test poll decoding.

## In-place upgrade rollback

REC-INPLACE-12 through REC-INPLACE-20 and REC-INPLACE-22 through REC-INPLACE-24 run every registered in-place migration in a transaction, closing without a commit. A read-only connection must still see the prior version, master ID 7777, an empty value at 00, 80ff at 0000 and no row at ff. Progress is [0] at 18, [0,10000] at 20 and 22, and empty otherwise. Version 21 has a standalone migrator with its own commit contract.

REV-NOTICE-PENDING is a Debug-only guard. Rust supplies the same notice fixture twice and switches off the explicit flush on the second operation. The first returns stale and fresh bytes. The second must trap at NoticeTable.swift line 88 before a second reply.
