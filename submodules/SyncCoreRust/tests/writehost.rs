mod common;

#[test]
fn confirming_fill_uses_the_candidate_read_flag_and_reopens_only_in_range() {
    let actual = common::run(
        "WriteHost",
        &[
            "fill commit ok confirm 8/0/0 6:9 3:12 100 read 7,11 7 1 6,10 6,8 7 4 0,6,8,10",
            "fill commit ok confirm 8/0/0 6:9 3:12 100 skip 7,11 7 1 6,10 6,8 7 4 0,6,8,10",
            "fill commit ok confirm 8/0/0 6:9 6:9 100 read - - 0 6,8 6,8 - 4 -",
            "fill commit ok confirm 8/0/0 6:9 6:9 100 read 7 7 0 6,8 6,8 - 4 -",
        ],
    );

    assert_eq!(actual, [
        "applied|store:8/0/0:6,8:6..9+delete:7+closeFill:8/0/0:6,10:6..9:4:false+hole:8/0/0:3..5+hole:8/0/0:10..12+hole:8/0/0:6..6+hole:8/0/0:8..8",
        "guarded",
        "applied|store:8/0/0:6,8:6..9+delete:+closeFill:8/0/0:6,8:6..9:4:false",
        "guarded",
    ]);
}

#[test]
fn stale_fill_marks_the_page_unverified_and_must_end_below_next_id() {
    let actual = common::run(
        "WriteHost",
        &[
            "fill commit gap channel 0/0/0 5:11 5:2147483646 12 skip - - 0 6,10 10,6,9 7 4 -",
            "fill commit gap channel 0/0/0 5:11 5:2147483646 11 skip - - 0 6,10 10,6,9 7 4 -",
            "fill commit hole channel 0/0/0 5:11 5:2147483646 12 skip - - 0 6,10 10,6,9 7 4 -",
            "fill commit gap channel 7/0/0 5:11 5:2147483646 12 skip - - 0 6,10 10,6,9 7 4 -",
        ],
    );

    assert_eq!(actual, [
        "stale|store:0/0/0:10,6,9:5..11+unverified:10,6,9+closeFill:0/0/0:6,10:5..11:4:true+raise:10",
        "raced",
        "raced",
        "stale|store:7/0/0:10,6,9:5..11+unverified:10,6,9+closeFill:7/0/0:6,10:5..11:4:true",
    ]);
}

#[test]
fn unguarded_wrapper_retains_write_steps_even_when_confirmation_and_shape_would_reject() {
    let actual = common::run(
        "WriteHost",
        &[
            "fill commit shape confirm 0/3/4 6:9 5:10 99 skip 7 - 0 6,9 6,9 7 20 8",
            "fill unguarded shape confirm 0/3/4 6:9 5:10 99 skip 7 - 0 6,9 6,9 7 20 8",
            "fill unguarded gap channel 0/0/0 5:11 5:2147483646 11 skip - - 0 6,10 6,10 7 4 -",
        ],
    );

    assert_eq!(actual, [
        "guarded",
        "applied|store:0/3/4:6,9:6..9+delete:7+closeFill:0/3/4:6,9:6..9:20:false+hole:0/3/4:5..5+hole:0/3/4:10..10+hole:0/3/4:8..8",
        "applied|store:0/0/0:6,10:5..11+delete:7+closeFill:0/0/0:6,10:5..11:4:true+raise:10",
    ]);
}

#[test]
fn closes_preserve_space_and_range_order_before_raising_thread_marks() {
    let actual = common::run(
        "WriteHost",
        &[
            "close 7/0/0 5:16 10 17 1 10,6 11:12,14:15",
            "close 7/0/4 5:16 10 17 1 10,6 11:12,14:15",
            "close 7/0/0 5:16 17 17 1 10,6 11:12,14:15",
            "thread 7/0/0 14:16,5:10,13:13 6,10 1",
            "thread 7/0/0 14:16,5:10 - 1",
        ],
    );

    assert_eq!(
        actual,
        [
            "close:7/0/0:5..10+close:7/0/0:13..13+close:7/0/0:16..16+mark:7:5..10,13..13,16..16:10",
            "close:7/0/4:5..10+close:7/0/4:13..13+close:7/0/4:16..16",
            "close:7/0/0:5..16+mark:7:5..16:10",
            "close:7/0/0:14..16+close:7/0/0:5..10+close:7/0/0:13..13+mark:7:14..16,5..10,13..13:10",
            "close:7/0/0:14..16+close:7/0/0:5..10",
        ]
    );
}

#[test]
fn anchor_and_topic_wrappers_preserve_hole_ranges_and_bounds() {
    let actual = common::run(
        "WriteHost",
        &[
            "raise 12 12 10:11",
            "raise - 0 1:2",
            "raise 4 17 9:11,5:6",
            "top - - 1 1 0",
            "top 5 9 8 1 1",
            "top 5 - 9 0 1",
            "prev 100 50 99",
            "prev 12 40 39",
            "prev 2147483647 2147483647 0",
            "topic 51 0 3,1024,3",
        ],
    );

    assert_eq!(actual, [
        "-",
        "anchor:0",
        "all:9..11+all:5..6+anchor:17",
        "upper:1+all:1..0+anchor:1",
        "upper:8+hole:0/0/0:9..2147483646",
        "upper:9+all:6..8+anchor:9",
        "anchor:99",
        "all:12..38+hole:0/1024/0:1..38",
        "-",
        "hole:51/0/0:1..2147483646+hole:51/3/0:1..2147483646+hole:51/1024/0:1..2147483646+hole:51/3/0:1..2147483646",
    ]);
}

#[test]
fn reset_wrapper_keeps_all_five_passes_distinct_for_chat_and_channel_policies() {
    let actual = common::run(
        "WriteHost",
        &[
            "reset chat 8 30 27,30 20 20,25,19",
            "reset chat-past 8 30 27,30 20 20,25,19",
            "reset at 29 25 - 20 20,25,19",
            "reset moved 29 25 - 20 20,25,19",
            "reset past 29 25 - 20 20,25,19",
            "reset fresh 29 25 - 20 20,25,19",
            "reset fresh-stored 29 25 - 20 20,25,19",
            "reset none 29 25 - 0 -",
            "reset unlisted-chat - - - 0 -",
        ],
    );

    assert_eq!(actual, [
        "all:1..2147483646+drop|upper:20,25,19|received:27,30+close:0/0/0:25..2147483646|anchor:25|-",
        "all:1..2147483646+drop|random:20,25,19|-|anchor:30|-",
        "all:1..2147483646|upper:20,25,19|-|-|close:0/0/0:25..2147483646+anchor:25",
        "all:1..2147483646|upper:20,25,19|-|anchor:20|close:0/0/0:25..2147483646+unverified-all",
        "all:1..2147483646|upper:20,25,19|-|-|-",
        "all:1..2147483646|upper:20,25,19|-|anchor:20|close:0/0/0:25..2147483646",
        "all:1..2147483646|upper:20,25,19|-|anchor:20|close:0/0/0:25..2147483646+unverified-all",
        "all:1..2147483646+drop|-|-|unverified-all|-",
        "all:1..2147483646+drop|-|-|-|-",
    ]);
}
