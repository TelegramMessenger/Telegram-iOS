mod common;

#[test]
fn dialog_tops_respect_confirmation_and_existing_anchors() {
    let actual = common::run(
        "Writes",
        &[
            "top - 8 7 1 1",
            "top 12 - 13 0 1",
            "top 15 99 14 0 1",
            "top - - 4 0 0",
        ],
    );
    assert_eq!(
        actual,
        [
            "upper:7+hole:0/0/0:8..2147483646",
            "upper:13+all:13..12+anchor:13",
            "upper:14",
            "upper:4",
        ]
    );
}

#[test]
fn previous_state_caps_holes_and_topic_reset_preserves_tag_order() {
    let actual = common::run(
        "Writes",
        &[
            "prev 2147483646 2147483647 0",
            "prev 2147483647 - 2147483647",
            "prev 12 40 39",
            "topic 7 0 1024,3",
        ],
    );
    assert_eq!(
        actual,
        [
            "all:2147483646..2147483646+hole:0/1024/0:1..2147483646",
            "anchor:2147483647",
            "all:12..38+hole:0/1024/0:1..38",
            "hole:7/0/0:1..2147483646+hole:7/1024/0:1..2147483646+hole:7/3/0:1..2147483646",
        ]
    );
}

#[test]
fn close_expansion_keeps_newly_proven_holes_and_marks_only_the_thread_space() {
    let actual = common::run(
        "Writes",
        &[
            "close 7 0 0 5 15 4 19 1 6,10 12:13",
            "close 7 0 0 5 15 19 19 1 6,10 12:13",
            "close 7 3 0 5 15 4 19 1 6,10 12:13",
            "close 9 0 0 5 15 4 19 1 - 5:15",
        ],
    );
    assert_eq!(
        actual,
        [
            "close:7/0/0:5..11+close:7/0/0:14..15+mark:7:5..11,14..15:10",
            "close:7/0/0:5..15+mark:7:5..15:10",
            "close:7/3/0:5..11+close:7/3/0:14..15",
            "-",
        ]
    );
}

#[test]
fn expanding_a_raise_leaves_a_current_anchor_and_orders_passed_holes() {
    let actual = common::run(
        "Writes",
        &["raise 14 14 6:7", "raise - 0 1:2", "raise 4 17 5:6,12:15"],
    );
    assert_eq!(actual, ["-", "anchor:0", "all:5..6+all:12..15+anchor:17"]);
}

#[test]
fn confirming_fill_requires_candidates_and_reholes_only_inside_the_close() {
    let actual = common::run(
        "Writes",
        &[
            "fill confirm 6 9 12 normal 100 7,10 7 1 6,8,11 6,8",
            "fill confirm 6 9 12 normal 100 7,10 - 1 6,8,11 6,8",
            "fill confirm 6 9 12 normal 100 ~ 7 1 - 6,8",
            "fill confirm 6 9 12 normal 100 10 - 0 - -",
        ],
    );
    assert_eq!(actual, [
        "applied|store:0/0/0:6,8:6..9+delete:7+closeFill:0/0/0:6,10:6..9:4:0+hole:0/0/0:5..5+hole:0/0/0:10..12+hole:0/0/0:6..6+hole:0/0/0:8..8",
        "guarded",
        "guarded",
        "applied|store:0/0/0::6..9+delete:7+closeFill:0/0/0:6,10:6..9:4:0+hole:0/0/0:5..5+hole:0/0/0:10..12",
    ]);
}

#[test]
fn stale_fill_must_end_strictly_below_the_next_id() {
    let actual = common::run(
        "Writes",
        &[
            "fill chan 5 11 12 gap 12 ~ - 0 - 10",
            "fill chan 5 11 12 gap 11 ~ - 0 - 10",
            "fill chan 5 11 12 gap-kept 12 ~ - 0 - 10",
            "fill chan 7 11 12 normal 100 ~ - 0 - 10",
            "fill chan 5 11 12 shape 100 ~ - 0 - 10",
        ],
    );
    assert_eq!(
        actual,
        [
            "stale|store:0/0/0:10:5..11+unverified:10+closeFill:0/0/0:6,10:5..11:4:1",
            "raced",
            "raced",
            "guarded",
            "guarded",
        ]
    );
}

#[test]
fn main_fill_raises_only_for_the_proven_top_boundary() {
    let actual = common::run(
        "Writes",
        &[
            "fill chan 5 13 2147483646 normal 100 ~ - 0 - 6,10",
            "fill thread 5 13 2147483646 normal 100 ~ - 0 - 6,10",
            "fill chan 5 2147483647 2147483647 normal 2147483648 ~ - 0 - 10",
            "fill chan 5 2147483648 2147483648 normal 2147483649 ~ - 0 - 10",
        ],
    );
    assert_eq!(
        actual,
        [
            "applied|store:0/0/0:6,10:5..13+delete:7+closeFill:0/0/0:6,10:5..13:4:1+raise:10",
            "applied|store:7/0/0:6,10:5..13+delete:7+closeFill:7/0/0:6,10:5..13:4:1",
            "applied|store:0/0/0:10:5..2147483647+delete:7+closeFill:0/0/0:6,10:5..2147483647:4:1",
            "guarded",
        ]
    );
}

