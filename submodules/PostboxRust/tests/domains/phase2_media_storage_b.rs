use super::*;

fn p2mb_case(name: &str, op: Value, reads: Value) {
    let mut rows = vec![];
    push(&mut rows, name, op, reads, json!([]));
    check(rows);
}

#[test]
fn cached_peer_set_after_miss_reports_no_previous_value() {
    p2mb_case(
        "P2MB01",
        json!(["p2mediab", "cached_peer_miss_prev"]),
        json!([true, true, true, [3]]),
    );
}

#[test]
fn cached_peer_clear_memory_cache_forgets_misses() {
    p2mb_case(
        "P2MB02",
        json!(["p2mediab", "cached_peer_clear_miss"]),
        json!([true, [4]]),
    );
}

#[test]
fn cached_peer_without_caches_misses_do_not_outlive_tx() {
    p2mb_case(
        "P2MB03",
        json!(["p2mediab", "cached_peer_nocache_miss"]),
        json!([true, [5]]),
    );
}

#[test]
fn generational_cache_keeps_cached_absence_like_optional_dict() {
    p2mb_case(
        "P2MB04",
        json!(["p2mediab", "gen_cache_absence"]),
        json!([1, true, true, true, true, true]),
    );
}

#[test]
fn generational_table_unused_rows_leave_cache_and_reload() {
    p2mb_case(
        "P2MB05",
        json!(["p2mediab", "gen_table_unused_reload"]),
        json!([3, true, [101], true, 3, true, 1, [102], [103], 3]),
    );
}

#[test]
fn generational_table_write_aged_out_after_commit_reloads() {
    p2mb_case(
        "P2MB06",
        json!(["p2mediab", "gen_table_postcommit_age"]),
        json!([0, [70]]),
    );
}

#[test]
fn generational_table_remembered_miss_forgotten_on_age() {
    p2mb_case(
        "P2MB07",
        json!(["p2mediab", "gen_table_miss_age"]),
        json!([true, true, [90]]),
    );
}

#[test]
fn memory_cache_trim_cached_peer_data_limit() {
    p2mb_case(
        "P2MB08",
        json!(["p2mediab", "trim_peer_limit"]),
        json!([1024]),
    );
}

#[test]
fn memory_cache_trim_over_limit_clears_and_reloads() {
    p2mb_case(
        "P2MB09",
        json!(["p2mediab", "trim_over_limit"]),
        json!([1034, 1, 0, [100006], 1]),
    );
}

#[test]
fn memory_cache_trim_within_limit_keeps_cache() {
    p2mb_case(
        "P2MB10",
        json!(["p2mediab", "trim_within_limit"]),
        json!([true, 50]),
    );
}

#[test]
fn memory_cache_trim_preferences_clear_and_reload() {
    p2mb_case(
        "P2MB11",
        json!(["p2mediab", "trim_prefs_clear"]),
        json!([true, 3, 0, true, true, true, 3]),
    );
}

#[test]
fn memory_cache_trim_preferences_pending_writes_survive_clear() {
    p2mb_case(
        "P2MB12",
        json!(["p2mediab", "trim_prefs_pending"]),
        json!([true, true, true, true, 3]),
    );
}

#[test]
fn memory_cache_trim_preferences_clear_drops_aged_generation() {
    p2mb_case(
        "P2MB13",
        json!(["p2mediab", "trim_prefs_aged_clear"]),
        json!([true, true, 0, true, true]),
    );
}

#[test]
fn memory_cache_trim_preferences_unread_rows_age_out() {
    p2mb_case(
        "P2MB14",
        json!(["p2mediab", "trim_prefs_two_trims"]),
        json!([4, true, 4, true, true, 1, true, true, 2]),
    );
}

#[test]
fn sqlite_exists_matches_get_on_every_table_layout() {
    let row = json!([false, true, [true, true, true, false], false, true]);
    p2mb_case(
        "P2MB15",
        json!(["p2mediab", "sql_exists_layouts"]),
        json!([row, row, row, row]),
    );
}

#[test]
fn sqlite_exists_survives_repeated_interleaved_reads() {
    p2mb_case(
        "P2MB16",
        json!(["p2mediab", "sql_exists_interleaved"]),
        json!([150, 150]),
    );
}

#[test]
fn recovery_transient_result_codes_not_encryption_verdict() {
    p2mb_case(
        "P2MB17",
        json!(["p2mediab", "rec_transient_codes"]),
        json!([
            [true, true, true, true, true, true, true, true, true],
            [false, false, false, false, false, false]
        ]),
    );
}

