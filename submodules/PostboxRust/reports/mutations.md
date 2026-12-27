# PostboxRust Mutation Testing Report (Domains D01–D15)

- **Generated:** 2026-12-27 22:49:59 UTC
- **Total mutants:** 90
- **Killed (`mismatch`):** 90
- **Survivors:** 0
- **Kill rate:** 100.00% (90/90)
- **Elapsed wall time:** 1265.4s (3 parallel isolated SwiftPM workspaces)
- **Production source integrity:** Verified via `python3 -B scripts/baseline.py` (0 production changes)

## Domain Summary

| Domain | Area | Mutants | Killed | Survivors | Kill Rate |
|---|---|---:|---:|---:|---:|
| D01 | Serialization | 6 | 6 | 0 | 100.0% |
| D02 | Storage & recovery | 6 | 6 | 0 | 100.0% |
| D03 | Schema migrations | 6 | 6 | 0 | 100.0% |
| D04 | Transactions | 6 | 6 | 0 | 100.0% |
| D05 | Holes & anchors | 6 | 6 | 0 | 100.0% |
| D06 | Tags & indexes | 6 | 6 | 0 | 100.0% |
| D07 | Read state & counters | 6 | 6 | 0 | 100.0% |
| D08 | Chat list | 6 | 6 | 0 | 100.0% |
| D09 | Queues | 6 | 6 | 0 | 100.0% |
| D10 | Peers | 6 | 6 | 0 | 100.0% |
| D11 | Media & files | 6 | 6 | 0 | 100.0% |
| D12 | Stories | 6 | 6 | 0 | 100.0% |
| D13 | Lists & cache | 6 | 6 | 0 | 100.0% |
| D14 | Message history | 6 | 6 | 0 | 100.0% |
| D15 | Utilities | 6 | 6 | 0 | 100.0% |
| **Total** | **All 15 Domains** | **90** | **90** | **0** | **100.0%** |

## Per-Domain Mutant Results

### D01 — Serialization (6/6 killed)

| # | Mutant | Source File | Killing Rust Test | Result |
|---:|---|---|---|---|
| 28 | Write a different nil tag | `Coding.swift` | `exact_coding_bytes_and_independent_decoding` | killed (`mismatch`) |
| 29 | Encode Int32 in big-endian byte order | `Coding.swift` | `exact_coding_bytes_and_independent_decoding` | killed (`mismatch`) |
| 30 | Write Int32 tag for Int64 values | `Coding.swift` | `coding::scalar_bits_utf8_and_binary_views` | killed (`mismatch`) |
| 31 | Write zero length for UTF-8 strings | `Coding.swift` | `exact_coding_bytes_and_independent_decoding` | killed (`mismatch`) |
| 32 | Zero out encoded object type hash | `Coding.swift` | `coding::object_headers_custom_decoders_and_dictionaries` | killed (`mismatch`) |
| 33 | Return zero instead of keyNotFound in adapted Int64 decoding | `Utils/Decoder/AdaptedPostboxKeyedDecodingContainer.swift` | `codegaps::adapted_keyed_decoder_reports_required_field_and_wire_type_errors` | killed (`mismatch`) |

### D02 — Storage & recovery (6/6 killed)

| # | Mutant | Source File | Killing Rust Test | Result |
|---:|---|---|---|---|
| 17 | Report the old database as already current | `SqliteValueBoxReencryption.swift` | `recovery::rotation_snapshots_encrypted_with_committed_wal` | killed (`mismatch`) |
| 18 | Report completion before export | `SqliteValueBox.swift` | `recovery::rotation_parity_owner_recovers_at_every_phase` | killed (`mismatch`) |
| 19 | Treat disk full as permanent | `SqliteValueBox.swift` | `recovery::value_box_recovery_classifies_sqlite_results_and_scopes_file_removal` | killed (`mismatch`) |
| 20 | Classify an empty database as busy | `SqliteValueBoxReencryption.swift` | `recovery::value_box_recovery_marks_wal_only_unavailable_and_detects_replaced_handles` | killed (`mismatch`) |
| 34 | Invert key-exists check in SqliteValueBox | `SqliteValueBox.swift` | `storage::value_box_mutations_and_committed_table_lifecycle` | killed (`mismatch`) |
| 35 | Scan descending value range in ascending order | `SqliteValueBox.swift` | `storage::value_box_binary_ranges_in_both_layouts` | killed (`mismatch`) |

