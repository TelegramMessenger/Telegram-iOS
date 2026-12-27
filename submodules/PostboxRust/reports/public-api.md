# Phase 4 · Postbox Public API Coverage Report

[Public API inventory](../resources/public_api.csv) · [Verification script](../scripts/verify_public_api.py) · [Phase 4 conformance tests](../tests/domains/phase3_public_api.rs) · [Regression decision contract](../docs/regressions.md)

## Executive Summary

- **Swift sources audited:** 244 files in `../Postbox/Sources/**/*.swift` (reconciled against `resources/sources.csv`)
- **Total public declarations inventoried:** 2078 (all `public`/`open` types, protocols, extensions, typealiases, stored properties, initializers, methods, computed properties, subscripts, and `public extension` members)
- **Executable public APIs:** 1132 (`1132` covered by Rust conformance tests, `0` unreachable-documented, `0` uncovered)
- **Type / declaration-only public APIs:** 946
- **Executable public API behavioral coverage:** **100.00%** (1132 / 1132)
- **Phase 4 public API Rust conformance tests added (`phase3_public_api::`):** 13

## Coverage by Domain

| Domain | Area | Files with public APIs | Total decls | Executable | Covered | Type-only | Unreachable-doc | Uncovered | Exec Coverage |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|
| D01 | Coding | 3 | 133 | 116 | 116 | 17 | 0 | 0 | 100.00% |
| D02 | ValueBox and recovery | 7 | 135 | 97 | 97 | 38 | 0 | 0 | 100.00% |
| D03 | Schema | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 100.00% |
| D04 | Transactions and subscriptions | 11 | 480 | 392 | 392 | 88 | 0 | 0 | 100.00% |
| D05 | Holes and anchors | 9 | 65 | 17 | 17 | 48 | 0 | 0 | 100.00% |
| D06 | Tag and derived indexes | 9 | 41 | 10 | 10 | 31 | 0 | 0 | 100.00% |
| D07 | Read state and counters | 9 | 81 | 33 | 33 | 48 | 0 | 0 | 100.00% |
| D08 | Chat list | 9 | 97 | 22 | 22 | 75 | 0 | 0 | 100.00% |
| D09 | Queues | 10 | 51 | 9 | 9 | 42 | 0 | 0 | 100.00% |
| D10 | Peers | 29 | 169 | 62 | 62 | 107 | 0 | 0 | 100.00% |
| D11 | Media and files | 13 | 311 | 200 | 200 | 111 | 0 | 0 | 100.00% |
| D12 | Stories | 9 | 37 | 13 | 13 | 24 | 0 | 0 | 100.00% |
| D13 | Lists and cache | 11 | 79 | 20 | 20 | 59 | 0 | 0 | 100.00% |
| D14 | History | 16 | 383 | 128 | 128 | 255 | 0 | 0 | 100.00% |
| D15 | Utilities | 3 | 16 | 13 | 13 | 3 | 0 | 0 | 100.00% |
| **Total** | **All 15 domains** | **148** | **2078** | **1132** | **1132** | **946** | **0** | **0** | **100.00%** |

## Phase 4 Gaps Closed

The public API audit identified and closed the following previously uncovered or indirectly-only-tested public API surfaces in [tests/domains/phase3_public_api.rs](../tests/domains/phase3_public_api.rs) and [TestSupport/adapter/Phase3PublicApi.swift](../TestSupport/adapter/Phase3PublicApi.swift):

