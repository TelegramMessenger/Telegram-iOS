use serde_json::{json, Value};

type Bytes = Vec<u8>;
const CHANNELS: &str = "channels.getChannels";
const MESSAGES: &str = "messages.getMessages";
const CHANNEL_MESSAGES: &str = "channels.getMessages";
const CHANNEL: i64 = 2 << 32;
const GROUP: i64 = 1 << 32;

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
fn vector(records: &[Bytes]) -> Bytes {
    let mut data = words(&[0x1cb5c415, records.len() as u32]);
    data.extend(records.iter().flatten().copied());
    data
}
fn join(parts: &[Bytes]) -> Bytes {
    parts.concat()
}
fn channel_record(id: i64, title: &str) -> Bytes {
    join(&[
        words(&[0x7ad15240, (1 << 13) | (1 << 8), 0]),
        long(id),
        long(id + 2000),
        text(title),
        words(&[0x37c1011c, 1]),
    ])
}
fn user_record(id: i64, name: &str) -> Bytes {
    join(&[
        words(&[0xb1b8cc83, 3, 0]),
        long(id),
        long(id + 1000),
        text(name),
    ])
}
fn answer(header: &[u32], users: &[Bytes]) -> Bytes {
    join(&[
        words(header),
        vector(&[]),
        vector(&[]),
        vector(&[]),
        vector(users),
    ])
}
fn channel(id: i64, name: &str, status: &str) -> Value {
    json!({"kind": "channel", "id": CHANNEL + id, "hash": id + 2000, "name": name, "status": status})
}
fn user(id: i64, name: &str, hash: Option<i64>) -> Value {
    json!({"kind": "user", "id": id, "name": name, "hash": hash})
}
fn run(peers: Value, replies: Value, actions: Value) -> Value {
    super::require_linked_backend();
    let methods: Vec<_> = replies.as_object().unwrap().keys().cloned().collect();
    let input = json!({"peers": peers, "replies": replies, "methods": methods, "actions": actions});
    crate::common::batch("linked-state_loaded_peers", &[input])
        .pop()
        .unwrap()
}

#[test]
fn a_left_or_unknown_channel_is_actualized_from_the_server_and_others_stay_stored() {
    let chats = |records: &[Bytes]| join(&[words(&[0x64ff9fd5]), vector(records)]);
    let slice = join(&[
        words(&[0x9cd81144, 9]),
        vector(&[channel_record(4, "Found")]),
    ]);
    let answer = run(
        json!([
            channel(1, "Member", "member"),
            channel(2, "Old", "left"),
            channel(3, "Kicked", "kicked")
        ]),
        json!({(CHANNELS): [
            chats(&[channel_record(2, "New")]),
            "CHANNEL_PRIVATE",
            slice,
            chats(&[channel_record(77, "Unrelated")])
        ]}),
        json!([
            {"op": "actualize", "peer": channel(1, "Argument", "left"), "count": 1},
            {"op": "actualize", "peer": channel(2, "Argument", "member"), "count": 2},
            {"op": "actualize", "peer": channel(3, "Argument", "member"), "count": 1},
            {"op": "actualize", "peer": channel(4, "Argument", "member"), "count": 2},
            {"op": "actualize", "peer": channel(5, "Argument", "member"), "count": 1},
            {"op": "actualize", "peer": user(30, "Passed", Some(5)), "count": 1, "update": user(30, "Stored later", Some(5))}
        ]),
    );
    assert_eq!(
        answer["trace"],
        json!([
            [[CHANNEL + 1, "Member", true]],
            [[CHANNEL + 2, "Old", false], [CHANNEL + 2, "New", true]],
            [[CHANNEL + 3, "Kicked", false]],
            [
                [CHANNEL + 4, "Argument", true],
                [CHANNEL + 4, "Found", true]
            ],
            [[CHANNEL + 5, "Argument", true]],
            [[30, "Passed", 5], [30, "Stored later", 5]]
        ])
    );
    let request = |id: i64| {
        join(&[
            words(&[0x0a7f6bbb]),
            vector(&[join(&[words(&[0xf35aec28]), long(id), long(id + 2000)])]),
        ])
    };
    assert_eq!(
        answer["payloads"][CHANNELS],
        json!([request(2), request(3), request(4), request(5)])
    );
}

