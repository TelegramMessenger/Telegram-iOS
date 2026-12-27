use super::*;

#[test]
fn thread_index_ranges_and_pinned_forum_view() {
    let mut rows = vec![];
    let mut step = |op, reads| push(&mut rows, "TH01", op, reads, json!([]));
    step(
        json!([
            "threads",
            0,
            "tx",
            ["peers", true, []],
            ["put", 10, 1, "one"],
            ["put", 20, 2, "two"],
            ["put", 10, 3, "three"],
            ["put", 20, 4, "four"],
            ["put", 10, 5, "five"],
            ["topic", 10, 8, false, "a0"],
            ["topic", 20, 0, true, "b1"]
        ]),
        json!([]),
    );
    step(
        json!([
            "threads",
            0,
            "tx",
            ["range", 10, 1, 5, 2, false],
            ["range", 10, 1, 5, 2, true],
            ["range", 20, 1, 4, 10, true],
            ["index", 1]
        ]),
        json!([
            [1, 3],
            5,
            2,
            [5, 3],
            5,
            2,
            [4, 2],
            4,
            2,
            [[10, 5, 8, false, "a0"]],
            [],
            null
        ]),
    );
    let a = json!([10, 5, null, "five", "a0"]);
    let b = json!([20, 4, null, "four", "b1"]);
    let pinned = json!([20, 4, 0, "four", "b1"]);
    step(
        json!([
            "threads",
            0,
            "forum",
            [["boundary", 10, 1]],
            [["pin", [20]]],
            [["delete", [5]]]
        ]),
        json!([
            [[true, []]],
            [[false, [a, b]]],
            [[false, [pinned, a]]],
            [[false, [pinned, [10, 3, null, "three", "a0"]]]]
        ]),
    );
    step(json!(["restart"]), json!([]));
    step(
        json!([
            "threads",
            0,
            "tx",
            ["index", 10],
            ["range", 10, 1, 4, 10, false]
        ]),
        json!([
            [[20, 4, 0, true, "b1"], [10, 3, 8, false, "a0"]],
            [20],
            1,
            [1, 3],
            3,
            1
        ]),
    );
    step(
        json!(["threads", 0, "tx", ["topic", 10, null], ["pin", []]]),
        json!([]),
    );
    step(
        json!([
            "threads",
            0,
            "tx",
            ["index", 10],
            ["range", 10, 1, 4, 10, false]
        ]),
        json!([[[20, 4, 0, true, "b1"]], [], 1, [1, 3], 3, 1]),
    );
    check(rows);
}

#[test]
fn forum_unread_summary_counts_topics_in_newest_twenty() {
    let mut rows = vec![];
    let mut setup = vec![
        json!("threads"),
        json!(0),
        json!("tx"),
        json!(["peers", true, []]),
    ];
    for id in 1..=21 {
        setup.push(json!(["put", id, id, "m"]));
        setup.push(json!([
            "topic",
            id,
            if id == 2 { 0 } else { 3 },
            id == 2,
            "00"
        ]));
    }
    push(&mut rows, "TH02", Value::Array(setup), json!([]), json!([]));
    push(
        &mut rows,
        "TH02",
        json!([
            "threads",
            0,
            "unread",
            [["topic", 1, 0, false, "00"]],
            [["topic", 2, 7, false, "00"]],
            [["topic", 2, 8, false, "00"]],
            [["topic", 10, 0, false, "00"], ["topic", 20, 0, false, "00"]],
            [["delete", [21]]]
        ]),
        json!([[19], [], [20], [], [18], [17]]),
        json!([]),
    );
    check(rows);
}

#[test]
fn saved_messages_observe_only_top_edits_and_recover_previous_message() {
    let mut rows = vec![];
    let mut step = |op, reads| push(&mut rows, "TH03", op, reads, json!([]));
    step(
        json!([
            "threads",
            0,
            "tx",
            ["peers", false, [31, 32]],
            ["put", 31, 1, "first"],
            ["put", 32, 2, "second"],
            ["put", 31, 3, "third"],
            ["topic", 31, 4, false, "aa"],
            ["topic", 32, 0, true, "bb"],
            ["boundary", 31, 1]
        ]),
        json!([]),
    );
    let source = |id, text| json!([31, id, null, text, 4, false, "source-31"]);
    let other = json!([32, 2, null, "second", 0, true, "source-32"]);
    let pinned = json!([32, 2, 0, "second", 0, true, "source-32"]);
    let last = json!([false, [pinned, source(1, "new first")]]);
    step(
        json!([
            "threads",
            0,
            "saved",
            [["edit", 31, 1, "new first"]],
            [["edit", 31, 3, "new third"]],
            [["pin", [32]]],
            [["delete", [3]]]
        ]),
        json!([
            [[false, [source(3, "third"), other]]],
            [],
            [[false, [source(3, "new third"), other]]],
            [[false, [pinned, source(3, "new third")]]],
            [last]
        ]),
    );
    step(json!(["restart"]), json!([]));
    step(json!(["threads", 0, "saved"]), json!([[last]]));
    check(rows);
}

#[test]
fn thread_holes_lazy_seed_split_join_and_view_isolation() {
    let mut rows = vec![];
    let mut step = |op, reads| push(&mut rows, "TH04", op, reads, json!([]));
    let max = i32::MAX - 1;
    step(
        json!([
            "threads",
            3,
            "holes",
            7,
            [["close", 7, 5, 9]],
            [["close", 8, 1, max]],
            [["close", 7, 15, max]],
            [["open", 7, 4, 11]],
            [["close", 7, 6, 8]]
        ]),
        json!([
            [[null, null]],
            [[[[1, 4], [10, max]], null]],
            [],
            [[[[1, 4], [10, 14]], null]],
            [[[[1, 14]], null]],
            [[[[1, 5], [9, 14]], null]]
        ]),
    );
    step(json!(["restart"]), json!([]));
    step(
        json!([
            "threads",
            3,
            "tx",
            ["holes", 7, 4],
            ["holes", 7, 5],
            ["holes", 7, 14],
            ["holes", 8, 1],
            ["holes", 9, 1]
        ]),
        json!([
            [[1, 5], [9, 14]],
            [1, 5],
            9,
            [[1, 5], [9, 14]],
            [9, 14],
            9,
            [[1, 5], [9, 14]],
            null,
            9,
            [],
            null,
            1,
            [[1, max]],
            [1, max],
            1
        ]),
    );
    step(
        json!([
            "threads",
            3,
            "holes",
            7,
            [["close", 7, 1, max]],
            [["put", 7, 15, "new"]],
            [["delete", [15]]]
        ]),
        json!([
            [[[[1, 5], [9, 14]], null]],
            [[[], null]],
            [[[], 15]],
            [[[], null]]
        ]),
    );
    check(rows);
}
