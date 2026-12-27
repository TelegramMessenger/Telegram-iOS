// Phase 2 Bucket C: ProvedIndex + Counters + ReadState Swift reference parity tests
use super::*;

fn p2c_case(id: &str, op_name: &str, expect: Value) {
    let mut rows = vec![];
    push(
        &mut rows,
        id,
        json!(["p2indexc", op_name]),
        expect,
        json!([]),
    );
    check(rows);
}

// MARK: - Group 1: IndexMovesTests (13)

#[test]
fn im_restore_held_pinned_holes_pinned_space() {
    let row = json!(["[]", "[11-19]", "[]", "[11-19]", 0]);
    p2c_case(
        "P2C-IM-01",
        "im-restore-held-pinned",
        json!([row, row, row]),
    );
}

#[test]
fn im_restore_held_custom_tag_holes_space() {
    let row = json!(["[]", "[11-19]", 0]);
    p2c_case(
        "P2C-IM-02",
        "im-restore-held-custom",
        json!([row, row, row]),
    );
}

#[test]
fn im_restore_held_main_fill_holes_pinned_below_page() {
    let row = json!(["[]", "[11-29]", "[11-24]", "[]", "[11-24]", 0]);
    p2c_case(
        "P2C-IM-03",
        "im-restore-held-main-fill",
        json!([row, row, row]),
    );
}

#[test]
fn im_restore_held_dialog_top_pinned_holes_pinned() {
    let row = json!(["[11-19]", "[11-19]", 0]);
    p2c_case(
        "P2C-IM-04",
        "im-restore-held-dialog-top",
        json!([row, row, row]),
    );
}

#[test]
fn im_restore_held_in_order_or_unpinned_holes_nothing() {
    let row = json!(["[]", "[]", "[]", 0]);
    p2c_case(
        "P2C-IM-05",
        "im-restore-held-in-order-or-unpinned",
        json!([row, row, row]),
    );
}

#[test]
fn im_custom_tag_space_holes_below_random() {
    let row = json!(["[11-19]", "[11-19]", "[11-19]", false, 0]);
    p2c_case(
        "P2C-IM-06",
        "im-custom-tag-holes-below-random",
        json!([row, row]),
    );
}

#[test]
fn im_custom_tag_space_seeded_once_after_upgrade() {
    let row = json!([false, true, "[1-60]", "[11-29]", 0]);
    p2c_case(
        "P2C-IM-07",
        "im-custom-tag-seeded-once-after-upgrade",
        json!([row, row]),
    );
}

#[test]
fn im_in_order_delivery_clears_custom_space() {
    let row = json!(["[1-60]", true, "[1-10,13-60]", "[1-10,13-60]", 0]);
    p2c_case(
        "P2C-IM-08",
        "im-in-order-clears-custom-space",
        json!([row, row]),
    );
}

#[test]
fn im_interactive_clear_removes_holes_to_top_and_raises_anchor() {
    p2c_case(
        "P2C-IM-09",
        "im-interactive-clear-to-top",
        json!([true, true, "[25-30]", "[25-30]", "[]", true, 20, false, false]),
    );
}

#[test]
fn im_deleting_chat_holes_whole_history() {
    p2c_case(
        "P2C-IM-10",
        "im-deleting-chat-holes-whole-history",
        json!(["[1-18]", "[1-18]", "[1-18]", true, true, 10, 10, false, false, false]),
    );
}

#[test]
fn im_thread_clear_holes_only_deleted_range() {
    p2c_case(
        "P2C-IM-11",
        "im-thread-clear-holes-deleted-range",
        json!(["[]", "[13-17]", "[13-17]", "[]", true, true, true, true, false, false]),
    );
}

#[test]
fn im_date_range_clear_holes_deleted_range() {
    p2c_case(
        "P2C-IM-12",
        "im-date-range-clear-holes-deleted-range",
        json!(["[13-15]", true, false, false, false, true]),
    );
}

#[test]
fn im_group_created_removes_every_hole_below() {
    p2c_case(
        "P2C-IM-13",
        "im-group-created-removes-every-hole-below",
        json!(["[20-40]", "[20-40]", "[20-60]"]),
    );
}

