use serde_json::{json, Value};

fn observe(input: Value) -> Value {
    super::require_linked_backend();
    crate::common::batch("linked-acct_legacy", &[input])[0].clone()
}

fn migrate(steps: Vec<(Value, Value)>) {
    let (inputs, expected): (Vec<_>, Vec<_>) = steps.into_iter().unzip();
    let observed = observe(json!({"scenario":"migration","steps":inputs}));
    let observed = observed.as_array().expect("step list").clone();
    for (index, (actual, wanted)) in observed.iter().zip(&expected).enumerate() {
        assert_eq!(actual, wanted, "step {index}: {}", inputs[index]);
    }
    assert_eq!(observed.len(), expected.len());
}

fn done(step: Value) -> (Value, Value) {
    (step, Value::Null)
}

fn sort_order(order: i64) -> Value {
    json!(["sortOrder", order])
}

fn logged_out() -> Value {
    json!(["loggedOut"])
}

fn stored_order(order: i64) -> Value {
    json!({"sortOrder":{"order":order}})
}

fn stored_logged_out() -> Value {
    json!({"loggedOut":{}})
}

#[test]
fn a_missing_state_file_is_rebuilt_from_the_database_tables() {
    let migrated = json!({
        "prepared":[false],
        "records":[[11,[sort_order(2)]],[22,[logged_out(), sort_order(1)]]],
        "current":[22,[logged_out(), sort_order(1)]],
        "auth":[33,[sort_order(7)]],
        "challenge":["numeric","1234"],
        "file":{
            "records":[
                {"id":"11","attributes":[stored_order(2)]},
                {"id":"22","attributes":[stored_logged_out(), stored_order(1)]}
            ],
            "currentRecordId":"22",
            "currentAuthRecord":{"id":{"rawValue":33},"attributes":[stored_order(7)]},
            "accessChallengeData":{"numericalPassword":"1234"}
        }
    });
    let mut reopened = migrated.clone();
    reopened["prepared"] = json!([false]);
    migrate(vec![
        done(json!({
            "op":"seed",
            "records":[[11,[sort_order(2)]],[22,[logged_out(), sort_order(1)]]],
            "foreign":44,
            "current":22,
            "auth":[33,[sort_order(7)]],
            "challenge":["numeric","1234"]
        })),
        (json!({"op":"open"}), migrated),
        done(json!({"op":"seed","records":[[55,[sort_order(3)]]],"current":55,"auth":null})),
        (json!({"op":"open"}), reopened),
    ]);
}

#[test]
fn a_rebuild_after_losing_the_file_follows_the_tables_not_the_old_file() {
    migrate(vec![
        done(
            json!({"op":"seed","records":[[11,[sort_order(2)]]],"current":11,"challenge":["none"]}),
        ),
        (
            json!({"op":"open"}),
            json!({
                "prepared":[false],
                "records":[[11,[sort_order(2)]]],
                "current":[11,[sort_order(2)]],
                "auth":null,
                "challenge":["none"],
                "file":{
                    "records":[{"id":"11","attributes":[stored_order(2)]}],
                    "currentRecordId":"11",
                    "accessChallengeData":{}
                }
            }),
        ),
        done(json!({"op":"forget"})),
        done(json!({"op":"seed","records":[[55,[sort_order(3)]]],"auth":[66,[]]})),
        done(json!({"op":"seed","auth":null,"challengeVersion":9})),
        (
            json!({"op":"open"}),
            json!({
                "prepared":[false],
                "records":[[11,[sort_order(2)]],[55,[sort_order(3)]]],
                "current":[11,[sort_order(2)]],
                "auth":null,
                "challenge":["secured","invalid","alphanumeric"],
                "file":{
                    "records":[
                        {"id":"11","attributes":[stored_order(2)]},
                        {"id":"55","attributes":[stored_order(3)]}
                    ],
                    "currentRecordId":"11",
                    "accessChallengeData":{"secured":{"id":"invalid","kind":"alphanumeric"}}
                }
            }),
        ),
    ]);
}

#[test]
fn a_passcode_reports_its_lock_identity_and_kind() {
    assert_eq!(
        observe(json!({"scenario":"kinds","values":[
            ["none"],
            ["numeric","1234"],
            ["numeric","123456"],
            ["numeric","12345"],
            ["text","secret"],
            ["secured","abc","digits6"]
        ]})),
        json!([
            [false, null, null],
            [true, "legacy-numerical:4", "digits4"],
            [true, "legacy-numerical:6", "digits6"],
            [true, "legacy-numerical:5", "digits4"],
            [true, "legacy-alphanumeric:6", "alphanumeric"],
            [true, "credential:abc:digits6", "digits6"]
        ])
    );
}

#[test]
fn manager_resources_are_stored_moved_and_read_from_its_media_box() {
    let steps = vec![
        (
            json!({"op":"identifier","id":1}),
            json!("telegram-local-file-1"),
        ),
        (json!({"op":"status","id":1}), json!(["remote", 0])),
        (json!({"op":"paths","id":1}), json!([null, null, true])),
        (json!({"op":"data","id":1}), json!([0, false, null])),
        (json!({"op":"fetch","id":1,"completes":false}), json!(false)),
        (json!({"op":"store","id":2,"bytes":[1,2,3]}), json!(null)),
        (json!({"op":"status","id":2}), json!(["local"])),
        (
            json!({"op":"paths","id":2}),
            json!([[1, 2, 3], [1, 2, 3], true]),
        ),
        (json!({"op":"data","id":2}), json!([3, true, [1, 2, 3]])),
        (json!({"op":"fetch","id":2,"completes":true}), json!(true)),
        (json!({"op":"move","id":2,"to":3}), json!(null)),
        (
            json!({"op":"paths","id":3}),
            json!([[1, 2, 3], [1, 2, 3], true]),
        ),
    ];
    let (inputs, expected): (Vec<_>, Vec<_>) = steps.into_iter().unzip();
    let observed = observe(json!({"scenario":"resources","steps":inputs}));
    assert_eq!(observed, json!(expected));
}
