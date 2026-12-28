use serde_json::{json, Value};

fn run(actions: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    let out = crate::common::batch("linked-net_telemetry", &[json!({"actions": actions})]);
    out[0].as_array().unwrap().clone()
}

fn run_with(files: Value, actions: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    let out = crate::common::batch(
        "linked-net_telemetry",
        &[json!({"files": files, "actions": actions})],
    );
    out[0].as_array().unwrap().clone()
}

#[test]
fn configuration_switches_accept_bool_number_and_string_and_clamp_the_interval() {
    let trace = run(vec![json!(["configuration", [
        null,
        {},
        {"network_telemetry_enabled": true, "network_telemetry_variant": "arm a/1", "network_telemetry_report_interval": 1.0},
        {"network_telemetry_enabled": false, "network_telemetry_variant": "", "network_telemetry_report_interval": 1e9},
        {"network_telemetry_enabled": 2.0, "network_telemetry_report_interval": 7200.0},
        {"network_telemetry_enabled": 0.0},
        {"network_telemetry_enabled": "YES"},
        {"network_telemetry_enabled": "False"},
        {"network_telemetry_enabled": "0"},
        {"network_telemetry_enabled": "no"},
        {"network_telemetry_enabled": ""},
        {"network_telemetry_enabled": [true], "network_telemetry_variant": 5.0, "network_telemetry_report_interval": "60"},
        {"network_telemetry_variant": "abcdefghijklmnopqrstuvwxyz0123456789"}
    ]])]);
    assert_eq!(
        trace[0],
        json!([
            [false, null, 86400],
            [false, null, 86400],
            [true, "arm_a_1", 3600],
            [false, null, 604800],
            [true, null, 7200],
            [false, null, 86400],
            [true, null, 86400],
            [false, null, 86400],
            [false, null, 86400],
            [false, null, 86400],
            [false, null, 86400],
            [false, null, 86400],
            [false, "abcdefghijklmnopqrstuvwxyz012345", 86400]
        ])
    );
}

const ONLINE: [bool; 4] = [true, true, false, false];

fn state(flags: [bool; 4], proxy: Option<&str>, issues: bool) -> Value {
    json!([
        "connection",
        [flags[0], flags[1], flags[2], flags[3], proxy, issues]
    ])
}

fn begin(id: &str, method: &str, role: &str) -> Value {
    json!(["begin", id, method, role, 2, 100, 0])
}

fn record(sequence: i64, fields: Value) -> Value {
    let mut base = json!({
        "schema": 1, "sequence": sequence, "hour": 7200, "uptime": 0, "engine": "rust",
        "role": "main", "datacenter": 2, "method": "help.getConfig", "failure": "client",
        "code": 400, "error": "", "duration": 0, "spanned_suspension": false, "retries": 0,
        "flood_wait": 0, "server_errors": 0, "request_bytes": 128, "expected_bytes": 0,
        "cellular": false, "via_proxy": false, "connection": [], "latency_samples": 0,
        "layer": 214, "app": "1.0", "system": "macos-1.0.0"
    });
    for (key, value) in fields.as_object().unwrap() {
        if value.is_null() {
            base.as_object_mut().unwrap().remove(key);
        } else {
            base[key] = value.clone();
        }
    }
    base
}

