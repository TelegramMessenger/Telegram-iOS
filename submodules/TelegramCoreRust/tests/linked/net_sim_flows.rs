use serde_json::{json, Value};

const GET: &str = "account.getSimBindState";

fn run(actions: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    let out = crate::common::batch("linked-net_sim_flows", &[json!({"actions": actions})]);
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

fn sim_state(
    flags: u32,
    until: Option<u32>,
    prompt: Option<u32>,
    next: Option<u32>,
    seq: Option<u64>,
) -> Vec<u8> {
    let mut flags = flags;
    let mut tail = vec![];
    if let Some(value) = until {
        flags |= 1 << 3;
        tail.extend(words(&[value]));
    }
    if let Some(value) = prompt {
        flags |= 1 << 7;
        tail.extend(words(&[value]));
    }
    if let Some(value) = next {
        flags |= 1 << 8;
        tail.extend(words(&[value]));
    }
    if let Some(value) = seq {
        flags |= 1 << 9;
        tail.extend(value.to_le_bytes());
    }
    [words(&[0x061636c5, flags]), tail].concat()
}

fn updates(states: &[Vec<u8>]) -> Vec<u8> {
    let mut data = words(&[0x74ae4240, 0x1cb5c415, states.len() as u32]);
    for state in states {
        data.extend(words(&[0xc5adbac5]));
        data.extend(state);
    }
    data.extend(words(&[0x1cb5c415, 0, 0x1cb5c415, 0, 0, 0]));
    data
}

fn state(flags: u32) -> Vec<u8> {
    updates(&[sim_state(flags, None, None, None, None)])
}

fn answer(data: Vec<u8>) -> Value {
    json!({"bytes": data})
}

const STATUS: &str = "account.updateStatus";
const RESTRICTED: u32 = 32;
const LIMITED: u32 = 64;
const MAIN: u32 = 1 | 2;

fn required() -> Value {
    json!({"code": 401, "error": "SIM_BIND_REQUIRED"})
}

fn done() -> Value {
    answer(words(&[0x997275b5]))
}

fn started(diagnostics: bool) -> Vec<Value> {
    vec![
        json!(["config", {"sim_bind_diagnostics": diagnostics}]),
        json!(["start", [1.0, 100.0, 5.0, 3600.0]]),
    ]
}

fn get_request() -> Vec<u8> {
    words(&[0x4e8a6aad])
}

const REPORT: &str = "account.reportSimStatus";
const NONCE: &str = "account.requestSimBindNative";
const NATIVE: &str = "account.confirmSimBindNative";
const OUTBOUND: &str = "account.requestSimBindOutbound";
const POLL: &str = "account.confirmSimBindOutbound";
const CODE: &str = "account.requestSimBind";
const CONFIRM: &str = "account.confirmSimBind";
const SEQ: u64 = 1_000_000_000;

fn flows(prefix: Vec<Value>) -> Vec<Value> {
    let mut actions = vec![
        json!(["phone", "+919999999999"]),
        json!(["config", {"sim_bind_diagnostics": false}]),
        json!(["start", [0.1, 100.0, 5.0, 3600.0]]),
    ];
    actions.extend(prefix);
    actions
}

fn seen(authorization: &str, hint: Value) -> Value {
    json!([authorization, "notAuthorized", hint, true, 77])
}

fn matched() -> Value {
    seen("authorized", json!("availableHigh"))
}

fn status(
    flags: u32,
    kind: u32,
    trigger: &str,
    seq: u64,
    auth: &str,
    hint: Option<&str>,
) -> Vec<u8> {
    let mut data = words(&[0xbecc02d8, flags, kind]);
    data.extend(text(trigger));
    data.extend(seq.to_le_bytes());
    data.extend(words(&[77]));
    data.extend(text(auth));
    if let Some(hint) = hint {
        data.extend(text(hint));
    }
    data
}

fn matched_status(trigger: &str, seq: u64) -> Vec<u8> {
    status(
        0x1c1,
        0x52a9fe38,
        trigger,
        seq,
        "authorized",
        Some("available_high"),
    )
}

fn progress(flow: Value) -> Value {
    json!([flow, false, [], false])
}

fn challenge(token: &str, numbers: &[&str], expires: i32) -> Value {
    let mut data = words(&[0x7a0a14f5]);
    data.extend(text(token));
    let offset = data.len();
    data.extend(words(&[0, 0x1cb5c415, numbers.len() as u32]));
    for number in numbers {
        data.extend(text(number));
    }
    json!({"bytes": data, "expiresAt": offset, "in": expires})
}

fn nonce(value: &str) -> Value {
    let mut data = words(&[0xe051a698]);
    data.extend(text(value));
    let offset = data.len();
    data.extend(words(&[0]));
    json!({"bytes": data, "expiresAt": offset, "in": 600})
}

fn sent_code(flags: u32, tail: &[u8]) -> Value {
    let mut data = words(&[0x5e002502, flags, 0xc000bba2, 5]);
    data.extend(text("hash"));
    data.extend_from_slice(tail);
    answer(data)
}

fn flow(kind: &str) -> Value {
    json!(["flow", kind])
}

fn composer(id: i64, sent: bool) -> Value {
    json!(["flow", "composer", id, sent])
}

fn await_flow(name: &str) -> Value {
    json!(["awaitFlow", name])
}

fn run_flow(kind: &str, end: &str) -> Vec<Value> {
    vec![flow(kind), await_flow(end), json!(["progress"])]
}

#[test]
fn verify_now_sends_one_report_and_judges_the_answered_state() {
    let mut actions = vec![
        json!([
            "reply",
            REPORT,
            [
                answer(state(MAIN)),
                answer(state(MAIN | RESTRICTED)),
                answer(state(RESTRICTED)),
                answer(state(RESTRICTED)),
                answer(updates(&[])),
                answer(updates(&[])),
                "SIM_BIND_NOT_IN_SCOPE",
                "FLOOD_WAIT_30",
                "OTHER_ERROR"
            ]
        ]),
        json!(["reply", GET, [answer(state(MAIN)), answer(updates(&[]))]]),
        json!([
            "check",
            [
                matched(),
                matched(),
                seen("notAuthorized", json!(null)),
                seen("notSupported", json!(null)),
                matched(),
                matched(),
                matched(),
                matched(),
                matched()
            ]
        ]),
    ];
    for (kind, end) in [
        ("report", "done"),
        ("allow", "done"),
        ("report", "failed"),
        ("allow", "failed"),
        ("report", "done"),
        ("allow", "failed"),
        ("report", "failed"),
        ("report", "failed"),
        ("report", "failed"),
    ] {
        actions.extend(run_flow(kind, end));
    }
    actions.push(json!(["requests", REPORT]));
    actions.push(json!(["count", GET]));
    let trace = run(flows(actions));
    assert_eq!(trace[0], progress(json!(["done", "verified"])));
    assert_eq!(trace[1], json!([["done", "needsMore"], true, [], false]));
    assert_eq!(
        trace[2],
        json!([["failed", "permissionDenied"], true, [], false])
    );
    assert_eq!(
        trace[3],
        json!([["failed", "unsupportedHere"], true, [], false])
    );
    assert_eq!(trace[4], progress(json!(["done", "verified"])));
    assert_eq!(trace[5], progress(json!(["failed", "failed"])));
    assert_eq!(trace[6], json!([["failed", "notInScope"], false, [], true]));
    assert_eq!(
        trace[7],
        json!([["failed", "tooManyAttempts(seconds: 30)"], false, [], true])
    );
    assert_eq!(trace[8], json!([["failed", "failed"], false, [], true]));
    let denied = status(
        0x141,
        0x0bdca781,
        "recovery",
        SEQ + 2,
        "not_determined",
        None,
    );
    let unsupported = status(
        0x141,
        0x371baa0c,
        "permission_result",
        SEQ + 3,
        "not_supported",
        None,
    );
    let sent: Vec<Vec<u8>> = [
        matched_status("recovery", SEQ),
        matched_status("permission_result", SEQ + 1),
        denied,
        unsupported,
        matched_status("recovery", SEQ + 4),
        matched_status("permission_result", SEQ + 5),
        matched_status("recovery", SEQ + 6),
        matched_status("recovery", SEQ + 7),
        matched_status("recovery", SEQ + 8),
    ]
    .into_iter()
    .map(|status| [words(&[0x22875ffe]), status].concat())
    .collect();
    assert_eq!(trace[9], json!(sent));
    assert_eq!(trace[10], 2);
}

#[test]
fn a_report_cannot_start_without_a_checker_a_phone_or_a_successful_check() {
    let mut actions = vec![json!(["noChecker"])];
    actions.extend(run_flow("report", "failed"));
    actions.push(json!(["withChecker"]));
    actions.push(json!(["available", false]));
    actions.extend(run_flow("report", "failed"));
    actions.push(json!(["available", true]));
    actions.push(json!(["phone", ""]));
    actions.extend(run_flow("report", "failed"));
    actions.push(json!(["phone", "+1"]));
    actions.push(json!(["check", [[null, null, null, true, 1]]]));
    actions.extend(run_flow("report", "failed"));
    actions.push(json!(["requests", REPORT]));
    actions.push(json!(["log"]));
    let trace = run(flows(actions));
    assert_eq!(trace[0], progress(json!(["failed", "unsupportedHere"])));
    assert_eq!(trace[1], progress(json!(["failed", "unsupportedHere"])));
    assert_eq!(trace[2], progress(json!(["failed", "failed"])));
    assert_eq!(trace[3], progress(json!(["failed", "failed"])));
    assert_eq!(trace[4], json!([]));
    let idle = [json!(["running", true]), json!(["running", false])];
    let mut log: Vec<Value> = (0..3).flat_map(|_| idle.clone()).collect();
    log.extend([
        idle[0].clone(),
        json!(["check", "+1", true]),
        idle[1].clone(),
    ]);
    assert_eq!(trace[5], json!(log));
}

#[test]
fn native_binding_confirms_the_nonce_with_a_live_matched_check() {
    let mut actions = vec![
        json!([
            "reply",
            NONCE,
            [
                nonce("n1"),
                nonce("n2"),
                nonce("n3"),
                nonce("n4"),
                nonce("n5"),
                nonce("n6"),
                "OTHER_ERROR",
                nonce("n8")
            ]
        ]),
        json!([
            "reply",
            NATIVE,
            [
                answer(state(MAIN)),
                answer(state(1)),
                answer(state(0)),
                "SIM_BIND_NATIVE_REJECTED"
            ]
        ]),
        json!([
            "check",
            [
                seen("authorized", json!("availableLow")),
                matched(),
                matched(),
                seen("authorized", json!("unavailableHigh")),
                seen("notAuthorized", json!(null)),
                [null, null, null, true, 1],
                matched()
            ]
        ]),
    ];
    for index in 0..7 {
        actions.extend(run_flow(
            "native",
            if index < 3 { "done" } else { "failed" },
        ));
    }
    actions.extend(run_flow("native", "failed"));
    actions.push(json!(["requests", NONCE]));
    actions.push(json!(["requests", NATIVE]));
    let trace = run(flows(actions));
    assert_eq!(trace[0], progress(json!(["done", "thisIsMainDevice"])));
    assert_eq!(trace[1], progress(json!(["done", "anotherIsMainDevice"])));
    assert_eq!(trace[2], progress(json!(["done", "needsMore"])));
    assert_eq!(trace[3], progress(json!(["failed", "unsupportedHere"])));
    assert_eq!(trace[4], progress(json!(["failed", "permissionDenied"])));
    assert_eq!(trace[5], progress(json!(["failed", "failed"])));
    assert_eq!(trace[6], progress(json!(["failed", "failed"])));
    assert_eq!(trace[7], progress(json!(["failed", "failed"])));
    assert_eq!(trace[8].as_array().unwrap().len(), 8);
    assert_eq!(trace[8][0], json!(words(&[0x508ffc04])));
    let confirm =
        |value: &str, status: Vec<u8>| [words(&[0x7ae5536d]), text(value), status].concat();
    let low = status(
        0x1c1,
        0x52a9fe38,
        "bind",
        SEQ,
        "authorized",
        Some("available_low"),
    );
    assert_eq!(
        trace[9],
        json!([
            confirm("n1", low),
            confirm("n2", matched_status("bind", SEQ + 1)),
            confirm("n3", matched_status("bind", SEQ + 2)),
            confirm("n8", matched_status("bind", SEQ + 3))
        ])
    );
}

#[test]
fn native_binding_falls_back_to_an_sms_and_retries_a_failed_store_twice() {
    let mut actions = vec![
        json!([
            "reply",
            NONCE,
            [
                "SIM_BIND_UNAVAILABLE",
                nonce("n2"),
                nonce("n3"),
                nonce("n4"),
                nonce("n5"),
                "SIM_BIND_STORE_FAILED"
            ]
        ]),
        json!([
            "reply",
            NATIVE,
            [
                "SIM_BIND_STRONG_PRIMARY_EXISTS",
                "SIM_BIND_STRONG_PRIMARY_EXISTS",
                "SIM_BIND_STORE_FAILED",
                "SIM_BIND_STORE_FAILED",
                "SIM_BIND_STORE_FAILED",
                "SIM_BIND_STORE_FAILED"
            ]
        ]),
        json!([
            "reply",
            OUTBOUND,
            [
                challenge("t1", &["100"], 600),
                challenge("t2", &["200"], 600)
            ]
        ]),
        json!([
            "reply",
            GET,
            [
                answer(updates(&[])),
                answer(state(0)),
                answer(state(0)),
                answer(state(MAIN))
            ]
        ]),
        json!(["check", [matched(), matched(), matched(), matched()]]),
    ];
    actions.extend(run_flow("native", "sms"));
    actions.extend(run_flow("makeMain", "sms"));
    actions.extend(run_flow("native", "failed"));
    actions.extend(run_flow("native", "failed"));
    actions.push(json!(["count", NATIVE]));
    actions.extend(run_flow("native", "done"));
    actions.extend(run_flow("native", "failed"));
    actions.push(json!(["count", NATIVE]));
    actions.push(json!(["count", GET]));
    let trace = run(flows(actions));
    assert_eq!(
        trace[0],
        json!([["sms", 1, "t1", "100", false], false, ["native"], false])
    );
    assert_eq!(
        trace[1],
        json!([["sms", 2, "t2", "200", false], false, ["native"], false])
    );
    assert_eq!(
        trace[2],
        json!([["failed", "strongPrimaryExists"], false, ["native"], false])
    );
    assert_eq!(
        trace[3],
        json!([["failed", "failed"], false, ["native"], false])
    );
    assert_eq!(trace[4], 5);
    assert_eq!(
        trace[5],
        json!([["done", "thisIsMainDevice"], false, ["native"], false])
    );
    assert_eq!(
        trace[6],
        json!([["failed", "failed"], false, ["native"], false])
    );
    assert_eq!(trace[7], 6);
    assert_eq!(trace[8], 4);
}

#[test]
fn a_slow_native_check_takes_a_new_nonce_once() {
    let slow = json!(["authorized", "authorized", "availableHigh", true, 77, 0.3]);
    let trace = run(vec![
        json!(["phone", "+919999999999"]),
        json!(["config", {"sim_bind_diagnostics": false}]),
        json!(["start", [0.1, 0.1, 5.0, 3600.0]]),
        json!(["reply", NONCE, [nonce("n1"), nonce("n2")]]),
        json!(["reply", NATIVE, [answer(state(MAIN))]]),
        json!(["check", [slow, slow]]),
        flow("native"),
        await_flow("done"),
        json!(["count", NONCE]),
        json!(["requests", NATIVE]),
    ]);
    assert_eq!(trace[0], 2);
    let status = status(
        0xc1,
        0x52a9fe38,
        "bind",
        SEQ,
        "authorized",
        Some("available_high"),
    );
    let confirm = [words(&[0x7ae5536d]), text("n2"), status].concat();
    assert_eq!(trace[1], json!([confirm]));
}

#[test]
fn an_sms_is_polled_after_it_was_sent_until_the_server_confirms() {
    let mut actions = vec![
        json!([
            "reply",
            OUTBOUND,
            [challenge("tok", &["+91100", "+91200"], 600)]
        ]),
        json!([
            "reply",
            POLL,
            ["NOT_YET", "FLOOD_WAIT_0", answer(state(MAIN))]
        ]),
    ];
    actions.extend(run_flow("outbound", "sms"));
    actions.extend([
        composer(7, true),
        composer(1, false),
        json!(["progress"]),
        json!(["flow", "confirm", "1"]),
        composer(1, true),
        composer(1, true),
        json!(["progress"]),
    ]);
    actions.extend([
        await_flow("done"),
        json!(["progress"]),
        flow("reopen"),
        composer(1, true),
        json!(["progress"]),
    ]);
    actions.push(json!(["requests", OUTBOUND]));
    actions.push(json!(["requests", POLL]));
    let trace = run(flows(actions));
    let waiting = |id: i64, polling: bool| progress(json!(["sms", id, "tok", "+91100", polling]));
    assert_eq!(trace[0], waiting(1, false));
    assert_eq!(trace[1], waiting(1, false));
    assert_eq!(trace[2], waiting(1, true));
    assert_eq!(trace[3], progress(json!(["done", "thisIsMainDevice"])));
    assert_eq!(trace[4], trace[3]);
    assert_eq!(trace[5], json!([words(&[0xe4c9dede])]));
    let poll = [words(&[0xf5e5a683]), text("tok")].concat();
    assert_eq!(trace[6], json!([poll, poll, poll]));
}

#[test]
fn sms_confirmation_errors_keep_drop_or_probe_the_challenge() {
    let mut actions = vec![
        json!([
            "reply",
            OUTBOUND,
            [
                challenge("t1", &["1"], 600),
                challenge("t2", &["1"], 600),
                challenge("t3", &["1"], 600),
                challenge("t4", &["1"], 600),
                challenge("t5", &["1"], 600),
                challenge("t6", &["1"], 600),
                challenge("t7", &[], 600),
                "SIM_BIND_UNAVAILABLE",
                "FLOOD_WAIT_9",
                "ACCOUNT_REMOVED"
            ]
        ]),
        json!([
            "reply",
            POLL,
            [
                "SIM_BIND_SENDER_MISMATCH",
                "SIM_BIND_SENDER_MISMATCH",
                "FLOOD_WAIT_900",
                "SIM_BIND_TOKEN_INVALID",
                "SIM_BIND_UNAVAILABLE",
                "SIM_BIND_TOKEN_INVALID",
                "SIM_BIND_NOT_IN_SCOPE"
            ]
        ]),
        json!(["reply", GET, [answer(state(0)), answer(state(MAIN))]]),
    ];
    actions.extend(run_flow("outbound", "sms"));
    actions.extend([
        composer(1, true),
        await_flow("failed"),
        json!(["progress"]),
        flow("reopen"),
        await_flow("sms"),
        json!(["progress"]),
    ]);
    actions.extend([composer(2, true), await_flow("failed"), json!(["progress"])]);
    for id in 3..8 {
        actions.extend(run_flow("outbound", "sms"));
        actions.extend([
            composer(id, true),
            await_flow(if id == 6 { "done" } else { "failed" }),
            json!(["progress"]),
        ]);
    }
    for _ in 0..4 {
        actions.extend(run_flow("outbound", "failed"));
    }
    actions.push(json!(["count", OUTBOUND]));
    let trace = run(flows(actions));
    assert_eq!(trace[1], progress(json!(["failed", "senderMismatch"])));
    assert_eq!(trace[2], progress(json!(["sms", 2, "t1", "1", false])));
    assert_eq!(trace[3], progress(json!(["failed", "senderMismatch"])));
    assert_eq!(
        trace[5],
        progress(json!(["failed", "tooManyAttempts(seconds: 900)"]))
    );
    assert_eq!(trace[7], progress(json!(["failed", "failed"])));
    for (index, id, token) in [
        (4, 3, "t2"),
        (6, 4, "t3"),
        (8, 5, "t4"),
        (10, 6, "t5"),
        (12, 7, "t6"),
    ] {
        let ways: &[&str] = if id > 5 { &["sms"] } else { &[] };
        assert_eq!(
            trace[index],
            json!([["sms", id, token, "1", false], false, ways, false])
        );
    }
    let after =
        |failure: &str, outside: bool| json!([["failed", failure], false, ["sms"], outside]);
    assert_eq!(trace[9], after("failed", false));
    assert_eq!(
        trace[11],
        json!([["done", "thisIsMainDevice"], false, ["sms"], false])
    );
    assert_eq!(trace[13], after("notInScope", true));
    assert_eq!(trace[14], after("failed", true));
    assert_eq!(trace[15], after("failed", true));
    assert_eq!(trace[16], after("tooManyAttempts(seconds: 9)", true));
    assert_eq!(trace[17], after("failed", true));
    assert_eq!(trace[18], 10);
}

#[test]
fn a_code_is_confirmed_retried_after_a_typo_and_dropped_once_expired() {
    let payment = {
        let mut data = words(&[0xf8827ebf]);
        for value in ["product", "hash", "mail", "subject"] {
            data.extend(text(value));
        }
        data.extend(words(&[30]));
        data.extend(text("USD"));
        data.extend(words(&[100, 0]));
        answer(data)
    };
    let mut actions = vec![
        json!([
            "reply",
            CODE,
            [
                sent_code(6, &words(&[0x741cd3e3, 60])),
                sent_code(0, &[]),
                sent_code(0, &[]),
                payment,
                "FLOOD_WAIT_5",
                "SIM_BIND_SENDER_MISMATCH",
                sent_code(0, &[])
            ]
        ]),
        json!([
            "reply",
            CONFIRM,
            [
                "PHONE_CODE_INVALID",
                answer(state(MAIN)),
                answer(updates(&[])),
                "PHONE_CODE_EXPIRED"
            ]
        ]),
        json!(["reply", GET, [answer(state(1))]]),
    ];
    let confirm = |code: &str, end: &str| {
        vec![
            json!(["flow", "confirm", code]),
            await_flow(end),
            json!(["progress"]),
        ]
    };
    actions.extend(run_flow("code", "code"));
    actions.extend(confirm("1", "failed"));
    actions.extend(confirm("2", "done"));
    actions.extend(confirm("3", "done"));
    actions.extend(run_flow("code", "code"));
    actions.extend(confirm("4", "done"));
    actions.extend(run_flow("code", "code"));
    actions.extend(confirm("5", "failed"));
    actions.extend(confirm("6", "failed"));
    for _ in 0..3 {
        actions.extend(run_flow("code", "failed"));
    }
    actions.extend(run_flow("code", "code"));
    actions.extend(run_flow("cancel", "idle"));
    actions.extend(confirm("7", "idle"));
    actions.push(json!(["requests", CODE]));
    actions.push(json!(["requests", CONFIRM]));
    let trace = run(flows(actions));
    let full = progress(json!(["code", "sms(length: 5)", 1, 60]));
    let bare = progress(json!(["code", "sms(length: 5)", null, null]));
    let failed = |failure: &str| progress(json!(["failed", failure]));
    let main = progress(json!(["done", "thisIsMainDevice"]));
    assert_eq!(
        trace[..15],
        [
            full,
            failed("invalidCode"),
            main.clone(),
            main,
            bare.clone(),
            progress(json!(["done", "anotherIsMainDevice"])),
            bare.clone(),
            failed("codeExpired"),
            failed("codeExpired"),
            failed("failed"),
            failed("tooManyAttempts(seconds: 5)"),
            failed("senderMismatch"),
            bare,
            progress(json!(["idle"])),
            progress(json!(["idle"])),
        ]
    );
    let request = words(&[0x8fc93f87, 0xf1313709, 0]);
    assert_eq!(trace[15], json!(vec![request; 7]));
    let sent: Vec<Vec<u8>> = ["1", "2", "4", "5"]
        .iter()
        .map(|code| [words(&[0x5a552844, 0]), text("hash"), text(code)].concat())
        .collect();
    assert_eq!(trace[16], json!(sent));
}

#[test]
fn a_challenge_expires_on_its_own_or_when_it_is_sent_again() {
    let mut actions = vec![
        json!([
            "reply",
            OUTBOUND,
            [challenge("a", &["1"], 2), challenge("b", &["1"], 5)]
        ]),
        json!(["reply", POLL, ["SIM_BIND_SENDER_MISMATCH"]]),
    ];
    actions.extend(run_flow("outbound", "sms"));
    actions.push(await_flow("failed"));
    actions.push(json!(["progress"]));
    actions.extend(run_flow("reopen", "failed"));
    actions.extend(run_flow("outbound", "sms"));
    actions.extend([composer(2, true), await_flow("failed"), json!(["progress"])]);
    actions.push(json!(["awaitLog", 3.2]));
    actions.push(json!(["progress"]));
    actions.extend(run_flow("reopen", "failed"));
    actions.extend(run_flow("reopen", "failed"));
    actions.push(json!(["count", POLL]));
    let trace = run(flows(actions));
    let expired = progress(json!(["failed", "smsExpired"]));
    let mismatch = progress(json!(["failed", "senderMismatch"]));
    assert_eq!(trace[1], expired);
    assert_eq!(trace[2], expired);
    assert_eq!(trace[4], mismatch);
    assert_eq!(trace[5], mismatch);
    assert_eq!(trace[6], expired);
    assert_eq!(trace[7], expired);
    assert_eq!(trace[8], 1);
}

#[test]
fn polling_ends_on_a_pushed_state_that_proves_the_binding_or_on_cancel() {
    let mut actions = vec![
        json!(["phone", "+919999999999"]),
        json!(["config", {"sim_bind_diagnostics": false}]),
        json!(["start", [100.0, 100.0, 5.0, 3600.0]]),
        json!([
            "reply",
            OUTBOUND,
            [
                challenge("a", &["1"], 600),
                challenge("b", &["1"], 600),
                challenge("c", &["1"], 600)
            ]
        ]),
    ];
    let push = |flags: u32| vec![json!(["push", state(flags)]), json!(["progress"])];
    actions.extend(run_flow("outbound", "sms"));
    actions.extend(push(MAIN));
    actions.extend([composer(1, true), json!(["progress"])]);
    actions.extend(push(1));
    actions.extend(push(MAIN | RESTRICTED));
    actions.extend(run_flow("outbound", "sms"));
    actions.extend([composer(2, true), json!(["progress"])]);
    actions.extend(push(MAIN | RESTRICTED));
    actions.extend(push(MAIN | LIMITED));
    actions.extend(push(MAIN));
    actions.extend(run_flow("outbound", "sms"));
    actions.extend([composer(3, true), json!(["progress"])]);
    actions.extend(run_flow("cancel", "idle"));
    actions.extend(run_flow("reopen", "idle"));
    actions.extend([composer(3, true), json!(["progress"])]);
    actions.push(json!(["count", POLL]));
    let trace = run(actions);
    let waiting =
        |id: i64, token: &str, polling: bool| progress(json!(["sms", id, token, "1", polling]));
    let main = progress(json!(["done", "thisIsMainDevice"]));
    let idle = progress(json!(["idle"]));
    assert_eq!(
        trace[..],
        [
            waiting(1, "a", false),
            waiting(1, "a", false),
            waiting(1, "a", true),
            waiting(1, "a", true),
            main.clone(),
            waiting(2, "b", false),
            waiting(2, "b", true),
            waiting(2, "b", true),
            waiting(2, "b", true),
            main,
            waiting(3, "c", false),
            waiting(3, "c", true),
            idle.clone(),
            idle.clone(),
            idle,
            json!(0),
        ]
    );
}

#[test]
fn a_removed_account_fails_every_flow_without_a_request() {
    let mut actions = vec![
        json!(["check", [matched(), matched()]]),
        json!(["removeAccount"]),
    ];
    for kind in ["outbound", "code", "native", "report"] {
        actions.extend(run_flow(kind, "failed"));
    }
    for method in [OUTBOUND, CODE, NONCE, REPORT] {
        actions.push(json!(["count", method]));
    }
    let trace = run(flows(actions));
    let failed = progress(json!(["failed", "failed"]));
    assert_eq!(
        trace[..4],
        [failed.clone(), failed.clone(), failed.clone(), failed]
    );
    assert_eq!(trace[4..], [json!(0), json!(0), json!(0), json!(0)]);
}
