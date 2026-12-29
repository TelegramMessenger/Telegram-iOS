use serde_json::{json, Value};

type Bytes = Vec<u8>;

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|p| p.to_le_bytes()).collect()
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

fn vector(rows: &[Bytes]) -> Bytes {
    [words(&[0x1cb5c415, rows.len() as u32]), rows.concat()].concat()
}

fn photo(id: i64) -> Bytes {
    let size = [words(&[0x75c78e60]), text("x"), words(&[640, 480, 5])].concat();
    [
        words(&[0xe216eb63, 1, 0xfb197a65, 0]),
        long(id),
        long(id + 1),
        words(&[0, 123]),
        vector(&[size]),
        words(&[2]),
    ]
    .concat()
}

fn found_story(id: u32) -> Bytes {
    [
        words(&[0xe87acbc0, 0x59511722]),
        long(41),
        words(&[0x53a1f8f1, 0, id, 100, 2_100_000_000]),
        photo(900 + i64::from(id)),
    ]
    .concat()
}

fn found_stories(rows: &[Bytes]) -> Bytes {
    [
        words(&[0xe2de7737, 0, rows.len() as u32]),
        vector(rows),
        vector(&[]),
        vector(&[]),
    ]
    .concat()
}

fn run(input: Value) -> Value {
    super::require_linked_backend();
    crate::common::batch("linked-z4_stories_threads", &[input]).remove(0)
}

#[test]
fn search_stories_apply_deletion_after_ignored_read_and_pin_updates() {
    let out = run(json!({
        "replies": {"stories.searchPosts": [found_stories(&[found_story(5)])]},
        "read": 5,
        "pinned": [5],
        "deleted": 5
    }));
    assert_eq!(out["trace"], json!([[5], []]));
}