#[test]
fn every_error_is_classified_and_recorded_once_with_its_sanitized_text() {
    let cases: [(&str, i64, &str, &str, &str); 9] = [
        (
            "messages.sendMessage",
            400,
            "PEER_ID_INVALID",
            "client",
            "PEER_ID_INVALID",
        ),
        (
            "auth.signIn",
            401,
            "SESSION_REVOKED",
            "auth",
            "SESSION_REVOKED",
        ),
        (
            "auth.signIn",
            406,
            "AUTH_KEY_DUPLICATED",
            "auth",
            "AUTH_KEY_DUPLICATED",
        ),
        (
            "upload.getFile",
            303,
            "FILE_MIGRATE_4",
            "migrate",
            "FILE_MIGRATE_4",
        ),
        (
            "messages.search",
            420,
            "SLOWMODE_WAIT_37",
            "flood",
            "SLOWMODE_WAIT_N",
        ),
        (
            "messages.search",
            400,
            "FLOOD_PREMIUM_WAIT_12",
            "flood",
            "FLOOD_PREMIUM_WAIT_N",
        ),
        ("help.getConfig", 500, "free text", "server", "OTHER"),
        ("help.getConfig", -503, "Timeout", "server", "Timeout"),
        ("", 400, "TL_PARSING_ERROR", "parse", "TL_PARSING_ERROR"),
    ];
    let mut actions = vec![
        json!(["wall", 7210.0]),
        json!(["clock", 100.0]),
        json!(["open", {}]),
    ];
    let mut expected = vec![];
    for (index, (method, code, text, class, error)) in cases.iter().enumerate() {
        let id = format!("r{index}");
        actions.push(begin(&id, method, "main"));
        actions.push(json!(["clock", 100.5 + index as f64]));
        actions.push(json!(["fail", id, code, text, 1]));
        actions.push(json!(["fail", id, code, text, 1]));
        actions.push(json!(["drop", id]));
        actions.push(json!(["clock", 100.0 + (index + 1) as f64]));
        actions.push(json!(["release", id]));
        let name = if method.is_empty() { "unknown" } else { method };
        expected.push(record(
            index as i64 + 1,
            json!({"method": name, "code": code, "error": error, "failure": class, "duration": 0.5, "cellular": true, "uptime": index}),
        ));
    }
    actions.push(json!(["failures"]));
    actions.push(json!(["report", 2]));
    let trace = run(actions);
    assert_eq!(trace[0], Value::Array(expected.clone()));
    assert_eq!(trace[1]["failures"], json!([expected[0], expected[1]]));
    let summary = &trace[1]["summaries"][0];
    assert_eq!(summary["requests"], 9);
    let method = |role: &str, name: &str, count: i64, failures: Value| json!({"engine": "rust", "role": role, "method": name, "count": count, "retries": 0, "failures": failures, "latency": [0,0,0,0,0,0,0,0,0,0,0,0,0,0]});
    assert_eq!(
        summary["methods"],
        json!([
            method("main", "auth.signIn", 2, json!({"auth": 2})),
            method("main", "help.getConfig", 2, json!({"server": 2})),
            method("main", "messages.search", 2, json!({"flood": 2})),
            method("main", "messages.sendMessage", 1, json!({"client": 1})),
            method("main", "unknown", 1, json!({"parse": 1})),
            method("main", "upload.getFile", 1, json!({"migrate": 1})),
        ])
    );
}

#[test]
fn flood_waits_server_errors_and_retries_accumulate_and_only_real_waiting_is_slow() {
    let trace = run(vec![
        json!(["wall", 7210.0]),
        json!(["open", {}]),
        begin("a", "help.getConfig", "worker"),
        json!(["error", "a", 30, "FLOOD_WAIT_30", 0, true]),
        json!(["error", "a", 30, "FLOOD_WAIT_30", 1, true]),
        json!(["error", "a", 5, "FLOOD_WAIT_5", 1, false]),
        json!(["error", "a", 7, "FLOOD_WAIT_7", 1, true]),
        begin("b", "help.getConfig", "worker"),
        json!(["error", "b", 37, "FLOOD_WAIT_37", 0, true]),
        json!(["error", "b", 0, "", 1, true]),
        json!(["clock", 40.0]),
        json!(["complete", "a", 0]),
        json!(["failures"]),
        json!(["clock", 48.0]),
        json!(["complete", "b", 0]),
        json!(["failures"]),
        begin("c", "upload.getFile", "media"),
        json!(["clock", 58.0]),
        json!(["complete", "c", 2]),
        begin("d", "upload.getFile", "cdn"),
        json!(["clock", 67.5]),
        json!(["complete", "d", 0]),
        json!(["report", 10]),
    ]);
    assert_eq!(
        &trace[..4],
        &[json!(true), json!(true), json!(false), json!(true)]
    );
    assert_eq!(&trace[4..6], &[json!(true), json!(true)]);
    assert_eq!(trace[6], json!([]));
    let slow = record(
        1,
        json!({"role": "worker", "failure": "slow", "code": 0, "duration": 48, "uptime": 48, "retries": 2, "flood_wait": 37, "server_errors": 1}),
    );
    assert_eq!(trace[7], json!([slow]));
    let second = record(
        2,
        json!({"role": "media", "method": "upload.getFile", "failure": "slow", "code": 0, "duration": 10, "uptime": 58, "cellular": true, "latency_samples": 1, "latency_p50": 10, "latency_p90": 10}),
    );
    assert_eq!(trace[8]["failures"], json!([slow, second]));
    let empty = [0; 14];
    let mut media = empty;
    media[10] = 1;
    assert_eq!(
        trace[8]["summaries"][0]["methods"],
        json!([
            {"engine": "rust", "role": "worker", "method": "help.getConfig", "count": 2, "retries": 5, "failures": {"slow": 1}, "latency": empty},
            {"engine": "rust", "role": "cdn", "method": "upload.getFile", "count": 1, "retries": 0, "failures": {}, "latency": media},
            {"engine": "rust", "role": "media", "method": "upload.getFile", "count": 1, "retries": 0, "failures": {"slow": 1}, "latency": media},
        ])
    );
}

