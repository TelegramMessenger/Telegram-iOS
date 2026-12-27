from collections import defaultdict
from concurrent.futures import ThreadPoolExecutor, as_completed
from datetime import datetime, timezone
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import time

suite = Path(__file__).resolve().parents[1]
postbox = suite.parent / 'Postbox'
scratch = suite / '.build'
scratch.mkdir(exist_ok=True)
report_path = suite / 'reports' / 'mutations.md'

DOMAIN_TITLES = {
    'D01': 'Serialization',
    'D02': 'Storage & recovery',
    'D03': 'Schema migrations',
    'D04': 'Transactions',
    'D05': 'Holes & anchors',
    'D06': 'Tags & indexes',
    'D07': 'Read state & counters',
    'D08': 'Chat list',
    'D09': 'Queues',
    'D10': 'Peers',
    'D11': 'Media & files',
    'D12': 'Stories',
    'D13': 'Lists & cache',
    'D14': 'Message history',
    'D15': 'Utilities',
}

# Tuple format: (domain, name, file, before, after, test)
mutants = [
    # --- Existing 28 mutants (preserved verbatim) ---
    ('D08', 'Hide failed sends when rendering a fresh chat list', 'ChatListViewState.swift',
     'hasFailedMessages: postbox.messageHistoryFailedTable.contains(peerId: index.messageIndex.id.peerId),',
     'hasFailedMessages: false,',
     'chataudit::fresh_chat_list_retains_earlier_failure_until_failed_row_is_removed'),
    ('D04', 'Ignore a cleared pending action summary', 'PostboxTransaction.swift',
     'if !self.currentUpdatedMessageActionsSummaries.isEmpty {',
     'if self.currentUpdatedMessageActionsSummaries.values.contains(where: { $0 != 0 }) {',
     'txextra::edge_review_single_change_keeps_transaction_visible'),
    ('D06', 'Skip missing legacy tag intersections', 'Postbox.swift',
     'if !self.messageCustomTagWithTagTable.entryExists(threadId: threadId, tag: tag, regularTag: regularTag.rawValue, index: index) {',
     'if self.messageCustomTagWithTagTable.entryExists(threadId: threadId, tag: tag, regularTag: regularTag.rawValue, index: index) {',
     'tags::edge_review_thread_custom_tag_repair_survives_restart'),
    ('D11', 'Keep the losing lease directory', 'MediaBoxContent.swift',
     'duplicateDirectory = directory', 'duplicateDirectory = nil',
     'leasenext::cleanup_parity_competing_lease_shares_winner_until_last_release'),
    ('D11', 'Publish a lease across a purge', 'MediaBoxContent.swift',
     'if self.purgeEpoch != purgeEpoch {', 'if self.purgeEpoch < purgeEpoch {',
     'leasenext::cleanup_parity_purge_during_decryption_discards_copy_and_allows_retry'),
    ('D11', 'Advance the marker after an incomplete directory scan', 'MediaBoxContent.swift',
     'if usesWatermark && complete && abs(drift)', 'if usesWatermark && abs(drift)',
     'purge::cleanup_parity_directory_lookup_error_forces_retry'),
    ('D11', 'Discard the existing file on failed append', 'MediaBoxContent.swift',
     'ftruncate(self.fd, end)', 'ftruncate(self.fd, 0)',
     'medialast::append_rollback_restores_plain_tail_and_empty_header_before_retry'),
    ('D07', 'Leave one unread message after a stale decrement', 'ChatListIndexTable.swift',
     'updatedAbsoluteCounters.messageCount = 0', 'updatedAbsoluteCounters.messageCount = 1',
     'openedge::stale_badge_decrement_clamps_both_totals_and_preserves_archive'),
    ('D06', 'Drop the thread tag filter', 'Postbox.swift',
     'return postbox.messageHistoryThreadTagsTable.indices(tag: tag, threadId: threadId, peerId: peerId, namespace: namespace, idRange: range,',
     'return postbox.messageHistoryThreadsTable.indices(threadId: threadId, peerId: peerId, namespace: namespace, idRange: range,',
     'tags::committed_range_crossed_dates_keep_thread_tag_filter'),
    ('D06', 'Ignore reverse order in ID scans', 'Postbox.swift',
     'postbox.messageHistoryIndexTable.messageIdsInRange(peerId: peerId, namespace: namespace, range: range, limit: limit, fromUpperBound: fromUpperBound)',
     'postbox.messageHistoryIndexTable.messageIdsInRange(peerId: peerId, namespace: namespace, range: range, limit: limit, fromUpperBound: false)',
     'tags::committed_range_ids_ignore_dates_other_peers_and_namespaces'),
    ('D05', 'Consult the seed twice', 'Postbox.swift',
     'let initial = self.seedConfiguration.initialMessageHistoryAnchor(transaction, peerId, namespace)',
     '_ = self.seedConfiguration.initialMessageHistoryAnchor(transaction, peerId, namespace)\n        let initial = self.seedConfiguration.initialMessageHistoryAnchor(transaction, peerId, namespace)',
     'index::seed_is_consulted_only_once_on_first_read'),
    ('D05', 'Read the seed instead of the persisted anchor', 'Postbox.swift',
     'let read = self.seedConfiguration.storedMessageHistoryAnchor(transaction, peerId, namespace, anchor)',
     'let read = self.seedConfiguration.initialMessageHistoryAnchor(transaction, peerId, namespace)',
     'index::seed_is_not_reconsulted_when_reopening_both_anchor_kinds'),
    ('D07', 'Lose the counter change signal', 'Postbox.swift',
     'return self.postbox?.messageCountersIndex.changes.changed(key, since: mark) ?? false',
     'return false',
     'counters::counter_parity_hole_versions'),
    ('D14', 'Skip membership refresh after a media update', 'MessageHistoryTable.swift',
     'self.counterUpdate(message.id, kinds: kinds, previousKinds: previousKinds, previousThreadId: message.threadId, threadId: message.threadId, keys: counterKeys)',
     '_ = previousKinds',
     'counters::counter_parity_poll_media_update_removes_membership_without_message_edit'),
    ('D05', 'Forget a numeric anchor on disk', 'MessageHistoryAnchorTable.swift',
     'var kind: Int8 = 1', 'var kind: Int8 = 0',
     'holegaps::anchor_round_trip_distinguishes_unknown_from_explicitly_incomplete'),
    ('D07', 'Drop a pending unread count', 'MessageHistoryReadStateTable.swift',
     'sharedBuffer.write(&maxKnownId, offset: 0, length: 4)',
     'sharedBuffer.write(&maxKnownId, offset: 0, length: 4)\n                                count = 0',
     'countaudit::read_state_eviction_before_flush_removes_the_persisted_row_after_two_ages'),
    ('D02', 'Report the old database as already current', 'SqliteValueBoxReencryption.swift',
     'state = candidateState', 'state = candidateState == .previous ? .current : candidateState',
     'recovery::rotation_snapshots_encrypted_with_committed_wal'),
    ('D02', 'Report completion before export', 'SqliteValueBox.swift',
     'upgradeProgress(0.0)', 'upgradeProgress(1.0)',
     'recovery::rotation_parity_owner_recovers_at_every_phase'),
    ('D02', 'Treat disk full as permanent', 'SqliteValueBox.swift',
     'SQLITE_PROTOCOL, SQLITE_NOMEM, SQLITE_FULL, SQLITE_INTERRUPT',
     'SQLITE_PROTOCOL, SQLITE_NOMEM, SQLITE_INTERRUPT',
     'recovery::value_box_recovery_classifies_sqlite_results_and_scopes_file_removal'),
    ('D02', 'Classify an empty database as busy', 'SqliteValueBoxReencryption.swift',
     'state: .unavailable(SQLITE_EMPTY)', 'state: .unavailable(SQLITE_BUSY)',
     'recovery::value_box_recovery_marks_wal_only_unavailable_and_detects_replaced_handles'),
    ('D14', 'Ignore a changed forwarding signature', 'Message.swift',
     'if lhs.authorSignature != rhs.authorSignature {', 'if false {',
     'groups::each_forward_field_participates_in_equality'),
    ('D14', 'Ignore a changed forwarding source ID', 'Message.swift',
     'if lhs.sourceMessageId != rhs.sourceMessageId {', 'if false {',
     'groups::each_forward_field_participates_in_equality'),
    ('D04', 'Omit preference notifications', 'PreferencesTable.swift',
     'operations.append(.update(key, value))', '_ = operations.count',
     'preferences_commit_events_and_reopen'),
    ('D04', 'Retain a deleted preference', 'PreferencesTable.swift',
     'self.valueBox.remove(self.table, key: key, secure: false)', 'continue',
     'preferences_commit_events_and_reopen'),
    ('D14', 'Forget recently deleted IDs', 'MessageHistoryTable.swift',
     'return self.recentlyDeletedMessages.contains(id, matchesGlobalId: matchesGlobalId)', 'return false',
     'messages::delete_ranges_cover_gaps_but_recent_deletions_are_ephemeral'),
    ('D03', 'Skip the unread reindex marker', 'PostboxUpgrade_24to25.swift',
     'shouldReindexUnreadCountsKey.setInt8(0, value: 8)', 'shouldReindexUnreadCountsKey.setInt8(0, value: 9)',
     'upgrades::historical_chat_list_index_upgrade_preserves_pins_timestamps_and_groups'),
    ('D03', 'Write the wrong migration version', 'PostboxUpgrade_24to25.swift',
     'metadataTable.setUserVersion(25)', 'metadataTable.setUserVersion(24)',
     'upgrades::historical_chat_list_index_upgrade_preserves_pins_timestamps_and_groups'),
    ('D01', 'Write a different nil tag', 'Coding.swift',
     'var type: Int8 = ValueType.Nil.rawValue', 'var type: Int8 = ValueType.Int32.rawValue',
     'exact_coding_bytes_and_independent_decoding'),

    # --- D01 Serialization (+5 -> 6 total) ---
    ('D01', 'Encode Int32 in big-endian byte order', 'Coding.swift',
     'var type: Int8 = ValueType.Int32.rawValue\n        self.buffer.write(&type, offset: 0, length: 1)\n        var v = value',
     'var type: Int8 = ValueType.Int32.rawValue\n        self.buffer.write(&type, offset: 0, length: 1)\n        var v = value.bigEndian',
     'exact_coding_bytes_and_independent_decoding'),
    ('D01', 'Write Int32 tag for Int64 values', 'Coding.swift',
     'var type: Int8 = ValueType.Int64.rawValue',
     'var type: Int8 = ValueType.Int32.rawValue',
     'coding::scalar_bits_utf8_and_binary_views'),
    ('D01', 'Write zero length for UTF-8 strings', 'Coding.swift',
     'if let data = value.data(using: .utf8, allowLossyConversion: true) {\n            var length: Int32 = Int32(data.count)',
     'if let data = value.data(using: .utf8, allowLossyConversion: true) {\n            var length: Int32 = 0',
     'exact_coding_bytes_and_independent_decoding'),
    ('D01', 'Zero out encoded object type hash', 'Coding.swift',
     'let string = "\\(type(of: value))"\n        var typeHash: Int32 = murMurHashString32(string)\n        self.buffer.write(&typeHash, offset: 0, length: 4)\n        \n        let innerEncoder = PostboxEncoder()\n        value.encode(innerEncoder)',
     'let string = "\\(type(of: value))"\n        _ = string\n        var typeHash: Int32 = 0\n        self.buffer.write(&typeHash, offset: 0, length: 4)\n        \n        let innerEncoder = PostboxEncoder()\n        value.encode(innerEncoder)',
     'coding::object_headers_custom_decoders_and_dictionaries'),
    ('D01', 'Return zero instead of keyNotFound in adapted Int64 decoding',
     'Utils/Decoder/AdaptedPostboxKeyedDecodingContainer.swift',
     'func decode(_ type: Int64.Type, forKey key: Key) throws -> Int64 {\n        if let value = self.decoder.decodeOptionalInt64ForKey(key.stringValue) {\n            return value\n        } else {\n            decodingErrorBreakpoint()\n            throw DecodingError.keyNotFound(key, DecodingError.Context(codingPath: self.codingPath + [key], debugDescription: ""))',
     'func decode(_ type: Int64.Type, forKey key: Key) throws -> Int64 {\n        if let value = self.decoder.decodeOptionalInt64ForKey(key.stringValue) {\n            return value\n        } else {\n            return 0',
     'codegaps::adapted_keyed_decoder_reports_required_field_and_wire_type_errors'),

    # --- D02 Storage & recovery (+2 -> 6 total) ---
    ('D02', 'Invert key-exists check in SqliteValueBox', 'SqliteValueBox.swift',
     'let statement = self.existsStatement(table, key: key)\n            let result = statement.step(handle: self.database.handle, pathToRemoveOnError: self.pathToRemoveOnError)\n            statement.reset()\n            return result',
     'let statement = self.existsStatement(table, key: key)\n            let result = statement.step(handle: self.database.handle, pathToRemoveOnError: self.pathToRemoveOnError)\n            statement.reset()\n            return !result',
     'storage::value_box_mutations_and_committed_table_lifecycle'),
    ('D02', 'Scan descending value range in ascending order', 'SqliteValueBox.swift',
     '"SELECT key, value FROM t\\(table.id) WHERE key > ? AND key < ? ORDER BY key DESC LIMIT ?"',
     '"SELECT key, value FROM t\\(table.id) WHERE key > ? AND key < ? ORDER BY key ASC LIMIT ?"',
     'storage::value_box_binary_ranges_in_both_layouts'),

    # --- D03 Schema migrations (+4 -> 6 total) ---
    ('D03', 'Clear notification settings flag in 13->14 upgrade', 'PostboxUpgrade_13to14.swift',
     'var flagsValue: Int32 = (1 << 0)',
     'var flagsValue: Int32 = 0',
     'upgrades::historical_upgrades_reset_operation_logs_and_wrap_notification_settings'),
    ('D03', 'Write nonzero read-state flags in 17->18 upgrade', 'PostboxUpgrade_17to18.swift',
     'value.read(&maxKnownId, offset: 0, length: 4)\n            buffer.write(&maxKnownId, offset: 0, length: 4)\n            value.read(&count, offset: 0, length: 4)\n            buffer.write(&count, offset: 0, length: 4)\n            \n            var flags: Int32 = 0',
     'value.read(&maxKnownId, offset: 0, length: 4)\n            buffer.write(&maxKnownId, offset: 0, length: 4)\n            value.read(&count, offset: 0, length: 4)\n            buffer.write(&count, offset: 0, length: 4)\n            \n            var flags: Int32 = 1',
     'upgrades::historical_upgrades_extend_read_states_and_clear_stale_global_ids'),
    ('D03', 'Skip timestamp and namespace swap in 22->23 upgrade', 'PostboxUpgrade_22to23.swift',
     'toKey.setInt32(8, value: key.getInt32(8 + 4))\n        toKey.setInt32(8 + 4, value: key.getInt32(8))',
     'toKey.setInt32(8, value: key.getInt32(8))\n        toKey.setInt32(8 + 4, value: key.getInt32(8 + 4))',
     'upgrades::historical_upgrades_rekey_messages_and_schedule_unread_reindex'),
    ('D03', 'Skip unread reindex marker in 23->24 upgrade', 'PostboxUpgrade_23to24.swift',
     'shouldReindexUnreadCountsKey.setInt8(0, value: 8)',
     'shouldReindexUnreadCountsKey.setInt8(0, value: 9)',
     'upgrades::historical_upgrades_rekey_messages_and_schedule_unread_reindex'),

    # --- D04 Transactions (+3 -> 6 total) ---
    ('D04', 'Reverse afterCommit callback execution order', 'Postbox.swift',
     'let actions = self.currentAfterCommitActions\n            self.currentAfterCommitActions = []\n            for action in actions {',
     'let actions = self.currentAfterCommitActions\n            self.currentAfterCommitActions = []\n            for action in actions.reversed() {',
     'callback_order'),
    ('D04', 'Ignore updated notice keys during view replay', 'MutableLocalNoticeEntryView.swift',
     'if transaction.updatedNoticeEntryKeys.contains(self.key) {',
     'if false {',
     'external::combined_preferences_and_notices_deliver_local_writes_until_disposed'),
    ('D04', 'Report transaction with updated preferences as empty', 'PostboxTransaction.swift',
     'if !currentPreferencesOperations.isEmpty {\n            return false\n        }',
     'if !currentPreferencesOperations.isEmpty {\n            return true\n        }',
     'preferences_commit_events_and_reopen'),

    # --- D05 Holes & anchors (+3 -> 6 total) ---
    ('D05', 'Clip hole lower bound at 2 instead of 1', 'MessageHistoryHoleIndexTable.swift',
     'let clippedLowerBound = max(1, range.lowerBound)',
     'let clippedLowerBound = max(2, range.lowerBound)',
     'holes::hole_ranges_merge_clip_split_and_keep_thread_containment_semantics'),
    ('D05', 'Skip hole subtraction when closing a partial range', 'MessageHistoryHoleIndexTable.swift',
     'holeIndices.remove(integersIn: Int(range.lowerBound) ... Int(range.upperBound))',
     '_ = range',
     'holes::hole_ranges_merge_clip_split_and_keep_thread_containment_semantics'),
    ('D05', 'Omit matched hole range in containing lookup', 'MessageHistoryHoleIndexTable.swift',
     'result[space] = holeRange',
     '_ = holeRange',
     'holes::hole_ranges_merge_clip_split_and_keep_thread_containment_semantics'),

    # --- D06 Tags & indexes (+3 -> 6 total) ---
    ('D06', 'Insert global tag message even when upper entry is a hole', 'GlobalMessageHistoryTagsTable.swift',
     'if !upperIsHole {',
     'if true {',
     'global::global_hole_replacement_and_pending_timestamp_moves'),
    ('D06', 'Exclude maxId boundary from tag summary validity range', 'MessageHistoryTagsSummaryTable.swift',
     'public func contains(_ id: MessageId.Id) -> Bool {\n        return id <= self.maxId\n    }',
     'public func contains(_ id: MessageId.Id) -> Bool {\n        return id < self.maxId\n    }',
     'tags::summary_validity_range_suppresses_backfill_but_counts_retags'),
    ('D06', 'Skip removing entry in reverse index references', 'ReverseIndexReferenceTable.swift',
     'func remove(_ reference: T) -> Bool {\n        if let index = self.index(of: reference) {\n            self.orderedReferences.remove(at: index)\n            return true\n        }',
     'func remove(_ reference: T) -> Bool {\n        if let index = self.index(of: reference) {\n            _ = index\n            return false\n        }',
     'taglast::reverse_reference_cache_and_namespace_prefix_survive_reopen'),

    # --- D07 Read state & counters (+3 -> 6 total) ---
    ('D07', 'Ignore markedUnread in index-based PeerReadState.isUnread', 'PeerReadState.swift',
     'case let .indexBased(_, _, count, markedUnread):\n                return count > 0 || markedUnread',
     'case let .indexBased(_, _, count, _):\n                return count > 0',
     'badgegaps::peer_read_equality_ignores_order_and_requires_matching_namespaces'),
    ('D07', 'Ignore handleThreads flag in UnreadMessageCountsView', 'UnreadMessageCountsView.swift',
     'if handleThreads, let peer = postbox.peerTable.get(peerId), postbox.seedConfiguration.peerSummaryIsThreadBased(peer, peer.associatedPeerId.flatMap(postbox.peerTable.get)).value {',
     'if false, let peer = postbox.peerTable.get(peerId), postbox.seedConfiguration.peerSummaryIsThreadBased(peer, peer.associatedPeerId.flatMap(postbox.peerTable.get)).value {',
     'unread::forum_topic_counts_replay_and_switch_to_peer_state'),
    ('D07', 'Drop thenSync flag in synchronize read state lookup', 'MessageHistorySynchronizeReadStateTable.swift',
     'case let .Push(_, thenSync):\n                return .Push(state: getCombinedPeerReadState(peerId), thenSync: thenSync)',
     'case let .Push(_, _):\n                return .Push(state: getCombinedPeerReadState(peerId), thenSync: false)',
     'unread::interactive_reads_cross_namespaces_and_reconcile_stale_totals'),

    # --- D08 Chat list (+5 -> 6 total) ---
    ('D08', 'Invert chat list pinning index key ordering', 'ChatListTable.swift',
     'func keyValueForChatListPinningIndex(_ index: UInt16?) -> UInt16 {\n    if let index = index {\n        return UInt16.max - 1 - index',
     'func keyValueForChatListPinningIndex(_ index: UInt16?) -> UInt16 {\n    if let index = index {\n        return index + 1',
     'chats::filtered_view_readds_main_pin_as_ordinary_chat_without_duplicates'),
    ('D08', 'Drop minTimestamp when changing chat list groupId', 'PeerChatListInclusion.swift',
     'case let .ifHasMessagesOrOneOf(_, pinningIndex, minTimestamp):\n                return .ifHasMessagesOrOneOf(groupId: groupId, pinningIndex: pinningIndex, minTimestamp: minTimestamp)',
     'case let .ifHasMessagesOrOneOf(_, pinningIndex, _):\n                return .ifHasMessagesOrOneOf(groupId: groupId, pinningIndex: pinningIndex, minTimestamp: nil)',
     'chatgaps::chatgaps_chat_inclusion_moves_preserve_independent_fields'),
    ('D08', 'Retain pinning index when clearing chat list pin', 'PeerChatListInclusion.swift',
     'public func withoutPinningIndex() -> PeerChatListInclusion {\n        switch self {\n            case let .ifHasMessagesOrOneOf(groupId, _, minTimestamp):\n                return .ifHasMessagesOrOneOf(groupId: groupId, pinningIndex: nil, minTimestamp: minTimestamp)',
     'public func withoutPinningIndex() -> PeerChatListInclusion {\n        switch self {\n            case let .ifHasMessagesOrOneOf(groupId, pinningIndex, minTimestamp):\n                return .ifHasMessagesOrOneOf(groupId: groupId, pinningIndex: pinningIndex, minTimestamp: minTimestamp)',
     'chatgaps::chatgaps_chat_inclusion_moves_preserve_independent_fields'),
    ('D08', 'Ignore minTimestamp floor in chat list includedIndex', 'ChatListIndexTable.swift',
     'if let topMessageIndex = self.topMessageIndex, topMessageIndex.timestamp >= minTimestamp {',
     'if let topMessageIndex = self.topMessageIndex {',
     'chats::inclusion_floors_and_empty_pins_survive_message_deletion'),
    ('D08', 'Exclude empty pinned chats from chat list includedIndex', 'ChatListIndexTable.swift',
     '} else if let pinningIndex = pinningIndex {\n                    return (groupId, ChatListIndex(pinningIndex: pinningIndex, messageIndex: MessageIndex(id: MessageId(peerId: peerId, namespace: 0, id: 0), timestamp: 0)))',
     '} else if let _ = pinningIndex {\n                    return nil',
     'chats::inclusion_floors_and_empty_pins_survive_message_deletion'),

    # --- D09 Queues (+6 -> 6 total) ---
    ('D09', 'Skip pending action summary increment on add', 'PendingMessageActionsTable.swift',
     'let updatedCount = self.metadataTable.addCount(.peerNamespaceAction(id.peerId, id.namespace, type), value: 1)',
     'let updatedCount = self.metadataTable.addCount(.peerNamespaceAction(id.peerId, id.namespace, type), value: 0)',
     'ops::pending_actions_replay_count_and_message_deletion'),
    ('D09', 'Skip removing pending actions when message is deleted', 'PendingMessageActionsTable.swift',
     'if self.metadataTable.getCount(.peerNamespace(id.peerId, id.namespace)) != 0 {',
     'if false {',
     'ops::pending_actions_replay_count_and_message_deletion'),
    ('D09', 'Omit merged index registration on operation log append', 'PeerOperationLogTable.swift',
     'case .automatic:\n                mergedIndex = self.mergedIndexTable.add(peerId: peerId, tag: tag, tagLocalIndex: index)',
     'case .automatic:\n                mergedIndex = nil',
     'ops::operation_log_indices_ranges_and_live_merged_windows'),
    ('D09', 'Skip merged index cleanup when removing operation log entry', 'PeerOperationLogTable.swift',
     'if !mergedIndices.isEmpty {\n            self.mergedIndexTable.remove(tag: tag, mergedIndices: mergedIndices)\n            operations.append(.remove(tag: tag, peerId: peerId, mergedIndices: Set(mergedIndices)))\n        }\n        return removed',
     'if false {\n            self.mergedIndexTable.remove(tag: tag, mergedIndices: mergedIndices)\n            operations.append(.remove(tag: tag, peerId: peerId, mergedIndices: Set(mergedIndices)))\n        }\n        return removed',
     'ops::operation_log_indices_ranges_and_live_merged_windows'),
    ('D09', 'Skip removing unsent message entry from disk', 'MessageHistoryUnsentTable.swift',
     'func remove(_ id: MessageId, operations: inout [IntermediateMessageHistoryUnsentOperation]) {\n        self.valueBox.remove(self.table, key: self.key(id), secure: false)',
     'func remove(_ id: MessageId, operations: inout [IntermediateMessageHistoryUnsentOperation]) {\n        _ = id',
     'ops::unsent_and_failed_queues_follow_message_state_across_reopen'),
    ('D09', 'Always return false from failed message peer containment check', 'MessageHistoryFailedTable.swift',
     'func contains(peerId: PeerId) -> Bool {\n        var result = false\n        self.valueBox.range(self.table, start: self.lowerBound(peerId: peerId), end: self.upperBound(peerId: peerId), keys: { _ in\n            result = true',
     'func contains(peerId: PeerId) -> Bool {\n        var result = false\n        self.valueBox.range(self.table, start: self.lowerBound(peerId: peerId), end: self.upperBound(peerId: peerId), keys: { _ in\n            result = false',
     'queuegaps::queuegaps_pending_refresh_is_silent_and_failed_membership_is_peer_scoped'),

    # --- D10 Peers (+6 -> 6 total) ---
    ('D10', 'Skip persisting peer updates before commit', 'PeerTable.swift',
     'self.valueBox.set(self.table, key: self.key(peerId), value: self.sharedEncoder.readBufferNoCopy())',
     '_ = peer',
     'peers::peer_storage_and_reverse_association_views'),
    ('D10', 'Skip removing old reverse association when peer reassigns', 'PeerTable.swift',
     'if let previousAssociation = previousAssociation {\n                            self.reverseAssociatedTable.removeReverseAssociation(target: previousAssociation, from: peerId)\n                        }',
     'if let previousAssociation = previousAssociation {\n                            _ = previousAssociation\n                        }',
     'peers::peer_storage_and_reverse_association_views'),
    ('D10', 'Skip caching updated peer data on CachedPeerDataTable.set', 'CachedPeerDataTable.swift',
     'self.cachedDatas[id] = data\n        self.missingDatas.remove(id)',
     'self.missingDatas.remove(id)',
     'peeraudit::cached_peer_write_replaces_repeated_misses_before_and_after_commit'),
    ('D10', 'Skip removing deleted contacts from disk', 'ContactTable.swift',
     'for peerId in removedPeerIds {\n                    self.valueBox.remove(self.table, key: self.key(peerId, sharedKey: sharedKey), secure: false)',
     'for peerId in removedPeerIds {\n                    _ = peerId',
     'peers::contacts_membership_search_and_projection'),
    ('D10', 'Prefer current over pending in effective peer notification settings', 'PeerNotificationSettingsTable.swift',
     'var effective: PeerNotificationSettings? {\n        if let pending = self.pending {\n            return pending\n        }\n        return self.current\n    }',
     'var effective: PeerNotificationSettings? {\n        if let current = self.current {\n            return current\n        }\n        return self.pending\n    }',
     'peers::notification_settings_pending_precedence_and_behavior_index'),
    ('D10', 'Skip persisting reverse associated peer links', 'ReverseAssociatedPeerTable.swift',
     'self.valueBox.set(self.table, key: self.key(peerId), value: buffer)',
     '_ = buffer',
     'peers::peer_storage_and_reverse_association_views'),

    # --- D11 Media & files (+2 -> 6 total) ---
    ('D11', 'Skip migration watermark MAC verification in MediaBoxFileCipher', 'MediaBoxFileCipher.swift',
     'if !mediaBoxConstantTimeEquals(bytes[24 ..< 56], mediaBoxHmacSha256(key: self.migrationKey, data: Array(bytes[0 ..< 24]))) {\n            return nil\n        }',
     'if false {\n            return nil\n        }',
     'filegaps::migration_checkpoints_observe_key_kind_version_and_valid_time'),
    ('D11', 'Ignore early stop signal in TempScanDatabase.topByAccessTime', 'TimeBasedCleanup.swift',
     'if stopped {\n                break\n            }',
     'if false {\n                break\n            }',
     'files::cleanup_observes_cutoff_recursion_link_identity_cancellation_and_early_stop'),

    # --- D12 Stories (+6 -> 6 total) ---
    ('D12', 'Exclude boundary timestamp from expired story IDs', 'StoryItemsTable.swift',
     'if expirationTimestamp <= belowTimestamp {',
     'if expirationTimestamp < belowTimestamp {',
     'stories::indexed_stories_and_individual_payloads_survive_replacement_and_reopen'),
    ('D12', 'Pick maximum instead of minimum story expiration timestamp', 'StoryItemsTable.swift',
     'if expirationTimestamp < currentTimestamp {',
     'if expirationTimestamp > currentTimestamp {',
     'stories::indexed_stories_and_individual_payloads_survive_replacement_and_reopen'),
    ('D12', 'Count story equal to maxSeenId as unseen in stats', 'StoryItemsTable.swift',
     'if id > maxSeenId {\n                unseen += 1\n            }',
     'if id >= maxSeenId {\n                unseen += 1\n            }',
     'stories::indexed_stories_and_individual_payloads_survive_replacement_and_reopen'),
    ('D12', 'Accept unsupported version header in StoredStoryPeerState', 'StoryStatesTable.swift',
     'if version != 100 {\n            return nil\n        }',
     'if false {\n            return nil\n        }',
     'storygaps::stored_story_state_bytes_and_safe_rejection_of_unsupported_headers'),
    ('D12', 'Drop peer story state replay updates in StoryStatesView', 'StoryStatesView.swift',
     'if !transaction.storyPeerStatesEvents.isEmpty {',
     'if false {',
     'stories::story_state_and_subscription_namespaces_observe_independent_changes'),
    ('D12', 'Skip removing stale peers on story subscriptions replaceAll', 'StorySubscriptionsTable.swift',
     'for key in self.getAllKeys(subscriptionsKey: subscriptionsKey) {\n            self.valueBox.remove(self.table, key: self.key(key), secure: true)\n        }',
     'for key in self.getAllKeys(subscriptionsKey: subscriptionsKey) {\n            _ = key\n        }',
     'stories::story_state_and_subscription_namespaces_observe_independent_changes'),

    # --- D13 Lists & cache (+6 -> 6 total) ---
    ('D13', 'Skip tail eviction when ordered item list exceeds cap', 'OrderedItemListTable.swift',
     'if let removeTailIfCountExceeds = removeTailIfCountExceeds, orderedIds.count + 1 > removeTailIfCountExceeds {',
     'if false, let removeTailIfCountExceeds = removeTailIfCountExceeds, orderedIds.count + 1 > removeTailIfCountExceeds {',
     'lists::ordered_lists_promote_evict_replace_and_publish'),
    ('D13', 'Skip writing updated ordered list item contents', 'OrderedItemListTable.swift',
     'if let _ = self.indexTable.get(collectionId: collectionId, id: itemId) {\n            self.indexTable.set(collectionId: collectionId, id: itemId, content: item)',
     'if let _ = self.indexTable.get(collectionId: collectionId, id: itemId) {\n            _ = item',
     'lists::ordered_lists_promote_evict_replace_and_publish'),
    ('D13', 'Skip removing entry in ItemCacheTable', 'ItemCacheTable.swift',
     'func remove(id: ItemCacheEntryId, metaTable: ItemCacheMetaTable) {\n        self.valueBox.remove(self.table, key: self.itemKey(id: id), secure: false)',
     'func remove(id: ItemCacheEntryId, metaTable: ItemCacheMetaTable) {\n        _ = id',
     'lists::cache_values_are_namespaced_and_cached_views_replay_key_writes'),
    ('D13', 'Skip clearing collection range in ItemCacheTable', 'ItemCacheTable.swift',
     'self.valueBox.removeRange(self.table, start: self.lowerBound(collectionId: collectionId), end: self.upperBound(collectionId: collectionId))',
     '_ = collectionId',
     'listgaps::cache_clear_keeps_other_signed_collection_ids_after_reopen'),
    ('D13', 'Do not promote old entry to young on GenerationalCache read', 'GenerationalCache.swift',
     'if let value = self.old.removeValue(forKey: key) {\n                self.young[key] = value\n                return value\n            }',
     'if let value = self.old[key] {\n                return value\n            }',
     'listgaps::generational_cache_promotes_a_read_key_for_ten_generations'),
    ('D13', 'Leave old generation intact on GenerationalCache.removeAll', 'GenerationalCache.swift',
     'func removeAll() {\n        self.young.removeAll()\n        self.old.removeAll()\n    }',
     'func removeAll() {\n        self.young.removeAll()\n    }',
     'listgaps::generational_cache_clear_removes_both_populated_generations'),

    # --- D14 Message history (+2 -> 6 total) ---
    ('D14', 'Exclude upper maxId boundary in MessageHistoryIndexTable.removeMessagesInRange', 'MessageHistoryIndexTable.swift',
     'var removeMessageIds: [MessageId] = []\n        self.valueBox.range(self.table, start: self.key(MessageId(peerId: peerId, namespace: namespace, id: minId)).predecessor, end: self.key(MessageId(peerId: peerId, namespace: namespace, id: maxId)).successor,',
     'var removeMessageIds: [MessageId] = []\n        self.valueBox.range(self.table, start: self.key(MessageId(peerId: peerId, namespace: namespace, id: minId)).predecessor, end: self.key(MessageId(peerId: peerId, namespace: namespace, id: maxId)),',
     'messages::group_membership_tracks_adjacency_and_atomic_rekey'),
    ('D14', 'Ignore since timestamp cutoff in RecentlyEditedMessages', 'RecentlyEditedMessages.swift',
     'if self.now() - entry.time >= self.lifetime || entry.time < since {',
     'if self.now() - entry.time >= self.lifetime {',
     'timing::injected_clock_checks_recent_record_cutoffs_eviction_and_isolation'),

    # --- D15 Utilities (+6 -> 6 total) ---
    ('D15', 'Invert comparison in generic binarySearch', 'BinarySearch.swift',
     'if (value > searchItem) {',
     'if (value < searchItem) {',
     'collections::sorted_indices_match_linear_scan_on_unique_and_duplicate_keys'),
    ('D15', 'Use <= instead of < in binaryInsertionIndex', 'BinarySearch.swift',
     'if inputArr[mid] < searchItem {',
     'if inputArr[mid] <= searchItem {',
     'collections::sorted_indices_match_linear_scan_on_unique_and_duplicate_keys'),
    ('D15', 'Invert comparison in binaryInsertionIndexReverse', 'BinarySearch.swift',
     'if inputArr[mid] > searchItem {',
     'if inputArr[mid] < searchItem {',
     'collections::sorted_indices_match_linear_scan_on_unique_and_duplicate_keys'),
    ('D15', 'Invert filter predicate in SimpleDictionary.filteredOut', 'SimpleDictionary.swift',
     'if !keysIn.contains(key) {',
     'if keysIn.contains(key) {',
     'collections::dictionary_keeps_insertion_order_and_filters_without_mutating_the_original'),
    ('D15', 'Append instead of replacing existing key in SimpleDictionary', 'SimpleDictionary.swift',
     'self.items[index] = (k, value)',
     'self.items.append((k, value))',
     'collections::dictionary_keeps_insertion_order_and_filters_without_mutating_the_original'),
    ('D15', 'Return false on match in SimpleSet.contains', 'SimpleSet.swift',
     'if currentItem == item {\n                return true\n            }',
     'if currentItem == item {\n                return false\n            }',
     'misc::locations_and_set_membership'),
]


