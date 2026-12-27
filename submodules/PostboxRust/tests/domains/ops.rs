use super::*;

fn operations_case(id: &str, steps: Vec<(Value, Value)>) {
    let mut rows = Vec::new();
    for (op, reads) in steps {
        push(&mut rows, id, op, reads, json!([]));
    }
    check(rows);
}

#[test]
fn operation_log_indices_ranges_and_live_merged_windows() {
    let first = json!(["42", 0, 1, "first"]);
    let other = json!(["43", 7, 2, "other"]);
    let edited = json!(["43", 7, 2, "edited"]);
    let fourth = json!(["42", 2, 4, "fourth"]);
    let fifth = json!(["44", 0, 5, "fifth"]);
    operations_case(
        "O01",
        vec![
            (
                json!([
                    "ops",
                    "tx",
                    ["log-next", "42", 10],
                    ["log-next", "43", 10],
                    ["log-next", "42", 11],
                    ["log-list", "42", 10, 0]
                ]),
                json!([0, 0, 0, []]),
            ),
            (
                json!(["ops", "watch", "merged", "all", 10, null, 2]),
                json!([[]]),
            ),
            (
                json!(["ops", "watch", "merged", "peer", 10, "43", 1]),
                json!([[]]),
            ),
            (
                json!([
                    "ops",
                    "tx",
                    ["log-add", "42", 10, null, true, "first"],
                    ["log-add", "43", 10, 7, true, "other"],
                    ["log-add", "42", 10, null, false, "local"],
                    ["log-add", "42", 11, null, true, "different tag"],
                    ["log-add", "42", 10, null, true, "fourth"],
                    ["log-next", "42", 10],
                    ["log-next", "43", 10],
                    ["log-next", "42", 11],
                    ["log-list", "42", 10, 0],
                    ["log-list", "42", 10, 1],
                    ["log-list", "42", 11, 0]
                ]),
                json!([
                    3,
                    0,
                    1,
                    [first, ["42", 1, null, "local"], fourth],
                    [first],
                    [["42", 0, 3, "different tag"]]
                ]),
            ),
            (
                json!(["ops", "drain", "all", "peer"]),
                json!([[[first, other]], [[other]]]),
            ),
            (
                json!([
                    "ops",
                    "tx",
                    ["log-add", "44", 10, null, true, "fifth"],
                    ["log-update", "43", 10, 99, "move", "missing"],
                    ["log-update", "42", 10, 0, "keep", null],
                    ["log-remove", "42", 10, 99]
                ]),
                json!([null, first, false]),
            ),
            (json!(["ops", "drain", "all", "peer"]), json!([[], []])),
            (
                json!(["ops", "tx", ["log-update", "43", 10, 7, "keep", "edited"]]),
                json!([other]),
            ),
            (
                json!(["ops", "drain", "all", "peer"]),
                json!([[[first, edited]], [[edited]]]),
            ),
            (
                json!([
                    "ops",
                    "tx",
                    ["log-update", "42", 10, 1, "move", null],
                    ["log-list", "42", 10, 0]
                ]),
                json!([
                    ["42", 1, null, "local"],
                    [first, ["42", 1, 6, "local"], fourth]
                ]),
            ),
            (json!(["ops", "drain", "all", "peer"]), json!([[], []])),
            (
                json!([
                    "ops",
                    "tx",
                    ["log-remove", "42", 10, 0],
                    ["log-remove", "42", 10, 0]
                ]),
                json!([true, false]),
            ),
            (
                json!(["ops", "drain", "all", "peer"]),
                json!([[[edited, fourth]], []]),
            ),
            (
                json!([
                    "ops",
                    "tx",
                    ["log-update", "43", 10, 7, "remove", "local edit"],
                    ["log-list", "43", 10, 0]
                ]),
                json!([edited, [["43", 7, null, "local edit"]]]),
            ),
            (
                json!(["ops", "drain", "all", "peer"]),
                json!([[[fourth, fifth]], [[]]]),
            ),
            (
                json!([
                    "ops",
                    "tx",
                    ["log-cut", "42", 10, 1],
                    ["log-list", "42", 10, 0]
                ]),
                json!([[fourth]]),
            ),
            (
                json!(["ops", "drain", "all", "peer"]),
                json!([[[fourth, fifth]], []]),
            ),
            (
                json!([
                    "ops",
                    "tx",
                    ["log-clear", "42", 10],
                    ["log-clear", "43", 10],
                    ["log-clear", "44", 10],
                    ["log-next", "42", 10],
                    ["log-list", "42", 11, 0]
                ]),
                json!([3, [["42", 0, 3, "different tag"]]]),
            ),
            (json!(["ops", "drain", "all", "peer"]), json!([[[]], []])),
            (
                json!([
                    "ops",
                    "tx",
                    ["log-reset", "42", 10, 10],
                    ["log-add", "42", 10, null, true, "after clear"],
                    ["log-next", "42", 10]
                ]),
                json!([11]),
            ),
            (
                json!(["ops", "drain", "all", "peer"]),
                json!([[[["42", 10, 7, "after clear"]]], []]),
            ),
            (json!(["ops", "unwatch", "all", "peer"]), json!([])),
            (json!(["restart"]), json!([])),
            (
                json!([
                    "ops",
                    "tx",
                    ["log-next", "42", 10],
                    ["log-list", "42", 10, 0],
                    ["log-next", "43", 10],
                    ["log-list", "43", 10, 0]
                ]),
                json!([11, [["42", 10, 7, "after clear"]], 0, []]),
            ),
            (
                json!(["ops", "watch", "merged", "all", 10, null, 2]),
                json!([[["42", 10, 7, "after clear"]]]),
            ),
            (
                json!([
                    "ops",
                    "tx",
                    ["log-update", "42", 10, 10, "move", "after reopen"],
                    ["log-list", "42", 10, 0]
                ]),
                json!([
                    ["42", 10, 7, "after clear"],
                    [["42", 10, 8, "after reopen"]]
                ]),
            ),
            (
                json!(["ops", "drain", "all"]),
                json!([[[["42", 10, 8, "after reopen"]]]]),
            ),
        ],
    );
}

