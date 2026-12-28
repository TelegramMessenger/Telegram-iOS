use serde_json::{json, Value};

type Bytes = Vec<u8>;
const MARKER: i64 = 777;
const A: i64 = 501;
const B: i64 = 502;

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}
fn vector(items: &[Bytes]) -> Bytes {
    [words(&[0x1cb5c415, items.len() as u32]), items.concat()].concat()
}
fn request(channels: &[i64]) -> Bytes {
    let items: Vec<Bytes> = channels
        .iter()
        .map(|id| [words(&[0xfcaafeb7, 0x27bcbbfc]), long(*id), long(id + 2000)].concat())
        .collect();
    [words(&[0xe470bcfd]), vector(&items)].concat()
}
fn channel(id: i64) -> Bytes {
    [
        words(&[0x7ad15240, (1 << 13) | (1 << 5), 0]),
        long(id),
        long(id + 2000),
        words(&[0x61684307, 0x6c656e6e]),
        words(&[0x37c1011c, 1]),
    ]
    .concat()
}
fn peer_dialogs(id: i64, pts: u32) -> Bytes {
    let dialog = [
        words(&[0xfc89f7f3, 1, 0xa2a5371e]),
        long(id),
        words(&[0, 0, 0, 0, 0, 0, 0, 0x99622c0c, 0, pts]),
    ]
    .concat();
    [
        words(&[0xa749f3e5, 0]),
        vector(&[dialog]),
        vector(&[]),
        vector(&[channel(id)]),
        vector(&[]),
        words(&[0xa56c2a3e, 1, 2, 3, 4, 0]),
    ]
    .concat()
}
fn route(id: i64, reply: Value) -> Value {
    json!([long(id), reply])
}
fn run(routes: Value, steps: Value) -> Value {
    super::require_linked_backend();
    let input = json!({"marker": MARKER, "routes": routes, "steps": steps});
    crate::common::batch("linked-state_channel_reset", &[input])
        .pop()
        .unwrap()
}
fn channels() -> [Value; 3] {
    [
        json!(["state"]),
        json!(["channel", A, A + 2000, 7]),
        json!(["channel", B, B + 2000, null]),
    ]
}

#[test]
fn a_cycle_without_channels_to_reset_ends_at_once() {
    let [_, a, b] = channels();
    let got = run(
        json!([]),
        json!([
            a,
            b,
            ["queue", false, [["end", [1]]]],
            ["calls", 0],
            ["queue", false, [["add", []], ["end", [2]]]],
            ["calls", 1],
            ["queue", false, [["end", [3]]]],
            ["calls", 0],
            ["queue", false, [["add", [[A, 9]]], ["end", [4]]]],
            ["calls", 1],
            ["snapshot", [A, B]],
        ]),
    );
    assert_eq!(
        got,
        json!({
            "trace": [
                ["returns", [false]],
                ["calls", []],
                ["returns", [true]],
                ["calls", [[[2], false]]],
                ["returns", [false]],
                ["calls", []],
                ["returns", [true]],
                ["calls", [[[4], false]]],
                ["snapshot", [], [[7, null], null]],
            ],
            "requests": [],
        })
    );
}

#[test]
fn pending_channels_are_recorded_and_replayed_once_the_chain_ends() {
    let [state, a, b] = channels();
    let got = run(
        json!([
            route(A, json!(peer_dialogs(A, 40))),
            route(B, json!(peer_dialogs(B, 50))),
        ]),
        json!([
            state,
            a,
            b,
            [
                "queue",
                true,
                [
                    ["add", [[A, 10], [A, 12], [A, null], [B, null], [B, 3]]],
                    ["add", [[A, 5]]],
                ]
            ],
            ["answered", 2],
            ["calls", 0],
            ["snapshot", [A, B]],
            ["queue", false, [["end", [8]]]],
            ["calls", 1],
            ["snapshot", [A, B]],
            ["queue", false, [["end", [9]]]],
        ]),
    );
    assert_eq!(
        got,
        json!({
            "trace": [
                ["returns", []],
                ["calls", []],
                ["snapshot", [[B, null, MARKER], [A, 5, MARKER]], [[7, null], null]],
                ["returns", [true]],
                ["calls", [[[8], true]]],
                ["snapshot", [], [[40, 40], [50, 50]]],
                ["returns", [false]],
            ],
            "requests": [request(&[B]), request(&[A])],
        })
    );
}

#[test]
fn a_chain_that_ends_before_the_replies_waits_for_them_and_keeps_every_chain_event() {
    let [state, a, b] = channels();
    let got = run(
        json!([
            route(A, json!("CHANNEL_PRIVATE")),
            route(B, json!("CHANNEL_INVALID")),
        ]),
        json!([
            state,
            a,
            b,
            [
                "queue",
                false,
                [["add", [[A, 1], [B, 2]]], ["end", [11]], ["end", [12]]]
            ],
            ["calls", 1],
            ["snapshot", [A, B]],
        ]),
    );
    assert_eq!(
        got,
        json!({
            "trace": [
                ["returns", [true, true]],
                ["calls", [[[11, 12], true]]],
                ["snapshot", [], [[7, null], null]],
            ],
            "requests": [request(&[A]), request(&[B])],
        })
    );
}

#[test]
fn a_second_chain_end_before_the_replay_is_delivered_replays_and_reports_again() {
    let [state, a, _] = channels();
    let got = run(
        json!([route(A, json!(peer_dialogs(A, 40)))]),
        json!([
            state,
            a,
            ["queue", false, [["add", [[A, 5]]]]],
            ["answered", 1],
            ["queue", true, [["end", [1]], ["end", [2]]]],
            ["calls", 2],
            ["snapshot", [A]],
        ]),
    );
    assert_eq!(
        got,
        json!({
            "trace": [
                ["returns", []],
                ["returns", [true, true]],
                ["calls", [[[1], true], [[1, 2], true]]],
                ["snapshot", [], [[40, 40]]],
            ],
            "requests": [request(&[A])],
        })
    );
}

#[test]
fn a_channel_added_while_the_replay_is_in_flight_keeps_its_record_and_loses_its_reset() {
    let [state, a, b] = channels();
    let got = run(
        json!([
            route(A, json!(peer_dialogs(A, 40))),
            route(B, json!(peer_dialogs(B, 50))),
        ]),
        json!([
            state,
            a,
            b,
            ["queue", false, [["add", [[A, 5]]]]],
            ["answered", 1],
            ["queue", true, [["end", [1]], ["add", [[B, 6]]]]],
            ["calls", 1],
            ["snapshot", [A, B]],
            ["queue", false, [["end", [2]]]],
        ]),
    );
    assert_eq!(
        got["trace"],
        json!([
            ["returns", []],
            ["returns", [true]],
            ["calls", [[[1], true]]],
            ["snapshot", [[B, 6, MARKER]], [[40, 40], null]],
            ["returns", [false]],
        ])
    );
    assert_eq!(got["requests"][0], json!(request(&[A])));
}