#[test]
fn recovery_remove_database_files_derives_set_from_path() {
    p2mb_case(
        "P2MB18",
        json!(["p2mediab", "rec_remove_set"]),
        json!([false, false, false, false, true]),
    );
}

#[test]
fn recovery_failed_open_reports_system_errno() {
    p2mb_case(
        "P2MB19",
        json!(["p2mediab", "rec_open_errno"]),
        json!(["failure", 14, 21]),
    );
}

#[test]
fn recovery_non_owner_never_reencrypts_plaintext_in_place() {
    p2mb_case(
        "P2MB20",
        json!(["p2mediab", "rec_non_owner_plaintext"]),
        json!([true, true, true, [5, 5]]),
    );
}

#[test]
fn v2_reopen_keeps_consistent_partial_map() {
    p2mb_case(
        "P2MB21",
        json!(["p2mediab", "v2_reopen_consistent"]),
        json!([true, [[0, 40]]]),
    );
}

#[test]
fn v2_retry_status_returns_to_remote_after_error() {
    p2mb_case(
        "P2MB22",
        json!(["p2mediab", "v2_retry_status_live"]),
        json!([true, true, ["remote", 0]]),
    );
}

#[test]
fn v2_retry_late_status_subscriber_sees_remote() {
    p2mb_case(
        "P2MB23",
        json!(["p2mediab", "v2_retry_status_late"]),
        json!([true, [["remote", 0]]]),
    );
}

#[test]
fn filemap_read_rejects_int32_overflow_count() {
    p2mb_case(
        "P2MB24",
        json!(["p2mediab", "filemap_overflow_count"]),
        json!([true, true]),
    );
}

#[test]
fn incremental_finite_range_keeps_complete_semantics() {
    p2mb_case(
        "P2MB25",
        json!(["p2mediab", "inc_finite_range"]),
        json!([[0], [0, 8], 4, true]),
    );
}

#[test]
fn incremental_final_data_part_completes_both_modes() {
    p2mb_case(
        "P2MB26",
        json!(["p2mediab", "inc_final_completes_both"]),
        json!([4, true, [0, 4], true]),
    );
}

#[test]
fn incremental_wait_suppresses_empty_then_reports_prefix() {
    p2mb_case(
        "P2MB27",
        json!(["p2mediab", "inc_wait_suppresses_empty"]),
        json!([true, 3, false]),
    );
}

#[test]
fn request_reentry_3000_ranges_complete_without_nesting() {
    p2mb_case("P2MB28", json!(["p2mediab", "reentry_3000"]), json!([3000]));
}

#[test]
fn released_v2_context_stops_partial_range_fetch_writes() {
    p2mb_case(
        "P2MB29",
        json!(["p2mediab", "released_v2_stops_writes"]),
        json!([true, 4, true, true, 4]),
    );
}

#[test]
fn cleanup_scan_eviction_stops_once_limit_met() {
    p2mb_case(
        "P2MB30",
        json!(["p2mediab", "scan_eviction_limit"]),
        json!([["/oldest", "/older"], 600]),
    );
}

#[test]
fn cleanup_scan_visits_1300_entries_oldest_first_across_pages() {
    p2mb_case(
        "P2MB31",
        json!(["p2mediab", "scan_1300_pages"]),
        json!([1300, true]),
    );
}

#[test]
fn cleanup_scan_equal_timestamps_visited_once() {
    p2mb_case(
        "P2MB32",
        json!(["p2mediab", "scan_equal_ts"]),
        json!([["/x", "/y", "/z"], 3]),
    );
}

#[test]
fn cleanup_scan_counts_distinct_equal_size_files_separately() {
    p2mb_case(
        "P2MB33",
        json!(["p2mediab", "scan_distinct_equal_size"]),
        json!([500, 2]),
    );
}

#[test]
fn cleanup_symlink_to_device_node_scanned_without_trapping() {
    p2mb_case(
        "P2MB34",
        json!(["p2mediab", "cleanup_device_symlink"]),
        json!([10, ["disabled-cache", "normal"]]),
    );
}

#[test]
fn cleanup_touch_refreshes_mtime_after_batch_interval() {
    p2mb_case(
        "P2MB35",
        json!(["p2mediab", "cleanup_touch_batch"]),
        json!([true, true, false]),
    );
}

#[test]
fn cleanup_touch_30000_paths_flushes_within_interval() {
    p2mb_case(
        "P2MB36",
        json!(["p2mediab", "cleanup_touch_30k"]),
        json!([true, true]),
    );
}

