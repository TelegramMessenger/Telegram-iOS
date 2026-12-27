use super::*;

struct Unread(&'static str, Vec<Value>);

impl Unread {
    fn step(&mut self, actions: Value, reads: Value) {
        let mut op = vec![json!("unread")];
        op.extend(actions.as_array().unwrap().iter().cloned());
        push(&mut self.1, self.0, Value::Array(op), reads, json!([]));
    }
    fn write(&mut self, actions: Value) {
        self.step(actions, json!([]));
    }
    fn observe(&mut self, actions: Value, samples: Value) {
        self.write(actions);
        self.step(json!(["drain"]), samples);
    }
}

#[test]
fn index_reads_return_only_matching_direction_and_track_transaction_deltas() {
    let mut t = Unread("unread-index", vec![]);
    t.write(json!([
        ["peer", 10, false],
        ["indices", 10, 1, 100, 0, false]
    ]));
    t.step(
        json!([
            [
                "messages",
                10,
                [
                    [1, 100, 1],
                    [2, 101, 0],
                    [3, 101, 1],
                    [4, 102, 1],
                    [5, 103, 0],
                    [6, 104, 1]
                ]
            ],
            ["delta", 10],
            ["state", 10]
        ]),
        json!([3, [[[0, 1, 100, 0, 0, 3, false]], null]]),
    );
    t.step(
        json!([
            ["out", 10, 4, 102],
            ["out", 10, 3, 101],
            ["read", 10, 0, 3, 101],
            ["state", 10],
            ["delta", 10]
        ]),
        json!([[2], [], [3], [[[0, 3, 101, 4, 102, 2, false]], "push"], -1]),
    );
    t.step(
        json!([
            ["ack", 10],
            ["read", 10, 0, 3, 101],
            ["delta", 10],
            ["state", 10],
            ["out", 10, 6, 104],
            ["read", 10, 0, 6, 104],
            ["state", 10],
            ["delta", 10]
        ]),
        json!([
            [],
            null,
            [[[0, 3, 101, 4, 102, 2, false]], null],
            [5],
            [4, 6],
            [[[0, 6, 104, 6, 104, 0, false]], "push"],
            -2
        ]),
    );
    t.step(
        json!([
            ["mark", 10, true],
            ["mark", 10, true],
            ["state", 10],
            ["ack", 10],
            ["read", 10, 0, 6, 104],
            ["state", 10],
            ["delta", 10]
        ]),
        json!([
            [[[0, 6, 104, 6, 104, 0, true]], "push"],
            [],
            [[[0, 6, 104, 6, 104, 0, false]], "push"],
            null
        ]),
    );
    check(t.1);
}

#[test]
fn interactive_reads_cross_namespaces_and_reconcile_stale_totals() {
    let mut t = Unread("unread-cross", vec![]);
    t.write(json!([
        ["peer", 11, false],
        ["messages", 11, [[1, 100, 1], [2, 101, 1]]],
        ["ids", 11, 0, 0, 8, 5, false],
        ["ids", 11, 0, 0, 8, 5, false]
    ]));
    t.step(
        json!([
            ["read", 11, 0, 8, 110],
            ["state", 11],
            ["delta", 11],
            ["ack", 11],
            ["read", 11, 0, 8, 110],
            ["state", 11]
        ]),
        json!([
            [],
            [[[0, 8, 0, 8, 0, false]], "push-sync"],
            -5,
            [],
            [[[0, 8, 0, 8, 0, false]], null]
        ]),
    );
    t.step(
        json!([
            ["ids", 11, 0, 0, 2, 2, false],
            ["read", 11, 1, 3, 120],
            ["state", 11],
            ["ack", 11],
            ["read", 11, 1, 3, 120],
            ["state", 11]
        ]),
        json!([
            [],
            [[[0, 2, 0, 2, 0, false]], "push"],
            [],
            [[[0, 2, 0, 2, 0, false]], null]
        ]),
    );
    t.step(
        json!([
            ["indices", 11, 0, 0, 2, false],
            ["read", 11, 1, 1, 0],
            ["state", 11],
            ["ack", 11],
            ["read", 11, 1, 3, 120],
            ["state", 11],
            ["ack", 11],
            ["read", 11, 1, 3, 120],
            ["state", 11]
        ]),
        json!([
            [],
            [[[0, 0, 0, 0, 0, 2, false]], "push-sync"],
            [],
            [[[0, 2, 101, 0, 0, 0, false]], "push"],
            [],
            [[[0, 2, 101, 0, 0, 0, false]], null]
        ]),
    );
    t.step(
        json!([
            ["mark", 12, true],
            ["out", 12, 1, 10],
            ["state", 12],
            ["read", 12, 0, 1, 10],
            ["state", 12],
            ["outId", 13, 2],
            ["state", 13]
        ]),
        json!([
            [],
            [[], "validate"],
            [],
            [[], "push-sync"],
            [[], "validate"]
        ]),
    );
    check(t.1);
}

#[test]
fn forum_topic_counts_replay_and_switch_to_peer_state() {
    let mut t = Unread("unread-forum", vec![]);
    t.write(json!([
        ["peer", 20, true],
        ["messages", 20, [[1, 101, 1, 1], [2, 102, 1, 2]]],
        ["topic", 20, 1, 3, false],
        ["topic", 20, 2, 0, false],
        ["ids", 20, 0, 0, 2, 7, true]
    ]));
    let sample = |n: i32, marked: bool| json!([[n, marked, null, [0, 0], [0, 0], n]]);
    t.step(json!(["watch", 20, true]), sample(1, false));
    t.observe(json!([["topic", 20, 2, 8, false]]), sample(2, false));
    t.observe(
        json!([["topic", 20, 1, 1, false], ["peer", 21, true]]),
        json!([]),
    );
    t.observe(json!([["topic", 20, 1, 0, false]]), sample(1, false));
    t.observe(json!([["peer", 20, false]]), sample(7, true));
    t.observe(json!([["topic", 20, 2, 0, false]]), json!([]));
    t.observe(json!([["peer", 20, true]]), sample(0, false));
    t.step(json!(["watch", 20, false]), sample(7, true));
    t.observe(json!([["topic", 20, 1, 6, false]]), json!([]));
    t.observe(json!([["ids", 20, 0, 2, 2, 0, false]]), sample(0, false));
    t.write(json!(["stop"]));
    check(t.1);
}

#[test]
fn forum_aggregate_uses_unmuted_topics_and_single_chat_weight() {
    let mut t = Unread("unread-muted", vec![]);
    t.write(json!([
        ["peer", 22, true],
        ["include", 22, 0],
        ["messages", 22, [[1, 101, 0, 1], [2, 102, 0, 2]]],
        ["topic", 22, 1, 0, false],
        ["topic", 22, 2, 0, false]
    ]));
    let sample = |n: i32, total: i32| json!([[n, false, null, [total, total], [0, 0], n]]);
    t.step(json!(["watch", 22, true]), sample(0, 0));
    t.observe(json!([["topic", 22, 1, 5, true]]), sample(1, 0));
    t.observe(json!([["topic", 22, 2, 9, false]]), sample(2, 1));
    t.observe(json!([["topic", 22, 1, 0, false]]), sample(1, 1));
    t.observe(json!([["topic", 22, 2, 0, false]]), sample(0, 0));
    t.write(json!(["stop"]));
    check(t.1);
}

#[test]
fn associated_peer_updates_and_external_refresh_change_visible_counts() {
    let mut t = Unread("unread-associated", vec![]);
    t.write(json!([
        ["peer", 30, false, 31],
        ["peer", 31, false],
        ["ids", 30, 0, 0, 8, 4, true]
    ]));
    t.step(
        json!([["hold", 30], ["refresh", 30], ["absent", 30, 31]]),
        json!([[false, [4, true, null, [0, 0], [0, 0]]], [true, null, true]]),
    );
    t.step(
        json!(["watch", 30, true]),
        json!([[4, true, null, [0, 0], [0, 0], 4]]),
    );
    t.observe(
        json!([["peer", 31, true]]),
        json!([[0, false, null, [0, 0], [0, 0], 0]]),
    );
    t.step(
        json!([["refresh", 30], ["refresh", 30]]),
        json!([
            [true, [0, false, null, [0, 0], [0, 0]]],
            [false, [0, false, null, [0, 0], [0, 0]]]
        ]),
    );
    t.write(json!([["preference", 30, "0102"]]));
    t.step(
        json!([["refresh", 30]]),
        json!([[true, [0, false, "0102", [0, 0], [0, 0]]]]),
    );
    t.write(json!(["stop"]));
    check(t.1);
}

#[test]
fn root_and_archive_totals_change_independently_with_preferences() {
    let mut t = Unread("unread-totals", vec![]);
    t.write(json!([
        ["peer", 40, false],
        ["include", 40, 0],
        ["messages", 40, [[1, 101, 0]]],
        ["ids", 40, 0, 1, 1, 0, false],
        ["peer", 41, false],
        ["include", 41, 1],
        ["messages", 41, [[1, 101, 0]]],
        ["ids", 41, 0, 1, 1, 0, false]
    ]));
    t.step(
        json!(["watch", 40, true]),
        json!([[0, false, null, [0, 0], [0, 0], 0]]),
    );
    t.observe(
        json!([["preference", 40, "0102"], ["ids", 40, 0, 0, 4, 4, false]]),
        json!([[4, false, "0102", [4, 1], [0, 0], 4]]),
    );
    t.observe(
        json!([["ids", 41, 0, 0, 8, 8, false]]),
        json!([[4, false, "0102", [4, 1], [8, 1], 4]]),
    );
    t.observe(
        json!([["ids", 40, 0, 4, 4, 0, true]]),
        json!([[0, true, "0102", [1, 1], [8, 1], 0]]),
    );
    t.observe(
        json!([["mark", 40, false], ["ids", 41, 0, 8, 8, 0, false]]),
        json!([[0, false, "0102", [0, 0], [0, 0], 0]]),
    );
    t.write(json!(["stop"]));
    check(t.1);
}
