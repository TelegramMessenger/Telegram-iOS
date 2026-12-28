use serde_json::{json, Value};

const GET: &str = "account.getSimBindState";

fn run(actions: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    let out = crate::common::batch("linked-net_sim_bind", &[json!({"actions": actions})]);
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

#[test]
fn server_state_decodes_every_flag_and_the_last_update_wins() {
    let trace = run(vec![json!([
        "decode",
        [
            updates(&[sim_state(0, None, None, None, None)]),
            updates(&[sim_state(
                1 | 2 | 4 | 16 | 32 | 64,
                Some(100),
                Some(0x22e0aff0),
                Some(200),
                Some(7)
            )]),
            updates(&[sim_state(1, None, Some(0xdd3bb089), None, None)]),
            updates(&[
                sim_state(2, None, Some(0x6c329f87), None, None),
                sim_state(4, Some(9), None, None, None)
            ]),
            updates(&[])
        ]
    ])]);
    assert_eq!(
        trace[0],
        json!([
            ["[]", null, null, null],
            ["[bound,primary,weak,until_date,required,restricted,limited,prompt=permission,next_check,last_seq]", 100, 200, 7],
            ["[bound,prompt=warning]", null, null, null],
            ["[weak,until_date]", 9, null, null],
            null
        ])
    );
}

#[test]
fn probe_delays_start_at_zero_and_double_only_right_after_a_release() {
    let trace = run(vec![json!([
        "delays",
        [
            [0.0, null],
            [8.0, 60.0],
            [0.0, 0.0],
            [1.0, 59.0],
            [2.0, 1.0],
            [40.0, 1.0],
            [0.25, 1.0]
        ]
    ])]);
    assert_eq!(trace[0], json!([0, 0, 1, 2, 4, 60, 1]));
}

#[test]
fn switches_follow_the_app_configuration_and_the_debug_overrides() {
    let trace = run(vec![
        json!(["switches"]),
        json!(["config", {}]),
        json!(["switches"]),
        json!(["config", {"sim_bind_enabled": true, "sim_bind_native": "yes", "sim_bind_prompt_interval": 60.5, "sim_bind_diagnostics": 1}]),
        json!(["switches"]),
        json!(["config", {"sim_bind_enabled": 0, "sim_bind_native": true, "sim_bind_prompt_interval": "0", "sim_bind_diagnostics": "false"}]),
        json!(["switches"]),
        json!(["simulate", "ui", "on"]),
        json!(["switches"]),
        json!(["simulate", "ui", "onNative"]),
        json!(["simulate", "diagnostics", true]),
        json!(["switches"]),
        json!(["simulate", "freeze", true]),
        json!(["simulate", "limited", true]),
        json!(["simulate", "role", "anotherDevice"]),
        json!(["simulate", "prompt", "bind"]),
        json!(["debugValues"]),
    ]);
    assert_eq!(
        &trace[..6],
        &[
            json!([false, false, 86400, null]),
            json!([false, false, 86400, false]),
            json!([true, true, 60, true]),
            json!([false, false, 86400, false]),
            json!([true, false, 86400, false]),
            json!([true, true, 86400, true]),
        ]
    );
    let values = json!([true, true, "anotherDevice", "bind", "onNative", true]);
    assert_eq!(&trace[6..8], &[values.clone(), values]);
}

#[test]
fn the_debug_overlay_replaces_only_what_is_simulated() {
    let trace = run(vec![
        json!(["overlay", true, false, null, null, false]),
        json!(["overlay", false, false, null, null, false]),
        json!(["overlay", false, true, null, null, false]),
        json!(["overlay", true, true, "noMainDevice", "warning", true]),
        json!(["overlay", true, false, "anotherDevice", null, true]),
        json!(["overlay", false, false, "thisDevice", "bind", false]),
    ]);
    assert_eq!(
        trace,
        vec![
            json!("[bound,primary,weak,until_date,limited]"),
            json!([true, true, false]),
            json!(null),
            json!(null),
            json!("[required,restricted]"),
            json!([false, false, true]),
            json!("[weak,until_date,required,restricted,prompt=warning]"),
            json!([false, false, true]),
            json!("[bound,weak,until_date,required,limited]"),
            json!([true, false, true]),
            json!("[bound,primary,prompt=bind]"),
            json!([true, true, false]),
        ]
    );
}

const STATUS: &str = "account.updateStatus";
const TYPING: &str = "messages.setTyping";
const RESTRICTED: u32 = 32;
const LIMITED: u32 = 64;
const MAIN: u32 = 1 | 2;

fn required() -> Value {
    json!({"code": 401, "error": "SIM_BIND_REQUIRED"})
}

fn limited() -> Value {
    json!({"code": 403, "error": "SIM_BIND_LIMITED"})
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

#[test]
fn a_frozen_request_waits_probes_and_is_sent_again_after_an_unrestricted_state() {
    let mut actions = vec![
        json!(["reply", STATUS, [required(), done()]]),
        json!([
            "reply",
            GET,
            [answer(state(RESTRICTED)), answer(state(MAIN))]
        ]),
    ];
    actions.extend(started(false));
    actions.extend(vec![
        json!(["seen"]),
        json!(["request", "status", "status"]),
        json!(["awaitRequests", GET, 1]),
        json!(["seen"]),
        json!(["state"]),
        json!(["saved"]),
        json!(["gate"]),
        json!(["log"]),
        json!(["foreground", false]),
        json!(["count", GET]),
        json!(["foreground", true]),
        json!(["awaitRequests", STATUS, 2]),
        json!(["gate"]),
        json!(["seen"]),
        json!(["log"]),
        json!(["foreground", false]),
        json!(["foreground", true]),
        json!(["reset"]),
        json!(["online", true]),
        json!(["requests", GET]),
        json!(["requests", STATUS]),
    ]);
    let trace = run(actions);
    assert_eq!(trace[0], json!([null, null, null]));
    assert_eq!(trace[1], json!(["[restricted]", "[restricted]", 1000000]));
    assert_eq!(trace[2], json!("[restricted]"));
    assert_eq!(trace[3], json!("[restricted]"));
    assert_eq!(trace[4], json!([true, false]));
    assert_eq!(trace[5], json!([]));
    assert_eq!(trace[6], 1);
    assert_eq!(trace[7], json!([false, false]));
    assert_eq!(
        trace[8],
        json!(["[bound,primary]", "[bound,primary]", 1000000])
    );
    assert_eq!(trace[9], json!([["answered", "status"]]));
    assert_eq!(trace[10], json!([get_request(), get_request()]));
    let status = words(&[0x6628562c, 0x997275b5]);
    assert_eq!(trace[11], json!([status, status]));
}

#[test]
fn failed_probes_back_off_while_held_and_stop_once_nothing_waits() {
    let mut actions = vec![
        json!(["reply", STATUS, [required(), done()]]),
        json!([
            "reply",
            GET,
            [
                "INTERNAL",
                answer(updates(&[])),
                answer(state(0)),
                "INTERNAL"
            ]
        ]),
    ];
    actions.extend(started(false));
    actions.extend(vec![
        json!(["probeState", "idle"]),
        json!(["count", GET]),
        json!(["log"]),
        json!(["request", "status", "status"]),
        json!(["awaitRequests", GET, 2]),
        json!(["awaitLog", 0.4]),
        json!(["count", GET]),
        json!(["awaitRequests", GET, 3]),
        json!(["awaitRequests", STATUS, 2]),
        json!(["gate"]),
        json!(["probeState", "again"]),
        json!(["awaitLog", 1.3]),
        json!(["count", GET]),
        json!(["log"]),
        json!(["close"]),
        json!(["probeState", "closed"]),
        json!(["log"]),
    ]);
    let trace = run(actions);
    assert_eq!(trace[0], 1);
    assert_eq!(trace[1], json!([["probed", "idle", null]]));
    assert_eq!(trace[2], 2);
    assert_eq!(trace[3], json!([false, false]));
    assert_eq!(trace[4], 4);
    assert_eq!(
        trace[5],
        json!([["answered", "status"], ["probed", "again", null]])
    );
    assert_eq!(trace[6], json!([["probed", "closed", null]]));
}

#[test]
fn limited_refusals_toast_probe_once_and_resend_when_the_limit_lifts() {
    let mut actions = vec![
        json!([
            "reply",
            TYPING,
            [limited(), limited(), done(), done(), limited(), done()]
        ]),
        json!(["reply", GET, [answer(state(LIMITED)), answer(state(0))]]),
    ];
    actions.extend(started(false));
    actions.extend(vec![
        json!(["request", "first", "send"]),
        json!(["awaitRequests", GET, 1]),
        json!(["gate"]),
        json!(["request", "second", "send"]),
        json!(["count", GET]),
        json!(["gate"]),
        json!(["log"]),
        json!(["push", state(0)]),
        json!(["awaitRequests", TYPING, 4]),
        json!(["gate"]),
        json!(["log"]),
        json!(["request", "third", "send"]),
        json!(["count", GET]),
        json!(["awaitRequests", GET, 2]),
        json!(["awaitRequests", TYPING, 6]),
        json!(["gate"]),
        json!(["log"]),
        json!(["saved"]),
    ]);
    let trace = run(actions);
    assert_eq!(trace[0], json!([false, true]));
    assert_eq!(trace[1], 1);
    assert_eq!(trace[2], json!([false, true]));
    assert_eq!(trace[3], json!(["limitedEvent", "limitedEvent"]));
    assert_eq!(trace[4], json!([false, false]));
    assert_eq!(
        trace[5],
        json!([["answered", "first"], ["answered", "second"]])
    );
    assert_eq!(trace[6], 1);
    assert_eq!(trace[7], json!([false, false]));
    assert_eq!(trace[8], json!(["limitedEvent", ["answered", "third"]]));
    assert_eq!(trace[9], json!("[]"));
}

#[test]
fn a_saved_restriction_asks_the_server_at_launch_and_pushes_are_applied_and_saved() {
    for (saved, probes, known) in [
        (json!({"restricted": true}), 1, "[restricted]"),
        (json!({"limited": true}), 1, "[limited]"),
        (
            json!({"bound": true, "primary": true, "prompt": "bind", "until": 5, "nextCheck": 9, "lastSeq": 3}),
            0,
            "[bound,primary,until_date,prompt=bind,next_check,last_seq]",
        ),
    ] {
        let mut actions = vec![json!(["saveState", saved])];
        actions.extend(started(false));
        actions.extend(vec![
            json!(["settle"]),
            json!(["count", GET]),
            json!(["seen"]),
            json!(["state"]),
            json!(["push", null]),
            json!(["push", updates(&[])]),
            json!(["seen"]),
            json!([
                "push",
                updates(&[sim_state(
                    MAIN,
                    Some(11),
                    Some(0x22e0aff0),
                    Some(12),
                    Some(13)
                )])
            ]),
            json!(["seen"]),
            json!(["state"]),
            json!(["saved"]),
        ]);
        let trace = run(actions);
        assert_eq!(trace[0], probes, "{known}");
        assert_eq!(trace[1], json!([null, known, null]));
        assert_eq!(trace[2], json!(null));
        assert_eq!(trace[3], json!([null, known, null]));
        let fresh = "[bound,primary,until_date,prompt=permission,next_check,last_seq]";
        assert_eq!(trace[4], json!([fresh, fresh, 1000000]));
        assert_eq!(trace[5], json!(fresh));
        assert_eq!(trace[6], json!(fresh));
    }
}

#[test]
fn simulated_restrictions_are_published_but_never_saved_and_ask_again_when_turned_off() {
    let mut actions = vec![
        json!(["reply", STATUS, [done()]]),
        json!(["reply", "messages.forwardMessages", [answer(updates(&[]))]]),
        json!([
            "reply",
            GET,
            [
                answer(state(MAIN)),
                answer(state(MAIN)),
                answer(state(MAIN)),
                answer(state(MAIN))
            ]
        ]),
    ];
    actions.extend(started(false));
    actions.extend(vec![
        json!(["simulate", "freeze", true]),
        json!(["request", "status", "status"]),
        json!(["awaitRequests", GET, 1]),
        json!(["state"]),
        json!(["seen"]),
        json!(["saved"]),
        json!(["gate"]),
        json!(["simulate", "freeze", false]),
        json!(["awaitRequests", STATUS, 1]),
        json!(["state"]),
        json!(["gate"]),
        json!(["simulate", "limited", true]),
        json!(["request", "send", "forward"]),
        json!(["awaitRequests", GET, 3]),
        json!(["awaitLog", 0.1]),
        json!(["state"]),
        json!(["saved"]),
        json!(["gate"]),
        json!(["simulate", "limited", false]),
        json!(["awaitRequests", "messages.forwardMessages", 1]),
        json!(["awaitLog", 0.1]),
        json!(["count", GET]),
        json!(["gate"]),
        json!(["state"]),
        json!(["log"]),
    ]);
    let trace = run(actions);
    assert_eq!(trace[0], json!("[bound,primary,restricted]"));
    assert_eq!(trace[1][0], json!("[bound,primary]"));
    assert_eq!(trace[2], json!("[bound,primary]"));
    assert_eq!(trace[3], json!([true, false]));
    assert_eq!(trace[4], json!("[bound,primary]"));
    assert_eq!(trace[5], json!([false, false]));
    assert_eq!(trace[6], json!("[bound,primary,limited]"));
    assert_eq!(trace[7], json!("[bound,primary]"));
    assert_eq!(trace[8], json!([false, true]));
    assert_eq!(trace[9], 4);
    assert_eq!(trace[10], json!([false, false]));
    assert_eq!(trace[11], json!("[bound,primary]"));
    assert_eq!(
        trace[12],
        json!([
            ["answered", "status"],
            "limitedEvent",
            ["answered", "send"]
        ])
    );
}
