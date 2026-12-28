use serde_json::{json, Value};

type Bytes = Vec<u8>;

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}
fn text(value: &str) -> Bytes {
    let mut data = vec![value.len() as u8];
    data.extend_from_slice(value.as_bytes());
    data.resize(data.len().next_multiple_of(4), 0);
    data
}
fn request(message: u32, hash: i64) -> Bytes {
    [
        words(&[0x6fc53181, 0xdde8a54c]),
        long(41),
        long(1041),
        words(&[message]),
        long(hash),
    ]
    .concat()
}
fn state(hash: i64, data: &str, period: u32) -> Value {
    let body = [
        words(&[0x04493bff]),
        long(hash),
        text(data),
        words(&[period]),
    ]
    .concat();
    json!({"data": body, "hold": false})
}
fn unchanged(period: u32) -> Value {
    json!({"data": words(&[0xb9196e57, period]), "hold": false})
}
fn held(mut reply: Value) -> Value {
    reply["hold"] = json!(true);
    reply
}
fn run(input: Value) -> Value {
    super::require_linked_backend();
    crate::common::batch("linked-statemore_widget", &[input]).remove(0)
}

#[test]
fn a_new_state_is_written_to_every_registered_message_and_its_hash_polled() {
    let out = run(json!({
        "storePeer": true,
        "messages": [{"id": 9, "widget": 77}, {"id": 10, "widget": 77}],
        "replies": [state(5, "one", 5), unchanged(3600)],
        "steps": [
            {"op":"subscribe","name":"a","message":9,"widget":77},
            {"op":"waitWidget","message":9,"hash":5},
            {"op":"widget","message":9},
            {"op":"widget","message":10},
            {"op":"subscribe","name":"b","message":10,"widget":77},
            {"op":"waitWidget","message":10,"hash":5},
            {"op":"widget","message":10},
            {"op":"count"},
            {"op":"waitRpc","count":2},
            {"op":"quiet","seconds":0.5},
            {"op":"count"},
            {"op":"widget","message":9}
        ]
    }));
    assert_eq!(
        out["trace"],
        json!([
            true,
            ["one", 5],
            [null, null],
            true,
            ["one", 5],
            1,
            true,
            2,
            ["one", 5]
        ])
    );
    assert_eq!(out["rpc"], json!([request(9, 0), request(9, 5)]));
}

#[test]
fn disagreeing_message_hashes_owe_a_full_poll_after_an_unchanged_answer() {
    let out = run(json!({
        "storePeer": true,
        "messages": [
            {"id": 9, "widget": 77, "data": "old", "hash": 3},
            {"id": 10, "widget": 77, "data": "new", "hash": 4}
        ],
        "replies": [held(unchanged(3600)), state(6, "full", 3600)],
        "steps": [
            {"op":"subscribe","name":"a","message":9,"widget":77},
            {"op":"waitRpc","count":1},
            {"op":"subscribe","name":"b","message":10,"widget":77},
            {"op":"count"},
            {"op":"release"},
            {"op":"waitWidget","message":10,"hash":6},
            {"op":"widget","message":9},
            {"op":"widget","message":10},
            {"op":"count"}
        ]
    }));
    assert_eq!(
        out["trace"],
        json!([true, 1, true, ["full", 6], ["full", 6], 2])
    );
    assert_eq!(out["rpc"], json!([request(9, 3), request(9, 0)]));
}

#[test]
fn an_empty_state_clears_the_data_and_other_widgets_are_left_alone() {
    let out = run(json!({
        "storePeer": true,
        "messages": [
            {"id": 9, "widget": 77, "data": "old", "hash": 3},
            {"id": 10, "widget": 88, "data": "other", "hash": 1},
            {"id": 11}
        ],
        "replies": [held(state(8, "", 3600))],
        "steps": [
            {"op":"subscribe","name":"a","message":9,"widget":77},
            {"op":"waitRpc","count":1},
            {"op":"subscribe","name":"b","message":10,"widget":77},
            {"op":"subscribe","name":"c","message":11,"widget":77},
            {"op":"release"},
            {"op":"waitWidget","message":9,"hash":8},
            {"op":"widget","message":9},
            {"op":"widget","message":10},
            {"op":"widget","message":11},
            {"op":"count"}
        ]
    }));
    assert_eq!(
        out["trace"],
        json!([true, true, [null, 8], ["other", 1], [], 1])
    );
    assert_eq!(out["rpc"], json!([request(9, 3)]));
}

#[test]
fn the_next_registration_carries_the_poll_and_no_registration_stops_it() {
    let out = run(json!({
        "storePeer": true,
        "messages": [{"id": 9, "widget": 77}, {"id": 10, "widget": 77}],
        "replies": [held(state(5, "one", 1)), unchanged(1), unchanged(1)],
        "steps": [
            {"op":"subscribe","name":"a","message":9,"widget":77},
            {"op":"waitRpc","count":1},
            {"op":"subscribe","name":"b","message":10,"widget":77},
            {"op":"release"},
            {"op":"waitWidget","message":10,"hash":5},
            {"op":"dispose","name":"a"},
            {"op":"count"},
            {"op":"waitRpc","count":2},
            {"op":"dispose","name":"b"},
            {"op":"quiet","seconds":6},
            {"op":"count"},
            {"op":"subscribe","name":"c","message":9,"widget":77},
            {"op":"waitRpc","count":3},
            {"op":"destroy"},
            {"op":"quiet","seconds":6},
            {"op":"count"}
        ]
    }));
    assert_eq!(out["trace"], json!([true, true, 1, true, 2, true, 3]));
    assert_eq!(
        out["rpc"],
        json!([request(9, 0), request(10, 5), request(9, 5)])
    );
}

#[test]
fn a_carrier_without_a_stored_peer_sends_nothing() {
    let out = run(json!({
        "storePeer": false,
        "messages": [{"id": 9, "widget": 77}],
        "replies": [],
        "steps": [
            {"op":"subscribe","name":"a","message":9,"widget":77},
            {"op":"quiet","seconds":1},
            {"op":"count"},
            {"op":"widget","message":9}
        ]
    }));
    assert_eq!(out["trace"], json!([0, [null, null]]));
    assert_eq!(out["rpc"], json!([]));
}