// MARK: - Group 2: IndexSideBySideTests (4)

#[test]
fn sbs_checked_mode_agrees_on_every_rule() {
    p2c_case(
        "P2C-SBS-01",
        "sbs-checked-every-rule",
        json!([0, true, true, 35, true]),
    );
}

#[test]
fn sbs_checked_mode_seeds_fresh_space_once() {
    p2c_case(
        "P2C-SBS-02",
        "sbs-checked-seeds-fresh-space-once",
        json!([0, true, true, true, true]),
    );
}

#[test]
fn sbs_checked_mode_leaves_repeated_id_in_two_threads_unchecked() {
    p2c_case(
        "P2C-SBS-03",
        "sbs-checked-repeated-id-two-threads-unchecked",
        json!([0, true, false, true]),
    );
}

#[test]
fn sbs_checked_mode_checks_only_anchored_chats() {
    p2c_case(
        "P2C-SBS-04",
        "sbs-checked-only-anchored",
        json!([0, ["raiseAnchor", "inOrder"]]),
    );
}

// MARK: - Group 3: MessageCounterConversionTests (5)

#[test]
fn mcc_old_summaries_become_keys() {
    p2c_case(
        "P2C-MCC-01",
        "mcc-old-summaries-become-keys",
        json!([
            [2, 0, null, false],
            [[1, 10]],
            [1, 0, null, false],
            [[1, 5]],
            true,
            true
        ]),
    );
}

#[test]
fn mcc_key_with_stats_is_kept() {
    p2c_case(
        "P2C-MCC-02",
        "mcc-key-with-stats-is-kept",
        json!([[5, 0, null, true], true]),
    );
}

#[test]
fn mcc_tags_are_stripped() {
    p2c_case(
        "P2C-MCC-03",
        "mcc-tags-are-stripped",
        json!([true, true, false, 0, false, 1]),
    );
}

#[test]
fn mcc_conversion_runs_once() {
    p2c_case("P2C-MCC-04", "mcc-conversion-runs-once", json!([true, 2]));
}

#[test]
fn mcc_converted_count_shows_before_confirmed() {
    p2c_case(
        "P2C-MCC-05",
        "mcc-converted-count-shows-before-confirmed",
        json!([[3, 0, null, false]]),
    );
}

// MARK: - Group 4: MessageCounterStatsViewTests (2)

#[test]
fn mcsv_stats_view_sees_each_change() {
    p2c_case("P2C-MCSV-01", "mcsv-sees-each-change", json!([true, 3, 4]));
}

#[test]
fn mcsv_stats_view_ignores_other_keys() {
    p2c_case(
        "P2C-MCSV-02",
        "mcsv-ignores-other-keys",
        json!([2, 2, true, 1]),
    );
}

// MARK: - Group 5: MessageCountersIndexTests (10)

#[test]
fn mci_keys_where_lists_every_key_filter_takes() {
    p2c_case(
        "P2C-MCI-01",
        "mci-keys-where",
        json!([["1/-/1", "2/-/2", "2/7/4"], ["2/-/2"]]),
    );
}

#[test]
fn mci_change_after_mark_is_seen() {
    p2c_case(
        "P2C-MCI-02",
        "mci-change-after-mark",
        json!([false, true, false, false]),
    );
}

#[test]
fn mci_touch_moves_version_only() {
    p2c_case(
        "P2C-MCI-03",
        "mci-touch-moves-version-only",
        json!([true, true, true, [[1, 100]], true]),
    );
}

#[test]
fn mci_change_in_checking_tx_not_seen() {
    p2c_case(
        "P2C-MCI-04",
        "mci-change-in-checking-tx-not-seen",
        json!([false, true]),
    );
}

#[test]
fn mci_version_moves_with_membership_not_confirmation() {
    p2c_case(
        "P2C-MCI-05",
        "mci-version-moves-with-membership-not-confirmation",
        json!([true, true, true]),
    );
}

#[test]
fn mci_member_that_stops_counts_minus_one() {
    p2c_case(
        "P2C-MCI-06",
        "mci-member-stops-counts-minus-one",
        json!([3, null]),
    );
}

