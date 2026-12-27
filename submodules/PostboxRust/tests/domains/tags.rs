use super::*;

fn step(rows: &mut Vec<Value>, case: &str, op: Value, reads: Value) {
    push(rows, case, op, reads, json!([]));
}

#[test]
fn local_tag_index_and_live_view_preserve_replayed_flags_and_move_ids() {
    let mut rows = vec![];
    step(
        &mut rows,
        "TAG01",
        json!([
            "tags",
            31,
            "watchLocal",
            1,
            [
                ["add", 2, 200, 0, 3, 0, [], null],
                ["add", 1, 100, 0, 1, 0, [], null]
            ],
            [["add", 3, 300, 0, 2, 0, [], null]],
            [["edit", 1, 110, 0, 1, 0, [], null, 1]],
            [["edit", 4, 400, 0, 1, 0, [], null, 2]],
            [["delete", 1]],
            [["edit", 4, 400, 0, 2, 0, [], null, 4]]
        ]),
        json!([
            [],
            [[31, 1, 100], [31, 2, 200]],
            [[31, 1, 110], [31, 2, 200]],
            [[31, 1, 110], [31, 4, 400]],
            [[31, 4, 400]],
            []
        ]),
    );
    step(
        &mut rows,
        "TAG01",
        json!([
            "tags",
            31,
            "tx",
            ["get", 2],
            ["local", 1],
            ["local", 2],
            ["add", 4, 400, 1, 0, 0, [], null],
            ["get", 4]
        ]),
        json!([null, [], [[31, 3], [31, 4]], [4, 400, 1, 2, 0, [], null]]),
    );
    step(
        &mut rows,
        "TAG01",
        json!(["tags", 32, "tx", ["add", 3, 88, 0, 2, 0, [], null]]),
        json!([]),
    );
    step(&mut rows, "TAG01", json!(["restart"]), json!([]));
    step(
        &mut rows,
        "TAG01",
        json!(["tags", 31, "tx", ["local", 2], ["delete", 3], ["local", 2]]),
        json!([[[31, 3], [32, 3], [31, 4]], [[32, 3], [31, 4]]]),
    );
    check(rows);
}

#[test]
fn regular_and_binary_custom_tag_intersection_survives_thread_move() {
    let mut rows = vec![];
    step(
        &mut rows,
        "TAG02",
        json!([
            "tags",
            41,
            "tx",
            ["add", 1, 100, 9, 0, 0, ["00ff", "00ff00"], 11],
            ["add", 2, 200, 1, 0, 0, ["00ff"], 11],
            ["add", 3, 300, 8, 0, 0, ["00ff00"], 12],
            ["add", 4, 400, 9, 0, 0, ["00ff"], 12],
            ["regular", 8, null],
            ["regular", 8, 11],
            ["regular", 1, 12],
            ["range", 1, 1, 3, 0, false],
            ["range", 1, 1, 4, 2, true],
            ["range", 8, 2, 2, 0, false],
            ["custom", "00ff", null, 10],
            ["custom", "00ff", 11, 1],
            ["custom", "00ff00", 12, 10],
            ["summary", 8, null, null],
            ["summary", 8, "00ff", null],
            ["summary", 0, "00ff", 11]
        ]),
        json!([
            [4, 3, 1],
            [1],
            [4],
            [1, 2],
            [4, 2],
            [],
            [4, 2, 1],
            [2],
            [3],
            [0, 3, 0],
            [0, 2, 0],
            [0, 2, 0]
        ]),
    );
    for (mask, custom, tid, want) in [
        (json!(8), json!(null), json!(null), json!([1, 3, 4])),
        (json!(null), json!("00ff"), json!(null), json!([1, 2, 4])),
        (json!(8), json!("00ff"), json!(null), json!([1, 4])),
        (json!(8), json!("00ff"), json!(12), json!([4])),
    ] {
        step(
            &mut rows,
            "TAG02",
            json!(["tags", 41, "history", mask, custom, tid]),
            want,
        );
    }
    step(
        &mut rows,
        "TAG02",
        json!(["tags", 41, "counts", null]),
        json!([{"00ff":3,"00ff00":2}]),
    );
    step(
        &mut rows,
        "TAG02",
        json!([
            "tags",
            41,
            "tx",
            ["edit", 5, 500, 8, 0, 0, ["ee"], 12, 1],
            ["delete", 4],
            ["get", 1],
            ["get", 5],
            ["regular", 8, 11],
            ["regular", 8, 12],
            ["custom", "00ff", null, 10],
            ["summary", 8, null, null],
            ["summary", 8, "00ff", null],
            ["summary", 0, "ee", 12]
        ]),
        json!([
            null,
            [5, 500, 8, 0, 0, ["ee"], 12],
            [],
            [5, 3],
            [2],
            [0, 2, 0],
            [0, 0, 0],
            [0, 1, 0]
        ]),
    );
    step(&mut rows, "TAG02", json!(["restart"]), json!([]));
    step(
        &mut rows,
        "TAG02",
        json!(["tags", 41, "counts", 11]),
        json!([{"00ff":1}]),
    );
    step(
        &mut rows,
        "TAG02",
        json!(["tags", 41, "counts", 12]),
        json!([{"00ff00":1,"ee":1}]),
    );
    step(
        &mut rows,
        "TAG02",
        json!(["tags", 41, "history", 8, "00ff", null]),
        json!([]),
    );
    step(
        &mut rows,
        "TAG02",
        json!(["tags", 41, "history", 8, "ee", 12]),
        json!([5]),
    );
    step(
        &mut rows,
        "TAG02",
        json!([
            "tags",
            41,
            "tx",
            ["get", 2],
            ["custom", "ee", null, 10],
            ["regular", 8, null],
            ["delete", 5],
            ["custom", "ee", null, 10],
            ["summary", 8, "ee", null]
        ]),
        json!([[2, 200, 1, 0, 0, ["00ff"], 11], [5], [5, 3], [], [0, 0, 0]]),
    );
    check(rows);
}

