use serde_json::{json, Value};

const GET: &str = "account.getSimBindState";

fn run(actions: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    let out = crate::common::batch("linked-net_sim_reports", &[json!({"actions": actions})]);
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

const RESTRICTED: u32 = 32;
const MAIN: u32 = 1 | 2;
const REPORT: &str = "account.reportSimStatus";
const NONCE: &str = "account.requestSimBindNative";
const SEQ: u64 = 1_000_000_000;

fn next(flags: u32, next_check: u32) -> Vec<u8> {
    updates(&[sim_state(flags, None, None, Some(next_check), None)])
}

fn report(trigger: &str, seq: u64) -> Vec<u8> {
    let mut data = words(&[0x22875ffe, 0xbecc02d8, 0xc0, 0x52a9fe38]);
    data.extend(text(trigger));
    data.extend(seq.to_le_bytes());
    data.extend(words(&[77]));
    data.extend(text("authorized"));
    data.extend(text("available_high"));
    data
}

fn routine() -> Value {
    json!(["authorized", "authorized", "availableHigh", false, 77])
}

fn thrown() -> Value {
    json!([null, null, null, false, 77])
}

fn prepared(saved: Value) -> Vec<Value> {
    vec![
        json!(["phone", "+1"]),
        json!(["config", {"sim_bind_diagnostics": false}]),
        json!(["saveState", saved]),
    ]
}

fn start() -> Value {
    json!(["start", [1.0, 100.0, 1.0, 3600.0]])
}

fn main_device() -> Value {
    json!({"bound": true, "primary": true})
}

fn toggle() -> [Value; 2] {
    [json!(["foreground", false]), json!(["foreground", true])]
}

fn sent(count: usize) -> [Value; 2] {
    [
        json!(["awaitRequests", REPORT, count]),
        json!(["awaitLog", 0.1]),
    ]
}

fn running(value: bool) -> Value {
    json!(["running", value])
}

fn checked() -> Value {
    json!(["check", "+1", false])
}

fn done(label: &str) -> Value {
    json!(["pushDone", label])
}

#[test]
fn the_launch_report_goes_once_and_a_return_reports_again_after_an_hour() {
    let mut actions = prepared(main_device());
    actions.extend([
        json!([
            "reply",
            REPORT,
            [
                answer(state(MAIN)),
                answer(updates(&[])),
                "FLOOD_WAIT_100",
                "OTHER_ERROR",
                "SIM_BIND_NOT_IN_SCOPE"
            ]
        ]),
        json!([
            "check",
            [routine(), routine(), routine(), routine(), routine()]
        ]),
        start(),
    ]);
    actions.extend(sent(1));
    actions.push(json!(["log"]));
    actions.push(json!(["savedLineage"]));
    actions.push(json!(["foreground", true]));
    actions.extend(toggle());
    actions.push(json!(["count", REPORT]));
    actions.push(json!(["clock", 1_003_600]));
    actions.extend(toggle());
    actions.extend(sent(2));
    actions.push(json!(["savedLineage"]));
    actions.push(json!(["clock", 1_007_200]));
    actions.extend(toggle());
    actions.extend(sent(3));
    actions.extend(toggle());
    actions.push(json!(["count", REPORT]));
    actions.push(json!(["clock", 1_007_301]));
    actions.extend(toggle());
    actions.extend(sent(4));
    actions.push(json!(["savedLineage"]));
    actions.extend(toggle());
    actions.extend(sent(5));
    actions.push(json!(["clock", 1_020_000]));
    actions.extend(toggle());
    actions.push(json!(["log"]));
    actions.push(json!(["pushReport", "stopped"]));
    actions.push(json!(["log"]));
    actions.push(json!(["requests", REPORT]));
    let trace = run(actions);
    assert_eq!(trace[0], json!([running(true), checked(), running(false)]));
    assert_eq!(trace[1], json!([SEQ, null, 1_000_000]));
    assert_eq!(trace[2], 1);
    assert_eq!(trace[3], json!([1_003_600_000u64, null, 1_003_600]));
    assert_eq!(trace[4], 3);
    assert_eq!(trace[5], json!([1_007_301_000u64, null, 1_003_600]));
    let once = [running(true), checked(), running(false)];
    assert_eq!(
        trace[6],
        json!((0..4).flat_map(|_| once.clone()).collect::<Vec<_>>())
    );
    assert_eq!(
        trace[7],
        json!([running(true), running(false), done("stopped")])
    );
    assert_eq!(
        trace[8],
        json!([
            report("launch", SEQ),
            report("resume", 1_003_600_000),
            report("resume", 1_007_200_000),
            report("resume", 1_007_301_000),
            report("resume", 1_007_301_001),
        ])
    );
}

#[test]
fn a_push_reports_at_most_once_a_minute_and_completes_after_its_wait() {
    let mut actions = prepared(main_device());
    actions.extend([
        json!(["lineage", null, null, 1_000_000]),
        json!(["reply", REPORT, [answer(state(MAIN))]]),
        json!(["check", [routine(), thrown()]]),
        start(),
        json!(["pushReport", "first"]),
    ]);
    actions.extend(sent(1));
    actions.extend([
        json!(["log"]),
        json!(["pushReport", "soon"]),
        json!(["log"]),
        json!(["clock", 1_000_060]),
        json!(["pushReport", "thrown"]),
        json!(["awaitLog", 0.1]),
        json!(["log"]),
        json!(["savedLineage"]),
        json!(["pushReport", "unanswered"]),
        json!(["awaitLog", 1.3]),
        json!(["log"]),
        json!(["pushReport", "busy"]),
        json!(["log"]),
        json!(["pushDisposedBeforeStart", "disposed"]),
        json!(["log"]),
        json!(["count", REPORT]),
    ]);
    let trace = run(actions);
    assert_eq!(
        trace[0],
        json!([running(true), checked(), running(false), done("first")])
    );
    assert_eq!(
        trace[1],
        json!([running(true), running(false), done("soon")])
    );
    assert_eq!(
        trace[2],
        json!([running(true), checked(), running(false), done("thrown")])
    );
    assert_eq!(trace[3], json!([SEQ, null, 1_000_000]));
    assert_eq!(
        trace[4],
        json!([running(true), checked(), done("unanswered")])
    );
    assert_eq!(trace[5], json!([done("busy")]));
    assert_eq!(trace[6], json!([done("disposed"), running(false)]));
    assert_eq!(trace[7], 1);
}

#[test]
fn a_due_next_check_is_reported_once_per_value() {
    let mut actions = prepared(json!({"bound": true, "primary": true, "nextCheck": 999_999}));
    actions.extend([
        json!([
            "reply",
            REPORT,
            [
                answer(next(MAIN, 1_000_002)),
                "OTHER_ERROR",
                answer(state(MAIN))
            ]
        ]),
        json!(["check", [routine(), thrown(), routine(), routine()]]),
        start(),
    ]);
    actions.extend(sent(1));
    actions.extend([
        json!(["savedLineage"]),
        json!(["clock", 1_000_002]),
        json!(["awaitLog", 2.6]),
        json!(["savedLineage"]),
        json!(["push", next(MAIN, 1_000_002)]),
        json!(["count", REPORT]),
        json!(["push", next(MAIN, 999_000)]),
    ]);
    actions.extend(sent(2));
    actions.extend([
        json!(["savedLineage"]),
        json!(["push", next(MAIN | RESTRICTED, 999_001)]),
        json!(["count", REPORT]),
        json!(["push", next(MAIN, 1_000_100)]),
        json!(["push", state(MAIN)]),
        json!(["count", REPORT]),
        json!(["push", next(MAIN, 999_001)]),
    ]);
    actions.extend(sent(3));
    actions.extend([json!(["savedLineage"]), json!(["requests", REPORT])]);
    let trace = run(actions);
    assert_eq!(trace[0], json!([SEQ, 999_999, 1_000_000]));
    assert_eq!(trace[1], json!([SEQ, 1_000_002, 1_000_000]));
    assert_eq!(trace[2], 1);
    assert_eq!(trace[3], json!([1_000_002_000u64, 999_000, 1_000_000]));
    assert_eq!(trace[4], 2);
    assert_eq!(trace[5], 2);
    assert_eq!(trace[6], json!([1_000_002_001u64, 999_001, 1_000_002]));
    assert_eq!(
        trace[7],
        json!([
            report("daily", SEQ),
            report("daily", 1_000_002_000),
            report("daily", 1_000_002_001),
        ])
    );
}

#[test]
fn only_a_main_device_with_a_checker_and_a_phone_reports_and_never_during_a_flow() {
    let mut actions = vec![
        json!(["phone", ""]),
        json!(["config", {"sim_bind_diagnostics": false}]),
        json!(["saveState", {"bound": true}]),
        json!(["noChecker"]),
        json!(["reply", REPORT, [answer(state(MAIN)), answer(state(MAIN))]]),
        json!(["check", [routine(), routine()]]),
        start(),
        json!(["push", state(1)]),
        json!(["count", REPORT]),
        json!(["push", state(MAIN)]),
        json!(["count", REPORT]),
        json!(["withChecker"]),
        json!(["count", REPORT]),
        json!(["phone", "+1"]),
    ];
    actions.extend(sent(1));
    actions.extend([
        json!(["log"]),
        json!(["foreground", true]),
        json!(["clock", 1_003_601]),
        json!(["flow", "native"]),
    ]);
    actions.extend(toggle());
    actions.extend([
        json!(["pushReport", "during"]),
        json!(["count", REPORT]),
        json!(["flow", "cancel"]),
        json!(["log"]),
    ]);
    actions.extend(toggle());
    actions.extend(sent(2));
    actions.push(json!(["requests", REPORT]));
    let trace = run(actions);
    assert_eq!(trace[0], 0);
    assert_eq!(trace[1], 0);
    assert_eq!(trace[2], 0);
    assert_eq!(trace[3], json!([running(true), checked(), running(false)]));
    assert_eq!(trace[4], 1);
    assert_eq!(
        trace[5],
        json!([running(true), done("during"), running(false)])
    );
    assert_eq!(
        trace[6],
        json!([report("launch", SEQ), report("resume", 1_003_601_000)])
    );
}

#[test]
fn a_stale_state_is_asked_for_again_on_return_while_the_switch_is_on() {
    let mut actions = prepared(json!({"bound": true}));
    actions.extend([
        json!([
            "reply",
            GET,
            [answer(state(1)), answer(state(1)), answer(state(1))]
        ]),
        start(),
        json!(["foreground", true]),
    ]);
    actions.extend(toggle());
    actions.extend([
        json!(["count", GET]),
        json!(["config", {"sim_bind_enabled": true, "sim_bind_diagnostics": false}]),
        json!(["awaitRequests", GET, 1]),
        json!(["awaitLog", 0.1]),
    ]);
    actions.extend(toggle());
    actions.extend([json!(["count", GET]), json!(["clock", 1_003_600])]);
    actions.extend(toggle());
    actions.extend([json!(["count", GET]), json!(["clock", 1_003_601])]);
    actions.extend(toggle());
    actions.extend([
        json!(["awaitRequests", GET, 2]),
        json!(["awaitLog", 0.1]),
        json!(["clock", 999_000]),
    ]);
    actions.extend(toggle());
    actions.extend([
        json!(["awaitRequests", GET, 3]),
        json!(["awaitLog", 0.1]),
        json!(["count", GET]),
        json!(["requests", GET]),
    ]);
    let trace = run(actions);
    assert_eq!(trace[0], 0);
    assert_eq!(trace[1], 1);
    assert_eq!(trace[2], 1);
    assert_eq!(trace[3], 3);
    let request = words(&[0x4e8a6aad]);
    assert_eq!(trace[4], json!(vec![request; 3]));
}

#[test]
fn a_push_before_the_inputs_waits_for_them_and_one_after_the_context_completes() {
    let mut actions = prepared(main_device());
    actions.extend([
        json!(["lineage", null, null, 1_000_000]),
        json!(["reply", REPORT, [answer(state(MAIN))]]),
        json!(["check", [routine()]]),
        json!(["startWithPush", [1.0, 100.0, 5.0, 3600.0], "early"]),
    ]);
    actions.extend(sent(1));
    actions.extend([
        json!(["log"]),
        json!(["pushAfterDrop", "late"]),
        json!(["log"]),
        json!(["requests", REPORT]),
    ]);
    let trace = run(actions);
    assert_eq!(
        trace[0],
        json!([running(true), checked(), running(false), done("early")])
    );
    assert_eq!(trace[1], json!([done("late")]));
    assert_eq!(trace[2], json!([report("push", SEQ)]));
}