#[test]
fn mci_unknown_non_member_in_hole_with_counted_unconfirms() {
    p2c_case(
        "P2C-MCI-07",
        "mci-unknown-non-member-with-counted-unconfirms",
        json!([false, 3]),
    );
}

#[test]
fn mci_unknown_non_member_in_hole_nothing_uncounted_stays_confirmed() {
    p2c_case(
        "P2C-MCI-08",
        "mci-unknown-non-member-nothing-uncounted-stays-confirmed",
        json!([[1, 1, 90, true]]),
    );
}

#[test]
fn mci_filling_last_hole_makes_count_exact() {
    p2c_case(
        "P2C-MCI-09",
        "mci-filling-last-hole-exact",
        json!([[], 1, 1]),
    );
}

#[test]
fn mci_fill_with_count_confirms() {
    p2c_case(
        "P2C-MCI-10",
        "mci-fill-with-count-confirms",
        json!([[[1, 29]], [4, 1, 40, true]]),
    );
}

// MARK: - Group 6: MessageCountersReferenceTests (2)

#[test]
fn mcr_stats_and_keys_survive_memory_cache_clear() {
    p2c_case(
        "P2C-MCR-01",
        "mcr-survive-cache-clear",
        json!([[3, 1, 120, true], true, [[1, 100]], 4]),
    );
}

#[test]
fn mcr_random_sessions_agree_with_server() {
    p2c_case("P2C-MCR-02", "mcr-random-sessions", json!([4588, true, []]));
}

// MARK: - Group 7: MessageHistoryReadStateTableTests (9)

#[test]
fn rst_delete_more_unread_stores_zero_and_invalidates() {
    p2c_case("P2C-RST-01", "rst-delete-more-unread", json!([true, 0, 0]));
}

#[test]
fn rst_delete_fewer_unread_subtracts() {
    p2c_case(
        "P2C-RST-02",
        "rst-delete-fewer-unread",
        json!([false, 2, 2]),
    );
}

#[test]
fn rst_interactive_read_past_stored_top_at_server_top() {
    p2c_case(
        "P2C-RST-03",
        "rst-interactive-past-stored-at-server-top",
        json!([0, ["idBased", 12, 0, 12, 0, false], true, 0]),
    );
}

#[test]
fn rst_interactive_read_past_stored_top_short_of_server_top() {
    p2c_case(
        "P2C-RST-04",
        "rst-interactive-past-stored-short-of-server",
        json!([2]),
    );
}

#[test]
fn rst_interactive_read_below_mark_leaves_in_place() {
    p2c_case("P2C-RST-05", "rst-interactive-below-mark", json!([true, 1]));
}

#[test]
fn rst_server_read_past_stored_top_subtracts_stored() {
    p2c_case(
        "P2C-RST-06",
        "rst-server-read-past-stored-top",
        json!([1, false]),
    );
}

#[test]
fn rst_remove_more_unread_leaves_zero_and_schedules_validation() {
    p2c_case(
        "P2C-RST-07",
        "rst-remove-more-unread-schedules-validation",
        json!([null, 0, "validate"]),
    );
}

#[test]
fn rst_older_incoming_read_never_lowers_local_mark() {
    p2c_case(
        "P2C-RST-08",
        "rst-older-incoming-never-lowers-mark",
        json!([25, 0]),
    );
}

#[test]
fn rst_read_over_maximal_mark_clears_without_overflow() {
    p2c_case(
        "P2C-RST-09",
        "rst-read-over-maximal-mark",
        json!([["idBased", 2147483647, 0, 30, 0, false], true, 0]),
    );
}

// MARK: - Group 8: NonMemberChannelReadStateTests (6)

#[test]
fn nmc_posts_after_non_member_state_not_counted() {
    p2c_case("P2C-NMC-01", "nmc-posts-non-member-not-counted", json!([0]));
}

#[test]
fn nmc_posts_after_legacy_reset_counted() {
    p2c_case("P2C-NMC-02", "nmc-posts-legacy-reset-counted", json!([8]));
}

#[test]
fn nmc_history_view_non_member_no_read_index() {
    p2c_case(
        "P2C-NMC-03",
        "nmc-history-view-non-member",
        json!([5, true]),
    );
}

