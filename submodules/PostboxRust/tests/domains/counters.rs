use super::*;

struct Trace(&'static str, Vec<Value>);

impl Trace {
    fn step(&mut self, args: Value, reads: Value) {
        let mut op = vec![json!("counters")];
        op.extend(args.as_array().unwrap().iter().cloned());
        push(&mut self.1, self.0, Value::Array(op), reads, json!([]));
    }

    fn write(&mut self, args: Value) {
        self.step(args, json!([]));
    }

    fn restart(&mut self) {
        push(
            &mut self.1,
            self.0,
            json!(["restart"]),
            json!([]),
            json!([]),
        );
    }

    fn read(&mut self, peer: i32, states: Value) -> Value {
        let rows = states.as_array().unwrap();
        let count: i64 = rows
            .iter()
            .map(|row| {
                let r = row.as_array().unwrap();
                r[r.len() - 2].as_i64().unwrap()
            })
            .sum();
        let marked = rows
            .iter()
            .any(|r| r.as_array().unwrap().last().unwrap() == true);
        let state = json!([count, marked, count > 0 || marked, states]);
        self.step(json!(["read", peer, 0]), json!([state, state, count]));
        state
    }

    fn sync(&mut self, peer: i32, expected: Value) {
        self.step(json!(["sync", peer, 0]), json!([expected, expected]));
    }
}

#[test]
fn read_marks_namespace_merge_and_index_ordering() {
    let mut t = Trace("read-namespace-merge", vec![]);
    t.step(json!(["read", 10, 0]), json!([null, null, 0]));
    t.write(json!(["ids", 10, 0, 4, 7, 12, 3, false]));
    t.write(json!(["indices", 10, 2, 5, 200, 9, 190, 2, true]));
    let states = json!([[0, 4, 7, 12, 3, false], [2, 5, 200, 9, 190, 2, true]]);
    t.read(10, states.clone());
    t.restart();
    t.read(10, states);
    for (ns, id, stamp, incoming, outgoing) in [
        (0, 4, 999, true, true),
        (0, 5, 0, false, true),
        (0, 7, 1, false, true),
        (0, 8, 1, false, false),
        (2, 5, 200, true, false),
        (2, 6, 200, false, false),
        (2, 100, 180, true, true),
        (2, 9, 190, true, true),
        (2, 10, 190, true, false),
        (2, 1, 201, false, false),
        (3, 1, 0, false, false),
    ] {
        t.step(
            json!(["boundary", 10, ns, id, stamp]),
            json!([incoming, outgoing]),
        );
    }
    t.write(json!(["mark", 10, 2, false, false]));
    t.write(json!(["outgoing", 10, 0, 11]));
    t.write(json!(["outgoing", 10, 0, 6]));
    t.read(
        10,
        json!([[0, 4, 11, 12, 3, false], [2, 5, 200, 9, 190, 2, false]]),
    );
    t.write(json!(["ids", 10, 0, 12, 11, 12, 0, false]));
    t.read(
        10,
        json!([[0, 12, 11, 12, 0, false], [2, 5, 200, 9, 190, 2, false]]),
    );
    check(t.1);
}

#[test]
fn read_sync_queue_and_unread_notifications() {
    let mut t = Trace("read-sync", vec![]);
    t.write(json!(["ids", 20, 0, 1, 1, 1, 0, false]));
    t.step(json!(["watch", 20, 0]), json!([[0, false]]));
    t.write(json!(["mark", 20, 0, true, true]));
    t.write(json!(["mark", 20, 0, true, true]));
    t.write(json!(["ids", 21, 0, 1, 1, 1, 5, false]));
    t.step(json!(["drain", 20, 0]), json!([[0, true]]));
    let state = t.read(20, json!([[0, 1, 1, 1, 0, true]]));
    t.sync(20, json!(["push", false, state]));
    t.write(json!(["validate", 21, 0]));
    t.write(json!(["push", 20, 0, true]));
    t.write(json!(["stop", 20, 0]));
    t.restart();
    t.sync(20, json!(["push", true, state]));
    t.sync(21, json!(["validate"]));
    t.write(json!(["ack", 21, 0]));
    t.write(json!(["ids", 20, 0, 1, 1, 1, 0, false]));
    t.sync(20, Value::Null);
    t.sync(21, Value::Null);
    t.write(json!(["incoming", 22, 0, 3]));
    t.sync(22, json!(["validate"]));
    t.restart();
    t.sync(20, Value::Null);
    t.sync(21, Value::Null);
    t.sync(22, json!(["validate"]));
    check(t.1);
}

#[test]
fn unread_history_insert_read_delete_and_clamp() {
    let mut t = Trace("read-history", vec![]);
    t.write(json!(["ids", 30, 0, 2, 1, 3, 1, false]));
    t.write(json!(["add", 30, 0, [1, 2, 3, 4, 5, 6]]));
    t.read(30, json!([[0, 2, 1, 3, 4, false]]));
    t.write(json!(["incoming", 30, 0, 4]));
    t.write(json!(["incoming", 30, 0, 2]));
    t.read(30, json!([[0, 4, 1, 3, 2, false]]));
    t.write(json!(["delete", 30, 0, [2, 5]]));
    t.read(30, json!([[0, 4, 1, 3, 1, false]]));
    t.write(json!(["incoming", 30, 0, 6]));
    t.read(30, json!([[0, 6, 1, 3, 0, false]]));
    t.write(json!(["ids", 30, 0, 1, 1, 6, 1, false]));
    t.write(json!(["delete", 30, 0, [3, 4, 6]]));
    t.read(30, json!([[0, 1, 1, 6, 0, false]]));
    t.sync(30, json!(["validate"]));
    t.restart();
    t.read(30, json!([[0, 1, 1, 6, 0, false]]));
    check(t.1);
}

#[test]
fn tag_summary_ranges_versions_and_partitioning() {
    let mut t = Trace("tag-summary", vec![]);
    let a = "01020304050607";
    let b = "ff000203040506070809";
    t.step(
        json!(["tag", 40, 0, 1, null, null, 0, 0, 0]),
        json!([null, null]),
    );
    let partitions = [
        json!([40, 0, 1, null, null]),
        json!([40, 0, 1, 9, null]),
        json!([40, 0, 1, 9, a]),
        json!([40, 0, 1, 9, b]),
        json!([40, 1, 1, null, null]),
        json!([40, 0, 2, null, null]),
        json!([41, 0, 1, null, null]),
    ];
    for version in 0..2 {
        for (i, p) in partitions.iter().enumerate() {
            let count = i + version * 10;
            let max = 100 - count;
            t.step(
                json!(["replace", p[0], p[1], p[2], p[3], p[4], count, max, max]),
                json!([[version, count, max, true], count]),
            );
        }
        t.restart();
        for (i, p) in partitions.iter().enumerate() {
            let count = i + version * 10;
            let max = 100 - count;
            t.step(
                json!(["tag", p[0], p[1], p[2], p[3], p[4], 0, 0, max + 1]),
                json!([[version, count, max, false], count]),
            );
        }
        t.step(json!(["custom", 40, 0, 1, 9]), json!([a, b]));
    }
    check(t.1);
}

#[test]
fn counter_holes_membership_confirmation_and_pagination() {
    let mut t = Trace("counter-holes", vec![]);
    t.step(json!(["member", 50, 1, null, 5, true]), json!([false]));
    t.step(
        json!(["stats", 50, 1, null, 0, 0]),
        json!([null, [], [], null]),
    );
    let stats = |t: &mut Trace, value: Value, holes: Value, members: Value| {
        t.step(
            json!(["stats", 50, 1, null, 0, 0]),
            json!([value, holes, members, value]),
        );
    };
    t.step(json!(["reset", 50, 1, null, 10, 3, true]), json!([true]));
    stats(
        &mut t,
        json!([3, 0, null, true]),
        json!([[1, 10]]),
        json!([]),
    );
    t.step(json!(["member", 50, 1, null, 12, true]), json!([true]));
    t.step(json!(["member", 50, 1, null, 12, true]), json!([false]));
    stats(
        &mut t,
        json!([4, 1, 12, true]),
        json!([[1, 10]]),
        json!([12]),
    );
    t.step(json!(["member", 50, 1, null, 5, true]), json!([true]));
    stats(
        &mut t,
        json!([4, 2, 5, false]),
        json!([[1, 10]]),
        json!([5, 12]),
    );
    t.step(
        json!(["fill", 50, 1, null, 3, 7, [4, 4, 6, 11], 4]),
        json!([true]),
    );
    stats(
        &mut t,
        json!([4, 3, 4, true]),
        json!([[1, 2], [8, 10]]),
        json!([4, 6, 12]),
    );
    t.step(json!(["confirm", 50, 1, null, false]), json!([false]));
    t.step(json!(["touch", 50, 1, null]), json!([true]));
    t.restart();
    stats(
        &mut t,
        json!([4, 3, 4, false]),
        json!([[1, 2], [8, 10]]),
        json!([4, 6, 12]),
    );
    t.step(
        json!(["fill", 50, 1, null, 1, 10, [2, 3, 6], 4]),
        json!([true]),
    );
    stats(
        &mut t,
        json!([4, 4, 2, true]),
        json!([]),
        json!([2, 3, 6, 12]),
    );
    t.step(
        json!(["stats", 50, 1, null, 3, 2]),
        json!([[4, 4, 2, true], [], [3, 6], [4, 4, 2, true]]),
    );
    t.step(json!(["member", 50, 1, null, 2, false]), json!([true]));
    stats(&mut t, json!([3, 3, 3, true]), json!([]), json!([3, 6, 12]));
    t.step(json!(["reset", 50, 1, null, 20, 0, true]), json!([true]));
    stats(&mut t, json!([0, 0, null, true]), json!([]), json!([]));
    check(t.1);
}

#[test]
fn counter_kinds_threads_and_peers_remain_independent() {
    let mut t = Trace("counter-partitions", vec![]);
    let mut keys = vec![];
    for peer in [60, 61] {
        for thread in [None, Some(11), Some(8_000_000_001_i64)] {
            for kind in [1, 2, 4] {
                let count = keys.len() + 1;
                t.step(
                    json!(["reset", peer, kind, thread, 100, count, true]),
                    json!([true]),
                );
                keys.push((peer, kind, thread, count));
            }
        }
    }
    t.restart();
    for (peer, kind, thread, count) in keys {
        let value = json!([count, 0, null, true]);
        t.step(
            json!(["stats", peer, kind, thread, 0, 0]),
            json!([value, [[1, 100]], [], value]),
        );
    }
    check(t.1);
}

fn maintenance(case: &str, batches: Value, expected: Value) {
    let mut rows = vec![];
    let mut op = vec![json!("convert"), json!(true)];
    op.extend(batches.as_array().unwrap().iter().cloned());
    push(&mut rows, case, Value::Array(op), expected, json!([]));
    check(rows);
}

#[test]
fn counter_parity_answer_transaction_scope() {
    let learned = json!([1, 1, 100, true, [], [100]]);
    maintenance(
        "counter-answer-scope",
        json!([
            [
                ["reset", 1, null, 1, 100, 1, true, [100]],
                ["add", 1, 100, 0, null, 100, 0, 1]
            ],
            [
                ["add", 2, 100, 0, null, 100, 0, 1],
                ["reset", 2, null, 1, 100, 1, true, [100]]
            ],
            [["reset", 3, null, 1, 100, 1, true, [100]]],
            [["add", 3, 100, 0, null, 100, 0, 1]],
            [
                ["stats", 1, null, 1],
                ["stats", 2, null, 1],
                ["stats", 3, null, 1]
            ]
        ]),
        json!([learned, learned, [1, 1, 100, false, [[1, 100]], [100]]]),
    );
}

#[test]
fn counter_parity_edit_membership_after_reset() {
    let empty = json!([0, 0, null, true, [], []]);
    maintenance(
        "counter-edit-membership",
        json!([
            [["add", 1, 5, 0, null, 5, 0, 1]],
            [["reset", 1, null, 1, 5, 0, true, []]],
            [["stats", 1, null, 1]],
            [["edit", 1, 5, 0, null, 5, 0, 1, "reacted"]],
            [["stats", 1, null, 1]],
            [["reset", 2, null, 1, 0, 0, true, []]],
            [["add", 2, 5, 0, null, 5, 0, 0]],
            [["edit", 2, 5, 0, null, 5, 0, 1, "mention"]],
            [["stats", 2, null, 1]],
            [["add", 3, 50, 0, null, 50, 0, 1]],
            [["reset", 3, null, 1, 100, 2, true, []]],
            [["edit", 3, 50, 0, null, 50, 0, 0, ""]],
            [["stats", 3, null, 1]]
        ]),
        json!([
            empty,
            empty,
            [1, 1, 5, true, [], [5]],
            [2, 0, null, false, [[1, 100]], []]
        ]),
    );
}

#[test]
fn counter_parity_retimed_member_and_pending_read() {
    maintenance(
        "counter-retimed",
        json!([
            [
                ["reset", 1, null, 1, 100, 1, true, [5]],
                ["add", 1, 5, 0, null, 10, 0, 1]
            ],
            [["add", 1, 5, 0, null, 20, 0, 1]],
            [["stats", 1, null, 1]],
            [
                ["reset", 2, null, 1, 100, 1, true, [5]],
                ["add", 2, 5, 0, null, 10, 0, 1]
            ],
            [["pending", 2, 5, 0, 0, true]],
            [["edit", 2, 5, 0, null, 10, 0, 0, "read here"]],
            [["stats", 2, null, 1]],
            [["add", 2, 5, 0, null, 20, 0, 1]],
            [
                ["stats", 2, null, 1],
                ["get", 2, 5, 0],
                ["hasPending", 2, 5, 0]
            ]
        ]),
        json!([
            [1, 1, 5, true, [], [5]],
            [0, 0, null, true, [], []],
            [0, 0, null, false, [], []],
            [0, 0, null, "item", null],
            true
        ]),
    );
}

#[test]
fn counter_parity_rewrite_suppressed_copy() {
    maintenance(
        "counter-kept-out",
        json!([
            [
                ["reset", 1, null, 1, 100, 1, true, [5]],
                ["add", 1, 5, 0, null, 5, 0, 1],
                ["pending", 1, 5, 0, 0, true]
            ],
            [["edit", 1, 5, 0, null, 5, 0, 0, "read here"]],
            [["add", 1, 5, 0, null, 5, 0, 1]],
            [["get", 1, 5, 0], ["confirm", 1, null, 1, true]],
            [["edit", 1, 5, 0, null, 5, 0, 0, "views"]],
            [["stats", 1, null, 1], ["get", 1, 5, 0]]
        ]),
        json!([
            [0, 0, null, "item", null],
            [0, 0, null, true, [], []],
            [0, 0, null, "views", null]
        ]),
    );
}

#[test]
fn counter_parity_hole_versions() {
    let known = json!([1, 1, 90, false, [[1, 100]], [90]]);
    maintenance(
        "counter-hole-versions",
        json!([
            [
                ["reset", 1, null, 1, 100, 1, false, []],
                ["member", 1, null, 1, 90, true]
            ],
            [["stats", 1, null, 1], ["version", 1, null, 1]],
            [["markChanges", 1]],
            [["delete", 1, [50]]],
            [["changed", 1, null, 1]],
            [["stats", 1, null, 1], ["version", 1, null, 1]],
            [
                ["reset", 2, null, 1, 100, 1, false, []],
                ["member", 2, null, 1, 90, true]
            ],
            [["stats", 2, null, 1], ["version", 2, null, 1]],
            [["confirm", 2, null, 1, true]],
            [["stats", 2, null, 1], ["version", 2, null, 1]],
            [
                ["reset", 3, null, 1, 100, 1, false, []],
                ["member", 3, null, 1, 90, true],
                ["member", 3, null, 1, 90, false]
            ],
            [["stats", 3, null, 1], ["version", 3, null, 1]],
            [["confirm", 3, null, 1, true]],
            [["stats", 3, null, 1], ["version", 3, null, 1]]
        ]),
        json!([
            known,
            2,
            true,
            known,
            3,
            known,
            2,
            [1, 1, 90, true, [[1, 100]], [90]],
            2,
            [0, 0, null, false, [[1, 100]], []],
            3,
            [0, 0, null, true, [], []],
            4
        ]),
    );
    let mut t = Trace("counter-zero-confirm-change", vec![]);
    t.step(json!(["reset", 1, 1, null, 100, 1, false]), json!([true]));
    t.step(json!(["member", 1, 1, null, 90, true]), json!([true]));
    t.step(json!(["member", 1, 1, null, 90, false]), json!([true]));
    t.step(json!(["confirm", 1, 1, null, true]), json!([true]));
    check(t.1);
}

#[test]
fn counter_parity_insert_partitions_and_zero_reset() {
    maintenance(
        "counter-insert-partitions",
        json!([
            [["reset", 1, null, 1, 100, 2, true, []]],
            [["add", 1, 120, 0, null, 120, 0, 1]],
            [["stats", 1, null, 1]],
            [["reset", 2, null, 1, 100, 2, true, []]],
            [["add", 2, 120, 0, 7, 120, 0, 1]],
            [["stats", 2, null, 1], ["stats", 2, 7, 1]],
            [["reset", 3, null, 1, 100, 0, true, []]],
            [["stats", 3, null, 1]],
            [["add", 3, 40, 0, null, 40, 0, 1]],
            [["stats", 3, null, 1]],
            [["reset", 4, null, 1, 100, 2, true, []]],
            [["reset", 4, null, 2, 100, 1, true, []]],
            [["add", 4, 120, 0, null, 120, 0, 2]],
            [["stats", 4, null, 2], ["stats", 4, null, 1]]
        ]),
        json!([
            [3, 1, 120, true, [[1, 100]], [120]],
            [3, 1, 120, true, [[1, 100]], [120]],
            null,
            [0, 0, null, true, [], []],
            [1, 1, 40, true, [], [40]],
            [2, 1, 120, true, [[1, 100]], [120]],
            [2, 0, null, true, [[1, 100]], []]
        ]),
    );
}

#[test]
fn counter_parity_history_and_topic_clear() {
    maintenance(
        "counter-history-clear",
        json!([
            [["reset", 1, null, 1, 100, 3, true, []]],
            [
                ["add", 1, 120, 0, null, 120, 0, 1],
                ["add", 1, 130, 0, null, 130, 0, 1]
            ],
            [["stats", 1, null, 1]],
            [["clear", 1, null]],
            [["stats", 1, null, 1]],
            [["reset", 2, null, 1, 100, 2, true, []]],
            [["reset", 2, 7, 1, 100, 1, true, []]],
            [["clear", 2, 7]],
            [["stats", 2, null, 1], ["stats", 2, 7, 1]]
        ]),
        json!([
            [5, 2, 120, true, [[1, 100]], [120, 130]],
            [0, 0, null, false, [], []],
            [2, 0, null, false, [[1, 100]], []],
            [0, 0, null, false, [], []]
        ]),
    );
}

#[test]
fn counter_parity_unstored_deletes() {
    maintenance(
        "counter-unstored-deletes",
        json!([
            [["reset", 1, null, 1, 0, 0, true, []]],
            [
                ["member", 1, null, 1, 120, true],
                ["member", 1, null, 1, 121, true]
            ],
            [["stats", 1, null, 1]],
            [["delete", 1, [120, 120]]],
            [["stats", 1, null, 1]],
            [["reset", 2, 7, 2, 0, 0, true, []]],
            [["member", 2, 7, 2, 120, true]],
            [["stats", 2, 7, 2]],
            [["delete", 2, [120]]],
            [["stats", 2, 7, 2]]
        ]),
        json!([
            [2, 2, 120, true, [], [120, 121]],
            [1, 1, 121, true, [], [121]],
            [1, 1, 120, true, [], [120]],
            [0, 0, null, true, [], []]
        ]),
    );
}

#[test]
fn counter_parity_nonpositive_lower_bound() {
    let mut t = Trace("counter-nonpositive", vec![]);
    t.step(json!(["reset", 1, 1, null, 0, 0, true]), json!([true]));
    for id in [3, 7] {
        t.step(json!(["member", 1, 1, null, id, true]), json!([true]));
    }
    let stats = json!([2, 2, 3, true]);
    for lower in [-5, 0] {
        t.step(
            json!(["stats", 1, 1, null, lower, 0]),
            json!([stats, [], [3, 7], stats]),
        );
    }
    check(t.1);
}

#[test]
fn counter_parity_poll_media_update_removes_membership_without_message_edit() {
    maintenance(
        "counter-poll-media",
        json!([
            [["reset", 1, null, 4, 0, 0, true, []]],
            [["poll", 1, 5, 50, "counter:pollVote"]],
            [["stats", 1, null, 4]],
            [["updatePoll", 1, 50, ""]],
            [["stats", 1, null, 4]],
            [["updatePoll", 1, 50, "counter:pollVote"]],
            [["stats", 1, null, 4]]
        ]),
        json!([
            [1, 1, 5, true, [], [5]],
            [0, 0, null, true, [], []],
            [1, 1, 5, true, [], [5]]
        ]),
    );
}
