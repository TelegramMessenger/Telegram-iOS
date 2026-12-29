use serde_json::{json, Value};

type Bytes = Vec<u8>;
const REACTIONS: &str = "stories.getStoryReactionsList";
const VIEWS: &str = "stories.getStoryViewsList";

fn words(values: &[u32]) -> Bytes {
    values.iter().flat_map(|x| x.to_le_bytes()).collect()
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

fn vector(items: &[Bytes]) -> Bytes {
    [words(&[0x1cb5c415, items.len() as u32]), items.concat()].concat()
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

fn channel(id: i64) -> Bytes {
    [words(&[0xa2a5371e]), long(id)].concat()
}

fn repost(id: i64) -> Bytes {
    let story = [words(&[0x53a1f8f1, 0, 7, 7000, 2_100_000_000]), photo(900)].concat();
    [words(&[0xcfcd0f13]), channel(id), story].concat()
}

fn forward(id: i64) -> Bytes {
    [
        words(&[0xbbab2643, 0xf901a47e, 1 << 14, 0, 12]),
        channel(id),
        words(&[6000]),
        text(""),
    ]
    .concat()
}

fn view(user: i64) -> Bytes {
    [
        words(&[0x6090d6d5, 0x59511722]),
        long(user),
        words(&[5000, 0x1b2286b8]),
        text("👍"),
    ]
    .concat()
}

fn chat(id: i64) -> Bytes {
    [
        words(&[0x7ad15240, (1 << 5) | (1 << 13), 0]),
        long(id),
        long(id + 2000),
        text("Channel"),
        words(&[0x37c1011c, 1]),
    ]
    .concat()
}

fn reactions(items: &[Bytes]) -> Bytes {
    [
        words(&[0xaa5f789c, 0, items.len() as u32]),
        vector(items),
        vector(&[chat(51)]),
        vector(&[]),
    ]
    .concat()
}

fn run(actions: Value) -> Vec<Value> {
    super::require_linked_backend();
    crate::common::batch("linked-story_more_viewers", &[json!({"actions": actions})])
        .remove(0)
        .as_array()
        .unwrap()
        .clone()
}

fn rows(stats: Value) -> Value {
    json!([
        ["repost", 51, 7, stats],
        ["repost", 52, 7, null],
        ["forward", 51, 12, stats],
        ["view", 41, stats]
    ])
}

#[test]
fn channel_viewer_rows_compare_by_peer_story_and_story_stats() {
    let reply = reactions(&[repost(51), repost(52), forward(51), view(41)]);
    let output = run(json!([
        [
            "peers",
            [
                ["channel", 50],
                ["channel", 51],
                ["channel", 52],
                ["user", 41]
            ]
        ],
        ["route", REACTIONS, reply],
        ["open", "a", ["channel", 50]],
        ["items", "a", rows(Value::Null)],
        ["keep", "a", "first"],
        ["within", "first", 0],
        ["open", "b", ["channel", 50]],
        ["items", "b", rows(Value::Null)],
        ["compare", "first", "b"],
        ["stats", ["channel", 51]],
        ["stats", ["user", 41]],
        ["open", "c", ["channel", 50]],
        ["items", "c", rows(json!([2, 1]))],
        ["compare", "first", "c"],
        ["viewEquality"],
    ]));
    assert_eq!(output[0], rows(Value::Null));
    assert_eq!(output[1], json!([true, false, false, false]));
    assert_eq!(output[2], rows(Value::Null));
    assert_eq!(output[3], json!([true, true, true, true]));
    assert_eq!(output[4], rows(json!([2, 1])));
    assert_eq!(output[5], json!([false, true, false, false]));
    assert_eq!(output[6], json!([true, false]));
}

#[test]
fn viewer_lists_for_unknown_peers_ask_nothing() {
    let output = run(json!([
        ["peers", [["user", 41]]],
        ["open", "user", ["user", 55]],
        ["open", "channel", ["channel", 99]],
        ["barrier"],
        ["payloads", VIEWS],
        ["payloads", REACTIONS],
        ["items", "user", []],
        ["items", "channel", []],
    ]));
    assert_eq!(output, vec![json!([]), json!([]), json!([]), json!([])]);
}
