mod common;
mod step4_cases;

use std::sync::OnceLock;
use step4_cases::{Case, CASES};

fn runs(case: &Case) -> Vec<(&'static str, &'static str, String)> {
    let mut runs = Vec::new();
    for mode in ["own", "share"] {
        for variant in case.variants() {
            runs.push((mode, *variant, case.input(mode, variant)));
        }
    }
    runs
}

fn observed() -> &'static [String] {
    static OBSERVED: OnceLock<Vec<String>> = OnceLock::new();
    OBSERVED.get_or_init(|| {
        let inputs: Vec<String> = CASES.iter().flat_map(runs).map(|run| run.2).collect();
        let inputs: Vec<&str> = inputs.iter().map(String::as_str).collect();
        common::run("Step2Machines", &inputs)
    })
}

fn check(name: &str) {
    let index = CASES.iter().position(|case| case.name == name).expect(name);
    let offset: usize = CASES[..index].iter().map(|case| runs(case).len()).sum();
    let case = &CASES[index];
    for ((mode, variant, _), actual) in runs(case).iter().zip(&observed()[offset..]) {
        let observed: Vec<_> = actual.split('|').collect();
        assert_eq!(observed.len(), case.steps.len(), "{actual}");
        for (index, ((step, expected), seen)) in case.steps.iter().zip(observed).enumerate() {
            assert_eq!(seen, *expected, "{mode} {variant} step {index}: {step}");
        }
    }
}

#[test]
fn step2_account_first_launch_retries_batch_until_record_commits_then_polls() {
    check("step2_account_first_launch_retries_batch_until_record_commits_then_polls");
}

#[test]
fn step2_account_batches_absorb_pushes_and_hold_gaps_until_the_wait_ends() {
    check("step2_account_batches_absorb_pushes_and_hold_gaps_until_the_wait_ends");
}

#[test]
fn step2_account_session_reset_commits_unguarded_then_polls() {
    check("step2_account_session_reset_commits_unguarded_then_polls");
}

#[test]
fn step2_account_push_without_stored_state_polls() {
    check("step2_account_push_without_stored_state_polls");
}

#[test]
fn step2_account_events_dispatch_then_gap_wait_drops_later_push() {
    check("step2_account_events_dispatch_then_gap_wait_drops_later_push");
}

#[test]
fn step2_account_barriers_join_probe_and_follow_queued_customs() {
    check("step2_account_barriers_join_probe_and_follow_queued_customs");
}

#[test]
fn step2_account_barrier_waits_behind_two_customs_before_probing() {
    check("step2_account_barrier_waits_behind_two_customs_before_probing");
}

#[test]
fn step2_account_barrier_rotates_behind_batch_and_ignores_stale_probe() {
    check("step2_account_barrier_rotates_behind_batch_and_ignores_stale_probe");
}

#[test]
fn step2_account_prebuilt_replay_dispatches_events_before_custom_work() {
    check("step2_account_prebuilt_replay_dispatches_events_before_custom_work");
}

#[test]
fn step2_account_launch_replaces_queued_batch_and_rejected_difference_restarts() {
    check("step2_account_launch_replaces_queued_batch_and_rejected_difference_restarts");
}

#[test]
fn step2_account_slices_resets_too_long_and_duplicate_auth_key() {
    check("step2_account_slices_resets_too_long_and_duplicate_auth_key");
}

#[test]
fn step2_account_channel_resets_ended_early_join_the_chain_events() {
    check("step2_account_channel_resets_ended_early_join_the_chain_events");
}

#[test]
fn step2_account_failures_back_off_and_stale_tokens_change_nothing() {
    check("step2_account_failures_back_off_and_stale_tokens_change_nothing");
}

#[test]
fn step2_account_first_launch_commit_is_followed_by_a_difference() {
    check("step2_account_first_launch_commit_is_followed_by_a_difference");
}

#[test]
fn step2_account_extension_keeps_date_and_seq_and_delivers_no_events() {
    check("step2_account_extension_keeps_date_and_seq_and_delivers_no_events");
}

#[test]
fn step2_account_extension_without_stored_state_goes_idle() {
    check("step2_account_extension_without_stored_state_goes_idle");
}

#[test]
fn step2_account_extension_ends_on_too_long_or_duplicate_key_and_restarts_on_rejection() {
    check("step2_account_extension_ends_on_too_long_or_duplicate_key_and_restarts_on_rejection");
}

#[test]
fn step2_account_extension_waits_behind_custom_and_retries_first_page_answer() {
    check("step2_account_extension_waits_behind_custom_and_retries_first_page_answer");
}

#[test]
fn step2_channel_account_reset_settles_after_commit_and_private_exclusion() {
    check("step2_channel_account_reset_settles_after_commit_and_private_exclusion");
}

