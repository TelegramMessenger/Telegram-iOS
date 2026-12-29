use crate::common::batch;
use serde_json::{json, Value};

type Bytes = Vec<u8>;

fn words(values: &[u32]) -> Bytes {
    values.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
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

fn yes() -> Bytes {
    words(&[0x997275b5])
}

fn no() -> Bytes {
    words(&[0xbc799737])
}

fn password(hint: &str, recovery: bool) -> Bytes {
    [
        words(&[0x957b50fb, 8 | u32::from(recovery)]),
        text(hint),
        words(&[0xd45ab096, 0x004a8537]),
        blob(&[]),
    ]
    .concat()
}

fn data_json(value: &str) -> Bytes {
    [words(&[0x7d748d04]), text(value)].concat()
}

fn authorization(peer: i64) -> Bytes {
    [words(&[0x2ea2c0d4, 0, 0xb1b8cc83, 0x400, 0]), long(peer)].concat()
}

fn observe(actions: Vec<Value>, replies: Value, methods: &[&str]) -> Value {
    super::require_linked_backend();
    let inputs = [json!({"actions":actions,"replies":replies,"methods":methods})];
    batch("linked-login_engine", &inputs).pop().unwrap()
}

fn requests(output: &Value, method: &str) -> Vec<Bytes> {
    serde_json::from_value(output["requests"][method].clone()).unwrap()
}

fn gave(value: Value) -> Value {
    json!([value, "done"])
}

fn done() -> Value {
    json!(["done"])
}

fn failed(value: &str) -> Value {
    json!([["error", value]])
}

#[test]
fn unauthorized_engine_exposes_the_account_state() {
    let output = observe(
        vec![
            json!(["state"]),
            json!(["setState", 4, false]),
            json!(["state"]),
            json!(["setAuthorized"]),
            json!(["state"]),
        ],
        json!({}),
        &[],
    );
    assert_eq!(
        output["trace"],
        json!([
            gave(json!(null)),
            done(),
            gave(json!(["unauthorized", 4, false, "empty"])),
            gave(json!("value")),
            gave(json!("authorized")),
        ])
    );
}

#[test]
fn server_test_call_reports_the_boolean_or_the_error_text() {
    let output = observe(
        vec![json!(["test"]), json!(["test"]), json!(["test"])],
        json!({"help.test":[yes(), no(), "OTHER"]}),
        &["help.test"],
    );
    assert_eq!(
        output["trace"],
        json!([gave(json!(true)), gave(json!(false)), failed("400: OTHER"),])
    );
    assert_eq!(
        requests(&output, "help.test"),
        vec![words(&[0xc0e202f7]); 3]
    );
}

#[test]
fn two_step_wrappers_reach_the_server_through_every_engine_kind() {
    let settings = [words(&[0xa59b102f, 0x9880f658, 0xc23727c9, 2]), text("")].concat();
    for (prefix, hint) in [("some.a.", "first"), ("some.u.", "second")] {
        let name = |value: &str| format!("{prefix}{value}");
        let output = observe(
            vec![
                json!([name("data")]),
                json!([name("removePassword")]),
                json!([name("recoveryCode")]),
                json!([name("checkRecovery"), "123"]),
            ],
            json!({
                "account.getPassword":[password(hint, true), password(hint, false), password(hint, false)],
                "account.updatePasswordSettings":[yes()],
                "auth.requestPasswordRecovery":[([words(&[0x137948a5]), text("a*@b.c")].concat())],
                "auth.checkRecoveryPassword":[yes()],
            }),
            &[
                "account.getPassword",
                "account.updatePasswordSettings",
                "auth.checkRecoveryPassword",
            ],
        );
        assert_eq!(
            output["trace"],
            json!([
                gave(json!([hint, true, false, true])),
                gave(json!("none")),
                gave(json!("a*@b.c")),
                done(),
            ])
        );
        assert_eq!(requests(&output, "account.getPassword").len(), 3);
        assert_eq!(
            requests(&output, "account.updatePasswordSettings"),
            vec![settings.clone()]
        );
        assert_eq!(
            requests(&output, "auth.checkRecoveryPassword"),
            vec![[words(&[0x0d36bf79]), text("123")].concat()]
        );
    }
}

#[test]
fn unauthorized_recovery_wrappers_send_the_entered_code() {
    let output = observe(
        vec![
            json!(["data"]),
            json!(["removePassword"]),
            json!(["recoveryCode"]),
            json!(["checkRecovery", "1"]),
            json!(["recover", "2"]),
            json!(["resend"]),
        ],
        json!({
            "account.getPassword":[password("h", false), password("h", false), password("h", false), password("h", false)],
            "account.updatePasswordSettings":[yes()],
            "auth.requestPasswordRecovery":[([words(&[0x137948a5]), text("x@y")].concat())],
            "auth.checkRecoveryPassword":[no()],
            "auth.recoverPassword":[authorization(5)],
            "account.resendPasswordEmail":[yes()],
        }),
        &["auth.recoverPassword", "account.resendPasswordEmail"],
    );
    assert_eq!(
        output["trace"],
        json!([
            gave(json!(["h", false, false, true])),
            gave(json!("none")),
            gave(json!("x@y")),
            done(),
            gave(json!("value")),
            done(),
        ])
    );
    assert_eq!(
        requests(&output, "auth.recoverPassword"),
        vec![[words(&[0x37096c70, 0]), text("2")].concat()]
    );
    assert_eq!(
        requests(&output, "account.resendPasswordEmail"),
        vec![words(&[0x7a7f2a15])]
    );
}

#[test]
fn unauthorized_video_upload_sends_the_stored_bytes_and_completes() {
    let body = [7u8, 8, 9, 10, 11];
    let output = observe(
        vec![json!(["upload", 9001, body])],
        json!({"upload.saveFilePart":[yes()]}),
        &["upload.saveFilePart"],
    );
    let trace = output["trace"][0].as_array().unwrap();
    assert_eq!(trace[trace.len() - 2..], [json!(true), json!("done")]);
    assert!(trace[..trace.len() - 2].iter().all(|x| *x == json!(false)));
    let mut sent = requests(&output, "upload.saveFilePart");
    assert_eq!(sent.len(), 1);
    sent[0][4..12].fill(0);
    assert_eq!(
        sent[0],
        [words(&[0xb304a621]), long(0), words(&[0]), blob(&body)].concat()
    );
}

#[test]
fn missing_code_reports_and_passkey_login_options() {
    let method = "auth.reportMissingCode";
    let output = observe(
        vec![
            json!(["reportMissing", "+1", "hash", "25099"]),
            json!(["reportMissingAuthorized", "+2", "h2", "1"]),
            json!(["reportMissing", "+1", "hash", "25099"]),
            json!(["passkeyLogin", 7, "key"]),
            json!(["passkeyLogin", 7, "key"]),
        ],
        json!({
            (method):[yes(), yes(), "OTHER"],
            "auth.initPasskeyLogin":[([words(&[0xe2037789]), data_json("{\"a\":1}")].concat()), "OTHER"],
        }),
        &[method, "auth.initPasskeyLogin"],
    );
    assert_eq!(
        output["trace"],
        json!([
            done(),
            done(),
            failed("generic"),
            gave(json!("{\"a\":1}")),
            gave(json!(null)),
        ])
    );
    let report = |phone: &str, hash: &str, mnc: &str| {
        [words(&[0xcb9deff6]), text(phone), text(hash), text(mnc)].concat()
    };
    assert_eq!(
        requests(&output, method),
        vec![
            report("+1", "hash", "25099"),
            report("+2", "h2", "1"),
            report("+1", "hash", "25099")
        ]
    );
    assert_eq!(
        requests(&output, "auth.initPasskeyLogin")[0],
        [words(&[0x518ad0b7, 7]), text("key")].concat()
    );
}

#[test]
fn passkeys_are_listed_created_and_deleted() {
    let plain = [
        words(&[0x98613ebf, 0]),
        text("id-1"),
        text("Phone"),
        words(&[100]),
    ]
    .concat();
    let full = [
        words(&[0x98613ebf, 3]),
        text("id-2"),
        text("Key"),
        words(&[200]),
        long(55),
        words(&[300]),
    ]
    .concat();
    let list = [
        words(&[0xf8e0aa1c, 0x1cb5c415, 2]),
        plain.clone(),
        full.clone(),
    ]
    .concat();
    let output = observe(
        vec![
            json!(["passkeys"]),
            json!(["passkeys"]),
            json!(["passkeyRegistration"]),
            json!(["passkeyRegistration"]),
            json!(["createPasskey", "cid", "{}", [1, 2]]),
            json!(["createPasskey", "cid", "{}", []]),
            json!(["deletePasskey", "id-1"]),
            json!(["deletePasskey", "id-2"]),
            json!(["deletePasskey", "id-3"]),
        ],
        json!({
            "account.getPasskeys":[list, "OTHER"],
            "account.initPasskeyRegistration":[([words(&[0xe16b5ce1]), data_json("opts")].concat()), "OTHER"],
            "account.registerPasskey":[full, "OTHER"],
            "account.deletePasskey":[yes(), no(), "OTHER"],
        }),
        &["account.registerPasskey", "account.deletePasskey"],
    );
    let first = json!(["id-1", "Phone", 100, null, null]);
    let second = json!(["id-2", "Key", 200, 55, 300]);
    assert_eq!(
        output["trace"],
        json!([
            gave(json!([first, second])),
            gave(json!([])),
            gave(json!("opts")),
            gave(json!(null)),
            gave(second),
            gave(json!(null)),
            gave(json!(true)),
            gave(json!(false)),
            gave(json!(false)),
        ])
    );
    assert_eq!(
        requests(&output, "account.registerPasskey")[0],
        [
            words(&[0x55b41fd6, 0x3c27b78f]),
            text("cid"),
            text("cid"),
            words(&[0x3e63935c]),
            data_json("{}"),
            blob(&[1, 2]),
        ]
        .concat()
    );
    assert_eq!(
        requests(&output, "account.deletePasskey")[0],
        [words(&[0xf5b5563f]), text("id-1")].concat()
    );
}

#[test]
fn invalidating_login_codes_completes_only_on_success() {
    let method = "account.invalidateSignInCodes";
    let output = observe(
        vec![
            json!(["invalidate", ["11", "22"], 10]),
            json!(["invalidate", [], 1]),
        ],
        json!({(method):[yes(), "OTHER"]}),
        &[method],
    );
    assert_eq!(output["trace"], json!([done(), ["pending"]]));
    assert_eq!(
        requests(&output, method)[0],
        [words(&[0xca8ae8ba, 0x1cb5c415, 2]), text("11"), text("22")].concat()
    );
}

fn sent_code(next: Option<u32>, timeout: Option<u32>) -> Bytes {
    let flags = next.map_or(0, |_| 2) | timeout.map_or(0, |_| 4);
    let mut data = [words(&[0x5e002502, flags, 0xc000bba2, 5]), text("new-hash")].concat();
    data.extend(next.map(|x| words(&[x])).unwrap_or_default());
    data.extend(timeout.map(|x| words(&[x])).unwrap_or_default());
    data
}

#[test]
fn cancelling_an_account_reset_requests_resends_and_confirms_the_code() {
    let send = "account.sendConfirmPhoneCode";
    let resend = "auth.resendCode";
    let confirm = "account.confirmPhone";
    let success = [words(&[0x2390fe44]), authorization(1)].concat();
    let output = observe(
        vec![
            json!(["cancelData", "link", 10]),
            json!(["cancelData", "link", 10]),
            json!(["cancelData", "link", 10]),
            json!(["cancelData", "link", 10]),
            json!(["cancelData", "link", 1]),
            json!(["cancelNext", "+9", "old", 10]),
            json!(["cancelNext", "+9", "old", 10]),
            json!(["cancelNext", "+9", "old", 10]),
            json!(["cancelNext", "+9", "old", 10]),
            json!(["cancelNext", "+9", "old", 1]),
            json!(["cancelConfirm", "new-hash", "42"]),
            json!(["cancelConfirm", "new-hash", "42"]),
            json!(["cancelConfirm", "new-hash", "42"]),
            json!(["cancelConfirm", "new-hash", "42"]),
            json!(["cancelConfirm", "new-hash", "42"]),
        ],
        json!({
            (send):[sent_code(Some(0x741cd3e3), Some(60)), sent_code(None, None), "FLOOD_WAIT_3", "OTHER", success],
            (resend):[sent_code(Some(0x72a3158c), None), sent_code(None, Some(9)), "FLOOD_WAIT_3", "OTHER", success],
            (confirm):[yes(), "FLOOD_WAIT_1", "PHONE_CODE_INVALID", "PHONE_CODE_EXPIRED", "OTHER"],
        }),
        &[send, resend, confirm],
    );
    let kind = output["trace"][0][0][0].clone();
    assert_eq!(kind, "sms(length: 5)");
    assert_eq!(
        output["trace"],
        json!([
            gave(json!([kind, "new-hash", 60, "call"])),
            gave(json!([kind, "new-hash", null, null])),
            failed("limitExceeded"),
            failed("generic"),
            ["pending"],
            gave(json!([kind, "new-hash", null, "sms"])),
            gave(json!([kind, "new-hash", 9, null])),
            failed("limitExceeded"),
            failed("generic"),
            ["pending"],
            done(),
            failed("limitExceeded"),
            failed("invalidCode"),
            failed("codeExpired"),
            failed("generic"),
        ])
    );
    assert_eq!(
        requests(&output, send)[0],
        [words(&[0x1b3faa88]), text("link"), words(&[0xf1313709, 0])].concat()
    );
    assert_eq!(
        requests(&output, resend)[0],
        [words(&[0xcae47523, 0]), text("+9"), text("old")].concat()
    );
    assert_eq!(
        requests(&output, confirm)[0],
        [words(&[0x5f2178c3]), text("new-hash"), text("42")].concat()
    );
}