#[test]
fn nmc_history_view_legacy_reset_has_read_index() {
    p2c_case(
        "P2C-NMC-04",
        "nmc-history-view-legacy-reset",
        json!([5, true]),
    );
}

#[test]
fn nmc_interactive_read_non_member_schedules_push() {
    p2c_case(
        "P2C-NMC-05",
        "nmc-interactive-read-schedules-push",
        json!([true, "push"]),
    );
}

#[test]
fn nmc_server_reset_replaces_non_member_state() {
    p2c_case(
        "P2C-NMC-06",
        "nmc-server-reset-replaces",
        json!([["idBased", 0, 0, 6, 5, false], true, 6]),
    );
}

// MARK: - Group 9: ProvedIndexRulesTests (20)

#[test]
fn pir_index_answers_through_bindings() {
    p2c_case(
        "P2C-PIR-01",
        "pir-index-bindings",
        json!([["setAnchor 12", "add 0/0 13-19", "noteStored 20"]]),
    );
}

#[test]
fn pir_every_decision_answers_through_bindings() {
    p2c_case(
        "P2C-PIR-02",
        "pir-every-decision-bindings",
        json!([
            ["addEverywhere 3-5"],
            ["addThreadEverywhere 11 3-5"],
            ["addIn 11/4 3-5"],
            [],
            ["removeEverywhere 3-5"],
            ["removeThreadEverywhere 11 3-5"],
            ["removeIn 11/4 3-5"],
            ["addEverywhere 2-9", "add 11/0 5-9", "addThreadTags 11 2-9"],
            [
                "removeEverywhere 1-4",
                "removeIn 0/4 1-4",
                "removeIn 11/0 1-4"
            ],
            ["removeThreadEverywhere 11 1-4"],
            ["setAnchor 5"],
            ["setAnchor 4", "setAnchor 6"],
            ["setMark 11 7"],
            [],
            ["add 0/4 4-8"],
            ["noteStored 9"],
            ["add 0/0 4-8", "noteStored 9"],
            [
                "noteCleared",
                "removeEverywhere 1-9",
                "removeWritten 1-9",
                "dropMarks 0",
                "setAnchor 9"
            ],
            ["noteCleared", "dropMarks 0"],
            ["dropMarks 0", "addEverywhere 1-7", "noteCleared"],
            [
                "dropMarks 11",
                "add 0/0 5-5",
                "add 11/0 5-5",
                "add 11/4 5-5",
                "add 0/4 5-5",
                "noteDeleted 5"
            ],
            ["setAnchor 5"],
            ["noteStored 7", "add 0/0 1-6", "addIn 11/0 3-4"],
            [
                "setAnchor 3",
                "noteStored 12",
                "noteStored 13",
                "add 0/0 4-11",
                "add 0/0 4-12",
                "addIn 11/0 8-9"
            ],
            [
                "setAnchor 3",
                "noteStored 12",
                "noteStored 13",
                "add 0/0 4-11",
                "add 0/0 4-12",
                "addIn 11/0 9-9"
            ]
        ]),
    );
}

#[test]
fn pir_view_reads_anchor_after_seed() {
    p2c_case(
        "P2C-PIR-03",
        "pir-view-anchor-after-seed",
        json!([
            true,
            0,
            1,
            3,
            null,
            ["add 0/0 4-6", "noteStored 7"],
            true,
            true
        ]),
    );
}

#[test]
fn pir_view_reads_newest_before_rows() {
    p2c_case(
        "P2C-PIR-04",
        "pir-view-newest-before-rows",
        json!([
            true,
            0,
            2,
            10,
            12,
            null,
            ["setAnchor 12", "add 0/0 13-19", "noteStored 20"],
            true,
            true
        ]),
    );
}

#[test]
fn pir_view_reads_lowest_hole_above_anchor() {
    p2c_case(
        "P2C-PIR-05",
        "pir-view-lowest-hole-above-anchor",
        json!([
            true,
            0,
            2,
            10,
            14,
            12,
            ["setAnchor 11", "add 0/0 12-29", "noteStored 30"],
            true,
            true
        ]),
    );
}

