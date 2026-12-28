use serde_json::{json, Value};

type Bytes = Vec<u8>;

const MAX: i32 = i32::MAX;
const HISTORY: &str = "messages.getHistory";
const REPLIES: &str = "messages.getReplies";

fn words(values: &[u32]) -> Bytes {
    values.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn ints(values: &[i32]) -> Bytes {
    values.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}

fn input_user(peer: i64) -> Bytes {
    [words(&[0xdde8_a54c]), long(peer), long(peer + 1000)].concat()
}

fn history(peer: i64, offset: i32, add: i32, max: i32, min: i32) -> Value {
    let request = [
        words(&[0x4423_e6c5]),
        input_user(peer),
        ints(&[offset, 0, add, 60, max, min, 0, 0]),
    ]
    .concat();
    json!([HISTORY, request])
}

fn latest(peer: i64) -> Value {
    history(peer, MAX, 0, MAX, 0)
}

fn replies(peer: i64, thread: i32) -> Value {
    let request = [
        words(&[0x22dd_d30c]),
        input_user(peer),
        ints(&[thread, MAX, 0, 0, 60, MAX, 1, 0, 0]),
    ]
    .concat();
    json!([REPLIES, request])
}

fn empty_page() -> Bytes {
    let none = words(&[0x1cb5_c415, 0]);
    [
        words(&[0x1d73_e7ea]),
        none.clone(),
        none.clone(),
        none.clone(),
        none,
    ]
    .concat()
}

fn run(input: Value) -> Value {
    super::require_linked_backend();
    crate::common::batch("linked-history_preload", &[input])
        .pop()
        .unwrap()
}

fn requests(actual: &Value) -> Vec<Value> {
    actual["observations"]
        .as_array()
        .unwrap()
        .iter()
        .map(|observation| {
            let mut sent = observation["requests"].as_array().unwrap().clone();
            sent.sort_by_key(|request| request.to_string());
            Value::Array(sent)
        })
        .collect()
}

fn sorted(mut expected: Vec<Value>) -> Value {
    expected.sort_by_key(|request| request.to_string());
    Value::Array(expected)
}

fn unread(peer: i64, timestamp: i32) -> Value {
    json!([peer, timestamp, false, true, null])
}

fn muted(peer: i64, timestamp: i32) -> Value {
    json!([peer, timestamp, true, false, null])
}

#[test]
fn preload_order_puts_priority_then_unmuted_then_unread_then_newer_chats_first() {
    let chat = |timestamp: i32| json!({"chat": [41, timestamp]});
    let with = |key: &str, value: Value| {
        let mut index = chat(100);
        index[key] = value;
        index
    };
    let actual = run(json!({
        "compare": [
            [with("priority", json!(true)), chat(200)],
            [chat(200), with("priority", json!(true))],
            [chat(100), with("muted", json!(true))],
            [with("muted", json!(true)), chat(100)],
            [with("unread", json!(true)), chat(200)],
            [chat(200), with("unread", json!(true))],
            [chat(200), chat(100)],
            [chat(100), chat(200)],
            [with("thread", json!(1)), with("thread", json!(2))],
            [with("thread", json!(2)), with("thread", json!(1))],
            [with("thread", json!(1)), with("thread", json!(1))],
            [with("thread", json!(1)), chat(100)],
            [chat(100), {}],
            [{}, chat(100)],
            [{}, {}],
        ],
        "sameItems": [
            [unread(41, 100), unread(41, 100)],
            [unread(41, 100), muted(41, 100)],
            [unread(41, 100), [41, 100, false, true, 3]],
        ],
    }));
    let before = json!([true, false, false]);
    let after = json!([false, true, false]);
    assert_eq!(
        actual["compare"],
        json!([
            before,
            after,
            before,
            after,
            before,
            after,
            before,
            after,
            before,
            after,
            [false, false, true],
            [false, false, false],
            before,
            after,
            [true, true, true],
        ])
    );
    assert_eq!(
        actual["sameItems"],
        json!([[true, 1], [false, 2], [false, 2]])
    );
}

#[test]
fn only_the_three_first_holes_are_filled_once_online_and_a_finished_one_admits_the_next() {
    let actual = run(json!({
        "users": [41, 42, 43, 44, 45],
        "answers": [43],
        "page": empty_page(),
        "steps": [
            {"items": [[41, 100, true, true, null], [42, 200, false, false, null], unread(43, 300),
                [44, 400, true, false, null], unread(45, 50)], "holes": 5, "settle": 600, "observe": true},
            {"network": "connecting", "settle": 600, "observe": true},
            {"network": "updating", "settle": 600, "observe": true},
            {"network": "online", "await": 3, "settle": 600, "observe": true},
            {"answer": 43, "await": 4, "settle": 600, "observe": true},
            {"network": "waiting", "settle": 100},
            {"network": "online", "settle": 800, "observe": true},
        ],
    }));
    assert_eq!(
        requests(&actual),
        vec![
            json!([]),
            json!([]),
            json!([]),
            sorted(vec![latest(43), latest(45), latest(42)]),
            json!([latest(41)]),
            json!([]),
        ]
    );
}

#[test]
fn an_additional_chat_goes_first_until_its_last_handle_is_released() {
    let actual = run(json!({
        "users": [41, 42, 43, 50],
        "steps": [
            {"items": [unread(41, 400), unread(42, 300), unread(43, 200)], "holes": 3},
            {"add": ["first", 50], "settle": 100},
            {"add": ["second", 50], "holes": 4},
            {"network": "online", "await": 3, "settle": 600, "observe": true},
            {"release": "first", "settle": 2800, "observe": true},
            {"release": "second", "await": 4, "settle": 2800, "observe": true},
        ],
    }));
    assert_eq!(
        requests(&actual),
        vec![
            sorted(vec![latest(50), latest(41), latest(42)]),
            json!([]),
            json!([latest(43)]),
        ]
    );
}

#[test]
fn a_listed_chat_made_additional_after_it_was_added_keeps_its_old_priority() {
    let items = json!([
        unread(41, 400),
        unread(42, 300),
        unread(43, 200),
        unread(44, 100)
    ]);
    let early = run(json!({
        "users": [41, 42, 43, 44],
        "steps": [
            {"add": ["pin", 44], "settle": 100},
            {"items": items, "holes": 4},
            {"network": "online", "await": 3, "settle": 600, "observe": true},
        ],
    }));
    assert_eq!(
        requests(&early),
        vec![sorted(vec![latest(44), latest(41), latest(42)])]
    );
    let late = run(json!({
        "users": [41, 42, 43, 44],
        "steps": [
            {"items": items, "holes": 4},
            {"add": ["pin", 44], "settle": 2800},
            {"network": "online", "await": 3, "settle": 600, "observe": true},
        ],
    }));
    assert_eq!(
        requests(&late),
        vec![sorted(vec![latest(41), latest(42), latest(43)])]
    );
}

fn reordered(core: bool) -> Value {
    let raised = json!([
        unread(41, 400),
        unread(42, 300),
        unread(43, 200),
        unread(44, 999)
    ]);
    let mut updating = json!({"network": "updating", "settle": 1200, "observe": true});
    if core {
        updating["await"] = json!(3);
    }
    run(json!({
        "core": core,
        "users": [41, 42, 43, 44, 45],
        "steps": [
            {"items": [unread(41, 400), unread(42, 300), unread(43, 200), muted(44, 100)], "holes": 4},
            {"items": raised, "holes": 5, "observe": true},
            updating,
            {"network": "online", "await": 3, "settle": 1200, "observe": true},
            {"items": [unread(42, 300), unread(43, 200), unread(44, 999), muted(45, 1)],
                "await": 4, "settle": 2800, "observe": true},
            {"network": "connecting", "settle": 600, "observe": true},
            {"network": "online", "settle": 1200, "observe": true},
        ],
    }))
}

#[test]
fn the_old_path_leaves_a_raised_chat_in_its_old_place_until_another_hole_arrives() {
    assert_eq!(
        requests(&reordered(false)),
        vec![
            json!([]),
            json!([]),
            sorted(vec![latest(41), latest(42), latest(43)]),
            json!([latest(44)]),
            json!([]),
            json!([]),
        ]
    );
}

#[test]
fn the_core_path_sorts_again_and_hands_its_holes_over_while_still_updating() {
    assert_eq!(
        requests(&reordered(true)),
        vec![
            json!([]),
            sorted(vec![latest(44), latest(41), latest(42)]),
            json!([]),
            json!([latest(43)]),
            json!([]),
            json!([]),
        ]
    );
}

#[test]
fn media_after_the_read_mark_is_listed_with_the_lowest_priority_chat_first() {
    let actual = run(json!({
        "users": [41, 42],
        "messages": [[41, 5, 105, true], [41, 6, 106, true], [41, 7, 107, false], [41, 8, 108, true],
            [41, 9, 109, true], [41, 10, 110, true], [42, 2, 202, true], [42, 3, 203, true]],
        "closed": [[41, 1, 20], [42, 1, 20]],
        "read": [[41, 5, 4], [42, 2, 1]],
        "steps": [
            {"items": [unread(41, 100), muted(42, 200)], "holes": 2,
                "compareMedia": [[0, 0], [0, 1], [0, 2], [2, 2], [3, 2]],
                "awaitMedia": [[42, 2], [42, 3], [41, 5], [41, 6], [41, 8]], "observe": true},
            {"network": "online", "await": 2, "settle": 600, "observe": true},
            {"items": [unread(41, 100), [42, 200, true, true, null]], "holes": 3, "observe": true},
            {"delete": [41, 6], "awaitMedia": [[42, 2], [42, 3], [41, 5], [41, 8], [41, 9]],
                "settle": 600, "observe": true},
        ],
    }));
    assert_eq!(actual["equalMedia"], json!([true, false, false, true, false]));
    let media = json!([
        [42, 2, false, true, false, null],
        [42, 3, false, true, false, null],
        [41, 5, true, false, false, null],
        [41, 6, true, false, false, null],
        [41, 8, true, false, false, null],
    ]);
    assert_eq!(actual["observations"][0]["media"], media);
    assert_eq!(actual["observations"][1]["media"], media);
    assert_eq!(actual["observations"][2]["media"], media);
    assert_eq!(
        actual["observations"][3]["media"],
        json!([
            [42, 2, true, true, false, null],
            [42, 3, true, true, false, null],
            [41, 5, true, false, false, null],
            [41, 8, true, false, false, null],
            [41, 9, true, false, false, null],
        ])
    );
    assert_eq!(
        requests(&actual),
        vec![
            json!([]),
            sorted(vec![
                history(41, 20, -60, MAX, 20),
                history(42, 20, -60, MAX, 20)
            ]),
            json!([]),
            json!([]),
        ]
    );
}

#[test]
fn a_thread_item_fills_the_threads_own_history() {
    let actual = run(json!({
        "users": [41],
        "steps": [
            {"items": [[41, 500, false, true, 7]], "holes": 1},
            {"network": "online", "await": 1, "settle": 600, "observe": true},
        ],
    }));
    assert_eq!(requests(&actual), vec![json!([replies(41, 7)])]);
    let logged = actual["logged"].as_array().unwrap();
    assert_eq!(logged.len(), 1);
    let line = logged[0].as_str().unwrap();
    assert!(line.starts_with("update from nil to Optional((preloadIndex: index: Optional("));
    assert!(line.contains(", hasUnread: true, isMuted: false, isPriority: false, hole: "));
    assert!(line.ends_with("), isUpdated: true"));
}

#[test]
fn releasing_the_manager_before_delayed_items_arrive_prevents_fetches() {
    let actual = run(json!({
        "users": [41, 42],
        "steps": [
            {"network": "online", "items": [unread(41, 100)], "settle": 100},
            {"releaseManager": true, "items": [unread(42, 200)], "settle": 1600, "observe": true}
        ]
    }));
    assert_eq!(actual["released"], true);
    assert_eq!(
        actual["observations"],
        json!([{"requests": [], "media": []}])
    );
    assert_eq!(actual["logged"], json!([]));
}
