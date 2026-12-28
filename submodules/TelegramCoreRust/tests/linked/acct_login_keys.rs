use serde_json::{json, Value};

fn run(steps: Vec<(Value, Value)>) {
    super::require_linked_backend();
    let (inputs, expected): (Vec<_>, Vec<_>) = steps.into_iter().unzip();
    let observed = crate::common::batch("linked-acct_login_keys", &[json!({"steps":inputs})]);
    let observed = observed[0].as_array().expect("step list").clone();
    for (index, (actual, wanted)) in observed.iter().zip(&expected).enumerate() {
        assert_eq!(actual, wanted, "step {index}: {}", inputs[index]);
    }
    assert_eq!(observed.len(), expected.len());
}

fn done(step: Value) -> (Value, Value) {
    (step, Value::Null)
}
fn close() -> (Value, Value) {
    done(json!({"op":"close"}))
}
fn tx(ops: Vec<(Value, Value)>) -> (Value, Value) {
    let (inputs, outputs): (Vec<_>, Vec<_>) = ops.into_iter().unzip();
    (json!({"op":"tx","ops":inputs}), json!(outputs))
}

fn backup_input() -> Value {
    json!({"dc":2,"peer":77,"key":[1,2],"keyId":-5,"notifId":[3],"notifKey":[4],"extra":[[4,9,[8]]]})
}
fn backup(form: &str, opened: bool) -> Value {
    let data = if opened { backup_input() } else { Value::Null };
    json!([5, [["backup", data, form, [2, 77, -5]]], null])
}
fn stored(records: Value) -> (Value, Value) {
    (
        json!({"op":"stored"}),
        json!({"records":records,"ascending":true,"current":null}),
    )
}
fn sealed_open(cipher: Value) -> (Value, Value) {
    done(json!({"op":"open","cipher":cipher}))
}
fn seal(value: bool, records: i32, kept: i32, tokens: bool) -> (Value, Value) {
    (
        json!({"op":"seal","value":value}),
        json!([records, kept, tokens]),
    )
}
fn add_backup() -> (Value, Value) {
    tx(vec![(
        json!({"op":"set","id":5,"attributes":[["backup",backup_input()]]}),
        json!(null),
    )])
}
fn set_tokens() -> (Value, Value) {
    tx(vec![(
        json!({"op":"setTokens","value":[[1,2,3]]}),
        json!(null),
    )])
}
fn tokens_file(sealed: bool) -> (Value, Value) {
    let plain = br#"["AQID"]"#;
    let content = if sealed {
        let mut bytes = vec![0xEEu8];
        bytes.extend(plain.iter().map(|byte| byte ^ 0x5A));
        json!(bytes)
    } else {
        json!(["AQID"])
    };
    (json!({"op":"read","file":"login-tokens"}), content)
}
fn read_tokens(values: Value) -> (Value, Value) {
    tx(vec![(json!({"op":"tokens"}), values)])
}

#[test]
fn sealing_rewrites_each_backup_copy_and_the_login_tokens_exactly_once() {
    run(vec![
        sealed_open(json!("xor")),
        add_backup(),
        seal(true, 1, 0, false),
        stored(json!([backup("sealed", false)])),
        close(),
        sealed_open(json!("xor")),
        seal(true, 0, 0, false),
        set_tokens(),
        tokens_file(true),
        read_tokens(json!([[1, 2, 3]])),
        seal(false, 1, 0, true),
        tokens_file(false),
        seal(false, 0, 0, false),
        seal(true, 1, 0, true),
        tokens_file(true),
        close(),
        sealed_open(json!(null)),
        read_tokens(json!([])),
        seal(false, 0, 1, false),
        seal(true, 0, 1, false),
        tokens_file(true),
    ]);
}

#[test]
fn copies_that_cannot_be_opened_or_sealed_are_kept_in_their_previous_form() {
    let rewrite = |cipher: &str| {
        vec![
            close(),
            sealed_open(json!(cipher)),
            seal(true, 0, 0, false),
            tokens_file(false),
            set_tokens(),
            tokens_file(false),
        ]
    };
    let mut steps = vec![sealed_open(json!("xor")), add_backup(), set_tokens()];
    steps.push(tokens_file(false));
    steps.extend(rewrite("failSeal"));
    steps.extend(rewrite("badSeal"));
    steps.extend([
        close(),
        sealed_open(json!(null)),
        seal(true, 0, 0, false),
        tokens_file(false),
        tx(vec![(
            json!({"op":"set","id":5,"attributes":[["backup",null]]}),
            json!(null),
        )]),
        seal(true, 0, 0, false),
        close(),
        done(json!({"op":"write","file":"atomic-state",
            "utf8":r#"{"records":[{"id":"5","attributes":[{"backupData":{"data":"eyJ4IjoxfQ=="}}]}]}"#})),
        sealed_open(json!("xor")),
        seal(true, 0, 1, true),
        seal(false, 0, 1, true),
        done(json!({"op":"write","file":"login-tokens","utf8":"garbage"})),
        seal(true, 0, 1, false),
    ]);
    run(steps);
}

#[test]
fn a_failed_rewrite_leaves_memory_and_disk_in_the_old_form() {
    run(vec![
        sealed_open(json!("xor")),
        add_backup(),
        set_tokens(),
        close(),
        sealed_open(json!("xor")),
        done(json!({"op":"chmod","mode":320})),
        seal(true, 0, 0, false),
        tokens_file(false),
        done(json!({"op":"chmod","mode":448})),
        seal(true, 1, 0, true),
        tokens_file(true),
        done(json!({"op":"chmod","mode":320})),
        seal(false, 0, 0, false),
        tokens_file(true),
        done(json!({"op":"chmod","mode":448})),
        seal(false, 1, 0, true),
        tokens_file(false),
    ]);
}
