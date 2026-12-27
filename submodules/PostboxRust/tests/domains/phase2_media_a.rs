use super::*;

fn p2a_case(id: &str, op: &str, reads: Value) {
    let mut rows = vec![];
    push(&mut rows, id, json!(["p2mediaa", op]), reads, json!([]));
    check(rows);
}

#[test]
fn v2_moved_temp_file_completes_range_request() {
    p2a_case("P2A01", "v2_moved_temp_file", json!(["completed", true]));
}

#[test]
fn v2_moved_file_completes_range_status_and_sets_local() {
    p2a_case(
        "P2A02",
        "v2_moved_range_status_local",
        json!([true, [[0, 20]], "local"]),
    );
}

#[test]
fn v2_moved_file_trailing_size_update_does_not_recreate_meta() {
    p2a_case(
        "P2A03",
        "v2_moved_trailing_size_no_meta",
        json!(["completed", true, false]),
    );
}

#[test]
fn v2_failed_move_reports_error_without_full_file() {
    p2a_case("P2A04", "v2_failed_move_error", json!(["failed", false]));
}

#[test]
fn stale_empty_partial_next_to_complete_keeps_complete_and_size() {
    p2a_case(
        "P2A05",
        "stale_empty_next_to_complete",
        json!([1, true, 100, false, false]),
    );
}

#[test]
fn stale_many_leftovers_300_paired_removed_across_batches() {
    p2a_case("P2A06", "stale_many_leftovers", json!([300, 0, 0]));
}

#[test]
fn stale_sweep_yields_data_queue_between_batches() {
    p2a_case(
        "P2A07",
        "stale_sweep_yields_between_batches",
        json!([true, 2000, true, true, 0]),
    );
}

#[test]
fn stale_recent_empty_partial_and_meta_kept() {
    p2a_case("P2A08", "stale_recent_empty_kept", json!([0, true, true]));
}

#[test]
fn stale_old_partial_with_data_and_meta_kept() {
    p2a_case("P2A09", "stale_old_with_data_kept", json!([0, true, true]));
}

#[test]
fn stale_active_download_kept_then_removed_after_cancel() {
    p2a_case(
        "P2A10",
        "stale_active_download_cancel",
        json!([true, 0, true, true, 1, false, false]),
    );
}

#[test]
fn stale_symlinks_target_and_directories_named_partial_kept() {
    p2a_case(
        "P2A11",
        "stale_symlinks_dirs_kept",
        json!([0, true, true, true]),
    );
}

#[test]
fn stale_removed_leftover_downloads_again_fresh_meta() {
    p2a_case("P2A12", "stale_removed_downloads_again", json!([1, true]));
}

#[test]
fn suspend_resume_does_not_revive_prior_queued_work() {
    p2a_case(
        "P2A13",
        "susp_resume_no_revive",
        json!([false, false, "authorized", "fresh"]),
    );
}

#[test]
fn suspend_unrelated_resources_continue_writing_and_copying() {
    p2a_case(
        "P2A14",
        "susp_unrelated_write_copy",
        json!(["ordinary", "ordinary-cache", false]),
    );
}

#[test]
fn suspend_async_representation_cannot_recreate_partial_after_lock() {
    p2a_case(
        "P2A15",
        "susp_async_repr_no_partial",
        json!([true, false, false]),
    );
}

#[test]
fn suspend_drops_queued_representation_result_before_cancel() {
    p2a_case("P2A16", "susp_drops_queued_repr", json!([false, false]));
}

#[test]
fn suspend_custom_representation_cannot_write_old_generation() {
    p2a_case("P2A17", "susp_custom_repr_old_gen", json!([false, false]));
}

#[test]
fn suspend_queued_temporary_representation_discarded_before_rename() {
    p2a_case(
        "P2A18",
        "susp_queued_temp_repr_discarded",
        json!([false, false]),
    );
}

