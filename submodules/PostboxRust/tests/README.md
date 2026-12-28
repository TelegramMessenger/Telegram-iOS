# Find a Postbox test

Run commands from the PostboxRust directory. Listing reads the catalog without building Swift. The first test run builds the isolated Swift probe. A filter selects conformance tests. Run the four regression checks separately with `./run.sh regressions`.

```sh
./run.sh list message_matrix mutation=undo persistence=reopen
./run.sh test message_matrix mutation=undo persistence=reopen
./run.sh test message_matrix::case_tied_undo_remove_unicode_reopen
./run.sh test hole_boundaries
./run.sh test D09
```

The first two commands select 48 message cases. The third runs one case with tied timestamps, an edit followed by undo, a removal, Unicode text and a reopened store. Copy a full test name from the list to reproduce a failure. Filters combine with AND. A task ID selects the corresponding row in the [roadmap](../docs/tasks.md).

## Explore by behavior

Each row links to the Rust model that predicts results and the set of inputs it covers. A matrix runs every combination as a separate named Rust test with a fresh database. The focused examples check particular edge cases directly.

| Domain | Matrix cases | What the model checks | Focused examples |
| --- | ---: | --- | --- |
| [Coding](domains/coding_matrix.rs) | [490](domains/coding_matrix.axes) | Exact encoded bytes, byte lengths, lookup order and repeated decoding | [Binary boundaries](domains/coding_boundaries.rs) |
| [Storage](domains/storage_matrix.rs) | [540](domains/storage_matrix.axes) | Ordered keys, exclusive bounds, scans in both directions and persistence | [ValueBox](domains/storage.rs) |
| [Preferences](domains/preference_matrix.rs) | [480](domains/preference_matrix.axes) | Read-your-writes, committed scans, observer disposal and restart | [Commit and reopen](domains/preferences.rs) |
| [History holes](domains/hole_matrix.rs) | [576](domains/hole_matrix.axes) | Range splitting, merging and clipping against a set of missing IDs | [Range boundaries](domains/hole_boundaries.rs) |
| [Unread counts](domains/unread_matrix.rs) | [540](domains/unread_matrix.axes) | Cursor ordering, timestamp ties, unread deltas and sync requests within and across transactions | [Read state](domains/unread.rs) |
| [Outgoing queue](domains/queue_matrix.rs) | [480](domains/queue_matrix.axes) | Delivery transitions, pending actions, per-peer failures and namespace counts | [Queue boundaries](domains/queue_boundaries.rs) |
| [Peer settings](domains/peer_matrix.rs) | [480](domains/peer_matrix.axes) | Effective settings, pending overrides, tied deadlines and observer delivery | [Identities and drafts](domains/peer_boundaries.rs) |
| [Stories](domains/story_matrix.rs) | [512](domains/story_matrix.axes) | State changes, independent groups, coalesced updates and durable membership | [Story boundaries](domains/story_boundaries.rs) |
| [Ordered lists](domains/list_matrix.rs) | [540](domains/list_matrix.axes) | Promotion, replacement, eviction, payload lookup and observer snapshots | [List boundaries](domains/list_boundaries.rs) |
| [Messages](domains/message_matrix.rs) | [576](domains/message_matrix.axes) | History order, revisions, removal, restoration, tags and timestamp lookups | [Message boundaries](domains/message_boundaries.rs) |

The [behavior catalog](../resources/behaviors.csv) also covers migrations, media, caches, transactions and other areas outside these matrices. The [regressions](regressions.rs) check the [corrected Swift behaviors](../docs/regressions.md). The [coverage report](../reports/progress.md) measures execution of Swift source lines separately.

## Exercise rare paths

`./run.sh test _checks::` selects the direct probes below. Each case runs against an isolated store. The Swift adapter has test-only access to internal tables, observers and file contexts. The Rust tests assert returned state, event order and cleanup.

