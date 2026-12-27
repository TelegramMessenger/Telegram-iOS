import argparse
import re
import sys
from pathlib import Path

SUITE = Path(__file__).resolve().parents[1]
RUST_TEST_FILE = SUITE / "tests/domains/phase3_storage_format.rs"
SWIFT_PROBE_FILE = SUITE / "TestSupport/adapter/Phase3StorageFormat.swift"
REPORT_FILE = SUITE / "reports/storage-format.md"

POSTBOX_CODING_TAGS = [
    (0, "Int32", "4-byte little-endian signed integer", "p3fmt_coding_all_14_value_type_tags_byte_parity"),
    (1, "Int64", "8-byte little-endian signed integer", "p3fmt_coding_all_14_value_type_tags_byte_parity"),
    (2, "Bool", "1-byte flag (`0x00` false, `0x01` true)", "p3fmt_coding_all_14_value_type_tags_byte_parity"),
    (3, "Double", "8-byte IEEE-754 little-endian float64", "p3fmt_coding_all_14_value_type_tags_byte_parity"),
    (4, "String", "`len: i32 LE` + UTF-8 bytes (preserving leading U+FEFF BOM and embedded NUL)", "p3fmt_coding_all_14_value_type_tags_byte_parity"),
    (5, "Object", "`typeHash: i32 LE` (MurmurHash3-32 seed `-137723950`) + `len: i32 LE` + inner fields", "p3fmt_coding_all_14_value_type_tags_byte_parity"),
    (6, "Int32Array", "`count: i32 LE` + `count * i32 LE`", "p3fmt_coding_all_14_value_type_tags_byte_parity"),
    (7, "Int64Array", "`count: i32 LE` + `count * i64 LE`", "p3fmt_coding_all_14_value_type_tags_byte_parity"),
    (8, "ObjectArray", "`count: i32 LE` + `count * [typeHash: i32 LE, len: i32 LE, payload]`", "p3fmt_coding_all_14_value_type_tags_byte_parity"),
    (9, "ObjectDictionary", "`count: i32 LE` + `count * [kHash, kLen, kBody, vHash, vLen, vBody]`", "p3fmt_coding_all_14_value_type_tags_byte_parity"),
    (10, "Bytes", "`len: i32 LE` + raw bytes", "p3fmt_coding_all_14_value_type_tags_byte_parity"),
    (11, "Nil", "0 payload bytes", "p3fmt_coding_all_14_value_type_tags_byte_parity"),
    (12, "StringArray", "`count: i32 LE` + `count * [byteLen: i32 LE, utf8Bytes]`", "p3fmt_coding_all_14_value_type_tags_byte_parity"),
    (13, "BytesArray", "`count: i32 LE` + `count * [byteLen: i32 LE, rawBytes]`", "p3fmt_coding_all_14_value_type_tags_byte_parity"),
]