#[test]
fn suspend_one_resource_does_not_cancel_another_representation() {
    p2a_case(
        "P2A19",
        "susp_one_no_cancel_other_repr",
        json!([false, "ordinary"]),
    );
}

#[test]
fn suspend_new_fetch_blocked_while_suspended_restarts_after_resume() {
    p2a_case(
        "P2A20",
        "susp_new_fetch_restart",
        json!([true, 0, 1, "new"]),
    );
}

#[test]
fn suspend_waits_for_active_write_before_returning() {
    p2a_case(
        "P2A21",
        "susp_waits_active_write",
        json!([true, true, true, false, false, true, 0]),
    );
}

#[test]
fn suspend_unrelated_resource_does_not_wait_behind_slow_write() {
    p2a_case("P2A22", "susp_unrelated_no_wait_slow", json!([true, true]));
}

#[test]
fn suspend_from_inside_own_write_does_not_deadlock() {
    p2a_case(
        "P2A23",
        "susp_inside_own_write_no_deadlock",
        json!([true, true]),
    );
}

#[test]
fn suspend_completed_resource_path_does_not_link_suspended() {
    p2a_case(
        "P2A24",
        "susp_completed_path_no_link",
        json!([true, false, true, "ordinary"]),
    );
}

#[test]
fn suspend_resource_data_does_not_link_suspended() {
    p2a_case(
        "P2A25",
        "susp_resource_data_no_link",
        json!([true, 0, false]),
    );
}

#[test]
fn suspend_purge_removes_tracked_files_without_scanning() {
    p2a_case(
        "P2A26",
        "susp_purge_tracked_no_scan",
        json!([8, 8, 0, 8, false]),
    );
}

#[test]
fn suspend_scanning_purge_removes_untracked_leftovers() {
    p2a_case("P2A27", "susp_purge_scan_untracked", json!([8, 8, 0, 8]));
}

#[test]
fn suspend_restore_decision_rematerializes_pending_purge() {
    p2a_case(
        "P2A28",
        "susp_restore_pending_purge",
        json!([true, false, "voice"]),
    );
}

#[test]
fn suspend_first_phase_removes_tracked_links_and_reprs_before_scan() {
    p2a_case("P2A29", "susp_first_phase_before_scan", json!([8, 0]));
}

#[test]
fn suspend_relaunch_finishes_purge_interrupted_by_quit() {
    p2a_case(
        "P2A30",
        "susp_relaunch_interrupted_purge",
        json!([8, true, 0]),
    );
}

#[test]
fn suspend_journal_keeps_pending_ids_of_another_instance() {
    p2a_case(
        "P2A31",
        "susp_journal_keeps_other_instance",
        json!([true, false]),
    );
}

#[test]
fn suspend_damaged_journal_replaced_after_finishing_readable_ids() {
    p2a_case(
        "P2A32",
        "susp_damaged_journal_replaced",
        json!([false, false]),
    );
}

#[test]
fn suspend_purge_notifies_status_only_purged_off_data_queue() {
    p2a_case(
        "P2A33",
        "susp_purge_notifies_off_queue",
        json!([["private-file"], [false]]),
    );
}

#[test]
fn suspend_scan_matches_dotted_ids_exactly() {
    p2a_case(
        "P2A34",
        "susp_scan_dotted_ids",
        json!([false, false, "long", "long"]),
    );
}

#[test]
fn suspend_scan_removes_links_with_any_extension_of_dot_free_id() {
    p2a_case("P2A35", "susp_scan_any_ext_dot_free", json!([0]));
}

#[test]
fn suspend_scan_matches_ids_and_representations_with_colons() {
    p2a_case(
        "P2A36",
        "susp_scan_colons",
        json!([[false, false, true], [false, false, true], [false]]),
    );
}

#[test]
fn suspend_second_lock_cycle_journals_resource_again() {
    p2a_case(
        "P2A37",
        "susp_second_lock_cycle_journal",
        json!([true, false, true, false, false]),
    );
}

