use serde_json::{json, Value};

type Bytes = Vec<u8>;
const EMOJI: &str = "messages.getEmojiGroups";
const STATUS: &str = "messages.getEmojiStatusGroups";
const AVATAR: &str = "messages.getEmojiProfilePhotoGroups";
const STICKERS: &str = "messages.getEmojiStickerGroups";
const DOCUMENTS: &str = "messages.getCustomEmojiDocuments";
const FILE: &str = "upload.getFile";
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
fn vector(records: &[Bytes]) -> Bytes {
    let mut data = words(&[VECTOR, records.len() as u32]);
    data.extend(records.iter().flatten().copied());
    data
}
fn group(constructor: u32, title: &str, icon: i64, emoticons: Option<&[&str]>) -> Bytes {
    let mut data = words(&[constructor]);
    data.extend(text(title));
    data.extend(long(icon));
    if let Some(emoticons) = emoticons {
        data.extend(vector(
            &emoticons
                .iter()
                .map(|value| text(value))
                .collect::<Vec<_>>(),
        ));
    }
    data
}
fn groups(hash: u32, records: &[Bytes]) -> Bytes {
    [words(&[0x881fb94b, hash]), vector(records)].concat()
}
fn not_modified() -> Bytes {
    words(&[0x6fb4ad87])
}
fn request(constructor: u32, hash: u32) -> Bytes {
    words(&[constructor, hash])
}
fn document(id: i64) -> Bytes {
    let attribute = [words(&[0xfd149899, 0]), text("x"), words(&[0xffb62b95])].concat();
    [
        words(&[0x8fd4c4d8, 0]),
        long(id),
        long(id + 1000),
        vec![2, 3, 7, 0],
        words(&[7200]),
        text("application/x-tgsticker"),
        long(150),
        words(&[2]),
        vector(&[attribute]),
    ]
    .concat()
}
fn icon_file() -> Bytes {
    [
        words(&[0x096a18d5, 0x40bc6f52, 0]),
        vec![150],
        vec![9; 150],
        vec![0],
    ]
    .concat()
}
fn requested_ids(payload: &Value) -> Vec<i64> {
    let data: Vec<u8> = payload
        .as_array()
        .unwrap()
        .iter()
        .map(|byte| byte.as_u64().unwrap() as u8)
        .collect();
    assert_eq!(data[..8], words(&[0xd9ab0f54, VECTOR]));
    let count = u32::from_le_bytes(data[8..12].try_into().unwrap()) as usize;
    assert_eq!(data.len(), 12 + count * 8);
    let mut ids: Vec<i64> = data[12..]
        .chunks(8)
        .map(|chunk| i64::from_le_bytes(chunk.try_into().unwrap()))
        .collect();
    ids.sort_unstable();
    ids
}
fn run(input: Value) -> Value {
    super::require_linked_backend();
    crate::common::batch("linked-statemore_emoji", &[input]).remove(0)
}
const ANSWERED: &str = "answered(nextMillis: nil)";

