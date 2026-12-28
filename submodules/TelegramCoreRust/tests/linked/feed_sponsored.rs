use serde_json::{json, Value};

type Bytes = Vec<u8>;
const VECTOR: u32 = 0x1cb5c415;

fn words(values: &[u32]) -> Bytes {
    values.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn blob(s: &[u8]) -> Bytes {
    assert!(s.len() < 254);
    let mut data = vec![s.len() as u8];
    data.extend_from_slice(s);
    data.resize((data.len() + 3) & !3, 0);
    data
}

fn text(s: &str) -> Bytes {
    blob(s.as_bytes())
}

fn vector(items: &[Bytes]) -> Bytes {
    [words(&[VECTOR, items.len() as u32]), items.concat()].concat()
}

fn plain(id: u8, title: &str) -> Bytes {
    [
        words(&[0x7dbf8673, 0]),
        blob(&[id]),
        text("https://plain"),
        text(title),
        text("body"),
        text("Open"),
    ]
    .concat()
}

fn rich() -> Bytes {
    [
        words(&[
            0x7dbf8673,
            (1 << 1) | (1 << 5) | (1 << 7) | (1 << 8) | (1 << 12) | (1 << 13) | (1 << 15),
        ]),
        blob(&[2, 3]),
        text("https://rich"),
        text("Rich"),
        text("deal"),
        vector(&[words(&[0xbd610bc9, 0, 2])]),
        words(&[0xb54b5acf, 3, 5, 9, 0]),
        text("Join"),
        text("Who"),
        text("More"),
        words(&[4, 11]),
    ]
    .concat()
}

fn answer(first: Option<u32>, between: Option<u32>, ads: &[Bytes]) -> Bytes {
    let flags = between.map_or(0, |_| 1) | first.map_or(0, |_| 8);
    let mut data = words(&[0x9aa4ce9f, flags]);
    if let Some(value) = between {
        data.extend(words(&[value]));
    }
    if let Some(value) = first {
        data.extend(words(&[value]));
    }
    data.extend(vector(ads));
    data.extend(vector(&[]));
    data.extend(vector(&[]));
    data
}

fn run(actions: Vec<Value>) -> Value {
    super::require_linked_backend();
    crate::common::batch("linked-feed_sponsored", &[json!({"actions": actions})]).remove(0)
}

fn now() -> u64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .unwrap()
        .as_secs()
}

fn request(flags: u32) -> Bytes {
    words(&[0x87af16d4, flags])
}

fn plain_value(index: u32, id: u8, title: &str) -> Value {
    json!([
        index,
        1,
        "body",
        [id],
        0,
        "https://plain",
        "Open",
        null,
        null,
        false,
        false,
        null,
        null,
        null,
        0,
        [title, 0, 5, null]
    ])
}

fn rich_value(index: u32) -> Value {
    json!([
        index,
        1,
        "deal",
        [2, 3],
        1,
        "https://rich",
        "Join",
        "Who",
        "More",
        true,
        false,
        4,
        11,
        1,
        0,
        ["Rich", 0, 5, 9]
    ])
}

fn cached_value(index: u32, id: u8, title: &str) -> Value {
    json!([
        index,
        1,
        "old",
        [id],
        1,
        "u",
        "b",
        null,
        null,
        false,
        false,
        null,
        null,
        null,
        0,
        [title, 0, 5, null]
    ])
}

