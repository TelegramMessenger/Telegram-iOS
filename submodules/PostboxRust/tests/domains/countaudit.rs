use super::*;

#[test]
fn custom_holes_bracket_a_gap_and_everywhere_scans_keep_namespace_and_thread() {
    let mut rows = vec![];
    push(
        &mut rows,
        "hole-neighbors",
        json!(["countaudit", "holes"]),
        json!([
            [4, 5, 6, 14, 15, 16, 17],
            [4, 5, 6, 14, 15, 16, 17],
            [1],
            [[9, 2]],
            6
        ]),
        json!([]),
    );
    check(rows);
}

#[test]
fn uncached_peer_timeout_minimum_after_each_commit() {
    let mut rows = vec![];
    push(
        &mut rows,
        "uncached-timeout",
        json!(["countaudit", "timeouts", 60, 20, 20, -20, -20, -60]),
        json!([60, 20, 20, 60, 60, null]),
        json!([]),
    );
    check(rows);
}

#[test]
fn chat_hole_watch_ignores_unrelated_group_and_message_insertions() {
    let mut rows = vec![];
    let mut step = |op, reads| push(&mut rows, "hole-watch", op, reads, json!([]));
    step(json!(["folders", "watch", "holes", 0]), json!([null]));
    step(json!(["folders", "tx", ["hole", 1, 400]]), json!([]));
    step(json!(["folders", "drain"]), json!([]));
    step(
        json!([
            "chats",
            "tx",
            ["peer", 41, "A"],
            ["include", 41, 0, null],
            ["message", 41, 1, 100, "a"]
        ]),
        json!([]),
    );
    step(json!(["folders", "drain"]), json!([]));
    step(json!(["folders", "tx", ["hole", 0, 150]]), json!([]));
    step(json!(["folders", "stop"]), json!([150]));
    check(rows);
}

#[test]
fn read_state_eviction_before_flush_removes_the_persisted_row_after_two_ages() {
    let mut rows = vec![];
    for (ages, persisted) in [(0, Some(5)), (1, Some(5)), (2, None)] {
        push(
            &mut rows,
            "read-cache",
            json!(["countaudit", "read-cache", ages]),
            json!([3, 5, persisted]),
            json!([]),
        );
    }
    check(rows);
}