#[test]
fn stalls_count_only_connected_foreground_time_and_report_once() {
    let trace = run(vec![
        json!(["wall", 7210.0]),
        json!(["open", {}]),
        begin("offline", "help.getConfig", "main"),
        json!(["clock", 100.0]),
        json!(["check"]),
        json!(["report", 10]),
        state(ONLINE, None, false),
        json!(["clock", 130.0]),
        json!(["check"]),
        json!(["suspended", true]),
        json!(["suspended", true]),
        json!(["clock", 500.0]),
        json!(["suspended", false]),
        json!(["clock", 520.0]),
        state([true, false, false, false], None, false),
        json!(["clock", 600.0]),
        state(ONLINE, None, false),
        json!(["clock", 609.0]),
        begin("flooded", "messages.search", "main"),
        json!(["error", "flooded", 30, "FLOOD_WAIT_30", 0, true]),
        json!(["check"]),
        json!(["failures"]),
        json!(["clock", 611.0]),
        json!(["check"]),
        json!(["check"]),
        json!([
            "failures",
            [
                "sequence",
                "method",
                "failure",
                "duration",
                "spanned_suspension",
                "flood_wait",
                "retries",
                "uptime",
                "in_flight",
                "since_online"
            ]
        ]),
        json!(["release", "offline"]),
        json!(["clock", 699.0]),
        json!(["check"]),
        json!(["watched"]),
        json!([
            "failures",
            [
                "sequence",
                "method",
                "failure",
                "duration",
                "spanned_suspension",
                "in_flight"
            ]
        ]),
        json!(["complete", "flooded", 0]),
        json!(["watched"]),
        json!(["check"]),
        json!(["report", 0]),
    ]);
    assert_eq!(trace[0]["failures"], json!([]));
    assert_eq!(trace[1], true);
    assert_eq!(trace[2], json!([]));
    assert_eq!(
        trace[3],
        json!([{"sequence": 1, "method": "help.getConfig", "failure": "stalled", "duration": 611, "spanned_suspension": true, "flood_wait": 0, "retries": 0, "uptime": 611, "in_flight": 2, "since_online": 0}])
    );
    assert_eq!(trace[4], 1);
    assert_eq!(
        trace[5],
        json!([
            {"sequence": 1, "method": "help.getConfig", "failure": "stalled", "duration": 611, "spanned_suspension": true, "in_flight": 2},
            {"sequence": 2, "method": "messages.search", "failure": "stalled", "duration": 90, "spanned_suspension": false, "in_flight": 1}
        ])
    );
    assert_eq!(trace[6], 0);
    let summary = &trace[7]["summaries"][0];
    assert_eq!(summary["requests"], 1);
    assert_eq!(
        summary["connection"],
        json!({"seconds": {"online": 149, "connecting": 80}, "transitions": 2, "disconnects": 1,
               "time_to_online": [0,0,0,0,0,0,0,0,0,0,0,0,0,1], "session_resets": 0})
    );
}

