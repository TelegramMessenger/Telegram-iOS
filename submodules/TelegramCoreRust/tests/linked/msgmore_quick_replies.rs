use serde_json::{json, Value};

type Bytes = Vec<u8>;
const VECTOR: u32 = 0x1cb5c415;
const LOCAL: i32 = 6;
const CLOUD: i32 = 5;

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn longs(values: &[i64]) -> Bytes {
    let mut data = words(&[VECTOR, values.len() as u32]);
    data.extend(values.iter().flat_map(|x| x.to_le_bytes()));
    data
}
fn string(value: &str) -> Bytes {
    assert!(value.len() < 254);
    let mut data = vec![value.len() as u8];
    data.extend_from_slice(value.as_bytes());
    data.resize((data.len() + 3) & !3, 0);
    data
}
fn parse(kind: &str, bytes: Bytes) -> Value {
    json!({"type": kind, "bytes": bytes})
}
fn run(input: Value) -> Value {
    super::require_linked_backend();
    let mut full = json!({"parse": [], "store": [], "messages": [], "bots": [], "sent": [], "equal": [], "lists": []});
    for (key, value) in input.as_object().unwrap() {
        full[key] = value.clone();
    }
    crate::common::batch("linked-msgmore_quick_replies", &[full]).remove(0)
}

#[test]
fn server_business_settings_map_every_flag_schedule_and_missing_sticker() {
    let all = words(&[0x21108ff7, 0b11_1111]);
    let actual = run(json!({"parse": [
        parse("recipients", [all, longs(&[32, 31])].concat()),
        parse("recipients", words(&[0x21108ff7, 0])),
        parse("recipients", words(&[0x21108ff7, 0b1010])),
        parse("botRecipients", [words(&[0xb88cf373, 0b110_0101]), longs(&[]), longs(&[]), longs(&[])].concat()),
        parse("botRecipients", [words(&[0xb88cf373, 0b101_1010]), longs(&[41]), longs(&[43, 42])].concat()),
        parse("botRecipients", words(&[0xb88cf373, 0])),
        parse("rights", words(&[0xa0624cf7, 0])),
        parse("rights", words(&[0xa0624cf7, 0x3fff])),
        parse("rights", words(&[0xa0624cf7, 0x1555])),
        parse("rights", words(&[0xa0624cf7, 0x2aaa])),
        parse("away", words(&[0xef156a5c, 1, 7, 0xc9b9e2b9, 0x21108ff7, 1])),
        parse("away", words(&[0xef156a5c, 0, 8, 0xc3f2f501, 0x21108ff7, 2])),
        parse("away", words(&[0xef156a5c, 0, 9, 0xcc4d9ecc, 100, 200, 0x21108ff7, 4])),
        parse("greeting", words(&[0xe519abab, 5, 0x21108ff7, 8, 14])),
        parse("intro", [words(&[0x5a0a066d, 0]), string("Hi"), string("There")].concat()),
        parse("intro", [words(&[0x5a0a066d, 1]), string(""), string("x"), words(&[0x36f8c871, 9, 0])].concat()),
    ]}));
    assert_eq!(
        actual["parsed"],
        json!([
            [15, [31, 32], [], true],
            [0, [], [], false],
            [10, [], [], false],
            [5, [], [], true],
            [10, [41], [42, 43], false],
            [0, [], [], false],
            0,
            16383,
            0x1555,
            0x2aaa,
            [7, [1, [], [], false], ["always"], true],
            [8, [2, [], [], false], ["outside"], false],
            [9, [4, [], [], false], ["custom", 100, 200], false],
            [5, [8, [], [], false], 14],
            ["Hi", "There", false],
            ["", "x", false],
        ])
    );
}

#[test]
fn stored_business_settings_keep_their_keys_and_default_missing_or_unknown_values() {
    let recipients = json!({"categories": 3, "add": [32, 31], "skip": null, "exclude": true});
    let actual = run(json!({"store": [
        {"type": "schedule", "discriminator": 0},
        {"type": "schedule", "discriminator": 1, "begin": 5, "end": 6},
        {"type": "schedule", "discriminator": 2, "begin": 5, "end": 6},
        {"type": "schedule", "discriminator": 7},
        {"type": "away", "id": 4, "recipients": recipients},
        {"type": "away", "id": 4, "recipients": {"categories": 0, "add": [], "skip": [42, 41], "exclude": false}, "offline": true},
        {"type": "greeting", "id": 6, "recipients": recipients, "days": 30},
    ]}));
    assert_eq!(
        actual["stored"],
        json!([
            [["always"], [0, null, null]],
            [["outside"], [1, null, null]],
            [["custom", 5, 6], [2, 5, 6]],
            [["always"], [0, null, null]],
            [false, 4, [3, [31, 32], [], true], 1, false],
            [true, 4, [0, [], [41, 42], false], 1, true],
            [30, 6, [3, [31, 32], [], true], 30],
        ])
    );
}

fn changed(base: &Value, key: &str, value: Value) -> Value {
    let mut result = base.clone();
    result[key] = value;
    result
}

