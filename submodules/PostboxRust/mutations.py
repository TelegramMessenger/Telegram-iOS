import os
from pathlib import Path
import shutil
import subprocess
import tempfile

suite = Path(__file__).resolve().parent
postbox = suite.parent / 'Postbox'
scratch = suite / '.build'
scratch.mkdir(exist_ok=True)
mutants = [
    ('Restore a byte order mark even if the decoder kept it', 'Coding.swift',
     'decoded.utf8.count == data.count - 3', 'decoded.utf8.count <= data.count',
     'coding::restore_only_a_byte_order_mark_dropped_by_the_decoder'),
    ('Mark an empty loading view as showing the anchor', 'MessageHistoryView.swift',
     'self.isAnchorOnlyWhileLoading = !loadingEntries.isEmpty', 'self.isAnchorOnlyWhileLoading = true',
     'windows::missing_anchor_keeps_loading_history_empty'),
    ('Ignore a cleared pending action summary', 'PostboxTransaction.swift',
     'if !self.currentUpdatedMessageActionsSummaries.isEmpty {',
     'if self.currentUpdatedMessageActionsSummaries.values.contains(where: { $0 != 0 }) {',
     'txextra::edge_review_single_change_keeps_transaction_visible'),
    ('Skip missing legacy tag intersections', 'Postbox.swift',
     'if !self.messageCustomTagWithTagTable.entryExists(threadId: threadId, tag: tag, regularTag: regularTag.rawValue, index: index) {',
     'if self.messageCustomTagWithTagTable.entryExists(threadId: threadId, tag: tag, regularTag: regularTag.rawValue, index: index) {',
     'tags::edge_review_thread_custom_tag_repair_survives_restart'),
    ('Keep the losing lease directory', 'MediaBoxContent.swift',
     'duplicateDirectory = directory', 'duplicateDirectory = nil',
     'leasenext::cleanup_parity_competing_lease_shares_winner_until_last_release'),
    ('Publish a lease across a purge', 'MediaBoxContent.swift',
     'if self.purgeEpoch != purgeEpoch {', 'if self.purgeEpoch < purgeEpoch {',
     'leasenext::cleanup_parity_purge_during_decryption_discards_copy_and_allows_retry'),
    ('Advance the marker after an incomplete directory scan', 'MediaBoxContent.swift',
     'if usesWatermark && complete && abs(drift)', 'if usesWatermark && abs(drift)',
     'purge::cleanup_parity_directory_lookup_error_forces_retry'),
    ('Discard the existing file on failed append', 'MediaBoxContent.swift',
     'ftruncate(self.fd, end)', 'ftruncate(self.fd, 0)',
     'medialast::append_rollback_restores_plain_tail_and_empty_header_before_retry'),
    ('Leave one unread message after a stale decrement', 'ChatListIndexTable.swift',
     'updatedAbsoluteCounters.messageCount = 0', 'updatedAbsoluteCounters.messageCount = 1',
     'openedge::stale_badge_decrement_clamps_both_totals_and_preserves_archive'),
    ('Drop the thread tag filter', 'Postbox.swift',
     'return postbox.messageHistoryThreadTagsTable.indices(tag: tag, threadId: threadId, peerId: peerId, namespace: namespace, idRange: range,',
     'return postbox.messageHistoryThreadsTable.indices(threadId: threadId, peerId: peerId, namespace: namespace, idRange: range,',
     'tags::committed_range_crossed_dates_keep_thread_tag_filter'),
    ('Ignore reverse order in ID scans', 'Postbox.swift',
     'postbox.messageHistoryIndexTable.messageIdsInRange(peerId: peerId, namespace: namespace, range: range, limit: limit, fromUpperBound: fromUpperBound)',
     'postbox.messageHistoryIndexTable.messageIdsInRange(peerId: peerId, namespace: namespace, range: range, limit: limit, fromUpperBound: false)',
     'tags::committed_range_ids_ignore_dates_other_peers_and_namespaces'),
    ('Consult the seed twice', 'Postbox.swift',
     'let initial = self.seedConfiguration.initialMessageHistoryAnchor(transaction, peerId, namespace)',
     '_ = self.seedConfiguration.initialMessageHistoryAnchor(transaction, peerId, namespace)\n        let initial = self.seedConfiguration.initialMessageHistoryAnchor(transaction, peerId, namespace)',
     'index::seed_is_consulted_only_once_on_first_read'),
    ('Read the seed instead of the persisted anchor', 'Postbox.swift',
     'let read = self.seedConfiguration.storedMessageHistoryAnchor(transaction, peerId, namespace, anchor)',
     'let read = self.seedConfiguration.initialMessageHistoryAnchor(transaction, peerId, namespace)',
     'index::seed_is_not_reconsulted_when_reopening_both_anchor_kinds'),
    ('Lose the counter change signal', 'Postbox.swift',
     'return self.postbox?.messageCountersIndex.changes.changed(key, since: mark) ?? false',
     'return false',
     'counters::counter_parity_hole_versions'),
    ('Skip membership refresh after a media update', 'MessageHistoryTable.swift',
     'self.counterUpdate(message.id, kinds: kinds, previousKinds: previousKinds, previousThreadId: message.threadId, threadId: message.threadId, keys: counterKeys)',
     '_ = previousKinds',
     'counters::counter_parity_poll_media_update_removes_membership_without_message_edit'),
    ('Forget a numeric anchor on disk', 'MessageHistoryAnchorTable.swift',
     'var kind: Int8 = 1', 'var kind: Int8 = 0',
     'holegaps::anchor_round_trip_distinguishes_unknown_from_explicitly_incomplete'),
    ('Drop a pending unread count', 'MessageHistoryReadStateTable.swift',
     'sharedBuffer.write(&maxKnownId, offset: 0, length: 4)',
     'sharedBuffer.write(&maxKnownId, offset: 0, length: 4)\n                                count = 0',
     'countaudit::read_state_eviction_before_flush_removes_the_persisted_row_after_two_ages'),
    ('Report the old database as already current', 'SqliteValueBoxReencryption.swift',
     'state = candidateState', 'state = candidateState == .previous ? .current : candidateState',
     'recovery::rotation_snapshots_encrypted_with_committed_wal'),
    ('Report completion before export', 'SqliteValueBox.swift',
     'upgradeProgress(0.0)', 'upgradeProgress(1.0)',
     'recovery::rotation_parity_owner_recovers_at_every_phase'),
    ('Treat disk full as permanent', 'SqliteValueBox.swift',
     'SQLITE_PROTOCOL, SQLITE_NOMEM, SQLITE_FULL, SQLITE_INTERRUPT',
     'SQLITE_PROTOCOL, SQLITE_NOMEM, SQLITE_INTERRUPT',
     'recovery::value_box_recovery_classifies_sqlite_results_and_scopes_file_removal'),
    ('Classify an empty database as busy', 'SqliteValueBoxReencryption.swift',
     'state: .unavailable(SQLITE_EMPTY)', 'state: .unavailable(SQLITE_BUSY)',
     'recovery::value_box_recovery_marks_wal_only_unavailable_and_detects_replaced_handles'),
    ('Ignore a changed forwarding signature', 'Message.swift',
     'if lhs.authorSignature != rhs.authorSignature {', 'if false {',
     'groups::each_forward_field_participates_in_equality'),
    ('Ignore a changed forwarding source ID', 'Message.swift',
     'if lhs.sourceMessageId != rhs.sourceMessageId {', 'if false {',
     'groups::each_forward_field_participates_in_equality'),
    ('Omit preference notifications', 'PreferencesTable.swift',
     'operations.append(.update(key, value))', '_ = operations.count',
     'preferences_commit_events_and_reopen'),
    ('Retain a deleted preference', 'PreferencesTable.swift',
     'self.valueBox.remove(self.table, key: key, secure: false)', 'continue',
     'preferences_commit_events_and_reopen'),
    ('Forget recently deleted IDs', 'MessageHistoryTable.swift',
     'return self.recentlyDeletedMessages.contains(id, matchesGlobalId: matchesGlobalId)', 'return false',
     'messages::delete_ranges_cover_gaps_but_recent_deletions_are_ephemeral'),
    ('Skip the unread reindex marker', 'PostboxUpgrade_24to25.swift',
     'shouldReindexUnreadCountsKey.setInt8(0, value: 8)', 'shouldReindexUnreadCountsKey.setInt8(0, value: 9)',
     'upgrades::historical_chat_list_index_upgrade_preserves_pins_timestamps_and_groups'),
    ('Write the wrong migration version', 'PostboxUpgrade_24to25.swift',
     'metadataTable.setUserVersion(25)', 'metadataTable.setUserVersion(24)',
     'upgrades::historical_chat_list_index_upgrade_preserves_pins_timestamps_and_groups'),
    ('Write a different nil tag', 'Coding.swift',
     'var type: Int8 = ValueType.Nil.rawValue', 'var type: Int8 = ValueType.Int32.rawValue',
     'exact_coding_bytes_and_independent_decoding'),
]

