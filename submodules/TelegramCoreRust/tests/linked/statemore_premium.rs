use serde_json::{json, Value};

type Bytes = Vec<u8>;
const VECTOR: u32 = 0x1cb5c415;

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}
fn vector(records: &[Bytes]) -> Bytes {
    let mut data = words(&[VECTOR, records.len() as u32]);
    data.extend(records.iter().flatten().copied());
    data
}
fn request(users: &[(i64, i64)]) -> Bytes {
    let inputs: Vec<_> = users
        .iter()
        .map(|(id, hash)| [words(&[0xf21158c6]), long(*id), long(*hash)].concat())
        .collect();
    [words(&[0xd89a83a3]), vector(&inputs)].concat()
}
fn user(id: i64, flags: &[&str]) -> Value {
    json!({"id": id, "flags": flags, "hash": id + 1000})
}
fn run(users: Vec<Value>, cached: Value, replies: Vec<Bytes>, steps: Vec<Value>) -> Value {
    super::require_linked_backend();
    crate::common::batch(
        "linked-statemore_premium",
        &[json!({"users": users, "cached": cached, "replies": replies, "steps": steps})],
    )
    .remove(0)
}

#[test]
fn the_local_gate_prefers_cached_values_and_exempts_mutual_contacts_from_flags() {
    let users = vec![
        user(11, &["mutual"]),
        user(12, &["mutual", "stars"]),
        user(13, &["stars", "need"]),
        user(14, &["need"]),
        user(15, &[]),
        user(16, &["mutual"]),
        user(17, &["mutual"]),
        user(18, &["need"]),
    ];
    let cached = json!([
        {"id": 11, "stars": 30, "premiumRequired": true},
        {"id": 16, "premiumRequired": true},
        {"id": 17, "premiumRequired": false},
        {"id": 18, "premiumRequired": false}
    ]);
    let out = run(
        users,
        cached,
        vec![],
        vec![
            json!({"op":"local","ids":[11, 12, 13, 14, 15, 16, 17, 18]}),
            json!({"op":"group"}),
        ],
    );
    assert_eq!(
        out["trace"],
        json!([
            [
                ["stars", 30],
                null,
                ["stars", null],
                "premium",
                null,
                "premium",
                null,
                "premium"
            ],
            null
        ])
    );
}

#[test]
fn only_gated_premium_users_are_asked_and_the_answer_replaces_the_cached_gate() {
    let users = vec![
        user(21, &["premium", "need"]),
        user(22, &["premium", "stars"]),
        user(23, &["premium"]),
        user(24, &["need"]),
        user(25, &["premium", "need"]),
        user(1000, &["premium", "need"]),
        json!({"id": 26, "flags": ["premium", "need"], "hash": null}),
    ];
    let cached = json!([
        {"id": 21, "stars": 90, "premiumRequired": false},
        {"id": 25, "stars": 7, "premiumRequired": true}
    ]);
    let answer = vector(&[
        words(&[0xe581e4e9]),
        [words(&[0xb4f67e93]), long(55)].concat(),
        words(&[0x050a9839]),
    ]);
    let ids = json!([21, 22, 23, 24, 25, 1000, 26, 99]);
    let out = run(
        users,
        cached,
        vec![answer],
        vec![
            json!({"op":"update","ids":ids}),
            json!({"op":"cached","ids":[21, 22, 23, 25]}),
            json!({"op":"update","ids":[23, 24, 1000]}),
        ],
    );
    assert_eq!(
        out["trace"],
        json!([
            [[21, "premium"], [22, 55]],
            [[true, null], [false, 55], null, [false, null]],
            []
        ])
    );
    assert_eq!(
        out["rpc"],
        json!([request(&[(21, 1021), (22, 1022), (25, 1025)])])
    );
}
