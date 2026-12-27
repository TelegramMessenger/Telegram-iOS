use super::*;

fn queue_gap_case(name: &str, steps: Vec<(Value, Value)>) {
    let mut rows = vec![];
    for (op, reads) in steps {
        push(&mut rows, name, op, reads, json!([]));
    }
    check(rows);
}

#[test]
fn queuegaps_log_projection_preserves_identity_and_does_not_mutate_rows() {
    queue_gap_case(
        "queue-log-projection",
        vec![
            (
                json!([
                    "queuegaps",
                    "log",
                    ["add", 11, 7, true, "a"],
                    ["add", 12, 7, true, "b"],
                    ["add", 11, 7, false, "c"],
                    ["add", 11, 7, true, "d"],
                    ["add", 11, 7, true, "e"],
                    ["project", 11, 7, "new"]
                ]),
                json!([[
                    [0, "a", "new", [11, 7, 0, 1, "a"], [11, 7, 0, 1, "new"]],
                    [1, "c", "new", null, null],
                    [2, "d", "new", [11, 7, 2, 3, "d"], [11, 7, 2, 3, "new"]],
                    [3, "e", "new", [11, 7, 3, 4, "e"], [11, 7, 3, 4, "new"]]
                ]]),
            ),
            (
                json!([
                    "queuegaps",
                    "log",
                    ["page", 11, 7, 0, 2],
                    ["page", 11, 7, 3, 4],
                    ["page", 12, 7, 0, 4],
                    ["page", 13, 7, 0, 2]
                ]),
                json!([
                    [[11, 7, 0, 1, "a"], [11, 7, 2, 3, "d"]],
                    [[11, 7, 2, 3, "d"], [11, 7, 3, 4, "e"]],
                    [[12, 7, 0, 2, "b"]],
                    []
                ]),
            ),
        ],
    );
}

#[test]
fn queuegaps_timestamp_replacement_moves_head_and_identical_set_is_silent() {
    queue_gap_case(
        "queue-reschedule",
        vec![
            (
                json!([
                    "queuegaps",
                    "timed",
                    [1, 40, 1, 10],
                    [1, 40, 1, 10],
                    [1, 40, 2, 20],
                    [2, 40, 1, 4],
                    [1, 40, 1, 30]
                ]),
                json!([
                    [[["add", 10]], 10, [40, 1, 10]],
                    [[], 10, [40, 1, 10]],
                    [[["add", 20]], 20, [40, 1, 10]],
                    [[["add", 4]], 4, [40, 1, 4]],
                    [[["remove", 10], ["add", 30]], 30, [40, 2, 20]]
                ]),
            ),
            (
                json!([
                    "queuegaps",
                    "timed",
                    [1, 40, 1, 5],
                    [1, 40, 1, null],
                    [1, 40, 2, null],
                    [2, 40, 1, 4]
                ]),
                json!([
                    [[["remove", 30], ["add", 5]], 5, [40, 1, 5]],
                    [[["remove", 5]], null, [40, 2, 20]],
                    [[["remove", 20]], null, null],
                    [[], 4, [40, 1, 4]]
                ]),
            ),
        ],
    );
}

#[test]
fn queuegaps_pending_refresh_is_silent_and_failed_membership_is_peer_scoped() {
    queue_gap_case(
        "queue-pending-refresh",
        vec![
            (
                json!([
                    "queuegaps",
                    "actions",
                    ["pending", 17, 2, "ignored"],
                    ["snapshot", 17, 0],
                    ["seed", 17, 2],
                    ["seed", 19, 1],
                    ["pending", 17, 2, "old"],
                    ["retain", 17, 0],
                    ["pending", 17, 2, "new"],
                    ["pending", 19, 1, "other"],
                    ["refresh", 17, 0],
                    ["snapshot", 17, 0],
                    ["failed", 17, 0],
                    ["fail", 17, 3],
                    ["fail", 17, 4],
                    ["failed", 17, 0],
                    ["failed", 19, 0]
                ]),
                json!([
                    [[false, false], 0, []],
                    [[false, false], 1, [[17, 2, "old"]]],
                    [[false, false], 1, [[17, 2, "new"], [19, 1, "other"]]],
                    false,
                    true,
                    false
                ]),
            ),
            (
                json!([
                    "queuegaps",
                    "actions",
                    ["clear", 17, 3],
                    ["failed", 17, 0],
                    ["clear", 17, 4],
                    ["failed", 17, 0],
                    ["retain", 17, 0],
                    ["pending", 17, 2, null],
                    ["refresh", 17, 0],
                    ["snapshot", 17, 0],
                    ["snapshot", 19, 0]
                ]),
                json!([
                    true,
                    false,
                    [[false, false], 1, [[17, 2, "new"], [19, 1, "other"]]],
                    [[false, false], 0, [[19, 1, "other"]]],
                    [[false, false], 1, [[19, 1, "other"]]]
                ]),
            ),
        ],
    );
}
