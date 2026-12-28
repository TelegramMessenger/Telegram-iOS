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

fn profile_photo_reply(photo: Vec<u8>) -> Vec<u8> {
    [words(&[0x20212ca8]), photo, vector(&[])].concat()
}

fn run(input: Value) -> Value {
    super::require_linked_backend();
    crate::common::batch("linked-r7_peers", &[input])
        .pop()
        .unwrap()
}

#[test]
fn bot_username_reorder_writes_only_when_a_channel_is_stored_under_the_bot_id() {
    let names = ["second", "first"];
    assert_eq!(
        run(json!({"kind": "reorder_bot_names", "replaced": false, "names": names})),
        json!({"channel": false, "names": []})
    );
    assert_eq!(
        run(json!({"kind": "reorder_bot_names", "replaced": true, "names": names})),
        json!({"channel": true, "names": ["second", "first"]})
    );
}

#[test]
fn profile_upload_refuses_an_encrypted_preupload_of_the_video_or_the_photo() {
    for kind in ["secret_video", "secret_photo"] {
        assert_eq!(
            run(json!({"kind": kind, "encrypt": false})),
            json!({"failed": true, "requests": 1}),
            "{kind}"
        );
        assert_eq!(
            run(json!({"kind": kind, "encrypt": true})),
            json!({"failed": true, "requests": 0}),
            "{kind}"
        );
    }
}

#[test]
fn own_photo_reply_leaves_a_stored_group_under_the_account_id_unchanged() {
    let size = [words(&[0x75c78e60]), blob(b"a"), words(&[80, 80, 4])].concat();
    let uploaded = profile_photo_reply(
        [
            words(&[0xfb197a65, 0]),
            long(22),
            long(23),
            blob(b"ref"),
            words(&[100]),
            vector(&[size]),
            words(&[2]),
        ]
        .concat(),
    );
    let removed = profile_photo_reply([words(&[0x2331b22d]), long(0)].concat());
    for (upload, reply, user_photos) in [(true, uploaded, json!([22])), (false, removed, json!([]))]
    {
        assert_eq!(
            run(
                json!({"kind": "stored_group_photo", "upload": upload, "group": false, "reply": reply})
            ),
            json!({"group": false, "photos": user_photos, "requests": 1}),
            "upload {upload}"
        );
        assert_eq!(
            run(
                json!({"kind": "stored_group_photo", "upload": upload, "group": true, "reply": reply})
            ),
            json!({"group": true, "photos": [11], "requests": 1}),
            "upload {upload}"
        );
    }
}

#[test]
fn chat_status_settings_for_peers_stored_in_unexpected_namespaces() {
    let reply = [
        words(&[0x6880b94d, 0x2441c84b, 1]),
        vector(&[]),
        vector(&[]),
    ]
    .concat();
    let check = |layout: &str, expected: Value| {
        assert_eq!(
            run(json!({"kind": "status_settings", "layout": layout, "reply": reply})),
            expected,
            "{layout}"
        );
    };
    check(
        "cached_secret_data",
        json!({"result": true, "hasCache": true, "flags": 8, "requests": 0}),
    );
    check(
        "user_under_secret_id",
        json!({"result": true, "hasCache": true, "flags": 0, "requests": 0}),
    );
    check(
        "nested_creator",
        json!({"result": true, "hasCache": true, "flags": 0, "requests": 0}),
    );
    check(
        "nested_participant",
        json!({"result": true, "hasCache": true, "flags": 2, "requests": 0}),
    );
    check(
        "nested_contact",
        json!({"result": true, "hasCache": true, "flags": 0, "requests": 0}),
    );
    check(
        "user_under_unknown_namespace",
        json!({"result": true, "hasCache": false, "flags": null, "requests": 1}),
    );
}

#[test]
fn autoremove_timeout_sends_nothing_for_a_secret_chat_stored_under_a_user_id() {
    let expected = [
        words(&[0xb80e5fe4, 0xdde8a54c]),
        long(5),
        long(1005),
        words(&[86400]),
    ]
    .concat();
    assert_eq!(
        run(json!({"kind": "autoremove", "timeout": 86400})),
        json!([expected])
    );
}

#[test]
fn next_unread_channel_is_still_returned_when_the_lookup_runs_long_after_it_was_built() {
    assert_eq!(
        run(json!({"kind": "slow_next_unread", "unread": 4})),
        json!([122, 4])
    );
}

#[test]
fn cached_join_requests_keep_order_but_read_folder_link_flags_from_dates() {
    assert_eq!(
        run(json!({"kind": "cached_requests"})),
        json!([[6, 60, null, true], [5, 50, "please", true]])
    );
}