#[test]
fn cleanup_symlink_under_limit_keeps_target_and_link() {
    p2mb_case(
        "P2MB37",
        json!(["p2mediab", "cleanup_symlink_under_limit"]),
        json!([true, true, true, true]),
    );
}

#[test]
fn cleanup_pre_epoch_file_does_not_evict_whole_cache() {
    p2mb_case(
        "P2MB38",
        json!(["p2mediab", "cleanup_pre_epoch_eviction"]),
        json!([true, false, true]),
    );
}

#[test]
fn cleanup_short_lived_files_count_towards_size_limit() {
    p2mb_case(
        "P2MB39",
        json!(["p2mediab", "cleanup_short_lived_limit"]),
        json!([true, false, false, true]),
    );
}

#[test]
fn cleanup_forever_keeps_old_cache_files_under_limit() {
    p2mb_case(
        "P2MB40",
        json!(["p2mediab", "cleanup_forever_old_kept"]),
        json!([true, true, true]),
    );
}

#[test]
fn cleanup_without_size_limit_trims_only_by_age() {
    p2mb_case(
        "P2MB41",
        json!(["p2mediab", "cleanup_no_size_limit"]),
        json!([true, true, true]),
    );
}

#[test]
fn cleanup_changing_settings_stops_running_scan() {
    p2mb_case(
        "P2MB42",
        json!(["p2mediab", "cleanup_settings_cancel"]),
        json!([1, true, true, true, true, true]),
    );
}

#[test]
fn cleanup_scans_never_overlap() {
    p2mb_case(
        "P2MB43",
        json!(["p2mediab", "cleanup_no_overlap"]),
        json!([true, true, true, true]),
    );
}

#[test]
fn cleanup_releasing_stops_running_scan() {
    p2mb_case(
        "P2MB44",
        json!(["p2mediab", "cleanup_release_cancel"]),
        json!([true, true, true]),
    );
}

#[test]
fn content_reads_decrypt_through_registry_and_plain_stays_plain() {
    p2mb_case(
        "P2MB45",
        json!(["p2mediab", "content_reads_decrypt"]),
        json!([true, true, true, true, 200000, true, true, true, true, true, false, false, true]),
    );
}

#[test]
fn content_keyless_box_never_hands_out_ciphertext() {
    p2mb_case(
        "P2MB46",
        json!(["p2mediab", "content_keyless_refuses"]),
        json!([true, true, true, true]),
    );
}

#[test]
fn content_partial_resource_data_reads_available_range() {
    p2mb_case(
        "P2MB47",
        json!(["p2mediab", "content_partial_range"]),
        json!([true, true, true]),
    );
}

#[test]
fn content_copy_item_decrypts_and_keeps_fm_semantics() {
    p2mb_case(
        "P2MB48",
        json!(["p2mediab", "content_copy_semantics"]),
        json!([true, true, true, true, false, true, true, true, true, 0, true]),
    );
}

#[test]
fn content_export_replaces_destination_atomically() {
    p2mb_case(
        "P2MB49",
        json!(["p2mediab", "content_export_atomic"]),
        json!([true, true, ["photo.jpg"], false, ["photo.jpg"]]),
    );
}

#[test]
fn content_leases_decrypt_private_files_and_remove_on_last_release() {
    p2mb_case(
        "P2MB50",
        json!(["p2mediab", "content_leases_private"]),
        json!([
            true,
            true,
            "photo.jpg",
            true,
            384,
            448,
            448,
            true,
            true,
            true,
            true,
            false,
            false,
            false,
            true
        ]),
    );
}

#[test]
fn content_dropping_last_lease_releases_it() {
    p2mb_case(
        "P2MB51",
        json!(["p2mediab", "content_lease_drop"]),
        json!([true, true, false]),
    );
}

#[test]
fn content_plain_leases_are_copies_with_sanitized_names() {
    p2mb_case(
        "P2MB52",
        json!(["p2mediab", "content_plain_lease_sanitize"]),
        json!([
            false,
            true,
            true,
            1,
            384,
            true,
            true,
            "video.mp4",
            true,
            "_hidden",
            "file",
            true,
            true
        ]),
    );
}

#[test]
fn content_lease_grace_reuse_cancels_removal_then_expires() {
    p2mb_case(
        "P2MB53",
        json!(["p2mediab", "content_lease_grace"]),
        json!([true, true, true, true, false]),
    );
}