#[test]
fn pending_actions_replay_count_and_message_deletion() {
    let one = json!(["42", 0, 1]);
    let two = json!(["42", 0, 2]);
    let three = json!(["42", 1, 3]);
    let four = json!(["43", 1, 4]);
    let first = json!(["42", 0, 1, "first"]);
    let second = json!(["42", 0, 2, "second"]);
    let revised = json!(["42", 0, 2, "revised"]);
    let other_type = json!(["42", 0, 2, "other type"]);
    let other_namespace = json!(["42", 1, 3, "other namespace"]);
    let other_peer = json!(["43", 1, 4, "other peer"]);
    operations_case(
        "O02",
        vec![
            (json!(["ops", "watch", "pending", "list", 1]), json!([[]])),
            (json!(["ops", "watch", "pending", "other", 2]), json!([[]])),
            (
                json!(["ops", "watch", "summary", "count", 1, "42", 0]),
                json!([0]),
            ),
            (
                json!([
                    "ops",
                    "tx",
                    ["pending-set", 1, one, "missing"],
                    ["pending-get", 1, one],
                    ["pending-list", 1],
                    ["pending-count", 1, "42", 0]
                ]),
                json!([null, [], 0]),
            ),
            (
                json!(["ops", "drain", "list", "other", "count"]),
                json!([[], [], []]),
            ),
            (
                json!([
                    "ops",
                    "tx",
                    ["add", two, "sent"],
                    ["add", one, "sent"],
                    ["add", four, "sent"],
                    ["add", three, "sent"],
                    ["pending-set", 1, two, "second"],
                    ["pending-set", 1, four, "other peer"],
                    ["pending-set", 1, three, "other namespace"],
                    ["pending-set", 1, one, "first"],
                    ["pending-set", 2, two, "other type"],
                    ["pending-get", 1, two],
                    ["pending-get", 2, two],
                    ["pending-get", 3, two],
                    ["pending-list", 1],
                    ["pending-list", 2],
                    ["pending-count", 1, "42", 0],
                    ["pending-count", 2, "42", 0],
                    ["pending-count", 1, "42", 1],
                    ["pending-count", 1, "43", 0]
                ]),
                json!([
                    "second",
                    "other type",
                    null,
                    [first, second, other_namespace, other_peer],
                    [other_type],
                    2,
                    1,
                    1,
                    0
                ]),
            ),
            (
                json!(["ops", "drain", "list", "other", "count"]),
                json!([
                    [[first, second, other_namespace, other_peer]],
                    [[other_type]],
                    [2]
                ]),
            ),
            (
                json!([
                    "ops",
                    "tx",
                    ["pending-set", 1, two, "revised"],
                    ["pending-get", 1, two],
                    ["pending-count", 1, "42", 0]
                ]),
                json!(["revised", 2]),
            ),
            (
                json!(["ops", "drain", "list", "other", "count"]),
                json!([[[first, revised, other_namespace, other_peer]], [], []]),
            ),
            (
                json!(["ops", "tx", ["pending-set", 1, two, "revised"]]),
                json!([]),
            ),
            (
                json!(["ops", "drain", "list", "other", "count"]),
                json!([[[first, revised, other_namespace, other_peer]], [], []]),
            ),
            (
                json!([
                    "ops",
                    "tx",
                    ["pending-set", 1, one, null],
                    ["pending-get", 1, one],
                    ["pending-count", 1, "42", 0]
                ]),
                json!([null, 1]),
            ),
            (
                json!(["ops", "drain", "list", "other", "count"]),
                json!([[[revised, other_namespace, other_peer]], [], [1]]),
            ),
            (
                json!(["ops", "tx", ["pending-set", 1, one, null]]),
                json!([]),
            ),
            (
                json!(["ops", "drain", "list", "other", "count"]),
                json!([[], [], []]),
            ),
            (
                json!(["ops", "unwatch", "list", "other", "count"]),
                json!([]),
            ),
            (json!(["restart"]), json!([])),
            (
                json!([
                    "ops",
                    "tx",
                    ["pending-list", 1],
                    ["pending-list", 2],
                    ["pending-count", 1, "42", 0],
                    ["pending-count", 2, "42", 0]
                ]),
                json!([[revised, other_namespace, other_peer], [other_type], 1, 1]),
            ),
            (
                json!(["ops", "watch", "pending", "list", 1]),
                json!([[revised, other_namespace, other_peer]]),
            ),
            (
                json!(["ops", "watch", "pending", "other", 2]),
                json!([[other_type]]),
            ),
            (
                json!(["ops", "watch", "summary", "count", 1, "42", 0]),
                json!([1]),
            ),
            (
                json!([
                    "ops",
                    "tx",
                    ["delete", two],
                    ["pending-get", 1, two],
                    ["pending-get", 2, two],
                    ["pending-count", 1, "42", 0],
                    ["pending-count", 2, "42", 0],
                    ["pending-count", 1, "42", 1]
                ]),
                json!([null, null, 0, 0, 1]),
            ),
            (
                json!(["ops", "drain", "list", "other", "count"]),
                json!([[[other_namespace, other_peer]], [[]], [0]]),
            ),
        ],
    );
}

