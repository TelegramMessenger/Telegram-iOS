use serde_json::{json, Value};

type Bytes = Vec<u8>;
const GLOBAL: &str = "messages.searchGlobal";
const USERS: &str = "users.getUsers";
const VECTOR: u32 = 0x1cb5c415;
const SECRET: i64 = (3 << 32) + 41;

fn words(values: &[u32]) -> Bytes {
    values.iter().flat_map(|v| v.to_le_bytes()).collect()
}
fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}
fn text(value: &str) -> Bytes {
    assert!(value.len() < 254);
    let mut result = vec![value.len() as u8];
    result.extend_from_slice(value.as_bytes());
    result.resize(result.len().next_multiple_of(4), 0);
    result
}
fn run(replies: Value, actions: Value) -> Value {
    super::require_linked_backend();
    let input = json!({"replies": replies, "actions": actions});
    crate::common::batch("linked-msgmore_search", &[input]).remove(0)
}

#[test]
fn secret_chat_search_is_local_and_attaches_read_state_and_reply_thread_titles() {
    let actual = run(
        json!({}),
        json!([
            ["message", SECRET, 1, 10, "apple pie", null],
            ["message", SECRET, 2, 20, "apple tart", 7],
            ["message", SECRET, 3, 30, "banana", 7],
            ["peerSearch", SECRET, "apple"],
            ["thread", SECRET, 7, "Desserts"],
            ["read", SECRET, 1],
            ["peerSearch", SECRET, "apple"],
            ["peerSearch", SECRET, "cherry"],
        ]),
    );
    assert_eq!(
        actual["trace"],
        json!([
            [[1, 2], [], [], 2, true],
            [[1, 2], [SECRET], [[2, "Desserts"]], 2, true],
            [[], [SECRET], [], 0, true],
        ])
    );
}

#[test]
fn global_search_adds_secret_matches_inside_the_date_range_to_the_server_page() {
    let empty = words(&[0x1d73e7ea, VECTOR, 0, VECTOR, 0, VECTOR, 0, VECTOR, 0]);
    let actual = run(
        json!({(GLOBAL): [empty.clone(), empty]}),
        json!([
            ["message", SECRET, 1, 10, "plum early", null],
            ["message", SECRET, 2, 20, "plum inside", 7],
            ["message", SECRET, 3, 30, "plum late", null],
            ["thread", SECRET, 7, "Fruit"],
            ["read", SECRET, 2],
            ["generalSearch", "plum", 15, 25],
            ["generalSearch", "plum", null, null],
        ]),
    );
    let request = |min: u32, max: u32| {
        [
            words(&[0x6126a43c, 0]),
            text("plum"),
            words(&[0x57e2f66c, min, max, 0, 0x7f3b18ea, 0, 100]),
        ]
        .concat()
    };
    assert_eq!(
        actual,
        json!({
            "trace": [
                [[2], [SECRET], [[2, "Fruit"]], 1, true],
                [[3, 2, 1], [SECRET], [[2, "Fruit"]], 3, true],
            ],
            "requests": {(GLOBAL): [request(15, 25), request(0, 0x7ffffffe)]},
        })
    );
}

#[test]
fn secret_history_by_time_prefers_the_latest_message_strictly_before_the_moment() {
    let actual = run(
        json!({}),
        json!([
            ["byTime", SECRET, 15],
            ["message", SECRET, 1, 10, "a", null],
            ["message", SECRET, 2, 20, "b", null],
            ["message", SECRET, 3, 30, "c", null],
            ["byTime", SECRET, 5],
            ["byTime", SECRET, 20],
            ["byTime", SECRET, 29],
            ["byTime", SECRET, 99],
        ]),
    );
    assert_eq!(actual["trace"], json!([null, 1, 1, 2, 3]));
}

#[test]
fn results_differ_by_count_or_stored_version_and_a_user_refresh_needs_one_user() {
    let empty_user = [words(&[VECTOR, 1, 0xd3bc4b7a]), long(77)].concat();
    let actual = run(
        json!({(USERS): [empty_user, words(&[VECTOR, 0]), "USER_ID_INVALID"]}),
        json!([
            ["message", 31, 1, 10, "one", null],
            ["message", 31, 2, 20, "two", null],
            ["equality", 31, [1, 2]],
            ["remoteUser", 77],
            ["remoteUser", 77],
            ["remoteUser", 77],
        ]),
    );
    let request = [
        words(&[0x0d91a548, VECTOR, 1, 0xf21158c6]),
        long(77),
        long(5),
    ]
    .concat();
    assert_eq!(
        actual,
        json!({
            "trace": [[true, false, false, false], true, false, false],
            "requests": {(USERS): [request.clone(), request.clone(), request]},
        })
    );
}