#[test]
fn pir_view_reads_lowest_hole_above_batch() {
    p2c_case(
        "P2C-PIR-06",
        "pir-view-lowest-hole-above-batch",
        json!([
            true,
            0,
            3,
            5,
            20,
            6,
            14,
            [
                "removeEverywhere 6-10",
                "noteStored 6",
                "noteStored 7",
                "noteStored 8",
                "noteStored 9",
                "noteStored 10",
                "setAnchor 10",
                "setAnchor 13"
            ],
            true,
            true
        ]),
    );
}

#[test]
fn pir_view_reads_threads_and_marks_without_anchor() {
    p2c_case(
        "P2C-PIR-07",
        "pir-view-threads-and-marks-without-anchor",
        json!([
            true,
            0,
            2,
            0,
            null,
            null,
            ["7:3", "9:0", "11:0"],
            [
                "addEverywhere 1-9",
                "add 7/0 4-9",
                "addThreadTags 7 1-9",
                "add 9/0 1-9",
                "addThreadTags 9 1-9",
                "add 11/0 1-9",
                "addThreadTags 11 1-9"
            ],
            true,
            true
        ]),
    );
}

#[test]
fn pir_apply_adds_below_message_in_every_space() {
    p2c_case(
        "P2C-PIR-08",
        "pir-apply-adds-below-message-every-space",
        json!([
            true,
            0,
            2,
            [[2, 4]],
            [
                "add 0/0 4-8",
                "noteStored 9",
                "add 7/0 4-8",
                "add 7/2 4-8",
                "add 7/4 4-8",
                "add 0/2 4-8",
                "add 0/4 4-8"
            ],
            true
        ]),
    );
}

#[test]
fn pir_apply_add_everywhere_records_hole_addition() {
    p2c_case(
        "P2C-PIR-09",
        "pir-apply-add-everywhere-records-addition",
        json!([true, 0, 1, "addEverywhere 1-4", true, true]),
    );
}

#[test]
fn pir_apply_removes_over_in_order_batch() {
    p2c_case(
        "P2C-PIR-10",
        "pir-apply-removes-over-in-order-batch",
        json!([
            true,
            0,
            3,
            [false, false, false, false, false, false, true],
            [
                "removeEverywhere 4-10",
                "removeThreadEverywhere 7 4-10",
                "removeThreadEverywhere 7 4-10",
                "removeThreadEverywhere 7 4-10",
                "removeThreadEverywhere 7 4-10",
                "noteStored 4",
                "noteStored 5",
                "noteStored 6",
                "noteStored 7",
                "noteStored 8",
                "noteStored 9",
                "setAnchor 10",
                "removeEverywhere 10-2147483646"
            ],
            true
        ]),
    );
}

#[test]
fn pir_apply_set_anchor() {
    p2c_case(
        "P2C-PIR-11",
        "pir-apply-set-anchor",
        json!([true, 0, 2, [true], ["setAnchor 6"], true, true]),
    );
}

#[test]
fn pir_apply_empty_range_writes_nothing() {
    p2c_case(
        "P2C-PIR-12",
        "pir-apply-empty-range-writes-nothing",
        json!([
            true,
            0,
            2,
            [
                "add 0/0 1-0",
                "noteStored 1",
                "add 7/0 1-0",
                "add 7/2 1-0",
                "add 0/2 1-0"
            ],
            true,
            true,
            true
        ]),
    );
}

#[test]
fn pir_every_rule_kind_decided_by_lean() {
    p2c_case(
        "P2C-PIR-13",
        "pir-every-rule-kind-decided-by-lean",
        json!([
            true,
            0,
            [
                "closeRange",
                "raiseAnchor",
                "closeRange",
                "raiseAnchor",
                "inOrder",
                "random",
                "upper",
                "fill",
                "random",
                "addHole",
                "addHole",
                "addHole",
                "addHoleEverywhere",
                "closeRange",
                "closeRange",
                "historyStart",
                "raiseAnchor",
                "historyStart",
                "raiseAnchor",
                "retag",
                "sentInPlace",
                "raiseAnchor",
                "sentInPlace",
                "raiseAnchor",
                "raiseMark",
                "clear",
                "clear",
                "clearTo",
                "raiseAnchor",
                "writeAnchor",
                "raiseAnchor",
                "writeAnchor",
                "random",
                "writeAnchor",
                "writeAnchor"
            ],
            true
        ]),
    );
}

