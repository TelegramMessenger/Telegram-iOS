use serde_json::{json, Value};

const APP_CONFIG: u32 = 0xdd18782e;
const NOT_MODIFIED: u32 = 0x7cde641d;
const OBJECT: u32 = 0x99c1d49d;
const PAIR: u32 = 0xc0de1bd9;
const NUMBER: u32 = 0x2be0dfa4;
const NULL: u32 = 0x3f6d7b68;
const VECTOR: u32 = 0x1cb5c415;

fn run(steps: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    let inputs = [json!({ "steps": steps })];
    crate::common::batch("linked-viewing_sync_switch", &inputs)
        .pop()
        .unwrap()
        .as_array()
        .unwrap()
        .clone()
}

fn check(cases: Vec<(Value, Value)>) {
    let (steps, expected): (Vec<_>, Vec<_>) = cases.into_iter().unzip();
    let actual = run(steps.clone());
    assert_eq!(actual.len(), expected.len());
    for ((step, expected), actual) in steps.iter().zip(expected).zip(actual) {
        assert_eq!(actual, expected, "{step}");
    }
}

fn words(values: &[u32]) -> Vec<u8> {
    values.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn number(value: f64) -> Value {
    json!({"type":"number","value":value})
}

fn string(value: &str) -> Value {
    json!({"type":"string","value":value})
}

fn kind(value: &str) -> Value {
    json!({"type":value})
}

#[test]
fn path_names_and_overrides_keep_the_exact_stored_form() {
    let decode = |text: &str| json!({"op":"decodeSettings","json":text});
    let decoded = |used: Value, variant: Value, over: Value, encoded: &str| json!({"use":used,"variant":variant,"override":over,"encoded":encoded});
    let with = |value: Value| json!({"op":"withOverride","value":value});
    check(vec![
        (json!({"op":"pathName","raw":0}), json!("old")),
        (json!({"op":"pathName","raw":1}), json!("core")),
        (json!({"op":"pathName","raw":2}), json!("one")),
        (json!({"op":"pathName","raw":3}), Value::Null),
        (json!({"op":"defaultSettings"}), json!("{}")),
        (
            decode("{}"),
            decoded(Value::Null, Value::Null, Value::Null, "{}"),
        ),
        (
            decode(r#"{"useLeanSyncCore":true}"#),
            decoded(
                json!(true),
                Value::Null,
                json!(1),
                r#"{"useLeanSyncCore":true}"#,
            ),
        ),
        (
            decode(r#"{"useLeanSyncCore":false}"#),
            decoded(
                json!(false),
                Value::Null,
                json!(0),
                r#"{"useLeanSyncCore":false}"#,
            ),
        ),
        (
            decode(r#"{"useLeanSyncCore":true,"variant":2}"#),
            decoded(
                json!(true),
                json!(2),
                json!(2),
                r#"{"useLeanSyncCore":true,"variant":2}"#,
            ),
        ),
        (
            decode(r#"{"variant":2}"#),
            decoded(Value::Null, json!(2), json!(2), r#"{"variant":2}"#),
        ),
        (
            decode(r#"{"useLeanSyncCore":false,"variant":1}"#),
            decoded(
                json!(false),
                json!(1),
                json!(0),
                r#"{"useLeanSyncCore":false}"#,
            ),
        ),
        (decode(r#"{"useLeanSyncCore":"yes"}"#), json!("undecodable")),
        (with(Value::Null), json!({"encoded":"{}","override":null})),
        (
            with(json!(0)),
            json!({"encoded":r#"{"useLeanSyncCore":false}"#,"override":0}),
        ),
        (
            with(json!(1)),
            json!({"encoded":r#"{"useLeanSyncCore":true}"#,"override":1}),
        ),
        (
            with(json!(2)),
            json!({"encoded":r#"{"useLeanSyncCore":true,"variant":2}"#,"override":2}),
        ),
    ]);
}

#[test]
fn server_keys_prefer_own_then_login_then_newest_and_drop_logged_out_accounts() {
    let lookup = |id: i64| json!({"op":"lookup","id":id});
    let decode = |text: &str| json!({"op":"decodeKeys","json":text});
    let login7 = r#""login":{"accountId":7,"enabled":true,"variant":2}"#;
    check(vec![
        (lookup(5), json!([null, null])),
        (
            json!({"op":"withLogin","id":7,"variant":2}),
            json!(format!(r#"{{"keys":[],{login7}}}"#)),
        ),
        (lookup(7), json!([true, 2])),
        (lookup(9), json!([true, 2])),
        (
            json!({"op":"with","id":9,"variant":1,"accounts":[9]}),
            json!(format!(
                r#"{{"keys":[{{"accountId":9,"enabled":true}}],{login7}}}"#
            )),
        ),
        (lookup(9), json!([true, 1])),
        (lookup(7), json!([true, 2])),
        (lookup(11), json!([true, 1])),
        (
            json!({"op":"withEnabled","id":7,"enabled":false,"accounts":[9,7]}),
            json!(r#"{"keys":[{"accountId":9,"enabled":true},{"accountId":7,"enabled":false}]}"#),
        ),
        (lookup(7), json!([false, 0])),
        (lookup(11), json!([false, 0])),
        (
            json!({"op":"with","id":9,"variant":0,"accounts":[9,7]}),
            json!(r#"{"keys":[{"accountId":7,"enabled":false},{"accountId":9,"enabled":false}]}"#),
        ),
        (
            json!({"op":"with","id":13,"variant":1,"accounts":[9,7]}),
            json!(r#"{"keys":[{"accountId":7,"enabled":false},{"accountId":9,"enabled":false}]}"#),
        ),
        (
            json!({"op":"keeping","accounts":[9]}),
            json!(r#"{"keys":[{"accountId":9,"enabled":false}]}"#),
        ),
        (
            json!({"op":"keeping","accounts":[100]}),
            json!(r#"{"keys":[{"accountId":7,"enabled":false},{"accountId":9,"enabled":false}]}"#),
        ),
        (
            json!({"op":"with","id":9,"variant":2,"accounts":[9]}),
            json!(r#"{"keys":[{"accountId":9,"enabled":true,"variant":2}]}"#),
        ),
        (
            json!({"op":"withLoginEnabled","id":3,"enabled":false}),
            json!(
                r#"{"keys":[{"accountId":9,"enabled":true,"variant":2}],"login":{"accountId":3,"enabled":false}}"#
            ),
        ),
        (lookup(3), json!([false, 0])),
        (decode("{}"), json!(r#"{"keys":[]}"#)),
        (
            decode(r#"{"keys":[{"accountId":1,"enabled":false,"variant":2}]}"#),
            json!(r#"{"keys":[{"accountId":1,"enabled":false,"variant":2}]}"#),
        ),
        (lookup(1), json!([true, 2])),
        (
            decode(r#"{"keys":[{"accountId":1,"enabled":true,"variant":1}]}"#),
            json!(r#"{"keys":[{"accountId":1,"enabled":true}]}"#),
        ),
        (lookup(1), json!([true, 1])),
        (
            decode(r#"{"keys":[{"accountId":1}]}"#),
            json!("undecodable"),
        ),
    ]);
}

#[test]
fn server_configuration_values_select_the_path_and_the_boolean_reading() {
    let step = |configuration: Value| json!({"op":"configuration","configuration":configuration});
    let read = |enabled: bool, path: i32| json!({"enabled":enabled,"path":path});
    let mut cases = vec![(step(Value::Null), read(false, 0))];
    for (configuration, enabled, path) in [
        (kind("absent"), false, 0),
        (kind("scalar"), false, 0),
        (number(0.0), false, 0),
        (number(1.0), true, 1),
        (number(2.0), true, 2),
        (number(3.0), true, 1),
        (number(0.5), true, 1),
        (string("2"), false, 2),
        (string("1"), true, 1),
        (string("TRUE"), true, 1),
        (string("Yes"), true, 1),
        (string("no"), false, 0),
        (json!({"type":"bool","value":true}), true, 1),
        (json!({"type":"bool","value":false}), false, 0),
        (kind("null"), false, 0),
        (kind("array"), false, 0),
        (kind("object"), false, 0),
    ] {
        cases.push((step(configuration), read(enabled, path)));
    }
    check(cases);
}

#[test]
fn override_beats_key_and_last_key_counts_only_without_a_configuration() {
    let step = |configuration: Value, settings: Value, last: Value| json!({"op":"resolve","configuration":configuration,"settings":settings,"last":last});
    let read = |used: bool, path: i32| json!({"use":used,"path":path});
    check(vec![
        (step(number(1.0), Value::Null, Value::Null), read(true, 1)),
        (
            step(number(2.0), json!(r#"{"useLeanSyncCore":false}"#), json!(1)),
            read(false, 0),
        ),
        (
            step(number(0.0), json!(r#"{"useLeanSyncCore":true}"#), json!(0)),
            read(true, 1),
        ),
        (step(Value::Null, Value::Null, json!(2)), read(true, 2)),
        (step(Value::Null, json!("{}"), json!(0)), read(false, 0)),
        (step(Value::Null, Value::Null, Value::Null), read(false, 0)),
        (step(kind("absent"), Value::Null, json!(2)), read(false, 0)),
        (
            step(Value::Null, json!(r#"{"variant":2}"#), json!(0)),
            read(false, 2),
        ),
    ]);
}

#[test]
fn account_manager_keeps_override_and_live_keys_for_the_next_opening() {
    let record = |id: i64, out: bool| (json!({"op":"record","id":id,"loggedOut":out}), Value::Null);
    let stored =
        |configuration: Value, id: i64, used: bool, path: i32, settings: Value, keys: Value| {
            (
                json!({"op":"stored","configuration":configuration,"id":id}),
                json!({"use":used,"path":path,"settings":settings,"keys":keys}),
            )
        };
    let one5 = r#"{"accountId":5,"enabled":true,"variant":2}"#;
    let off6 = r#"{"accountId":6,"enabled":false}"#;
    let login = |enabled: bool| format!(r#""login":{{"accountId":42,"enabled":{enabled}}}"#);
    let both = format!(r#"{{"keys":[{one5},{off6}]}}"#);
    let with_login = format!(r#"{{"keys":[{one5},{off6}],{}}}"#, login(false));
    let only6 = format!(r#"{{"keys":[{off6}],{}}}"#, login(false));
    check(vec![
        record(5, false),
        record(6, false),
        record(7, true),
        stored(Value::Null, 5, false, 0, Value::Null, Value::Null),
        stored(number(2.0), 5, true, 2, Value::Null, Value::Null),
        (
            json!({"op":"updateSettings","value":2}),
            json!(["{}", r#"{"useLeanSyncCore":true,"variant":2}"#]),
        ),
        stored(
            number(0.0),
            5,
            true,
            2,
            json!(r#"{"useLeanSyncCore":true,"variant":2}"#),
            Value::Null,
        ),
        (
            json!({"op":"updateSettings","value":null}),
            json!([r#"{"useLeanSyncCore":true,"variant":2}"#, "{}"]),
        ),
        (
            json!({"op":"serverKey","id":5,"variant":2}),
            json!(format!(r#"{{"keys":[{one5}]}}"#)),
        ),
        (
            json!({"op":"serverEnabled","id":6,"enabled":false}),
            json!(both),
        ),
        (json!({"op":"serverKey","id":7,"variant":1}), json!(both)),
        (
            json!({"op":"loginKey","id":42,"variant":1}),
            json!(format!(r#"{{"keys":[{one5},{off6}],{}}}"#, login(true))),
        ),
        (
            json!({"op":"loginEnabled","id":42,"enabled":false}),
            json!(with_login),
        ),
        (
            json!({"op":"loginEnabled","id":42,"enabled":false}),
            json!(with_login),
        ),
        stored(Value::Null, 6, false, 0, json!("{}"), json!(with_login)),
        stored(Value::Null, 5, true, 2, json!("{}"), json!(with_login)),
        stored(number(1.0), 5, true, 1, json!("{}"), json!(with_login)),
        stored(Value::Null, 42, false, 0, json!("{}"), json!(with_login)),
        stored(Value::Null, 99, false, 0, json!("{}"), json!(with_login)),
        record(5, true),
        stored(Value::Null, 5, false, 0, json!("{}"), json!(only6)),
        record(6, true),
        stored(Value::Null, 5, true, 2, json!("{}"), json!(with_login)),
    ]);
}

#[test]
fn login_key_fetch_records_only_an_answered_configuration() {
    let request = words(&[0x61e3f854, 0]);
    let fetch = |id: i64, reply: Vec<u8>| json!({"op":"fetchLoginKey","id":id,"reply":reply});
    let done = |keys: Value| json!({"done":true,"keys":keys,"request":request});
    let config = |value: Vec<u8>| [words(&[APP_CONFIG, 5]), value].concat();
    let key = b"ios_lean_sync_core";
    let mut text = vec![key.len() as u8];
    text.extend_from_slice(key);
    text.resize(text.len().next_multiple_of(4), 0);
    let object = [
        words(&[OBJECT, VECTOR, 1, PAIR]),
        text,
        words(&[NUMBER]),
        2.0f64.to_le_bytes().to_vec(),
    ]
    .concat();
    check(vec![
        (
            json!({"op":"fetchLoginKey","id":8,"error":"CONFIG_UNAVAILABLE"}),
            done(Value::Null),
        ),
        (fetch(8, words(&[NOT_MODIFIED])), done(Value::Null)),
        (fetch(8, config(words(&[NULL]))), done(Value::Null)),
        (
            fetch(8, config(words(&[OBJECT, VECTOR, 0]))),
            done(json!(
                r#"{"keys":[],"login":{"accountId":8,"enabled":false}}"#
            )),
        ),
        (
            fetch(12, config(object)),
            done(json!(
                r#"{"keys":[],"login":{"accountId":12,"enabled":true,"variant":2}}"#
            )),
        ),
    ]);
}

#[test]
fn launch_environment_overrides_the_path_only_on_the_simulator() {
    let environment = |value: Value| (json!({"op":"environment","value":value}), Value::Null);
    let stored = |path: i32| {
        (
            json!({"op":"stored","configuration":number(1.0),"id":5}),
            json!({"use":true,"path":path,"settings":null,"keys":null}),
        )
    };
    let simulator = super::reference_platform() == "ios";
    check(vec![
        environment(json!("2")),
        stored(if simulator { 2 } else { 1 }),
        environment(json!("0")),
        stored(if simulator { 0 } else { 1 }),
        environment(json!("9")),
        stored(1),
        environment(Value::Null),
        stored(1),
    ]);
}
