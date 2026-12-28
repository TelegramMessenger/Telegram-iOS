# Phase 3 · Regression Decision Contract

[Regression suite](../tests/regressions.rs) · [Rewrite readiness](../reports/STATUS.md) · [Acceptance contract](acceptance.md) · [Roadmap](roadmap.md)

This document is the binding behavioral decision contract for the four known defects in the Swift reference implementation of Postbox that are isolated in [tests/regressions.rs](../tests/regressions.rs).

Every test in `tests/conformance.rs` freezes the **current Swift reference behavior** so the suite stays 100% green against the unmodified Swift baseline (`python3 -B scripts/baseline.py`). Every test in `tests/regressions.rs` asserts the **intended target behavior** for the Rust rewrite. The four tests in `tests/regressions.rs` intentionally fail against the pinned Swift baseline (`6e7316a65a86d12d545fa9186b83a8bedae25709`) and MUST pass against the Phase 8 Rust replacement.

---

The [portable observations](../tests/domains/current_bugs.rs) check the split album after reopening and the namespace comparison in both directions. The [Swift diagnostics](../tests/guards/current_bugs.rs) check the exact vacuum trap and the order-dependent archive move. The latter requires either the step-three duplicate-index trap after two valid replies or all nine correct replies, including the archive index. The intended-outcome suite remains separate.

## Summary Matrix

| # | Regression test (`tests/regressions.rs`) | Domain | Swift root cause (`../Postbox/Sources/...`) | Frozen Swift conformance test | Target Rust behavior |
|---|---|---|---|---|---|
| 1 | `album_should_rejoin_after_separator_is_deleted` | D14 (History) | `Sources/MessageHistoryTable.swift:234-237`, `1255-1290` | `tests/domains/holdback.rs::live_album_group_info_stays_split_after_separator_deletion` (`HB06`) | Deleting the separator rejoins adjacent same-`groupingKey` messages into one `MessageGroupInfo` and emits `.UpdateGroupInfos`. |
| 2 | `pinned_folder_should_survive_archive_move` | D08 (Chat list) | `Sources/ChatListViewState.swift:446-548`, `1123-1163` | `tests/domains/replaychats.rs::folder_pin_survives_exclusion_and_reinsertion` (`replay-pins`) | Moving a folder-pinned chat across groups in one transaction never duplicates or drops its `.peers(asPinned: true)` row regardless of group iteration order. |
| 3 | `vacuum_should_succeed_after_size_query` | D02 (ValueBox) | `Sources/SqliteValueBox.swift:1819-1843`, `2665-2670` | `tests/domains/queries.rs::value_box_database_size_tracks_growth_and_vacuum` (`D02-query-size`), `tests/domains/maintenance.rs::clear_release_and_vacuum_keep_committed_rows` | `getDatabaseSize()` resets its `PRAGMA page_count` statement before returning so a subsequent `vacuum()` on the same connection succeeds without error. |
| 4 | `unequal_namespaces_must_not_each_precede_the_other` | D06 (Tags) | `Sources/InvalidatedMessageHistoryTagsSummaryTable.swift:17-24` (line `23`) | `tests/domains/taggaps.rs::invalidated_tag_keys_distinguish_custom_tags_and_thread_versions` (`TG05`) | `InvalidatedMessageHistoryTagsSummaryKey.<` implements a strict weak order (`lhs.namespace < rhs.namespace`), never returning `true` in both directions. |

---

## REG-01 · `album_should_rejoin_after_separator_is_deleted`

### 1. Exact Swift Root Cause
- **Files & lines:**
  - `../Postbox/Sources/MessageHistoryTable.swift:233-237` (`processIndexOperationsCommitAccumulatedRemoveIndices`)
  - `../Postbox/Sources/MessageHistoryTable.swift:1255-1271` (`updateSameGroupInfosInNamespace`)
  - `../Postbox/Sources/MessageHistoryTable.swift:1274-1290` (`maybeSeparateGroupsInNamespace` and `maybeCombineGroupsInNamespace`)