#[test]
fn step2_channel_rejected_reset_reads_again_and_private_answer_excludes() {
    check("step2_channel_rejected_reset_reads_again_and_private_answer_excludes");
}

#[test]
fn step2_channel_view_polls_stop_retrying_without_watchers() {
    check("step2_channel_view_polls_stop_retrying_without_watchers");
}

#[test]
fn step2_channel_too_long_hint_answer_and_store_changes() {
    check("step2_channel_too_long_hint_answer_and_store_changes");
}

#[test]
fn step2_channel_view_timer_firing_during_retry_is_dropped_and_never_rearmed() {
    check("step2_channel_view_timer_firing_during_retry_is_dropped_and_never_rearmed");
}

#[test]
fn step2_channel_extension_ignores_views_and_opens() {
    check("step2_channel_extension_ignores_views_and_opens");
}

#[test]
fn step2_channel_partial_and_rejected_differences_continue_from_the_store() {
    check("step2_channel_partial_and_rejected_differences_continue_from_the_store");
}

#[test]
fn step2_channel_unreachable_channels_ask_nothing() {
    check("step2_channel_unreachable_channels_ask_nothing");
}

#[test]
fn step2_channel_private_dialog_settles_the_remaining_account_reset() {
    check("step2_channel_private_dialog_settles_the_remaining_account_reset");
}

#[test]
fn step2_history_preload_has_three_slots_and_opener_preempts() {
    check("step2_history_preload_has_three_slots_and_opener_preempts");
}

#[test]
fn step2_history_reconciling_opener_confirms_backs_off_and_pauses() {
    check("step2_history_reconciling_opener_confirms_backs_off_and_pauses");
}

#[test]
fn step2_history_confirmation_failures_back_off_or_pause() {
    check("step2_history_confirmation_failures_back_off_or_pause");
}

#[test]
fn step2_history_unwanted_keys_cancel_the_running_request() {
    check("step2_history_unwanted_keys_cancel_the_running_request");
}

#[test]
fn step2_history_commit_outlives_unwant_and_reset_peer_lifts_pause() {
    check("step2_history_commit_outlives_unwant_and_reset_peer_lifts_pause");
}

#[test]
fn step2_counters_arrival_batches_topics_before_chats_and_reasks_unsettled() {
    check("step2_counters_arrival_batches_topics_before_chats_and_reasks_unsettled");
}

#[test]
fn step2_counters_limit_three_and_fill_read_all_order() {
    check("step2_counters_limit_three_and_fill_read_all_order");
}

#[test]
fn step2_counters_confirmation_failure_backs_off_and_definite_error_ends_keys() {
    check("step2_counters_confirmation_failure_backs_off_and_definite_error_ends_keys");
}

#[test]
fn step2_counters_reask_delay_and_settle_timers() {
    check("step2_counters_reask_delay_and_settle_timers");
}

#[test]
fn step2_outbox_limit_merges_wants_and_backs_off_a_failed_slot() {
    check("step2_outbox_limit_merges_wants_and_backs_off_a_failed_slot");
}

#[test]
fn step2_outbox_delays_cancel_superseded_requests_and_hold_background() {
    check("step2_outbox_delays_cancel_superseded_requests_and_hold_background");
}

#[test]
fn step2_outbox_cancelling_tags_fold_the_running_range() {
    check("step2_outbox_cancelling_tags_fold_the_running_range");
}

#[test]
fn step2_outbox_one_pending_sync_queues_and_removal_cancels() {
    check("step2_outbox_one_pending_sync_queues_and_removal_cancels");
}

#[test]
fn step2_outbox_three_slots_bound_distinct_queues() {
    check("step2_outbox_three_slots_bound_distinct_queues");
}

#[test]
fn step2_one_keeps_inputs_until_stored_state_and_filters_chat_list_holes() {
    check("step2_one_keeps_inputs_until_stored_state_and_filters_chat_list_holes");
}

#[test]
fn step2_one_paces_page_positions_around_the_start() {
    check("step2_one_paces_page_positions_around_the_start");
}

#[test]
fn step2_one_page_commit_observes_positions_before_its_commit() {
    check("step2_one_page_commit_observes_positions_before_its_commit");
}

#[test]
fn step2_one_launch_runs_hold_before_account_and_starts_refresh_once() {
    check("step2_one_launch_runs_hold_before_account_and_starts_refresh_once");
}

#[test]
fn step2_one_extension_ignores_pages_and_has_no_hold() {
    check("step2_one_extension_ignores_pages_and_has_no_hold");
}

#[test]
fn step2_one_hold_cap_releases_on_connected_time() {
    check("step2_one_hold_cap_releases_on_connected_time");
}

#[test]
fn step2_one_release_offers_every_kept_want_in_order() {
    check("step2_one_release_offers_every_kept_want_in_order");
}

