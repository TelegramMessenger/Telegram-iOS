use serde_json::{json, Value};

type Bytes = Vec<u8>;
const VECTOR: u32 = 0x1cb5c415;
const ALL: i64 = 2147483646;

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}
fn string(value: &str) -> Bytes {
    assert!(value.len() < 254);
    let mut data = vec![value.len() as u8];
    data.extend_from_slice(value.as_bytes());
    data.resize((data.len() + 3) & !3, 0);
    data
}
fn resolve(name: &str) -> Bytes {
    [words(&[0x725afbbc, 0]), string(name)].concat()
}
fn resolved(id: i64, username: &str) -> Bytes {
    [
        words(&[0x7f077ad9, 0xa2a5371e]),
        long(id),
        words(&[VECTOR, 1, 0x7ad15240, 0x2060, 0]),
        long(id),
        long(id + 1000),
        string("Wire channel"),
        string(username),
        words(&[0x37c1011c, 10, VECTOR, 0]),
    ]
    .concat()
}
fn peer(id: i64) -> Value {
    json!([2, id])
}
fn state(id: i64, ids: &[i32], threads: &[i64]) -> Value {
    json!(["state", {"peer": peer(id), "ids": ids, "threads": threads}])
}
fn full() -> Value {
    json!([[1, ALL]])
}
fn check(replies: Value, actions: Value, trace: Value, requests: Value) {
    super::require_linked_backend();
    let input = json!({"replies": replies, "actions": actions});
    assert_eq!(
        crate::common::batch("linked-msgmore_debug_reset", &[input]),
        vec![json!({"trace": trace, "requests": requests})]
    );
}

#[test]
fn comment_reset_clears_the_linked_group_and_reopens_its_history_and_named_threads() {
    check(
        json!([resolved(500, "news"), "USERNAME_NOT_OCCUPIED"]),
        json!([
            ["linked", peer(500), peer(600)],
            ["store", peer(500), 10, {}],
            ["store", peer(600), 1, {"source": [peer(500), 10]}],
            ["store", peer(600), 2, {"reply": 1}],
            ["store", peer(600), 3, {"reply": 7}],
            ["store", peer(600), 4, {"source": [peer(500), 11]}],
            ["store", peer(600), 5, {}],
            ["delete", peer(600), 5],
            ["close", peer(600), null],
            ["close", peer(600), 1],
            ["close", peer(600), 7],
            ["close", peer(600), 4],
            ["close", peer(500), null],
            state(600, &[1, 2, 3, 4, 5], &[1, 7, 4]),
            ["reset", [["@news", 10], ["missing", 1]], false],
            state(600, &[1, 2, 3, 4, 5], &[1, 7, 4]),
            state(500, &[10], &[]),
        ]),
        json!([
            [
                [
                    [true, false],
                    [true, false],
                    [true, false],
                    [true, false],
                    [false, true]
                ],
                [],
                [[], [], []],
                false
            ],
            true,
            [
                [
                    [false, false],
                    [false, false],
                    [false, false],
                    [false, false],
                    [false, false]
                ],
                full(),
                [full(), full(), [[1, 4]]],
                false
            ],
            [[[true, false]], [], [], false],
        ]),
        json!([resolve("news"), resolve("missing")]),
    );
}

#[test]
fn comment_reset_falls_back_to_the_post_attribute_and_can_drop_the_post() {
    check(
        json!([resolved(500, "news")]),
        json!([
            ["linked", peer(500), null],
            ["store", peer(500), 10, {"comments": peer(600)}],
            ["store", peer(500), 11, {}],
            ["store", peer(600), 1, {}],
            ["close", peer(600), null],
            ["close", peer(500), null],
            ["reset", [["news", 11]], true],
            state(600, &[1], &[]),
            state(500, &[10, 11], &[]),
            ["reset", [["news", 10]], true],
            state(600, &[1], &[]),
            state(500, &[10, 11], &[]),
        ]),
        json!([
            true,
            [[[true, false]], [], [], false],
            [[[true, false], [true, false]], [], [], false],
            true,
            [[[false, false]], full(), [], false],
            [[[false, false], [true, false]], [[10, 10]], [], false],
        ]),
        json!([resolve("news")]),
    );
}

#[test]
fn forum_reset_clears_messages_reopens_listed_and_replied_topics_and_forgets_the_topic_list() {
    check(
        json!([resolved(700, "forum"), "USERNAME_NOT_OCCUPIED"]),
        json!([
            ["store", peer(700), 1, {"topic": 3}],
            ["store", peer(700), 2, {"reply": 9}],
            ["threadState", peer(700)],
            ["close", peer(700), null],
            ["close", peer(700), 3],
            ["close", peer(700), 9],
            ["close", peer(700), 5],
            state(700, &[1, 2], &[3, 9, 5]),
            ["resetForum", ["gone", "forum"]],
            state(700, &[1, 2], &[3, 9, 5]),
        ]),
        json!([
            [[[true, false], [true, false]], [], [[], [], []], true],
            true,
            [
                [[false, false], [false, false]],
                full(),
                [full(), full(), [[1, 2]]],
                false
            ],
        ]),
        json!([resolve("gone"), resolve("forum")]),
    );
}
