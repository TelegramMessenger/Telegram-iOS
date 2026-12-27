mod common;

#[test]
fn anchor_raises_stop_at_holes_and_never_lower_existing_values() {
    let actual = common::run(
        "Index",
        &[
            "raise - 90 -",
            "raise 10 90 12",
            "raise 10 90 11",
            "raise 31 30 -",
            "anchor 35 50 41 38",
            "anchor 80 60 - 63",
        ],
    );

    assert_eq!(
        actual,
        [
            "-",
            "anchor:11",
            "-",
            "-",
            "anchor:38|anchor:40",
            "anchor:63"
        ]
    );
}

#[test]
fn fill_marks_require_complete_coverage_and_close_reaching_top() {
    let actual = common::run(
        "Index",
        &[
            "mark 10 12 7 20 18-20,15-16 13-14,17-17",
            "mark 10 12 7 20 18-20,15-16 13-14",
            "mark 10 12 7 20 13-19 20-20",
            "mark - 20 7 20 1-20 -",
            "mark - 0 7 1 1-1 -",
        ],
    );

    assert_eq!(actual, ["mark:7:20", "-", "-", "-", "mark:7:1"]);
}

#[test]
fn random_store_skips_held_and_duplicate_ids_and_preserves_fanout_order() {
    let actual = common::run(
        "Index",
        &[
            "random 8 10 - - - 12:0:0:-:-,12:0:5:2:-,7:1:5:2:-,11:0:0:-:-",
            "random 0 - - - - 1:0:4:2:3",
        ],
    );

    assert_eq!(actual, [
        "anchor:10|add:0:0:0:11-11|store:12|add:0:0:0:11-10|store:11",
        "add:0:0:0:1-0|store:1|add:4:0:0:1-0|add:4:2:0:1-0|add:0:0:4:1-0|add:0:2:4:1-0|add:4:0:4:1-0|add:4:2:4:1-0|add:0:2:0:1-0|anchor:1",
    ]);
}

#[test]
fn in_order_delivery_uses_batch_holes_for_its_second_raise() {
    let actual = common::run(
        "Index",
        &[
            "inorder 7 18 8 16 - 13:0:2:4:0,10:1:0:-:-",
            "inorder - - - - 3:8:0,0:2:6 1:0:0:-:-",
        ],
    );

    assert_eq!(actual, [
        "removeAll:8-13|removeThread:2:0:8-13|removeThread:2:0:8-13|removeThread:0:1:8-13|removeThread:0:1:8-13|removeThread:2:1:8-13|removeThread:2:1:8-13|store:13|anchor:13|anchor:15",
        "addAll:1-0|add:3:0:0:9-0|addTags:3:0:1-0|add:0:0:6:3-0|addTags:0:6:1-0|store:1|anchor:1|removeAll:1-2147483646",
    ]);
}

#[test]
fn upper_history_clears_respect_the_last_supported_id() {
    let actual = common::run(
        "Index",
        &[
            "upper 2147483645 2147483645 2147483647 - - 2147483646:0:0:-:-",
            "upper 2147483645 2147483645 2147483647 - - 2147483647:0:0:-:-",
        ],
    );

    assert_eq!(actual, [
        "add:0:0:0:2147483646-2147483645|store:2147483646|removeAll:2147483646-2147483646|anchor:2147483646",
        "add:0:0:0:2147483646-2147483646|store:2147483647|removeAll:2147483647-2147483646",
    ]);
}

#[test]
fn fills_use_the_page_floor_and_keep_named_empty_writes() {
    let actual = common::run(
        "Index",
        &[
            "fill 6 9 7 0:0:0 9 0 20-30 8:0:0:2:-,9:1:0:-:-",
            "fill 5 5 - 4:0:0 6 9 6-12 6:0:4:2:1",
        ],
    );

    assert_eq!(
        actual,
        [
            "store:8|add:0:0:0:10-7|add:0:2:0:7-19",
            "store:6|addIn:4:0:0:10-5|anchor:6",
        ]
    );
}

#[test]
fn hole_and_history_start_writes_keep_their_exact_scope() {
    let actual = common::run(
        "Index",
        &[
            "add 3:0:0 5 5",
            "close 3:0:2 5 5",
            "close 0:3:0 9 8",
            "fan 5 8 1:6:0,0:10:3",
            "start 0 1 4:0:0,0:3:0",
            "start 4 6 -",
        ],
    );

    assert_eq!(
        actual,
        [
            "addThread:3:0:5-5",
            "removeIn:3:0:2:5-5",
            "-",
            "addAll:5-8|add:1:0:0:7-8|addTags:1:0:5-8|add:0:0:3:11-8|addTags:0:3:5-8",
            "removeAll:1-0|removeIn:4:0:0:1-0|removeIn:0:3:0:1-0",
            "removeThread:4:0:1-5",
        ]
    );
}