### D03 — Schema migrations (6/6 killed)

| # | Mutant | Source File | Killing Rust Test | Result |
|---:|---|---|---|---|
| 26 | Skip the unread reindex marker | `PostboxUpgrade_24to25.swift` | `upgrades::historical_chat_list_index_upgrade_preserves_pins_timestamps_and_groups` | killed (`mismatch`) |
| 27 | Write the wrong migration version | `PostboxUpgrade_24to25.swift` | `upgrades::historical_chat_list_index_upgrade_preserves_pins_timestamps_and_groups` | killed (`mismatch`) |
| 36 | Clear notification settings flag in 13->14 upgrade | `PostboxUpgrade_13to14.swift` | `upgrades::historical_upgrades_reset_operation_logs_and_wrap_notification_settings` | killed (`mismatch`) |
| 37 | Write nonzero read-state flags in 17->18 upgrade | `PostboxUpgrade_17to18.swift` | `upgrades::historical_upgrades_extend_read_states_and_clear_stale_global_ids` | killed (`mismatch`) |
| 38 | Skip timestamp and namespace swap in 22->23 upgrade | `PostboxUpgrade_22to23.swift` | `upgrades::historical_upgrades_rekey_messages_and_schedule_unread_reindex` | killed (`mismatch`) |
| 39 | Skip unread reindex marker in 23->24 upgrade | `PostboxUpgrade_23to24.swift` | `upgrades::historical_upgrades_rekey_messages_and_schedule_unread_reindex` | killed (`mismatch`) |

### D04 — Transactions (6/6 killed)

| # | Mutant | Source File | Killing Rust Test | Result |
|---:|---|---|---|---|
| 2 | Ignore a cleared pending action summary | `PostboxTransaction.swift` | `txextra::edge_review_single_change_keeps_transaction_visible` | killed (`mismatch`) |
| 23 | Omit preference notifications | `PreferencesTable.swift` | `preferences_commit_events_and_reopen` | killed (`mismatch`) |
| 24 | Retain a deleted preference | `PreferencesTable.swift` | `preferences_commit_events_and_reopen` | killed (`mismatch`) |
| 40 | Reverse afterCommit callback execution order | `Postbox.swift` | `callback_order` | killed (`mismatch`) |
| 41 | Ignore updated notice keys during view replay | `MutableLocalNoticeEntryView.swift` | `external::combined_preferences_and_notices_deliver_local_writes_until_disposed` | killed (`mismatch`) |
| 42 | Report transaction with updated preferences as empty | `PostboxTransaction.swift` | `preferences_commit_events_and_reopen` | killed (`mismatch`) |

### D05 — Holes & anchors (6/6 killed)

| # | Mutant | Source File | Killing Rust Test | Result |
|---:|---|---|---|---|
| 11 | Consult the seed twice | `Postbox.swift` | `index::seed_is_consulted_only_once_on_first_read` | killed (`mismatch`) |
| 12 | Read the seed instead of the persisted anchor | `Postbox.swift` | `index::seed_is_not_reconsulted_when_reopening_both_anchor_kinds` | killed (`mismatch`) |
| 15 | Forget a numeric anchor on disk | `MessageHistoryAnchorTable.swift` | `holegaps::anchor_round_trip_distinguishes_unknown_from_explicitly_incomplete` | killed (`mismatch`) |
| 43 | Clip hole lower bound at 2 instead of 1 | `MessageHistoryHoleIndexTable.swift` | `holes::hole_ranges_merge_clip_split_and_keep_thread_containment_semantics` | killed (`mismatch`) |
| 44 | Skip hole subtraction when closing a partial range | `MessageHistoryHoleIndexTable.swift` | `holes::hole_ranges_merge_clip_split_and_keep_thread_containment_semantics` | killed (`mismatch`) |
| 45 | Omit matched hole range in containing lookup | `MessageHistoryHoleIndexTable.swift` | `holes::hole_ranges_merge_clip_split_and_keep_thread_containment_semantics` | killed (`mismatch`) |

### D06 — Tags & indexes (6/6 killed)

