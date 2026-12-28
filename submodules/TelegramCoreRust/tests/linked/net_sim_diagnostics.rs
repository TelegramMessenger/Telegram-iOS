use serde_json::{json, Value};

const GET: &str = "account.getSimBindState";

fn run(actions: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    let out = crate::common::batch("linked-net_sim_diagnostics", &[json!({"actions": actions})]);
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
const LIMITED: u32 = 64;
const MAIN: u32 = 1 | 2;
const BIND_PROMPT: u32 = 0x6c329f87;
const REPORT: &str = "account.reportSimStatus";
const OUTBOUND: &str = "account.requestSimBindOutbound";
const DIAGNOSTICS: &str = "account.reportSimBindDiagnostics";
const LOGOUT: &str = "auth.logOut";

fn config(value: Value) -> Value {
    json!(["config", {"sim_bind_diagnostics": value}])
}

fn start() -> Value {
    json!(["start", [1.0, 100.0, 1.0, 3600.0]])
}

fn prompted() -> Vec<u8> {
    updates(&[sim_state(0, None, Some(BIND_PROMPT), None, None)])
}

fn push(data: Vec<u8>) -> Value {
    json!(["push", data])
}

fn id(index: usize) -> String {
    format!("id{:014}", index)
}

struct Sent {
    flags: u32,
    id: usize,
    correlation: Option<usize>,
    trigger: &'static str,
    network: &'static str,
    date: u32,
    tail: Vec<Vec<u8>>,
}

impl Sent {
    fn bytes(&self) -> Vec<u8> {
        let mut data = words(&[0xca57b6f6, self.flags]);
        data.extend(text(&id(self.id)));
        if let Some(value) = self.correlation {
            data.extend(text(&id(value)));
        }
        data.extend(text(self.trigger));
        data.extend(text(self.network));
        data.extend(words(&[self.date, 0x1cb5c415, 0, 0]));
        for part in &self.tail {
            data.extend(part);
        }
        data
    }
}

fn batch(events: &[Sent]) -> Vec<u8> {
    let mut data = words(&[0x012573e2, 0x1cb5c415, events.len() as u32]);
    for event in events {
        data.extend(event.bytes());
    }
    data
}

fn event(
    trigger: &str,
    date: u32,
    reason: &str,
    ui: &str,
    correlation: Value,
    background: Value,
    checked: bool,
    cached: Value,
    outcome: Value,
) -> Value {
    json!([
        trigger,
        "wifi",
        date,
        reason,
        ui,
        correlation,
        background,
        checked,
        cached,
        outcome
    ])
}

fn offline(mut value: Value) -> Value {
    value[1] = json!("offline");
    value
}

#[test]
fn observations_wait_for_the_switch_and_are_sent_once_it_is_on() {
    let trace = run(vec![
        json!(["diagnosticsQueue", {"events": [], "pendingLogin": true}]),
        json!(["saveState", {"restricted": true}]),
        json!(["reply", GET, [answer(state(RESTRICTED))]]),
        json!(["reply", DIAGNOSTICS, [answer(updates(&[]))]]),
        start(),
        json!(["awaitRequests", GET, 1]),
        json!(["awaitLog", 0.1]),
        json!(["queue"]),
        config(json!(true)),
        json!(["awaitRequests", DIAGNOSTICS, 1]),
        json!(["awaitLog", 0.2]),
        json!(["diagnosticsWire"]),
        json!(["queue"]),
    ]);
    assert_eq!(trace[0], json!([[], null, null, null, true, null]));
    let login = Sent {
        flags: 0x203,
        id: 0,
        correlation: None,
        trigger: "login",
        network: "wifi",
        date: 1_000_000,
        tail: vec![words(&[0])],
    };
    let shown = Sent {
        flags: 0x4033,
        id: 1,
        correlation: Some(2),
        trigger: "recovery",
        network: "wifi",
        date: 1_000_000,
        tail: vec![text("cached_server_state"), text("verify_shown")],
    };
    assert_eq!(trace[1], json!([batch(&[login, shown])]));
    assert_eq!(
        trace[2],
        json!([[], "restricted", 1_000_000, null, false, [2, "restricted"]])
    );
}

#[test]
fn an_off_or_withdrawn_switch_keeps_the_episode_but_records_and_sends_nothing() {
    let trace = run(vec![
        json!(["diagnosticsQueue", {"events": [], "pendingLogin": true}]),
        config(json!(false)),
        start(),
        json!(["diagnosticsForeground", true]),
        push(state(RESTRICTED)),
        json!(["queue"]),
        push(state(0)),
        push(prompted()),
        json!(["promptShown"]),
        json!(["queue"]),
        config(json!(true)),
        json!(["awaitLog", 0.1]),
        json!(["config", null]),
        json!(["awaitLog", 0.1]),
        push(state(LIMITED)),
        json!(["queue"]),
        json!(["count", DIAGNOSTICS]),
    ]);
    assert_eq!(
        trace[0],
        json!([[], null, 1_000_000, null, false, [0, "restricted"]])
    );
    assert_eq!(
        trace[1],
        json!([[], null, 1_000_000, null, false, [1, "prompt"]])
    );
    assert_eq!(
        trace[2],
        json!([[], null, 1_000_000, null, false, [1, "limited"]])
    );
    assert_eq!(trace[3], 0);
}

#[test]
fn episodes_prompts_flows_and_checks_are_recorded_with_their_correlation() {
    let trace = run(vec![
        json!(["phone", "+1"]),
        config(json!(true)),
        json!(["reply", OUTBOUND, ["FLOOD_WAIT_5"]]),
        json!(["reply", REPORT, [answer(state(0))]]),
        json!([
            "check",
            [["authorized", "notAuthorized", "availableHigh", true, 77]]
        ]),
        start(),
        json!(["diagnosticsForeground", true]),
        push(state(RESTRICTED)),
        json!(["clock", 1_000_010]),
        push(state(LIMITED)),
        json!(["clock", 1_000_030]),
        push(state(0)),
        push(prompted()),
        json!(["promptShown"]),
        push(prompted()),
        json!(["clock", 1_000_040]),
        push(state(0)),
        json!(["diagnosticsForeground", false]),
        push(prompted()),
        json!(["promptShown"]),
        json!(["queue"]),
        json!(["clock", 1_000_100]),
        json!(["diagnosticsForeground", true]),
        json!(["network", "none"]),
        json!(["flow", "outbound"]),
        json!(["awaitFlow", "failed"]),
        json!(["awaitLog", 0.1]),
        push(state(0)),
        push(state(RESTRICTED)),
        json!(["flow", "report"]),
        json!(["awaitFlow", "done"]),
        json!(["awaitLog", 0.1]),
        json!(["queue"]),
    ]);
    let none = Value::Null;
    let mut events = vec![
        event(
            "recovery",
            1_000_000,
            "-",
            "verify_shown",
            json!(0),
            none.clone(),
            false,
            none.clone(),
            none.clone(),
        ),
        event(
            "recovery",
            1_000_030,
            "-",
            "cleared_auto",
            json!(0),
            none.clone(),
            false,
            json!(20),
            none.clone(),
        ),
        event(
            "bind",
            1_000_030,
            "-",
            "verify_shown",
            json!(1),
            none.clone(),
            false,
            json!(0),
            none.clone(),
        ),
        event(
            "bind",
            1_000_040,
            "-",
            "cleared_auto",
            json!(1),
            none.clone(),
            false,
            json!(10),
            none.clone(),
        ),
    ];
    assert_eq!(
        trace[0],
        json!([events, null, 1_000_040, null, false, null])
    );
    let flood = json!("error:FLOOD_WAIT_5");
    events.push(event(
        "bind",
        1_000_100,
        "-",
        "verify_shown",
        json!(2),
        none.clone(),
        false,
        json!(60),
        none.clone(),
    ));
    events.push(offline(event(
        "bind",
        1_000_100,
        "-",
        "-",
        json!(2),
        none.clone(),
        false,
        json!(60),
        flood.clone(),
    )));
    events.push(offline(event(
        "bind",
        1_000_100,
        "-",
        "cleared_auto",
        json!(2),
        none.clone(),
        false,
        json!(60),
        flood.clone(),
    )));
    events.push(offline(event(
        "recovery",
        1_000_100,
        "-",
        "verify_shown",
        json!(3),
        none.clone(),
        false,
        json!(0),
        flood,
    )));
    events.push(offline(event(
        "recovery",
        1_000_100,
        "-",
        "cleared_tap",
        json!(3),
        none.clone(),
        false,
        json!(0),
        json!("ok"),
    )));
    events.push(offline(event(
        "recovery",
        1_000_100,
        "bound_ready",
        "-",
        json!(3),
        none,
        true,
        json!(0),
        json!("ok"),
    )));
    assert_eq!(
        trace[1],
        json!([events, "ok", 1_000_100, null, false, null])
    );
}

#[test]
fn a_check_waits_for_the_app_state_and_failed_sends_keep_drop_or_wait() {
    let mut actions = vec![
        json!(["phone", "+1"]),
        config(json!(true)),
        json!(["saveState", {"bound": true, "primary": true}]),
        json!([
            "reply",
            REPORT,
            [
                answer(state(MAIN)),
                answer(state(MAIN)),
                answer(state(MAIN))
            ]
        ]),
        json!([
            "reply",
            DIAGNOSTICS,
            [
                "OTHER_ERROR",
                answer(updates(&[])),
                "SIM_BIND_DIAGNOSTICS_INVALID",
                "FLOOD_WAIT_2",
                answer(updates(&[]))
            ]
        ]),
        json!([
            "check",
            [
                ["authorized", "authorized", "availableHigh", false, 77],
                ["authorized", "authorized", "unavailableLow", false, 77],
                ["notAuthorized", "notAuthorized", null, false, 77]
            ]
        ]),
        start(),
        json!(["awaitRequests", REPORT, 1]),
        json!(["awaitLog", 0.2]),
        json!(["queue"]),
        json!(["diagnosticsForeground", true]),
        json!(["awaitRequests", DIAGNOSTICS, 1]),
        json!(["awaitLog", 0.2]),
        json!(["queue"]),
        json!(["diagnosticsForeground", false]),
        json!(["clock", 1_003_600]),
        json!(["diagnosticsForeground", true]),
        json!(["awaitRequests", DIAGNOSTICS, 2]),
        json!(["awaitLog", 0.2]),
        json!(["queue"]),
        json!(["foreground", true]),
        json!(["foreground", false]),
        json!(["foreground", true]),
        json!(["awaitRequests", DIAGNOSTICS, 3]),
        json!(["awaitLog", 0.2]),
        json!(["queue"]),
        json!(["clock", 1_007_200]),
        json!(["foreground", false]),
        json!(["foreground", true]),
        json!(["awaitRequests", DIAGNOSTICS, 4]),
        json!(["awaitLog", 0.2]),
        json!(["queue"]),
        json!(["awaitLog", 2.2]),
        json!(["count", DIAGNOSTICS]),
        json!(["clock", 1_007_202]),
        json!(["awaitRequests", DIAGNOSTICS, 5]),
        json!(["awaitLog", 0.2]),
        json!(["queue"]),
    ];
    actions.push(json!(["log"]));
    let trace = run(actions);
    let none = Value::Null;
    let empty = |date: u32| json!([[], "ok", date, null, false, null]);
    assert_eq!(trace[0], empty(1_000_000));
    let launch = event(
        "foreground",
        1_000_000,
        "bound_ready",
        "-",
        none.clone(),
        none.clone(),
        true,
        none.clone(),
        json!("ok"),
    );
    assert_eq!(
        trace[1],
        json!([[launch], "ok", 1_000_000, null, false, null])
    );
    assert_eq!(trace[2], empty(1_000_000));
    assert_eq!(trace[3], empty(1_003_600));
    let resumed = event(
        "resume",
        1_007_200,
        "permission_missing",
        "-",
        none,
        json!(7200),
        true,
        json!(3600),
        json!("ok"),
    );
    assert_eq!(
        trace[4],
        json!([[resumed], "ok", 1_007_200, 1_007_202, false, null])
    );
    assert_eq!(trace[5], 4);
    assert_eq!(
        trace[6],
        json!([[], "ok", 1_007_200, 1_007_202, false, null])
    );
}

#[test]
fn observations_past_the_waiting_limit_drop_the_oldest_first() {
    let scenario = |clears: usize| {
        let mut actions = vec![start(), push(state(RESTRICTED))];
        actions.extend((0..clears).map(|_| push(state(0))));
        actions.extend([
            config(json!(true)),
            json!(["awaitLog", 0.3]),
            json!(["queue"]),
        ]);
        run(actions)
    };
    let none = Value::Null;
    let kept = scenario(49);
    assert_eq!(
        kept[0],
        json!([
            [
                event(
                    "recovery",
                    1_000_000,
                    "-",
                    "verify_shown",
                    json!(0),
                    none.clone(),
                    false,
                    none.clone(),
                    none.clone()
                ),
                event(
                    "recovery",
                    1_000_000,
                    "-",
                    "cleared_auto",
                    json!(0),
                    none.clone(),
                    false,
                    json!(0),
                    none
                )
            ],
            null,
            1_000_000,
            null,
            false,
            null
        ])
    );
    let dropped = scenario(50);
    assert_eq!(dropped[0], json!([[], null, 1_000_000, null, false, null]));
}

fn logged_out() -> Value {
    answer(words(&[0xc3a2835f, 0]))
}

fn logout_event(network: &'static str, id: usize, date: u32) -> Sent {
    Sent {
        flags: 0x3,
        id,
        correlation: None,
        trigger: "logout",
        network,
        date,
        tail: vec![],
    }
}

fn same_but_date(actual: &Value, events: &mut [Sent], dated: usize) {
    let bytes: Vec<u8> = serde_json::from_value(actual.clone()).unwrap();
    let before = batch(&events[..dated]).len();
    let mut head = events[dated].bytes();
    head.truncate(head.len() - 16);
    let offset = before + head.len();
    let date = u32::from_le_bytes(bytes[offset..offset + 4].try_into().unwrap());
    assert!(date > 1_700_000_000);
    events[dated].date = date;
    assert_eq!(bytes, batch(events));
}

#[test]
fn a_logout_sends_one_diagnostics_batch_first_and_never_fails_for_it() {
    let trace = run(vec![
        json!([
            "reply",
            LOGOUT,
            [
                logged_out(),
                logged_out(),
                logged_out(),
                logged_out(),
                "OTHER_ERROR",
                logged_out(),
                logged_out()
            ]
        ]),
        json!(["reply", DIAGNOSTICS, [answer(updates(&[])), "OTHER_ERROR"]]),
        json!(["logout", false, 2.0]),
        json!(["logout", true, 2.0]),
        json!(["count", DIAGNOSTICS]),
        config(json!(true)),
        json!(["logout", true, 2.0]),
        json!(["diagnosticsWire"]),
        json!(["diagnosticsQueue", {"events": [], "pendingLogin": false, "floodUntil": 2_000_000_000}]),
        json!(["logout", true, 2.0]),
        json!(["count", DIAGNOSTICS]),
        json!(["diagnosticsQueue", {"events": [], "pendingLogin": false}]),
        json!(["logout", true, 2.0]),
        json!(["diagnosticsQueue", {"events": [], "pendingLogin": false}]),
        json!(["logout", true, 0.3, "neverNetworkType"]),
        json!(["count", DIAGNOSTICS]),
        json!(["diagnosticsQueue", {"events": [], "pendingLogin": false}]),
        json!(["logout", true, 2.0, "neverNetworkType"]),
        json!(["diagnosticsWire"]),
        json!(["count", LOGOUT]),
        json!(["requests", LOGOUT]),
    ]);
    assert_eq!(trace[0], "loggedOut");
    assert_eq!(trace[1], "loggedOut");
    assert_eq!(trace[2], 0);
    assert_eq!(trace[3], "loggedOut");
    same_but_date(&trace[4][0], &mut [logout_event("wifi", 0, 0)], 0);
    assert_eq!(trace[5], "loggedOut");
    assert_eq!(trace[6], 1);
    assert_eq!(trace[7], "nil");
    assert_eq!(trace[8], "loggedOut");
    assert_eq!(trace[9], 2);
    assert_eq!(trace[10], "loggedOut");
    assert_eq!(trace[11].as_array().unwrap().len(), 3);
    same_but_date(&trace[11][2], &mut [logout_event("other", 1, 0)], 0);
    assert_eq!(trace[12], 7);
    assert_eq!(trace[13], json!(vec![words(&[0x3e72ba19]); 7]));
}