#[test]
fn releasing_an_unanswered_request_is_abandoned_only_after_twenty_waited_seconds() {
    let trace = run(vec![
        json!(["wall", 3599.0]),
        json!(["open", {"watchEvery": 1099511627776u64}]),
        begin("short", "help.getConfig", "main"),
        begin("long", "help.getConfig", "main"),
        begin("flooded", "help.getConfig", "main"),
        begin("done", "help.getConfig", "main"),
        json!(["error", "flooded", 6, "FLOOD_WAIT_6", 0, true]),
        json!(["complete", "done", 0]),
        json!(["watched"]),
        json!(["clock", 19.5]),
        json!(["release", "short"]),
        json!(["clock", 25.0]),
        json!(["release", "long"]),
        json!(["release", "flooded"]),
        json!(["release", "done"]),
        json!(["failures"]),
        json!(["suspended", true]),
        begin("suspended", "help.getConfig", "main"),
        json!(["clock", 100.0]),
        json!(["release", "suspended"]),
        json!(["suspended", false]),
        begin("resumed", "help.getConfig", "main"),
        json!(["clock", 121.0]),
        json!(["release", "resumed"]),
        json!([
            "failures",
            ["sequence", "duration", "spanned_suspension", "hour"]
        ]),
    ]);
    assert_eq!(trace[0], true);
    assert_eq!(trace[1], 0);
    assert_eq!(
        trace[2],
        json!([record(
            1,
            json!({"hour": 0, "failure": "abandoned", "code": 0, "duration": 25, "uptime": 25, "latency_samples": 1, "latency_p50": 0, "latency_p90": 0})
        )])
    );
    assert_eq!(
        trace[3],
        json!([
            {"sequence": 1, "duration": 25, "spanned_suspension": false, "hour": 0},
            {"sequence": 2, "duration": 21, "spanned_suspension": false, "hour": 0}
        ])
    );
}

#[test]
fn main_round_trips_and_transfer_rates_describe_the_link_on_other_failures() {
    let mut actions = vec![
        json!(["wall", 7210.0]),
        json!(["open", {}]),
        state(ONLINE, None, false),
    ];
    let mut clock = 0.0;
    let mut sample = |actions: &mut Vec<Value>,
                      clock: &mut f64,
                      id: &str,
                      method: &str,
                      role: &str,
                      payload: i64,
                      expected: i64,
                      duration: f64| {
        actions.push(json!(["begin", id, method, role, 2, payload, expected]));
        *clock += duration;
        actions.push(json!(["clock", *clock]));
        actions.push(json!(["complete", id, 0]));
    };
    sample(
        &mut actions,
        &mut clock,
        "m1",
        "help.getConfig",
        "main",
        16,
        0,
        1.0,
    );
    sample(
        &mut actions,
        &mut clock,
        "m2",
        "help.getConfig",
        "main",
        16,
        0,
        0.25,
    );
    sample(
        &mut actions,
        &mut clock,
        "m3",
        "help.getConfig",
        "main",
        16,
        0,
        0.5,
    );
    sample(
        &mut actions,
        &mut clock,
        "bigMain",
        "upload.getFile",
        "main",
        16,
        16384,
        4.0,
    );
    sample(
        &mut actions,
        &mut clock,
        "small",
        "upload.saveFilePart",
        "worker",
        16383,
        16383,
        0.5,
    );
    sample(
        &mut actions,
        &mut clock,
        "other",
        "messages.sendMedia",
        "worker",
        16384,
        0,
        0.5,
    );
    actions.push(json!([
        "begin",
        "u1",
        "upload.saveFilePart",
        "worker",
        2,
        16384,
        0
    ]));
    clock += 1.0;
    actions.push(json!(["clock", clock]));
    actions.push(json!([
        "begin",
        "u2",
        "upload.saveBigFilePart",
        "worker",
        2,
        16384,
        0
    ]));
    clock += 1.0;
    actions.push(json!(["clock", clock]));
    actions.push(json!(["complete", "u1", 0]));
    clock += 1.0;
    actions.push(json!(["clock", clock]));
    actions.push(json!(["complete", "u2", 0]));
    sample(
        &mut actions,
        &mut clock,
        "d1",
        "upload.getFile",
        "media",
        16,
        32768,
        0.5,
    );
    actions.push(begin("f1", "help.getConfig", "media"));
    actions.push(json!(["fail", "f1", 400, "X", 0]));
    actions.push(begin("f2", "help.getConfig", "main"));
    actions.push(json!(["fail", "f2", 400, "X", 0]));
    clock += 130.0;
    actions.push(json!(["clock", clock]));
    actions.push(begin("f3", "help.getConfig", "media"));
    actions.push(json!(["fail", "f3", 400, "X", 0]));
    sample(
        &mut actions,
        &mut clock,
        "u3",
        "upload.saveFilePart",
        "worker",
        32768,
        0,
        1.0,
    );
    actions.push(state([false, false, false, false], None, false));
    actions.push(begin("f4", "help.getConfig", "worker"));
    actions.push(json!(["fail", "f4", 400, "X", 0]));
    actions.push(json!([
        "failures",
        [
            "method",
            "role",
            "latency_p50",
            "latency_p90",
            "latency_samples",
            "main_latency_p50",
            "main_latency_p90",
            "uplink_rate",
            "downlink_rate",
            "since_online",
            "request_bytes",
            "expected_bytes"
        ]
    ]));
    let trace = run(actions);
    let nothing = Value::Null;
    let row = |role: &str,
               p50: Value,
               p90: Value,
               count: i64,
               main: Value,
               up: Value,
               down: Value,
               since: Value| {
        json!({"method": "help.getConfig", "role": role, "latency_p50": p50, "latency_p90": p90, "latency_samples": count,
               "main_latency_p50": main.get(0).cloned().unwrap_or(Value::Null), "main_latency_p90": main.get(1).cloned().unwrap_or(Value::Null),
               "uplink_rate": up, "downlink_rate": down, "since_online": since, "request_bytes": 128, "expected_bytes": 0})
    };
    assert_eq!(
        trace[0],
        json!([
            row(
                "media",
                json!(0.5),
                json!(0.5),
                1,
                json!([0.5, 1]),
                json!(16384),
                json!(16384),
                json!(0)
            ),
            row(
                "main",
                json!(1),
                json!(4),
                4,
                nothing.clone(),
                json!(16384),
                json!(16384),
                json!(0)
            ),
            row(
                "media",
                json!(0.5),
                json!(0.5),
                1,
                json!([0.5, 1]),
                nothing.clone(),
                nothing.clone(),
                json!(0)
            ),
            row(
                "worker",
                json!(1),
                json!(2),
                5,
                json!([0.5, 1]),
                nothing.clone(),
                nothing.clone(),
                json!(0)
            ),
        ])
    );
}

