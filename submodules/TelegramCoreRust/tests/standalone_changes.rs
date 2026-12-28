mod common;

use serde_json::{json, Value};

fn assert_records(suite: &str, fixtures: &str) {
    let records = fixtures
        .lines()
        .map(|line| serde_json::from_str::<Value>(line).unwrap())
        .collect::<Vec<_>>();
    assert!(!records.is_empty(), "{suite}");
    let inputs = records
        .iter()
        .map(|record| record["input"].clone())
        .collect::<Vec<_>>();
    for (record, actual) in records.iter().zip(common::batch(suite, &inputs)) {
        assert_eq!(actual, record["expected"], "{}", record["id"]);
    }
}

#[test]
fn entity_wire_records_match_the_swift_extractions() {
    assert_records(
        "entity-wire",
        include_str!("../Replay/entity-wire/cases.jsonl"),
    );
}

#[test]
fn archive_recovery_records_match_the_swift_extractions() {
    assert_records(
        "archive-recovery",
        include_str!("../Replay/archive-recovery/cases.jsonl"),
    );
}

#[test]
fn wire_range_clamps_each_component_before_combining_the_endpoints() {
    let maximum = i32::MAX;
    let minimum = i32::MIN;
    let inputs = [
        (minimum, minimum),
        (minimum, maximum),
        (maximum, maximum),
        (maximum - 3, 2),
        (maximum - 3, 3),
        (maximum - 3, 4),
    ]
    .map(|(offset, length)| json!({"op":"wire-range", "offset":offset, "length":length}));

    assert_eq!(
        common::batch("entity-wire", &inputs),
        [
            json!([0, 0]),
            json!([0, maximum]),
            json!([maximum, maximum]),
            json!([maximum - 3, maximum - 1]),
            json!([maximum - 3, maximum]),
            json!([maximum - 3, maximum]),
        ],
    );
}

#[test]
fn secret_message_entity_layers_keep_payloads_and_order_when_clamping_ranges() {
    let maximum = i32::MAX;
    let operations = ["secret-46", "secret-73", "secret-101", "secret-144"];
    let inputs = operations.map(|op| {
        json!({"op": op, "entities": [
            {"kind":"pre", "offset":maximum - 3, "length":10, "string":"swift"},
            {"kind":"unknown", "offset":maximum, "length":1},
            {"kind":"text-url", "offset":-10, "length":4, "string":"https://example.org"},
            {"kind":"italic", "offset":9, "length":-5}
        ]})
    });
    let expected = json!([
        {"_rawValue":9, "start":maximum - 3, "end":maximum, "language":"swift"},
        {"_rawValue":10, "start":0, "end":4, "url":"https://example.org"},
        {"_rawValue":7, "start":9, "end":9}
    ]);

    for (operation, actual) in operations
        .into_iter()
        .zip(common::batch("entity-wire", &inputs))
    {
        assert_eq!(actual, expected, "{operation}");
    }
}

#[test]
fn stored_bounds_preserve_a_negative_start_even_with_a_reversed_end() {
    let actual = common::invoke(
        "entity-wire",
        json!({"op":"postbox", "fields":{"_rawValue":7, "start":-13, "end":i32::MIN}}),
    );

    assert_eq!(actual, json!({"_rawValue":7, "start":-13, "end":-13}));
}

#[test]
fn group_call_keeps_int32_limits_and_drops_larger_numbers_in_both_representations() {
    let maximum = i32::MAX;
    let minimum = i32::MIN;
    let above = i64::from(maximum) + 1;
    let below = i64::from(minimum) - 1;
    let actual = common::invoke(
        "entity-wire",
        json!({"op":"group-call", "payload":{
            "_":"groupCallMessage", "random_id":"-9007199254740993",
            "message":{"_":"textWithEntities", "text":"hello", "entities":[
                {"_":"messageEntityItalic", "offset":above, "length":2},
                {"_":"messageEntityCode", "offset":2, "length":below},
                {"_":"messageEntityMention", "offset":above.to_string(), "length":"2"},
                {"_":"messageEntityCode", "offset":"2", "length":below.to_string()},
                {"_":"messageEntityBold", "offset":maximum, "length":minimum.to_string()},
                {"_":"messageEntitySpoiler", "offset":minimum.to_string(), "length":maximum}
            ]}
        }}),
    );

    assert_eq!(
        actual,
        json!({"randomId":"-9007199254740993", "text":"hello", "entities":[
            {"_rawValue":6, "start":maximum, "end":maximum},
            {"_rawValue":17, "start":0, "end":maximum}
        ]}),
    );
}

#[test]
fn folder_recovery_uses_the_server_error_class_for_retry_and_fallback() {
    let inputs =
        [-501, -500, 499, 500, 599, 600].map(|code| json!({"op":"folder-result", "code":code}));
    let result = common::batch("archive-recovery", &inputs);
    for (actual, retry, code) in [
        (&result[0], false, -501),
        (&result[1], true, -500),
        (&result[2], false, 499),
        (&result[3], true, 500),
        (&result[4], true, 599),
        (&result[5], false, 600),
    ] {
        let values = if retry { json!([null]) } else { json!([]) };
        let error = if retry { Value::Null } else { json!(code) };
        assert_eq!(
            *actual,
            json!({"values":values, "error":error, "events":[
                {"retry":retry, "delayIncrement":0.2, "maxDelay":5, "maxRetries":2}
            ]}),
            "RPC {code}",
        );
    }
}

#[test]
fn recovered_archive_does_not_preempt_the_active_root_hole() {
    let actual = common::invoke(
        "archive-recovery",
        json!({"op":"holes", "steps":[
            {"archive":"waiting", "visible":[1, 0]},
            {"archive":"answers", "visible":[1, 0]},
            {"archive":"answers", "visible":[]},
            {"archive":"answers", "visible":[0]},
            {"archive":"no", "visible":[]}
        ]}),
    );

    assert_eq!(
        actual,
        json!([
            {"entries":[0], "added":[0], "removed":0},
            {"entries":[1, 0], "added":[], "removed":0},
            {"entries":[1], "added":[1], "removed":1},
            {"entries":[0, 1], "added":[0], "removed":1},
            {"entries":[], "added":[], "removed":1}
        ]),
    );
}
