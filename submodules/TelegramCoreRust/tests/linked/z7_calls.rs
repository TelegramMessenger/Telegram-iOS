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

fn call(id: i64) -> Vec<u8> {
    [words(&[0xd8aa840f]), long(id), long(901)].concat()
}

fn peer(id: i64) -> Vec<u8> {
    [words(&[0x59511722]), long(id)].concat()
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
    crate::common::batch("linked-z7_calls", &[input])
        .pop()
        .unwrap()
}

#[test]
fn participant_equality_distinguishes_raise_hand_rating() {
    assert_eq!(
        run(json!({"kind": "participant_eq", "a": 10, "b": 10})),
        json!(true)
    );
    assert_eq!(
        run(json!({"kind": "participant_eq", "a": 10, "b": 20})),
        json!(false)
    );
    assert_eq!(
        run(json!({"kind": "participant_eq", "a": null, "b": 1})),
        json!(false)
    );
}

#[test]
fn live_chat_message_params_falls_back_to_defaults_for_json_double_numbers() {
    let actual = run(json!({"kind": "live_chat_params"}));
    assert_eq!(
        actual,
        json!([
            [0, null, 30, 0, null],
            [1, 60, 60, 1, 0x985FDCu32],
            [50, 120, 80, 2, 0x3E9CDFu32],
            [100, 300, 110, 3, 0x5AB03Du32],
            [250, 600, 150, 4, 0xE4A20Au32],
            [500, 900, 200, 7, 0xEE7E20u32],
            [2000, 1800, 280, 10, 0xE6514Eu32],
            [10000, 3600, 400, 20, 0x7C8695u32]
        ])
    );
}

#[test]
fn group_call_participants_recording_overlay_equality_and_released_replies() {
    let empty_updates = updates(&[]);
    let actual = run(json!({
        "kind": "participants_ops",
        "recordReply": empty_updates,
        "muteReply": empty_updates,
        "videoReply": empty_updates
    }));
    let expected_record_req = [
        words(&[0xf128c708, 1 | 2 | 4]),
        call(900),
        blob(b"Rec"),
        words(&[0x997275b5]),
    ]
    .concat();
    assert_eq!(
        actual,
        json!({
            "recordRequests": [expected_record_req],
            "editCount": 2,
            "stateCountBeforeRelease": 2,
            "mutedInOverlay": true,
            "volumeInOverlay": 5000
        })
    );
}

#[test]
fn group_call_messages_pinned_drop_non_matching_commit_and_expiry() {
    let stars_reply = [
        words(&[0x9d1dbd26]),
        long(0),
        vector(&[]),
        vector(&[]),
        vector(&[]),
    ]
    .concat();
    let non_matching_update = [words(&[0x4e90bfd6, 777]), long(999999)].concat();
    let send_reply = updates(&[non_matching_update]);
    let paid_update = [
        words(&[0xd8326f0d]),
        call(900),
        words(&[0x1a8afc7e, 1, 55]),
        peer(5),
        words(&[0, 0x751f3146]),
        blob(b"hi"),
        vector(&[]),
        long(1),
    ]
    .concat();
    let expiring_update = updates(&[paid_update]);
    let actual = run(json!({
        "kind": "messages_ops",
        "starsReply": stars_reply,
        "sendReply": send_reply,
        "expiringUpdate": expiring_update,
        "dateOffset": 60,
        "ttlOffset": -59
    }));
    assert_eq!(
        actual,
        json!({
            "pinnedAfterAdd": 1,
            "pinnedAfterDrop": 0,
            "pendingAfterDrop": 4,
            "pendingAfterNonMatchingReply": 4,
            "pinnedBeforeExpiry": 1,
            "pinnedAfterExpiry": 0,
            "messagesAfterExpiry": 2,
            "sendMessageCount": 1
        })
    );
}