def prepare_workspace(root):
    copy = root / 'Postbox'
    shutil.copytree(postbox / 'Sources', copy / 'Sources')
    manifest = (postbox / 'Package.swift').read_text().replace('path: "../', f'path: "{postbox.parent}/')
    (copy / 'Package.swift').write_text(manifest)
    shutil.copytree(
        suite / 'TestSupport/adapter',
        root / 'Probe/adapter',
        ignore=shutil.ignore_patterns('Phase2*.swift', 'Phase3*.swift'),
    )
    main_copy = root / 'Probe/adapter/main.swift'
    filtered_main = '\n'.join(
        line for line in main_copy.read_text().splitlines()
        if 'phase2' not in line.lower() and 'phase3' not in line.lower()
    ) + '\n'
    main_copy.write_text(filtered_main)
    shutil.copyfile(postbox / 'Tests/FixturePeers.swift', root / 'Probe/adapter/FixturePeers.swift')
    probe_manifest = (suite / 'TestSupport/Package.swift').read_text().replace('../../Postbox', '../Postbox')
    (root / 'Probe/Package.swift').write_text(
        probe_manifest.replace('../../SSignalKit', str(postbox.parent / 'SSignalKit'))
    )
    (root / 'tmp').mkdir(exist_ok=True)
    (root / 'modcache').mkdir(exist_ok=True)
    return copy


