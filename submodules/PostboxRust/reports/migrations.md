# Postbox Database Migration Compatibility Matrix (Phase 5)

Auto-verified by `scripts/verify_migrations.py` against `13` Swift upgrade files (`v12` -> `v25`) in `../Postbox/Sources/`.

## Summary

- **Schema transitions discovered:** 13 (`PostboxUpgrade_12to13.swift` through `PostboxUpgrade_24to25.swift`)
- **Current schema version (`currentUserVersion`):** `25`
- **Dedicated Phase 5 Rust conformance coverage:** 13/13 (100%)
- **Registry shape:** contiguous `12..=24` (`12..=20` `.inplace`, `21` `.standalone`, `22..=24` `.inplace`)
- **Known Swift defect contract (`18->19`):** Empty `MessageHistoryIndexTable` (t4) passes cleanly with `progress = [0.0]`; populated t4 traps at `ValueBoxKey.swift:56` due to 8-byte `currentLowerBound` OOB writes at `PostboxUpgrade_18to19.swift:107-108` (guarded by `p1histmig_upgrade_18to19`).

## Endianness & Key Encoding Rules (Critical for Rust Rewrite)

| Layer | `Int32` / `UInt32` / `Int64` | `UInt16` | Notes |
|---|---|---|---|
| `ValueBoxKey` (`setInt32`/`setUInt32`/`setInt64`) | **Big-Endian** | **Native Little-Endian** (`setUInt16` does NOT byte-swap!) | Pinning index in t9 (`0` = unpinned, `0xFFFE - idx` = pinned) is LE inside a mostly-BE binary key! |
| `WriteBuffer` / `ReadBuffer` (row values) | **Native Little-Endian** | **Native Little-Endian** | Applies to t8, t14, t19, t7, t6, and `PostboxEncoder` payloads on ARM64/x86_64. |
| SQLite `.int64` tables (t2, t3, t8, t14, t19) | Signed 64-bit `INTEGER` primary key | — | `ValueBoxKey(length: 8)` encodes the `Int64` BE when passed through `key(...)`, decoded via `getInt64(0)`. |

## 13-Upgrade Compatibility Matrix (`12->13` through `24->25`)

