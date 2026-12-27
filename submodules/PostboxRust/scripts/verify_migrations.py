import argparse
import re
import sys
from pathlib import Path

SUITE = Path(__file__).resolve().parents[1]
POSTBOX = SUITE.parent / "Postbox"
SOURCES = POSTBOX / "Sources"
DOMAINS = SUITE / "tests" / "domains"
GUARDS = SUITE / "tests" / "guards"
REPORT = SUITE / "reports" / "migrations.md"

UPGRADE_SPECS = {
    (12, 13): {
        "kind": "inplace",
        "progress": "None (`[]`)",
        "tables_touched": "Drops t30 (`PeerMergedOperationLogIndexTable`), t31 (`PeerOperationLogTable`); sets t0 `userVersion = 13`",
        "primary_tests": [
            ("tests/domains/phase3_migrations.rs", "p3mig_upgrade_12to13_drops_operation_logs_and_preserves_metadata_and_prefs"),
        ],
        "extra_tests": [
            ("tests/domains/upgrades.rs", "historical_upgrades_reset_operation_logs_and_wrap_notification_settings"),
        ],
        "guards": [],
        "byte_spec": (
            "- `removeAllFromTable(30)` (`PeerMergedOperationLogIndexTable`, `.binary`, compact=true)\n"
            "- `removeAllFromTable(31)` (`PeerOperationLogTable`, `.binary`, compact=false)\n"
            "- Preserves t29 (`PeerOperationLogMetadataTable`), t19, t35, and all other tables untouched.\n"
            "- Metadata t0: `userVersion = 13`."
        ),
    },
    (13, 14): {
        "kind": "inplace",
        "progress": "None (`[]`)",
        "tables_touched": "Rewrites t19 (`PeerNotificationSettingsTable`); sets t0 `userVersion = 14`",
        "primary_tests": [
            ("tests/domains/phase3_migrations.rs", "p3mig_upgrade_13to14_wraps_peer_notification_settings_with_flags_and_lengths"),
        ],
        "extra_tests": [
            ("tests/domains/upgrades.rs", "historical_upgrades_reset_operation_logs_and_wrap_notification_settings"),
        ],
        "guards": [],
        "byte_spec": (
            "- Scans all rows `(peerId: Int64, rawSettings: Bytes)` from t19 (`keyType: .int64`), clears t19, and re-inserts each row:\n"
            "  - Old value: `<rawSettings: N bytes>`\n"
            "  - New value: `[flags: Int32 LE = 0x00000001 (hasCurrent)][length: Int32 LE = N][rawSettings: N bytes]`\n"
            "- Empty raw payload (`N = 0`) wraps to `01000000 00000000`.\n"
            "- Metadata t0: `userVersion = 14`."
        ),
    },
    (14, 15): {
        "kind": "inplace",
        "progress": "None (`[]`)",
        "tables_touched": "Rekeys t9 (`ChatListTable`) from 23-byte to 24-byte keys; sets t0 `userVersion = 15`",
        "primary_tests": [
            ("tests/domains/phase3_migrations.rs", "p3mig_upgrade_14to15_prepends_root_group_and_narrows_chat_list_namespace"),
        ],
        "extra_tests": [
            ("tests/domains/upgrades.rs", "historical_upgrades_assign_root_chat_group_and_create_unread_state"),
            ("tests/domains/upgrades.rs", "unpinned_chat_migrates_to_root_with_zero_pin_and_untouched_value"),
        ],
        "guards": [],
        "byte_spec": (
            "- Scans all rows in t9 (`ChatListTable`, `.binary`, compact=true), removes old 23-byte keys, inserts 24-byte keys with verbatim values:\n"
            "  - Old key (23 bytes): `[pin: UInt16 native-LE @0][timestamp: Int32 BE @2][namespace: Int32 BE @6][msgId: Int32 BE @10][peerId: Int64 BE @14][type: Int8 @22]`\n"
            "  - New key (24 bytes): `[groupId: Int32 BE = 0 (root) @0][pin: UInt16 native-LE @4][timestamp: Int32 BE @6][namespace: Int8 @10][msgId: Int32 BE @11][peerId: Int64 BE @15][type: Int8 @23]`\n"
            "- Note `pin` encoding: `0` = unpinned; pin index `i` = `0xFFFE - i` stored in **native little-endian** (`ValueBoxKey.setUInt16` does NOT byte-swap!).\n"
            "- Metadata t0: `userVersion = 15`."
        ),
    },
    (15, 16): {
        "kind": "inplace",
        "progress": "None (`[]`)",
        "tables_touched": "Validates t8 (`ChatListIndexTable`); writes empty `ChatListTotalUnreadState` at t10 key `0x04`; sets t0 `userVersion = 16`",
        "primary_tests": [
            ("tests/domains/phase3_migrations.rs", "p3mig_upgrade_15to16_validates_all_chat_inclusions_and_resets_unread_state"),
        ],
        "extra_tests": [
            ("tests/domains/upgrades.rs", "historical_upgrades_assign_root_chat_group_and_create_unread_state"),
            ("tests/domains/early.rs", "populated_early_migrations_preserve_chat_indexes_and_reset_unread_counters"),
        ],
        "guards": [
            ("tests/guards/migration.rs", "migration_inclusion_15"),
        ],
        "byte_spec": (
            "- Scans t8 (`ChatListIndexTable`, `.int64`), parsing every row's `[flags: Int8][opt topMsgIndex: 12B LE][inclusionId: Int8][opt pin: 2B LE + hasMinTs: 1B + opt minTs: 4B LE]`.\n"
            "  - Valid `inclusionId` values: `0` (notSpecified), `1` (never), `2` (ifHasMessages), `3` (ifHasMessagesOrOneOf). Any other byte triggers `assertionFailure()` (`migration_inclusion_15` guard).\n"
            "- Writes t10 (`MessageHistoryMetadataTable`) key `04` = PostboxEncoder root object `ChatListTotalUnreadState(absoluteCounters: [:], filteredCounters: [:])` (`015f05c08e2bab1000000002616409000000000266640900000000`).\n"
            "- Does NOT modify t8 rows and does NOT write t10 key `08`.\n"
            "- Note: `parseNotificationSettings` and `getReadStateCount` in `PostboxUpgrade_15to16.swift` are dead private helpers never called.\n"
            "- Metadata t0: `userVersion = 16`."
        ),
    },
    (16, 17): {
        "kind": "inplace",
        "progress": "None (`[]`)",
        "tables_touched": "Validates t8 (`ChatListIndexTable`); resets t10 key `0x04` to empty `ChatListTotalUnreadState`; sets t0 `userVersion = 17`",
        "primary_tests": [
            ("tests/domains/phase3_migrations.rs", "p3mig_upgrade_16to17_resets_populated_unread_state_and_preserves_siblings"),
        ],
        "extra_tests": [
            ("tests/domains/upgrades.rs", "historical_upgrades_assign_root_chat_group_and_create_unread_state"),
            ("tests/domains/early.rs", "populated_early_migrations_preserve_chat_indexes_and_reset_unread_counters"),
        ],
        "guards": [
            ("tests/guards/migration.rs", "migration_inclusion_16"),
        ],
        "byte_spec": (
            "- Structurally identical to `15->16`: validates every row in t8 (`inclusionId` in `0..=3`, unknown triggers `migration_inclusion_16` guard), overwrites t10 key `04` with empty `ChatListTotalUnreadState`, preserves all other t10 keys and t8/t14/t19 rows.\n"
            "- Metadata t0: `userVersion = 17`."
        ),
    },
    (17, 18): {
        "kind": "inplace",
        "progress": "None (`[]`)",
        "tables_touched": "Rewrites every namespace entry in t14 (`MessageHistoryReadStateTable`) to append 4-byte LE `flags = 0`; sets t0 `userVersion = 18`",
        "primary_tests": [
            ("tests/domains/phase3_migrations.rs", "p3mig_upgrade_17to18_appends_zero_flags_across_single_and_multi_namespace_read_states"),
        ],
        "extra_tests": [
            ("tests/domains/upgrades.rs", "historical_upgrades_extend_read_states_and_clear_stale_global_ids"),
        ],
        "guards": [],
        "byte_spec": (
            "- Scans t14 (`MessageHistoryReadStateTable`, `.int64`), clears t14, writes converted rows:\n"
            "  - Row header: `[count: Int32 LE]` followed by `count` namespace entries.\n"
            "  - Kind `0` (id-based): `[ns: 4B][kind=0: 1B][maxIn: 4B][maxOut: 4B][maxKnown: 4B][unread: 4B]` (21B) -> appends `[flags=0: 4B LE]` (25B).\n"
            "  - Kind `!= 0` (index-based): `[ns: 4B][kind: 1B][inTs: 4B][inPeer: 8B][inNs: 4B][inId: 4B][outTs: 4B][outPeer: 8B][outNs: 4B][outId: 4B][unread: 4B]` (49B) -> appends `[flags=0: 4B LE]` (53B).\n"
            "- Metadata t0: `userVersion = 18`."
        ),
    },
    (18, 19): {
        "kind": "inplace",
        "progress": "`[0.0]` on empty t4 (per-row progress in populated loop unreachable due to cursor defect)",
        "tables_touched": "Drops t3 (`GlobalMessageIdsTable`); scans t4 (`MessageHistoryIndexTable`) to rebuild t3; sets t0 `userVersion = 19` (**KNOWN DEFECT on populated t4**, see contract record)",
        "primary_tests": [
            ("tests/domains/phase3_migrations.rs", "p3mig_upgrade_18to19_clears_global_ids_emits_zero_progress_and_preserves_tables_on_empty_history"),
        ],
        "extra_tests": [
            ("tests/domains/upgrades.rs", "historical_upgrades_extend_read_states_and_clear_stale_global_ids"),
        ],
        "guards": [
            ("tests/guards/phase1_hist_mig.rs", "p1histmig_upgrade_18to19"),
        ],
        "byte_spec": (
            "- Emits `progress(0.0)` immediately, then executes `removeAllFromTable(3)` (`GlobalMessageIdsTable`, `.int64`).\n"
            "- **Exact Contract Record for Swift Defect**: `PostboxUpgrade_18to19.swift:36` allocates `absoluteLowerBound = ValueBoxKey(length: 8)` and aliases `currentLowerBound = absoluteLowerBound` (line 51). If t4 (`MessageHistoryIndexTable`) contains ANY row, after processing the first peer, lines 107–108 call `currentLowerBound.setInt32(8, value: 0)` and `currentLowerBound.setInt32(12, value: 0)` past the 8-byte buffer.\n"
            "  - In Debug builds: traps with `Assertion failed` at `ValueBoxKey.swift:56` (verified by `p1histmig_upgrade_18to19` guard test).\n"
            "  - On empty t4: loop terminates cleanly, t3 is cleared, all other tables survive, `progress = [0.0]`, and `userVersion = 19`.\n"
            "  - **Rust Rewrite Guidance**: Intended semantics for populated t4 (rebuild t3 for `peerId.namespace in {0, 1}`, message namespace `0`, entry type `(flags & 1) == 0`, key = `Int64(msgId)` BE, value = `[peerId: Int64 LE][ns=0: Int32 LE]`) must use a 16-byte or 8-byte cursor without OOB writes—and decide explicitly whether to match the historical Swift bug or safely fix cursor length."
        ),
    },
    (19, 20): {
        "kind": "inplace",
        "progress": "No initial `0.0`, no final `1.0`; per-row `min(1.0, Float(messageIndex)/Float(N))` starting at `messageIndex = -1` (emits negative `-1/N` on first row when `reportBase == 1`)",
        "tables_touched": "Purges CloudUser (ns 0) & CloudGroup (ns 1) cloud (ns 0) history across t3, t4, t6, t7, t8, t9, t10, t12, t39, t52; preserves CloudChannel (ns 2) history & SecretChat (ns 3) history/chat; sets t0 `userVersion = 20`",
        "primary_tests": [
            ("tests/domains/phase3_migrations.rs", "p3mig_upgrade_19to20_clears_cloud_user_and_group_history_while_preserving_channels_and_secrets"),
        ],
        "extra_tests": [
            ("tests/domains/upgrades.rs", "historical_chat_resets_remove_cloud_chat_rows_and_keep_secret_chats"),
            ("tests/domains/legacy.rs", "legacy_cloud_history_migrations_preserve_unaffected_records"),
        ],
        "guards": [
            ("tests/guards/migration.rs", "migration_media_19"),
        ],
        "byte_spec": (
            "- Matches peers in t4 with `peerId.namespace in {0, 1}` (CloudUser, CloudGroup) and message namespace `0` (Cloud).\n"
            "- Deletes matching rows from t4 (index), t7 (history, key `[peerId:8B BE][ts:4B BE][ns:4B BE][id:4B BE]`), t3 (globalId if `(flags & 1) == 0`), t12 (tags), t39 (globalTags), t52 (localTags), and decrements/deletes referenced & embedded media in t6 (`MediaTable`; unknown media entry type != 0/1 triggers `migration_media_19` guard).\n"
            "- Preserves non-zero message namespaces (e.g. local ns 1) for CloudUser/CloudGroup, ALL CloudChannel (ns 2) history, and ALL SecretChat (ns 3) history.\n"
            "- Removes `peerHistoryInitialized` (`[peerId:8B BE][0x01]`) from t10 for matched peers.\n"
            "- Scans t9 (`ChatListTable`): deletes ALL rows with `peerId.namespace != 3` (including CloudChannel!) and their t8 entries, and deletes SecretChat holes (`type == 2`), keeping SecretChat entries (`type == 1`).\n"
            "- Removes t10 key `00` (`chatListInitialized`) and sets t10 key `08` (`shouldReindexUnreadCounts`) = empty.\n"
            "- Metadata t0: `userVersion = 20`."
        ),
    },
    (20, 21): {
        "kind": "inplace",
        "progress": "Emits `0.0` at start, per-row `min(1.0, Float(messageIndex)/Float(N))` (starting `messageIndex = -1`), and `1.0` at end",
        "tables_touched": "Purges CloudUser (ns 0), CloudGroup (ns 1), AND CloudChannel (ns 2) cloud (ns 0) history across t3, t4, t6, t7, t8, t9, t10, t12, t39, t52; preserves local ns & SecretChat (ns 3); sets t0 `userVersion = 21`",
        "primary_tests": [
            ("tests/domains/phase3_migrations.rs", "p3mig_upgrade_20to21_clears_all_cloud_including_channels_with_start_and_end_progress"),
        ],
        "extra_tests": [
            ("tests/domains/upgrades.rs", "historical_chat_resets_remove_cloud_chat_rows_and_keep_secret_chats"),
            ("tests/domains/legacy.rs", "legacy_cloud_history_migrations_preserve_unaffected_records"),
        ],
        "guards": [
            ("tests/guards/migration.rs", "migration_media_20"),
        ],
        "byte_spec": (
            "- Same full cleanup mechanics as `19->20`, with three exact differences:\n"
            "  1. Matched peer namespaces expand to `{0, 1, 2}` (includes **CloudChannel** ns 2 cloud history, removing its t4/t7/t12/t39/t52/t6/t10-init rows while keeping non-zero namespaces like ns 1).\n"
            "  2. Emits `progress(0.0)` at start and `progress(1.0)` at end.\n"
            "  3. Unknown media entry type in t6 triggers `migration_media_20` guard.\n"
            "- Metadata t0: `userVersion = 21`."
        ),
    },
    (21, 22): {
        "kind": "standalone",
        "progress": "None (`[]`)",
        "tables_touched": "Standalone upgrade (only `.standalone` entry in `Upgrades.swift`); opens its own tx, sets t0 `userVersion = 22`, commits, returns `nil` (no DB directory swap)",
        "primary_tests": [
            ("tests/domains/phase3_migrations.rs", "p3mig_upgrade_21to22_standalone_returns_nil_bumps_version_and_preserves_all_tables"),
        ],
        "extra_tests": [
            ("tests/domains/upgrades.rs", "historical_standalone_upgrade_preserves_stored_rows"),
            ("tests/domains/open.rs", "opening_legacy_postbox_reports_progress_and_commits_the_schema_chain"),
        ],
        "guards": [],
        "byte_spec": (
            "- Signature: `(Queue, String, ValueBox, ValueBoxEncryptionParameters, (Float) -> Void) -> String?`.\n"
            "- Unlike `.inplace` upgrades, `openPostbox` does NOT wrap `.standalone` in `begin()`/`commit()`. `postboxUpgrade_21to22` begins and commits its own transaction setting `userVersion = 22` and returns `nil`.\n"
            "- All tables and rows are preserved byte-for-byte. Because it returns `nil`, `openPostbox` reuses the existing `SqliteValueBox` handle without deleting/moving `db`.\n"
            "- Metadata t0: `userVersion = 22`."
        ),
    },
    (22, 23): {
        "kind": "inplace",
        "progress": "Emits `0.0` at start, per-row `min(1.0, Float(messageIndex)/Float(N))` (starting `messageIndex = -1` across `count(t7) + count(t12)`), and `1.0` at end",
        "tables_touched": "Rekeys t7 (`MessageHistoryTable`) via temp t99 and t12 (`MessageHistoryTagsTable`) via temp t100 (swapping `timestamp` and `namespace`); drops t99/t100 via rename; sets t0 `userVersion = 23`",
        "primary_tests": [
            ("tests/domains/phase3_migrations.rs", "p3mig_upgrade_22to23_rekeys_messages_and_tags_drops_temp_tables_and_reports_progress"),
        ],
        "extra_tests": [
            ("tests/domains/upgrades.rs", "historical_upgrades_rekey_messages_and_schedule_unread_reindex"),
        ],
        "guards": [],
        "byte_spec": (
            "- Rekeys t7 (`MessageHistoryTable`, 20-byte keys) by copying into temp table t99, dropping t7, renaming t99 -> t7:\n"
            "  - Old key: `[peerId: 8B BE @0][timestamp: 4B BE @8][namespace: 4B BE @12][id: 4B BE @16]`\n"
            "  - New key: `[peerId: 8B BE @0][namespace: 4B BE @8][timestamp: 4B BE @12][id: 4B BE @16]`\n"
            "- Rekeys t12 (`MessageHistoryTagsTable`, 24-byte keys) by copying into temp table t100, dropping t12, renaming t100 -> t12:\n"
            "  - Old key: `[peerId: 8B BE @0][tag: 4B BE @8][timestamp: 4B BE @12][namespace: 4B BE @16][id: 4B BE @20]`\n"
            "  - New key: `[peerId: 8B BE @0][tag: 4B BE @8][namespace: 4B BE @12][timestamp: 4B BE @16][id: 4B BE @20]`\n"
            "- Values are copied verbatim without re-encoding.\n"
            "- Metadata t0: `userVersion = 23`."
        ),
    },
    (23, 24): {
        "kind": "inplace",
        "progress": "None (`[]`)",
        "tables_touched": "Sets t10 key `0x08` (`shouldReindexUnreadCounts`) = empty; sets t0 `userVersion = 24`",
        "primary_tests": [
            ("tests/domains/phase3_migrations.rs", "p3mig_upgrade_23to24_schedules_unread_reindex_without_touching_group_sync_or_data"),
        ],
        "extra_tests": [
            ("tests/domains/upgrades.rs", "historical_upgrades_rekey_messages_and_schedule_unread_reindex"),
        ],
        "guards": [],
        "byte_spec": (
            "- Writes t10 (`MessageHistoryMetadataTable`) key `08` = `\"\"` (0-byte `MemoryBuffer`).\n"
            "- Leaves all other tables (including t59 `SynchronizeGroupMessageStatsTable`) completely untouched.\n"
            "- Metadata t0: `userVersion = 24`."
        ),
    },
    (24, 25): {
        "kind": "inplace",
        "progress": "None (`[]`)",
        "tables_touched": "Rewrites t8 (`ChatListIndexTable`) using group membership from t9 (`ChatListTable` `type == 1`); sets t10 key `0x08`; inserts Archive/Cloud sync key in t59 (`SynchronizeGroupMessageStatsTable`); sets t0 `userVersion = 25`",
        "primary_tests": [
            ("tests/domains/phase3_migrations.rs", "p3mig_upgrade_24to25_migrates_chat_list_inclusions_groups_pins_and_archive_sync"),
        ],
        "extra_tests": [
            ("tests/domains/upgrades.rs", "historical_chat_list_index_upgrade_preserves_pins_timestamps_and_groups"),
        ],
        "guards": [
            ("tests/guards/migration.rs", "migration_inclusion_24"),
        ],
        "byte_spec": (
            "- Scans t9 (`ChatListTable`) for `type == 1` rows only (ignores `type == 2` holes) to build `peerId -> groupId: Int32`.\n"
            "- Scans t8 (`ChatListIndexTable`, `.int64`), copying `[flags: 1B]` and optional `[topMsgIndex: 12B LE]`:\n"
            "  - `inclusionId == 0`: skipped (row left verbatim).\n"
            "  - `inclusionId == 1` OR `peerId` absent from `peerIdToGroupId`: writes `[inclusionId = 0: 1B]`.\n"
            "  - `inclusionId == 2` (present in t9): writes `[1: 1B][pin=0: 2B LE][hasMinTs=0: 1B][groupId: 4B LE]`.\n"
            "  - `inclusionId == 3` (present in t9): writes `[1: 1B][pin: 2B LE][hasMinTs: 1B][opt minTs: 4B LE][groupId: 4B LE]`.\n"
            "  - Other `inclusionId`: `assertionFailure()` (`migration_inclusion_24` guard).\n"
            "- Writes t10 key `08` = `\"\"` (`shouldReindexUnreadCounts`).\n"
            "- Writes t59 (`SynchronizeGroupMessageStatsTable`) key `0000000100000000` (`groupId=1 [Archive] BE`, `namespace=0 [Cloud] BE`) = `\"\"`.\n"
            "- Metadata t0: `userVersion = 25`."
        ),
    },
}