def build(root):
    subprocess.run(['swift', 'build', '--build-system', 'native', '--package-path', root/'Probe',
                    '--scratch-path', root/'swift', '-j', '6', '-Xswiftc', '-enable-testing'], check=True)
    return root/'swift/debug/PostboxProbe'

def exercise(probe, test):
    env = dict(os.environ, POSTBOX_SWIFT=str(probe), POSTBOX_BACKEND='swift',
               CARGO_TARGET_DIR=str(scratch/'postbox-conformance/rust'), LLVM_PROFILE_FILE='/dev/null')
    for name in ('POSTBOX_PROFILES', 'POSTBOX_EXPORT', 'POSTBOX_STORE_GUARD'):
        env.pop(name, None)
    result = subprocess.run(['cargo', 'test', '--locked', '--test', 'conformance', '--', '--exact', test],
                            cwd=suite, env=env, capture_output=True, text=True, timeout=180)
    log = result.stdout + result.stderr
    if result.returncode == 0 and '1 passed; 0 failed' in log:
        return 'passed'
    if result.returncode == 101 and '1 failed;' in log and any(
            ' expected ' in line and ' observed ' in line and str(probe) in line for line in log.splitlines()):
        return 'mismatch'
    raise RuntimeError(f'Invalid test run for {test}\\n{log[-2500:]}')