- **Mechanism:**
  1. Inserting messages `1` and `3` with `groupingKey: 77` assigns both the same `MessageGroupInfo` (`g1`).
  2. Inserting non-grouped separator message `2` between them triggers `maybeSeparateGroupsInNamespace(at: index2)` (lines 1274–1279), which scans upward from `index2` and rewrites message `3` to a newly generated `MessageGroupInfo` (`g2 != g1`).
  3. Deleting message `2` triggers `processIndexOperationsCommitAccumulatedRemoveIndices`, which calls `maybeCombineGroupsInNamespace(at: bucket[0], updatedGroupInfos: &updatedGroupInfos)` at line 234.
  4. `maybeCombineGroupsInNamespace` (lines 1281–1290) reads `lower` (message `1`, `groupInfo = g1`) and `upper` (message `3`, `groupInfo = g2`), verifies `lower.groupingKey == upper.groupingKey` and `lower.groupInfo != upper.groupInfo`, and calls:
     ```swift
     self.updateSameGroupInfosInNamespace(lowerBound: index, from: groupInfo, to: upperGroupInfo, updatedGroupInfos: &updatedGroupInfos)
     ```
     (line 1287), where `groupInfo` is `lower.groupInfo` (`g1`) and `upperGroupInfo` is `upper.groupInfo` (`g2`).
  5. However, `updateSameGroupInfosInNamespace` (lines 1255–1271) performs an **upward** `valueBox.range` starting at `lowerBound: index` (`start: self.key(index), end: self.upperBound(...)`). The very first entry it reads is `upper` (message `3`), whose `groupInfo` is `g2 != g1`. The check `entry.message.groupInfo == previousInfo` (line 1263) immediately fails and breaks on the first iteration.
  6. Consequently, `updatedGroupInfos` is always empty, lines 236–237 (`if !updatedGroupInfos.isEmpty { outputOperations.append(.UpdateGroupInfos(updatedGroupInfos)) }`) are dead code (recorded in [resources/skips.tsv](../resources/skips.tsv)), message `1` and message `3` keep distinct `groupInfo` values in storage, and live views receive no `.UpdateGroupInfos` operation. Meanwhile `getMessageGroup(_:)` (`MessageHistoryTable.swift:1118`) scans by `groupingKey` adjacency and reports `[1, 3]`, exposing a direct inconsistency between point lookup and history views.

### 2. Current Swift Behavior Frozen by Conformance Tests
- **Frozen test:** `tests/domains/holdback.rs::live_album_group_info_stays_split_after_separator_deletion` (case `HB06`, op `["holdback", "groups", {"at": 2}, [[["put",[1,3],{"group":77}]], [["put",[2],{}]], [["delete",[2]]]]]`).
- **Observed frozen reads:**
  - After inserting `[1, 3]` with `group: 77`: `[[1, [1, 3]], [3, [1, 3]]]`
  - After inserting separator `[2]`: `[[1, [1]], [2, []], [3, [3]]]`
  - After deleting `[2]`: `[[1, [1]], [3, [3]]]` (group infos remain permanently split in both live and reopened history views).

### 3. Target Rust Rewrite Behavior Enforced by `tests/regressions.rs`
- **Regression test:** `tests/regressions.rs::album_should_rejoin_after_separator_is_deleted` (case `HB06`).
- **Required behavior:**
  - When a removed contiguous interval leaves two adjacent messages in the same `(peerId, namespace)` with equal non-nil `groupingKey` and unequal `groupInfo`, the store MUST rewrite one side (either all contiguous `upper` entries from `upper.groupInfo` to `lower.groupInfo`, or all contiguous `lower` entries downward from `lower.groupInfo` to `upper.groupInfo`) so both sides share a single `MessageGroupInfo` in persistent storage AND emit `.UpdateGroupInfos` for every rewritten message ID.
  - Expected reads:
    - Step 1 (`Initial`): `[[1, [1, 3]], [3, [1, 3]]]`
    - Step 2 (`Generic`): `[[1, [1]], [2, []], [3, [3]]]`
    - Step 3 (`Generic`): `[[1, [1, 3]], [3, [1, 3]]]`
  - Both live `MessageHistoryView` updates and freshly opened views (including after database reopen) MUST agree with `getMessageGroup(_:)`.

### 4. Phase 8 Acceptance Criteria
- `cargo test --locked --test regressions album_should_rejoin_after_separator_is_deleted` passes against the Rust replacement.
- After deleting a separator between two halves of an album (including multi-message halves of size >= 2 on both sides and across reopen), all contiguous messages with matching `groupingKey` share one `MessageGroupInfo` and `getMessageGroup` matches `MessageHistoryView` entries.
- When switching the conformance suite to the Rust replacement (`POSTBOX_BACKEND=candidate`), `HB06` in `tests/domains/holdback.rs` is updated from the Swift-bug expectation to the rejoined expectation; until then, `HB06` remains frozen for Swift reference parity.