| Transition | Swift Source | Kind | Progress Callbacks | Dedicated Phase 5 Test | Additional Tests & Guards |
|---|---|---|---|---|---|
| `v12 -> v13` | `PostboxUpgrade_12to13.swift` | `inplace` | None (`[]`) | `p3mig_upgrade_12to13_drops_operation_logs_and_preserves_metadata_and_prefs` | `historical_upgrades_reset_operation_logs_and_wrap_notification_settings` |
| `v13 -> v14` | `PostboxUpgrade_13to14.swift` | `inplace` | None (`[]`) | `p3mig_upgrade_13to14_wraps_peer_notification_settings_with_flags_and_lengths` | `historical_upgrades_reset_operation_logs_and_wrap_notification_settings` |
| `v14 -> v15` | `PostboxUpgrade_14to15.swift` | `inplace` | None (`[]`) | `p3mig_upgrade_14to15_prepends_root_group_and_narrows_chat_list_namespace` | `historical_upgrades_assign_root_chat_group_and_create_unread_state`, `unpinned_chat_migrates_to_root_with_zero_pin_and_untouched_value` |
| `v15 -> v16` | `PostboxUpgrade_15to16.swift` | `inplace` | None (`[]`) | `p3mig_upgrade_15to16_validates_all_chat_inclusions_and_resets_unread_state` | `historical_upgrades_assign_root_chat_group_and_create_unread_state`, `populated_early_migrations_preserve_chat_indexes_and_reset_unread_counters`, guard:`migration_inclusion_15` |
| `v16 -> v17` | `PostboxUpgrade_16to17.swift` | `inplace` | None (`[]`) | `p3mig_upgrade_16to17_resets_populated_unread_state_and_preserves_siblings` | `historical_upgrades_assign_root_chat_group_and_create_unread_state`, `populated_early_migrations_preserve_chat_indexes_and_reset_unread_counters`, guard:`migration_inclusion_16` |
| `v17 -> v18` | `PostboxUpgrade_17to18.swift` | `inplace` | None (`[]`) | `p3mig_upgrade_17to18_appends_zero_flags_across_single_and_multi_namespace_read_states` | `historical_upgrades_extend_read_states_and_clear_stale_global_ids` |
| `v18 -> v19` | `PostboxUpgrade_18to19.swift` | `inplace` | `[0.0]` on empty t4 (per-row progress in populated loop unreachable due to cursor defect) | `p3mig_upgrade_18to19_clears_global_ids_emits_zero_progress_and_preserves_tables_on_empty_history` | `historical_upgrades_extend_read_states_and_clear_stale_global_ids`, guard:`p1histmig_upgrade_18to19` |
| `v19 -> v20` | `PostboxUpgrade_19to20.swift` | `inplace` | No initial `0.0`, no final `1.0`; per-row `min(1.0, Float(messageIndex)/Float(N))` starting at `messageIndex = -1` (emits negative `-1/N` on first row when `reportBase == 1`) | `p3mig_upgrade_19to20_clears_cloud_user_and_group_history_while_preserving_channels_and_secrets` | `historical_chat_resets_remove_cloud_chat_rows_and_keep_secret_chats`, `legacy_cloud_history_migrations_preserve_unaffected_records`, guard:`migration_media_19` |
| `v20 -> v21` | `PostboxUpgrade_20to21.swift` | `inplace` | Emits `0.0` at start, per-row `min(1.0, Float(messageIndex)/Float(N))` (starting `messageIndex = -1`), and `1.0` at end | `p3mig_upgrade_20to21_clears_all_cloud_including_channels_with_start_and_end_progress` | `historical_chat_resets_remove_cloud_chat_rows_and_keep_secret_chats`, `legacy_cloud_history_migrations_preserve_unaffected_records`, guard:`migration_media_20` |
| `v21 -> v22` | `PostboxUpgrade_21to22.swift` | `standalone` | None (`[]`) | `p3mig_upgrade_21to22_standalone_returns_nil_bumps_version_and_preserves_all_tables` | `historical_standalone_upgrade_preserves_stored_rows`, `opening_legacy_postbox_reports_progress_and_commits_the_schema_chain` |
| `v22 -> v23` | `PostboxUpgrade_22to23.swift` | `inplace` | Emits `0.0` at start, per-row `min(1.0, Float(messageIndex)/Float(N))` (starting `messageIndex = -1` across `count(t7) + count(t12)`), and `1.0` at end | `p3mig_upgrade_22to23_rekeys_messages_and_tags_drops_temp_tables_and_reports_progress` | `historical_upgrades_rekey_messages_and_schedule_unread_reindex` |
| `v23 -> v24` | `PostboxUpgrade_23to24.swift` | `inplace` | None (`[]`) | `p3mig_upgrade_23to24_schedules_unread_reindex_without_touching_group_sync_or_data` | `historical_upgrades_rekey_messages_and_schedule_unread_reindex` |
| `v24 -> v25` | `PostboxUpgrade_24to25.swift` | `inplace` | None (`[]`) | `p3mig_upgrade_24to25_migrates_chat_list_inclusions_groups_pins_and_archive_sync` | `historical_chat_list_index_upgrade_preserves_pins_timestamps_and_groups`, guard:`migration_inclusion_24` |

## Multi-Step Chains, Recovery, Isolation & Version-Boundary Tests