#[test]
fn account_chat_reset_keeps_tail_when_it_is_past_the_answer() {
    let actual = common::run(
        "Writes",
        &[
            "reset chat 4 30 26,30 18 18,21,17",
            "reset chat-past 4 30 26,30 18 18,21,17",
            "reset chat - 5 5 0 -",
        ],
    );
    assert_eq!(actual, [
        "all:1..2147483646+drop|upper:18,21,17|received:26,30+close:0/0/0:21..2147483646|anchor:21|-",
        "all:1..2147483646+drop|random:18,21,17|-|anchor:30|-",
        "all:1..2147483646+drop|-|received:5|-|-",
    ]);
}

#[test]
fn account_channel_reset_tracks_close_and_unverified_calls_in_their_phases() {
    let actual = common::run(
        "Writes",
        &[
            "reset channel-at 32 21 - 18 18,21,17",
            "reset channel-at 32 22 22 18 18,21,17",
            "reset channel-fresh-stored - - - 18 18",
            "reset channel-fresh-empty - - - 18 18",
            "reset channel-no-top 4 10 - 0 -",
        ],
    );
    assert_eq!(
        actual,
        [
            "all:1..2147483646|upper:18,21,17|-|-|close:0/0/0:21..2147483646+anchor:21",
            "all:1..2147483646|upper:18,21,17|-|-|-",
            "all:1..2147483646|upper:18|-|anchor:18|unverified-all",
            "all:1..2147483646|upper:18|-|anchor:18|-",
            "all:1..2147483646+drop|-|-|unverified-all|-",
        ]
    );
}

#[test]
fn thread_close_keeps_part_order_then_marks_the_largest_answer_id() {
    let actual = common::run(
        "Writes",
        &[
            "thread 42 20:23,4:9,12:12 7,21,12 1",
            "thread 42 20:23,4:9,12:12 7,21,12 0",
            "thread 42 20:23 - 1",
            "thread 42 - - 1",
        ],
    );
    assert_eq!(
        actual,
        [
            "close:42/0/0:20..23+close:42/0/0:4..9+close:42/0/0:12..12+mark:42:20..23,4..9,12..12:21",
            "close:42/0/0:20..23+close:42/0/0:4..9+close:42/0/0:12..12",
            "close:42/0/0:20..23",
            "-",
        ]
    );
}

#[test]
fn moved_channel_anchors_at_dialog_top_before_closing_at_highest_stored_top() {
    let actual = common::run(
        "Writes",
        &[
            "flat-reset channel-moved 40 19 - 18 18,22,19",
            "flat-reset channel-moved 40 23 23 18 18,22,19",
            "flat-reset channel-past 40 19 - 18 18,22,19",
            "flat-reset channel-at 22 22 - 18 18,22,19",
        ],
    );
    assert_eq!(
        actual,
        [
            "all:1..2147483646+upper:18,22,19+anchor:18+close:0/0/0:22..2147483646+unverified-all",
            "all:1..2147483646+upper:18,22,19+anchor:18+unverified-all",
            "all:1..2147483646+upper:18,22,19",
            "all:1..2147483646+upper:18,22,19+close:0/0/0:22..2147483646",
        ]
    );
}

#[test]
fn unlisted_dialogs_and_channels_with_no_top_have_distinct_reset_effects() {
    let actual = common::run(
        "Writes",
        &[
            "flat-reset missing-chat 27 27 - 0 -",
            "flat-reset missing-channel 27 27 - 0 -",
            "flat-reset channel-no-top 27 27 27 0 -",
            "flat-reset chat 27 27 25,27 0 -",
        ],
    );
    assert_eq!(
        actual,
        [
            "all:1..2147483646+drop",
            "all:1..2147483646",
            "all:1..2147483646+drop+unverified-all",
            "all:1..2147483646+drop+received:25,27",
        ]
    );
}

#[test]
fn reset_without_storable_tops_uses_the_dialog_or_retains_a_newer_local_anchor() {
    let actual = common::run(
        "Writes",
        &[
            "flat-reset chat 7 40 27,40 22 -",
            "flat-reset chat-past 7 40 27,40 22 -",
            "flat-reset chat-past - - - 22 -",
            "flat-reset chat-past - - - 0 -",
            "flat-reset chat-past 7 11 - 22 22,25,21",
        ],
    );
    assert_eq!(
        actual,
        [
            "all:1..2147483646+drop+received:27,40+anchor:22",
            "all:1..2147483646+drop+anchor:40",
            "all:1..2147483646+drop+anchor:22",
            "all:1..2147483646+drop",
            "all:1..2147483646+drop+random:22,25,21+anchor:25",
        ]
    );
}

#[test]
fn stale_top_fill_marks_stored_ids_before_close_and_raises_only_main_history() {
    let actual = common::run(
        "Writes",
        &[
            "fill chan 5 11 2147483646 gap 12 ~ - 0 - 10,6",
            "fill thread 5 11 2147483646 gap 12 ~ - 0 - 10,6",
            "fill confirm 5 11 2147483646 gap 12 7 7 1 - 10,6",
            "fill chan 5 11 2147483646 gap 12 ~ - 0 - -",
        ],
    );
    assert_eq!(
        actual,
        [
            "stale|store:0/0/0:10,6:5..11+unverified:10,6+closeFill:0/0/0:6,10:5..11:4:1+raise:10",
            "stale|store:7/0/0:10,6:5..11+unverified:10,6+closeFill:7/0/0:6,10:5..11:4:1",
            "raced",
            "stale|store:0/0/0::5..11+unverified:+closeFill:0/0/0:6,10:5..11:4:1",
        ]
    );
}