#[test]
fn summary_validity_range_suppresses_backfill_but_counts_retags() {
    let mut rows = vec![];
    step(
        &mut rows,
        "TAG03",
        json!([
            "tags",
            51,
            "tx",
            ["summary", 8, null, null],
            ["replace", 8, 10, 20],
            ["add", 15, 100, 8, 0, 0, [], null],
            ["add", 20, 110, 8, 0, 0, [], null],
            ["summary", 8, null, null],
            ["add", 21, 120, 8, 0, 0, [], null],
            ["summary", 8, null, null],
            ["edit", 15, 100, 1, 0, 0, [], null, 15],
            ["summary", 8, null, null],
            ["edit", 15, 100, 9, 0, 0, [], null, 15],
            ["summary", 8, null, null],
            ["replace", 8, 1, 25],
            ["summary", 8, null, null]
        ]),
        json!([
            null,
            [0, 10, 20],
            [0, 11, 20],
            [0, 10, 20],
            [0, 11, 20],
            [1, 1, 25]
        ]),
    );
    step(&mut rows, "TAG03", json!(["restart"]), json!([]));
    step(
        &mut rows,
        "TAG03",
        json!([
            "tags",
            51,
            "tx",
            ["summary", 8, null, null],
            ["delete", 20],
            ["delete", 21],
            ["summary", 8, null, null],
            ["regular", 8, null]
        ]),
        json!([[1, 1, 25], [1, 0, 25], [15]]),
    );
    check(rows);
}

#[test]
fn global_tag_hole_fill_across_peers_and_rekey() {
    let mut rows = vec![];
    step(
        &mut rows,
        "TAG04",
        json!(["tags", 61, "global", 1]),
        json!([["hole", 2147483647]]),
    );
    step(
        &mut rows,
        "TAG04",
        json!([
            "tags",
            61,
            "tx",
            ["fill", 3],
            ["add", 7, 200, 0, 0, 3, [], null]
        ]),
        json!([]),
    );
    step(
        &mut rows,
        "TAG04",
        json!(["tags", 62, "tx", ["add", 7, 100, 0, 0, 1, [], null]]),
        json!([]),
    );
    step(
        &mut rows,
        "TAG04",
        json!(["tags", 61, "global", 1]),
        json!([[62, 7, 100], [61, 7, 200]]),
    );
    step(
        &mut rows,
        "TAG04",
        json!(["tags", 61, "global", 2]),
        json!([[61, 7, 200]]),
    );
    step(
        &mut rows,
        "TAG04",
        json!([
            "tags",
            61,
            "tx",
            ["edit", 8, 90, 0, 0, 1, [], null, 7],
            ["get", 7],
            ["get", 8]
        ]),
        json!([null, [8, 90, 0, 0, 1, [], null]]),
    );
    step(
        &mut rows,
        "TAG04",
        json!(["tags", 61, "global", 2]),
        json!([]),
    );
    step(&mut rows, "TAG04", json!(["restart"]), json!([]));
    step(
        &mut rows,
        "TAG04",
        json!(["tags", 61, "global", 1]),
        json!([[61, 8, 90], [62, 7, 100]]),
    );
    step(
        &mut rows,
        "TAG04",
        json!(["tags", 62, "tx", ["delete", 7]]),
        json!([]),
    );
    step(
        &mut rows,
        "TAG04",
        json!(["tags", 61, "global", 1]),
        json!([[61, 8, 90]]),
    );
    check(rows);
}