| Scenario | File | Rust Conformance Test |
|---|---|---|
| Registry bounds (11..26) | `tests/domains/phase3_migrations.rs` | `p3mig_registry_covers_exact_contiguous_12_to_24_range` |
| Step-by-step full chain 12->25 (all 13 intermediate versions) | `tests/domains/phase3_migrations.rs` | `p3mig_step_by_step_chain_12to25_verifies_every_intermediate_version_and_progress` |
| openPostbox full chain 12->25 + clean reopen | `tests/domains/phase3_migrations.rs` | `p3mig_open_postbox_full_chain_12to25_upgrades_populated_store_and_reopens_cleanly` |
| openPostbox populated chain 19->25 (rich history + rekey + tx.getMessage) | `tests/domains/phase3_migrations.rs` | `p3mig_open_postbox_populated_chain_19to25_preserves_local_and_secret_history_through_rekey` |
| openPostbox encrypted chain 21->25 (standalone + inplace) | `tests/domains/phase3_migrations.rs` | `p3mig_open_postbox_encrypted_chain_21to25_preserves_data_and_standalone_transition` |
| Interrupted uncommitted upgrade rollback & clean retry to v25 | `tests/domains/phase3_migrations.rs` | `p3mig_interrupted_uncommitted_upgrade_rolls_back_and_retries_cleanly_to_v25` |
| Busy exclusive SQLite lock blocks temporary open, owner retries cleanly | `tests/domains/phase3_migrations.rs` | `p3mig_busy_exclusive_lock_blocks_temporary_open_and_subsequent_owner_migrates_cleanly` |
| Corrupt DB preserved by non-owner, recreated cleanly to v25 by owner | `tests/domains/phase3_migrations.rs` | `p3mig_corrupt_database_survives_non_owner_open_and_recreates_clean_v25_for_owner` |
| Temporary/reader/copy mode isolation on legacy store | `tests/domains/phase3_migrations.rs` | `p3mig_temporary_reader_and_copy_modes_protect_legacy_store_until_owner_upgrades` |
| Downgrade (v26) & unsupported-old (v11) rejected safely in temporary/reader modes | `tests/domains/phase3_migrations.rs` | `p3mig_downgrade_future_and_unsupported_old_versions_rejected_by_temporary_without_drop` |
| Fresh store (nil -> v25) & already-v25 zero-progress idempotency | `tests/domains/phase3_migrations.rs` | `p3mig_fresh_store_and_already_v25_idempotency_emit_zero_upgrade_progress` |

### Owner-Mode Guard Contracts (`tests/guards/`)

| Scenario | Guard File | Guard Name | Swift Behavior |
|---|---|---|---|
| Future/downgrade owner open (v26 > 25) | `tests/guards/migration.rs` | `migration_newer` | Postbox.swift:2145 (`Version 26 is newer than supported`), drops and recreates in Release |
| Missing upgrade owner open (v11) | `tests/guards/migration.rs` | `migration_missing` | Postbox.swift:2182 (`Couldn't find any upgrade for 11`), drops and recreates in Release |
| Populated history 18->19 cursor defect | `tests/guards/phase1_hist_mig.rs` | `p1histmig_upgrade_18to19` | ValueBoxKey.swift:56 (`Assertion failed` from 8-byte `currentLowerBound` OOB write at lines 107–108) |

## Progress Callback Specification

- **Upgrades emitting NO progress:** `12->13`, `13->14`, `14->15`, `15->16`, `16->17`, `17->18`, `21->22`, `23->24`, `24->25`.
- **`18->19`:** Emits `0.0` at start (no final `1.0`).
- **`19->20`:** Emits NO initial `0.0` and NO final `1.0`; emits per-row `min(1.0, Float(messageIndex) / Float(expectedTotalCount))` when `messageIndex % max(1, expectedTotalCount / 100) == 0`, with `messageIndex` initialized to `-1` (so the first matched cloud row emits `-1.0 / expectedTotalCount` when `expectedTotalCount < 200`).
- **`20->21`:** Emits `0.0` at start, per-row `min(1.0, Float(messageIndex) / Float(expectedTotalCount))` (also starting at `messageIndex = -1`), and `1.0` at end.
- **`22->23`:** Emits `0.0` at start, per-row `min(1.0, Float(messageIndex) / Float(count(t7) + count(t12)))` (also starting at `messageIndex = -1`), and `1.0` at end.
- **Full `v12 -> v25` chain (empty history):** `[0.0, 0.0, 1.0, 0.0, 1.0]` (from `18->19`, `20->21`, `22->23`).
- **Already-v25 reopen & fresh store (`nil -> v25`):** `[]` (zero progress callbacks).

## Downgrade, Future-Version, Missing-Version & Recovery Contracts

1. **Future / Downgrade (`userVersion > 25`, e.g. `26`):**
   - `isTemporary == true` (including `reader`): returns `.error` immediately, preserving the store bytes and `userVersion` untouched.
   - Owner (`isTemporary == false`): triggers `assertionFailure("Version N is newer than supported")` in Debug (`migration_newer` guard); in Release drops the database and recreates an empty `v25` store.