#[test]
fn held_feed_publishes_answers_after_release_and_replaces_them_on_refresh() {
    let output = run(vec![
        json!([
            "enqueue",
            [
                answer(Some(3), Some(7), &[plain(1, "Plain"), rich()]),
                words(&[0x1839490f]),
                answer(None, None, &[plain(9, "Next")]),
                "FIXTURE_REFUSED"
            ]
        ]),
        json!(["open", 0, true]),
        json!(["refresh"]),
        json!(["settle"]),
        json!(["states"]),
        json!(["count"]),
        json!(["release"]),
        json!(["release"]),
        json!(["wait", 1]),
        json!(["states"]),
        json!(["cache", 0]),
        json!(["refresh"]),
        json!(["refresh"]),
        json!(["wait", 2]),
        json!(["states"]),
        json!(["cache", 0]),
        json!(["refresh"]),
        json!(["wait", 3]),
        json!(["refresh"]),
        json!(["wait", 4]),
        json!(["states"]),
        json!(["cache", 0]),
        json!(["cache", 1]),
    ]);
    assert_eq!(
        output["trace"],
        json!([
            [],
            0,
            [[1, 3, 7, [plain_value(1, 1, "Plain"), rich_value(2)]]],
            [3, 7, [[1], [2, 3]]],
            [[2, null, null, []]],
            [null, null, []],
            [
                [3, null, null, [plain_value(1, 9, "Next")]],
                [4, null, null, []]
            ],
            [null, null, [[9]]],
            null
        ])
    );
    assert_eq!(
        output["requests"],
        json!([request(1), request(1), request(1), request(1)])
    );
}

#[test]
fn removed_ads_leave_the_state_and_cache_and_never_return() {
    let ads = [plain(1, "One"), plain(2, "Two"), plain(3, "Three")];
    let output = run(vec![
        json!([
            "enqueue",
            [answer(Some(1), None, &ads), answer(None, Some(4), &ads)]
        ]),
        json!(["open", 1, false]),
        json!(["wait", 1]),
        json!(["states"]),
        json!(["remove", [2]]),
        json!(["remove", [2]]),
        json!(["remove", [8]]),
        json!(["settle"]),
        json!(["states"]),
        json!(["cache", 1]),
        json!(["refresh"]),
        json!(["wait", 1]),
        json!(["settle"]),
        json!(["states"]),
        json!(["cache", 1]),
    ]);
    assert_eq!(
        output["trace"],
        json!([
            [[
                1,
                1,
                null,
                [
                    plain_value(1, 1, "One"),
                    plain_value(2, 2, "Two"),
                    plain_value(3, 3, "Three")
                ]
            ]],
            [[
                1,
                1,
                null,
                [plain_value(1, 1, "One"), plain_value(2, 3, "Three")]
            ]],
            [1, null, [[1], [3]]],
            [[
                2,
                null,
                4,
                [plain_value(1, 1, "One"), plain_value(2, 3, "Three")]
            ]],
            [null, 4, [[1], [3]]]
        ])
    );
    assert_eq!(output["requests"], json!([request(0), request(0)]));
}

#[test]
fn a_cache_under_five_minutes_old_is_published_before_the_first_answer() {
    let fresh = now() - 200;
    let stale = now() - 301;
    let ads = json!([[[5], "Kept", "old"]]);
    let both = json!([[[5], "Kept", "old"], [[6], "Gone", "old"]]);
    let output = run(vec![
        json!(["seed", 0, fresh, both]),
        json!(["seed", 1, stale, ads]),
        json!(["open", 0, true]),
        json!(["settle"]),
        json!(["remove", [6]]),
        json!(["settle"]),
        json!(["states"]),
        json!(["cache", 0]),
        json!(["release"]),
        json!(["wait", 1]),
        json!(["states"]),
        json!(["count"]),
        json!(["enqueue", ["FIXTURE_REFUSED"]]),
        json!(["open", 1, false]),
        json!(["wait", 1]),
        json!(["settle"]),
        json!(["states"]),
        json!(["cache", 1]),
        json!(["seed", 1, fresh, ads]),
        json!(["open", 1, false]),
        json!(["wait", 1]),
        json!(["settle"]),
        json!(["states"]),
    ]);
    assert_eq!(
        output["trace"],
        json!([
            [],
            [1, 2, [[5]]],
            [[1, 1, 2, [cached_value(1, 5, "Kept")]]],
            1,
            [[1, null, null, []]],
            [1, 2, [[5]]],
            [[1, 1, 2, [cached_value(1, 5, "Kept")]]]
        ])
    );
    assert_eq!(
        output["requests"],
        json!([request(1), request(0), request(0)])
    );
}