#[test]
fn step2_one_account_idle_releases_before_the_cap() {
    check("step2_one_account_idle_releases_before_the_cap");
}

#[test]
fn step2_one_keeps_off_page_channel_resets_until_the_page_or_release() {
    check("step2_one_keeps_off_page_channel_resets_until_the_page_or_release");
}

#[test]
fn step2_one_outbox_flush_fires_only_named_delays() {
    check("step2_one_outbox_flush_fires_only_named_delays");
}

#[test]
fn step2_one_foreground_before_start_keeps_refresh_hold_and_resume_deadline() {
    check("step2_one_foreground_before_start_keeps_refresh_hold_and_resume_deadline");
}

#[test]
fn step2_one_names_reset_channels_on_the_page_and_asks_owed_once() {
    check("step2_one_names_reset_channels_on_the_page_and_asks_owed_once");
}

#[test]
fn step2_one_foreground_rearms_refresh_timers_by_wall_clock() {
    check("step2_one_foreground_rearms_refresh_timers_by_wall_clock");
}

#[test]
fn step2_one_foreground_after_cap_releases_and_reports_the_next_wake() {
    check("step2_one_foreground_after_cap_releases_and_reports_the_next_wake");
}

#[test]
fn step2_one_head_names_posted_and_fired_inputs() {
    check("step2_one_head_names_posted_and_fired_inputs");
}

#[test]
fn step2_one_chain_end_waits_for_the_current_generation() {
    check("step2_one_chain_end_waits_for_the_current_generation");
}

#[test]
fn step2_one_page_commit_after_start_and_reset_settling() {
    check("step2_one_page_commit_after_start_and_reset_settling");
}

#[test]
fn step2_one_holes_keep_chat_list_stale_until_channel_resets_end() {
    check("step2_one_holes_keep_chat_list_stale_until_channel_resets_end");
}

#[test]
fn step2_one_private_reset_off_page_settles_while_held() {
    check("step2_one_private_reset_off_page_settles_while_held");
}

#[test]
fn step2_account_sequencing_helpers_classify_spans_by_value_and_hole() {
    check("step2_account_sequencing_helpers_classify_spans_by_value_and_hole");
}

#[test]
fn step2_account_group_projections_keep_each_kind_and_sort_by_end_or_date() {
    check("step2_account_group_projections_keep_each_kind_and_sort_by_end_or_date");
}

#[test]
fn step2_account_difference_plans_and_answer_predicates() {
    check("step2_account_difference_plans_and_answer_predicates");
}

#[test]
fn step2_account_entry_classes_and_running_tokens() {
    check("step2_account_entry_classes_and_running_tokens");
}

#[test]
fn step2_account_queue_placement_helpers() {
    check("step2_account_queue_placement_helpers");
}

#[test]
fn step2_account_head_building_blocks_move_one_token_each() {
    check("step2_account_head_building_blocks_move_one_token_each");
}

#[test]
fn step2_account_effects_for_the_head_and_cycle_ends() {
    check("step2_account_effects_for_the_head_and_cycle_ends");
}

#[test]
fn step2_account_difference_chain_through_direct_handlers() {
    check("step2_account_difference_chain_through_direct_handlers");
}

#[test]
fn step2_account_reset_and_first_launch_handlers() {
    check("step2_account_reset_and_first_launch_handlers");
}

#[test]
fn step2_account_commit_outcomes_by_direct_handlers() {
    check("step2_account_commit_outcomes_by_direct_handlers");
}

#[test]
fn step2_account_custom_barrier_and_probe_handlers() {
    check("step2_account_custom_barrier_and_probe_handlers");
}

#[test]
fn step2_account_extension_handlers_end_the_poll_without_events() {
    check("step2_account_extension_handlers_end_the_poll_without_events");
}

#[test]
fn step2_account_policy_entry_points_dispatch_by_kind() {
    check("step2_account_policy_entry_points_dispatch_by_kind");
}

#[test]
fn step2_channel_sequencing_and_plan_helpers() {
    check("step2_channel_sequencing_and_plan_helpers");
}

#[test]
fn step2_channel_building_blocks_run_one_request_at_a_time() {
    check("step2_channel_building_blocks_run_one_request_at_a_time");
}

#[test]
fn step2_channel_reset_asks_and_context_settle() {
    check("step2_channel_reset_asks_and_context_settle");
}

#[test]
fn step2_channel_direct_answer_and_commit_rows() {
    check("step2_channel_direct_answer_and_commit_rows");
}

#[test]
fn step2_channel_view_and_store_rows() {
    check("step2_channel_view_and_store_rows");
}

#[test]
fn step2_channel_step_routes_by_awaited_token() {
    check("step2_channel_step_routes_by_awaited_token");
}