#[test]
fn business_settings_and_shortcut_rows_are_equal_only_when_every_field_matches() {
    let recipients = json!({"categories": 1, "add": [31], "skip": [], "exclude": false});
    let other = json!({"categories": 1, "add": [31], "skip": [32], "exclude": false});
    let item = json!({"type": "item", "id": 1, "name": "hi", "message": 1, "count": 2});
    let bases = [
        (
            json!({"type": "shortcut", "id": 1, "name": "hi"}),
            vec![("id", json!(2)), ("name", json!("ho"))],
        ),
        (
            json!({"type": "recipients", "recipients": recipients}),
            vec![
                (
                    "recipients",
                    json!({"categories": 2, "add": [31], "skip": [], "exclude": false}),
                ),
                (
                    "recipients",
                    json!({"categories": 1, "add": [33], "skip": [], "exclude": false}),
                ),
                ("recipients", other.clone()),
                (
                    "recipients",
                    json!({"categories": 1, "add": [31], "skip": [], "exclude": true}),
                ),
            ],
        ),
        (
            json!({"type": "greeting", "id": 1, "recipients": recipients, "days": 7}),
            vec![
                ("id", json!(2)),
                ("recipients", other.clone()),
                ("days", json!(8)),
            ],
        ),
        (
            json!({"type": "away", "id": 1, "recipients": recipients, "schedule": [2, 5, 6], "offline": false}),
            vec![
                ("id", json!(2)),
                ("recipients", other.clone()),
                ("schedule", json!([2, 5, 7])),
                ("schedule", json!([0])),
                ("offline", json!(true)),
            ],
        ),
        (
            json!({"type": "intro", "title": "t", "text": "x", "file": 9}),
            vec![
                ("title", json!("u")),
                ("text", json!("y")),
                ("file", json!(10)),
                ("file", json!(null)),
            ],
        ),
        (
            json!({"type": "bot", "id": 31, "recipients": recipients, "rights": 3, "device": "d", "date": 4, "location": "l"}),
            vec![
                ("id", json!(32)),
                ("recipients", other.clone()),
                ("rights", json!(1)),
                ("device", json!(null)),
                ("date", json!(5)),
                ("location", json!("m")),
            ],
        ),
        (
            item.clone(),
            vec![
                ("id", json!(null)),
                ("name", json!("ho")),
                ("message", json!(2)),
                ("count", json!(3)),
            ],
        ),
        (
            json!({"type": "list", "items": [item], "loading": false}),
            vec![("items", json!([])), ("loading", json!(true))],
        ),
    ];
    let mut pairs = Vec::new();
    let mut expected = Vec::new();
    for (base, changes) in &bases {
        pairs.push(json!([base, base]));
        expected.push(json!([true, true]));
        for (key, value) in changes {
            pairs.push(json!([base, changed(base, key, value.clone())]));
            expected.push(json!([false, true]));
        }
    }
    let actual = run(json!({
        "messages": [[LOCAL, 1, 1, 100, "hi", "one"], [LOCAL, 2, 1, 101, "hi", "two"]],
        "equal": pairs,
    }));
    assert_eq!(actual["equal"], json!(expected));
}

#[test]
fn pending_shortcuts_follow_server_ones_by_name_with_their_earliest_local_message() {
    let actual = run(json!({
        "shortcuts": [[1, "server"], [2, "empty"]],
        "messages": [
            [CLOUD, 10, 1, 50, null, "stored"],
            [LOCAL, 1, 1, 90, "server", "shadowed"],
            [LOCAL, 2, 100, 120, "zeta", "zeta later"],
            [LOCAL, 3, 100, 110, "zeta", "zeta first"],
            [LOCAL, 4, 101, 100, "alpha", "alpha only"],
            [LOCAL, 5, 102, 80, null, "unnamed"],
        ],
        "lists": [true, false],
    }));
    assert_eq!(
        actual["lists"],
        json!([
            [false, [[1, "server", CLOUD, 10, "stored", 1]]],
            [
                false,
                [
                    [1, "server", CLOUD, 10, "stored", 1],
                    [null, "alpha", LOCAL, 4, "alpha only", 1],
                    [null, "zeta", LOCAL, 3, "zeta first", 1],
                ]
            ],
        ])
    );
}

#[test]
fn a_sent_quick_reply_adds_its_shortcut_once_without_renaming_a_known_one() {
    let actual = run(json!({"sent": [["first", 9], ["renamed", 9], ["second", 3], ["first", 4]]}));
    assert_eq!(
        actual["sent"],
        json!([
            [[9, "first"]],
            [[9, "first"]],
            [[9, "first"], [3, "second"]],
            [[9, "first"], [3, "second"], [4, "first"]],
        ])
    );
}

#[test]
fn connection_metadata_is_kept_only_for_the_same_bot_sent_without_its_own() {
    let actual = run(json!({
        "updates": words(&[0x74ae4240, VECTOR, 0, VECTOR, 0, VECTOR, 0, 7200, 0]),
        "bots": [
            [31, null, null, null],
            [31, "phone", 100, "Dubai"],
            [31, null, null, null],
            [31, null, 200, null],
            [32, null, null, null],
        ],
    }));
    assert_eq!(
        actual["bots"],
        json!([
            [true, 31, null, null, null],
            [true, 31, "phone", 100, "Dubai"],
            [true, 31, "phone", 100, "Dubai"],
            [true, 31, null, 200, null],
            [true, 32, null, null, null],
        ])
    );
}