#[test]
fn global_purge_currently_removes_other_indexed_global_tags_too() {
    let mut rows = vec![];
    step(
        &mut rows,
        "TAG05",
        json!([
            "tags",
            71,
            "tx",
            ["fill", 3],
            ["add", 1, 100, 0, 0, 1, [], null],
            ["add", 2, 200, 0, 0, 2, [], null],
            ["add", 3, 300, 0, 0, 0, [], null]
        ]),
        json!([]),
    );
    step(
        &mut rows,
        "TAG05",
        json!(["tags", 71, "global", 2]),
        json!([[71, 2, 200]]),
    );
    step(
        &mut rows,
        "TAG05",
        json!([
            "tags",
            71,
            "tx",
            ["purge", 1],
            ["get", 1],
            ["get", 2],
            ["get", 3]
        ]),
        json!([null, null, [3, 300, 0, 0, 0, [], null]]),
    );
    check(rows);
}

fn committed_range(
    case: &str,
    peer: Vec<Value>,
    other: Vec<Value>,
    queries: Value,
    expected: Value,
) {
    let mut rows = Vec::new();
    for (id, messages) in [(900, peer), (901, other)] {
        if !messages.is_empty() {
            let mut command = vec![json!("tags"), json!(id), json!("tx")];
            command.extend(messages);
            step(&mut rows, case, Value::Array(command), json!([]));
        }
    }
    step(&mut rows, case, json!(["restart"]), json!([]));
    let mut command = vec![json!("tags"), json!(900), json!("tx")];
    command.extend(queries.as_array().unwrap().iter().cloned());
    step(&mut rows, case, Value::Array(command), expected);
    check(rows);
}

fn range_message(id: i32, date: i32, tag: i32, thread: Option<i32>) -> Value {
    json!(["add", id, date, tag, 0, 0, [], thread])
}

#[test]
fn committed_range_ids_ignore_dates_other_peers_and_namespaces() {
    committed_range(
        "RANGE-ID",
        vec![
            range_message(9, 900, 0, None),
            range_message(3, 1000, 0, None),
            range_message(5, 1001, 0, None),
        ],
        vec![range_message(4, 1002, 0, None)],
        json!([
            ["id-range", 0, 1, 100, 0, false],
            ["id-range", 0, 5, 9, 0, false],
            ["id-range", 0, 1, 100, 2, false],
            ["id-range", 0, 1, 100, 2, true],
            ["id-range", 0, 6, 8, 0, false],
            ["id-range", 1, 1, 100, 0, false],
            ["id-range", 0, 1, 100, i64::MAX, false],
            ["id-range", 0, 1, 100, 2147483648_i64, true]
        ]),
        json!([
            [3, 5, 9],
            [5, 9],
            [3, 5],
            [9, 5],
            [],
            [],
            [3, 5, 9],
            [9, 5, 3]
        ]),
    );
}

#[test]
fn committed_range_limits_count_only_matching_chat_and_tag() {
    let mut messages: Vec<_> = (1..=20)
        .map(|id| range_message(id, 1000 + id, 8 * (id % 2), None))
        .collect();
    messages.push(range_message(21, 1021, 16, None));
    committed_range(
        "RANGE-TAG",
        messages,
        vec![range_message(7, 1007, 8, None)],
        json!([
            ["range", 8, 5, 15, 0, false],
            ["range", 8, 5, 15, 2, false],
            ["range", 8, 5, 15, 2, true],
            ["range", 8, 6, 6, 0, false],
            ["range", 8, 1, 100, 0, false],
            ["range", 16, 1, 100, 0, false]
        ]),
        json!([
            [5, 7, 9, 11, 13, 15],
            [5, 7],
            [15, 13],
            [],
            [1, 3, 5, 7, 9, 11, 13, 15, 17, 19],
            [21]
        ]),
    );
}

#[test]
fn committed_range_reaches_below_newest_thousand() {
    committed_range(
        "RANGE-DEEP",
        (1..=1500)
            .map(|id| range_message(id, 1000 + id, 8, None))
            .collect(),
        vec![],
        json!([
            ["range", 8, 100, 110, 0, false],
            ["range", 8, 100, 110, 3, true],
            ["regular", 8, null]
        ]),
        json!([
            (100..=110).collect::<Vec<_>>(),
            [110, 109, 108],
            (501..=1500).rev().collect::<Vec<_>>()
        ]),
    );
}