| # | Mutant | Source File | Killing Rust Test | Result |
|---:|---|---|---|---|
| 3 | Skip missing legacy tag intersections | `Postbox.swift` | `tags::edge_review_thread_custom_tag_repair_survives_restart` | killed (`mismatch`) |
| 9 | Drop the thread tag filter | `Postbox.swift` | `tags::committed_range_crossed_dates_keep_thread_tag_filter` | killed (`mismatch`) |
| 10 | Ignore reverse order in ID scans | `Postbox.swift` | `tags::committed_range_ids_ignore_dates_other_peers_and_namespaces` | killed (`mismatch`) |
| 46 | Insert global tag message even when upper entry is a hole | `GlobalMessageHistoryTagsTable.swift` | `global::global_hole_replacement_and_pending_timestamp_moves` | killed (`mismatch`) |
| 47 | Exclude maxId boundary from tag summary validity range | `MessageHistoryTagsSummaryTable.swift` | `tags::summary_validity_range_suppresses_backfill_but_counts_retags` | killed (`mismatch`) |
| 48 | Skip removing entry in reverse index references | `ReverseIndexReferenceTable.swift` | `taglast::reverse_reference_cache_and_namespace_prefix_survive_reopen` | killed (`mismatch`) |

### D07 — Read state & counters (6/6 killed)

| # | Mutant | Source File | Killing Rust Test | Result |
|---:|---|---|---|---|
| 8 | Leave one unread message after a stale decrement | `ChatListIndexTable.swift` | `openedge::stale_badge_decrement_clamps_both_totals_and_preserves_archive` | killed (`mismatch`) |
| 13 | Lose the counter change signal | `Postbox.swift` | `counters::counter_parity_hole_versions` | killed (`mismatch`) |
| 16 | Drop a pending unread count | `MessageHistoryReadStateTable.swift` | `countaudit::read_state_eviction_before_flush_removes_the_persisted_row_after_two_ages` | killed (`mismatch`) |
| 49 | Ignore markedUnread in index-based PeerReadState.isUnread | `PeerReadState.swift` | `badgegaps::peer_read_equality_ignores_order_and_requires_matching_namespaces` | killed (`mismatch`) |
| 50 | Ignore handleThreads flag in UnreadMessageCountsView | `UnreadMessageCountsView.swift` | `unread::forum_topic_counts_replay_and_switch_to_peer_state` | killed (`mismatch`) |
| 51 | Drop thenSync flag in synchronize read state lookup | `MessageHistorySynchronizeReadStateTable.swift` | `unread::interactive_reads_cross_namespaces_and_reconcile_stale_totals` | killed (`mismatch`) |

### D08 — Chat list (6/6 killed)

| # | Mutant | Source File | Killing Rust Test | Result |
|---:|---|---|---|---|
| 1 | Hide failed sends when rendering a fresh chat list | `ChatListViewState.swift` | `chataudit::fresh_chat_list_retains_earlier_failure_until_failed_row_is_removed` | killed (`mismatch`) |
| 52 | Invert chat list pinning index key ordering | `ChatListTable.swift` | `chats::filtered_view_readds_main_pin_as_ordinary_chat_without_duplicates` | killed (`mismatch`) |
| 53 | Drop minTimestamp when changing chat list groupId | `PeerChatListInclusion.swift` | `chatgaps::chatgaps_chat_inclusion_moves_preserve_independent_fields` | killed (`mismatch`) |
| 54 | Retain pinning index when clearing chat list pin | `PeerChatListInclusion.swift` | `chatgaps::chatgaps_chat_inclusion_moves_preserve_independent_fields` | killed (`mismatch`) |
| 55 | Ignore minTimestamp floor in chat list includedIndex | `ChatListIndexTable.swift` | `chats::inclusion_floors_and_empty_pins_survive_message_deletion` | killed (`mismatch`) |
| 56 | Exclude empty pinned chats from chat list includedIndex | `ChatListIndexTable.swift` | `chats::inclusion_floors_and_empty_pins_survive_message_deletion` | killed (`mismatch`) |

### D09 — Queues (6/6 killed)

