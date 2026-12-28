use serde_json::{json, Value};

fn w(words: &[u32]) -> Vec<u8> {
    words.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn run(input: Value) -> Vec<Value> {
    super::require_linked_backend();
    let inputs = ["swift", "lean", "checked"].map(|writes| {
        let mut input = input.clone();
        input["writes"] = json!(writes);
        input
    });
    let mut results = crate::common::batch("linked-core_exec_history", &inputs);
    let checked = results.pop().unwrap();
    let lean = results.pop().unwrap();
    let swift = results.pop().unwrap();
    assert_eq!(
        lean, swift,
        "proved history writes differ from the Swift writes"
    );
    assert_eq!(
        checked, swift,
        "checked history writes differ from the Swift writes"
    );
    swift.as_array().unwrap().clone()
}
fn ok(bytes: Vec<u8>) -> Value {
    json!({ "ok": bytes })
}
fn long(v: i64) -> [u32; 2] {
    [v as u32, (v >> 32) as u32]
}
fn text(s: &str) -> Vec<u8> {
    let mut r = vec![s.len() as u8];
    r.extend_from_slice(s.as_bytes());
    r.resize((r.len() + 3) & !3, 0);
    r
}
fn join(parts: &[Vec<u8>]) -> Vec<u8> {
    parts.concat()
}
fn vector(items: &[Vec<u8>]) -> Vec<u8> {
    join(&[w(&[0x1cb5c415, items.len() as u32]), items.concat()])
}
fn peer_user(id: i64) -> Vec<u8> {
    let [a, b] = long(id);
    w(&[0x59511722, a, b])
}
fn peer_channel(id: i64) -> Vec<u8> {
    let [a, b] = long(id);
    w(&[0xa2a5371e, a, b])
}
fn message(id: u32) -> Vec<u8> {
    join(&[
        w(&[0xf901a47e, 1 << 8, 0, id]),
        peer_user(500),
        peer_user(500),
        w(&[T + id]),
        text("m"),
    ])
}
fn channel_post(id: u32) -> Vec<u8> {
    join(&[
        w(&[0xf901a47e, 1 << 14, 0, id]),
        peer_channel(300),
        w(&[T + id]),
        text("p"),
    ])
}
fn history(messages: &[Vec<u8>]) -> Vec<u8> {
    join(&[
        w(&[0x1d73e7ea]),
        vector(messages),
        vector(&[]),
        vector(&[]),
        vector(&[]),
    ])
}
fn channel_history(pts: u32, messages: &[Vec<u8>]) -> Vec<u8> {
    join(&[
        w(&[0xc776ba4e, 0, pts, messages.len() as u32]),
        vector(messages),
        vector(&[]),
        vector(&[]),
        vector(&[]),
    ])
}
fn empty_message(id: u32) -> Vec<u8> {
    w(&[0x90a6ca84, 0, id])
}
fn input_user() -> Vec<u32> {
    let [a, b] = long(500);
    let [c, d] = long(1500);
    vec![0xdde8a54c, a, b, c, d]
}
fn input_channel() -> Vec<u32> {
    let [a, b] = long(300);
    vec![0x27bcbbfc, a, b, 1, 0]
}
fn get_history(
    peer: Vec<u32>,
    offset_id: u32,
    add_offset: i32,
    limit: u32,
    max_id: u32,
    min_id: u32,
) -> Vec<u8> {
    let mut words = vec![0x4423e6c5];
    words.extend(peer);
    words.extend([offset_id, 0, add_offset as u32, limit, max_id, min_id, 0, 0]);
    w(&words)
}
fn get_messages(ids: &[u32]) -> Vec<u8> {
    let mut words = vec![0x63c66506, 0x1cb5c415, ids.len() as u32];
    for id in ids {
        words.extend([0xa676a322, *id]);
    }
    w(&words)
}
const T: u32 = 1700000000;
const MAX: u32 = 2147483647;
const HISTORY: &str = "messages.getHistory";
const MESSAGES: &str = "messages.getMessages";
const USER: [i64; 2] = [0, 500];
const CHANNEL: [i64; 2] = [2, 300];

fn seed(extra: Value) -> Value {
    let mut seed = vec![
        json!(["state", [100, 5, T, 10]]),
        json!(["user", USER]),
        json!(["channel", CHANNEL, {"pts": 50}]),
    ];
    seed.extend(extra.as_array().unwrap().clone());
    Value::Array(seed)
}
fn hole(peer: [i64; 2]) -> Value {
    json!(["hole", peer, [1, MAX - 1]])
}
fn top(peer: [i64; 2]) -> Value {
    json!({"peer": peer, "from": MAX - 1, "to": 1})
}
fn stored(id: u32) -> Value {
    json!([id, "m", T + id, 68, 0])
}

#[test]
fn a_shown_hole_is_filled_down_to_the_page_and_the_leftover_is_closed_by_an_empty_page() {
    let result = run(json!({
        "seed": seed(json!([hole(USER)])),
        "replies": {HISTORY: [ok(history(&[message(20), message(10)])), ok(history(&[]))]},
        "actions": [
            ["show", [top(USER)]], ["ended", 0], ["holes", USER], ["messages", USER],
            ["show", [{"peer": USER, "from": 9, "to": 1}], 1], ["ended", 1], ["holes", USER],
            ["requests", [HISTORY, MESSAGES]]
        ]
    }));
    assert_eq!(
        result,
        vec![
            json!([[1, 9]]),
            json!([stored(10), stored(20)]),
            json!([]),
            json!({
                HISTORY: [
                    get_history(input_user(), MAX, 0, 100, MAX, 0),
                    get_history(input_user(), 10, 0, 100, 10, 0)
                ],
                MESSAGES: []
            }),
        ]
    );
}

#[test]
fn stored_messages_the_page_leaves_out_are_confirmed_before_the_hole_closes() {
    let result = run(json!({
        "seed": seed(json!([["message", USER, 5, {"text": "old"}], hole(USER)])),
        "replies": {
            HISTORY: [ok(history(&[])), ok(history(&[]))],
            MESSAGES: [{"error":[500,"INTERNAL_SERVER_ERROR"]}, ok(history(&[empty_message(5)]))]
        },
        "actions": [
            ["show", [top(USER)]], ["holeCount", USER, 0], ["messages", USER],
            ["requests", [HISTORY, MESSAGES]]
        ]
    }));
    let fill = get_history(input_user(), MAX, 0, 100, MAX, 0);
    assert_eq!(
        result,
        vec![
            json!([]),
            json!({HISTORY: [fill.clone(), fill], MESSAGES: [get_messages(&[5]), get_messages(&[5])]}),
        ]
    );
}

#[test]
fn a_transient_fill_failure_is_asked_again_and_a_definite_one_is_not() {
    let retried = run(json!({
        "seed": seed(json!([hole(USER)])),
        "replies": {HISTORY: [{"error":[500,"INTERNAL_SERVER_ERROR"]}, ok(history(&[message(10)]))]},
        "actions": [
            ["show", [top(USER)]], ["wait", HISTORY, 2], ["waitMessage", USER, 10], ["ended", 0],
            ["holes", USER], ["messages", USER]
        ]
    }));
    assert_eq!(retried, vec![json!([[1, 9]]), json!([stored(10)])]);
    let definite = run(json!({
        "seed": seed(json!([hole(USER)])),
        "replies": {HISTORY: [{"error":[400,"PEER_ID_INVALID"]}]},
        "actions": [
            ["show", [top(USER)]], ["wait", HISTORY, 1], ["settle"], ["holes", USER],
            ["hide"], ["requests", [HISTORY]]
        ]
    }));
    assert_eq!(
        definite,
        vec![
            json!([[1, MAX - 1]]),
            json!({HISTORY: [get_history(input_user(), MAX, 0, 100, MAX, 0)]}),
        ]
    );
}

#[test]
fn a_hole_added_while_the_fill_is_in_flight_discards_the_page_and_asks_again() {
    let result = run(json!({
        "seed": seed(json!([hole(USER)])),
        "replies": {HISTORY: [
            {"ok": history(&[message(10)]), "gate": "first"},
            ok(history(&[message(11)]))
        ]},
        "actions": [
            ["show", [top(USER)]], ["wait", HISTORY, 1], ["seed", hole(USER)], ["release", "first"],
            ["wait", HISTORY, 2], ["waitMessage", USER, 11], ["ended", 0], ["messages", USER], ["holes", USER]
        ]
    }));
    assert_eq!(result, vec![json!([stored(11)]), json!([[1, 10]])]);
}

#[test]
fn a_preload_hole_is_filled_with_its_own_count() {
    let result = run(json!({
        "seed": seed(json!([hole(USER)])),
        "replies": {HISTORY: [ok(history(&[message(10)]))]},
        "actions": [
            ["preload", [{"peer": USER, "from": MAX - 1, "to": 1, "count": 60}]], ["ended", 0],
            ["messages", USER], ["hide"], ["requests", [HISTORY]]
        ]
    }));
    assert_eq!(
        result,
        vec![
            json!([stored(10)]),
            json!({HISTORY: [get_history(input_user(), MAX, 0, 60, MAX, 0)]}),
        ]
    );
}

#[test]
fn an_opener_fill_reports_what_it_removed_and_an_empty_occupied_page_removes_nothing() {
    let result = run(json!({
        "seed": seed(json!([hole(USER)])),
        "replies": {HISTORY: [ok(history(&[message(20), message(10)]))]},
        "actions": [["opener", top(USER), false], ["result", 0], ["messages", USER], ["holes", USER]]
    }));
    assert_eq!(
        result,
        vec![
            json!([[[10, MAX - 1]], [[10, 20]], [10, 20]]),
            json!([stored(10), stored(20)]),
            json!([[1, 9]]),
        ]
    );
}

#[test]
fn a_fill_for_a_peer_that_is_not_stored_ends_without_a_request() {
    let result = run(json!({
        "seed": seed(json!([])),
        "actions": [
            ["sparse", {"peer": [0, 777], "from": MAX - 1, "to": 1}], ["result", 0],
            ["requests", [HISTORY]]
        ]
    }));
    assert_eq!(result, vec![json!(null), json!({HISTORY: []})]);
}

#[test]
fn a_channel_page_is_stored_with_its_pts_and_closes_the_range_above_its_lowest_post() {
    let result = run(json!({
        "seed": seed(json!([hole(CHANNEL)])),
        "replies": {HISTORY: [ok(channel_history(60, &[channel_post(8), channel_post(7)]))]},
        "actions": [
            ["show", [top(CHANNEL)]], ["ended", 0], ["holes", CHANNEL], ["messages", CHANNEL],
            ["hide"], ["requests", [HISTORY]]
        ]
    }));
    assert_eq!(
        result,
        vec![
            json!([[1, 6]]),
            json!([[7, "p", T + 7, 68, 0], [8, "p", T + 8, 68, 0]]),
            json!({HISTORY: [get_history(input_channel(), MAX, 0, 100, MAX, 0)]}),
        ]
    );
}

#[test]
fn a_hole_around_a_message_asks_for_the_page_centred_on_it() {
    let result = run(json!({
        "seed": seed(json!([hole(USER)])),
        "replies": {HISTORY: [ok(history(&[message(60), message(40)]))]},
        "actions": [
            ["show", [{"peer": USER, "around": 50}]], ["ended", 0], ["holes", USER],
            ["hide"], ["requests", [HISTORY]]
        ]
    }));
    assert_eq!(
        result,
        vec![
            json!([]),
            json!({HISTORY: [get_history(input_user(), 50, -50, 100, MAX, 0)]}),
        ]
    );
}

#[test]
fn a_channel_page_older_than_its_invalidation_is_still_written_below_the_known_top() {
    let stale = run(json!({
        "seed": [
            ["state", [100, 5, T, 10]],
            ["channel", CHANNEL, {"pts": 50, "invalidatedPts": 70}],
            ["message", CHANNEL, 30, {"date": T + 30, "text": "m"}],
            ["hole", CHANNEL, [1, 9]]
        ],
        "replies": {HISTORY: [{"ok": channel_history(60, &[channel_post(8)]), "gate": "page"}]},
        "actions": [
            ["show", [{"peer": CHANNEL, "from": 9, "to": 1}]], ["wait", HISTORY, 1], ["seed", ["hole", CHANNEL, [2, 3]]],
            ["release", "page"], ["waitMessage", CHANNEL, 8], ["ended", 0], ["holes", CHANNEL], ["messages", CHANNEL]
        ]
    }));
    assert_eq!(
        stale,
        vec![
            json!([[1, 7], [10, 29]]),
            json!([[8, "p", T + 8, 68, 0], [30, "m", T + 30, 4, 0]]),
        ]
    );
}

#[test]
fn an_empty_page_for_an_occupied_thread_opener_closes_nothing() {
    let result = run(json!({
        "seed": [["state", [100, 5, T, 10]], ["megagroup", [2, 400]], ["hole", [2, 400], [1, MAX - 1], 20]],
        "replies": {"messages.getReplies": [ok(history(&[]))]},
        "actions": [
            ["opener", {"peer": [2, 400], "thread": 20, "from": MAX - 1, "to": 1}, true], ["result", 0],
            ["threadHoles", [2, 400], 20], ["requests", ["messages.getReplies"]]
        ]
    }));
    let [a, b] = long(400);
    assert_eq!(
        result,
        vec![
            json!([[], [], []]),
            json!([[1, MAX - 1]]),
            json!({"messages.getReplies": [w(&[0x22ddd30c, 0x27bcbbfc, a, b, 1, 0, 20, MAX, 0, 0, 100, MAX, 0, 0, 0])]}),
        ]
    );
}

#[test]
fn an_open_thread_hole_is_filled_from_its_replies_and_the_thread_is_told() {
    let [a, b] = long(400);
    let reply = join(&[
        w(&[0xf901a47e, 1 << 8, 0, 25]),
        peer_user(500),
        peer_channel(400),
        w(&[T]),
        text("r"),
    ]);
    let result = run(json!({
        "seed": seed(json!([["megagroup", [2, 400]], ["hole", [2, 400], [1, MAX - 1], 20]])),
        "replies": {"messages.getReplies": [ok(channel_history(9, &[reply])), ok(history(&[]))]},
        "actions": [
            ["watchThread", [2, 400], 20],
            ["thread", 1, {"peer": [2, 400], "thread": 20, "from": MAX - 1, "to": 1}], ["threadCommitted", 0],
            ["threadHoles", [2, 400], 20], ["thread", 1, null], ["requests", ["messages.getReplies"]]
        ]
    }));
    assert_eq!(
        result,
        vec![
            json!([[1, 24]]),
            json!({"messages.getReplies": [w(&[0x22ddd30c, 0x27bcbbfc, a, b, 1, 0, 20, MAX, 0, 0, 100, MAX, 0, 0, 0])]}),
        ]
    );
}

#[test]
fn a_tag_hole_is_filled_by_searching_with_the_tag_filter() {
    let result = run(json!({
        "seed": seed(json!([hole(USER)])),
        "replies": {"messages.search": [ok(history(&[message(10)]))]},
        "actions": [
            ["show", [{"peer": USER, "from": MAX - 1, "to": 1, "tag": 1}]], ["ended", 0],
            ["hide"], ["requests", ["messages.search", HISTORY]], ["holes", USER]
        ]
    }));
    let mut search = vec![0x29ee847a, 0];
    search.extend(input_user());
    search.extend([0, 0x56e9f0e4, 0, 0, MAX, 0, 100, MAX, 0, 0, 0]);
    assert_eq!(
        result,
        vec![
            json!({"messages.search": [w(&search)], HISTORY: []}),
            json!([[1, MAX - 1]]),
        ]
    );
}

#[test]
fn a_withdrawn_preload_hole_still_commits_its_in_flight_page() {
    let result = run(json!({
        "seed": seed(json!([hole(USER)])),
        "replies": {HISTORY: [{"ok": history(&[message(10)]), "gate": "held"}, ok(history(&[message(11)]))]},
        "actions": [
            ["preload", [{"peer": USER, "from": MAX - 1, "to": 1, "count": 60}]], ["wait", HISTORY, 1], ["hide"],
            ["release", "held"], ["waitMessage", USER, 10], ["messages", USER],
            ["show", [top(USER)], 1], ["ended", 1], ["messages", USER]
        ]
    }));
    assert_eq!(
        result,
        vec![json!([stored(10)]), json!([stored(10), stored(11)])]
    );
}
