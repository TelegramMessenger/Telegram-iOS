mod common;

#[test]
fn request_bounds_keep_both_endpoints_at_the_history_limits() {
    let actual = common::run(
        "History",
        &[
            "bounds 1 1 3",
            "bounds 2147483646 2147483647 255",
            "bounds 2147483647 1 67",
            "bounds 88 44 6",
        ],
    );
    assert_eq!(
        actual,
        [
            "1,-3,3,2,0,1,1",
            "2147483645,-100,100,2147483647,2147483645,2147483646,2147483646",
            "2147483647,0,67,2147483647,0,1,2147483646",
            "89,0,6,89,44,44,88"
        ]
    );
}

#[test]
fn centered_requests_halve_the_capped_limit_with_integer_rounding() {
    let actual = common::run(
        "History",
        &["bounds 1 * 1", "bounds 50 * 99", "bounds 90 * 201"],
    );
    assert_eq!(
        actual,
        [
            "1,0,1,2147483647,0,1,2147483646",
            "50,-49,99,2147483647,0,1,2147483646",
            "90,-50,100,2147483647,0,1,2147483646"
        ]
    );
}

#[test]
fn unsorted_range_pages_close_to_the_farthest_id_in_scan_direction() {
    let actual = common::run(
        "History",
        &[
            "close 5 80 9 plain 18,61,22 - - exact",
            "close 80 5 9 plain 18,61,22 - - exact",
            "close 5 80 9 implicit 18,61,22 - - exact",
            "close 5 80 9 occupied - - - exact",
            "close 5 80 9 plain - - - exact",
        ],
    );
    assert_eq!(actual, ["5..61", "18..80", "5..80", "81..80", "5..80"]);
}

#[test]
fn sparse_exhaustion_threshold_is_strictly_below_half_the_requested_count() {
    let actual = common::run(
        "History",
        &[
            "close 30 * 9 sparse 32,35,33 - - exact",
            "close 30 * 9 sparse 32,35,33,34 - - exact",
            "close 30 * 9 occupied - - - exact",
            "close 30 * 1 sparse 28 - - exact",
        ],
    );
    assert_eq!(
        actual,
        [
            "1..2147483646",
            "30..35",
            "2147483647..2147483646",
            "28..30"
        ]
    );
}

#[test]
fn only_exact_position_facts_with_a_present_anchor_extend_to_the_top() {
    let actual = common::run(
        "History",
        &[
            "close 30 * 12 infer 31,30,29,39 16 3 exact",
            "close 30 * 12 infer 31,30,29,39 16 2 exact",
            "close 30 * 12 infer 31,28,29,39 16 3 exact",
            "close 30 * 12 infer 31,30,29,39 4 3 inexact",
            "close 30 * 12 infer 31,30,29,39 4 3 exact",
        ],
    );
    assert_eq!(
        actual,
        [
            "29..2147483646",
            "29..39",
            "28..39",
            "29..39",
            "1..2147483646"
        ]
    );
}

#[test]
fn confirmation_cuts_both_sides_and_zero_budget_still_checks_one_id() {
    let actual = common::run(
        "History",
        &[
            "plan 50 * 1 100 2 70,46,51,49,56",
            "plan 90 10 10 90 0 89,67,88",
            "plan 10 90 10 90 5 89,67,88",
            "plan 10 90 10 90 1 -",
        ],
    );
    assert_eq!(
        actual,
        ["49,51:47..55", "89:89..90", "67,88,89:10..90", ":10..90"]
    );
}

#[test]
fn stale_answers_and_out_of_phase_confirmations_cannot_commit_a_page() {
    let actual = common::run(
        "History",
        &[
            "flow check want page:0:28,36 page:0:99 gone:1:32 stored:1:32,29 gone:2:32 apply:3",
            "flow check want page:0:28,36 stored:1:32 drop gone:2:32 want",
        ],
    );
    assert_eq!(
        actual,
        [
            "send0:30|read1:28..36:28,36|-|-|confirm2:29,32|commit3:73:28..36:32|timer4:20000",
            "send0:30|read1:28..36:28,36|confirm2:32|cancel2|-|send3:30"
        ]
    );
}

#[test]
fn not_modified_commits_without_content_and_withdrawal_leaves_a_commit_running() {
    let actual = common::run(
        "History",
        &[
            "flow check want unchanged:0 stored:1:- drop apply:2 fire:3",
            "flow direct want page:0:- drop apply:1 fire:2",
        ],
    );
    assert_eq!(
        actual,
        [
            "send0:30|read1:1..2147483646:|commit2:-:1..2147483646:|-|timer3:20000|-",
            "send0:30|commit1:73:1..2147483646:|-|timer2:20000|-"
        ]
    );
}

#[test]
fn raced_commit_preserves_retry_history_and_obsolete_timers_do_nothing() {
    let actual = common::run(
        "History",
        &[
            "flow direct want fail:0 fire:1 page:2:29 race:3 fire:1 fire:4",
            "flow direct want unavailable:0 reset fire:1",
            "flow direct want fail:0 drop fire:1 want fail:2",
        ],
    );
    assert_eq!(
        actual,
        [
            "send0:30|timer1:200|send2:30|commit3:73:29..30:|timer4:400|-|send5:30",
            "send0:30|timer1:20000|send2:30|-",
            "send0:30|timer1:200|-|-|send2:30|timer3:200"
        ]
    );
}

