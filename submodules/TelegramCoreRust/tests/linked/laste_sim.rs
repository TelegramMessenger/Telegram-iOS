use serde_json::{json, Value};

const GET: &str = "account.getSimBindState";
const CODE: &str = "account.requestSimBind";
const CONFIRM: &str = "account.confirmSimBind";
const OUTBOUND: &str = "account.requestSimBindOutbound";
const POLL: &str = "account.confirmSimBindOutbound";
const BOUND: u32 = 1;

fn run(tail: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    let mut actions = vec![
        json!(["phone", "+919999999999"]),
        json!(["config", {"sim_bind_diagnostics": false}]),
        json!(["start", [0.1, 100.0, 5.0, 3600.0]]),
    ];
    actions.extend(tail);
    let out = crate::common::batch("linked-laste_sim", &[json!({"actions": actions})]);
    out[0].as_array().unwrap().clone()
}
fn words(parts: &[u32]) -> Vec<u8> {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn text(s: &str) -> Vec<u8> {
    assert!(s.len() < 254);
    let mut data = vec![s.len() as u8];
    data.extend_from_slice(s.as_bytes());
    data.resize((data.len() + 3) & !3, 0);
    data
}
fn answer(data: Vec<u8>) -> Value {
    json!({"bytes": data})
}
fn updates(states: &[u32]) -> Value {
    let mut data = words(&[0x74ae4240, 0x1cb5c415, states.len() as u32]);
    for flags in states {
        data.extend(words(&[0xc5adbac5, 0x061636c5, *flags]));
    }
    data.extend(words(&[0x1cb5c415, 0, 0x1cb5c415, 0, 0, 0]));
    answer(data)
}
fn challenge(token: &str) -> Value {
    let mut data = words(&[0x7a0a14f5]);
    data.extend(text(token));
    let offset = data.len();
    data.extend(words(&[0, 0x1cb5c415, 1]));
    data.extend(text("1"));
    json!({"bytes": data, "expiresAt": offset, "in": 600})
}
fn sent_code() -> Value {
    let mut data = words(&[0x5e002502, 0, 0xc000bba2, 5]);
    data.extend(text("hash"));
    answer(data)
}
fn progress(flow: Value) -> Value {
    json!([flow, false, [], false])
}

#[test]
fn a_second_confirmation_is_ignored_while_the_first_is_unanswered() {
    let trace = run(vec![
        json!(["reply", CODE, [sent_code()]]),
        json!(["flow", "code"]),
        json!(["awaitFlow", "code"]),
        json!(["flow", "confirm", "11"]),
        json!(["awaitRequests", CONFIRM, 1]),
        json!(["flow", "confirm", "22"]),
        json!(["progress"]),
        json!(["requests", CONFIRM]),
    ]);
    assert_eq!(trace[0], progress(json!(["checking"])));
    let sent = [words(&[0x5a552844, 0]), text("hash"), text("11")].concat();
    assert_eq!(trace[1], json!([sent]));
}

#[test]
fn an_answered_poll_that_does_not_prove_the_binding_judges_its_state_or_fails_without_one() {
    let mut actions = vec![
        json!(["reply", OUTBOUND, [challenge("t1"), challenge("t2")]]),
        json!(["reply", POLL, [updates(&[BOUND]), updates(&[])]]),
        json!(["reply", GET, ["NO_STATE"]]),
    ];
    for (id, end) in [(1, "done"), (2, "failed")] {
        actions.extend([
            json!(["flow", "outbound"]),
            json!(["awaitFlow", "sms"]),
            json!(["flow", "composer", id, true]),
            json!(["awaitFlow", end]),
            json!(["progress"]),
        ]);
    }
    actions.extend([json!(["requests", POLL]), json!(["count", GET])]);
    let trace = run(actions);
    assert_eq!(trace[0], progress(json!(["done", "anotherIsMainDevice"])));
    assert_eq!(trace[1], progress(json!(["failed", "failed"])));
    let poll = |token: &str| [words(&[0xf5e5a683]), text(token)].concat();
    assert_eq!(trace[2], json!([poll("t1"), poll("t2")]));
    assert_eq!(trace[3], json!(1));
}