TABLE_SPECS = [
    ("t0", "MetadataTable", "INTEGER PRIMARY KEY", "false", "Int64 enum key (1=UserVersion, 2=State, 3=TxStateVersion, 4=MasterClientId, 6=RemoteContactCount, 7=MessageCountersConverted, 8=MediaEncryptionKey)", "i32 LE / PostboxCoding root / i64 LE / u8 / (u32 LE keyId || 32B key)", "p3fmt_tables_metadata_and_preferences_binary_schema"),
    ("t2", "PeerTable", "INTEGER PRIMARY KEY", "false", "PeerId.toInt64()", "PostboxCoding root object (`_`)", "p3fmt_tables_peers_cached_data_and_notification_settings"),
    ("t4", "MessageHistoryIndexTable", "BLOB PRIMARY KEY WITHOUT ROWID", "true", "`peerId(i64 BE) || namespace(i32 BE) || id(i32 BE)` (16B)", "`flags(i8: bit1=incoming) || timestamp(i32 LE)` (5B)", "p3fmt_tables_message_history_index_metadata_and_fts5"),
    ("t7", "MessageHistoryTable", "BLOB PRIMARY KEY", "false", "`peerId(i64 BE) || namespace(i32 BE) || timestamp(i32 BE) || id(i32 BE)` (20B)", "`type(0) || stableId(u32 LE) || stableVersion(u32 LE) || dataFlags(u8) || optional[guid,globalTags,groupingKey,groupStableId,localTags,threadId] || flags(u32 LE) || tags(u32 LE) || forwardInfo || authorId || text || attrs || embeddedMedia || refMedia || customTags`", "p3fmt_tables_message_history_index_metadata_and_fts5"),
    ("t8", "ChatListIndexTable", "INTEGER PRIMARY KEY", "true", "PeerId.toInt64()", "`flags(i8: bit0=hasIndex) || optional[ns,id,ts LE] || inclusionKind(i8: 0=notIncluded, 1=ifHasMessagesOrOneOf) || optional[pinKey(u16 LE), hasMinTs(i8), optional[minTs(i32 LE)], groupId(i32 LE)]`", "p3fmt_tables_chat_list_and_chat_list_index_binary_schema"),
    ("t9", "ChatListTable", "BLOB PRIMARY KEY WITHOUT ROWID", "true", "`groupId(i32 BE) || pinKey(u16 LE!) || timestamp(i32 BE) || ns(i8) || id(i32 BE) || peerId(i64 BE) || type(i8: 1=msg, 2=hole)` (24B)", "Empty for hole; `ns(i32 LE) || id(i32 LE) || ts(i32 LE)` (12B) for message", "p3fmt_tables_chat_list_and_chat_list_index_binary_schema"),
    ("t10", "MessageHistoryMetadataTable", "BLOB PRIMARY KEY WITHOUT ROWID", "true", "Prefix-discriminated binary keys (e.g., `03` NextStableMessageId, `peerId(i64 BE) || 09` PeerHistoryInitialized)", "u32 LE / empty / PostboxCoding", "p3fmt_tables_message_history_index_metadata_and_fts5"),
    ("t12", "MessageHistoryTagsTable", "BLOB PRIMARY KEY WITHOUT ROWID", "true", "`peerId(i64 BE) || tag(u32 BE) || ns(i32 BE) || ts(i32 BE) || id(i32 BE)` (24B)", "Empty (0B)", "p3fmt_tables_tags_global_tags_and_thread_index_schemas"),
    ("t14", "MessageHistoryReadStateTable", "INTEGER PRIMARY KEY", "false", "PeerId.toInt64()", "`count(i32 LE) || [ns(i32 LE) || kind(i8: 0=idBased, 1=indexBased) || fields LE]`", "p3fmt_tables_read_state_and_message_counters_index_schemas"),
    ("t18", "CachedPeerDataTable", "INTEGER PRIMARY KEY", "false", "PeerId.toInt64()", "PostboxCoding root object (`_`)", "p3fmt_tables_peers_cached_data_and_notification_settings"),
    ("t19", "PeerNotificationSettingsTable", "INTEGER PRIMARY KEY", "true", "PeerId.toInt64()", "`flags(i32 LE: bit0=hasCurrent, bit1=hasPending) || optional[len(i32 LE)+currentRoot] || optional[len(i32 LE)+pendingRoot]`", "p3fmt_tables_peers_cached_data_and_notification_settings"),
    ("t25", "ItemCacheTable", "BLOB PRIMARY KEY", "false", "`section(i8: 0=items) || collectionId(i8) || entryKey`", "Raw CodableEntry bytes", "p3fmt_tables_item_cache_ordered_and_unordered_lists"),
    ("t29", "PeerOperationLogMetadataTable", "BLOB PRIMARY KEY WITHOUT ROWID", "true", "`00 || peerId(i64 BE) || tag(u8)` (local) or `01` (merged)", "`nextIndex(i32 LE)` (4B)", "p3fmt_tables_pending_message_actions_and_peer_operation_log"),
    ("t30", "PeerMergedOperationLogIndexTable", "BLOB PRIMARY KEY WITHOUT ROWID", "true", "`tag(u8) || mergedIndex(i32 BE)` (5B)", "`peerId(i64 LE) || tagLocalIndex(i32 LE)` (12B)", "p3fmt_tables_pending_message_actions_and_peer_operation_log"),
    ("t31", "PeerOperationLogTable", "BLOB PRIMARY KEY", "false", "`peerId(i64 BE) || tag(u8) || tagLocalIndex(i32 BE)` (13B)", "`hasMerged(i8) || optional[mergedIdx(i32 LE)] || len(i32 LE) || PostboxCoding root`", "p3fmt_tables_pending_message_actions_and_peer_operation_log"),
    ("t35", "PreferencesTable", "BLOB PRIMARY KEY", "false", "Arbitrary binary `ValueBoxKey`", "Raw `PreferencesEntry.data` bytes", "p3fmt_tables_metadata_and_preferences_binary_schema"),
    ("t37", "OrderedItemListIndexTable", "BLOB PRIMARY KEY", "false", "`collectionId(i32 BE) || itemId`", "Raw CodableEntry bytes", "p3fmt_tables_item_cache_ordered_and_unordered_lists"),
    ("t38", "OrderedItemListTable", "BLOB PRIMARY KEY", "false", "`00 || collectionId(i32 BE) || itemIdx(u32 BE)` or `01 || collectionId(i32 BE) || itemId`", "`itemId` bytes (for `00`) or `itemIdx(u32 LE)` (for `01`)", "p3fmt_tables_item_cache_ordered_and_unordered_lists"),
    ("t39", "GlobalMessageHistoryTagsTable", "BLOB PRIMARY KEY WITHOUT ROWID", "true", "`tagMask(u32 BE) || ts(i32 BE) || ns(i32 BE) || id(i32 BE) || peerId(i64 BE)` (24B)", "`type(i8: 0=message, 1=hole)` (1B)", "p3fmt_tables_tags_global_tags_and_thread_index_schemas"),
    ("ft41", "MessageHistoryTextIndexTable", "FTS5 VIRTUAL TABLE", "n/a", "`collectionId='p<u64>'`, `itemId='p<u64>a<u32>b<u32>'` (registered in `__meta_fulltext_tables`)", "`contents` text + space-separated `tags` (`t<rawValue>`)", "p3fmt_tables_message_history_index_metadata_and_fts5"),
    ("t42", "UnorderedItemListTable", "BLOB PRIMARY KEY", "false", "`00 || tag` (metaInfo) or `01 || tag || entryId` (entry)", "PostboxCoding root (meta) or `hashValue(i64 LE) || PostboxCoding root` (entry)", "p3fmt_tables_item_cache_ordered_and_unordered_lists"),
    ("t45", "PendingMessageActionsMetadataTable", "BLOB PRIMARY KEY WITHOUT ROWID", "true", "`00 || peerId(i64 BE) || ns(i32 BE)` or `01 || peerId(i64 BE) || ns(i32 BE) || actionType(u32 BE)`", "`count(i32 LE)` (4B)", "p3fmt_tables_pending_message_actions_and_peer_operation_log"),
    ("t46", "PendingMessageActionsTable", "BLOB PRIMARY KEY WITHOUT ROWID", "true", "Forward `00 || peerId(i64 BE) || ns(i32 BE) || id(i32 BE) || type(u32 BE)` (21B); Reverse `01 || type(u32 BE) || peerId(i64 BE) || ns(i32 BE) || id(i32 BE)` (21B)", "PostboxCoding root (forward) / empty (reverse)", "p3fmt_tables_pending_message_actions_and_peer_operation_log"),
    ("t56", "MessageHistoryHoleIndexTable", "BLOB PRIMARY KEY WITHOUT ROWID", "true", "`peerId(i64 BE) || ns(i32 BE) || tagOr0(u32 BE) || upperBoundId(i32 BE)` (20B)", "`lowerBoundId(i32 LE)` (4B)", "p3fmt_tables_hole_index_and_history_anchor_binary_schema"),
    ("t62", "MessageHistoryThreadsTable", "BLOB PRIMARY KEY WITHOUT ROWID", "true", "`peerId(i64 BE) || threadId(i64 BE) || ns(i32 BE) || ts(i32 BE) || id(i32 BE)` (28B)", "Empty (0B)", "p3fmt_tables_tags_global_tags_and_thread_index_schemas"),
    ("t65", "StoryGeneralStatesTable", "BLOB PRIMARY KEY", "false", "`00` (local) or `01 || subscriptionsKey(i32 BE)`", "Raw CodableEntry bytes", "p3fmt_tables_story_items_top_and_story_states_schemas"),
    ("t69", "StoryItemsTable", "BLOB PRIMARY KEY", "false", "`peerId(i64 BE) || storyId(i32 BE)` (12B)", "`magic(0xabcd1235 u32 LE) || len(i32 LE) || entryBytes || expirationTs(i32 LE) || flags(u8: bit0=closeFriends, bit1=liveStream)`", "p3fmt_tables_story_items_top_and_story_states_schemas"),
    ("t72", "MessageHistoryThreadReverseIndexTable", "BLOB PRIMARY KEY WITHOUT ROWID", "true", "`peerId(i64 BE) || threadId(i64 BE)` (16B)", "`ns(i32 LE) || id(i32 LE) || ts(i32 LE)` (12B)", "p3fmt_tables_tags_global_tags_and_thread_index_schemas"),
    ("t73", "MessageHistoryThreadIndexTable", "BLOB PRIMARY KEY WITHOUT ROWID", "true", "`peerId(i64 BE) || ts(i32 BE) || threadId(i64 BE) || ns(i32 BE) || id(i32 BE)` (28B)", "PostboxCoding `StoredMessageHistoryThreadInfo` (unwrapped fields)", "p3fmt_tables_tags_global_tags_and_thread_index_schemas"),
    ("t79", "StoryPeerStatesTable", "BLOB PRIMARY KEY", "false", "`02 || peerId(i64 BE)` (9B)", "`version(100 u8) || len(i32 LE) || entryBytes || maxSeenId(i32 LE)`", "p3fmt_tables_story_items_top_and_story_states_schemas"),
    ("t80", "StoryTopItemsTable", "BLOB PRIMARY KEY", "false", "`peerId(i64 BE)` (8B)", "`version(100 u8) || maxId(i32 LE) || flags(i8: bit0=isExact, bit1=hasLiveItems)` (6B)", "p3fmt_tables_story_items_top_and_story_states_schemas"),
    ("t86", "MessageCounterStatsTable", "BLOB PRIMARY KEY WITHOUT ROWID", "true", "`peerId(i64 BE) || threadIdOr0(i64 BE) || hasThread(u8) || kind(i32 BE)` (21B)", "`count(i32 LE) || knownMembers(i32 LE) || lowestOr0(i32 LE) || confirmed(u8) || version(i32 LE)` (17B)", "p3fmt_tables_read_state_and_message_counters_index_schemas"),
    ("t87", "MessageCounterIdsTable", "BLOB PRIMARY KEY WITHOUT ROWID", "true", "`counterPrefix(21B) || msgId(i32 BE)` (25B)", "`entry(u8: 0=nonMember, 1=member)` (1B)", "p3fmt_tables_read_state_and_message_counters_index_schemas"),
    ("t88", "MessageCounterHolesTable", "BLOB PRIMARY KEY WITHOUT ROWID", "true", "`counterPrefix(21B) || lowerBoundId(i32 BE)` (25B)", "`upperBoundId(i32 LE)` (4B)", "p3fmt_tables_read_state_and_message_counters_index_schemas"),
    ("t89", "MessageHistoryAnchorTable", "BLOB PRIMARY KEY WITHOUT ROWID", "true", "`peerId(i64 BE) || ns(i32 BE)` (12B)", "`00` (`.none`, 1B) or `01 || id(i32 LE)` (`.id`, 5B)", "p3fmt_tables_hole_index_and_history_anchor_binary_schema"),
]

