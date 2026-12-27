use super::*;

fn openedge_case(id: &str, steps: Vec<(Value, Value)>) {
    let mut rows = Vec::new();
    for (op, reads) in steps {
        push(&mut rows, id, op, reads, json!([]));
    }
    check(rows);
}

#[test]
fn startup_failure_preserves_forward_metadata_and_exempts_protected_media() {
    let forward = json!([51, 52, 900, 7, "fixture signature", "fixture PSA", 1]);
    let protected = json!([90, true, true, false, 53, null, [false, true]]);
    openedge_case(
        "OPENEDGE01",
        vec![
            (json!(["openedge", "connect", 0, false, false]), json!([])),
            (
                json!([
                    "openedge",
                    "tx",
                    ["peers", 42, 51, 52, 53],
                    ["pending", 1, 100, true, [false]],
                    ["pending", 2, 90, false, [false, true]],
                    ["pending", 3, 101, false, []],
                    ["message", 1],
                    ["message", 2],
                    ["message", 3]
                ]),
                json!([
                    [100, true, true, false, 53, forward, [false]],
                    protected,
                    [101, true, true, false, 53, null, []]
                ]),
            ),
            (json!(["openedge", "disconnect"]), json!([])),
            (json!(["restart"]), json!([])),
            (json!(["openedge", "connect", 700, false, false]), json!([])),
            (
                json!([
                    "openedge",
                    "tx",
                    ["message", 1],
                    ["message", 2],
                    ["message", 3]
                ]),
                json!([
                    [100, false, false, true, 53, forward, [false]],
                    protected,
                    [101, true, true, false, 53, null, []]
                ]),
            ),
            (json!(["openedge", "disconnect"]), json!([])),
            (
                json!(["openedge", "connect", 1000, false, false]),
                json!([]),
            ),
            (
                json!([
                    "openedge",
                    "tx",
                    ["message", 1],
                    ["message", 2],
                    ["message", 3]
                ]),
                json!([
                    [100, false, false, true, 53, forward, [false]],
                    protected,
                    [101, false, false, true, 53, null, []]
                ]),
            ),
            (json!(["openedge", "disconnect"]), json!([])),
        ],
    );
}

#[test]
fn startup_rebuilds_stale_root_and_archive_badges_and_summaries() {
    let root_stale = json!([80, 8, 80, 8]);
    let archive_stale = json!([90, 8, 90, 8]);
    let root = json!([3, 1, 3, 1]);
    let archive = json!([5, 1, 5, 1]);
    openedge_case(
        "OPENEDGE02",
        vec![
            (json!(["openedge", "connect", 0, false, false]), json!([])),
            (
                json!([
                    "openedge",
                    "tx",
                    ["peers", 42, 43],
                    ["unread-chat", 42, 0, 3],
                    ["unread-chat", 43, 1, 5]
                ]),
                json!([]),
            ),
            (json!(["openedge", "disconnect"]), json!([])),
            (json!(["openedge", "reindex-fixture"]), json!([])),
            (
                json!(["openedge", "reindex-state"]),
                json!([true, [root_stale, [80, 8]], [archive_stale, [90, 8]]]),
            ),
            (json!(["openedge", "connect", 0, true, true]), json!([])),
            (
                json!(["openedge", "tx", ["badge", 0], ["badge", 1]]),
                json!([root_stale, archive_stale]),
            ),
            (json!(["openedge", "disconnect"]), json!([])),
            (json!(["restart"]), json!([])),
            (json!(["openedge", "connect", 0, false, true]), json!([])),
            (
                json!(["openedge", "tx", ["badge", 0], ["badge", 1]]),
                json!([root, archive]),
            ),
            (json!(["openedge", "disconnect"]), json!([])),
            (
                json!(["openedge", "reindex-state"]),
                json!([false, [root, [3, 1]], [archive, [5, 1]]]),
            ),
        ],
    );
}

#[test]
fn stale_badge_decrement_clamps_both_totals_and_preserves_archive() {
    openedge_case(
        "BADGE-CLAMP",
        vec![
            (json!(["openedge", "connect", 0, false, false]), json!([])),
            (
                json!([
                    "openedge",
                    "tx",
                    ["peers", 42, 43],
                    ["unread-chat", 42, 0, 3],
                    ["unread-chat", 43, 1, 5]
                ]),
                json!([]),
            ),
            (
                json!([
                    "openedge",
                    "tx",
                    ["badge", 0],
                    ["badge", 1],
                    ["clear-badge", 0]
                ]),
                json!([[3, 1, 3, 1], [5, 1, 5, 1]]),
            ),
            (
                json!(["openedge", "tx", ["badge", 0], ["mark-read", 42]]),
                json!([[0, 0, 0, 0]]),
            ),
            (
                json!(["openedge", "tx", ["badge", 0], ["badge", 1]]),
                json!([[0, 0, 0, 0], [5, 1, 5, 1]]),
            ),
            (json!(["openedge", "disconnect"]), json!([])),
            (json!(["restart"]), json!([])),
            (
                json!(["openedge", "reindex-state"]),
                json!([true, [[0, 0, 0, 0], [0, 0]], [[5, 1, 5, 1], [5, 1]]]),
            ),
        ],
    );
}