---

## REG-02 · `pinned_folder_should_survive_archive_move`

### 1. Exact Swift Root Cause
- **Files & lines:**
  - `../Postbox/Sources/ChatListViewState.swift:446-548` (`ChatListViewSpaceState.replay`)
    - Line `446`: `for (groupId, operations) in transaction.chatListOperations` (unordered `Dictionary<PeerGroupId, [ChatListOperation]>` traversal)
    - Lines `496-510`: `.InsertEntry` handling in `.peers(peerIds, asPinned:)` space
    - Lines `536-548`: `.RemoveEntry` handling in `.peers(peerIds, asPinned:)` space
  - `../Postbox/Sources/ChatListViewState.swift:1123-1163` (`ChatListViewSpaceState.add(entry:)`)
    - Line `1130` (`lowerOrAtAnchor`) and line `1148` (`higherThanAnchor`): `assertionFailure("Inserting an existing index is not allowed")`
- **Mechanism:**
  1. A folder chat list view with pinned peers `[11, 12]` maintains a `.peers([11, 12], asPinned: true)` space that spans ALL peer groups (`.root` and `.group(1)` / archive).
  2. Within `.peers([11, 12], asPinned: true)`, peer `12`'s entry index is mapped solely by its folder pin position and top `messageIndex`:
     `updatedIndex = ChatListIndex(pinningIndex: UInt16(peerIndex), messageIndex: index.messageIndex)` (lines 500 and 541), discarding `groupId` and the chat's native group `pinningIndex`.
  3. Moving peer `12` from `.root` (group `0`) to archive (group `1`) in a single transaction records two entries in `transaction.chatListOperations`:
     - `chatListOperations[group 0]` contains `.RemoveEntry([oldIndex12])`
     - `chatListOperations[group 1]` contains `.InsertEntry(newIndex12, msgIndex12)`
     where `oldIndex12.messageIndex == newIndex12.messageIndex`, so both map to the **exact same `updatedIndex`**.
  4. Because `transaction.chatListOperations` is a Swift `Dictionary`, `for (groupId, operations) in transaction.chatListOperations` at line 446 visits `group 0` and `group 1` in hash-randomized order per process:
     - If `group 0` runs first: `.RemoveEntry` removes `updatedIndex`, then `group 1`'s `.InsertEntry` re-adds `updatedIndex` cleanly.
     - If `group 1` runs first (~50% of runs; observed in 7 of 12 runs in [reports/STATUS.md](../reports/STATUS.md)): `.InsertEntry` calls `add(entry:)` while `updatedIndex` is still present in `orderedEntries`, hitting `assertionFailure("Inserting an existing index is not allowed")` at line 1130 in Debug builds. In Release builds (where `assertionFailure` does not trap), `add(entry:)` overwrites the slot and then `group 0`'s `.RemoveEntry` immediately deletes that same slot, dropping the pinned chat from the folder view.

### 2. Current Swift Behavior Frozen by Conformance Tests
- **Frozen test:** `tests/domains/replaychats.rs::folder_pin_survives_exclusion_and_reinsertion` (case `replay-pins`).
- **Observed frozen behavior:** To keep conformance deterministic against Swift, `replay-pins` omits `["include", 12, 1, null]` in step 3 and tests only message updates, exclusion, and re-inclusion of pinned peer `11` within group `0`. The archive move of folder-pinned peer `12` cannot pass reliably on Swift because Swift crashes with `SIGILL`/`SIGTRAP` at `ChatListViewState.swift:1130` whenever `group 1` hashes ahead of `group 0`.

### 3. Target Rust Rewrite Behavior Enforced by `tests/regressions.rs`
- **Regression test:** `tests/regressions.rs::pinned_folder_should_survive_archive_move` (case `replay-pins`, executed 12 consecutive times in fresh processes).
- **Required behavior:**
  - Replay in `ChatListViewSpaceState` MUST be deterministic and order-independent across groups. Specifically, for a `.peers` space (and generally across multi-group moves in a single transaction), all removals across all groups MUST be applied before insertions (or operations must be applied in canonical `(phase: remove-before-insert, groupId)` order / net-delta semantics per peer), so a same-transaction cross-group move never collides on an existing `updatedIndex` and never deletes a newly inserted entry.
  - Across all 12 iterations:
    - Initial watch: `[[[12, 1, 1], [11, 0, 1]]]`
    - After message `2` on peer `11` AND moving peer `12` to group `1` (`archive`): `[[[12, 1, 1], [11, 0, 2]]]`
    - After excluding peer `11`: `[[[12, 1, 1]]]`
    - After re-including peer `11` in group `0` and adding message `2` on peer `12`: `[[[12, 1, 2], [11, 0, 2]]]`