2. **Unsupported Old Version (`userVersion < 12`, e.g. `11`):**
   - `isTemporary == true` (including `reader`): returns `.error` immediately without modifying the database.
   - Owner (`isTemporary == false`): triggers `assertionFailure("Couldn't find any upgrade for N")` in Debug (`migration_missing` guard); in Release drops and recreates an empty `v25` store.
3. **Fresh Store (`userVersion == nil`):**
   - `openPostbox` writes `userVersion = 25` without running any upgrade step or emitting progress.
4. **Interrupted / Crashed In-Place Upgrade:**
   - Every `.inplace` step executes inside a single SQLite transaction (`begin()` ... `commit()`). If interrupted before `commit()`, SQLite rolls back both table transformations (including temp tables t99/t100 in `22->23`) and `userVersion`, so the next owner `openPostbox` retries from the exact pre-upgrade version without data loss.
5. **Busy Exclusive Lock Contention:**
   - A temporary/reader open during an exclusive SQLite lock fails cleanly with `.error` without mutating `userVersion`; once the lock clears, owner `openPostbox` upgrades cleanly.
6. **Corrupt Database File:**
   - Non-owner (`removeDatabaseOnError: false`): returns `.error` and leaves the corrupt file bytes untouched.
   - Owner (`removeDatabaseOnError: true`): removes and recreates a clean `v25` database.
7. **Copy Isolation (`useCopy: true`):**
   - Copies the legacy database directory to `TempBox`, runs the upgrade chain only on the copy, and leaves the original store at its original pre-upgrade `userVersion` and byte layout.

## Exact Byte-Level Table Transformations

### `v12 -> v13` (`PostboxUpgrade_12to13.swift`, `inplace`)

- `removeAllFromTable(30)` (`PeerMergedOperationLogIndexTable`, `.binary`, compact=true)
- `removeAllFromTable(31)` (`PeerOperationLogTable`, `.binary`, compact=false)
- Preserves t29 (`PeerOperationLogMetadataTable`), t19, t35, and all other tables untouched.
- Metadata t0: `userVersion = 13`.

### `v13 -> v14` (`PostboxUpgrade_13to14.swift`, `inplace`)

- Scans all rows `(peerId: Int64, rawSettings: Bytes)` from t19 (`keyType: .int64`), clears t19, and re-inserts each row:
  - Old value: `<rawSettings: N bytes>`
  - New value: `[flags: Int32 LE = 0x00000001 (hasCurrent)][length: Int32 LE = N][rawSettings: N bytes]`
- Empty raw payload (`N = 0`) wraps to `01000000 00000000`.
- Metadata t0: `userVersion = 14`.

### `v14 -> v15` (`PostboxUpgrade_14to15.swift`, `inplace`)

- Scans all rows in t9 (`ChatListTable`, `.binary`, compact=true), removes old 23-byte keys, inserts 24-byte keys with verbatim values:
  - Old key (23 bytes): `[pin: UInt16 native-LE @0][timestamp: Int32 BE @2][namespace: Int32 BE @6][msgId: Int32 BE @10][peerId: Int64 BE @14][type: Int8 @22]`
  - New key (24 bytes): `[groupId: Int32 BE = 0 (root) @0][pin: UInt16 native-LE @4][timestamp: Int32 BE @6][namespace: Int8 @10][msgId: Int32 BE @11][peerId: Int64 BE @15][type: Int8 @23]`
- Note `pin` encoding: `0` = unpinned; pin index `i` = `0xFFFE - i` stored in **native little-endian** (`ValueBoxKey.setUInt16` does NOT byte-swap!).
- Metadata t0: `userVersion = 15`.

### `v15 -> v16` (`PostboxUpgrade_15to16.swift`, `inplace`)

- Scans t8 (`ChatListIndexTable`, `.int64`), parsing every row's `[flags: Int8][opt topMsgIndex: 12B LE][inclusionId: Int8][opt pin: 2B LE + hasMinTs: 1B + opt minTs: 4B LE]`.
  - Valid `inclusionId` values: `0` (notSpecified), `1` (never), `2` (ifHasMessages), `3` (ifHasMessagesOrOneOf). Any other byte triggers `assertionFailure()` (`migration_inclusion_15` guard).