#[test]
fn unsent_and_failed_queues_follow_message_state_across_reopen() {
    let one = json!(["42", 0, 1]);
    let two = json!(["42", 0, 2]);
    let three = json!(["43", 0, 3]);
    let four = json!(["43", 1, 4]);
    operations_case(
        "O03",
        vec![
            (json!(["ops", "watch", "unsent", "unsent"]), json!([[]])),
            (
                json!(["ops", "watch", "failed", "fail42", "42"]),
                json!([[]]),
            ),
            (
                json!(["ops", "watch", "failed", "fail43", "43"]),
                json!([[]]),
            ),
            (
                json!([
                    "ops",
                    "tx",
                    ["add", three, "failed-unsent"],
                    ["add", one, "unsent"],
                    ["add", two, "sent"],
                    ["add", four, "sending"],
                    ["outbox"],
                    ["failed-list", "42"],
                    ["failed-list", "43"]
                ]),
                json!([[one, three, four], [], [three]]),
            ),
            (
                json!(["ops", "drain", "unsent", "fail42", "fail43"]),
                json!([[[one, four]], [], [[three]]]),
            ),
            (
                json!([
                    "ops",
                    "tx",
                    ["update", one, "sending"],
                    ["update", two, "sent"],
                    ["outbox"]
                ]),
                json!([[one, three, four]]),
            ),
            (
                json!(["ops", "drain", "unsent", "fail42", "fail43"]),
                json!([[], [], []]),
            ),
            (
                json!([
                    "ops",
                    "tx",
                    ["update", one, "failed"],
                    ["update", three, "unsent"],
                    ["outbox"],
                    ["failed-list", "42"],
                    ["failed-list", "43"]
                ]),
                json!([[one, three, four], [one], []]),
            ),
            (
                json!(["ops", "drain", "unsent", "fail42", "fail43"]),
                json!([[[three, four]], [[one]], [[]]]),
            ),
            (
                json!(["ops", "unwatch", "unsent", "fail42", "fail43"]),
                json!([]),
            ),
            (json!(["restart"]), json!([])),
            (
                json!([
                    "ops",
                    "tx",
                    ["outbox"],
                    ["failed-list", "42"],
                    ["failed-list", "43"]
                ]),
                json!([[one, three, four], [one], []]),
            ),
            (
                json!(["ops", "watch", "unsent", "unsent"]),
                json!([[three, four]]),
            ),
            (
                json!(["ops", "watch", "failed", "fail42", "42"]),
                json!([[one]]),
            ),
            (
                json!(["ops", "watch", "failed", "fail43", "43"]),
                json!([[]]),
            ),
            (
                json!([
                    "ops",
                    "tx",
                    ["update", one, "unsent"],
                    ["update", three, "sent"],
                    ["delete", four],
                    ["outbox"],
                    ["failed-list", "42"]
                ]),
                json!([[one], []]),
            ),
            (
                json!(["ops", "drain", "unsent", "fail42", "fail43"]),
                json!([[[one]], [[]], []]),
            ),
            (
                json!(["ops", "tx", ["update", one, "failed"], ["outbox"]]),
                json!([[one]]),
            ),
            (
                json!(["ops", "drain", "unsent", "fail42", "fail43"]),
                json!([[[]], [[one]], []]),
            ),
            (
                json!([
                    "ops",
                    "tx",
                    ["delete", one, two],
                    ["outbox"],
                    ["failed-list", "42"]
                ]),
                json!([[], []]),
            ),
            (
                json!(["ops", "drain", "unsent", "fail42", "fail43"]),
                json!([[], [[]], []]),
            ),
        ],
    );
}