#[test]
fn a_user_without_an_access_hash_is_loaded_through_the_message_that_named_them() {
    let not_modified = words(&[0x74535f21, 1]);
    let result = run(
        json!([
            user(11, "Full", Some(1011)),
            {"kind": "group", "id": GROUP + 8, "name": "Basic"},
            user(12, "Min", None),
            user(13, "Zero", Some(0)),
            user(14, "Min", None),
            user(15, "Min", None),
            user(16, "Min", None),
            channel(6, "Source", "member")
        ]),
        json!({
            (MESSAGES): [
                answer(&[0x1d73e7ea], &[user_record(12, "Loaded")]),
                "MSG_ID_INVALID",
                not_modified
            ],
            (CHANNEL_MESSAGES): [
                answer(&[0x5f206716, 0, 1], &[user_record(14, "Sliced")]),
                answer(&[0xc776ba4e, 0, 5, 1], &[user_record(15, "Posted")]),
                "CHANNEL_PRIVATE"
            ]
        }),
        json!([
            {"op": "fromMessage", "peer": 11, "message": [99, 1]},
            {"op": "fromMessage", "peer": GROUP + 8, "message": [99, 1]},
            {"op": "fromMessage", "peer": 404, "message": [99, 1]},
            {"op": "fromMessage", "peer": 12, "message": [11, 21]},
            {"op": "fromMessage", "peer": 13, "message": [GROUP + 8, 22]},
            {"op": "fromMessage", "peer": 13, "message": [GROUP + 8, 23]},
            {"op": "fromMessage", "peer": 14, "message": [CHANNEL + 6, 24]},
            {"op": "fromMessage", "peer": 15, "message": [CHANNEL + 6, 25]},
            {"op": "fromMessage", "peer": 16, "message": [CHANNEL + 6, 26]},
            {"op": "fromMessage", "peer": 16, "message": [CHANNEL + 60, 27]},
            {"op": "fromMessage", "peer": 16, "message": [(3i64 << 32) + 1, 28]}
        ]),
    );
    assert_eq!(
        result["trace"],
        json!([
            [11, "Full", 1011],
            [GROUP + 8, "Basic"],
            null,
            [12, "Loaded", 1012],
            null,
            [13, "Zero", null],
            [14, "Sliced", 1014],
            [15, "Posted", 1015],
            null,
            null,
            null
        ])
    );
    let ids = |id: u32| vector(&[words(&[0xa676a322, id])]);
    let plain = |id| join(&[words(&[0x63c66506]), ids(id)]);
    let in_channel = |id| {
        join(&[
            words(&[0xad8c9a23, 0xf35aec28]),
            long(6),
            long(2006),
            ids(id),
        ])
    };
    assert_eq!(
        result["payloads"],
        json!({
            (MESSAGES): [plain(21), plain(22), plain(23)],
            (CHANNEL_MESSAGES): [in_channel(24), in_channel(25), in_channel(26)]
        })
    );
}

fn item(text: &str, checked: Option<bool>) -> Value {
    json!({"kind": "text", "text": text, "checked": checked})
}

#[test]
fn toggling_a_checkbox_follows_the_block_path_and_leaves_other_targets_unchanged() {
    let nested = json!({"kind": "blocks", "checked": false, "blocks": [
        {"kind": "list", "ordered": false, "items": [item("inner", Some(false))]}
    ]});
    let blocks = json!([
        {"kind": "paragraph", "text": "intro"},
        {"kind": "list", "ordered": true, "items": [item("box", Some(false)), item("plain", None), nested, {"kind": "unknown"}]},
        {"kind": "details", "title": "more", "blocks": [{"kind": "list", "ordered": false, "items": [item("deep", Some(false))]}]},
        {"kind": "quote", "title": "said", "blocks": [{"kind": "list", "ordered": false, "items": [item("quoted", Some(false))]}]},
        {"kind": "cover", "block": {"kind": "list", "ordered": false, "items": [item("covered", Some(false))]}}
    ]);
    let paths = [
        json!([1, 0]),
        json!([1, 2]),
        json!([1, 2, 0, 0]),
        json!([2, 0, 0]),
        json!([3, 0, 0]),
        json!([4, 0]),
        json!([]),
        json!([9]),
        json!([-1]),
        json!([0, 0]),
        json!([1]),
        json!([1, 9]),
        json!([1, 1]),
        json!([1, 3]),
        json!([1, 0, 0]),
    ];
    let actions: Vec<_> = paths
        .iter()
        .map(|path| json!({"op": "toggle", "blocks": blocks, "path": path, "value": true}))
        .collect();
    let result = run(json!([]), json!({}), json!(actions));
    let leaf = |text: &str, checked: Value| json!(["text", text, checked]);
    let list = |ordered: bool, items: Value| json!(["list", ordered, items]);
    let base = |changed: usize| {
        let on = |index: usize| json!(index == changed);
        json!([
            "intro",
            list(
                true,
                json!([
                    leaf("box", on(0)),
                    leaf("plain", Value::Null),
                    [
                        "blocks",
                        [list(false, json!([leaf("inner", on(2))]))],
                        on(1)
                    ],
                    "unknown"
                ])
            ),
            [
                "details",
                "more",
                [list(false, json!([leaf("deep", on(3))]))]
            ],
            [
                "quote",
                "said",
                [list(false, json!([leaf("quoted", on(4))]))]
            ],
            ["cover", list(false, json!([leaf("covered", on(5))]))]
        ])
    };
    let expected: Vec<_> = (0..paths.len())
        .map(|index| {
            let unchanged = index >= 6;
            json!([
                base(if unchanged { 99 } else { index }),
                true,
                true,
                "https://t.me/page",
                5,
                [[0]],
                unchanged
            ])
        })
        .collect();
    assert_eq!(result["trace"], json!(expected));
}