#[test]
fn retag_and_sent_decisions_require_their_expected_store_state() {
    let actual = common::run(
        "Index",
        &[
            "retag 5 7:1:0:-:- 0:2:0,4:0:0",
            "retag 5 7:0:0:-:- 0:2:0,4:0:0",
            "sent 5 1 7:0:0:2:-",
            "sent 5 0 7:0:0:2:-",
            "sent 5 0 7:1:0:2:-",
            "sent 5 1 7:0:0:2:-,8:0:0:-:-",
        ],
    );

    assert_eq!(
        actual,
        [
            "add:0:2:0:6-6|add:4:0:0:6-6",
            "-",
            "store:7",
            "add:0:0:0:6-6|store:7|add:0:2:0:6-6",
            "-",
            "-",
        ]
    );
}

#[test]
fn clears_distinguish_claimed_top_whole_chat_and_thread_writes() {
    let actual = common::run(
        "Index",
        &[
            "clearto 0 23 - - -",
            "clearto 9 23 22 - -",
            "clear 0 2147483647 42 2:12:0,0:21:4 -",
            "clear 4 52 60 - 7:1:4:2:-,4:1:4:-:-",
            "clear 4 52 60 - -",
        ],
    );

    assert_eq!(actual, [
        "clear|drop:0",
        "clear|removeAll:1-9|removeWritten:1-9|drop:0|anchor:23",
        "drop:0|addAll:1-2147483646|add:2:0:0:1-2147483646|addTags:2:0:1-2147483646|add:0:0:4:1-2147483646|addTags:0:4:1-2147483646|clear",
        "drop:4|add:0:0:0:4-7|add:4:0:0:4-7|add:4:2:0:4-7|add:0:2:0:4-7|add:0:0:0:4-7|add:4:0:0:4-7|delete:7|delete:4",
        "drop:4",
    ]);
}

#[test]
fn repeat_random_batches_preserve_unique_rows_and_seeded_holes() {
    let actual = common::run("Index", &[
        "state 10 10:0:-:- 16-20 4:0:0=18-20;4:2:0=18-20;0:2:0=18-20 4:0:0,4:2:0,0:2:0 random~12:4:2:-,12:4:2:-,10:0:-:-,11:4:2:- random~12:4:2:-,11:4:2:-",
    ]);

    assert_eq!(actual, [concat!(
        "anchor=10;rows=10,12,11;main=11-11,16-20;4:0:0+=11-11,18-20;4:2:0+=11-11,18-20;0:2:0+=11-11,18-20|",
        "anchor=10;rows=10,12,11;main=11-11,16-20;4:0:0+=11-11,18-20;4:2:0+=11-11,18-20;0:2:0+=11-11,18-20",
    )]);
}

#[test]
fn in_order_delivery_closes_only_the_batch_and_keeps_held_rows() {
    let actual = common::run("Index", &[
        "state 5 5:0:-:-,11:0:-:- 6-7,10-12 2:0:0=6-13;2:2:0=6-13;0:2:0=6-13 2:0:0,2:2:0,0:2:0 inorder~8:2:2:-,9:2:2:- inorder~8:2:2:-",
    ]);

    assert_eq!(
        actual,
        [concat!(
            "anchor=9;rows=5,11,8,9;main=10-12;2:0:0+=10-13;2:2:0+=10-13;0:2:0+=10-13|",
            "anchor=9;rows=5,11,8,9;main=10-12;2:0:0+=10-13;2:2:0+=10-13;0:2:0+=10-13",
        )]
    );
}

#[test]
fn upper_replay_and_in_order_delivery_close_different_ranges() {
    let actual = common::run("Index", &[
        "state 10 10:0:-:-,12:0:-:- 11-20 0:2:0=11-20 0:2:0 upper~12:0:-:- upper~11:0:2:- inorder~11:0:2:-",
    ]);

    assert_eq!(
        actual,
        [concat!(
            "anchor=10;rows=10,12;main=11-11;0:2:0+=11-11|",
            "anchor=10;rows=10,12,11;main=11-11;0:2:0+=11-11|",
            "anchor=12;rows=10,12,11;main=;0:2:0+=",
        )]
    );
}

#[test]
fn named_fill_seeds_a_tag_so_later_thread_closure_reaches_it() {
    let actual = common::run("Index", &[
        "state 10 10:0:-:-,11:4:2:- 11-14 - 4:2:0 fill~4:2:0~11-15~11:4:2:-,12:4:2:- close~4:0:0~11-12",
        "state 10 10:0:-:-,11:4:2:- 11-14 - 4:2:0 close~4:0:0~11-12",
    ]);

    assert_eq!(
        actual,
        [
            concat!(
                "anchor=10;rows=10,11,12;main=11-14;4:2:0+=1-2147483646|",
                "anchor=10;rows=10,11,12;main=11-14;4:2:0+=1-10,13-2147483646",
            ),
            "anchor=10;rows=10,11;main=11-14;4:2:0-=1-2147483646",
        ]
    );
}

#[test]
fn history_start_keeps_custom_holes_and_limits_thread_start_scope() {
    let actual = common::run(
        "Index",
        &["state 8 8:4:-:- 1-10 4:0:0=1-20;0:0:2=1-20 4:0:0,0:0:2 start~0~6 start~4~11"],
    );

    assert_eq!(
        actual,
        [concat!(
            "anchor=8;rows=8;main=6-10;4:0:0+=6-20;0:0:2+=1-20|",
            "anchor=8;rows=8;main=6-10;4:0:0+=11-20;0:0:2+=1-20",
        )]
    );
}
