use crate::common::batch;
use serde_json::{json, Value};

const EXPIRES: u32 = 2_100_000_000;

fn words(parts: &[u32]) -> Vec<u8> {
    parts.iter().flat_map(|part| part.to_le_bytes()).collect()
}

fn long(number: i64) -> Vec<u8> {
    number.to_le_bytes().to_vec()
}

fn vector(records: &[Vec<u8>]) -> Vec<u8> {
    let mut bytes = words(&[0x1cb5c415, u32::try_from(records.len()).unwrap()]);
    bytes.extend(records.iter().flatten().copied());
    bytes
}

fn tl_string(text: &str) -> Vec<u8> {
    assert!(text.len() < 254);
    let mut bytes = vec![u8::try_from(text.len()).unwrap()];
    bytes.extend_from_slice(text.as_bytes());
    bytes.resize(bytes.len().next_multiple_of(4), 0);
    bytes
}

fn story(id: u32, text: &str) -> Vec<u8> {
    let size = [
        words(&[0x75c78e60]),
        tl_string("x"),
        words(&[640, 480, 7000]),
    ]
    .concat();
    [
        words(&[0x53a1f8f1, 1, id, 100 + id, EXPIRES]),
        tl_string(text),
        words(&[0xe216eb63, 1, 0xfb197a65, 0]),
        long(i64::from(id)),
        long(412),
        words(&[0, 123]),
        vector(&[size]),
        words(&[2]),
    ]
    .concat()
}

fn skipped(id: u32) -> Vec<u8> {
    words(&[0xffadc913, 0, id, 100 + id, EXPIRES])
}

fn set(peer: i64, stories: &[Vec<u8>], read: Option<u32>) -> Vec<u8> {
    [
        words(&[0x9a35e999, u32::from(read.is_some()), 0x59511722]),
        long(peer),
        read.map(|value| words(&[value])).unwrap_or_default(),
        vector(stories),
    ]
    .concat()
}

fn stealth(active: u32) -> Vec<u8> {
    words(&[0x712e27fd, 3, active, active + 60])
}

fn page(state: &str, sets: &[Vec<u8>], more: bool, active: u32) -> Vec<u8> {
    [
        words(&[
            0x6efc5e81,
            u32::from(more),
            u32::try_from(sets.len()).unwrap(),
        ]),
        tl_string(state),
        vector(sets),
        vector(&[]),
        vector(&[]),
        stealth(active),
    ]
    .concat()
}

fn unchanged(state: &str, active: u32) -> Vec<u8> {
    [words(&[0x1158fe3e, 0]), tl_string(state), stealth(active)].concat()
}

fn request(flags: u32, state: Option<&str>) -> Vec<u8> {
    [
        words(&[0xeeb0d625, flags]),
        state.map(tl_string).unwrap_or_default(),
    ]
    .concat()
}

fn run(actions: Vec<Value>) -> Vec<Value> {
    let inputs = [json!({"actions": actions})];
    let outputs = batch("linked-story_subscriptions", &inputs);
    outputs[0].as_array().unwrap().clone()
}

fn feed(peers: &[i64], state: Value) -> Value {
    json!({"peers": peers, "state": state})
}

fn untouched() -> Value {
    feed(&[], Value::Null)
}

