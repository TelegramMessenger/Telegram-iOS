use super::*;

fn step(rows: &mut Vec<Value>, case: &str, op: Value, reads: Value) {
    push(rows, case, op, reads, json!([]));
}

#[test]
fn message_read_your_writes_duplicate_skip_edit_and_reopen() {
    let mut rows = vec![];
    let original = json!([17, 0, 4, 120, "Привет 👋", null, 0, 0]);
    let replayed = json!([17, 0, 4, 120, "duplicate", null, 0, 1]);
    let edited = json!([17, 0, 4, 135, "café\n東京", null, 0, 2]);
    step(
        &mut rows,
        "M01",
        json!([
            "messages",
            17,
            0,
            ["get", 4],
            ["exists", 4],
            ["edit", 4, 100, "missing", null, 0],
            ["skip", 4],
            ["get", 4],
            ["add", 4, 120, "Привет 👋", null, 0],
            ["exists", 4],
            ["get", 4],
            ["skip", 4]
        ]),
        json!([null, false, null, true, original, original]),
    );
    step(
        &mut rows,
        "M01",
        json!([
            "messages",
            17,
            0,
            ["add", 4, 120, "duplicate", null, 0],
            ["skip", 4],
            ["get", 4],
            ["ids", 0, 100, 0, false]
        ]),
        json!([replayed, replayed, [4]]),
    );
    step(
        &mut rows,
        "M01",
        json!([
            "messages",
            17,
            0,
            ["edit", 4, 135, "café\n東京", null, 0],
            ["get", 4],
            ["exact", 120],
            ["exact", 135],
            ["recent", 4]
        ]),
        json!([edited, null, 4, false]),
    );
    step(&mut rows, "M01", json!(["restart"]), json!([]));
    step(
        &mut rows,
        "M01",
        json!([
            "messages",
            17,
            0,
            ["get", 4],
            ["exists", 4],
            ["exact", 120],
            ["exact", 135],
            ["delete", [4]],
            ["get", 4],
            ["exists", 4],
            ["exact", 135],
            ["top"]
        ]),
        json!([edited, true, null, 4, null, false, null, null]),
    );
    check(rows);
}

#[test]
fn id_ranges_and_history_ties_are_distinct() {
    let mut rows = vec![];
    step(
        &mut rows,
        "M02",
        json!([
            "messages",
            11,
            0,
            ["closest", 1],
            ["exact", 1],
            ["at", 0],
            ["add", 9, 100, "first", null, 0],
            ["add", 4, 200, "third", null, 0],
            ["add", 2, 200, "second", null, 0],
            ["add", 7, 300, "last", null, 0]
        ]),
        json!([null, null, null]),
    );
    let query = json!([
        "messages",
        11,
        0,
        ["ids", 0, 9, 0, false],
        ["ids", 2, 7, 2, true],
        ["ids", 4, 4, 1, false],
        ["ids", 5, 6, 0, false],
        ["ids", 0, 2147483647, 2147483648_i64, true],
        ["top"],
        ["at", 0],
        ["at", 1],
        ["at", 2],
        ["at", 3],
        ["at", 4],
        ["exact", 200],
        ["exact", 201],
        ["closest", 50],
        ["closest", 199],
        ["closest", 200],
        ["closest", 201],
        ["closest", 305]
    ]);
    let answer = json!([
        [2, 4, 7, 9],
        [7, 4],
        [4],
        [],
        [9, 7, 4, 2],
        9,
        7,
        4,
        2,
        9,
        null,
        2,
        null,
        9,
        9,
        9,
        4,
        7
    ]);
    step(&mut rows, "M02", query.clone(), answer.clone());
    step(&mut rows, "M02", json!(["restart"]), json!([]));
    step(&mut rows, "M02", query, answer);
    step(
        &mut rows,
        "M02",
        json!([
            "messages",
            11,
            0,
            ["edit", 9, 400, "moved", null, 0],
            ["at", 0],
            ["at", 1],
            ["at", 3],
            ["exact", 100],
            ["closest", 150],
            ["exact", 400],
            ["recent", 9]
        ]),
        json!([9, 7, 2, null, 2, 9, false]),
    );
    check(rows);
}