#[test]
fn committed_range_equal_dates_use_id_tiebreaker() {
    committed_range(
        "RANGE-TIE",
        (10..=13)
            .map(|id| range_message(id, 1000, if (11..=12).contains(&id) { 8 } else { 0 }, None))
            .collect(),
        vec![],
        json!([
            ["range", 8, 11, 12, 0, false],
            ["range", 8, 11, 12, 0, true]
        ]),
        json!([[11, 12], [12, 11]]),
    );
}

fn crossed_dates(thread: Option<i32>) -> Vec<Value> {
    vec![
        range_message(10, 1010, 0, None),
        range_message(11, 1011, if thread.is_some() { 0 } else { 8 }, thread),
        range_message(12, 1012, 8, thread),
        range_message(13, 500, 0, None),
    ]
}

#[test]
fn committed_range_crossed_dates_preserve_tag_results() {
    committed_range(
        "RANGE-CROSS",
        crossed_dates(None),
        vec![],
        json!([
            ["range", 8, 11, 12, 0, false],
            ["range", 8, 11, 12, 1, true]
        ]),
        json!([[11, 12], [12]]),
    );
}

#[test]
fn committed_range_threads_filter_before_limiting() {
    let mut messages: Vec<_> = (1..=20)
        .map(|id| {
            range_message(
                id,
                1000 + id,
                if id % 3 == 0 { 8 } else { 0 },
                Some(8 - id % 2),
            )
        })
        .collect();
    messages.push(range_message(21, 1021, 8, None));
    committed_range(
        "RANGE-THREAD",
        messages,
        vec![],
        json!([
            ["thread-range", 7, null, 5, 15, 0, false],
            ["thread-range", 7, null, 5, 15, 2, false],
            ["thread-range", 7, null, 5, 15, 2, true],
            ["thread-range", 8, null, 5, 15, 0, false],
            ["thread-range", 7, 8, 1, 100, 0, false],
            ["thread-range", 8, 8, 1, 100, 0, true],
            ["thread-range", 9, null, 1, 100, 0, false]
        ]),
        json!([
            [5, 7, 9, 11, 13, 15],
            [5, 7],
            [15, 13],
            [6, 8, 10, 12, 14],
            [3, 9, 15],
            [18, 12, 6],
            []
        ]),
    );
}

#[test]
fn committed_range_crossed_dates_keep_thread_tag_filter() {
    committed_range(
        "RANGE-THREAD-CROSS",
        crossed_dates(Some(7)),
        vec![],
        json!([
            ["thread-range", 7, null, 11, 12, 0, false],
            ["thread-range", 7, 8, 11, 12, 0, false]
        ]),
        json!([[11, 12], [12]]),
    );
}

fn legacy_custom_repair(case: &str, thread: Option<i64>) {
    let mut rows = vec![];
    let empty = json!([false, false, false, false]);
    let repaired = json!([true, true, false, true]);
    step(
        &mut rows,
        case,
        json!([
            "tags",
            42,
            "tx",
            ["add", 3, 17, 5, 0, 0, [], thread],
            ["legacy-custom", 3, 17, "ab", thread]
        ]),
        json!([empty]),
    );
    step(&mut rows, case, json!(["restart"]), json!([]));
    step(
        &mut rows,
        case,
        json!([
            "tags",
            42,
            "tx",
            ["inspect-custom", 3, 17, "ab", thread],
            ["repair-custom", 3, 17, "ab", thread],
            ["inspect-custom", 3, 17, "ac", thread]
        ]),
        json!([empty, repaired, empty]),
    );
    step(&mut rows, case, json!(["restart"]), json!([]));
    step(
        &mut rows,
        case,
        json!([
            "tags",
            42,
            "tx",
            ["inspect-custom", 3, 17, "ab", thread],
            ["repair-custom", 3, 17, "ab", thread],
            ["custom", "ab", thread, 8]
        ]),
        json!([repaired, repaired, [3]]),
    );
    check(rows);
}

#[test]
fn edge_review_legacy_custom_tag_repair_survives_restart() {
    legacy_custom_repair("TAG-LEGACY", None);
}

#[test]
fn edge_review_thread_custom_tag_repair_survives_restart() {
    legacy_custom_repair("TAG-LEGACY-THREAD", Some(12));
}
