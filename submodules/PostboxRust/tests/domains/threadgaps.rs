use super::*;

#[test]
fn thread_scan_order_tag_positions_and_fallback_bounds() {
    let mut rows = vec![];
    let mut step = |op, reads| push(&mut rows, "TH05", op, reads, json!([]));
    step(
        json!([
            "threadgaps",
            ["put", 11, 9, 0, 100, 2],
            ["put", 11, 3, 0, 102, 0],
            ["put", 11, 6, 0, 102, 2],
            ["put", 11, 1, 0, 105, 2],
            ["put", 11, 8, 1, 108, 0],
            ["put", 12, 2, 0, 109, 2]
        ]),
        json!([]),
    );
    step(
        json!([
            "threadgaps",
            ["overview", 11],
            ["overview", 13],
            ["sides", 11, null, false, 10, null],
            ["sides", 11, [6, 102], true, 2, [9, 100]],
            ["sides", 11, [6, 102], false, 2, null],
            ["location", 11, [9, 100]],
            ["location", 11, [6, 102]],
            ["location", 11, [1, 105]],
            ["location", 11, [3, 102]],
            ["location", 12, [9, 100]]
        ]),
        json!([
            [4, 1, 8, [1, 2, 6, 9]],
            [0, null, null, [1, 2, 6, 9]],
            [[1, 6, 3, 9], [9, 3, 6, 1], [1, 6, 9], [9, 6, 1]],
            [[6, 3], [6, 1], [6], [6, 1]],
            [[3, 9], [1], [9], [1]],
            [0, 3],
            [1, 3],
            [2, 3],
            null,
            null
        ]),
    );
    step(
        json!([
            "threadgaps",
            ["ranges", 11, 1, 9, [9, 100], [1, 105], false, 0],
            ["ranges", 11, 1, 9, [1, 105], [9, 100], true, 0],
            ["ranges", 11, 2, 9, null, null, true, 2],
            ["ranges", 11, 1, 6, null, null, false, 1],
            ["ranges", 11, 1, 9, [6, 102], [6, 102], false, 0],
            ["ranges", 11, 7, 8, null, null, false, 10]
        ]),
        json!([
            [[3, 6], [6]],
            [[1, 6, 3, 9], [1, 6, 9]],
            [[6, 3], [6, 9]],
            [[3], [6]],
            [[9, 3, 6, 1], [9, 6, 1]],
            [[], []]
        ]),
    );
    step(json!(["restart"]), json!([]));
    step(
        json!(["threadgaps", ["overview", 11], ["location", 11, [6, 102]]]),
        json!([[4, 1, 8, [1, 2, 6, 9]], [1, 3]]),
    );
    check(rows);
}

#[test]
fn thread_valid_floor_and_random_eligible_message() {
    let mut rows = vec![];
    let mut step = |op, reads| push(&mut rows, "TH06", op, reads, json!([]));
    step(
        json!([
            "threadgaps",
            ["put", 14, 5, 0, 101, 2],
            ["put", 14, 12, 0, 102, 2],
            ["put", 14, 8, 0, 103, 2],
            ["floor", 14],
            ["floor", 15],
            ["hole", 14, 3, 9],
            ["floor", 14],
            ["hole", 14, 11, 13],
            ["floor", 14],
            ["random", 14, [5, 8], [5, 8, 12]],
            ["random", 14, [5, 8, 12], [5, 12]],
            ["random", 14, [5, 8, 12], [12]],
            ["random", 14, [], []],
            ["random", 15, [], [1]]
        ]),
        json!([9, 1, 13, 11, 12, 5, null, null, null]),
    );
    check(rows);
}