- Writes t10 (`MessageHistoryMetadataTable`) key `04` = PostboxEncoder root object `ChatListTotalUnreadState(absoluteCounters: [:], filteredCounters: [:])` (`015f05c08e2bab1000000002616409000000000266640900000000`).
- Does NOT modify t8 rows and does NOT write t10 key `08`.
- Note: `parseNotificationSettings` and `getReadStateCount` in `PostboxUpgrade_15to16.swift` are dead private helpers never called.
- Metadata t0: `userVersion = 16`.

### `v16 -> v17` (`PostboxUpgrade_16to17.swift`, `inplace`)

- Structurally identical to `15->16`: validates every row in t8 (`inclusionId` in `0..=3`, unknown triggers `migration_inclusion_16` guard), overwrites t10 key `04` with empty `ChatListTotalUnreadState`, preserves all other t10 keys and t8/t14/t19 rows.
- Metadata t0: `userVersion = 17`.

### `v17 -> v18` (`PostboxUpgrade_17to18.swift`, `inplace`)

- Scans t14 (`MessageHistoryReadStateTable`, `.int64`), clears t14, writes converted rows:
  - Row header: `[count: Int32 LE]` followed by `count` namespace entries.
  - Kind `0` (id-based): `[ns: 4B][kind=0: 1B][maxIn: 4B][maxOut: 4B][maxKnown: 4B][unread: 4B]` (21B) -> appends `[flags=0: 4B LE]` (25B).
  - Kind `!= 0` (index-based): `[ns: 4B][kind: 1B][inTs: 4B][inPeer: 8B][inNs: 4B][inId: 4B][outTs: 4B][outPeer: 8B][outNs: 4B][outId: 4B][unread: 4B]` (49B) -> appends `[flags=0: 4B LE]` (53B).
- Metadata t0: `userVersion = 18`.

### `v18 -> v19` (`PostboxUpgrade_18to19.swift`, `inplace`)

- Emits `progress(0.0)` immediately, then executes `removeAllFromTable(3)` (`GlobalMessageIdsTable`, `.int64`).
- **Exact Contract Record for Swift Defect**: `PostboxUpgrade_18to19.swift:36` allocates `absoluteLowerBound = ValueBoxKey(length: 8)` and aliases `currentLowerBound = absoluteLowerBound` (line 51). If t4 (`MessageHistoryIndexTable`) contains ANY row, after processing the first peer, lines 107–108 call `currentLowerBound.setInt32(8, value: 0)` and `currentLowerBound.setInt32(12, value: 0)` past the 8-byte buffer.
  - In Debug builds: traps with `Assertion failed` at `ValueBoxKey.swift:56` (verified by `p1histmig_upgrade_18to19` guard test).
  - On empty t4: loop terminates cleanly, t3 is cleared, all other tables survive, `progress = [0.0]`, and `userVersion = 19`.
  - **Rust Rewrite Guidance**: Intended semantics for populated t4 (rebuild t3 for `peerId.namespace in {0, 1}`, message namespace `0`, entry type `(flags & 1) == 0`, key = `Int64(msgId)` BE, value = `[peerId: Int64 LE][ns=0: Int32 LE]`) must use a 16-byte or 8-byte cursor without OOB writes—and decide explicitly whether to match the historical Swift bug or safely fix cursor length.

### `v19 -> v20` (`PostboxUpgrade_19to20.swift`, `inplace`)

- Matches peers in t4 with `peerId.namespace in {0, 1}` (CloudUser, CloudGroup) and message namespace `0` (Cloud).
- Deletes matching rows from t4 (index), t7 (history, key `[peerId:8B BE][ts:4B BE][ns:4B BE][id:4B BE]`), t3 (globalId if `(flags & 1) == 0`), t12 (tags), t39 (globalTags), t52 (localTags), and decrements/deletes referenced & embedded media in t6 (`MediaTable`; unknown media entry type != 0/1 triggers `migration_media_19` guard).
- Preserves non-zero message namespaces (e.g. local ns 1) for CloudUser/CloudGroup, ALL CloudChannel (ns 2) history, and ALL SecretChat (ns 3) history.
- Removes `peerHistoryInitialized` (`[peerId:8B BE][0x01]`) from t10 for matched peers.
- Scans t9 (`ChatListTable`): deletes ALL rows with `peerId.namespace != 3` (including CloudChannel!) and their t8 entries, and deletes SecretChat holes (`type == 2`), keeping SecretChat entries (`type == 1`).
- Removes t10 key `00` (`chatListInitialized`) and sets t10 key `08` (`shouldReindexUnreadCounts`) = empty.
- Metadata t0: `userVersion = 20`.

