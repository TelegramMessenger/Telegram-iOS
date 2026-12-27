use super::*;

fn observe(rows: &mut Vec<Value>, case: &str, op: Value, snapshots: Value) {
    push(rows, case, op, snapshots, json!([]));
}

#[test]
fn group_stats_coalesce_and_reopen_by_group_and_namespace() {
    let mut rows = vec![];
    observe(
        &mut rows,
        "GV01",
        json!([
            "global",
            ["groups"],
            [["mark", 0, 0], ["mark", 3, 1], ["mark", 3, 0]],
            [["mark", 3, 0], ["confirm", 3, 2]],
            [["mark", 7, 0], ["confirm", 7, 0]],
            [["confirm", 3, 0], ["confirm", 0, 0], ["mark", 7, 2]]
        ]),
        json!([[], [[0, 0], [3, 0], [3, 1]], [[3, 1], [7, 2]]]),
    );
    observe(&mut rows, "GV01", json!(["restart"]), json!([]));
    observe(
        &mut rows,
        "GV01",
        json!([
            "global",
            ["groups"],
            [["confirm", 3, 1], ["mark", 3, 1]],
            [["confirm", 3, 1]],
            [["confirm", 7, 2]]
        ]),
        json!([[[3, 1], [7, 2]], [[7, 2]], []]),
    );
    check(rows);
}

#[test]
fn tag_availability_reselects_after_removing_tracked_message() {
    let mut rows = vec![];
    observe(
        &mut rows,
        "GV02",
        json!([
            "global",
            ["empty"],
            [["add", 1, 10, 1, 0]],
            [["add", 2, 20, 8, 0]],
            [["add", 3, 30, 9, 0]],
            [["delete", [1]]],
            [["delete", [2]]],
            [["edit", 3, 30, 1, 0]],
            [["edit", 3, 30, 8, 0]]
        ]),
        json!([true, false, false, true, false]),
    );
    observe(&mut rows, "GV02", json!(["restart"]), json!([]));
    observe(
        &mut rows,
        "GV02",
        json!(["global", ["empty"], [["delete", [3]]]]),
        json!([false, true]),
    );
    observe(
        &mut rows,
        "GV02",
        json!([
            "global",
            ["count"],
            [["add", 4, 40, 8, 0], ["add", 5, 50, 8, 0]],
            [["edit", 4, 40, 0, 0]],
            [["delete", [4]]],
            [["delete", [5]]]
        ]),
        json!([0, 2, 1, 0]),
    );
    check(rows);
}

#[test]
fn tag_summary_invalidation_versions_filter_peers_and_reject_stale_resolution() {
    let mut rows = vec![];
    observe(
        &mut rows,
        "GV03",
        json!([
            "global",
            ["invalid", null, null],
            [
                ["invalidate", 24, null, 8, null],
                ["invalidate", 13, null, 8, null]
            ],
            [["invalidate", 99, null, 4, null]],
            [["invalidate", 24, null, 8, null]],
            [["resolve", 24, null, 8, null, 0]],
            [["resolve", 13, null, 8, null, 0]],
            [["invalidate", 42, 7, 8, "00ff"]]
        ]),
        json!([
            [],
            [[13, null, null, 0], [24, null, null, 0]],
            [[13, null, null, 0], [24, null, null, 1]],
            [[24, null, null, 1]]
        ]),
    );
    observe(&mut rows, "GV03", json!(["restart"]), json!([]));
    observe(
        &mut rows,
        "GV03",
        json!([
            "global",
            ["invalid", null, null],
            [["resolve", 24, null, 8, null, 1]]
        ]),
        json!([
            [[24, null, null, 1], [42, 7, "00ff", 0]],
            [[42, 7, "00ff", 0]]
        ]),
    );
    observe(
        &mut rows,
        "GV03",
        json!([
            "global",
            ["invalid", 42, 7],
            [["invalidate", 42, 8, 8, "aa"]],
            [["invalidate", 43, 7, 8, null]],
            [["invalidate", 42, 7, 8, "00ff"]],
            [["invalidate", 42, 7, 8, null]],
            [["resolve", 42, 7, 8, "00ff", 0]],
            [["clear", 42, 7, 8, null]]
        ]),
        json!([
            [[42, 7, "00ff", 0]],
            [[42, 7, "00ff", 1]],
            [[42, 7, "00ff", 1], [42, 7, null, 0]],
            []
        ]),
    );
    observe(
        &mut rows,
        "GV03",
        json!(["global", ["invalid", 42, 8]]),
        json!([[[42, 8, "aa", 0]]]),
    );
    check(rows);
}

