use crate::common::batch;
use serde_json::{json, Value};

type Bytes = Vec<u8>;

const PEER_A: i64 = 1501;
const PEER_B: i64 = 1502;
const EDIT: &str = "messages.editMessage";
const EPHEMERAL_EDIT: &str = "ephemeral.editMessage";

fn w(values: &[u32]) -> Bytes {
    values.iter().flat_map(|v| v.to_le_bytes()).collect()
}

fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}

fn data(value: &[u8]) -> Bytes {
    assert!(value.len() < 254);
    let mut result = vec![value.len() as u8];
    result.extend_from_slice(value);
    result.resize(result.len().next_multiple_of(4), 0);
    result
}

fn text(value: &str) -> Bytes {
    data(value.as_bytes())
}

fn join(parts: &[Bytes]) -> Bytes {
    parts.concat()
}

fn vector(records: &[Bytes]) -> Bytes {
    join(&[w(&[0x1cb5c415, records.len() as u32]), records.concat()])
}

fn user_peer(id: i64) -> Bytes {
    join(&[w(&[0xdde8a54c]), long(id), long(id + 1000)])
}

fn empty_updates() -> Bytes {
    join(&[
        w(&[0x74ae4240]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
        w(&[7200, 0]),
    ])
}

fn rich_edit_and_pts_updates(peer_id: i64, msg_id: u32) -> Bytes {
    let rich_msg = join(&[
        w(&[0xbaf39d8b, 0]),
        vector(&[join(&[w(&[0x467a0766, 0x744694e0]), text("hi")])]),
        vector(&[]),
        vector(&[]),
    ]);
    let message = join(&[
        w(&[0xf901a47e, 0, 1 << 13, msg_id]),
        join(&[w(&[0x59511722]), long(peer_id)]),
        w(&[7200]),
        text("hi"),
        rich_msg,
    ]);
    let edit_update = join(&[w(&[0xe40370a3]), message, w(&[10, 1])]);
    let pts_changed = w(&[0x3354678f]);
    join(&[
        w(&[0x74ae4240]),
        vector(&[edit_update, pts_changed]),
        vector(&[]),
        vector(&[]),
        w(&[7200, 0]),
    ])
}

fn run(input: Value) -> Value {
    super::require_linked_backend();
    batch("linked-z5_enqueue_edit", &[input]).pop().unwrap()
}

#[test]
fn forward_filters_reply_markup_buttons_and_respects_schedule_attribute() {
    let actual = run(json!({
        "op": "forward",
        "users": [1000, PEER_A, PEER_B],
        "peerA": PEER_A,
        "peerB": PEER_B
    }));
    assert_eq!(
        actual,
        json!({
            "same": {
                "found": true,
                "ns": 1,
                "text": "keep",
                "buttons": null
            },
            "other": {
                "found": true,
                "ns": 1,
                "text": "keep",
                "buttons": null
            },
            "dropped": {
                "found": true,
                "ns": 1,
                "text": "drop",
                "buttons": null
            },
            "scheduled": {
                "found": true,
                "ns": 4,
                "text": "sched",
                "buttons": null
            }
        })
    );
}

#[test]
fn pending_update_manager_ignores_async_progress_and_error_after_cancel() {
    let actual = run(json!({"op": "updateManager"}));
    assert_eq!(
        actual,
        json!({
            "results": ["cancelled", "cancelled"],
            "errors": 0
        })
    );
}

#[test]
fn pending_peer_media_compares_message_ids_handles_secret_chat_and_cleans_up_on_deinit() {
    let actual = run(json!({
        "op": "peerMedia",
        "users": [1000, PEER_A]
    }));
    assert_eq!(
        actual,
        json!({
            "eqDiffId": false,
            "eqSame": true,
            "secretSeen": true
        })
    );
}

#[test]
fn request_edit_message_covers_empty_text_media_attributes_welcome_rich_and_other_updates() {
    let expected_ephemeral = join(&[
        w(&[0x22bae135, (1 << 0) | (1 << 3) | (1 << 6) | (1 << 7)]),
        user_peer(PEER_A),
        w(&[0xb98886cf, 23]),
        text("wel2"),
        w(&[0xe3af4434, 0, 0x3bb3b94a]),
        long(601),
        long(1101),
        data(&[1, 2, 3]),
    ]);
    let actual = run(json!({
        "op": "edit",
        "users": [1000, PEER_A],
        "peer": PEER_A,
        "replies": {
            (EDIT): [
                empty_updates(),
                empty_updates(),
                empty_updates(),
                rich_edit_and_pts_updates(PEER_A, 24)
            ],
            (EPHEMERAL_EDIT): [empty_updates()]
        }
    }));
    assert_eq!(
        actual,
        json!({
            "img": {"ok": true, "vals": ["p:0", "done:true"], "err": null},
            "sched": {"ok": true, "vals": ["p:0", "done:true"], "err": null},
            "act": {"ok": true, "vals": ["done:true"], "err": null},
            "wel": {"ok": true, "vals": ["p:3", "done:true"], "err": null},
            "rich": {"ok": true, "vals": ["p:0", "done:true"], "err": null},
            "editCount": 4,
            "ephemeralCount": 1,
            "ephemeralPayload": [expected_ephemeral]
        })
    );
}