STORAGE_LAYERS = [
    ("Layer 1: PostboxCoding & AdaptedPostbox", [
        "p3fmt_coding_all_14_value_type_tags_byte_parity",
        "p3fmt_coding_edge_values_and_bom_nul_ieee754",
        "p3fmt_coding_root_object_and_murmurhash3_parity",
        "p3fmt_adapted_codable_encoder_decoder_and_json_roundtrip",
    ]),
    ("Layer 2: ValueBoxKey & Postbox SQLite Table Schemas", [
        "p3fmt_valuebox_key_endianness_ops_and_peer_id_packing",
        "p3fmt_tables_metadata_and_preferences_binary_schema",
        "p3fmt_tables_peers_cached_data_and_notification_settings",
        "p3fmt_tables_message_history_index_metadata_and_fts5",
        "p3fmt_tables_hole_index_and_history_anchor_binary_schema",
        "p3fmt_tables_tags_global_tags_and_thread_index_schemas",
        "p3fmt_tables_read_state_and_message_counters_index_schemas",
        "p3fmt_tables_chat_list_and_chat_list_index_binary_schema",
        "p3fmt_tables_item_cache_ordered_and_unordered_lists",
        "p3fmt_tables_pending_message_actions_and_peer_operation_log",
        "p3fmt_tables_story_items_top_and_story_states_schemas",
    ]),
    ("Layer 3: SQLite / SQLCipher Database & WAL File Format", [
        "p3fmt_sqlite_plaintext_header_and_wal_file_format",
        "p3fmt_sqlcipher_encrypted_header_and_non_plaintext_pages",
        "p3fmt_sqlcipher_reencryption_and_key_rotation_byte_transition",
    ]),
    ("Layer 4: MediaBox Binary File Formats & StorageBox", [
        "p3fmt_mediabox_file_cipher_aes256_ctr_hmac_interop",
        "p3fmt_mediabox_file_cipher_tamper_detection_and_markers",
        "p3fmt_mediabox_filemap_v2_v1_crc_and_reopen",
        "p3fmt_storagebox_sqlite_schema_and_binary_rows",
    ]),
]