#[test]
fn suspend_launch_leaves_files_of_live_instance_alone() {
    p2a_case("P2A38", "susp_launch_leaves_live_alone", json!([8, 8]));
}

#[test]
fn suspend_purge_does_not_wait_for_writers_admitted_after_resume() {
    p2a_case("P2A39", "susp_purge_no_wait_post_resume", json!([true]));
}

#[test]
fn suspend_journal_stays_out_of_media_root_listing() {
    p2a_case("P2A40", "susp_journal_hidden_in_root", json!([true]));
}

#[test]
fn suspend_relaunch_finishes_entries_with_reused_pid() {
    p2a_case("P2A41", "susp_relaunch_reused_pid", json!([16, 0]));
}

#[test]
fn suspend_relaunch_finishes_entries_of_dead_instance_same_pid() {
    p2a_case(
        "P2A42",
        "susp_relaunch_dead_instance_same_pid",
        json!([8, 0]),
    );
}

#[test]
fn suspend_lock_purge_keeps_crashed_session_entry_for_backstop() {
    p2a_case("P2A43", "susp_lock_purge_keeps_backstop", json!([2, 0]));
}

#[test]
fn enc_keystream_matches_reference_unaligned_and_counter_carry() {
    p2a_case("P2A44", "enc_keystream_ref", json!([true, true, true]));
}

#[test]
fn enc_header_layout_and_key_checks() {
    p2a_case(
        "P2A45",
        "enc_header_layout",
        json!([
            64,
            true,
            1,
            0,
            [0, 0],
            [4, 3, 2, 1],
            true,
            true,
            true,
            true,
            5
        ]),
    );
}

#[test]
fn enc_plaintext_files_read_identically_every_path() {
    p2a_case(
        "P2A46",
        "enc_plain_every_path",
        json!([3, true, true, true, true, true]),
    );
}

#[test]
fn enc_writes_with_flag_off_byte_identical_with_key() {
    p2a_case(
        "P2A47",
        "enc_writes_flag_off",
        json!([true, true, true, true, false, true, true]),
    );
}

#[test]
fn enc_no_key_never_writes_encrypted() {
    p2a_case("P2A48", "enc_no_key_plain", json!([true, true]));
}

#[test]
fn enc_complete_file_round_trips_every_read_path() {
    p2a_case(
        "P2A49",
        "enc_complete_round_trip",
        json!([true, 200067, true, 200003, true, true, true, true, true, false]),
    );
}

#[test]
fn enc_oversized_range_read_finishes_when_partial_arrives() {
    p2a_case(
        "P2A50",
        "enc_oversized_range_partial",
        json!([[true, true, true, true], [true, true, true, true]]),
    );
}

#[test]
fn enc_unverifiable_and_keyless_files_unavailable_never_deleted() {
    p2a_case(
        "P2A51",
        "enc_unverifiable_never_deleted",
        json!([true, 3, true]),
    );
}

#[test]
fn enc_unconfigured_magic_content_is_plain_everywhere() {
    p2a_case(
        "P2A52",
        "enc_unconfigured_magic_plain",
        json!([false, true, true, true, true, true, true, true, true, true, true, true, true]),
    );
}

#[test]
fn enc_partial_rewrites_never_reuse_keystream() {
    p2a_case(
        "P2A53",
        "enc_partial_rewrite_no_reuse",
        json!([true, true, true, true, true, false, true, 74, true, true, true]),
    );
}

#[test]
fn enc_partial_kept_and_locked_without_key() {
    p2a_case(
        "P2A54",
        "enc_partial_kept_locked_nokey",
        json!([false, false, true, false]),
    );
}

#[test]
fn enc_partial_out_of_order_writes_complete_across_header_boundary() {
    p2a_case(
        "P2A55",
        "enc_partial_out_of_order",
        json!([
            true,
            true,
            false,
            true,
            true,
            true,
            true,
            true,
            true,
            true,
            100000,
            true,
            10,
            [[0, 100000]]
        ]),
    );
}