### 4. Phase 8 Acceptance Criteria
- `cargo test --locked --test regressions pinned_folder_should_survive_archive_move` passes 100% of runs (12/12 in the regression test and 100/100 under randomized hash seeds / stress reruns) with zero panics, zero duplicate entries, and zero dropped folder-pinned chats.
- Both `.peers(asPinned: true)` and `.peers(asPinned: false)` spaces handle cross-group moves in the same transaction deterministically regardless of map iteration order (Rust implementation should use `BTreeMap` or explicit remove-then-insert phase separation).

---

## REG-03 · `vacuum_should_succeed_after_size_query`

### 1. Exact Swift Root Cause
- **Files & lines:**
  - `../Postbox/Sources/SqliteValueBox.swift:1819-1843` (`SqliteValueBox.getDatabaseSize()`)
  - `../Postbox/Sources/SqliteValueBox.swift:2665-2670` (`SqliteValueBox.vacuum()`, trapping at line `2667`)
- **Mechanism:**
  1. `getDatabaseSize()` caches a prepared `PRAGMA page_count` statement in `self.preparedPageCountStatement` (lines 1827–1834).
  2. It calls `preparedStatement.reset()` (line 1836), calls `preparedStatement.step(...)` **once** (line 1838, which returns `SQLITE_ROW`), reads `preparedStatement.int64At(0)` (line 1839), and immediately returns `Int(value) * pageSize` (line 1841) **without** calling `preparedStatement.reset()` or stepping to `SQLITE_DONE`.
  3. Because the cached `PRAGMA page_count` statement remains in an active, unreset `SQLITE_ROW` state, SQLite considers a SQL statement still in progress on the connection.
  4. When `vacuum()` is subsequently called on the same `SqliteValueBox` instance (`SqliteValueBox.swift:2665-2670`), `self.database.execute("VACUUM")` (line 2666) fails with `SQLITE_LOCKED` (`"cannot VACUUM - SQL statements in progress"`), returning `false` and triggering `precondition(resultCode)` at line 2667 (`SIGILL`/`SIGTRAP`).

### 2. Current Swift Behavior Frozen by Conformance Tests
- **Frozen tests:**
  - `tests/domains/queries.rs::value_box_database_size_tracks_growth_and_vacuum` (case `D02-query-size`): separates `size` and `vacuum` across two distinct `query_step` calls, each opening a fresh `SqliteValueBox` handle (`TestSupport/adapter/Queries.swift`), so `preparedPageCountStatement` is never active when `vacuum()` runs.
  - `tests/domains/maintenance.rs::clear_release_and_vacuum_keep_committed_rows`: calls `vacuum()` without having called `getDatabaseSize()` on that handle.
- **Observed Swift defect:** Running `["queries", "source", ["size"], ["vacuum"]]` on a single `SqliteValueBox` handle aborts the Swift probe at `SqliteValueBox.swift:2667`.

### 3. Target Rust Rewrite Behavior Enforced by `tests/regressions.rs`
- **Regression test:** `tests/regressions.rs::vacuum_should_succeed_after_size_query` (case `vacuum-after-size`, op `["queries", "source", ["size"], ["vacuum"]]`).
- **Required behavior:**
  - `getDatabaseSize()` MUST reset/finalize its `PRAGMA page_count` statement before returning (leaving zero active statements or open read transactions on the SQLite handle).
  - Calling `vacuum()` immediately after `getDatabaseSize()` on the **same** `ValueBox` handle MUST succeed, checkpoint the WAL (`PRAGMA wal_checkpoint(TRUNCATE)`), preserve all committed rows, and return a positive byte count for the preceding `size` read (`reads[0].len() == 1 && reads[0][0] > 0`).

### 4. Phase 8 Acceptance Criteria
- `cargo test --locked --test regressions vacuum_should_succeed_after_size_query` passes against the Rust replacement.
- Every cached prepared statement in the Rust `ValueBox` implementation MUST be reset on all exit paths (including early returns and single-row PRAGMA/scalar queries) before returning control to callers, verified by executing `size → vacuum → size` and `get/range/count/exists/read → vacuum` on the same live handle without reopening.