#[test]
fn thread_metadata_allocators_flags_and_unread_cache() {
    let mut rows = vec![];
    let mut step = |op, reads| push(&mut rows, "TH07", op, reads, json!([]));
    step(
        json!([
            "threadgaps",
            ["flags", 42, 7],
            ["initialize", 42, 7],
            ["flags", 42, 7],
            ["flags", 43, 7],
            ["next", 55, 2],
            ["next", 55, 2],
            ["next", 55, 3],
            ["next", 56, 2],
            ["operation"],
            ["operation"],
            ["total", 5, 8, 2]
        ]),
        json!([
            [false, false, false],
            [true, true, true],
            [false, true, false],
            1,
            2,
            1,
            1,
            1,
            2,
            [8, 2]
        ]),
    );
    step(
        json!([
            "threadgaps",
            ["flush"],
            ["total", 5],
            ["next", 55, 3],
            ["next", 55, 2]
        ]),
        json!([[8, 2], 2, 3]),
    );
    step(
        json!(["threadgaps", ["next", 55, 3], ["next", 55, 4]]),
        json!([3, 1]),
    );
    step(json!(["restart"]), json!([]));
    step(
        json!([
            "threadgaps",
            ["flags", 42, 7],
            ["flags", 42, 7],
            ["next", 55, 4],
            ["next", 55, 2],
            ["next", 56, 2],
            ["operation"],
            ["removeCustom"],
            ["flags", 42, 7]
        ]),
        json!([
            [true, true, true],
            [true, true, true],
            2,
            4,
            2,
            3,
            [true, true, false]
        ]),
    );
    step(json!(["restart"]), json!([]));
    step(
        json!(["threadgaps", ["flags", 42, 7], ["operation"]]),
        json!([[true, true, false], 4]),
    );
    check(rows);
}

#[test]
fn thread_and_saved_item_equality_is_sensitive_to_visible_fields() {
    let mut rows = vec![];
    let mut step = |op, reads| push(&mut rows, "TH08", op, reads, json!([]));
    step(json!(["threadgaps", ["put", 11, 1, 0, 110, 2]]), json!([]));
    let fields = [
        "equal", "id", "pin", "index", "data", "stats", "missing", "date", "version", "text",
        "peer", "unread", "marked", "draft",
    ];
    let expected: Vec<_> = fields
        .iter()
        .map(|f| {
            let both = matches!(
                *f,
                "id" | "pin" | "index" | "missing" | "date" | "version" | "draft"
            );
            [
                !both && !matches!(*f, "data" | "stats"),
                !both && !matches!(*f, "peer" | "unread" | "marked"),
            ]
        })
        .collect();
    step(
        json!(["threadgaps", ["compare", 1, fields]]),
        json!([expected]),
    );
    check(rows);
}

#[test]
fn thread_info_live_changes_and_pinned_views_refresh() {
    let mut rows = vec![];
    let mut step = |op, reads| push(&mut rows, "TH09", op, reads, json!([]));
    step(
        json!([
            "threads",
            0,
            "tx",
            ["peers", true, [11, 12, 13]],
            ["put", 11, 1, "first"],
            ["put", 12, 2, "second"],
            ["put", 13, 3, "third"],
            ["topic", 11, 5, false, "aa"],
            ["topic", 12, 4, false, "bb"],
            ["topic", 13, 3, true, "cc"],
            ["boundary", 11, 4],
            ["pin", [11, 12]]
        ]),
        json!([]),
    );
    step(
        json!(["threadgaps", ["refresh", 11]]),
        json!([[[true, true, false], 4, 4, [11, 12, 13], [11, 12, 13], 5]]),
    );
    step(
        json!([
            "threadgaps",
            "info",
            11,
            [["topic", 12, 0, false, "bc"]],
            [["topic", 11, 5, false, "aa"]],
            [["topic", 11, 1, true, "ab"]],
            [["topic", 11, null, false, ""]],
            [["topic", 11, 6, false, "ad"]]
        ]),
        json!([
            [["aa", 5, false]],
            [],
            [],
            [["ab", 1, true]],
            [null],
            [["ad", 6, false]]
        ]),
    );
    step(
        json!(["threads", 0, "tx", ["pin", [13, 11]], ["boundary", 13, 1]]),
        json!([]),
    );
    step(
        json!(["threadgaps", ["refresh", 11]]),
        json!([[
            [true, true, false],
            null,
            null,
            [13, 11, 12],
            [13, 11, 12],
            6
        ]]),
    );
    check(rows);
}
