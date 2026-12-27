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