def build(root, jobs=4):
    tmp_dir = root / 'tmp'
    modcache = root / 'modcache'
    spm_cache = root / 'spm-cache'
    spm_config = root / 'spm-config'
    spm_sec = root / 'spm-sec'
    for d in (tmp_dir, modcache, spm_cache, spm_config, spm_sec):
        d.mkdir(exist_ok=True)
    env = dict(
        os.environ,
        TMPDIR=str(tmp_dir),
        CLANG_MODULE_CACHE_PATH=str(modcache),
    )
    res = subprocess.run(
        [
            'swift', 'build',
            '--disable-sandbox',
            '--build-system', 'native',
            '--cache-path', str(spm_cache),
            '--config-path', str(spm_config),
            '--security-path', str(spm_sec),
            '--package-path', str(root / 'Probe'),
            '--scratch-path', str(root / 'swift'),
            '-j', str(jobs),
            '-Xswiftc', '-enable-testing',
            '-Xswiftc', '-module-cache-path',
            '-Xswiftc', str(modcache),
        ],
        env=env,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
    )
    if res.returncode != 0:
        raise RuntimeError(f'swift build failed ({res.returncode}):\n{res.stdout[-2500:]}')
    return root / 'swift/debug/PostboxProbe'


def prepare_conformance_binary(session_root):
    rust_target = session_root / 'rust'
    prebuilt = scratch / 'postbox-conformance/rust'
    tmp_dir = session_root / 'tmp'
    tmp_dir.mkdir(exist_ok=True)
    if prebuilt.exists():
        cp_res = subprocess.run(['cp', '-cR', str(prebuilt), str(rust_target)], capture_output=True)
        if cp_res.returncode != 0:
            shutil.copytree(prebuilt, rust_target)
    env = dict(
        os.environ,
        CARGO_TARGET_DIR=str(rust_target),
        TMPDIR=str(tmp_dir),
        LLVM_PROFILE_FILE='/dev/null',
    )
    build_res = subprocess.run(
        ['cargo', 'test', '--locked', '--test', 'conformance', '--no-run', '--message-format=json'],
        cwd=suite,
        env=env,
        capture_output=True,
        text=True,
    )
    if build_res.returncode == 0:
        for line in build_res.stdout.splitlines():
            if not line.startswith('{'):
                continue
            try:
                msg = json.loads(line)
            except json.JSONDecodeError:
                continue
            if msg.get('reason') == 'compiler-artifact' and msg.get('target', {}).get('name') == 'conformance':
                exe = msg.get('executable')
                if exe and Path(exe).exists():
                    return Path(exe)
    deps_dir = rust_target / 'debug' / 'deps'
    if deps_dir.exists():
        candidates = sorted(
            [p for p in deps_dir.glob('conformance-*') if p.is_file() and os.access(p, os.X_OK) and '.' not in p.name],
            key=lambda p: p.stat().st_mtime,
            reverse=True,
        )
        if candidates:
            return candidates[0]
    raise RuntimeError(f'Failed to build or locate conformance binary:\n{build_res.stderr[-2500:]}')


