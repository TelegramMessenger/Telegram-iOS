use serde_json::json;

fn words(parts: &[u32]) -> Vec<u8> {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn tl_bytes(b: &[u8]) -> Vec<u8> {
    assert!(b.len() < 254);
    let mut out = vec![b.len() as u8];
    out.extend_from_slice(b);
    while out.len() % 4 != 0 {
        out.push(0);
    }
    out
}

fn tl_vec(items: &[Vec<u8>]) -> Vec<u8> {
    let mut out = words(&[0x1cb5c415, items.len() as u32]);
    for item in items {
        out.extend_from_slice(item);
    }
    out
}

#[test]
fn account_data_dep_tags_simbind_avatars_and_contacts() {
    super::require_linked_backend();
    let bool_true = words(&[0x997275b5]);
    let user_empty = words(&[0xd3bc4b7a, 1000, 0]);
    let app_config = [words(&[0xdd18782e, 42, 0x99c1d49d]), tl_vec(&[])].concat();
    let photo_size = [
        words(&[0x75c78e60]),
        tl_bytes(b"a"),
        words(&[160, 160, 128]),
    ]
    .concat();
    let photo = [
        words(&[0xfb197a65, 0, 501, 0, 601, 0]),
        tl_bytes(&[1, 2]),
        words(&[7200]),
        tl_vec(&[photo_size]),
        words(&[2]),
    ]
    .concat();
    let photo_reply = [words(&[0x20212ca8]), photo, tl_vec(&[])].concat();
    let updates_combined = [
        words(&[0x725b04c3]),
        tl_vec(&[]),
        tl_vec(&[]),
        tl_vec(&[]),
        words(&[7200, 1, 1]),
    ]
    .concat();
    let updates_too_long = words(&[0xe317af7e]);

    let group_chat = [
        words(&[0x41cbf256, 1, 2000, 0]),
        tl_bytes(b"G"),
        words(&[0x37c1011c, 2, 1, 1]),
    ]
    .concat();
    let group_updates = [
        words(&[0x74ae4240]),
        tl_vec(&[]),
        tl_vec(&[]),
        tl_vec(&[group_chat]),
        words(&[7200, 1]),
    ]
    .concat();

    let peer_settings = words(&[0x2441c84b, 0]);
    let notify_settings = words(&[0x99622c0c, 0]);
    let user_full_inner = [
        words(&[0x12c774ad, 0, 0, 1000, 0]),
        peer_settings,
        notify_settings.clone(),
        words(&[0]),
    ]
    .concat();
    let user_full = [
        words(&[0x3b6d152e]),
        user_full_inner,
        tl_vec(&[]),
        tl_vec(&[]),
    ]
    .concat();
    let chat_participants = words(&[0x8763d3e1, 0, 2000, 0]);
    let chat_full_inner = [
        words(&[0x2633421b, 0, 2000, 0]),
        tl_bytes(b""),
        chat_participants,
        notify_settings,
    ]
    .concat();
    let chat_full = [
        words(&[0xe5d7d19c]),
        chat_full_inner,
        tl_vec(&[]),
        tl_vec(&[]),
    ]
    .concat();

    let inputs = vec![
        json!({"kind": "depTags", "boolTrue": bool_true, "userEmpty": user_empty}),
        json!({"kind": "simBindAndConfig", "appConfig": app_config}),
        json!({
            "kind": "avatarUploads",
            "photoReply": photo_reply,
            "groupUpdates": group_updates,
            "userFull": user_full,
            "chatFull": chat_full
        }),
        json!({"kind": "importContactUpdates", "combined": updates_combined, "tooLong": updates_too_long}),
        json!({"kind": "deviceContactImportInfo"}),
    ];
    let out = crate::common::batch("linked-z8_acct_data_contacts", &inputs);
    assert_eq!(
        out,
        vec![
            json!([
                [true, false, false, false],
                [false, true, false, false],
                [false, false, true, false],
                [false, false, false, true],
            ]),
            json!({"pushDone": true, "hasProgress": true, "configHash": 42}),
            json!({"done": [true, true, true], "mappedCalls": 1}),
            json!([true, true]),
            json!({
                "shortNil": true,
                "badUtf8Nil": true,
                "badTagNil": true,
                "nonImportedMapCount": 0
            }),
        ]
    );
}