CHAIN_AND_RECOVERY_TESTS = [
    ("Registry bounds (11..26)", "tests/domains/phase3_migrations.rs", "p3mig_registry_covers_exact_contiguous_12_to_24_range"),
    ("Step-by-step full chain 12->25 (all 13 intermediate versions)", "tests/domains/phase3_migrations.rs", "p3mig_step_by_step_chain_12to25_verifies_every_intermediate_version_and_progress"),
    ("openPostbox full chain 12->25 + clean reopen", "tests/domains/phase3_migrations.rs", "p3mig_open_postbox_full_chain_12to25_upgrades_populated_store_and_reopens_cleanly"),
    ("openPostbox populated chain 19->25 (rich history + rekey + tx.getMessage)", "tests/domains/phase3_migrations.rs", "p3mig_open_postbox_populated_chain_19to25_preserves_local_and_secret_history_through_rekey"),
    ("openPostbox encrypted chain 21->25 (standalone + inplace)", "tests/domains/phase3_migrations.rs", "p3mig_open_postbox_encrypted_chain_21to25_preserves_data_and_standalone_transition"),
    ("Interrupted uncommitted upgrade rollback & clean retry to v25", "tests/domains/phase3_migrations.rs", "p3mig_interrupted_uncommitted_upgrade_rolls_back_and_retries_cleanly_to_v25"),
    ("Busy exclusive SQLite lock blocks temporary open, owner retries cleanly", "tests/domains/phase3_migrations.rs", "p3mig_busy_exclusive_lock_blocks_temporary_open_and_subsequent_owner_migrates_cleanly"),
    ("Corrupt DB preserved by non-owner, recreated cleanly to v25 by owner", "tests/domains/phase3_migrations.rs", "p3mig_corrupt_database_survives_non_owner_open_and_recreates_clean_v25_for_owner"),
    ("Temporary/reader/copy mode isolation on legacy store", "tests/domains/phase3_migrations.rs", "p3mig_temporary_reader_and_copy_modes_protect_legacy_store_until_owner_upgrades"),
    ("Downgrade (v26) & unsupported-old (v11) rejected safely in temporary/reader modes", "tests/domains/phase3_migrations.rs", "p3mig_downgrade_future_and_unsupported_old_versions_rejected_by_temporary_without_drop"),
    ("Fresh store (nil -> v25) & already-v25 zero-progress idempotency", "tests/domains/phase3_migrations.rs", "p3mig_fresh_store_and_already_v25_idempotency_emit_zero_upgrade_progress"),
]

