use serde_json::{json, Value};

type Bytes = Vec<u8>;
const VECTOR: u32 = 0x1cb5c415;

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
fn user(id: i64, name: &str, min: bool) -> Bytes {
    [
        words(&[0xb1b8cc83, 1 << 1 | (min as u32) << 20, 0]),
        long(id),
        text(name),
    ]
    .concat()
}
fn channel(id: i64, title: &str, min: bool) -> Bytes {
    [
        words(&[0x7ad15240, (min as u32) << 12, 0]),
        long(id),
        text(title),
        words(&[0x37c1011c, 5]),
    ]
    .concat()
}
fn community(id: i64, title: &str, min: bool) -> Bytes {
    [
        words(&[0x65efe954, (min as u32) << 12, 0]),
        long(id),
        text(title),
        words(&[0x37c1011c, 5]),
    ]
    .concat()
}
fn forbidden(id: i64, title: &str) -> Bytes {
    [words(&[0x6592a1a7]), long(id), text(title)].concat()
}
fn group(id: i64, title: &str) -> Bytes {
    [
        words(&[0x41cbf256, 0]),
        long(id),
        text(title),
        words(&[0x37c1011c, 3, 5, 1]),
    ]
    .concat()
}
fn empty_user(id: i64) -> Bytes {
    [words(&[0xd3bc4b7a]), long(id)].concat()
}
fn run(replies: Value, steps: Vec<Value>) -> Value {
    super::require_linked_backend();
    crate::common::batch(
        "linked-statemore_merge",
        &[json!({"replies": replies, "steps": steps})],
    )
    .remove(0)
}
fn merge(previous: Value, updated: Value) -> Value {
    json!({"op":"merge","previous":previous,"updated":updated})
}

#[test]
fn a_server_copy_keeps_local_flags_tags_translation_and_resolved_fact_check() {
    let out = run(
        json!([]),
        vec![
            merge(
                json!({"text":"a","incoming":true,"live":true,"entities":1,"translation":"A"}),
                json!({"text":"a","entities":1}),
            ),
            merge(
                json!({"text":"a","translation":"A"}),
                json!({"text":"b","incoming":true}),
            ),
            merge(
                json!({"text":"a","entities":1,"translation":"A"}),
                json!({"text":"a"}),
            ),
            merge(json!({"text":"a","translation":""}), json!({"text":"a"})),
            merge(
                json!({"text":"a","translation":"old"}),
                json!({"text":"a","translation":"new"}),
            ),
            merge(
                json!({"text":"a","loadedFact":7}),
                json!({"text":"a","pendingFact":7}),
            ),
            merge(
                json!({"text":"a","loadedFact":7}),
                json!({"text":"a","pendingFact":8}),
            ),
        ],
    );
    assert_eq!(
        out["trace"],
        json!([
            [true, true, "a", [["entities", 1], ["translation", "A"]]],
            [false, false, "b", []],
            [false, false, "a", []],
            [false, false, "a", []],
            [false, false, "a", [["translation", "new"]]],
            [false, false, "a", [["fact", "loaded", 7]]],
            [false, false, "a", [["fact", "pending", 8]]]
        ])
    );
}

#[test]
fn pending_and_own_reactions_survive_an_update_that_omits_them() {
    let out = run(
        json!([]),
        vec![
            merge(
                json!({"text":"a","pending":true,"pendingStars":true}),
                json!({"text":"a"}),
            ),
            merge(
                json!({"text":"a","pending":true,"pendingStars":true}),
                json!({"text":"a","pending":true,"pendingStars":true}),
            ),
            merge(
                json!({"text":"a","reactions":[["x",2,0],["y",2,1],["z",1,null]]}),
                json!({"text":"a","reactions":[["x",2,null],["y",1,null],["z",5,null],["w",1,null]]}),
            ),
            merge(
                json!({"text":"a","reactions":[["x",2,0]]}),
                json!({"text":"a","reactions":[["x",2,null],["y",1,3]]}),
            ),
            merge(
                json!({"text":"a","reactions":[["x",2,0]]}),
                json!({"text":"a","reactions":[["x",1,null]]}),
            ),
        ],
    );
    let both = json!([["pendingReactions"], ["pendingStars"]]);
    assert_eq!(
        out["trace"],
        json!([
            [false, false, "a", both],
            [false, false, "a", both],
            [
                false,
                false,
                "a",
                [[
                    "reactions",
                    [["x", 2, 0], ["y", 1, null], ["z", 5, null], ["w", 1, null]]
                ]]
            ],
            [
                false,
                false,
                "a",
                [["reactions", [["x", 2, null], ["y", 1, 3]]]]
            ],
            [false, false, "a", [["reactions", [["x", 1, null]]]]]
        ])
    );
}

#[test]
fn a_newer_min_copy_never_replaces_a_full_peer() {
    let older = json!({
        "users": [user(5, "Full", false), user(6, "Min old", true), user(7, "Seven", false)],
        "chats": [channel(8, "Channel", false), community(9, "Community", false), channel(10, "Ten", true)]
    });
    let newer = json!({
        "users": [user(5, "Min", true), user(6, "Full new", false), empty_user(7)],
        "chats": [channel(8, "Channel min", true), community(9, "Community min", true), channel(10, "Ten min", true)]
    });
    let replaced = json!({"users": [], "chats": [forbidden(11, "Gone")]});
    let first = json!({"users": [], "chats": [group(11, "Here")]});
    let out = run(
        json!([]),
        vec![
            json!({"op":"union","older":older,"newer":newer}),
            json!({"op":"union","older":first,"newer":replaced}),
        ],
    );
    assert_eq!(
        out["trace"],
        json!([
            {
                "users": [[5, "Full"], [6, "Full new"], [7, "empty"]],
                "chats": [[8, "Channel"], [9, "Community"], [10, "Ten min"]],
                "peers": [[8, "Channel"], [9, "Community"], [10, "Ten min"]]
            },
            {"users": [], "chats": [[11, "Gone"]], "peers": [[11, "Gone"]]}
        ])
    );
}

#[test]
fn the_update_notice_is_applied_from_each_answer() {
    let notice = |flags: u32, version: &str| {
        [
            words(&[0xccbbce30, flags, 3]),
            text(version),
            text("news"),
            words(&[VECTOR, 1, 0xbd610bc9, 0, 4]),
        ]
        .concat()
    };
    let none = words(&[0xc45a6536]);
    let out = run(
        json!([
            notice(1, "2.0"),
            none,
            "APP_UPDATE_INVALID",
            notice(0, "3.0")
        ]),
        vec![
            json!({"op":"once"}),
            json!({"op":"once"}),
            json!({"op":"once"}),
            json!({"op":"managed"}),
        ],
    );
    assert_eq!(
        out["trace"],
        json!([
            [
                "answered(nextMillis: nil)",
                [[true, "2.0", "news", [[0, 4]]]]
            ],
            ["answered(nextMillis: nil)", [null]],
            ["refused", []],
            [true, [false, "3.0", "news", [[0, 4]]]]
        ])
    );
    let request = [words(&[0x522d5a7d]), text("")].concat();
    assert_eq!(out["rpc"], json!([request, request, request, request]));
}