#[test]
fn a_full_batch_of_samples_is_flushed_and_method_and_record_limits_hold() {
    let trace = run(vec![
        json!(["wall", 7210.0]),
        json!(["open", {"watchEvery": 1099511627776u64}]),
        json!(["bulk", 4096, "flushed", false, "complete"]),
        json!(["sleep", 0.3]),
        json!(["counts"]),
        json!(["bulk", 520, "m", true, "complete"]),
        json!(["counts"]),
        json!(["bulk", 3, "late", true, "fail"]),
        json!(["counts"]),
        json!(["bulk", 300, "failing", false, "fail"]),
        json!(["sequences"]),
        json!(["counts"]),
    ]);
    assert_eq!(trace[0], json!([4096, 1, 0, []]));
    assert_eq!(
        trace[1],
        json!([4616, 129, 0, ["rust worker 9 ", "any main 385 "]])
    );
    assert_eq!(
        trace[2],
        json!([4619, 129, 0, ["rust worker 12 client=3", "any main 385 "]])
    );
    assert_eq!(trace[3], json!([256, 48, 303]));
    assert_eq!(
        trace[4],
        json!([
            4919,
            129,
            47,
            ["rust worker 312 client=303", "any main 385 "]
        ])
    );
}

#[test]
fn the_watch_list_is_swept_and_capped_and_every_entry_can_stall() {
    let trace = run(vec![
        json!(["wall", 7210.0]),
        json!(["open", {}]),
        state(ONLINE, None, false),
        json!(["bulk", 4096, "swept", false, "complete"]),
        json!(["sleep", 0.3]),
        json!(["watched"]),
        json!(["bulk", 8200, "pending", false, "keep"]),
        json!(["sleep", 0.3]),
        json!(["watched"]),
        json!(["clock", 61.0]),
        json!(["check"]),
        json!(["sequences"]),
        json!(["releaseAll"]),
        json!(["watched"]),
        json!(["check"]),
        json!(["sequences"]),
    ]);
    assert_eq!(trace[0], 0);
    assert_eq!(trace[1], 8192);
    assert_eq!(trace[2], json!([256, 7937, 8192]));
    assert_eq!(trace[3], 0);
    assert_eq!(trace[4], json!([256, 7945, 8200]));
}

