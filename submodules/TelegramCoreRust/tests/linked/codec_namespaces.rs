use serde_json::{json, Value};

const SUITE: &str = "linked-codec_namespaces";
const PEER: i64 = (2 << 32) | 9;

fn call(input: Value) -> Value {
    super::require_linked_backend();
    crate::common::invoke(SUITE, input)
}

fn dump(thread: Value) -> Value {
    call(json!({"peer": PEER, "number": 5, "thread": thread}))
}

fn raw(values: &[u32]) -> Value {
    json!(values
        .iter()
        .map(|x| json!({ "rawValue": x }))
        .collect::<Vec<_>>())
}

fn key(value: i32) -> String {
    format!("{value:08x}")
}

fn long_key(value: i32, rest: i64) -> String {
    format!("{value:08x}{rest:016x}")
}

#[test]
fn message_media_and_collection_namespaces_keep_their_numbers() {
    let out = dump(Value::Null);
    assert_eq!(
        out["messages"],
        json!([
            [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10],
            [3, 4],
            [5, 6],
            [7, 8],
            [9, 10],
            [3, 4, 5, 6, 8, 9, 10],
            [1, 2, 4, 6, 7, 10, 8]
        ])
    );
    assert_eq!(
        out["media"],
        json!([0, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15])
    );
    assert_eq!(out["itemCollections"], json!((0..14).collect::<Vec<i32>>()));
    assert_eq!(out["orderedLists"], json!((0..32).collect::<Vec<i32>>()));
    let cached: Vec<i32> = (0..65).filter(|x| ![12, 13, 21, 30].contains(x)).collect();
    assert_eq!(out["cached"], json!(cached));
}

#[test]
fn message_tags_and_operation_tags_keep_their_bits() {
    let out = dump(Value::Null);
    let tags = &out["tags"];
    assert_eq!(
        tags["message"],
        json!([1, 2, 4, 8, 16, 64, 128, 256, 512, 1024, 4096, 8192, 16384, 30687])
    );
    assert_eq!(tags["global"], json!([1, 2, 3]));
    assert_eq!(tags["local"], json!([1, 2, 4]));
    assert_eq!(tags["actions"], json!([0, 1, 2, 3, 4, 5, 6]));
    assert_eq!(tags["counters"], json!([8, 16, 32, 128, 256, 440]));
    assert_eq!(tags["legacy"], json!([1, 2, 4]));
    assert_eq!(
        tags["operations"],
        raw(&(0..28).collect::<Vec<u32>>())
    );
    assert_eq!(tags["holes"], raw(&[0, 1, 2]));
    assert_eq!(tags["peers"], raw(&[0, 1, 2, 3, 7]));
    assert_eq!(tags["archive"], json!({"group": 1}));
    assert_eq!(tags["contacts"], json!("00"));
}

#[test]
fn preference_keys_are_big_endian_numbers() {
    let out = dump(json!(77));
    let plain = [
        0, 51, 3, 4, 8, 9, 10, 11, 12, 13, 14, 15, 16, 23, 19, 49, 50, 53, 54, 55, 20, 22, 24,
        26, 27, 28, 29, 30, 31, 32, 33, 35, 37, 38, 39, 40, 41, 46, 47, 48, 52, 57, 58, 59, 60,
    ];
    assert_eq!(out["preferences"]["plain"], json!(plain.map(key).to_vec()));
    assert_eq!(
        out["preferences"]["peer"],
        json!([
            long_key(39, PEER),
            long_key(42, PEER),
            long_key(45, PEER),
            long_key(56, PEER),
            long_key(34, 77)
        ])
    );
    assert_eq!(
        out["preferences"]["partial"],
        json!([[12, key(43)], [12, key(44)]])
    );
    assert_eq!(
        dump(Value::Null)["preferences"]["peer"][4],
        json!(long_key(34, 0))
    );
}

#[test]
fn shared_and_application_keys_keep_their_numbers() {
    let out = dump(Value::Null);
    let shared = [0, 2, 3, 4, 5, 6, 7, 8, 10, 11, 14, 15, 16, 17, 18, 19];
    assert_eq!(out["shared"], json!(shared.map(key)));
    assert_eq!(
        out["application"],
        json!([key(1005), key(1005), "69", "1005"])
    );
}

#[test]
fn a_bot_biometrics_key_gives_its_peer_back() {
    let cases = [
        (long_key(39, PEER), json!([2, 9])),
        (long_key(38, PEER), Value::Null),
        (key(39), Value::Null),
    ];
    for (input, expected) in cases {
        assert_eq!(
            call(json!({ "biometricsKey": input })),
            expected,
            "{input}"
        );
    }
}

#[test]
fn legacy_counter_tags_iterate_their_set_bits_below_the_sign() {
    let out = call(json!({"legacy": [5, 0, 7, 1073741824, i32::MIN, -1]}));
    let every: Vec<i32> = (0..31).map(|x| 1 << x).collect();
    assert_eq!(
        out,
        json!([[1, 4], [], [1, 2, 4], [1073741824], [], every])
    );
}
