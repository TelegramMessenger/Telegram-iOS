use serde_json::{json, Value};

const SUITE: &str = "linked-z5s_sim_released";
const GET: &str = "account.getSimBindState";
const REPORT: &str = "account.reportSimStatus";
const OUTBOUND: &str = "account.requestSimBindOutbound";
const POLL: &str = "account.confirmSimBindOutbound";
const CODE: &str = "account.requestSimBind";
const CONFIRM: &str = "account.confirmSimBind";
const MAIN_RESTRICTED: u32 = 1 | 2 | 32;

fn run(actions: Value) -> Value {
    super::require_linked_backend();
    crate::common::invoke(SUITE, json!({"actions": actions}))
}

fn words(parts: &[u32]) -> Vec<u8> {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn text(s: &str) -> Vec<u8> {
    let mut data = vec![s.len() as u8];
    data.extend_from_slice(s.as_bytes());
    data.resize((data.len() + 3) & !3, 0);
    data
}

fn state(flags: u32) -> Vec<u8> {
    words(&[
        0x74ae4240, 0x1cb5c415, 1, 0xc5adbac5, 0x061636c5, flags, 0x1cb5c415, 0, 0x1cb5c415, 0, 0,
        0,
    ])
}

fn challenge(token: &str, number: &str) -> Value {
    let mut data = words(&[0x7a0a14f5]);
    data.extend(text(token));
    let offset = data.len();
    data.extend(words(&[0, 0x1cb5c415, 1]));
    data.extend(text(number));
    json!({"bytes": data, "expiresAt": offset, "in": 600})
}

fn sent_code() -> Value {
    let mut data = words(&[0x5e002502, 0, 0xc000bba2, 5]);
    data.extend(text("hash"));
    json!({"bytes": data})
}

#[test]
fn a_report_flow_outliving_its_context_fails_before_taking_a_sequence_number() {
    let out = run(json!([
        ["phone"],
        ["start", 1.0],
        ["drop"],
        ["answerCheck"],
        ["report"],
        ["awaitFlow", "failed"],
        ["progress"],
        ["checks"],
        ["count", REPORT]
    ]));
    assert_eq!(out, json!([["failed", "failed"], 1, 0]));
}

#[test]
fn a_code_confirmation_answered_after_the_context_is_gone_is_ignored() {
    let out = run(json!([
        ["start", 1.0],
        ["reply", CODE, [sent_code()]],
        ["code"],
        ["awaitFlow", "code"],
        ["progress"],
        ["drop"],
        ["reply", CONFIRM, [{"bytes": state(3)}]],
        ["confirm"],
        ["requests", CONFIRM],
        ["progress"],
        ["count", GET]
    ]));
    let confirm = [words(&[0x5a552844, 0]), text("hash"), text("12345")].concat();
    assert_eq!(out, json!([["code"], [confirm], ["checking"], 0]));
}

#[test]
fn an_invalid_sms_token_without_a_context_fails_without_asking_for_the_state() {
    let out = run(json!([
        ["start", 0.3],
        ["reply", OUTBOUND, [challenge("tok", "100")]],
        ["reply", POLL, [{"code": 400, "error": "SIM_BIND_TOKEN_INVALID"}]],
        ["outbound"],
        ["awaitFlow", "sms"],
        ["composer", 1],
        ["drop"],
        ["awaitFlow", "failed"],
        ["progress"],
        ["count", POLL],
        ["count", GET]
    ]));
    assert_eq!(out, json!([["failed", "failed"], 1, 0]));
}

#[test]
fn a_report_flow_whose_store_is_gone_fails_without_a_sim_check() {
    let out = run(json!([
        ["start", 1.0],
        ["releasedStoreFlows"],
        ["report"],
        ["awaitFlow", "failed"],
        ["progress"],
        ["checks"],
        ["count", REPORT]
    ]));
    assert_eq!(out, json!([true, ["failed", "failed"], 0, 0]));
}

#[test]
fn a_reporter_outliving_its_context_completes_pushes_without_reporting() {
    let out = run(json!([
        ["phone"],
        ["saveMainDevice", 1000500],
        ["lineage", 1000000],
        ["start", 1.0],
        ["drop"],
        ["reporterForeground"],
        ["reporterForeground"],
        ["reporterPush"],
        ["pushes"],
        ["checks"],
        ["count", REPORT],
        ["reportInFlight"]
    ]));
    assert_eq!(out, json!([1, 0, 0, false]));
}

#[test]
fn a_sim_check_finishing_after_the_context_is_gone_sends_nothing() {
    let out = run(json!([
        ["phone"],
        ["saveMainDevice", null],
        ["start", 1.0],
        ["checks"],
        ["reportInFlight"],
        ["drop"],
        ["answerCheck"],
        ["reportInFlight"],
        ["count", REPORT]
    ]));
    assert_eq!(out, json!([1, true, false, 0]));
}

#[test]
fn a_reporter_whose_store_is_gone_never_answers_a_push() {
    let out = run(json!([
        ["phone"],
        ["start", 1.0],
        ["releasedStoreReporter"],
        ["reporterPush"],
        ["pushes"],
        ["checks"],
        ["count", REPORT]
    ]));
    assert_eq!(out, json!([true, 0, 0, 0]));
}

#[test]
fn diagnostics_whose_store_is_gone_record_and_send_nothing() {
    let out = run(json!([
        ["start", 1.0],
        ["releasedStoreDiagnostics"],
        ["count", "account.reportSimBindDiagnostics"]
    ]));
    assert_eq!(out, json!([true, 0]));
}

#[test]
fn a_diagnostics_answer_arriving_after_the_store_is_gone_is_not_applied() {
    let out = run(json!([
        ["start", 1.0],
        ["diagnosticsAnsweredAfterStore", {"bytes": state(MAIN_RESTRICTED)}]
    ]));
    assert_eq!(out, json!([[true, 1, null]]));
}

#[test]
fn a_diagnostics_error_arriving_after_the_store_is_gone_is_ignored() {
    let out = run(json!([
        ["start", 1.0],
        ["diagnosticsAnsweredAfterStore", {"code": 420, "error": "FLOOD_WAIT_1"}]
    ]));
    assert_eq!(out, json!([[true, 1, null]]));
}

#[test]
fn without_server_time_a_challenge_lives_from_its_receipt_not_from_its_expiry() {
    let mut data = words(&[0x7a0a14f5]);
    data.extend(text("tok"));
    data.extend(words(&[1, 0x1cb5c415, 1]));
    data.extend(text("100"));
    let out = run(json!([
        ["start", 0.3],
        ["reply", OUTBOUND, [{"bytes": data.clone()}, {"bytes": data}]],
        ["reply", POLL, [{"bytes": state(3)}]],
        ["outbound"],
        ["awaitFlow", "failed"],
        ["progress"],
        ["forgetServerTime"],
        ["outbound"],
        ["awaitFlow", "sms"],
        ["composer", 2],
        ["awaitFlow", "done"],
        ["progress"],
        ["count", POLL]
    ]));
    assert_eq!(
        out,
        json!([["failed", "smsExpired"], ["done", "thisIsMainDevice"], 1])
    );
}
