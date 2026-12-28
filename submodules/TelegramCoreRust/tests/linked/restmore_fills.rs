use crate::common::batch;
use serde_json::{json, Value};

type Bytes = Vec<u8>;

const PHOTO: u32 = 1;
const LIVE_LOCATION: u32 = 64;

fn words(values: &[u32]) -> Bytes {
    values.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn text(value: &str) -> Bytes {
    let mut data = vec![value.len() as u8];
    data.extend_from_slice(value.as_bytes());
    data.resize((data.len() + 3) & !3, 0);
    data
}

fn vector(items: &[Bytes]) -> Bytes {
    [words(&[0x1cb5c415, items.len() as u32]), items.concat()].concat()
}

fn hex(value: &[u8]) -> String {
    value.iter().map(|x| format!("{x:02x}")).collect()
}

fn run(steps: Vec<Value>) -> Value {
    super::require_linked_backend();
    batch("linked-restmore_fills", &[json!({ "steps": steps })])
        .pop()
        .unwrap()
}

fn message(id: i32, body: &str) -> Value {
    json!({"id": id, "text": body})
}

fn partial(body: &str) -> Value {
    json!({"id": null, "text": body})
}

fn row(id: i32, body: &str) -> Value {
    json!([id, body, null, null])
}

fn partial_row(body: &str) -> Value {
    json!([null, body, null, null])
}

fn reactions(flags: u32, counts: &[(&str, u32)]) -> String {
    let counts: Vec<Bytes> = counts
        .iter()
        .map(|(emoji, count)| {
            [
                words(&[0xa3d1cb80, 0, 0x1b2286b8]),
                text(emoji),
                words(&[*count]),
            ]
            .concat()
        })
        .collect();
    hex(&[words(&[0x0a339f0b, flags]), vector(&counts)].concat())
}

fn poll_results(flags: u32, counts: [u32; 2], total: u32) -> String {
    let voters: Vec<Bytes> = counts
        .iter()
        .enumerate()
        .map(|(option, count)| {
            [
                words(&[0x3645230a, 4]),
                vec![1, option as u8, 0, 0],
                words(&[*count]),
                vector(&[]),
            ]
            .concat()
        })
        .collect();
    hex(&[
        words(&[0xba7bb15e, flags | 2 | 4]),
        vector(&voters),
        words(&[total]),
    ]
    .concat())
}

#[test]
fn only_cloud_fills_of_private_chats_and_basic_groups_reconcile() {
    let cases = [
        ("chat", "user", 0, json!("everywhere"), true),
        ("chat", "group", 0, json!("everywhere"), true),
        ("thread", "user", 0, json!("everywhere"), true),
        ("comments", "user", 0, json!("everywhere"), false),
        ("chat", "channel", 0, json!("everywhere"), false),
        ("chat", "secret", 0, json!("everywhere"), false),
        ("chat", "user", 1, json!("everywhere"), false),
        ("chat", "user", 0, json!(["tag", PHOTO]), true),
        ("chat", "user", 0, json!(["tag", LIVE_LOCATION]), false),
        ("chat", "user", 0, json!("custom"), false),
    ];
    let output = run(cases
        .iter()
        .map(|(thread, peer, namespace, space, _)| {
            json!(["reconciles", thread, peer, namespace, space])
        })
        .collect());
    assert_eq!(
        output,
        json!(cases.iter().map(|case| case.4).collect::<Vec<_>>())
    );
}

#[test]
fn a_confirmation_round_takes_the_candidates_nearest_the_edge_and_cuts_the_closed_range() {
    let candidates = json!([20, 5, 15, 12, 8]);
    let output = run(vec![
        json!(["plan", candidates, ["around", 10], [1, 30], 2]),
        json!(["plan", candidates, ["range", 30, 1], [1, 30], 2]),
        json!(["plan", candidates, ["range", 1, 30], [1, 30], 2]),
        json!(["plan", candidates, ["around", 10], [1, 30], 5]),
        json!(["plan", candidates, ["around", 10], [1, 30], 0]),
    ]);
    assert_eq!(
        output,
        json!([
            [[8, 12], [6, 14]],
            [[20, 15], [13, 30]],
            [[5, 8], [1, 11]],
            [[8, 12, 5, 15, 20], [1, 30]],
            [[8], [6, 11]],
        ])
    );
}

#[test]
fn an_answer_does_not_overwrite_messages_written_or_deleted_after_it_was_parsed() {
    let answer = json!([
        message(1, "a1"),
        message(2, "a2"),
        message(3, "a3"),
        message(4, "a4"),
        partial("p"),
    ]);
    let output = run(vec![
        json!([
            "add",
            [message(1, "s1"), message(2, "s2"), message(3, "s3")]
        ]),
        json!(["snapshot", answer]),
        json!(["edit", 2, "newer"]),
        json!(["delete", [3]]),
        json!(["answer", answer]),
    ]);
    assert_eq!(
        output,
        json!([3, [1, 2, 3], [row(1, "a1"), row(4, "a4"), partial_row("p")],])
    );
}

#[test]
fn deleted_and_queued_for_deletion_messages_are_not_stored_again() {
    let ids = [1, 2, 3, 4, 5, 6, 7, 9];
    let fetched: Vec<Value> = ids
        .iter()
        .map(|id| message(*id, "f"))
        .chain([partial("p")])
        .collect();
    let output = run(vec![
        json!(["add", [message(3, "stored")]]),
        json!(["delete", [5]]),
        json!(["queueRemove", [6]]),
        json!(["queueRemoveChat"]),
        json!(["queueClear", 4, null, null]),
        json!(["queueClear", 2, null, null]),
        json!(["queueClear", 100, 7, null]),
        json!(["queueClear", 100, null, 50]),
        json!(["filter", fetched, 0]),
        json!(["filter", fetched, 1]),
    ]);
    assert_eq!(
        output,
        json!([
            1,
            [row(7, "f"), row(9, "f"), partial_row("p")],
            [row(3, "f"), row(7, "f"), row(9, "f"), partial_row("p")],
        ])
    );
}

#[test]
fn a_fetched_message_takes_the_edit_reactions_and_poll_results_that_arrived_during_the_fetch() {
    let fetched = json!([
        message(1, "one"),
        {"id": 2, "text": "two", "reaction": "👍"},
        message(3, "three"),
        {"id": 4, "text": "four", "poll": true},
        {"id": 5, "text": "five", "poll": true},
        message(6, "six"),
        message(7, "seven"),
        partial("p"),
    ]);
    let output = run(vec![
        json!(["recordEdit", message(1, "stale edit")]),
        json!(["mark"]),
        json!(["recordReactions", 7, reactions(0, &[("👍", 9)])]),
        json!(["recordEdit", message(7, "edited seven")]),
        json!(["recordReactions", 2, reactions(1, &[("👍", 2), ("❤", 3)])]),
        json!(["recordReactions", 3, reactions(0, &[("❤", 4)])]),
        json!(["recordPoll", 4, poll_results(1, [5, 6], 11)]),
        json!(["recordPoll", 5, poll_results(0, [7, 8], 15)]),
        json!(["recordPoll", 6, poll_results(0, [1, 1], 2)]),
        json!(["edits", fetched]),
    ]);
    assert_eq!(
        output,
        json!([[
            row(1, "one"),
            [2, "two", "👍=2@0,❤=3", null],
            [3, "three", "❤=4", null],
            [4, "four", null, [[[[0], 5, true], [[1], 6, false]], 11]],
            [5, "five", null, [[[[0], 7, false], [[1], 8, false]], 15]],
            row(6, "six"),
            row(7, "edited seven"),
            partial_row("p"),
        ]])
    );
}

#[test]
fn stale_answers_are_measured_from_the_deletion_record_lifetime_and_restarts_back_off() {
    let output = run(vec![json!([
        "age",
        [0, 1, 2, 3, 6, 7, 8, 100],
        [0, 260, 280]
    ])]);
    assert_eq!(
        output,
        json!([[270, [1, 1, 2, 4, 32, 60, 60, 60], [false, false, true]]])
    );
}
