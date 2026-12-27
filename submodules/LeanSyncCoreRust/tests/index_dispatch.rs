mod common;

#[test]
fn pts_and_qts_dispatch_preserves_peer_handles_and_original_update_order() {
    let actual = common::run(
        "IndexDispatch",
        &["pts:0", "qts:0", "pts:18446744073709551616"],
    );
    assert_eq!(
        actual,
        [
            "pts [0,9] peers=29 reset=false",
            "qts [9,0] peers=31 reset=false",
            "pts [18446744073709551616,9] peers=29 reset=false"
        ]
    );
}

#[test]
fn sequenced_groups_distinguish_dates_spans_and_empty_containers() {
    assert_eq!(
        common::run("IndexDispatch", &["seq:77", "date:77", "advance:77"]),
        [
            "seq [77,9] last=17 count=2 date=101 peers=37 reset=false",
            "date [] date=77 peers=41 reset=false",
            "advance last=77 count=3 peers=43 reset=false"
        ]
    );
}

#[test]
fn covered_session_reset_is_distinct_from_a_poll_triggering_reset() {
    assert_eq!(
        common::run("IndexDispatch", &["resets:0"]),
        ["reset reset=true|covered reset=false"]
    );
}

#[test]
fn dispatch_distinguishes_thread_fanout_from_named_tag_seeding_and_closure() {
    assert_eq!(
        common::run(
            "IndexDispatch",
            &["thread:11", "named:11", "thread:4", "named:4"]
        ),
        [
            "addThread 4/0 3..11|closeThread 4/0 5..11",
            "seed 4/3/7 3..11|close 4/3/7 5..11",
            "addThread 4/0 3..4",
            "seed 4/3/7 3..4"
        ]
    );
}

#[test]
fn hole_fanout_retains_both_global_custom_tags_and_empty_thread_intervals() {
    assert_eq!(
        common::run("IndexDispatch", &["holes:8", "holes:11"]),
        [
            "addAll 3..8|add 4/0/0 9..8|addTags 4/0 3..8|add 0/0/7 3..8|addTags 0/7 3..8",
            "addAll 3..11|add 4/0/0 9..11|addTags 4/0 3..11|add 0/0/7 3..11|addTags 0/7 3..11"
        ]
    );
}

#[test]
fn clearing_the_chat_and_deleting_a_thread_emit_different_scopes_in_apply_order() {
    assert_eq!(
        common::run(
            "IndexDispatch",
            &["clear:0", "clear:11", "clear:20", "delete:11"]
        ),
        [
            "clear|drop 0",
            "clear|closeAll 1..11|closeWritten 1..11|drop 0|anchor 15",
            "clear|closeAll 1..20|closeWritten 1..20|drop 0|anchor 20",
            "drop 4|add 0/0/0 11..11|add 4/0/0 11..11|delete 11"
        ]
    );
}

#[test]
fn sent_rows_are_bracketed_by_main_and_thread_holes_and_marks_require_coverage() {
    assert_eq!(
        common::run(
            "IndexDispatch",
            &["sent:12", "sent:7", "mark:14", "mark:15"]
        ),
        [
            "add 0/0/0 7..11|insert 12|add 4/0/0 7..11",
            "add 0/0/0 7..6|insert 7|add 4/0/0 7..6",
            "mark 4 14",
            ""
        ]
    );
}