def exercise(conformance_bin, probe, test, tmp_dir):
    env = dict(
        os.environ,
        POSTBOX_SWIFT=str(probe),
        POSTBOX_BACKEND='swift',
        TMPDIR=str(tmp_dir),
        LLVM_PROFILE_FILE='/dev/null',
    )
    for name in ('POSTBOX_PROFILES', 'POSTBOX_EXPORT', 'POSTBOX_STORE_GUARD'):
        env.pop(name, None)
    result = subprocess.run(
        [str(conformance_bin), '--exact', test],
        cwd=suite,
        env=env,
        capture_output=True,
        text=True,
        timeout=180,
    )
    log = result.stdout + result.stderr
    if result.returncode == 0 and '1 passed; 0 failed' in log:
        return 'passed'
    if result.returncode == 101 and '1 failed;' in log and any(
        ' expected ' in line and ' observed ' in line and str(probe) in line for line in log.splitlines()
    ):
        return 'mismatch'
    raise RuntimeError(f'Invalid test run for {test}\n{log[-2500:]}')


def partition_mutants(all_mutants, workers):
    by_file = defaultdict(list)
    for idx, entry in enumerate(all_mutants):
        by_file[entry[2]].append((idx, entry))
    # Sort file groups heaviest first so parallel workers stay balanced;
    # Postbox.swift is much larger to compile incrementally so give it extra weight.
    def group_weight(item):
        fname, entries = item
        per_compile = 4 if fname == 'Postbox.swift' else 1
        return len(entries) * per_compile

    buckets = [[] for _ in range(workers)]
    loads = [0] * workers
    for fname, entries in sorted(by_file.items(), key=group_weight, reverse=True):
        target = min(range(workers), key=lambda i: loads[i])
        buckets[target].extend(entries)
        loads[target] += group_weight((fname, entries))
    return buckets