#[test]
fn independent_peer_thread_and_space_keys_run_while_another_anchor_waits() {
    let actual = common::run(
        "History",
        &[
            "flow direct want want:view:17:-:0:40 want:view:17:5:0:50 want:view:17:-:1:60 want:view:18:-:0:70 unavailable:0",
            "flow direct want want:view:17:-:0:40 want:view:17:-:0:50 fail:0",
        ],
    );
    assert_eq!(
        actual,
        [
            "send0:30|-|send1:50|send2:60|send3:70|timer4:20000+send5:40",
            "send0:30|-|-|timer1:200+send2:50"
        ]
    );
}

#[test]
fn higher_priority_sources_preempt_in_order_then_resume_the_best_waiter() {
    let actual = common::run(
        "History",
        &[
            "flow direct want:validation:17:-:0:1 want:preload:17:-:0:2 want:thread:17:-:0:3 want:sparse:17:-:0:4 want want:opener:17:-:0:6 denied:5",
            "flow direct want:preload:17:-:0:30 want drop page:0:31 apply:1",
        ],
    );
    assert_eq!(
        actual,
        [
            "send0:1|cancel0+send1:2|cancel1+send2:3|cancel2+send3:4|cancel3+send4:30|cancel4+send5:6|timer6:20000+send7:30",
            "send0:30|-|-|commit1:73:30..31:|timer2:20000"
        ]
    );
}

#[test]
fn preload_slots_are_reused_on_cancellation_without_blocking_foreground_work() {
    let actual = common::run(
        "History",
        &[
            "flow direct want:preload:1:-:0:11 want:preload:2:-:0:12 want:preload:3:-:0:13 want:preload:4:-:0:14 want drop:preload:2:-:0:12 page:1:12",
        ],
    );
    assert_eq!(
        actual,
        ["send0:11|send1:12|send2:13|-|send3:30|cancel1+send4:14|-"]
    );
}

#[test]
fn opener_ends_a_guarded_pause_but_cannot_preempt_an_inflight_commit() {
    let actual = common::run(
        "History",
        &[
            "flow direct want page:0:32 guarded:1 want:opener:17:-:0:30 fire:2",
            "flow direct want page:0:32 want:opener:17:-:0:90 stale:1",
            "flow direct want fail:0 want:opener:17:-:0:30 fire:1",
        ],
    );
    assert_eq!(
        actual,
        [
            "send0:30|commit1:73:30..32:|timer2:20000|send3:30|-",
            "send0:30|commit1:73:30..32:|-|timer2:20000+send3:90",
            "send0:30|timer1:200|-|send2:30"
        ]
    );
}

#[test]
fn failed_confirmation_does_not_commit_and_late_results_cannot_revive_it() {
    let actual = common::run(
        "History",
        &[
            "flow check want page:0:35 confirmFail:1 stored:1:34 confirmFail:2 gone:2:34 fire:3",
            "flow check want page:0:35 stored:1:34 confirmDenied:2 gone:2:34 reset",
            "flow check want fail:0 fire:1 page:2:35 stored:3:34 confirmFail:4",
        ],
    );
    assert_eq!(
        actual,
        [
            "send0:30|read1:30..35:35|-|confirm2:34|timer3:200|-|send4:30",
            "send0:30|read1:30..35:35|confirm2:34|timer3:20000|-|send4:30",
            "send0:30|timer1:200|send2:30|read3:30..35:35|confirm4:34|timer5:400"
        ]
    );
}

#[test]
fn flood_wait_uses_transient_retry_history_and_a_definite_error_resets_it() {
    let actual = common::run(
        "History",
        &["flow direct want flood:0:60 fire:1 flood:2:1 fire:3 denied:4 fire:5 fail:6"],
    );
    assert_eq!(
        actual,
        ["send0:30|timer1:200|send2:30|timer3:400|send4:30|timer5:20000|send6:30|timer7:200"]
    );
}

#[test]
fn host_preserves_full_candidate_range_and_absent_payload_through_confirmation() {
    let steps = "host want unchanged:0 stored:1:7,9 gone:2:7 apply:3";
    let actual = common::run("History", &[steps]);
    assert_eq!(
        actual,
        [concat!(
            "send0:17:30,-4,9,2147483647,0,1,2147483646|read1:17:1..2147483646::-|",
            "confirm2:17:9,7:-|commit3:17:1..2147483646:7:-|timer4:20000"
        )]
    );
}

#[test]
fn host_cancels_the_active_retry_and_never_reuses_a_dropped_token() {
    let actual = common::run(
        "History",
        &["host want fail:0 fire:1 drop", "host want drop want"],
    );
    assert_eq!(actual, [
        "send0:17:30,-4,9,2147483647,0,1,2147483646|timer1:200|send2:17:30,-4,9,2147483647,0,1,2147483646|cancel2",
        "send0:17:30,-4,9,2147483647,0,1,2147483646|cancel0|send1:17:30,-4,9,2147483647,0,1,2147483646"
    ]);
}
