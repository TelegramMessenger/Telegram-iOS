use crate::common::batch;
use serde_json::{json, Value};

type Bytes = Vec<u8>;
const GET: &str = "account.getPassword";
const RECOVERY: &str = "auth.requestPasswordRecovery";
const CHECK: &str = "auth.checkRecoveryPassword";
const CONFIRM: &str = "account.confirmPasswordEmail";
const RESEND: &str = "account.resendPasswordEmail";
const CANCEL: &str = "account.cancelPasswordEmail";
const RESET: &str = "account.resetPassword";
const DECLINE: &str = "account.declinePasswordReset";
const METHODS: [&str; 8] = [
    GET, RECOVERY, CHECK, CONFIRM, RESEND, CANCEL, RESET, DECLINE,
];
const YES: u32 = 0x997275b5;
const NO: u32 = 0xbc799737;

fn words(values: &[u32]) -> Bytes {
    values.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn blob(value: &[u8]) -> Bytes {
    assert!(value.len() < 254);
    let mut data = vec![value.len() as u8];
    data.extend_from_slice(value);
    data.resize((data.len() + 3) & !3, 0);
    data
}

fn text(value: &str) -> Bytes {
    blob(value.as_bytes())
}

fn observe(actions: Vec<Value>, replies: Value) -> Value {
    super::require_linked_backend();
    let inputs = [json!({"actions":actions,"replies":replies,"methods":METHODS})];
    batch("linked-twostep_reset", &inputs).pop().unwrap()
}

fn requests(output: &Value, method: &str) -> Vec<Bytes> {
    serde_json::from_value(output["requests"][method].clone()).unwrap()
}

fn done() -> Value {
    json!(["done"])
}

fn gave(value: Value) -> Value {
    json!([value, "done"])
}

fn failed(value: &str) -> Value {
    json!([["error", value]])
}

#[test]
fn auth_data_exposes_every_password_field() {
    let full = [
        words(&[0x957b50fb, 1 | 2 | 4 | 8 | 16 | 32 | 64]),
        words(&[0xd45ab096]),
        blob(&[7; 3]),
        5150i64.to_le_bytes().to_vec(),
        text("hint"),
        text("p***@example.org"),
        words(&[0xd45ab096]),
        words(&[0x004a8537]),
        blob(&[4, 5]),
        words(&[1_900_000_000]),
        text("l***@example.org"),
    ]
    .concat();
    let empty = [
        words(&[0x957b50fb, 0]),
        words(&[0xd45ab096]),
        words(&[0x004a8537]),
        blob(&[]),
    ]
    .concat();
    let output = observe(
        vec![json!(["authData"]); 3],
        json!({(GET):[full, empty, "OTHER"]}),
    );
    assert_eq!(
        output["trace"],
        json!([
            gave(json!([
                true,
                true,
                "hint",
                "p***@example.org",
                [4, 5],
                1_900_000_000,
                "l***@example.org",
                [5150, [7, 7, 7]],
                true
            ])),
            gave(json!([
                false,
                false,
                null,
                null,
                [],
                null,
                null,
                null,
                false
            ])),
            json!([["error", [400, "OTHER"]]]),
        ])
    );
    assert_eq!(requests(&output, GET), vec![words(&[0x548a30f5]); 3]);
}

#[test]
fn recovery_code_requests_return_the_email_pattern_and_map_flood() {
    let reply = [words(&[0x137948a5]), text("r***@example.org")].concat();
    let output = observe(
        vec![json!(["recoveryCode"]); 4],
        json!({(RECOVERY):[reply, "FLOOD_WAIT_8", "PASSWORD_RECOVERY_NA", "OTHER"]}),
    );
    assert_eq!(
        output["trace"],
        json!([
            gave(json!("r***@example.org")),
            failed("limitExceeded"),
            failed("generic"),
            failed("generic"),
        ])
    );
    assert_eq!(requests(&output, RECOVERY), vec![words(&[0xd897bc66]); 4]);
}

#[test]
fn recovery_code_check_accepts_either_boolean_and_maps_errors() {
    let output = observe(
        vec![json!(["checkRecovery", "55501"]); 5],
        json!({(CHECK):[words(&[YES]), words(&[NO]), "FLOOD_WAIT_1", "PASSWORD_RECOVERY_EXPIRED_X", "CODE_INVALID"]}),
    );
    assert_eq!(
        output["trace"],
        json!([
            done(),
            done(),
            failed("limitExceeded"),
            failed("expired"),
            failed("invalidCode"),
        ])
    );
    assert_eq!(
        requests(&output, CHECK),
        vec![[words(&[0x0d36bf79]), text("55501")].concat(); 5]
    );
}

#[test]
fn recovery_email_confirmation_resend_and_cancel_map_their_errors() {
    let mut actions = vec![json!(["confirm", "123456"]); 7];
    actions.extend(vec![json!(["resend"]); 3]);
    actions.extend(vec![json!(["cancelEmail"]); 2]);
    let output = observe(
        actions,
        json!({
            (CONFIRM):[words(&[YES]), "EMAIL_INVALID", "CODE_INVALID", "EMAIL_HASH_EXPIRED", "FLOOD_WAIT_4", "OTHER", words(&[NO])],
            (RESEND):[words(&[YES]), "FLOOD_WAIT_2", "OTHER"],
            (CANCEL):[words(&[YES]), "FLOOD_WAIT_2"],
        }),
    );
    assert_eq!(
        output["trace"],
        json!([
            done(),
            failed("invalidEmail"),
            failed("invalidCode"),
            failed("expired"),
            failed("flood"),
            failed("generic"),
            done(),
            done(),
            failed("flood"),
            failed("generic"),
            done(),
            failed("generic"),
        ])
    );
    assert_eq!(
        requests(&output, CONFIRM),
        vec![[words(&[0x8fdf1920]), text("123456")].concat(); 7]
    );
    assert_eq!(requests(&output, RESEND), vec![words(&[0x7a7f2a15]); 3]);
    assert_eq!(requests(&output, CANCEL), vec![words(&[0xc1cbd5b6]); 2]);
}

#[test]
fn password_reset_reports_waits_declines_and_retry_dates() {
    let replies = json!([
        words(&[0xe926d63e]),
        words(&[0xe3779861, 1_900_000_000]),
        words(&[0xe9effc7d, 1_900_000_050]),
        "FLOOD_WAIT_60",
        "RESET_PREVIOUS_DECLINE",
        "OTHER",
        "RESET_WAIT_soon",
        "RESET_PREVIOUS_WAIT_later",
        "RESET_WAIT_600",
        "RESET_PREVIOUS_WAIT_900",
    ]);
    let output = observe(vec![json!(["reset"]); 10], json!({(RESET):replies}));
    let results: Vec<_> = output["trace"]
        .as_array()
        .unwrap()
        .iter()
        .map(|entry| entry[1].clone())
        .collect();
    assert_eq!(
        results[..8],
        [
            gave(json!(["done"])),
            gave(json!(["limitExceeded", 1_900_000_000])),
            gave(json!(["waiting", 1_900_000_050])),
            gave(json!(["limitExceeded", null])),
            gave(json!(["declined"])),
            gave(json!(["generic"])),
            gave(json!(["generic"])),
            gave(json!(["generic"])),
        ]
    );
    for (index, delay) in [(8, 600), (9, 900)] {
        let entry = &output["trace"][index];
        let timestamp = entry[1][0][1].as_i64().unwrap();
        assert_eq!(entry[1][0][0], "waiting");
        assert!(timestamp >= entry[0].as_i64().unwrap() + delay);
        assert!(timestamp <= entry[2].as_i64().unwrap() + delay);
    }
    assert_eq!(requests(&output, RESET), vec![words(&[0x9308ce1b]); 10]);
}

#[test]
fn declining_a_reset_completes_even_when_the_server_rejects_it() {
    let output = observe(
        vec![json!(["decline"]); 3],
        json!({(DECLINE):[words(&[YES]), words(&[NO]), "OTHER"]}),
    );
    assert_eq!(output["trace"], json!([done(), done(), done()]));
    assert_eq!(requests(&output, DECLINE), vec![words(&[0x4c9409f6]); 3]);
}

#[test]
fn temporary_token_cache_is_stored_replaced_and_removed() {
    let first = json!([[1, 2, 3], 1_900_000_000, true]);
    let second = json!([[], -1, false]);
    let output = observe(
        vec![
            json!(["cached"]),
            json!(["cache", first]),
            json!(["cached"]),
            json!(["cache", second]),
            json!(["cached"]),
            json!(["cache", null]),
            json!(["cached"]),
        ],
        json!({}),
    );
    assert_eq!(
        output["trace"],
        json!([
            gave(Value::Null),
            gave(Value::Null),
            gave(first),
            gave(Value::Null),
            gave(second),
            gave(Value::Null),
            gave(Value::Null),
        ])
    );
}