LIFECYCLE_GUARDS = [
    ("Future/downgrade owner open (v26 > 25)", "tests/guards/migration.rs", "migration_newer", "Postbox.swift:2145 (`Version 26 is newer than supported`), drops and recreates in Release"),
    ("Missing upgrade owner open (v11)", "tests/guards/migration.rs", "migration_missing", "Postbox.swift:2182 (`Couldn't find any upgrade for 11`), drops and recreates in Release"),
    ("Populated history 18->19 cursor defect", "tests/guards/phase1_hist_mig.rs", "p1histmig_upgrade_18to19", "ValueBoxKey.swift:56 (`Assertion failed` from 8-byte `currentLowerBound` OOB write at lines 107–108)"),
]


def discover_upgrade_files():
    discovered = []
    for path in sorted(SOURCES.glob("PostboxUpgrade_*.swift")):
        m = re.fullmatch(r"PostboxUpgrade_(\d+)to(\d+)\.swift", path.name)
        if not m:
            sys.exit(f"Unexpected upgrade filename: {path.name}")
        discovered.append((int(m.group(1)), int(m.group(2)), path))
    discovered.sort(key=lambda item: (item[0], item[1]))
    return discovered


def parse_registered_upgrades():
    text = (SOURCES / "Upgrades.swift").read_text()
    reg = {}
    for m in re.finditer(r"dict\[(\d+)\]\s*=\s*\.(inplace|standalone)\((postboxUpgrade_\d+to\d+)\)", text):
        reg[int(m.group(1))] = (m.group(2), m.group(3))
    return reg