#[test]
fn step2_channel_extension_ignores_view_inputs() {
    check("step2_channel_extension_ignores_view_inputs");
}

#[test]
fn step2_counters_queries_and_plans_read_the_initial_machine() {
    check("step2_counters_queries_and_plans_read_the_initial_machine");
}

#[test]
fn step2_counters_want_bookkeeping_puts_back_only_free_shown_slots() {
    check("step2_counters_want_bookkeeping_puts_back_only_free_shown_slots");
}

#[test]
fn step2_counters_arrivals_and_visibility_drive_the_quiet_and_cap_timers() {
    check("step2_counters_arrivals_and_visibility_drive_the_quiet_and_cap_timers");
}

#[test]
fn step2_counters_reask_settle_and_stats_reports() {
    check("step2_counters_reask_settle_and_stats_reports");
}

#[test]
fn step2_counters_jumps_read_alls_and_commit_results() {
    check("step2_counters_jumps_read_alls_and_commit_results");
}

#[test]
fn step2_counters_definite_confirmation_errors_end_shown_keys() {
    check("step2_counters_definite_confirmation_errors_end_shown_keys");
}

#[test]
fn step2_history_initial_state_host_step_and_host_effects() {
    check("step2_history_initial_state_host_step_and_host_effects");
}

#[test]
fn step2_history_start_and_preempt_queries_see_one_fill_per_key() {
    check("step2_history_start_and_preempt_queries_see_one_fill_per_key");
}

#[test]
fn step2_history_page_commits_directly_or_confirms_stored_candidates() {
    check("step2_history_page_commits_directly_or_confirms_stored_candidates");
}

#[test]
fn step2_history_answers_back_off_or_pause_the_entry() {
    check("step2_history_answers_back_off_or_pause_the_entry");
}

#[test]
fn step2_history_step_and_held_step_route_by_stage() {
    check("step2_history_step_and_held_step_route_by_stage");
}

#[test]
fn step2_outbox_tag_rules_queue_keys_and_range_helpers() {
    check("step2_outbox_tag_rules_queue_keys_and_range_helpers");
}

#[test]
fn step2_outbox_enqueue_delays_supersede_and_remove() {
    check("step2_outbox_enqueue_delays_supersede_and_remove");
}

#[test]
fn step2_outbox_answers_commit_back_off_and_free_slots() {
    check("step2_outbox_answers_commit_back_off_and_free_slots");
}

#[test]
fn step2_outbox_step_and_held_step_route_by_stage() {
    check("step2_outbox_step_and_held_step_route_by_stage");
}

#[test]
fn step2_one_clock_queries_and_timer_bookkeeping() {
    check("step2_one_clock_queries_and_timer_bookkeeping");
}

#[test]
fn step2_one_absorbed_timer_starts_pick_clock_and_wall_deadline() {
    check("step2_one_absorbed_timer_starts_pick_clock_and_wall_deadline");
}

#[test]
fn step2_one_inbox_keeps_and_paces_before_the_start() {
    check("step2_one_inbox_keeps_and_paces_before_the_start");
}

#[test]
fn step2_one_hold_keeps_background_wants_until_release() {
    check("step2_one_hold_keeps_background_wants_until_release");
}

#[test]
fn step2_one_installed_sets_wait_for_the_account_idle() {
    check("step2_one_installed_sets_wait_for_the_account_idle");
}

#[test]
fn step2_one_glue_passes_machine_effects_and_priority_hold() {
    check("step2_one_glue_passes_machine_effects_and_priority_hold");
}

#[test]
fn step2_one_extension_glue_reads_no_page() {
    check("step2_one_extension_glue_reads_no_page");
}

#[test]
fn step2_one_catch_up_page_and_chain_rows() {
    check("step2_one_catch_up_page_and_chain_rows");
}

#[test]
fn step2_one_stored_state_starts_and_filters_kept_holes() {
    check("step2_one_stored_state_starts_and_filters_kept_holes");
}

#[test]
fn step2_one_input_machine_and_run_rows() {
    check("step2_one_input_machine_and_run_rows");
}

#[test]
fn step2_one_pure_helpers_of_the_coordinator_and_launch() {
    check("step2_one_pure_helpers_of_the_coordinator_and_launch");
}

#[test]
fn step2_one_host_launch_and_step_through_the_clocks() {
    check("step2_one_host_launch_and_step_through_the_clocks");
}

#[test]
fn step2_priority_hold_reads_of_the_channel_machine() {
    check("step2_priority_hold_reads_of_the_channel_machine");
}

#[test]
fn step2_priority_direct_rows_report_status_and_release_once() {
    check("step2_priority_direct_rows_report_status_and_release_once");
}

#[test]
fn step2_priority_host_exports_classes_and_read_hold() {
    check("step2_priority_host_exports_classes_and_read_hold");
}
