use serde_json::{json, Value};

type Bytes = Vec<u8>;

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}

fn text(value: &str) -> Bytes {
    assert!(value.len() < 254);
    let mut data = vec![value.len() as u8];
    data.extend_from_slice(value.as_bytes());
    data.resize((data.len() + 3) & !3, 0);
    data
}

fn join(parts: &[Bytes]) -> Bytes {
    parts.concat()
}

fn vector(items: &[Bytes]) -> Bytes {
    join(&[words(&[0x1cb5c415, items.len() as u32]), items.concat()])
}

fn title(value: &str) -> Bytes {
    join(&[words(&[0x751f3146]), text(value), vector(&[])])
}

fn folder(flags: u32, id: u32, name: &str, include: &[Bytes]) -> Bytes {
    join(&[
        words(&[0xaa472651, flags, id]),
        title(name),
        vector(&[]),
        vector(include),
        vector(&[]),
    ])
}

fn filters_reply(flags: u32, filters: &[Bytes]) -> Bytes {
    join(&[words(&[0x2ad93719, flags]), vector(filters)])
}

fn run(input: Value) -> Value {
    super::require_linked_backend();
    crate::common::batch("linked-z7_filters", &[input])
        .pop()
        .unwrap()
}

#[test]
fn request_chat_list_filters_handles_self_empty_and_from_message_input_peers() {
    let input_self = words(&[0x7da07ec9]);
    let input_empty = words(&[0x7f3b18ea]);
    let input_user_from_msg = join(&[
        words(&[0xa87b0a1c]),
        input_empty.clone(),
        words(&[1]),
        long(50),
    ]);
    let input_channel_from_msg = join(&[
        words(&[0xbd2a0840]),
        input_empty.clone(),
        words(&[2]),
        long(60),
    ]);
    let f = folder(
        1,
        2,
        "Mixed",
        &[
            input_self,
            input_empty,
            input_user_from_msg,
            input_channel_from_msg,
        ],
    );
    let dialogs_reply = join(&[
        words(&[0x3371c354]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
        words(&[0xa56c2a3e, 1, 1, 7200, 0, 0]),
    ]);
    let actual = run(json!({
        "kind": "missing_input_peers",
        "filtersReply": filters_reply(0, &[f]),
        "usersReply": vector(&[]),
        "dialogsReply": dialogs_reply
    }));
    assert_eq!(
        actual,
        json!({
            "result": {"count": 1, "tags": false},
            "usersRequests": [],
            "dialogsRequests": 0
        })
    );
}

#[test]
fn generate_chat_list_filter_id_retries_until_remaining_slot() {
    let actual = run(json!({"kind": "generate_id_collision"}));
    assert_eq!(actual, json!({"addedId": 254}));
}

#[test]
fn sync_reorders_remote_base_with_unlisted_tiebreaker_and_retries_transient_update() {
    let f2 = folder(1, 2, "Two", &[]);
    let f3 = folder(1, 3, "Three", &[]);
    let f10 = folder(1, 10, "Ten", &[]);
    let f11 = folder(1, 11, "Eleven", &[]);
    let actual = run(json!({
        "kind": "sync_reorder_and_transient_retry",
        "filtersReply": filters_reply(0, &[f2.clone(), f3.clone(), f10, f11]),
        "filtersReply2": filters_reply(0, &[f2, f3]),
        "boolTrue": words(&[0x997275b5])
    }));
    assert_eq!(
        actual,
        json!({
            "afterReorder": [3, 2],
            "afterSecond": [2, 3, 4, 5],
            "orderCount": 2,
            "updateCount": 5
        })
    );
}

#[test]
fn chat_folder_updates_returns_nil_when_matching_folder_is_absent() {
    let actual = run(json!({"kind": "folder_updates_missing_folder"}));
    assert_eq!(actual, json!(true));
}