def run_worker(worker_id, session_root, conformance_bin, baseline_tests, batch):
    root = session_root / f'worker-{worker_id}'
    root.mkdir(parents=True, exist_ok=True)
    copy = prepare_workspace(root)
    probe = build(root, jobs=4)
    tmp_dir = root / 'tmp'

    for test in baseline_tests:
        res = exercise(conformance_bin, probe, test, tmp_dir)
        if res != 'passed':
            raise RuntimeError(f'Baseline failed for {test}: {res}')

    results = []
    for idx, (domain, name, file, before, after, test) in batch:
        path = copy / 'Sources' / file
        original = path.read_text()
        if original.count(before) != 1:
            raise RuntimeError(f'Expected one mutation site in {file} for {name} (found {original.count(before)})')
        path.write_text(original.replace(before, after, 1))
        try:
            mutated_probe = build(root, jobs=4)
            outcome = exercise(conformance_bin, mutated_probe, test, tmp_dir)
        except Exception as exc:
            first_line = str(exc).splitlines()[0] if str(exc) else type(exc).__name__
            outcome = f'error: {first_line}'
            print(f'[{domain}] ERROR {name} | {file} | {test}\n{exc}', flush=True)
        finally:
            path.write_text(original)
        print(f'[{domain}] {name} | {file} | {test} | {outcome}', flush=True)
        results.append((idx, domain, name, file, test, outcome))
    return results