#[test]
fn content_purge_removes_by_source_and_all_including_retained() {
    p2mb_case(
        "P2MB54",
        json!(["p2mediab", "content_lease_purge"]),
        json!([false, true, false, false, false, true, true]),
    );
}

#[test]
fn content_retained_copies_released_after_keep_alive() {
    p2mb_case(
        "P2MB55",
        json!(["p2mediab", "content_lease_retain"]),
        json!([true, false]),
    );
}

#[test]
fn content_abandoned_process_dirs_removed_live_stay() {
    p2mb_case(
        "P2MB56",
        json!(["p2mediab", "content_abandoned_dirs"]),
        json!([3, true, true, false, false, false]),
    );
}

#[test]
fn content_media_key_created_once_by_owner_when_enabled() {
    p2mb_case(
        "P2MB57",
        json!(["p2mediab", "content_media_key_creation"]),
        json!([true, true, true, 32, true, true, true, true, true, true]),
    );
}

#[test]
fn content_encrypted_file_outside_box_never_read_as_plaintext() {
    p2mb_case(
        "P2MB58",
        json!(["p2mediab", "content_outside_box"]),
        json!([true, true, true, true, true, true, false]),
    );
}

#[test]
fn content_configuring_owner_records_key_id_in_marker() {
    p2mb_case(
        "P2MB59",
        json!(["p2mediab", "content_owner_marker_key_id"]),
        json!([2, 2, 5]),
    );
}

#[test]
fn content_configuring_box_encrypts_only_when_enabled() {
    p2mb_case(
        "P2MB60",
        json!(["p2mediab", "content_configure_enabled"]),
        json!([true, true, true, false, true, true]),
    );
}

#[test]
fn content_protected_directories_encrypt_writes_and_existing() {
    p2mb_case(
        "P2MB61",
        json!(["p2mediab", "content_protected_dirs"]),
        json!([
            true, false, true, true, true, false, true, 1, true, true, true, 0, false, true, false,
            0, 0, true
        ]),
    );
}

#[test]
fn content_append_writer_encrypts_frames_and_reads_at_offsets() {
    p2mb_case(
        "P2MB62",
        json!(["p2mediab", "content_append_writer"]),
        json!([
            true,
            true,
            [0, 3000, 3017],
            true,
            true,
            73017,
            true,
            true,
            true,
            false,
            0,
            true,
            true
        ]),
    );
}

#[test]
fn content_deprecated_path_accessors_return_storage_path() {
    p2mb_case(
        "P2MB63",
        json!(["p2mediab", "content_deprecated_paths"]),
        json!([true, true, true, true]),
    );
}

#[test]
fn rotation_non_owners_open_previous_key_without_rewriting() {
    p2mb_case(
        "P2MB64",
        json!(["p2mediab", "rot_non_owners"]),
        json!([true, true, true, ["previous"], true]),
    );
}

#[test]
fn rotation_failure_at_any_step_recovers_on_next_open() {
    p2mb_case(
        "P2MB65",
        json!(["p2mediab", "rot_failure_every_step"]),
        json!([20, true]),
    );
}

#[test]
fn rotation_never_runs_while_another_connection_open() {
    p2mb_case(
        "P2MB66",
        json!(["p2mediab", "rot_blocked_by_reader"]),
        json!([
            true,
            true,
            ["previous"],
            true,
            ["migrated", ["previous"]],
            true
        ]),
    );
}

#[test]
fn rotation_probe_and_migrate_helpers_all_states() {
    p2mb_case(
        "P2MB67",
        json!(["p2mediab", "rot_probe_migrate"]),
        json!([
            ["missing"],
            ["missing"],
            false,
            ["plaintext"],
            ["plaintextKept"],
            ["plaintext"],
            ["migrated", ["plaintext"]],
            ["current"],
            true,
            ["previous"],
            ["current"],
            ["migrated", ["previous"]],
            ["alreadyCurrent"],
            true,
            ["unreadable"],
            ["unreadable"],
            true,
            true
        ]),
    );
}

#[test]
fn rotation_owner_open_straddling_concurrent_rotation() {
    p2mb_case(
        "P2MB68",
        json!(["p2mediab", "rot_owner_straddle"]),
        json!([["migrated", ["previous"]], 300]),
    );
}

#[test]
fn rotation_owner_open_waits_past_busy_timeout() {
    p2mb_case(
        "P2MB69",
        json!(["p2mediab", "rot_owner_long_hold"]),
        json!([["migrated", ["previous"]], 300]),
    );
}