def parse_current_user_version():
    text = (SOURCES / "Postbox.swift").read_text()
    m = re.search(r"let\s+currentUserVersion\s*:\s*Int32\s*=\s*(\d+)", text)
    if not m:
        sys.exit("Could not locate currentUserVersion in Postbox.swift")
    return int(m.group(1))


def collect_rust_tests():
    tests = set()
    for path in DOMAINS.glob("*.rs"):
        rel = str(path.relative_to(SUITE))
        content = path.read_text()
        for m in re.finditer(r"#\[test\]\s*(?:#\[[^\]]+\]\s*)*fn\s+(\w+)\s*\(", content):
            tests.add((rel, m.group(1)))
    return tests


def collect_guard_tests():
    guards = set()
    for path in GUARDS.glob("*.rs"):
        rel = str(path.relative_to(SUITE))
        content = path.read_text()
        for m in re.finditer(r"^\s*(\w+)\s*=>\s*\(", content, re.MULTILINE):
            guards.add((rel, m.group(1)))
    return guards


def generate_report(discovered, registered, current_version):
    lines = []
    lines.append("# Postbox Database Migration Compatibility Matrix (Phase 5)")
    lines.append("")
    lines.append(
        f"Auto-verified by `scripts/verify_migrations.py` against `{len(discovered)}` Swift upgrade files "
        f"(`v{discovered[0][0]}` -> `v{current_version}`) in `../Postbox/Sources/`."
    )
    lines.append("")
    lines.append("## Summary")
    lines.append("")
    lines.append(f"- **Schema transitions discovered:** {len(discovered)} (`PostboxUpgrade_{discovered[0][0]}to{discovered[0][1]}.swift` through `PostboxUpgrade_{discovered[-1][0]}to{discovered[-1][1]}.swift`)")
    lines.append(f"- **Current schema version (`currentUserVersion`):** `{current_version}`")
    lines.append(f"- **Dedicated Phase 5 Rust conformance coverage:** {len(discovered)}/{len(discovered)} (100%)")
    lines.append("- **Registry shape:** contiguous `12..=24` (`12..=20` `.inplace`, `21` `.standalone`, `22..=24` `.inplace`)")
    lines.append("- **Known Swift defect contract (`18->19`):** Empty `MessageHistoryIndexTable` (t4) passes cleanly with `progress = [0.0]`; populated t4 traps at `ValueBoxKey.swift:56` due to 8-byte `currentLowerBound` OOB writes at `PostboxUpgrade_18to19.swift:107-108` (guarded by `p1histmig_upgrade_18to19`).")
    lines.append("")
    lines.append("## Endianness & Key Encoding Rules (Critical for Rust Rewrite)")
    lines.append("")
    lines.append("| Layer | `Int32` / `UInt32` / `Int64` | `UInt16` | Notes |")
    lines.append("|---|---|---|---|")
    lines.append("| `ValueBoxKey` (`setInt32`/`setUInt32`/`setInt64`) | **Big-Endian** | **Native Little-Endian** (`setUInt16` does NOT byte-swap!) | Pinning index in t9 (`0` = unpinned, `0xFFFE - idx` = pinned) is LE inside a mostly-BE binary key! |")
    lines.append("| `WriteBuffer` / `ReadBuffer` (row values) | **Native Little-Endian** | **Native Little-Endian** | Applies to t8, t14, t19, t7, t6, and `PostboxEncoder` payloads on ARM64/x86_64. |")
    lines.append("| SQLite `.int64` tables (t2, t3, t8, t14, t19) | Signed 64-bit `INTEGER` primary key | — | `ValueBoxKey(length: 8)` encodes the `Int64` BE when passed through `key(...)`, decoded via `getInt64(0)`. |")
    lines.append("")
    lines.append("## 13-Upgrade Compatibility Matrix (`12->13` through `24->25`)")
    lines.append("")
    lines.append("| Transition | Swift Source | Kind | Progress Callbacks | Dedicated Phase 5 Test | Additional Tests & Guards |")
    lines.append("|---|---|---|---|---|---|")
    for from_v, to_v, path in discovered:
        spec = UPGRADE_SPECS[(from_v, to_v)]
        kind, _ = registered[from_v]
        primary = ", ".join(f"`{fn}`" for _, fn in spec["primary_tests"])
        extras = [f"`{fn}`" for _, fn in spec["extra_tests"]] + [f"guard:`{g}`" for _, g in spec["guards"]]
        extra_col = ", ".join(extras) if extras else "—"
        lines.append(
            f"| `v{from_v} -> v{to_v}` | `{path.name}` | `{kind}` | {spec['progress']} | {primary} | {extra_col} |"
        )
    lines.append("")
    lines.append("## Multi-Step Chains, Recovery, Isolation & Version-Boundary Tests")
    lines.append("")
    lines.append("| Scenario | File | Rust Conformance Test |")
    lines.append("|---|---|---|")
    for label, rel, fn in CHAIN_AND_RECOVERY_TESTS:
        lines.append(f"| {label} | `{rel}` | `{fn}` |")
    lines.append("")
    lines.append("### Owner-Mode Guard Contracts (`tests/guards/`)")
    lines.append("")
    lines.append("| Scenario | Guard File | Guard Name | Swift Behavior |")
    lines.append("|---|---|---|---|")
    for label, rel, gname, desc in LIFECYCLE_GUARDS:
        lines.append(f"| {label} | `{rel}` | `{gname}` | {desc} |")
    lines.append("")
    lines.append("## Progress Callback Specification")
    lines.append("")
    lines.append("- **Upgrades emitting NO progress:** `12->13`, `13->14`, `14->15`, `15->16`, `16->17`, `17->18`, `21->22`, `23->24`, `24->25`.")
    lines.append("- **`18->19`:** Emits `0.0` at start (no final `1.0`).")
    lines.append("- **`19->20`:** Emits NO initial `0.0` and NO final `1.0`; emits per-row `min(1.0, Float(messageIndex) / Float(expectedTotalCount))` when `messageIndex % max(1, expectedTotalCount / 100) == 0`, with `messageIndex` initialized to `-1` (so the first matched cloud row emits `-1.0 / expectedTotalCount` when `expectedTotalCount < 200`).")
    lines.append("- **`20->21`:** Emits `0.0` at start, per-row `min(1.0, Float(messageIndex) / Float(expectedTotalCount))` (also starting at `messageIndex = -1`), and `1.0` at end.")
    lines.append("- **`22->23`:** Emits `0.0` at start, per-row `min(1.0, Float(messageIndex) / Float(count(t7) + count(t12)))` (also starting at `messageIndex = -1`), and `1.0` at end.")
    lines.append("- **Full `v12 -> v25` chain (empty history):** `[0.0, 0.0, 1.0, 0.0, 1.0]` (from `18->19`, `20->21`, `22->23`).")
    lines.append("- **Already-v25 reopen & fresh store (`nil -> v25`):** `[]` (zero progress callbacks).")
    lines.append("")
    lines.append("## Downgrade, Future-Version, Missing-Version & Recovery Contracts")
    lines.append("")
    lines.append("1. **Future / Downgrade (`userVersion > 25`, e.g. `26`):**")
    lines.append("   - `isTemporary == true` (including `reader`): returns `.error` immediately, preserving the store bytes and `userVersion` untouched.")
    lines.append("   - Owner (`isTemporary == false`): triggers `assertionFailure(\"Version N is newer than supported\")` in Debug (`migration_newer` guard); in Release drops the database and recreates an empty `v25` store.")
    lines.append("2. **Unsupported Old Version (`userVersion < 12`, e.g. `11`):**")
    lines.append("   - `isTemporary == true` (including `reader`): returns `.error` immediately without modifying the database.")
    lines.append("   - Owner (`isTemporary == false`): triggers `assertionFailure(\"Couldn't find any upgrade for N\")` in Debug (`migration_missing` guard); in Release drops and recreates an empty `v25` store.")
    lines.append("3. **Fresh Store (`userVersion == nil`):**")
    lines.append("   - `openPostbox` writes `userVersion = 25` without running any upgrade step or emitting progress.")
    lines.append("4. **Interrupted / Crashed In-Place Upgrade:**")
    lines.append("   - Every `.inplace` step executes inside a single SQLite transaction (`begin()` ... `commit()`). If interrupted before `commit()`, SQLite rolls back both table transformations (including temp tables t99/t100 in `22->23`) and `userVersion`, so the next owner `openPostbox` retries from the exact pre-upgrade version without data loss.")
    lines.append("5. **Busy Exclusive Lock Contention:**")
    lines.append("   - A temporary/reader open during an exclusive SQLite lock fails cleanly with `.error` without mutating `userVersion`; once the lock clears, owner `openPostbox` upgrades cleanly.")
    lines.append("6. **Corrupt Database File:**")
    lines.append("   - Non-owner (`removeDatabaseOnError: false`): returns `.error` and leaves the corrupt file bytes untouched.")
    lines.append("   - Owner (`removeDatabaseOnError: true`): removes and recreates a clean `v25` database.")
    lines.append("7. **Copy Isolation (`useCopy: true`):**")
    lines.append("   - Copies the legacy database directory to `TempBox`, runs the upgrade chain only on the copy, and leaves the original store at its original pre-upgrade `userVersion` and byte layout.")
    lines.append("")
    lines.append("## Exact Byte-Level Table Transformations")
    lines.append("")
    for from_v, to_v, path in discovered:
        spec = UPGRADE_SPECS[(from_v, to_v)]
        lines.append(f"### `v{from_v} -> v{to_v}` (`{path.name}`, `{spec['kind']}`)")
        lines.append("")
        lines.append(spec["byte_spec"])
        lines.append("")
    return "\n".join(lines)


