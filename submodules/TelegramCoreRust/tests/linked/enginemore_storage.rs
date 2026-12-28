use serde_json::{json, Value};

type Bytes = Vec<u8>;

const DEEP_LINK: &str = "help.getDeepLinkInfo";

fn words(values: &[u32]) -> Bytes {
    values.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn string(value: &str) -> Bytes {
    let mut out = vec![value.len() as u8];
    out.extend_from_slice(value.as_bytes());
    while out.len() % 4 != 0 {
        out.push(0);
    }
    out
}

fn run(inputs: &[Value]) -> Vec<Value> {
    super::require_linked_backend();
    crate::common::batch("linked-enginemore_storage", inputs)
}

#[test]
fn item_cache_entries_are_shared_by_both_engines_and_cleared_by_collection() {
    let rows = json!([[90, "one"], [90, "two"], [91, "one"], [92, "one"]]);
    let out = run(&[json!({
        "actions": [
            {"do": "put", "collection": 90, "key": "one", "name": "first"},
            {"do": "put", "collection": 90, "key": "two", "name": "second"},
            {"do": "put", "collection": 91, "key": "one", "name": "third", "unauthorized": true},
            {"do": "put", "collection": 92, "key": "one", "name": "fourth", "unauthorized": true},
            {"do": "cached", "rows": rows},
            {"do": "put", "collection": 90, "key": "one", "name": "replaced"},
            {"do": "get", "collection": 90, "key": "one"},
            {"do": "remove", "collection": 90, "key": "one"},
            {"do": "get", "collection": 90, "key": "one"},
            {"do": "remove", "collection": 91, "key": "one", "unauthorized": true},
            {"do": "cached", "rows": rows},
            {"do": "clear", "collections": [90]},
            {"do": "clear", "collections": [92, 93], "unauthorized": true},
            {"do": "cached", "rows": rows}
        ]
    })]);
    assert_eq!(
        out[0]["trace"],
        json!([
            true,
            true,
            true,
            true,
            ["first", "second", "third", "fourth"],
            true,
            "replaced",
            true,
            null,
            true,
            [null, "second", null, "fourth"],
            true,
            true,
            [null, null, null, null]
        ])
    );
}

#[test]
fn ordered_lists_move_entries_to_the_front_and_trim_one_tail_for_new_ones() {
    let push = |key: &str, name: &str, limit: Value| json!({"do": "push", "collection": 70, "key": key, "name": name, "limit": limit});
    let list = json!({"do": "list", "collection": 70});
    let out = run(&[json!({
        "actions": [
            push("a", "A", Value::Null),
            push("b", "B", Value::Null),
            push("c", "C", json!(5)),
            list,
            push("a", "A2", json!(2)),
            list,
            push("d", "D", json!(2)),
            list,
            {"do": "drop", "collection": 70, "key": "a"},
            {"do": "drop", "collection": 70, "key": "missing"},
            list,
            {"do": "empty", "collection": 70},
            list
        ]
    })]);
    assert_eq!(
        out[0]["trace"],
        json!([
            true,
            true,
            true,
            [["c", "C"], ["b", "B"], ["a", "A"]],
            true,
            [["a", "A2"], ["c", "C"], ["b", "B"]],
            true,
            [["d", "D"], ["a", "A2"], ["c", "C"]],
            true,
            true,
            [["d", "D"], ["c", "C"]],
            true,
            []
        ])
    );
}

#[test]
fn engine_sections_are_created_on_first_use_and_unauthorized_data_is_stored() {
    let message = [words(&[0x6a4ee832, 0]), string("open me")].concat();
    let out = run(&[json!({
        "replies": {DEEP_LINK: [message, words(&[0x66afa166])]},
        "actions": [
            {"do": "store", "id": "enginemore-resource", "data": "bytes"},
            {"do": "stakingCache", "address": "EQ-none"},
            {"do": "items", "namespace": 0},
            {"do": "deepLink", "path": "first"},
            {"do": "deepLink", "path": "second"}
        ],
        "methods": [DEEP_LINK]
    })]);
    assert_eq!(
        out[0]["trace"],
        json!(["bytes".as_bytes(), true, 0, "open me", null])
    );
    let request = |path: &str| [words(&[0x3fedc75f]), string(path)].concat();
    assert_eq!(
        out[0]["requests"][DEEP_LINK],
        json!([request("first"), request("second")])
    );
}

#[test]
fn buffered_fetch_delivers_one_temporary_file() {
    let buffer = |steps: Value| json!({"do": "buffer", "steps": steps});
    let out = run(&[json!({
        "actions": [
            buffer(json!([["part", "ab"], ["part", "cd"], ["done"]])),
            buffer(json!([["done"]])),
            buffer(json!([["part", "ab"], ["move", "moved"], ["done"]])),
            buffer(json!([["part", "ab"], ["size", 0]])),
            buffer(json!([["part", "ab"], ["size", 2], ["done"]])),
            buffer(json!([["part", "ab"], ["fail"]]))
        ]
    })]);
    assert_eq!(
        out[0]["trace"],
        json!([
            [["file", "abcd".as_bytes()], "completed"],
            [["file", []], "completed"],
            [["file", "moved".as_bytes()], "completed"],
            [["file", []], "completed"],
            [["file", "ab".as_bytes()], "completed"],
            ["error"]
        ])
    );
}