1. **`MappedFile` (`Sources/MappedFile.swift:40-46`, D02):** `write(at:from:)` and `read(at:to:)` were the only two 100% uncovered public methods across all 244 Postbox sources. Now covered across write/read at zero and non-zero offsets, resize, `synchronize()`, `clear()`, and reopen persistence.
2. **`SqliteValueBox` incremental BLOB I/O (`Sources/SqliteValueBox.swift:1867-1908`, D02) & `Database` (`Sources/Database.swift:34-120`, D02):** Invoked the actual `sqlite3_blob_read` and `sqlite3_blob_write` callbacks inside `read(_:key:_:)` and `readWrite(_:key:_:)`, verified in-place byte mutation and reopen persistence, and exercised `Database.open`, `Database.init?`, `Database.execute`, `Database.currentError`, and `Database.OpenError`.
3. **`ValueBoxKey.setBytes` (`Sources/ValueBoxKey.swift:50`, D02) & `Coding` helpers (`Sources/Coding.swift:152,378,767`, D01):** Directly exercised `ValueBoxKey.setBytes(_:value:)`, `MemoryBuffer.withRawBufferPointer`, `PostboxEncoder.encodeKey`, `PostboxEncoder.sharedWriteBuffer`, `MemoryBuffer.description`, and `AdaptedPostboxEncoder`/`AdaptedPostboxDecoder` round-trips across all 11 public `Codable` types.
4. **`StorageBox.addEmptyReferencesIfNotReferenced` (`Sources/StorageBox/StorageBox.swift:1088`, D11) & `MediaBoxFileKeystream.apply` (`Sources/MediaBoxFileCipher.swift:98`, D11):** Directly tested empty-reference insertion vs preservation of existing references, `HashId`, `AllStats`, `ContentTypeStats`, `storageBoxDebugFunc`, `MediaBoxFileKeystream.apply` with `count == 0`, negative offset, and non-zero offset round-trip, `MediaBox.migrationDelay`, and `MediaResourceData`/`MediaResource`/`Media` public extensions.
5. **`Postbox.messageAtId` stale-index path (`Sources/Postbox.swift:5417-5430`, D14) & `Message` public surface (`Sources/Message.swift`, D14):** Covered valid, missing, and stale-index `messageAtId`, `MessageId.encodeToData(_:)`, `MessageTags`/`GlobalMessageTags`/`LocalMessageTags` `Sequence.makeIterator()`, `MessageTags.All`, `MessageFlags`/`StoreMessageFlags`, `MessageAttribute` public extension defaults, and `Postbox.recentlyDeletedMessagesLifetime`.
6. **`ChatListFilterPredicate.includes` (`Sources/ChatListView.swift:420`, D08) & `ChatListIndex.pinnedLowerBound` (`Sources/Message.swift:285`, D08):** Directly exercised all 6 decision branches of `includes(...)`, `pinnedLowerBound` ordering, `ChatLocationInput` public extension, and `ChatListViewReadState`.
7. **`Peer` extensions, `PeerSummaryCounterTags.makeIterator`, `PeerViewComponents.subPeers` (`Sources/Peer.swift`, `Sources/PeerView.swift`, D10) & `SimpleDictionary`/`SimpleSet` (`Sources/SimpleDictionary.swift`, `Sources/SimpleSet.swift`, D15):** Directly tested all public methods, iterators, subscripts, `filteredOut`, `isEqual`, `StringIndexTokenTransliteration`, and `PeerNameIndex`.
8. **All 17 `CustomStringConvertible` types, all 9 `public extension` blocks, and typed public `PostboxView` outputs:** Directly verified deterministic descriptions, extension defaults (`PreferencesEntry.relatedResources`, `MessageHistoryHoleOperationSpace.init(_:)`, etc.), `SqliteValueBox.lowDiskSpaceFailureReason`, and typed view projections.

## Phase 4 Conformance Tests (`phase3_public_api::`)

- `phase3_public_api::mapped_file_read_write_resize_clear_and_reopen`
- `phase3_public_api::sqlite_value_box_incremental_blob_read_and_read_write`
- `phase3_public_api::database_open_execute_and_current_error_surface`
- `phase3_public_api::value_box_key_set_bytes_ordering_and_description`
- `phase3_public_api::coding_buffer_raw_pointer_encode_key_and_shared_buffer`
- `phase3_public_api::storage_box_empty_references_stats_and_debug_hook`
- `phase3_public_api::media_box_file_keystream_zero_negative_and_offset_roundtrip`
- `phase3_public_api::postbox_message_at_id_valid_missing_and_stale_index`
- `phase3_public_api::message_id_encode_to_data_tags_iterators_and_flags`
- `phase3_public_api::chat_list_filter_predicate_includes_and_pinned_lower_bound`
- `phase3_public_api::peer_extensions_summary_counter_tags_and_sub_peers_view`
- `phase3_public_api::simple_dictionary_and_simple_set_full_public_surface`
- `phase3_public_api::public_descriptions_extensions_and_typed_views`