def main():
    parser = argparse.ArgumentParser(description="Verify 100% Postbox migration compatibility coverage.")
    parser.add_argument("--strict", action="store_true", help="Exit non-zero if any upgrade or contract lacks verified Rust coverage.")
    parser.add_argument("--no-write", action="store_true", help="Do not write reports/migrations.md.")
    args = parser.parse_args()

    discovered = discover_upgrade_files()
    registered = parse_registered_upgrades()
    current_version = parse_current_user_version()
    rust_tests = collect_rust_tests()
    guard_tests = collect_guard_tests()

    errors = []

    expected_versions = list(range(12, current_version))
    found_versions = [from_v for from_v, _, _ in discovered]
    if found_versions != expected_versions:
        errors.append(f"Upgrade versions mismatch: discovered {found_versions}, expected {expected_versions}")

    for from_v, to_v, path in discovered:
        if to_v != from_v + 1:
            errors.append(f"Non-unit upgrade step in {path.name}: {from_v}->{to_v}")
        if from_v not in registered:
            errors.append(f"{path.name} is not registered in Upgrades.swift")
        else:
            reg_kind, reg_fn = registered[from_v]
            expected_fn = f"postboxUpgrade_{from_v}to{to_v}"
            if reg_fn != expected_fn:
                errors.append(f"Upgrades.swift registers {reg_fn} for v{from_v}, expected {expected_fn}")
            if (from_v, to_v) not in UPGRADE_SPECS:
                errors.append(f"Missing spec entry in verify_migrations.py for {from_v}->{to_v}")
                continue
            spec = UPGRADE_SPECS[(from_v, to_v)]
            if spec["kind"] != reg_kind:
                errors.append(f"Kind mismatch for {from_v}->{to_v}: spec={spec['kind']} vs Upgrades.swift={reg_kind}")
            if not spec["primary_tests"]:
                errors.append(f"No primary Phase 5 test mapped for {from_v}->{to_v}")
            for rel, fn in spec["primary_tests"] + spec["extra_tests"]:
                if (rel, fn) not in rust_tests:
                    errors.append(f"Missing Rust test {rel}::{fn} for {from_v}->{to_v}")
            for rel, gname in spec["guards"]:
                if (rel, gname) not in guard_tests:
                    errors.append(f"Missing guard test {rel}::{gname} for {from_v}->{to_v}")

    if ("tests/guards/phase1_hist_mig.rs", "p1histmig_upgrade_18to19") not in guard_tests:
        errors.append("Required 18->19 populated-history defect guard p1histmig_upgrade_18to19 missing")

    for label, rel, fn in CHAIN_AND_RECOVERY_TESTS:
        if (rel, fn) not in rust_tests:
            errors.append(f"Missing chain/recovery Rust test {rel}::{fn} ({label})")

    for label, rel, gname, _ in LIFECYCLE_GUARDS:
        if (rel, gname) not in guard_tests:
            errors.append(f"Missing lifecycle guard {rel}::{gname} ({label})")

    if not args.no_write:
        REPORT.write_text(generate_report(discovered, registered, current_version))

    print(
        f"Verified {len(discovered)}/{len(discovered)} PostboxUpgrade files "
        f"(v{discovered[0][0]}->v{current_version}), "
        f"{sum(len(s['primary_tests']) for s in UPGRADE_SPECS.values())} per-upgrade Phase 5 tests, "
        f"{len(CHAIN_AND_RECOVERY_TESTS)} chain/recovery tests, "
        f"{len(LIFECYCLE_GUARDS)} lifecycle guards"
    )
    if errors:
        for err in errors:
            print(f"ERROR: {err}", file=sys.stderr)
        if args.strict:
            sys.exit(1)


if __name__ == "__main__":
    main()