#[test]
fn group_membership_tracks_adjacency_and_atomic_rekey() {
    let mut rows = vec![];
    step(
        &mut rows,
        "M03",
        json!([
            "messages",
            21,
            0,
            ["add", 1, 10, "a", 77, 0],
            ["add", 2, 20, "b", 77, 0],
            ["add", 3, 30, "break", null, 0],
            ["add", 4, 40, "c", 77, 0],
            ["add", 5, 50, "d", 77, 0],
            ["add", 6, 60, "other", 88, 0],
            ["group", 1],
            ["group", 2],
            ["group", 3],
            ["group", 4],
            ["group", 5],
            ["group", 6],
            ["group", 7]
        ]),
        json!([[1, 2], [1, 2], [3], [4, 5], [4, 5], [6], null]),
    );
    step(
        &mut rows,
        "M03",
        json!([
            "messages",
            21,
            0,
            ["delete", [3]],
            ["group", 2],
            ["group", 4],
            ["group", 3]
        ]),
        json!([[1, 2, 4, 5], [1, 2, 4, 5], null]),
    );
    step(
        &mut rows,
        "M03",
        json!([
            "messages",
            21,
            0,
            ["regroup", [5, 4, 2, 1], 88],
            ["group", 5],
            ["get", 1]
        ]),
        json!([[1, 2, 4, 5, 6], [21, 0, 1, 10, "a", 88, 0, 0]]),
    );
    step(&mut rows, "M03", json!(["restart"]), json!([]));
    step(
        &mut rows,
        "M03",
        json!([
            "messages",
            21,
            0,
            ["group", 6],
            ["get", 4],
            ["deleteRange", 1, 4],
            ["group", 6]
        ]),
        json!([[1, 2, 4, 5, 6], [21, 0, 4, 40, "c", 88, 0, 0], [5, 6]]),
    );
    check(rows);
}

#[test]
fn delete_ranges_cover_gaps_but_recent_deletions_are_ephemeral() {
    let mut rows = vec![];
    for (peer, ns) in [(12, 0), (12, 1), (13, 0)] {
        step(
            &mut rows,
            "M04",
            json!([
                "messages",
                peer,
                ns,
                ["add", 2, 100, "a", null, 0],
                ["add", 4, 110, "b", null, 0],
                ["add", 5, 120, "c", null, 0]
            ]),
            json!([]),
        );
    }
    step(
        &mut rows,
        "M04",
        json!([
            "messages",
            12,
            0,
            ["deleteRange", 2, 4],
            ["ids", 0, 9, 0, false],
            ["recent", 1],
            ["recent", 2],
            ["recent", 3],
            ["recent", 4],
            ["recent", 5],
            ["delete", [9]],
            ["recent", 9],
            ["forget"],
            ["recent", 9],
            ["recent", 3],
            ["delete", [5, 6]],
            ["recent", 6]
        ]),
        json!([
            [5],
            false,
            true,
            true,
            true,
            false,
            true,
            false,
            false,
            true
        ]),
    );
    for (peer, ns) in [(12, 1), (13, 0)] {
        step(
            &mut rows,
            "M04",
            json!([
                "messages",
                peer,
                ns,
                ["ids", 0, 9, 0, false],
                ["recent", 5],
                ["get", 2]
            ]),
            json!([[2, 4, 5], false, [peer, ns, 2, 100, "a", null, 0, 0]]),
        );
    }
    step(&mut rows, "M04", json!(["restart"]), json!([]));
    step(
        &mut rows,
        "M04",
        json!([
            "messages",
            12,
            0,
            ["ids", 0, 9, 0, false],
            ["recent", 5],
            ["recent", 6],
            ["get", 5]
        ]),
        json!([[], false, false, null]),
    );
    check(rows);
}