#[test]
fn visible_feed_refresh_replaces_peers_and_later_pages_append_until_exhausted() {
    super::require_linked_backend();
    let head = page(
        "cursor-a",
        &[
            set(41, &[story(7, "Original"), story(9, "Nine")], Some(6)),
            set(42, &[], None),
        ],
        true,
        500,
    );
    let tail = page(
        "cursor-b",
        &[
            set(41, &[skipped(7), story(8, "Added"), skipped(10)], Some(7)),
            set(43, &[], None),
        ],
        false,
        900,
    );
    let trace = run(vec![
        json!(["users", [41, 42, 43, 44, 1000]]),
        json!(["saved", false, ["stale", false], [44]]),
        json!(["seedStory", 1000, 3]),
        json!(["enqueue", [head, tail]]),
        json!(["context", "feed", false]),
        json!(["wait", false, "cursor-a"]),
        json!(["feeds"]),
        json!(["stories", 41]),
        json!(["stories", 1000]),
        json!(["stealth"]),
        json!(["loadMore", "feed"]),
        json!(["wait", false, "cursor-b"]),
        json!(["feeds"]),
        json!(["stories", 41]),
        json!(["stealth"]),
        json!(["loadMore", "feed"]),
        json!(["sent", 2]),
        json!(["payloads"]),
    ]);
    assert_eq!(
        trace[1],
        json!([
            feed(&[41, 42], json!(["cursor-a", false, true])),
            untouched()
        ])
    );
    assert_eq!(trace[2], json!([[[7, "Original"], [9, "Nine"]], 6]));
    assert_eq!(trace[3], json!([[], null]));
    assert_eq!(trace[4], json!([500, 560]));
    assert_eq!(
        trace[6],
        json!([
            feed(&[41, 42, 43], json!(["cursor-b", false, false])),
            untouched()
        ])
    );
    assert_eq!(trace[7], json!([[[7, "Original"], [8, "Added"], [10]], 7]));
    assert_eq!(trace[8], json!([500, 560]));
    assert_eq!(trace[9], json!(["sent", 2]));
    assert_eq!(
        trace[10],
        json!([request(0, None), request(3, Some("cursor-a"))])
    );
}

#[test]
fn an_unchanged_refresh_blocks_paging_and_an_unchanged_page_stops_repeating_its_cursor() {
    super::require_linked_backend();
    let head = page("page", &[set(41, &[], None)], true, 500);
    let trace = run(vec![
        json!(["users", [41, 1000]]),
        json!(["saved", false, ["old", true], [41]]),
        json!(["seedStory", 1000, 3]),
        json!(["enqueue", [unchanged("new", 300)]]),
        json!(["context", "stale", false]),
        json!(["sent", 1]),
        json!(["reached", false, "new"]),
        json!(["feeds"]),
        json!(["stories", 1000]),
        json!(["stealth"]),
        json!(["loadMore", "stale"]),
        json!(["sent", 1]),
        json!([
            "enqueue",
            [head, unchanged("page", 700), unchanged("never", 900)]
        ]),
        json!(["context", "paged", false]),
        json!(["wait", false, "page"]),
        json!(["loadMore", "paged"]),
        json!(["sent", 3]),
        json!(["stealth"]),
        json!(["loadMore", "paged"]),
        json!(["sent", 3]),
        json!(["feeds"]),
        json!(["payloads"]),
    ]);
    assert_eq!(trace[0], json!(["sent", 1]));
    assert_eq!(
        trace[1],
        json!([feed(&[41], json!(["new", true, true])), untouched()])
    );
    assert_eq!(trace[2], json!([[[3]], null]));
    assert_eq!(trace[3], json!([300, 360]));
    assert_eq!(trace[4], json!(["sent", 1]));
    assert_eq!(trace[6], json!(["sent", 3]));
    assert_eq!(trace[7], json!([500, 560]));
    assert_eq!(trace[8], json!(["sent", 3]));
    assert_eq!(
        trace[9],
        json!([feed(&[41], json!(["page", false, true])), untouched()])
    );
    assert_eq!(
        trace[10],
        json!([request(0, None), request(0, None), request(3, Some("page"))])
    );
}