#[test]
fn only_the_latest_sixteen_uploads_count_toward_the_rate_and_a_late_answer_is_ignored() {
    let mut actions = vec![
        json!(["wall", 7210.0]),
        json!(["open", {}]),
        state(ONLINE, None, false),
        json!(["begin", "slow", "upload.saveFilePart", "media", 2, 32768, 0]),
        json!(["clock", 100.0]),
        json!(["complete", "slow", 0]),
    ];
    for index in 0..16 {
        let id = format!("u{index}");
        actions.push(json!(["clock", 101.0 + 2.0 * f64::from(index)]));
        actions.push(json!([
            "begin",
            id,
            "upload.saveFilePart",
            "media",
            2,
            32768,
            0
        ]));
        actions.push(json!(["clock", 102.0 + 2.0 * f64::from(index)]));
        actions.push(json!(["complete", id, 0]));
    }
    actions.extend([
        begin("x", "help.getConfig", "media"),
        json!(["fail", "x", 400, "BAD", 0]),
        json!(["failures", ["uplink_rate", "failure"]]),
        begin("d", "help.getConfig", "media"),
        json!(["drop", "d"]),
        json!(["complete", "d", 0]),
        json!(["failures", ["failure"]]),
        json!(["counts"]),
    ]);
    let trace = run(actions);
    assert_eq!(
        trace[0],
        json!([
            {"uplink_rate": 512, "failure": "slow"},
            {"uplink_rate": 32768, "failure": "client"}
        ])
    );
    assert_eq!(
        trace[1],
        json!([
            {"failure": "slow"},
            {"failure": "client"},
            {"failure": "dropped"}
        ])
    );
    assert_eq!(trace[2], json!([18, 2, 0, []]));
}

#[test]
fn a_waiting_request_is_reported_as_stalled_by_the_scheduled_check() {
    let trace = run(vec![
        json!(["wall", 7210.0]),
        json!(["open", {"stalledAfter": 1.0, "watchEvery": 1}]),
        state(ONLINE, None, false),
        begin("s", "help.getConfig", "media"),
        json!(["clock", 100.0]),
        json!(["awaitFailures", 1]),
        json!(["failures", ["failure", "duration", "method"]]),
    ]);
    assert_eq!(
        trace[0],
        json!([{"failure": "stalled", "duration": 100, "method": "help.getConfig"}])
    );
}

#[test]
fn a_memory_only_recorder_counts_on_its_delayed_flush() {
    let trace = run(vec![
        json!(["wall", 7210.0]),
        json!(["open", {"directory": "none"}]),
        begin("a", "help.getConfig", "media"),
        json!(["complete", "a", 0]),
        json!(["sleep", 5.5]),
        json!(["counts"]),
        json!(["bulk", 130, "f", true, "fail"]),
        json!(["counts"]),
    ]);
    assert_eq!(trace[0], json!([1, 1, 0, []]));
    assert_eq!(trace[1], json!([131, 129, 0, ["any main 3 client=3"]]));
}

#[test]
fn a_save_that_is_not_due_yet_is_made_once_a_minute_has_passed() {
    let trace = run(vec![
        json!(["wall", 7210.0]),
        json!(["open", {}]),
        state(ONLINE, None, false),
        begin("a", "help.getConfig", "media"),
        json!(["complete", "a", 0]),
        json!(["write"]),
        json!(["awaitFile", "state.json", "\"count\":1"]),
        json!(["clock", 59.0]),
        begin("b", "help.getConfig", "media"),
        json!(["complete", "b", 0]),
        json!(["awaitFile", "state.json", "\"count\":2"]),
        json!(["counts"]),
    ]);
    assert_eq!(trace[0], json!([2, 1, 0, []]));
}