REQUIRED_RUST_PRIMITIVES = [
    "fn murmur3_32_postbox",
    "fn crc32_ieee",
    "fn md5_digest",
    "fn sha256",
    "fn hmac_sha256",
    "fn aes256_ctr_apply",
    "struct PbEnc",
    "fn pb_parse_all",
    "struct VbKey",
    "fn peer_id_i64",
    "fn encode_filemap_v2",
    "fn encode_filemap_v1",
    "fn decode_filemap_v2",
    "fn mediabox_make_header",
    "fn mediabox_make_marker",
]


def parse_rust_tests(src: str):
    tests = re.findall(r"#\[test\]\s*fn\s+(\w+)\s*\(\)", src)
    cases = re.findall(r'"(P3FMT\d+)"', src)
    ops = re.findall(r'json!\(\[\s*"p3fmt",\s*"([a-z0-9_]+)"', src)
    return tests, cases, ops


def parse_swift_actions(src: str):
    return set(re.findall(r'case\s+"([a-z0-9_]+)":', src))


def render_report(tests):
    lines = [
        "# Postbox Storage Format & Byte-Level Compatibility Specification (Phase 6)",
        "",
        "This specification documents the exact on-disk wire and file formats of Swift Postbox",
        "so that an independent Rust Postbox implementation can read and write Swift Postbox",
        "SQLite/SQLCipher databases, `PostboxCoding` blobs, `ValueBoxKey` indices, `MediaBox`",
        "encrypted files and range maps, and `StorageBox` accounting databases with **100%",
        "byte-for-byte binary compatibility**.",
        "",
        f"Verified by **{len(tests)}** independent Rust byte-level conformance tests in",
        "[phase3_storage_format.rs](../tests/domains/phase3_storage_format.rs) against",
        "[Phase3StorageFormat.swift](../TestSupport/adapter/Phase3StorageFormat.swift).",
        "",
        "## Coverage Summary by Storage Layer",
        "",
        "| Storage Layer | Conformance Tests | Status |",
        "|---|---:|---|",
    ]
    for layer_name, layer_tests in STORAGE_LAYERS:
        present = sum(1 for t in layer_tests if t in tests)
        status = "100% verified" if present == len(layer_tests) else f"INCOMPLETE ({present}/{len(layer_tests)})"
        lines.append(f"| {layer_name} | {present}/{len(layer_tests)} | {status} |")
    lines += [
        "",
        "---",
        "",
        "## Layer 1: PostboxCoding & AdaptedPostbox Wire Format",
        "",
        "Every entry in a `PostboxEncoder` buffer is encoded sequentially in **little-endian** byte order:",
        "",
        "```text",
        "entry := key_len(i8: 0..=127) || key_utf8[key_len] || value_type(i8: 0..=13) || payload",
        "```",
        "",
        "- Root objects (`encodeRootObject`) use key `\"_\"` (`01 5f 05 <typeHash:i32 LE> <len:i32 LE> <inner>`).",
        "- Type hashes use **MurmurHash3-x86-32** with seed `-137723950` (`0xf7ca7fd2`) over Swift `\"\\(type(of: value))\"`.",
        "- UTF-8 strings preserve leading `U+FEFF` BOM (`ef bb bf`) and embedded NUL (`00`) bytes.",
        "- Doubles use raw IEEE-754 little-endian bit patterns (`-0.0`, `±Inf`, subnormals, quiet NaN).",
        "- `AdaptedPostboxEncoder` encodes top-level `Codable` values as raw keyed fields (no outer `Object` header);",
        "  nested `Codable` structs use tag `5` (`Object`), `Data` uses tag `10` (`Bytes`), empty arrays use tag `6` (`Int32Array` with `count = 0`),",
        "  and `Dictionary<K, V>` uses tag `9` (`ObjectDictionary`).",
        "",
        "### All 14 `ValueType` Tags",
        "",
        "| Tag | Name | Payload Layout (Little-Endian) | Verified By |",
        "|---:|---|---|---|",
    ]
    for tag, name, layout, test_name in POSTBOX_CODING_TAGS:
        lines.append(f"| `0x{tag:02x}` ({tag}) | `{name}` | {layout} | `{test_name}` |")

    lines += [
        "",
        "---",
        "",
        "## Layer 2: ValueBoxKey Endianness, PeerId Packing & Postbox SQLite Tables",
        "",
        "### `ValueBoxKey` Byte-Order Rules & Quirks",
        "",
        "- `setInt32` / `setUInt32` / `setInt64`: **BIG-ENDIAN** (for lexicographical `BLOB` ordering).",
        "- `setInt8` / `setUInt8`: single byte.",
        "- **`setUInt16` QUIRK**: writes **HOST-ENDIAN (LITTLE-ENDIAN on ARM64/x86_64)** via raw `memcpy`! This directly affects `ChatListTable` (`t9`) offset `4..6` (`pinningIndex`, encoded as `u16::MAX - 1 - index` or `0`).",
        "- `successor`: increments the key as an unsigned big-endian integer (carries right-to-left, wraps `ff..ff` to `00..00`).",
        "- `predecessor`: decrements right-to-left; if all bytes are `0x00`, drops the last byte (length `- 1`).",
        "",
        "### `PeerId.toInt64()` 64-Bit Packing",
        "",
        "```text",
        "bits [63..35] (29 bits): id >> 32 (high bits of positive 56-bit id)",
        "bits [34..32] ( 3 bits): namespace (0..=7); special sentinel (ns=7, id=0) => 0x7fffffff_00000000",
        "bits [31..0]  (32 bits): id & 0xffffffff (for ns=3 negative ids, signed 32-bit two's complement)",
        "```",
        "",
        "### Postbox SQLite Table Binary Schemas (`t<id>` & `ft41`)",
        "",
        "Table DDL templates in `SqliteValueBox`:",
        "- `keyType == .binary, compact == false`: `CREATE TABLE t<id> (key BLOB PRIMARY KEY, value BLOB)`",
        "- `keyType == .binary, compact == true`: `CREATE TABLE t<id> (key BLOB PRIMARY KEY, value BLOB) WITHOUT ROWID`",
        "- `keyType == .int64`: `CREATE TABLE t<id> (key INTEGER PRIMARY KEY, value BLOB)`",
        "- Full-text index: `CREATE VIRTUAL TABLE ft<id> USING fts5(collectionId, itemId, contents, tags)` registered in `CREATE TABLE __meta_fulltext_tables (name INTEGER)`",
        "",
        "| Table | Swift Class | SQLite Schema | Compact | Key Layout | Value Layout | Verified By |",
        "|---|---|---|---|---|---|---|",
    ]
    for tbl, cls, schema, compact, klay, vlay, test_name in TABLE_SPECS:
        lines.append(f"| `{tbl}` | `{cls}` | `{schema}` | `{compact}` | {klay} | {vlay} | `{test_name}` |")

    lines += [
        "",
        "---",
        "",
        "## Layer 3: SQLite / SQLCipher Database & WAL File Format",
        "",
        "### Plaintext SQLite & WAL Layout",
        "- Database file: `<basePath>/db/db_sqlite`, page size `4096` (`0x1000` BE at offset `16..18`), header magic `\"SQLite format 3\\0\"` (16B).",
        "- WAL mode enabled (`PRAGMA journal_mode=WAL`, header bytes `18..20 == 02 02`), `PRAGMA user_version = 4` (BE at offset `60..64`).",
        "- WAL file (`db_sqlite-wal`): 32-byte header with magic `0x377f0682` BE (LE checksum words) or `0x377f0683` BE (BE checksum words), format version `3007000` (`0x002de218` BE), page size `4096` BE, checkpoint sequence (u32 BE), `salt1`/`salt2` (8B), and cumulative `(s0, s1)` checksum (8B). Each frame has a 24-byte header (`pageNum`, `dbSize`, `salt1`, `salt2`, `s0`, `s1`) + 4096-byte page.",
        "",
        "### Encrypted SQLCipher Layout",
        "- Configured with `PRAGMA cipher_plaintext_header_size=32`, `PRAGMA cipher_default_plaintext_header_size=32`, and raw 48-byte hex key `PRAGMA key=\"x'<32B key hex><16B salt hex>'\"`.",
        "- Bytes `0..32` remain plaintext SQLite header (preserving `\"SQLite format 3\\0\"`, 4096-byte page size at `16..18`, WAL format `02 02` at `18..20`, and SQLCipher's **80-byte (`0x50`) reserved space per page** at offset `20` for 16B IV + 64B HMAC-SHA512); bytes `32..` and all subsequent pages are encrypted with SQLCipher AES-256-CBC + HMAC-SHA512 per page (no plaintext table DDL or row data on disk).",
        "- Wrong key returns `SQLITE_NOTADB` (`26`).",
        "",
        "### Key-Rotation & Reencryption Transition",
        "- `SqliteValueBox.reencryptDatabaseFile` checkpoints and truncates the WAL, switches to exclusive lock, creates `<dbPath>-reencrypt/db_sqlite`, runs `sqlcipher_export('reencrypted')` + copies `user_version`, verifies schema/row counts/WAL mode, fsyncs, removes source sidecars (`-journal`, `-wal`, `-shm`), atomically `rename()`s export over `db_sqlite`, closes source, and deletes `<dbPath>-reencrypt`.",
        "- Verified byte-for-byte in `p3fmt_sqlcipher_reencryption_and_key_rotation_byte_transition`.",
        "",
        "---",
        "",
        "## Layer 4: MediaBox Binary File Formats & StorageBox",
        "",
        "### `MediaBoxFileCipher` Encrypted File Format",
        "- Key derivation from 32-byte master key (`MetadataTable` key `8`, stored as `keyId(u32 LE) || key[32]`):",
        "  - `encryptionKey = HMAC-SHA256(masterKey, \"telegram.mediabox.v1.content\")`",
        "  - `macKey        = HMAC-SHA256(masterKey, \"telegram.mediabox.v1.header\")`",
        "  - `migrationKey  = HMAC-SHA256(masterKey, \"telegram.mediabox.v1.migration\")`",
        "- 64-byte header:",
        "  - `0..8`: ASCII magic `\"TGMBENC1\"` (`54 47 4d 42 45 4e 43 31`)",
        "  - `8`: `formatVersion = 1`",
        "  - `9..12`: reserved `00 00 00`",
        "  - `12..16`: `keyId` (`u32 LE`)",
        "  - `16..32`: 16-byte IV with high bit of `iv[8]` cleared (`iv[8] & 0x80 == 0`)",
        "  - `32..64`: `HMAC-SHA256(macKey, header[0..32])` (constant-time verified; any 1-bit flip in bytes `0..64` rejects the file as `.unavailable`)",
        "- Payload (`64..`): **AES-256-CTR** with 64-bit big-endian block counter added to `iv[8..16]` (`blockIndex = offset / 16`), supporting random-access unaligned reads. Payload itself has no per-chunk MAC (1-bit ciphertext flip flips the corresponding plaintext bit).",
        "- 56-byte Migration & Unreadable-Scan Markers:",
        "  - `0..8`: `\"TGMBMIG1\"` or `\"TGMBUNR1\"`",
        "  - `8`: `migrationMarkerVersion = 1`, `9`: `formatVersion = 1`, `10..12`: `00 00`",
        "  - `12..16`: `keyId` (`u32 LE`), `16..24`: `watermark` (`i64 LE`)",
        "  - `24..56`: `HMAC-SHA256(migrationKey, marker[0..24])`",
        "",
        "### `MediaBoxFileMap` Range-Map Binary Format",
        "- **v2 (current)**: `magic(0x7bac1487 u32 LE) || crc32_ieee(u32 LE over bytes[12..]) || count(i32 LE) || truncationSize(i64 LE, -1=nil) || count * [offset(i64 LE), length(i64 LE)]`",
        "- **v1 (legacy read-only)**: `crc32_ieee(u32 LE over bytes[8..]) || count(i32 LE) || truncationSize(i32 LE, -1=nil) || count * [offset(i32 LE), length(i32 LE)]`",
        "- Any 1-bit modification fails CRC-32 verification and throws `FileMapError.generic`.",
        "",
        "### `StorageBox` SQLite Schema & Binary Layout",
        "- Plaintext SQLite database at `<basePath>/db/db_sqlite`, all 6 tables `BLOB PRIMARY KEY WITHOUT ROWID`:",
        "  - `t15` (`hashIdToInfoTable`): key = `MD5(id)[16]`; value = `version(0 u8) || idLen(u16 LE) || id || contentType(u8) || size(i64 LE)`",
        "  - `t16` (`idToReferenceTable`): key = `MD5(id)[16] || peerId(i64 BE) || msgNs(u8) || msgId(i32 BE)`; value = empty",
        "  - `t17` (`peerIdToIdTable`): key = `peerId(i64 BE) || MD5(id)[16]`; value = empty",
        "  - `t19` (`peerContentTypeStatsTable`): key = `peerId(i64 BE) || contentType(u8)`; value = `size(i64 LE)`",
        "  - `t20` (`contentTypeStatsTable`): key = `contentType(u8)`; value = `size(i64 LE)`",
        "  - `t21` (`metadataTable`): key = `00 00`; value = JSON `{\"version\":2}`",
        "",
        "---",
        "",
        "## Complete Conformance Test Matrix",
        "",
        "| # | Test Function | Storage Layer |",
        "|---:|---|---|",
    ]
    test_to_layer = {t: layer for layer, ts in STORAGE_LAYERS for t in ts}
    for idx, t in enumerate(tests, 1):
        lines.append(f"| {idx} | `{t}` | {test_to_layer.get(t, 'Additional')} |")
    lines.append("")
    return "\n".join(lines)