#[test]
fn pir_fill_mark_raise_initializes_thread_where_swift_reads() {
    p2c_case(
        "P2C-PIR-14",
        "pir-fill-mark-raise-initializes-thread",
        json!([true, 0, [["setMark 2 6"], ["setMark 3 6"]], true, true]),
    );
}

#[test]
fn pir_mixed_batch_decides_per_chat() {
    p2c_case(
        "P2C-PIR-15",
        "pir-mixed-batch-decides-per-chat",
        json!([
            true,
            0,
            8,
            ["random 1/0: [5, 9]", "random 2/0: [4]"],
            ["inOrder 1/0: [10, 11]", "inOrder 2/0: [5]"],
            ["upper 1/0: [14]", "upper 2/0: [8]"],
            ["fill 1/0: [12]", "fill 2/0: [6]"]
        ]),
    );
}

#[test]
fn pir_edge_ids_write_nothing_extra() {
    p2c_case(
        "P2C-PIR-16",
        "pir-edge-ids-write-nothing-extra",
        json!([
            true,
            0,
            [
                [
                    "addEverywhere 1-0",
                    "noteStored 1",
                    "noteStored 2",
                    "noteStored 3",
                    "noteStored 4",
                    "noteStored 5",
                    "setAnchor 5",
                    "removeEverywhere 5-2147483646"
                ],
                [],
                ["add 0/0 6-5", "noteStored 6", "setAnchor 6"],
                ["add 0/0 7-2147483645", "noteStored 2147483646"],
                [
                    "removeEverywhere 7-2147483646",
                    "setAnchor 2147483646",
                    "removeEverywhere 2147483646-2147483646"
                ]
            ],
            true,
            true
        ]),
    );
}

#[test]
fn pir_thread_ids_round_trip() {
    p2c_case(
        "P2C-PIR-17",
        "pir-thread-ids-round-trip",
        json!([
            true,
            0,
            4,
            [1099511627783_i64, 0],
            [1099511627783_i64],
            true,
            true,
            true
        ]),
    );
}

#[test]
fn pir_newest_is_highest_id_whatever_date() {
    p2c_case(
        "P2C-PIR-18",
        "pir-newest-highest-id-whatever-date",
        json!([
            true,
            0,
            ["add 0/0 11-10", "noteStored 11", "setAnchor 11"],
            true
        ]),
    );
}

#[test]
fn pir_benchmark_large_chat() {
    p2c_case(
        "P2C-PIR-19",
        "pir-benchmark-large-chat",
        json!([0, 20, true, true]),
    );
}

#[test]
fn pir_benchmark_every_rule() {
    p2c_case(
        "P2C-PIR-20",
        "pir-benchmark-every-rule",
        json!([[], 0, [], 0, [], true, true]),
    );
}

// MARK: - Group 10: ProvedIndexTrustedRowsTests (8)

#[test]
fn pitr_harness_counts_what_it_builds() {
    p2c_case("P2C-PITR-01", "pitr-harness-counts", json!([2510, 64, 29]));
}

#[test]
fn pitr_hole_reads_are_models_views() {
    let mut rows = vec![];
    for (i, (start, end)) in [
        (0, 1004),
        (1004, 2008),
        (2008, 3012),
        (3012, 4016),
        (4016, 5020),
    ]
    .into_iter()
    .enumerate()
    {
        if i > 0 {
            push(
                &mut rows,
                "P2C-PITR-02",
                json!(["restart"]),
                json!([]),
                json!([]),
            );
        }
        push(
            &mut rows,
            "P2C-PITR-02",
            json!(["p2indexc", "pitr-hole-reads", start, end]),
            json!([16064, []]),
            json!([]),
        );
    }
    check(rows);
}

#[test]
fn pitr_mark_read_is_models_view() {
    p2c_case("P2C-PITR-03", "pitr-mark-read", json!([2536, []]));
}

#[test]
fn pitr_fill_read_is_models_view() {
    let mut rows = vec![];
    for space_idx in 0..7 {
        if space_idx > 0 {
            push(
                &mut rows,
                "P2C-PITR-04",
                json!(["restart"]),
                json!([]),
                json!([]),
            );
        }
        push(
            &mut rows,
            "P2C-PITR-04",
            json!(["p2indexc", "pitr-fill-read", space_idx]),
            json!([256, []]),
            json!([]),
        );
    }
    check(rows);
}