| # | Mutant | Source File | Killing Rust Test | Result |
|---:|---|---|---|---|
| 57 | Skip pending action summary increment on add | `PendingMessageActionsTable.swift` | `ops::pending_actions_replay_count_and_message_deletion` | killed (`mismatch`) |
| 58 | Skip removing pending actions when message is deleted | `PendingMessageActionsTable.swift` | `ops::pending_actions_replay_count_and_message_deletion` | killed (`mismatch`) |
| 59 | Omit merged index registration on operation log append | `PeerOperationLogTable.swift` | `ops::operation_log_indices_ranges_and_live_merged_windows` | killed (`mismatch`) |
| 60 | Skip merged index cleanup when removing operation log entry | `PeerOperationLogTable.swift` | `ops::operation_log_indices_ranges_and_live_merged_windows` | killed (`mismatch`) |
| 61 | Skip removing unsent message entry from disk | `MessageHistoryUnsentTable.swift` | `ops::unsent_and_failed_queues_follow_message_state_across_reopen` | killed (`mismatch`) |
| 62 | Always return false from failed message peer containment check | `MessageHistoryFailedTable.swift` | `queuegaps::queuegaps_pending_refresh_is_silent_and_failed_membership_is_peer_scoped` | killed (`mismatch`) |

### D10 — Peers (6/6 killed)

| # | Mutant | Source File | Killing Rust Test | Result |
|---:|---|---|---|---|
| 63 | Skip persisting peer updates before commit | `PeerTable.swift` | `peers::peer_storage_and_reverse_association_views` | killed (`mismatch`) |
| 64 | Skip removing old reverse association when peer reassigns | `PeerTable.swift` | `peers::peer_storage_and_reverse_association_views` | killed (`mismatch`) |
| 65 | Skip caching updated peer data on CachedPeerDataTable.set | `CachedPeerDataTable.swift` | `peeraudit::cached_peer_write_replaces_repeated_misses_before_and_after_commit` | killed (`mismatch`) |
| 66 | Skip removing deleted contacts from disk | `ContactTable.swift` | `peers::contacts_membership_search_and_projection` | killed (`mismatch`) |
| 67 | Prefer current over pending in effective peer notification settings | `PeerNotificationSettingsTable.swift` | `peers::notification_settings_pending_precedence_and_behavior_index` | killed (`mismatch`) |
| 68 | Skip persisting reverse associated peer links | `ReverseAssociatedPeerTable.swift` | `peers::peer_storage_and_reverse_association_views` | killed (`mismatch`) |

### D11 — Media & files (6/6 killed)

| # | Mutant | Source File | Killing Rust Test | Result |
|---:|---|---|---|---|
| 4 | Keep the losing lease directory | `MediaBoxContent.swift` | `leasenext::cleanup_parity_competing_lease_shares_winner_until_last_release` | killed (`mismatch`) |
| 5 | Publish a lease across a purge | `MediaBoxContent.swift` | `leasenext::cleanup_parity_purge_during_decryption_discards_copy_and_allows_retry` | killed (`mismatch`) |
| 6 | Advance the marker after an incomplete directory scan | `MediaBoxContent.swift` | `purge::cleanup_parity_directory_lookup_error_forces_retry` | killed (`mismatch`) |
| 7 | Discard the existing file on failed append | `MediaBoxContent.swift` | `medialast::append_rollback_restores_plain_tail_and_empty_header_before_retry` | killed (`mismatch`) |
| 69 | Skip migration watermark MAC verification in MediaBoxFileCipher | `MediaBoxFileCipher.swift` | `filegaps::migration_checkpoints_observe_key_kind_version_and_valid_time` | killed (`mismatch`) |
| 70 | Ignore early stop signal in TempScanDatabase.topByAccessTime | `TimeBasedCleanup.swift` | `files::cleanup_observes_cutoff_recursion_link_identity_cancellation_and_early_stop` | killed (`mismatch`) |

### D12 — Stories (6/6 killed)

| # | Mutant | Source File | Killing Rust Test | Result |
|---:|---|---|---|---|
| 71 | Exclude boundary timestamp from expired story IDs | `StoryItemsTable.swift` | `stories::indexed_stories_and_individual_payloads_survive_replacement_and_reopen` | killed (`mismatch`) |
| 72 | Pick maximum instead of minimum story expiration timestamp | `StoryItemsTable.swift` | `stories::indexed_stories_and_individual_payloads_survive_replacement_and_reopen` | killed (`mismatch`) |
| 73 | Count story equal to maxSeenId as unseen in stats | `StoryItemsTable.swift` | `stories::indexed_stories_and_individual_payloads_survive_replacement_and_reopen` | killed (`mismatch`) |
| 74 | Accept unsupported version header in StoredStoryPeerState | `StoryStatesTable.swift` | `storygaps::stored_story_state_bytes_and_safe_rejection_of_unsupported_headers` | killed (`mismatch`) |
| 75 | Drop peer story state replay updates in StoryStatesView | `StoryStatesView.swift` | `stories::story_state_and_subscription_namespaces_observe_independent_changes` | killed (`mismatch`) |
| 76 | Skip removing stale peers on story subscriptions replaceAll | `StorySubscriptionsTable.swift` | `stories::story_state_and_subscription_namespaces_observe_independent_changes` | killed (`mismatch`) |

