use serde_json::{json, Value};

type Bytes = Vec<u8>;
const USER: [i64; 2] = [0, 42];
const RPC: u32 = 0x33b8e5eb;
const MARKER: u32 = 0x6be7187b;

fn check(actions: Vec<Value>, expected: Value) {
    super::require_linked_backend();
    let inputs = [json!({"actions": actions})];
    assert_eq!(
        crate::common::batch("linked-feed_more_foryou", &inputs),
        vec![expected]
    );
}

fn words(values: &[u32]) -> Bytes {
    values.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn text(s: &str) -> Bytes {
    assert!(s.len() < 254);
    let mut data = vec![s.len() as u8];
    data.extend_from_slice(s.as_bytes());
    data.resize((data.len() + 3) & !3, 0);
    data
}

fn vector(items: &[Bytes]) -> Bytes {
    [words(&[0x1cb5c415, items.len() as u32]), items.concat()].concat()
}

fn post(id: u32) -> Bytes {
    let mut data = words(&[
        0x7e73b3a5,
        0xf901a47e,
        0,
        0,
        id,
        0x59511722,
        42,
        0,
        7000 + id,
    ]);
    data.extend(text("post"));
    data
}

fn marker() -> Bytes {
    words(&[MARKER])
}

fn page(items: &[Bytes]) -> Bytes {
    [
        words(&[0xbea16ebd, 0]),
        vector(items),
        vector(&[]),
        vector(&[]),
    ]
    .concat()
}

fn request(flags: u32, limit: u32) -> Bytes {
    words(&[RPC, flags, limit])
}

fn seed(id: u32) -> Value {
    json!([USER, id, 7000 + id])
}

fn state(items: Value, refreshing: bool) -> Value {
    json!([items, false, refreshing, false, true])
}

fn held(gate: &str, data: Bytes) -> Value {
    json!({"gate": gate, "data": data})
}

#[test]
fn a_refresh_asked_while_held_goes_out_on_release_and_a_second_one_meanwhile_is_ignored() {
    check(
        vec![
            json!(["users", [42]]),
            json!(["seed", [seed(10)]]),
            json!(["open", true]),
            json!(["wait"]),
            json!(["refresh"]),
            json!(["current"]),
            json!(["requests"]),
            json!(["enqueue", [held("first", page(&[post(20)]))]]),
            json!(["release"]),
            json!(["refresh"]),
            json!(["current"]),
            json!(["answer", "first"]),
            json!(["wait"]),
            json!(["requests"]),
            json!(["stored"]),
        ],
        json!([
            state(json!([[10]]), false),
            state(json!([[10]]), false),
            [],
            state(json!([[10]]), true),
            state(json!([[20], [10]]), false),
            [request(2, 100)],
            [[20], [10]]
        ]),
    );
}

#[test]
fn a_refused_refresh_keeps_the_feed_without_an_error_and_a_later_block_stays_below_new_posts() {
    check(
        vec![
            json!(["users", [42]]),
            json!(["seed", [seed(10)]]),
            json!(["open", false]),
            json!(["wait"]),
            json!(["enqueue", ["FIXTURE_REFUSED"]]),
            json!(["refresh"]),
            json!(["wait"]),
            json!(["enqueue", [page(&[post(20), marker(), post(21)])]]),
            json!(["refresh"]),
            json!(["wait"]),
            json!(["enqueue", [page(&[marker(), post(22), marker(), post(23)])]]),
            json!(["refresh"]),
            json!(["wait"]),
            json!(["requests"]),
            json!(["stored"]),
        ],
        json!([
            state(json!([[10]]), false),
            state(json!([[10]]), false),
            state(json!([[20], [21], null, [10]]), false),
            state(json!([[22], [23], [20], [21], null, [10]]), false),
            [request(2, 100), request(2, 100), request(2, 100)],
            [[22], [23], [20], [21], null, [10]]
        ]),
    );
}

#[test]
fn a_fresh_feed_asked_before_the_stored_one_is_read_is_refused_without_a_request() {
    check(
        vec![
            json!(["users", [42]]),
            json!(["seed", [seed(10)]]),
            json!(["open", false]),
            json!(["replace", "early"]),
            json!(["outcomes"]),
            json!(["wait"]),
            json!(["requests"]),
        ],
        json!([["early/kept"], state(json!([[10]]), false), []]),
    );
}

#[test]
fn a_fresh_feed_asked_while_held_is_requested_on_release_and_replaces_the_stored_one() {
    check(
        vec![
            json!(["users", [42]]),
            json!(["seed", [seed(10)]]),
            json!(["open", true]),
            json!(["wait"]),
            json!(["replace", "held"]),
            json!(["outcomes"]),
            json!(["enqueue", [page(&[post(30), post(31)])]]),
            json!(["release"]),
            json!(["wait"]),
            json!(["outcomes"]),
            json!(["requests"]),
            json!(["stored"]),
        ],
        json!([
            state(json!([[10]]), false),
            [],
            state(json!([[30], [31]]), false),
            ["held/replaced"],
            [request(2, 100)],
            [[30], [31]]
        ]),
    );
}

#[test]
fn a_stored_item_of_an_unknown_kind_discards_the_whole_stored_feed() {
    let stored = |kind: u32| {
        let mut data = vec![1, b'_', 5];
        data.extend(words(&[0x5b97d8bf, 26]));
        data.extend([5, b'i', b't', b'e', b'm', b's', 8]);
        data.extend(words(&[1, 0xf1b3613b, 7]));
        data.extend([1, b'k', 0]);
        data.extend(words(&[kind]));
        data
    };
    check(
        vec![
            json!(["seed", [null]]),
            json!(["bytes"]),
            json!(["seedBytes", stored(2)]),
            json!(["stored"]),
            json!(["enqueue", ["FIXTURE_REFUSED"]]),
            json!(["open", false]),
            json!(["waitError"]),
            json!(["requests"]),
        ],
        json!([
            stored(1),
            null,
            [[], false, false, true, true],
            [request(0, 100)]
        ]),
    );
}

#[test]
fn a_pull_with_no_post_on_screen_leaves_a_refreshed_feed_whole() {
    let ids: Vec<u32> = (100..140).collect();
    let refreshed: Vec<Value> = ids.iter().chain(&[10]).map(|id| json!([id])).collect();
    check(
        vec![
            json!(["users", [42]]),
            json!(["seed", [seed(10)]]),
            json!(["open", false]),
            json!(["wait"]),
            json!([
                "enqueue",
                [page(&ids.iter().map(|id| post(*id)).collect::<Vec<_>>())]
            ]),
            json!(["refresh"]),
            json!(["wait"]),
            json!(["pull", USER, []]),
            json!(["current"]),
            json!(["pull", USER, [100]]),
            json!(["current"]),
        ],
        json!([
            state(json!([[10]]), false),
            state(json!(refreshed), false),
            state(json!(refreshed), false),
            state(json!(refreshed), false)
        ]),
    );
}

#[test]
fn the_debug_replacement_threshold_lets_one_new_post_replace_what_lies_below_the_screen() {
    check(
        vec![
            json!(["environment", "TG_FOR_YOU_REPLACE_MIN_POSTS", "1"]),
            json!(["users", [42]]),
            json!(["seed", [seed(10)]]),
            json!(["open", false]),
            json!(["wait"]),
            json!(["enqueue", [page(&[post(20)])]]),
            json!(["refresh"]),
            json!(["wait"]),
            json!(["pull", USER, [20]]),
            json!(["current"]),
            json!(["merge", [seed(1), null, seed(2)], [seed(3), seed(2)]]),
            json!(["merge", [seed(1)], [seed(1)]]),
        ],
        json!([
            state(json!([[10]]), false),
            state(json!([[20], [10]]), false),
            state(json!([[20]]), false),
            [[[3], [1], null, [2]], [2, 3], [[3], null, [2]]],
            [[[1]], null, null]
        ]),
    );
}

#[test]
fn prepending_a_batch_puts_only_unknown_posts_on_top_and_keeps_the_old_interests_block() {
    check(
        vec![
            json!([
                "prepend",
                [seed(1), null, seed(2)],
                [seed(3), null, seed(2), seed(4)]
            ]),
            json!(["prepend", [seed(1)], [seed(3), null, seed(4)]]),
            json!(["merge", [seed(1)], [seed(3)]]),
        ],
        json!([
            [[3], [4], [1], null, [2]],
            [[3], [4], null, [1]],
            [[[3], [1]], null, null]
        ]),
    );
}

#[test]
fn a_held_replacement_start_runs_only_while_its_owner_is_alive() {
    check(
        vec![json!(["heldAsk", false]), json!(["heldAsk", true])],
        json!([
            [false, true, "start", "replaced", true, false, false],
            [false, true]
        ]),
    );
}