#[test]
fn time_to_come_online_is_measured_from_the_resume_when_suspended_while_connecting() {
    let trace = run(vec![
        json!(["wall", 7210.0]),
        json!(["open", {}]),
        state([true, false, false, false], None, false),
        json!(["clock", 1.0]),
        json!(["suspended", true]),
        json!(["clock", 100.0]),
        json!(["suspended", false]),
        json!(["clock", 103.0]),
        state(ONLINE, None, false),
        json!(["report", 1]),
    ]);
    let connection = &trace[0]["summaries"][0]["connection"];
    assert_eq!(
        connection["time_to_online"],
        json!([0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0])
    );
    assert_eq!(connection["seconds"], json!({"connecting": 4, "online": 0}));
}

#[test]
fn a_record_that_cannot_be_written_whole_leaves_the_file_as_it_was() {
    let lines = "x\n".repeat(511);
    let out = run_with(
        json!({"failures.jsonl": lines}),
        vec![
            json!(["wall", 7210.0]),
            json!(["open", {}]),
            begin("a", "help.getConfig", "media"),
            json!(["permissions", "failures.jsonl", 128]),
            json!(["fail", "a", 400, "BAD", 0]),
            json!(["permissions", "failures.jsonl", 384]),
            json!(["lines"]),
            begin("b", "help.getConfig", "media"),
            json!(["fullDisk", "b", 10]),
            json!(["lines"]),
            json!(["files", ["failures.jsonl"]]),
            json!(["state"]),
        ],
    );
    assert_eq!(out[0], json!(512));
    assert_eq!(out[1], json!(512));
    let text = out[2]["failures.jsonl"].as_str().unwrap();
    assert!(text.ends_with("}\n"), "{text}");
    assert_eq!(text.matches("\"error\":\"BAD\"").count(), 1);
    assert_eq!(text.matches("FULL").count(), 0);
    assert_eq!(out[3][2], json!(2));
}

#[test]
fn recording_policy_prioritizes_platform_and_overrides_before_account_eligibility() {
    let cases = [
        (Some(true), true, true, false, true),
        (Some(false), false, false, true, false),
        (None, true, false, true, false),
        (None, false, true, true, false),
        (None, true, true, true, false),
        (None, false, false, true, true),
    ];
    let inputs: Vec<_> = cases
        .iter()
        .map(
            |(override_recording, supplementary, extension, enabled, _)| {
                json!([override_recording, supplementary, extension, enabled])
            },
        )
        .collect();
    let allows_legacy = super::reference_platform() == "ios";
    let expected: Vec<_> = cases
        .iter()
        .map(|(_, _, _, _, records)| allows_legacy && *records)
        .collect();
    assert_eq!(
        run(vec![json!(["recordingPolicy", inputs])]),
        vec![json!(expected)]
    );
}