### D13 — Lists & cache (6/6 killed)

| # | Mutant | Source File | Killing Rust Test | Result |
|---:|---|---|---|---|
| 77 | Skip tail eviction when ordered item list exceeds cap | `OrderedItemListTable.swift` | `lists::ordered_lists_promote_evict_replace_and_publish` | killed (`mismatch`) |
| 78 | Skip writing updated ordered list item contents | `OrderedItemListTable.swift` | `lists::ordered_lists_promote_evict_replace_and_publish` | killed (`mismatch`) |
| 79 | Skip removing entry in ItemCacheTable | `ItemCacheTable.swift` | `lists::cache_values_are_namespaced_and_cached_views_replay_key_writes` | killed (`mismatch`) |
| 80 | Skip clearing collection range in ItemCacheTable | `ItemCacheTable.swift` | `listgaps::cache_clear_keeps_other_signed_collection_ids_after_reopen` | killed (`mismatch`) |
| 81 | Do not promote old entry to young on GenerationalCache read | `GenerationalCache.swift` | `listgaps::generational_cache_promotes_a_read_key_for_ten_generations` | killed (`mismatch`) |
| 82 | Leave old generation intact on GenerationalCache.removeAll | `GenerationalCache.swift` | `listgaps::generational_cache_clear_removes_both_populated_generations` | killed (`mismatch`) |

### D14 — Message history (6/6 killed)

| # | Mutant | Source File | Killing Rust Test | Result |
|---:|---|---|---|---|
| 14 | Skip membership refresh after a media update | `MessageHistoryTable.swift` | `counters::counter_parity_poll_media_update_removes_membership_without_message_edit` | killed (`mismatch`) |
| 21 | Ignore a changed forwarding signature | `Message.swift` | `groups::each_forward_field_participates_in_equality` | killed (`mismatch`) |
| 22 | Ignore a changed forwarding source ID | `Message.swift` | `groups::each_forward_field_participates_in_equality` | killed (`mismatch`) |
| 25 | Forget recently deleted IDs | `MessageHistoryTable.swift` | `messages::delete_ranges_cover_gaps_but_recent_deletions_are_ephemeral` | killed (`mismatch`) |
| 83 | Exclude upper maxId boundary in MessageHistoryIndexTable.removeMessagesInRange | `MessageHistoryIndexTable.swift` | `messages::group_membership_tracks_adjacency_and_atomic_rekey` | killed (`mismatch`) |
| 84 | Ignore since timestamp cutoff in RecentlyEditedMessages | `RecentlyEditedMessages.swift` | `timing::injected_clock_checks_recent_record_cutoffs_eviction_and_isolation` | killed (`mismatch`) |

### D15 — Utilities (6/6 killed)

| # | Mutant | Source File | Killing Rust Test | Result |
|---:|---|---|---|---|
| 85 | Invert comparison in generic binarySearch | `BinarySearch.swift` | `collections::sorted_indices_match_linear_scan_on_unique_and_duplicate_keys` | killed (`mismatch`) |
| 86 | Use <= instead of < in binaryInsertionIndex | `BinarySearch.swift` | `collections::sorted_indices_match_linear_scan_on_unique_and_duplicate_keys` | killed (`mismatch`) |
| 87 | Invert comparison in binaryInsertionIndexReverse | `BinarySearch.swift` | `collections::sorted_indices_match_linear_scan_on_unique_and_duplicate_keys` | killed (`mismatch`) |
| 88 | Invert filter predicate in SimpleDictionary.filteredOut | `SimpleDictionary.swift` | `collections::dictionary_keeps_insertion_order_and_filters_without_mutating_the_original` | killed (`mismatch`) |
| 89 | Append instead of replacing existing key in SimpleDictionary | `SimpleDictionary.swift` | `collections::dictionary_keeps_insertion_order_and_filters_without_mutating_the_original` | killed (`mismatch`) |
| 90 | Return false on match in SimpleSet.contains | `SimpleSet.swift` | `misc::locations_and_set_membership` | killed (`mismatch`) |