def write_report(results, elapsed_seconds):
    report_path.parent.mkdir(parents=True, exist_ok=True)
    by_domain = defaultdict(list)
    for idx, domain, name, file, test, outcome in sorted(results, key=lambda r: (r[1], r[0])):
        by_domain[domain].append((idx + 1, name, file, test, outcome))

    total = len(results)
    killed = sum(1 for r in results if r[5] == 'mismatch')
    survivors = total - killed
    kill_pct = (killed / total * 100.0) if total else 0.0
    now_str = datetime.now(timezone.utc).strftime('%Y-%m-%d %H:%M:%S UTC')

    lines = [
        '# PostboxRust Mutation Testing Report (Domains D01–D15)',
        '',
        f'- **Generated:** {now_str}',
        f'- **Total mutants:** {total}',
        f'- **Killed (`mismatch`):** {killed}',
        f'- **Survivors:** {survivors}',
        f'- **Kill rate:** {kill_pct:.2f}% ({killed}/{total})',
        f'- **Elapsed wall time:** {elapsed_seconds:.1f}s (3 parallel isolated SwiftPM workspaces)',
        '- **Production source integrity:** Verified via `python3 -B scripts/baseline.py` (0 production changes)',
        '',
        '## Domain Summary',
        '',
        '| Domain | Area | Mutants | Killed | Survivors | Kill Rate |',
        '|---|---|---:|---:|---:|---:|',
    ]
    for domain in sorted(DOMAIN_TITLES):
        entries = by_domain.get(domain, [])
        d_total = len(entries)
        d_killed = sum(1 for e in entries if e[4] == 'mismatch')
        d_surv = d_total - d_killed
        d_pct = (d_killed / d_total * 100.0) if d_total else 0.0
        lines.append(
            f'| {domain} | {DOMAIN_TITLES[domain]} | {d_total} | {d_killed} | {d_surv} | {d_pct:.1f}% |'
        )
    lines.append(f'| **Total** | **All 15 Domains** | **{total}** | **{killed}** | **{survivors}** | **{kill_pct:.1f}%** |')
    lines.append('')
    lines.append('## Per-Domain Mutant Results')
    lines.append('')

    for domain in sorted(DOMAIN_TITLES):
        entries = by_domain.get(domain, [])
        d_total = len(entries)
        d_killed = sum(1 for e in entries if e[4] == 'mismatch')
        lines.append(f'### {domain} — {DOMAIN_TITLES[domain]} ({d_killed}/{d_total} killed)')
        lines.append('')
        lines.append('| # | Mutant | Source File | Killing Rust Test | Result |')
        lines.append('|---:|---|---|---|---|')
        for num, name, file, test, outcome in entries:
            status = 'killed (`mismatch`)' if outcome == 'mismatch' else f'SURVIVED (`{outcome}`)'
            lines.append(f'| {num} | {name} | `{file}` | `{test}` | {status} |')
        lines.append('')

    report_path.write_text('\n'.join(lines))