#[test]
fn full_text_search_peer_phrase_tag_edit_delete_and_reopen() {
    let mut rows = vec![];
    step(
        &mut rows,
        "M05",
        json!([
            "messages",
            23,
            0,
            ["add", 1, 100, "Red fox", null, 1],
            ["add", 2, 200, "red swift fox", null, 2],
            ["add", 3, 300, "red foxes", null, 1]
        ]),
        json!([]),
    );
    step(
        &mut rows,
        "M05",
        json!(["messages", 24, 0, ["add", 1, 150, "Red fox", null, 1]]),
        json!([]),
    );
    step(
        &mut rows,
        "M05",
        json!([
            "messages",
            23,
            0,
            ["search", "RED", null, false],
            ["search", "red-fox", null, false],
            ["search", "red", 2, false],
            ["search", "fox", null, true],
            ["search", "absent", null, true]
        ]),
        json!([
            [[23, 0, 1], [23, 0, 2], [23, 0, 3]],
            [[23, 0, 1]],
            [[23, 0, 2]],
            [[23, 0, 1], [23, 0, 2], [24, 0, 1]],
            []
        ]),
    );
    step(
        &mut rows,
        "M05",
        json!([
            "messages",
            23,
            0,
            ["edit", 1, 100, "blue bird", null, 2],
            ["delete", [2]],
            ["search", "fox", null, false],
            ["search", "blue", 1, false],
            ["search", "blue", 2, false]
        ]),
        json!([[], [], [[23, 0, 1]]]),
    );
    step(&mut rows, "M05", json!(["restart"]), json!([]));
    step(
        &mut rows,
        "M05",
        json!([
            "messages",
            23,
            0,
            ["search", "red", null, true],
            ["search", "blue bird", null, false],
            ["deleteRange", 1, 3],
            ["search", "blue", null, true],
            ["search", "red", null, true]
        ]),
        json!([[[23, 0, 3], [24, 0, 1]], [[23, 0, 1]], [], [[24, 0, 1]]]),
    );
    check(rows);
}

#[test]
fn stored_text_preserves_byte_order_marks_and_emoji_after_reopen() {
    let mut rows = Vec::new();
    let samples = [
        (1, "\u{feff}😀x"),
        (10, "y😀x"),
        (11, "\u{feff}\u{feff}x"),
        (12, "a\u{feff}b"),
        (13, ""),
    ];
    for (id, text) in samples {
        step(
            &mut rows,
            "M06",
            json!([
                "messages",
                260,
                0,
                ["add", id, id + 1000, text.as_bytes(), null, 0],
                ["get", id]
            ]),
            json!([[260, 0, id, id + 1000, text, null, 0, 0]]),
        );
    }
    step(&mut rows, "M06", json!(["restart"]), json!([]));
    for (id, text) in samples {
        step(
            &mut rows,
            "M06",
            json!(["messages", 260, 0, ["get", id]]),
            json!([[260, 0, id, id + 1000, text, null, 0, 0]]),
        );
    }
    check(rows);
}

#[test]
fn moving_one_message_then_replaying_another_marks_neither_deleted() {
    let mut rows = Vec::new();
    step(
        &mut rows,
        "M07",
        json!([
            "messages",
            17,
            0,
            ["add", 1, 1, "one", null, 0],
            ["add", 2, 2, "two", null, 0]
        ]),
        json!([]),
    );
    step(
        &mut rows,
        "M07",
        json!([
            "messages",
            17,
            0,
            ["edit", 1, 101, "one", null, 0],
            ["exact", 1],
            ["exact", 101]
        ]),
        json!([null, 1]),
    );
    step(
        &mut rows,
        "M07",
        json!(["messages", 17, 0, ["add", 2, 2, "two", null, 0]]),
        json!([]),
    );
    step(
        &mut rows,
        "M07",
        json!([
            "messages",
            17,
            0,
            ["recent", 1],
            ["recent", 2],
            ["stored", [1, 2]]
        ]),
        json!([false, false, [1, 2]]),
    );
    check(rows);
}

#[test]
fn global_deletion_does_not_mark_an_unregistered_peer_namespace() {
    let mut rows = Vec::new();
    step(
        &mut rows,
        "M08",
        json!(["messages", 17, 0, ["delete-global", [7]]]),
        json!([]),
    );
    step(
        &mut rows,
        "M08",
        json!(["messages", 17, 0, ["recent", 7]]),
        json!([false]),
    );
    step(
        &mut rows,
        "M08",
        json!(["messages", 17, 0, ["add", 7, 7, "local", null, 0]]),
        json!([]),
    );
    step(
        &mut rows,
        "M08",
        json!(["messages", 17, 0, ["delete-global", [7]]]),
        json!([]),
    );
    step(
        &mut rows,
        "M08",
        json!(["messages", 17, 0, ["recent", 7], ["exists", 7]]),
        json!([false, true]),
    );
    check(rows);
}