def verify():
    subprocess.run(['python3', 'baseline.py'], cwd=suite, check=True)
    with tempfile.TemporaryDirectory(dir=scratch) as folder:
        root = Path(folder)
        copy = root/'Postbox'
        shutil.copytree(postbox/'Sources', copy/'Sources')
        manifest = (postbox/'Package.swift').read_text().replace('path: "../', f'path: "{postbox.parent}/')
        (copy/'Package.swift').write_text(manifest)
        shutil.copytree(suite/'TestSupport/adapter', root/'Probe/adapter')
        shutil.copyfile(postbox/'Tests/FixturePeers.swift', root/'Probe/adapter/FixturePeers.swift')
        probe_manifest = (suite/'TestSupport/Package.swift').read_text().replace('../../Postbox', '../Postbox')
        (root/'Probe/Package.swift').write_text(probe_manifest.replace('../../SSignalKit', str(postbox.parent/'SSignalKit')))
        probe = build(root)
        for test in sorted({case[-1] for case in mutants}):
            if exercise(probe, test) != 'passed':
                raise RuntimeError(f'Baseline failed for {test}')
        survivors = []
        for name, file, before, after, test in mutants:
            path = copy/'Sources'/file
            original = path.read_text()
            if original.count(before) != 1:
                raise RuntimeError(f'Expected one mutation site in {file} for {name}')
            path.write_text(original.replace(before, after))
            try:
                result = exercise(build(root), test)
            finally:
                path.write_text(original)
            if result == 'passed':
                survivors.append(name)
            print(f'{name} | {test} | {result}', flush=True)
        if survivors:
            raise SystemExit(f'Undetected changes: {survivors}')
        print(f'Detected {len(mutants)} of {len(mutants)} selected changes')

if __name__ == '__main__':
    verify()
