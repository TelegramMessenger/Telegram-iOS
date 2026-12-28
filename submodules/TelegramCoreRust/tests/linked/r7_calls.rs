use serde_json::{json, Value};

fn words(values: &[u32]) -> Vec<u8> {
    values.iter().flat_map(|v| v.to_le_bytes()).collect()
}

fn long(value: i64) -> Vec<u8> {
    value.to_le_bytes().to_vec()
}

fn blob(value: &[u8]) -> Vec<u8> {
    assert!(value.len() < 254);
    let mut bytes = vec![value.len() as u8];
    bytes.extend_from_slice(value);
    bytes.resize((bytes.len() + 3) & !3, 0);
    bytes
}

fn vector(records: &[Vec<u8>]) -> Vec<u8> {
    let mut bytes = words(&[0x1cb5c415, records.len() as u32]);
    for r in records {
        bytes.extend_from_slice(r);
    }
    bytes
}

fn updates(records: &[Vec<u8>]) -> Vec<u8> {
    [
        words(&[0x74ae4240]),
        vector(records),
        vector(&[]),
        vector(&[]),
        words(&[7200, 0]),
    ]
    .concat()
}

fn run(input: Value) -> Value {
    super::require_linked_backend();
    crate::common::batch("linked-r7_calls", &[input])
        .pop()
        .unwrap()
}

fn mute(can_unmute: bool, muted_by_you: bool, volume: Option<i32>) -> Value {
    json!({"canUnmute": can_unmute, "mutedByYou": muted_by_you, "volume": volume})
}

#[test]
fn mute_change_made_while_removing_a_pending_one_is_replaced_by_the_outer_change() {
    let first = mute(false, true, None);
    let by_state = run(json!({
        "kind": "mute_reentry",
        "a": first,
        "b": mute(true, false, Some(100)),
        "c": mute(false, false, Some(100))
    }));
    assert_eq!(
        by_state,
        json!([
            null,
            [false, true, null],
            null,
            [false, false, 100],
            [true, false, 100]
        ])
    );
    let by_volume = run(json!({
        "kind": "mute_reentry",
        "a": first,
        "b": mute(false, false, Some(200)),
        "c": mute(false, false, Some(300))
    }));
    assert_eq!(
        by_volume,
        json!([
            null,
            [false, true, null],
            null,
            [false, false, 300],
            [false, false, 200]
        ])
    );
    let by_request = run(json!({
        "kind": "mute_reentry",
        "a": first,
        "b": mute(false, false, Some(200)),
        "c": mute(false, false, Some(200))
    }));
    assert_eq!(
        by_request,
        json!([
            null,
            [false, true, null],
            null,
            [false, false, 200],
            [false, false, 200]
        ])
    );
}

#[test]
fn participant_update_is_dropped_when_the_context_is_released_before_peers_load() {
    assert_eq!(
        run(json!({"kind": "released_update", "keep": true})),
        json!({"events": [[5, false]], "released": false})
    );
    assert_eq!(
        run(json!({"kind": "released_update", "keep": false})),
        json!({"events": [], "released": true})
    );
}

#[test]
fn send_and_delete_all_make_no_request_when_released_before_the_peer_loads() {
    for kind in ["released_send", "released_delete_all"] {
        assert_eq!(
            run(json!({"kind": kind, "keep": true})),
            json!({"requests": 1, "released": false}),
            "{kind}"
        );
        assert_eq!(
            run(json!({"kind": kind, "keep": false})),
            json!({"requests": 0, "released": true}),
            "{kind}"
        );
    }
}

#[test]
fn incoming_message_is_dropped_when_the_context_is_released_while_it_is_stored() {
    let message = [
        words(&[0xd8326f0d, 0xd8aa840f]),
        long(900),
        long(901),
        words(&[0x1a8afc7e, 0, 55, 0x59511722]),
        long(5),
        words(&[2_000_000_000, 0x751f3146]),
        blob(b"hi"),
        vector(&[]),
    ]
    .concat();
    let incoming = updates(&[message]);
    assert_eq!(
        run(json!({"kind": "released_incoming", "keep": true, "updates": incoming})),
        json!({"maxMessages": 1, "released": false})
    );
    assert_eq!(
        run(json!({"kind": "released_incoming", "keep": false, "updates": incoming})),
        json!({"maxMessages": 0, "released": true})
    );
}

#[test]
fn duplicate_random_id_gives_the_server_id_to_different_copies_that_delete_independently() {
    let reply = updates(&[[words(&[0x4e90bfd6, 9]), long(5)].concat()]);
    let after_reply = json!({
        "messages": [["remote", 9, 1000], ["local", 5, 5]],
        "pinned": [["remote", 9, 5]]
    });
    let by_message = run(json!({
        "kind": "duplicate_random_id",
        "reply": reply,
        "remove": [{"author": 1000}, {"local": false, "id": 9}]
    }));
    assert_eq!(
        by_message,
        json!([
            after_reply,
            {"messages": [["local", 5, 5]], "pinned": [["remote", 9, 5]]},
            {"messages": [["local", 5, 5]], "pinned": []}
        ])
    );
    let by_author = run(json!({
        "kind": "duplicate_random_id",
        "reply": reply,
        "remove": [{"local": true, "id": 5}, {"author": 5}]
    }));
    assert_eq!(
        by_author,
        json!([
            after_reply,
            {"messages": [["remote", 9, 1000]], "pinned": [["remote", 9, 5]]},
            {"messages": [["remote", 9, 1000]], "pinned": []}
        ])
    );
}

#[test]
fn conference_message_that_cannot_be_encoded_is_sent_unencrypted() {
    let prefix = "secret conference words ";
    let encodable: Vec<u16> = prefix.encode_utf16().chain([0x78]).collect();
    let actual = run(json!({"kind": "unencodable_text", "units": encodable}));
    assert_eq!(
        actual,
        json!({"encrypted": 1, "plain": 0, "plainPayload": []})
    );

    let unpaired: Vec<u16> = prefix.encode_utf16().chain([0xd800]).collect();
    let actual = run(json!({"kind": "unencodable_text", "units": unpaired}));
    assert_eq!(actual["encrypted"], json!(0));
    assert_eq!(actual["plain"], json!(1));
    let payload: Vec<u8> = serde_json::from_value(actual["plainPayload"].clone()).unwrap();
    assert!(payload
        .windows(prefix.len())
        .any(|window| window == prefix.as_bytes()));
}

#[test]
fn call_log_is_not_uploaded_when_the_compressed_copy_cannot_be_written() {
    assert_eq!(
        run(json!({"kind": "call_log", "writable": true})),
        json!({"uploads": 1, "saves": 1})
    );
    assert_eq!(
        run(json!({"kind": "call_log", "writable": false})),
        json!({"uploads": 0, "saves": 0})
    );
}
