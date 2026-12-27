use super::*;

fn step(rows: &mut Vec<Value>, name: &str, op: Value, reads: Value) {
    push(rows, name, op, reads, json!([]));
}

#[test]
fn story_state_key_prefixes_and_subscription_discriminants() {
    let mut rows = vec![];
    step(
        &mut rows,
        "SG01",
        json!([
            "storygaps",
            "keys",
            "00",
            "0100000000",
            "0100000001",
            "01",
            "010000",
            "0100000002",
            "010000000100",
            "0001"
        ]),
        json!([
            "00",
            "0100000000",
            "0100000001",
            null,
            null,
            null,
            null,
            "00"
        ]),
    );
    for peer in [0_i64, 77, 0x1_0000_0001] {
        step(
            &mut rows,
            "SG01",
            json!(["storygaps", "legacyPeer", peer]),
            json!([peer, format!("02{peer:016x}")]),
        );
    }
    check(rows);
}

#[test]
fn stored_story_state_bytes_and_safe_rejection_of_unsupported_headers() {
    let mut rows = vec![];
    step(
        &mut rows,
        "SG02",
        json!([
            "storygaps",
            "tables",
            ["badTop"],
            ["badVersion"],
            ["badLength"],
            ["negativeLength"],
            ["write", "abcd00", 0x12345678],
            ["write", "fe", -2],
            ["shortKey"],
            ["replace", [22, 10, 22]],
            ["replace", [7]],
            ["replace", []]
        ]),
        json!([
            null,
            null,
            null,
            null,
            [
                "02000000000000004d",
                "6403000000abcd0078563412",
                "abcd00",
                0x12345678,
                1
            ],
            ["02000000000000004d", "6401000000fefeffffff", "fe", -2, 1],
            [[10, 22], "ff", 1],
            [[7], "ff", 1],
            [[], "ff", 1]
        ]),
    );
    check(rows);
}

#[test]
fn story_item_identity_and_each_stored_field_affect_equality() {
    let mut rows = vec![];
    let item = json!([9, "aa", null, false, true]);
    let mut actions = vec![
        json!("storygaps"),
        json!("equal"),
        item.clone(),
        item.clone(),
    ];
    for (i, field) in [
        json!(10),
        json!("bb"),
        json!(1700),
        json!(true),
        json!(false),
    ]
    .into_iter()
    .enumerate()
    {
        let mut other = item.clone();
        other[i] = field;
        actions.push(other);
    }
    step(
        &mut rows,
        "SG03",
        Value::Array(actions),
        json!([true, true, false, false, false, false, false]),
    );
    check(rows);
}

#[test]
fn held_story_refresh_matches_fresh_views_after_external_commits() {
    let mut rows = vec![];
    let a = json!([9, "aa", 110, false, false]);
    let b = json!([9, "aa", 110, true, false]);
    let c = json!([9, "aa", 110, true, true]);
    let mut expected = vec![json!([[], null, []])];
    for (changed, snapshot) in [
        (true, json!([[a], "aa", [16, 41]])),
        (false, json!([[a], "aa", [16, 41]])),
        (false, json!([[a], "aa", [16, 41]])),
        (true, json!([[b], "aa", [16, 41]])),
        (true, json!([[c], "aa", [16, 41]])),
        (true, json!([[c], "bb", [16, 41]])),
        (true, json!([[c], "bb", [29]])),
        (true, json!([[], "bb", []])),
    ] {
        expected.push(json!([changed, snapshot, snapshot]));
    }
    step(
        &mut rows,
        "SG04",
        json!([
            "storygaps",
            "external",
            [["items", [a]], ["group", 1, [41, 16]]],
            [["story", 8, "99"], ["group", 0, [77]]],
            [["items", [a]], ["group", 1, [16, 41]]],
            [["items", [b]]],
            [["items", [c]]],
            [["story", 9, "bb"]],
            [["group", 1, [29]]],
            [["items", []], ["group", 1, []]]
        ]),
        Value::Array(expected),
    );
    check(rows);
}