### `v20 -> v21` (`PostboxUpgrade_20to21.swift`, `inplace`)

- Same full cleanup mechanics as `19->20`, with three exact differences:
  1. Matched peer namespaces expand to `{0, 1, 2}` (includes **CloudChannel** ns 2 cloud history, removing its t4/t7/t12/t39/t52/t6/t10-init rows while keeping non-zero namespaces like ns 1).
  2. Emits `progress(0.0)` at start and `progress(1.0)` at end.
  3. Unknown media entry type in t6 triggers `migration_media_20` guard.
- Metadata t0: `userVersion = 21`.

### `v21 -> v22` (`PostboxUpgrade_21to22.swift`, `standalone`)

- Signature: `(Queue, String, ValueBox, ValueBoxEncryptionParameters, (Float) -> Void) -> String?`.
- Unlike `.inplace` upgrades, `openPostbox` does NOT wrap `.standalone` in `begin()`/`commit()`. `postboxUpgrade_21to22` begins and commits its own transaction setting `userVersion = 22` and returns `nil`.
- All tables and rows are preserved byte-for-byte. Because it returns `nil`, `openPostbox` reuses the existing `SqliteValueBox` handle without deleting/moving `db`.
- Metadata t0: `userVersion = 22`.

### `v22 -> v23` (`PostboxUpgrade_22to23.swift`, `inplace`)

- Rekeys t7 (`MessageHistoryTable`, 20-byte keys) by copying into temp table t99, dropping t7, renaming t99 -> t7:
  - Old key: `[peerId: 8B BE @0][timestamp: 4B BE @8][namespace: 4B BE @12][id: 4B BE @16]`
  - New key: `[peerId: 8B BE @0][namespace: 4B BE @8][timestamp: 4B BE @12][id: 4B BE @16]`
- Rekeys t12 (`MessageHistoryTagsTable`, 24-byte keys) by copying into temp table t100, dropping t12, renaming t100 -> t12:
  - Old key: `[peerId: 8B BE @0][tag: 4B BE @8][timestamp: 4B BE @12][namespace: 4B BE @16][id: 4B BE @20]`
  - New key: `[peerId: 8B BE @0][tag: 4B BE @8][namespace: 4B BE @12][timestamp: 4B BE @16][id: 4B BE @20]`
- Values are copied verbatim without re-encoding.
- Metadata t0: `userVersion = 23`.

### `v23 -> v24` (`PostboxUpgrade_23to24.swift`, `inplace`)

- Writes t10 (`MessageHistoryMetadataTable`) key `08` = `""` (0-byte `MemoryBuffer`).
- Leaves all other tables (including t59 `SynchronizeGroupMessageStatsTable`) completely untouched.
- Metadata t0: `userVersion = 24`.

### `v24 -> v25` (`PostboxUpgrade_24to25.swift`, `inplace`)

- Scans t9 (`ChatListTable`) for `type == 1` rows only (ignores `type == 2` holes) to build `peerId -> groupId: Int32`.
- Scans t8 (`ChatListIndexTable`, `.int64`), copying `[flags: 1B]` and optional `[topMsgIndex: 12B LE]`:
  - `inclusionId == 0`: skipped (row left verbatim).
  - `inclusionId == 1` OR `peerId` absent from `peerIdToGroupId`: writes `[inclusionId = 0: 1B]`.
  - `inclusionId == 2` (present in t9): writes `[1: 1B][pin=0: 2B LE][hasMinTs=0: 1B][groupId: 4B LE]`.
  - `inclusionId == 3` (present in t9): writes `[1: 1B][pin: 2B LE][hasMinTs: 1B][opt minTs: 4B LE][groupId: 4B LE]`.
  - Other `inclusionId`: `assertionFailure()` (`migration_inclusion_24` guard).
- Writes t10 key `08` = `""` (`shouldReindexUnreadCounts`).
- Writes t59 (`SynchronizeGroupMessageStatsTable`) key `0000000100000000` (`groupId=1 [Archive] BE`, `namespace=0 [Cloud] BE`) = `""`.
- Metadata t0: `userVersion = 25`.
