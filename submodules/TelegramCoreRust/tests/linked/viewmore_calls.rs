use serde_json::{json, Value};

const ANNA: i64 = 5;
const BORIS: i64 = 6;
const DAY: i64 = 86_400;
const START: i64 = 100 * DAY + 100;

fn run(steps: Vec<Value>) -> Value {
    super::require_linked_backend();
    crate::common::batch("linked-viewmore_calls", &[json!({"steps": steps})])
        .pop()
        .unwrap()
}

fn users() -> Value {
    json!({"op":"users","ids":[ANNA, BORIS]})
}

fn call(peer: i64, id: i64, time: i64) -> Value {
    json!({"peer":peer,"id":id,"time":time})
}

fn conference(peer: i64, id: i64, time: i64, call_id: i64) -> Value {
    json!({"peer":peer,"id":id,"time":time,"conference":call_id})
}

fn store(messages: Value) -> Value {
    json!({"op":"replace","peer":ANNA,"messages":messages})
}

fn calls() -> Value {
    json!({"op":"calls"})
}

#[test]
fn calls_of_one_peer_on_different_days_are_listed_apart() {
    let actual = run(vec![
        users(),
        store(json!([
            call(ANNA, 1, START),
            call(ANNA, 2, START + 1),
            call(ANNA, 3, START + 3 * DAY),
        ])),
        calls(),
    ]);
    assert_eq!(actual, json!([null, null, [[2, [1, 2]], [3, [3]]]]));
}

#[test]
fn calls_of_different_peers_are_listed_apart() {
    let actual = run(vec![
        users(),
        store(json!([
            call(ANNA, 1, START),
            call(BORIS, 2, START + 1),
            call(BORIS, 3, START + 2),
        ])),
        calls(),
    ]);
    assert_eq!(actual, json!([null, null, [[1, [1]], [3, [2, 3]]]]));
}

#[test]
fn conference_calls_group_by_call_identifier_across_peers() {
    let actual = run(vec![
        users(),
        store(json!([
            conference(ANNA, 1, START, 70),
            conference(BORIS, 2, START + 1, 70),
            conference(BORIS, 3, START + 2, 71),
            call(BORIS, 4, START + 3),
        ])),
        calls(),
    ]);
    assert_eq!(
        actual,
        json!([null, null, [[2, [1, 2]], [3, [3]], [4, [4]]]])
    );
}

#[test]
fn a_hole_in_the_call_history_splits_a_group() {
    let boundary = json!({"id":1,"time":START + 1});
    let above = json!({"id":1,"time":START + 3});
    let actual = run(vec![
        users(),
        json!({"op":"replace","peer":ANNA,"with":boundary,"messages":[call(ANNA, 2, START + 2)]}),
        json!({"op":"replace","peer":ANNA,"index":boundary,"with":above,"messages":[call(ANNA, 5, START + 4)]}),
        calls(),
    ]);
    assert_eq!(actual, json!([null, null, null, [[2, [2]], [5, [5]]]]));
}