#[test]
fn each_kind_uses_its_own_method_and_keeps_its_own_cache() {
    let first = groups(
        11,
        &[
            group(0x7a9abda9, "Happy", 501, Some(&["a", "b"])),
            group(0x80d26cc7, "Hello", 502, Some(&["c"])),
            group(0x093bcf34, "Premium", 503, None),
        ],
    );
    let out = run(json!({
        "replies": {
            EMOJI: [first, not_modified(), "GROUPS_INVALID"],
            STATUS: [groups(22, &[])],
            AVATAR: [groups(33, &[])],
            STICKERS: [groups(44, &[])],
            DOCUMENTS: [vector(&[]), vector(&[]), vector(&[])]
        },
        "steps": [
            {"op":"cached","kind":0},
            {"op":"sync","kind":0,"sendsHash":true},
            {"op":"cached","kind":0},
            {"op":"equality","kind":0},
            {"op":"sync","kind":0,"sendsHash":true},
            {"op":"sync","kind":0,"sendsHash":false},
            {"op":"cached","kind":0},
            {"op":"sync","kind":1,"sendsHash":true},
            {"op":"sync","kind":2,"sendsHash":true},
            {"op":"sync","kind":3,"sendsHash":true},
            {"op":"cached","kind":1},
            {"op":"cached","kind":2},
            {"op":"cached","kind":3},
            {"op":"cached","kind":0}
        ],
        "methods": [EMOJI, STATUS, AVATAR, STICKERS, DOCUMENTS]
    }));
    let stored = json!([
        11,
        [
            [501, "Happy", ["a", "b"], 0],
            [502, "Hello", ["c"], 1],
            [503, "Premium", [], 2]
        ]
    ]);
    let answered = json!([[ANSWERED], true]);
    assert_eq!(
        out["trace"],
        json!([
            null,
            answered,
            stored,
            [true, true, false, false, false, false, false, false],
            answered,
            [["refused"], true],
            stored,
            answered,
            answered,
            answered,
            [22, []],
            [33, []],
            [44, []],
            stored
        ])
    );
    assert_eq!(
        out["rpc"][EMOJI],
        json!([
            request(0x7488ce5b, 0),
            request(0x7488ce5b, 11),
            request(0x7488ce5b, 0)
        ])
    );
    assert_eq!(out["rpc"][STATUS], json!([request(0x2ecd56cd, 0)]));
    assert_eq!(out["rpc"][AVATAR], json!([request(0x21a548f3, 0)]));
    assert_eq!(out["rpc"][STICKERS], json!([request(0x1dd840f5, 0)]));
    let documents = out["rpc"][DOCUMENTS].as_array().unwrap();
    assert_eq!(documents.len(), 3);
    for payload in documents {
        assert_eq!(requested_ids(payload), vec![501, 502, 503]);
    }
}

#[test]
fn group_icons_are_resolved_once_and_downloaded() {
    let out = run(json!({
        "replies": {
            EMOJI: [groups(7, &[group(0x7a9abda9, "Happy", 501, Some(&[]))]), not_modified()],
            DOCUMENTS: [vector(&[document(501)])],
            FILE: [icon_file()]
        },
        "steps": [
            {"op":"file","id":501},
            {"op":"sync","kind":0,"sendsHash":true},
            {"op":"file","id":501},
            {"op":"sync","kind":0,"sendsHash":true},
            {"op":"count","method":DOCUMENTS},
            {"op":"count","method":FILE}
        ],
        "methods": [DOCUMENTS, FILE]
    }));
    assert_eq!(
        out["trace"],
        json!([
            [false],
            [[ANSWERED], true],
            [150, 150],
            [[ANSWERED], true],
            1,
            1
        ])
    );
    assert_eq!(
        out["rpc"][DOCUMENTS],
        json!(vec![[words(&[0xd9ab0f54]), vector(&[long(501)])].concat()])
    );
    let location = [
        words(&[0xbad07584]),
        long(501),
        long(1501),
        vec![2, 3, 7, 0],
        text(""),
    ]
    .concat();
    let file = [words(&[0xbe5335be, 0]), location, long(0), words(&[4096])].concat();
    assert_eq!(out["rpc"][FILE], json!([file]));
}

#[test]
fn managed_refresh_sends_the_stored_hash_once() {
    let out = run(json!({
        "replies": {STATUS: [groups(5, &[]), not_modified()]},
        "steps": [
            {"op":"sync","kind":1,"sendsHash":true},
            {"op":"managed","kind":1},
            {"op":"waitRpc","method":STATUS,"count":2},
            {"op":"settle"},
            {"op":"count","method":STATUS},
            {"op":"cached","kind":1}
        ],
        "methods": [STATUS]
    }));
    assert_eq!(out["trace"], json!([[[ANSWERED], true], true, 2, [5, []]]));
    assert_eq!(
        out["rpc"][STATUS],
        json!([request(0x2ecd56cd, 0), request(0x2ecd56cd, 5)])
    );
}