#[test]
fn pitr_space_reads_are_models_views() {
    p2c_case("P2C-PITR-05", "pitr-space-reads", json!([3840, []]));
}

#[test]
fn pitr_one_space_primitives_are_apply() {
    let mut rows = vec![];
    let mut first = true;
    for make in ["add", "addIn", "removeIn"] {
        for group in ["main", "threadOwn", "custom"] {
            for (start, end) in [(0, 16), (16, 32), (32, 48), (48, 64)] {
                if !first {
                    push(
                        &mut rows,
                        "P2C-PITR-06",
                        json!(["restart"]),
                        json!([]),
                        json!([]),
                    );
                }
                first = false;
                push(
                    &mut rows,
                    "P2C-PITR-06",
                    json!(["p2indexc", "pitr-one-space", make, group, start, end]),
                    json!([928, []]),
                    json!([]),
                );
            }
        }
        for (other, expected) in [("other1", 1024), ("other2", 1024), ("other3", 232)] {
            push(
                &mut rows,
                "P2C-PITR-06",
                json!(["restart"]),
                json!([]),
                json!([]),
            );
            push(
                &mut rows,
                "P2C-PITR-06",
                json!(["p2indexc", "pitr-one-space", make, other]),
                json!([expected, []]),
                json!([]),
            );
        }
    }
    check(rows);
}

#[test]
fn pitr_many_space_primitives_are_apply() {
    let mut rows = vec![];
    for (group, expected) in [
        (0, 1024),
        (1, 608),
        (2, 1024),
        (3, 1024),
        (4, 1024),
        (5, 1024),
        (6, 512),
    ] {
        if group > 0 {
            push(
                &mut rows,
                "P2C-PITR-07",
                json!(["restart"]),
                json!([]),
                json!([]),
            );
        }
        push(
            &mut rows,
            "P2C-PITR-07",
            json!(["p2indexc", "pitr-many-space", group]),
            json!([expected, []]),
            json!([]),
        );
    }
    check(rows);
}

#[test]
fn pitr_anchor_mark_and_row_primitives_are_apply() {
    p2c_case(
        "P2C-PITR-08",
        "pitr-anchor-mark-row-primitives",
        json!([110, []]),
    );
}

// MARK: - Group 11: ThreadTagHoleSpacesTests (6)

#[test]
fn tths_topics_tag_space_seeded_at_first_read() {
    p2c_case(
        "P2C-TTHS-01",
        "tths-seeded-at-first-read",
        json!(["[1-100]", false, "[1-100]", true, false]),
    );
}

#[test]
fn tths_thread_hole_reaches_only_seeded_tags() {
    p2c_case(
        "P2C-TTHS-02",
        "tths-thread-hole-reaches-only-seeded",
        json!(["[]", "[10-11,15-20]", "[10-11,15-20]", false, "[1-100]"]),
    );
}

#[test]
fn tths_out_of_order_store_holes_only_seeded_tags() {
    p2c_case(
        "P2C-TTHS-03",
        "tths-out-of-order-holes-only-seeded",
        json!(["[11-29]", "[11-29]", "[]", false, "[1-100]"]),
    );
}

#[test]
fn tths_gap_reaches_only_seeded_tags() {
    p2c_case(
        "P2C-TTHS-04",
        "tths-gap-reaches-only-seeded",
        json!(["[10-20]", "[10-20]", false]),
    );
}

#[test]
fn tths_write_naming_tag_space_seeds_it_first() {
    p2c_case(
        "P2C-TTHS-05",
        "tths-write-naming-tag-seeds-first",
        json!(["[1-100]", false, true, "[51-100]", true, "[1-100]"]),
    );
}

#[test]
fn tths_tag_space_seeded_once_across_upgrade_and_reopen() {
    p2c_case(
        "P2C-TTHS-06",
        "tths-seeded-once-upgrade-reopen",
        json!(["[1-100]", "[1-100]", false, "[1-100]", "[]", "[]"]),
    );
}