| Cases | Behavior checked |
| --- | --- |
| [Coding metadata](domains/single_checks.rs) | Coding path order, integer indices and typed user information |
| [Database recovery](domains/database_checks.rs) | Busy close and retry, failed rotation, source integrity and temporary file cleanup |
| [History](domains/history_checks.rs) | Missing messages without counters and short legacy tag keys |
| [Index replay](domains/index_checks.rs) | Story updates, holes, orphaned rows and timestamp collisions |
| [View lifetime](domains/view_checks.rs) | Releases, disposal, contact changes and persisted chat inclusion |
| [Media failure handling](domains/media_checks.rs) | File size limits, nonseekable files, resource removal and queued callbacks after teardown |

### Find a Swift reference case

Run `python3 -B scripts/verify_references.py --by-file` in the package root to see gaps and partial matches first. The [reference inventory](../resources/references.csv) links a specific declaration and source line to its Rust case. Replace the dot between the module and function name with `::` when copying an ID into Cargo.

### Reproduce a migration or history failure

| Filter for `./run.sh test` | What to inspect |
| --- | --- |
| [rotation_snapshots_](domains/recovery.rs) | Four source configurations. Each captures the database at ten migration phases. A new process checks the credential state before opening each copy, all 300 values, the full-text hit, final key state and export cleanup. |
| [rotation_parity_](domains/recovery.rs) | Reader and owner policy, invalid files, low disk space, injected failures and retries. File checks compare raw bytes across process boundaries. |
| [seed_](domains/index.rs) | Use `index::seed_` to check initial callback counts, what the callback sees before storage, numeric and explicit-none anchors across a new process, and live history delivery. |
| [counter_parity_](domains/counters.rs) | Counter membership during resets, edits and topic clears. The poll case updates media alone. The pending-read case checks the action after a timestamp change. |
| [anchor_parity_](domains/index.rs) | Hole intervals in main, tagged and thread histories after fills, duplicate stores and ordered batches. Each case checks the decision sequence in Swift, Lean and checked modes. |
| [read_state_eviction](domains/countaudit.rs) | A forced cache age before flushing pending state. Two ages remove the previously stored row. This records an internal failure mode for review before a rewrite. |

A rotation snapshot is a directory copy taken by a migration observer. The WAL cases copy the live database before closing its writer and require a nonempty log. The tests model interrupted stores without terminating a process mid-write.

### Swift implementation guards

The [Swift guard tests](swift_guards.rs) are separate from the portable contract. Each [coding check](../TestSupport/adapter/CodingGuards.swift) runs before opening a database. The [migration, history, SQLite, peer, chat, read-state, story and collection checks](guards) each use a fresh process with a temporary store. For invalid-input traps, the Rust parent checks abnormal termination and the exact Swift source file, line and fatal diagnostic. The [archive and vacuum guards](guards/current_bugs.rs) instead require successful termination and complete ordered replies. A timeout or unrelated crash fails the case. LLVM continuous profiling on macOS preserves counters when a guard traps. The runner accepts a profile only after the parent confirms the required outcome. These tests deliberately terminate child processes and can produce macOS crash reports.

Use `./run.sh coverage` for this diagnostic run. A replacement backend need not reproduce a Swift precondition failure. Review the pinned locations when updating Postbox.

## Review or extend a case

1. Start with one small example. Make each operation and its expected reads and events clear. The [shared comparator](conformance.rs) checks the entire ordered response and rejects missing or extra replies.
2. For a set of interactions, read the lines of the domain's `.axes` file in order. Each line names an input and its choices. The corresponding `scenario` function has a parameter for each input. Use an independent reference model to calculate the expected result.
3. [Cargo's build script](../scripts/build.rs) generates test functions under the build directory. Each function passes its input choices to the model. Add a choice only if it changes a real request. The [report checker](../scripts/report.py) rejects duplicate request sequences across the suite, ignoring case IDs.
4. Use Cargo directly for new tests before they enter the catalog. After building the probe, run `cargo test --locked --test conformance -- message_matrix::`. Review the changed steps and follow the [catalog update instructions](../README.md). Keep generated wrappers and temporary traces out of Git.