#[test]
fn enc_legacy_partial_plain_and_unverifiable_partial_locked() {
    p2a_case(
        "P2A56",
        "enc_legacy_plain_unverifiable_locked",
        json!([false, true, true, true, false, true, false, true, true, false]),
    );
}

#[test]
fn enc_discarded_map_restarts_partial_fresh_keystream() {
    p2a_case(
        "P2A57",
        "enc_discarded_map_fresh_iv",
        json!([
            [false, 0, true, true, true],
            [false, 0, true, true, true],
            [false, 0, true, true, true]
        ]),
    );
}

#[test]
fn enc_clearing_key_provider_never_serves_ciphertext() {
    p2a_case(
        "P2A58",
        "enc_clear_provider_no_cipher",
        json!([true, true, true, true, 10000, true, true, true, true]),
    );
}

#[test]
fn enc_scratch_leftovers_swept_and_never_indexed() {
    p2a_case(
        "P2A59",
        "enc_scratch_swept_not_indexed",
        json!([true, true, 0, 5]),
    );
}

#[test]
fn enc_scratch_sweep_runs_only_after_configured() {
    p2a_case(
        "P2A60",
        "enc_scratch_only_after_configured",
        json!([
            false,
            false,
            0,
            true,
            [true, true, true, true, false, true],
            [true, true, true, true, false, true],
            true
        ]),
    );
}

#[test]
fn enc_relaunch_without_provider_keeps_files_unavailable() {
    p2a_case(
        "P2A61",
        "enc_relaunch_no_provider",
        json!([true, true, true, true, true, 20000, true, true, true, false, 20064]),
    );
}

#[test]
fn enc_cleanup_scan_preserves_marker_and_purge_journal() {
    p2a_case(
        "P2A62",
        "enc_cleanup_keeps_marker_journal",
        json!([false, true, true, true, false]),
    );
}

#[test]
fn enc_ingest_of_moved_and_copied_files() {
    p2a_case(
        "P2A63",
        "enc_ingest_moved_copied",
        json!([true, false, true, 3145733, true, false, true, true, true]),
    );
}

#[test]
fn enc_representations_copy_move_and_purge() {
    p2a_case(
        "P2A64",
        "enc_repr_copy_move_purge",
        json!([
            true,
            true,
            [50000, true, true, 50000],
            [50000, true, true, 50000],
            false,
            50000,
            true,
            50000,
            true,
            false
        ]),
    );
}

#[test]
fn mig_encrypts_plain_files_and_keeps_every_link() {
    p2a_case(
        "P2A65",
        "mig_encrypts_plain_keeps_links",
        json!([true, false, false, 3, 0, true, true, true, true, true, true, 0, 0, 3]),
    );
}

#[test]
fn mig_resources_in_use_deferred_until_released() {
    p2a_case(
        "P2A66",
        "mig_in_use_deferred",
        json!([1, false, 1, true, true]),
    );
}

#[test]
fn mig_stale_plaintext_partials_removed_fresh_kept() {
    p2a_case(
        "P2A67",
        "mig_stale_removed_fresh_kept",
        json!([1, false, false, true, true, true, true]),
    );
}

#[test]
fn mig_replaced_key_files_removed_plain_migrate_and_refetch() {
    p2a_case(
        "P2A68",
        "mig_replaced_key_removed",
        json!([true, true, true, 2, 1, false, false, false, true, true, false, true, true, true]),
    );
}

#[test]
fn mig_link_made_after_scan_defers_commit() {
    p2a_case(
        "P2A69",
        "mig_late_link_defers",
        json!([1, 0, false, true, 1, true, true, true, true]),
    );
}

#[test]
fn mig_fresh_plaintext_partials_encrypted_in_place_sparse() {
    p2a_case(
        "P2A70",
        "mig_fresh_partial_sparse",
        json!([1, false, 1, 0, true, true, true, true, true, true, false, true, true, true]),
    );
}