---

## REG-04 · `unequal_namespaces_must_not_each_precede_the_other`

### 1. Exact Swift Root Cause
- **File & line:**
  - `../Postbox/Sources/InvalidatedMessageHistoryTagsSummaryTable.swift:17-48` (`InvalidatedMessageHistoryTagsSummaryKey.<`), specifically **line `23`**:
    ```swift
    if lhs.namespace != rhs.namespace {
        return lhs.namespace != rhs.namespace
    }
    ```
- **Mechanism:**
  - Line 23 is a copy-paste typo: it returns `lhs.namespace != rhs.namespace` (which is identically `true` inside the `if lhs.namespace != rhs.namespace` guard) instead of `lhs.namespace < rhs.namespace`.
  - For any two keys `a` and `b` with `a.peerId == b.peerId` and `a.namespace != b.namespace`, BOTH `a < b` and `b < a` return `true`.
  - This violates Swift `Comparable` / strict weak ordering axioms (asymmetry: `a < b ⇒ !(b < a)`), causing undefined behavior in sorting algorithms, `BTreeMap`/binary search, and deduplication whenever keys from different namespaces share a `peerId`.

### 2. Current Swift Behavior Frozen by Conformance Tests
- **Frozen test:** `tests/domains/taggaps.rs::invalidated_tag_keys_distinguish_custom_tags_and_thread_versions` (case `TG05`, op `["compare-invalidations", [17, 0, null, 2, null], [17, 1, null, 2, null]]`).
- **Observed frozen read:** `[true, true]` (both `root < namespace1` and `namespace1 < root` evaluate to `true`).

### 3. Target Rust Rewrite Behavior Enforced by `tests/regressions.rs`
- **Regression test:** `tests/regressions.rs::unequal_namespaces_must_not_each_precede_the_other` (case `namespace-order`).
- **Required behavior:**
  - `InvalidatedMessageHistoryTagsSummaryKey` ordering MUST compare `namespace` with `<` (`lhs.namespace < rhs.namespace`), forming a total strict weak order over `(peerId, namespace, tagMask.rawValue, threadId (Some < None), customTag (Some < None))`.
  - For `[17, 0, null, 2, null]` vs `[17, 1, null, 2, null]`, `forward` (`ns 0 < ns 1`) MUST be `true` and `reverse` (`ns 1 < ns 0`) MUST be `false` (`forward != reverse`).

### 4. Phase 8 Acceptance Criteria
- `cargo test --locked --test regressions unequal_namespaces_must_not_each_precede_the_other` passes against the Rust replacement.
- Rust's `Ord` / `PartialOrd` implementation for `InvalidatedMessageHistoryTagsSummaryKey` satisfies irreflexivity, asymmetry, transitivity, and consistency with `Eq` across all 5 fields (`peer_id`, `namespace`, `tag_mask`, `thread_id`, `custom_tag`), preserving the exact `Some < None` ordering for `thread_id` and `custom_tag` established in `TG05`.
- When switching the conformance suite to the Rust replacement (`POSTBOX_BACKEND=candidate`), the `[true, true]` comparison expectation in `tests/domains/taggaps.rs` (`TG05`) is updated to `[true, false]`.

---

## Phase 8 Transition Policy (Swift Parity vs. Rust Cutover)

1. **While validating against Swift (`POSTBOX_BACKEND=swift`):**
   - `tests/conformance.rs` MUST remain 100% green against the unchanged Swift reference (`scripts/baseline.py` verified).
   - `tests/regressions.rs` is run via `./run.sh regressions` and all 4 tests are expected to fail against Swift.
2. **While validating dual-backend (`POSTBOX_BACKEND=both`):**
   - Only the two explicit Swift-bug divergence assertions (`HB06` step 3 in `tests/domains/holdback.rs` and `TG05` `compare-invalidations` in `tests/domains/taggaps.rs`) may differ between Swift and the Rust candidate, and ONLY in the exact direction specified above.
3. **At Phase 8 cutover (`POSTBOX_BACKEND=candidate`):**
   - All 4 tests in `tests/regressions.rs` MUST pass (including 12/12 iterations of `pinned_folder_should_survive_archive_move`).
   - Zero other conformance tests in `tests/conformance.rs` may diverge.