#[test]
fn hidden_feed_uses_its_own_list_and_never_touches_stealth_mode_or_own_stories() {
    super::require_linked_backend();
    let head = page(
        "hidden-a",
        &[set(41, &[story(9, "Hidden")], None)],
        true,
        777,
    );
    let tail = page("hidden-b", &[set(42, &[], None)], true, 888);
    let trace = run(vec![
        json!(["users", [41, 42, 1000]]),
        json!(["seedStory", 1000, 3]),
        json!(["enqueue", [head, unchanged("hidden-a2", 999), tail]]),
        json!(["context", "hidden", true]),
        json!(["wait", true, "hidden-a"]),
        json!(["feeds"]),
        json!(["stories", 1000]),
        json!(["stealth"]),
        json!(["loadMore", "hidden"]),
        json!(["sent", 2]),
        json!(["reached", true, "hidden-a2"]),
        json!(["saved", true, null, [41]]),
        json!(["loadMore", "hidden"]),
        json!(["wait", true, "hidden-b"]),
        json!(["feeds"]),
        json!(["stealth"]),
        json!(["payloads"]),
    ]);
    assert_eq!(
        trace[1],
        json!([untouched(), feed(&[41], json!(["hidden-a", false, true]))])
    );
    assert_eq!(trace[2], json!([[[3]], null]));
    assert_eq!(trace[3], json!([null, null]));
    assert_eq!(
        trace[6],
        json!([
            untouched(),
            feed(&[41, 42], json!(["hidden-b", false, true]))
        ])
    );
    assert_eq!(trace[7], json!([null, null]));
    assert_eq!(
        trace[8],
        json!([
            request(4, None),
            request(7, Some("hidden-a")),
            request(4, None)
        ])
    );
}

#[test]
fn a_first_unchanged_answer_has_no_more_pages_and_a_failed_refresh_blocks_every_later_load() {
    super::require_linked_backend();
    let trace = run(vec![
        json!(["users", [41]]),
        json!(["enqueue", [unchanged("first", 100)]]),
        json!(["context", "visible", false]),
        json!(["sent", 1]),
        json!(["reached", false, "first"]),
        json!(["loadMore", "visible"]),
        json!(["sent", 1]),
        json!(["feeds"]),
        json!(["enqueue", ["STORIES_DISABLED", unchanged("never", 100)]]),
        json!(["context", "hidden", true]),
        json!(["sent", 2]),
        json!(["loadMore", "hidden"]),
        json!(["sent", 2]),
        json!(["feeds"]),
        json!(["payloads"]),
    ]);
    let first = json!([feed(&[], json!(["first", false, false])), untouched()]);
    assert_eq!(trace[1], json!(["sent", 1]));
    assert_eq!(trace[2], first);
    assert_eq!(trace[3], json!(["sent", 2]));
    assert_eq!(trace[4], json!(["sent", 2]));
    assert_eq!(trace[5], first);
    assert_eq!(trace[6], json!([request(0, None), request(4, None)]));
}

#[test]
fn story_items_and_their_view_counters_compare_every_field() {
    super::require_linked_backend();
    let changes = [
        ("id", json!(9)),
        ("timestamp", json!(9)),
        ("expires", json!(9)),
        ("media", json!(9)),
        ("alternatives", json!([9])),
        ("areas", json!(["https://a"])),
        ("text", json!("t")),
        ("bold", json!(true)),
        ("views", json!({})),
        ("privacy", json!([41])),
        ("pinned", json!(true)),
        ("expired", json!(true)),
        ("public", json!(true)),
        ("pending", json!(true)),
        ("closeFriends", json!(true)),
        ("contacts", json!(true)),
        ("selected", json!(true)),
        ("protected", json!(true)),
        ("edited", json!(true)),
        ("mine", json!(true)),
        ("reaction", json!("a")),
        ("forward", json!("b")),
        ("music", json!(9)),
        ("author", json!(41)),
        ("folders", json!([1])),
    ];
    let mut items = vec![json!({}), json!({})];
    items.extend(changes.iter().map(|(key, value)| {
        let mut row = serde_json::Map::new();
        row.insert((*key).to_string(), value.clone());
        Value::Object(row)
    }));
    let views = json!([
        {},
        {},
        {"seen": 9},
        {"reacted": 9},
        {"forwarded": 9},
        {"peers": [42]},
        {"reaction": "a"},
        {"hasList": true}
    ]);
    let trace = run(vec![
        json!(["equality", items]),
        json!(["viewEquality", views]),
    ]);
    let mut expected = vec![false; 27];
    expected[0] = true;
    expected[1] = true;
    assert_eq!(trace[0], json!(expected));
    assert_eq!(
        trace[1],
        json!([true, true, false, false, false, false, false, false])
    );
}
