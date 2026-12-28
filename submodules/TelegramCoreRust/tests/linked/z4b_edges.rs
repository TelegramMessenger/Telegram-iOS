use serde_json::{json, Value};

type Bytes = Vec<u8>;

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|p| p.to_le_bytes()).collect()
}

fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}

fn run(input: Value) -> Value {
    super::require_linked_backend();
    crate::common::batch("linked-z4b_edges", &[input]).remove(0)
}

#[test]
fn scheduled_send_withdrawn_before_it_is_taken_sends_nothing() {
    let out = run(json!({
        "op": "scheduled",
        "message": 5,
        "errors": {"messages.sendScheduledMessages": "MESSAGE_ID_INVALID"}
    }));
    assert_eq!(out["initial"], json!([true, false]));
    assert_eq!(out["withdrawn"], json!([true, false]));
    assert_eq!(out["withdrawnRequests"], json!(0));
    assert_eq!(out["sent"], json!([false, false]));
    let request = [
        words(&[0xbd38850a, 0xdde8a54c]),
        long(41),
        long(1041),
        words(&[0x1cb5c415, 1, 5]),
    ]
    .concat();
    assert_eq!(out["rpc"], json!([request]));
}

#[test]
fn local_channel_list_keeps_broadcasts_once_across_root_and_archive() {
    let out = run(json!({
        "op": "channels",
        "channels": [[10, 0, 1, 400], [11, 0, 0, 300], [12, 1, 1, 200]],
        "holes": [[0, 10, 100], [1, 10, 90], [1, 12, 80]],
        "counts": [10, 1]
    }));
    assert_eq!(out["listed"], json!([[0, 10, 11, 10], [0, 12, 10, 12]]));
    assert_eq!(out["channels"], json!([[10, 12], [10]]));
}