def verify():
    t0 = time.monotonic()
    subprocess.run(['python3', '-B', 'scripts/baseline.py'], cwd=suite, check=True)

    # Pre-validate mutation sites before starting builds.
    for domain, name, file, before, after, test in mutants:
        assert domain in DOMAIN_TITLES, f'Unknown domain {domain}'
        path = postbox / 'Sources' / file
        original = path.read_text()
        count = original.count(before)
        if count != 1:
            raise RuntimeError(f'Expected 1 mutation site in {file} for "{name}", found {count}')

    workers = 3
    all_tests = sorted({entry[5] for entry in mutants})
    baseline_shards = [all_tests[i::workers] for i in range(workers)]
    mutant_buckets = partition_mutants(mutants, workers)

    with tempfile.TemporaryDirectory(dir=scratch) as folder:
        session_root = Path(folder)
        conformance_bin = prepare_conformance_binary(session_root)
        print(
            f'Running {len(mutants)} mutants across {len(DOMAIN_TITLES)} domains using {workers} isolated workspaces '
            f'({len(all_tests)} unique baseline tests)...',
            flush=True,
        )

        all_results = []
        with ThreadPoolExecutor(max_workers=workers) as pool:
            futures = [
                pool.submit(run_worker, wid, session_root, conformance_bin, baseline_shards[wid], mutant_buckets[wid])
                for wid in range(workers)
            ]
            for fut in as_completed(futures):
                all_results.extend(fut.result())

    elapsed = time.monotonic() - t0
    write_report(all_results, elapsed)

    print('\n=== Per-Domain Summary ===', flush=True)
    by_domain = defaultdict(list)
    for r in all_results:
        by_domain[r[1]].append(r)
    for domain in sorted(DOMAIN_TITLES):
        entries = by_domain[domain]
        killed = sum(1 for e in entries if e[5] == 'mismatch')
        print(f'{domain} ({DOMAIN_TITLES[domain]}): {killed}/{len(entries)} killed', flush=True)

    survivors = [f'{r[1]}: {r[2]}' for r in all_results if r[5] != 'mismatch']
    if survivors:
        raise SystemExit(f'Undetected changes ({len(survivors)}): {survivors}')
    print(f'\nDetected {len(mutants)} of {len(mutants)} selected changes across 15 domains in {elapsed:.1f}s')
    print(f'Report written to {report_path}')


if __name__ == '__main__':
    verify()