#[test]
fn reporter_starts_enqueue_before_commit_and_preserves_failures_recorded_during_enqueue() {
    let mut actions = vec![
        json!(["wall", 7210]),
        json!(["open", {"variant": "arm"}]),
        begin("late", "help.getConfig", "main"),
    ];
    for sequence in 1..=11 {
        let id = format!("request-{sequence}");
        actions.push(begin(&id, "help.getConfig", "main"));
        actions.push(json!(["fail", id, 400, "BAD", 0]));
    }
    actions.extend([
        json!(["wall", 10810]),
        json!([
            "reporterLifecycle",
            [true, "arm", 3600],
            false,
            ["late", 400, "LATE", 0]
        ]),
        json!(["write"]),
        json!(["close"]),
        json!(["open", {"variant": "arm"}]),
        json!(["failures", ["sequence", "hour", "error"]]),
        json!(["wall", 14410]),
        json!(["reporterLifecycle", [true, "arm", 3600], true, null]),
        json!(["close"]),
        json!(["open", {"variant": "arm"}]),
        json!(["failures"]),
    ]);
    let trace = run(actions);
    assert_eq!(trace.len(), 4);
    let empty_histogram = [0; 14];
    for (lifecycle, from, to, sequences, pending, completed, error, chunks) in [
        (
            &trace[0],
            7210,
            10810,
            (1..=11).collect::<Vec<i64>>(),
            vec![12],
            0,
            "BAD",
            2,
        ),
        (&trace[2], 10810, 14410, vec![12], vec![], 1, "LATE", 1),
    ] {
        let events = lifecycle["batches"][0].as_array().unwrap();
        let report_id = events[0][1]["report_id"].as_str().unwrap();
        let parsed_id = u64::from_str_radix(report_id, 16).unwrap();
        assert_eq!(report_id, format!("{parsed_id:x}"));
        let total = sequences.len();
        let hour = from / 3600 * 3600;
        let mut expected = vec![json!(["network_telemetry_summary", {
            "schema": 1, "from_hour": hour, "to_hour": to / 3600 * 3600,
            "variant": "arm", "app": "1.0", "system": "macos-1.0.0", "layer": 214, "requests": total,
            "methods": [{"engine": "rust", "role": "main", "method": "help.getConfig", "count": total,
                "retries": 0, "failures": {"client": total}, "latency": empty_histogram}],
            "connection": {"seconds": {}, "transitions": 0, "disconnects": 0, "time_to_online": empty_histogram, "session_resets": 0},
            "dropped_failures": 0, "report_id": report_id, "part": 0, "parts": 1, "failure_count": total
        }])];
        for (part, chunk) in sequences.chunks(10).enumerate() {
            let records: Vec<_> = chunk
                .iter()
                .map(|&sequence| {
                    record(sequence, json!({
                        "hour": hour, "variant": "arm", "error": error,
                        "spanned_suspension": ["bool", false], "cellular": ["bool", false], "via_proxy": ["bool", false]
                    }))
                })
                .collect();
            expected.push(json!(["network_telemetry_failures", {
                "schema": 1, "report_id": report_id, "offset": part * 10, "records": records
            }]));
        }
        assert_eq!(events.len(), 1 + chunks);
        assert_eq!(
            lifecycle,
            &json!({
                "before": sequences, "period_before_start": from, "batches_before_start": 0,
                "batches": [expected], "pending_at_start": [sequences], "pending_after_start": pending,
                "period_after_start": to, "completions_after_start": 0,
                "completions_after_acknowledgment": completed, "completions_after_dispose": completed,
                "disposals": 1
            })
        );
    }
    assert_eq!(
        trace[1],
        json!([{"sequence": 12, "hour": 10800, "error": "LATE"}])
    );
    assert_eq!(trace[3], json!([]));
}

#[test]
fn enqueue_stores_each_event_in_order_even_when_the_subscription_is_disposed() {
    let first = json!(["telemetry.probeA", {"part": 3, "seconds": 0.25}]);
    let second = json!(["telemetry.probeB", {"samples": [1, 2], "label": "trial"}]);
    let trace = run(vec![json!(["enqueue", [[], [first, second], [], [first]]])]);
    let snapshots = trace[0].as_array().unwrap();
    assert_eq!(snapshots.len(), 4);
    if super::reference_platform() == "macos" {
        assert_eq!(snapshots, &vec![json!([]); 4]);
        return;
    }
    assert_eq!(snapshots[0], json!([]));
    assert_eq!(snapshots[1], snapshots[2]);
    let rows = snapshots[3].as_array().unwrap();
    assert_eq!(snapshots[1], json!(rows[..2]));
    assert_eq!(rows.len(), 3);
    assert_eq!(rows[0][2], rows[1][2]);
    for (actual, input) in rows.iter().zip([&first, &second, &first]) {
        let time = actual[2].as_f64().unwrap();
        assert!(time.is_finite() && time > 0.0);
        assert_eq!(actual, &json!([input[0], input[1], actual[2], 0, null]));
    }
}

#[test]
fn managed_reporting_uses_live_preferences_to_label_an_existing_recorder() {
    let configuration = |enabled, variant| {
        json!({
            "network_telemetry_enabled": enabled,
            "network_telemetry_variant": variant,
            "network_telemetry_report_interval": 3600
        })
    };
    let trace = run(vec![json!([
        "managedPreferences",
        configuration(true, "launch"),
        [
            configuration(false, "paused"),
            configuration(true, "busy arm"),
            configuration(false, "stopped")
        ]
    ])]);
    let expected = if super::reference_platform() == "macos" {
        json!({"has_recorder": false, "startup_variant": null, "variants": [null, null, null], "events": []})
    } else {
        json!({"has_recorder": true, "startup_variant": "launch", "variants": ["paused", "busy_arm", "stopped"], "events": []})
    };
    assert_eq!(trace, vec![expected]);
}