#[test]
fn mig_without_key_or_writes_off_nothing_touched() {
    p2a_case(
        "P2A71",
        "mig_no_key_or_writes_off",
        json!([true, true, true, true]),
    );
}

#[test]
fn mig_internal_files_and_directories_never_candidates() {
    p2a_case(
        "P2A72",
        "mig_internal_never_candidates",
        json!([
            [
                "resource",
                "resource.jpg",
                "resource.link",
                "resource_partial"
            ],
            ["resource", "resource.link"],
            "resource",
            ["resource", "resource.link"],
            ["abc"]
        ]),
    );
}

#[test]
fn mig_streaming_scan_matches_full_listing() {
    p2a_case(
        "P2A73",
        "mig_streaming_scan_matches_full",
        json!([
            607,
            4,
            ["b", "b.mov", "b.mp4"],
            ["c"],
            ["p_partial"],
            "stopped",
            10,
            "finished",
            0,
            607,
            true,
            true
        ]),
    );
}

#[test]
fn mig_completed_skips_unchanged_finds_later_plaintext() {
    p2a_case(
        "P2A74",
        "mig_completed_skips_unchanged",
        json!([
            false,
            [1, 5, 0, 0],
            true,
            [0, 1, 5],
            true,
            false,
            false,
            [2, 5],
            true,
            true,
            true
        ]),
    );
}

#[test]
fn mig_watermark_bound_to_key_and_clock() {
    p2a_case(
        "P2A75",
        "mig_watermark_key_clock",
        json!([
            56, 1700000000, -5, true, 8, true, true, true, true, 0, true, true, 0, 1, true, true,
            false
        ]),
    );
}

#[test]
fn mig_interrupted_keeps_earlier_watermark() {
    p2a_case(
        "P2A76",
        "mig_interrupted_keeps_watermark",
        json!([1, true, 1, true, true, 2, 1, 1, true, true]),
    );
}

#[test]
fn mig_deferred_file_holds_watermark_back() {
    p2a_case(
        "P2A77",
        "mig_deferred_holds_watermark",
        json!([2, false, 2, 0, true, true]),
    );
}

#[test]
fn mig_failed_directory_read_leaves_no_watermark() {
    p2a_case(
        "P2A78",
        "mig_failed_dir_read_no_watermark",
        json!([
            [true, false, false, 0, true, true, true],
            [true, false, false, 0, true, true, true],
            [true, false, false, 0, true, true, true],
            0,
            true
        ]),
    );
}

#[test]
fn mig_file_renamed_in_after_scan_found_either_ctime_mode() {
    p2a_case(
        "P2A79",
        "mig_renamed_in_after_scan",
        json!([
            true, true, false, true, false, true, 0, 1, 1, true, true, 0, 2, true, false, 1, 0,
            true, true
        ]),
    );
}

#[test]
fn mig_plaintext_written_behind_scan_cursor_found_next_time() {
    p2a_case(
        "P2A80",
        "mig_written_behind_cursor",
        json!([1, 0, false, 1, true]),
    );
}

#[test]
fn mig_default_slack_keeps_last_two_seconds() {
    p2a_case(
        "P2A81",
        "mig_default_slack_two_seconds",
        json!([2, 1, 2, 1, 1, true]),
    );
}

#[test]
fn mig_clock_step_during_scan_leaves_no_watermark() {
    p2a_case(
        "P2A82",
        "mig_clock_step_no_watermark",
        json!([
            [2, 1, false, false],
            [2, 1, false, false],
            [2, 1, true, true]
        ]),
    );
}

#[test]
fn mig_directory_on_another_volume_leaves_no_watermark() {
    p2a_case(
        "P2A83",
        "mig_other_volume_no_watermark",
        json!([true, false, 2, true, 0, 1, 1, true, false, true]),
    );
}

#[test]
fn mig_non_local_volume_leaves_no_watermark() {
    p2a_case(
        "P2A84",
        "mig_non_local_no_watermark",
        json!([0, true, true, false, 0, 1, true, false]),
    );
}