#[test]
fn rotation_owner_open_file_replaced_under_handle() {
    p2mb_case(
        "P2MB70",
        json!(["p2mediab", "rot_owner_replaced_handle"]),
        json!([true, 300, true, ["current"]]),
    );
}

#[test]
fn rotation_binary_and_without_rowid_tables_survive() {
    p2mb_case(
        "P2MB71",
        json!(["p2mediab", "rot_binary_compact_tables"]),
        json!([400, ["current"]]),
    );
}

#[test]
fn rotation_empty_database_keyed_directly_without_export() {
    p2mb_case(
        "P2MB72",
        json!(["p2mediab", "rot_empty_direct"]),
        json!([[], ["current"], true, true]),
    );
}

#[test]
fn rotation_readonly_opens_rollback_mode_database() {
    p2mb_case(
        "P2MB73",
        json!(["p2mediab", "rot_readonly_rollback"]),
        json!([true, true, true]),
    );
}

#[test]
fn rotation_low_disk_space_skips_and_retries() {
    p2mb_case(
        "P2MB74",
        json!(["p2mediab", "rot_low_disk_space"]),
        json!([
            [
                true,
                ["failed", ["previous"], "lowDiskSpace"],
                true,
                ["previous"],
                true,
                ["migrated", ["previous"]],
                true
            ],
            [
                true,
                ["failed", ["plaintext"], "lowDiskSpace"],
                true,
                ["plaintext"],
                true,
                ["migrated", ["plaintext"]],
                true
            ]
        ]),
    );
}

#[test]
fn rotation_non_database_file_unreadable_then_owner_recreates() {
    p2mb_case(
        "P2MB75",
        json!(["p2mediab", "rot_garbage_file"]),
        json!([
            ["unreadable"],
            ["unreadable"],
            true,
            true,
            true,
            true,
            true,
            ["current"]
        ]),
    );
}

#[test]
fn rotation_key_probe_reports_every_key_code_without_writing() {
    p2mb_case(
        "P2MB76",
        json!(["p2mediab", "rot_probe_codes"]),
        json!([
            true,
            true,
            true,
            true,
            true,
            [true, true, true, true, true, true, true, true],
            [true, true, true, true, true, true],
            [true, true, true, true, true],
            true
        ]),
    );
}

#[test]
fn rotation_key_probe_checks_main_file_for_all_wal_sizes() {
    let row = json!([true, true, true, true, true, true, true, true, true]);
    p2mb_case(
        "P2MB77",
        json!(["p2mediab", "rot_probe_wal_sizes"]),
        json!([row, row]),
    );
}

#[test]
fn rotation_key_probes_of_quiet_database_never_wait() {
    p2mb_case(
        "P2MB78",
        json!(["p2mediab", "rot_probe_quiet_timing"]),
        json!([true, true, true, true, true, true, true, true]),
    );
}

#[test]
fn rotation_crash_torn_page_one_reads_through_wal() {
    p2mb_case(
        "P2MB79",
        json!(["p2mediab", "rot_torn_page_one"]),
        json!([true, true, true, true, true, true, true, true, true, true, 3000]),
    );
}

#[test]
fn rotation_partial_checkpoint_encrypted_reads_through_wal() {
    p2mb_case(
        "P2MB80",
        json!(["p2mediab", "rot_partial_ckpt_enc"]),
        json!([
            true,
            true,
            true,
            true,
            true,
            true,
            true,
            true,
            ["migrated", ["previous"]],
            ["current"],
            true
        ]),
    );
}

#[test]
fn rotation_partial_checkpoint_plaintext_stays_plaintext() {
    p2mb_case(
        "P2MB81",
        json!(["p2mediab", "rot_partial_ckpt_plain"]),
        json!([true, true, true, true, true, true, true, true, true]),
    );
}

#[test]
fn rotation_readonly_opens_plaintext_and_encrypted_non_forcing() {
    p2mb_case(
        "P2MB82",
        json!(["p2mediab", "rot_readonly_non_forcing"]),
        json!([true, true, ["plaintext"], true]),
    );
}

#[test]
fn rotation_reencryption_reports_progress_before_export() {
    p2mb_case(
        "P2MB83",
        json!(["p2mediab", "rot_progress_before_export"]),
        json!([["plaintext"], true, [0], ["plaintext"], true, ["current"]]),
    );
}

#[test]
fn rotation_extension_opens_never_rewrite_plaintext() {
    p2mb_case(
        "P2MB84",
        json!(["p2mediab", "rot_ext_no_rewrite_plain"]),
        json!([[true, true, ["plaintext"]], [true, true, ["plaintext"]]]),
    );
}