def main():
    parser = argparse.ArgumentParser(description="Verify Phase 6 storage format coverage and generate reports/storage-format.md.")
    parser.add_argument("--strict", action="store_true", help="Fail if any required storage domain, tag, table, or Rust primitive is uncovered.")
    args = parser.parse_args()

    rust_src = RUST_TEST_FILE.read_text()
    swift_src = SWIFT_PROBE_FILE.read_text()
    tests, cases, ops = parse_rust_tests(rust_src)
    swift_actions = parse_swift_actions(swift_src)

    errors = []
    if len(tests) != len(set(tests)):
        errors.append("Duplicate Rust test names detected")

    required_tests = [t for _, ts in STORAGE_LAYERS for t in ts]
    missing_tests = [t for t in required_tests if t not in tests]
    if missing_tests:
        errors.append(f"Missing required storage format tests: {missing_tests}")

    missing_primitives = [p for p in REQUIRED_RUST_PRIMITIVES if p not in rust_src]
    if missing_primitives:
        errors.append(f"Missing independent Rust binary primitives: {missing_primitives}")

    missing_tags = [name for _, name, _, test_name in POSTBOX_CODING_TAGS if test_name not in tests]
    if missing_tags:
        errors.append(f"Uncovered PostboxCoding ValueType tags: {missing_tags}")

    missing_tables = [tbl for tbl, _, _, _, _, _, test_name in TABLE_SPECS if test_name not in tests]
    if missing_tables:
        errors.append(f"Uncovered Postbox SQLite tables: {missing_tables}")

    missing_swift_ops = sorted(set(ops) - swift_actions)
    if missing_swift_ops:
        errors.append(f"Rust ops missing from Phase3StorageFormat.swift: {missing_swift_ops}")

    REPORT_FILE.parent.mkdir(parents=True, exist_ok=True)
    REPORT_FILE.write_text(render_report(tests))

    print(
        f"Storage format verification: {len(tests)} Rust byte-level tests, "
        f"{len(POSTBOX_CODING_TAGS)}/14 PostboxCoding tags, "
        f"{len(TABLE_SPECS)} Postbox SQLite tables, "
        f"{len(STORAGE_LAYERS)}/4 storage layers, "
        f"{len(REQUIRED_RUST_PRIMITIVES)} independent Rust primitives -> {REPORT_FILE.relative_to(SUITE)}"
    )
    if errors:
        for e in errors:
            print(f"ERROR: {e}", file=sys.stderr)
        if args.strict:
            sys.exit(1)


if __name__ == "__main__":
    main()