#[test]
fn global_page_limits_neighbors_and_refill_after_removals() {
    let mut rows = vec![];
    let inserts = (1..=9)
        .map(|id| json!(["add", id, id * 10, 0, 1]))
        .collect::<Vec<_>>();
    observe(
        &mut rows,
        "GV04",
        json!(["global", ["page", 4, null], [["hole", null, null]], inserts]),
        json!([
            [null, [[-1, 2147483647]], null],
            [null, [], null],
            [5, [[6, 60], [7, 70], [8, 80], [9, 90]], null]
        ]),
    );
    observe(&mut rows, "GV04", json!(["restart"]), json!([]));
    observe(
        &mut rows,
        "GV04",
        json!(["global", ["page", 4, null]]),
        json!([[5, [[6, 60], [7, 70], [8, 80], [9, 90]], null]]),
    );
    observe(
        &mut rows,
        "GV04",
        json!(["global", ["page", 4, [1, 10]]]),
        json!([[null, [[1, 10], [2, 20], [3, 30], [4, 40]], 5]]),
    );
    let center = json!([[3, 30], [4, 40], [5, 50], [6, 60]]);
    observe(
        &mut rows,
        "GV04",
        json!([
            "global",
            ["page", 4, [5, 50]],
            [["delete", [2, 7]]],
            [["add", 10, 15, 0, 1]],
            [["add", 12, 12, 0, 1], ["add", 13, 100, 0, 1]],
            [["add", 11, 45, 0, 1]],
            [["delete", [5]]],
            [["delete", [3, 4]]]
        ]),
        json!([
            [2, center, 7],
            [1, center, 8],
            [10, center, 8],
            [3, [[4, 40], [11, 45], [5, 50], [6, 60]], 8],
            [10, [[3, 30], [4, 40], [11, 45], [6, 60]], 8],
            [1, [[12, 12], [10, 15], [11, 45], [6, 60]], 8]
        ]),
    );
    check(rows);
}

#[test]
fn global_hole_replacement_and_pending_timestamp_moves() {
    let mut rows = vec![];
    observe(
        &mut rows,
        "GV05",
        json!([
            "global",
            ["page", 8, null],
            [["hole", null, [2, 20]]],
            [["add", 1, 10, 0, 1]],
            [
                ["pending", 3, 30, 0, 1],
                ["pending", 4, 40, 0, 1],
                ["add", 5, 50, 0, 1]
            ],
            [["offset", 2, [4], 60]],
            [["offset", 3, [], 15]],
            [["hole", [2, 20], null]],
            [["edit", 1, 10, 0, 1]],
            [["edit", 5, 50, 0, 0]],
            [["delete", [1, 3]]]
        ]),
        json!([
            [null, [[-1, 2147483647]], null],
            [null, [[-1, 20]], null],
            [null, [[-1, 20], [3, 30], [4, 40], [5, 50]], null],
            [null, [[-1, 20], [4, 40], [5, 50], [3, 60]], null],
            [null, [[-1, 20], [5, 50], [3, 60]], null],
            [null, [[5, 50], [3, 60]], null],
            [null, [[1, 10], [5, 50], [3, 60]], null],
            [null, [[1, 10], [3, 60]], null],
            [null, [], null]
        ]),
    );
    check(rows);
}
