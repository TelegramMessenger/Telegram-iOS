use serde_json::{json, Value};

fn run(steps: Vec<(Vec<Value>, Value)>) {
    super::require_linked_backend();
    let mut actions = Vec::new();
    let mut expected = Vec::new();
    for (step, row) in steps {
        actions.extend(step);
        actions.push(json!(["take"]));
        expected.push(row);
    }
    let out = crate::common::batch("linked-net_engine", &[json!({"actions": actions})]);
    let trace = out[0].as_array().unwrap();
    assert_eq!(trace.len(), expected.len());
    for (index, (row, expected)) in trace.iter().zip(&expected).enumerate() {
        assert_eq!(row, expected, "step {index}");
    }
}

fn main_session() -> (Vec<Value>, Value) {
    (
        vec![json!(["session", "m", {"dc": 2, "delegate": true}])],
        json!([["session", 2, "main", true], ["observed"], ["made", 2]]),
    )
}

fn media_session() -> (Vec<Value>, Value) {
    (
        vec![json!(["session", "w", {"dc": 4, "worker": true, "media": true}])],
        json!([
            ["session", 4, [2, true, false], false],
            ["observed"],
            ["made", 4]
        ]),
    )
}

fn request(name: &str, method: &str, payload: Value) -> Value {
    json!(["request", name, method, payload])
}

fn connection_summary(seconds: Value, resets: i64, drops: Option<Value>) -> Value {
    let mut value = json!({
        "disconnects": 0,
        "seconds": seconds,
        "session_resets": resets,
        "time_to_online": [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
        "transitions": 0
    });
    if let Some(drops) = drops {
        value["drops"] = drops;
    }
    value
}

fn summaries(requests: i64, methods: Value, connection: Value) -> Value {
    json!(["summaries", [{
        "app": "1.0",
        "connection": connection,
        "dropped_failures": 0,
        "from_hour": 7200,
        "layer": 214,
        "methods": methods,
        "requests": requests,
        "schema": 1,
        "system": "test-1",
        "to_hour": 7200
    }]])
}

fn method(role: &str, count: i64, retries: i64, failures: Value) -> Value {
    json!({
        "count": count,
        "engine": "rust",
        "failures": failures,
        "latency": [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
        "method": "unknown",
        "retries": retries,
        "role": role
    })
}

fn dropped(role: &str, datacenter: i64, uptime: i64, user_online: bool, ago: i64) -> Value {
    let mut record = json!({
        "app": "1.0",
        "code": 0,
        "connection": [{"ago": ago, "state": "online"}],
        "datacenter": datacenter,
        "duration": 0,
        "engine": "rust",
        "error": "",
        "expected_bytes": 0,
        "failure": "dropped",
        "flood_wait": 0,
        "hour": 7200,
        "latency_samples": 0,
        "layer": 214,
        "method": "unknown",
        "request_bytes": 16,
        "retries": 0,
        "role": role,
        "schema": 1,
        "sequence": 1,
        "server_errors": 0,
        "since_online": 0,
        "spanned_suspension": false,
        "system": "test-1",
        "uptime": uptime,
        "user_online": user_online,
        "via_proxy": false
    });
    if role == "main" {
        record["cellular"] = json!(false);
    }
    record
}

#[test]
fn a_recorded_request_is_counted_once_and_a_refused_one_is_reported_as_dropped() {
    run(vec![
        (vec![json!(["kind"])], json!([["kind", true]])),
        main_session(),
        (
            vec![
                json!(["online", "m", true]),
                json!(["engineConnection", true]),
                request("a", "help.getConfig", json!([1, 2, 3, 4])),
                json!(["describe", "a"]),
            ],
            json!([
                ["online", true],
                ["connection", true],
                [
                    "describe",
                    "help.getConfig",
                    "help.getConfig",
                    null,
                    false,
                    0,
                    false,
                    false,
                    false,
                    false,
                    false
                ]
            ]),
        ),
        (
            vec![
                json!(["add", "m", "a", false]),
                json!(["watched"]),
                json!(["add", "m", "a", false]),
                json!(["watched"]),
            ],
            json!([
                ["added", 0, [1, 2, 3, 4]],
                ["watched", 1],
                ["added", 1, [1, 2, 3, 4]],
                ["watched", 1]
            ]),
        ),
        (
            vec![
                json!(["continue", "a", 3]),
                json!(["complete", "a", 8]),
                json!(["cancel", "a"]),
                json!(["watched"]),
            ],
            json!([
                ["policy", 3],
                ["continue", true],
                ["parsed", 8],
                ["completed", 8],
                ["cancelled", 1],
                ["watched", 0]
            ]),
        ),
        (
            vec![
                json!(["clock", 5.0]),
                request("b", "help.getNearestDc", json!([9])),
                json!(["add", "m", "b", true]),
                json!(["watched"]),
                json!(["report"]),
            ],
            json!([
                ["added", 2, [9]],
                ["watched", 0],
                summaries(
                    1,
                    json!([method("main", 1, 1, json!({"dropped": 1}))]),
                    connection_summary(json!({"online": 5}), 0, None)
                ),
                ["failures", [dropped("main", 2, 5, true, 5)]]
            ]),
        ),
    ]);
}

#[test]
fn only_the_main_session_reports_resets_suspension_and_user_presence_to_the_recorder() {
    run(vec![
        main_session(),
        media_session(),
        (
            vec![
                json!(["engineConnection", true]),
                json!(["sink", "w"]),
                json!(["engineReset", [7, 3]]),
                json!(["engineMessage", "update"]),
                json!(["online", "w", false]),
                json!(["clock", 2.0]),
                json!(["pause", "w", true]),
                json!(["clock", 3.0]),
                json!(["report"]),
            ],
            json!([
                ["connection", true],
                ["sink"],
                ["reset", [3, 7]],
                ["contains", true],
                ["received", "update"],
                ["online", false],
                ["paused", true],
                summaries(
                    0,
                    json!([]),
                    connection_summary(json!({"online": 3}), 0, None)
                ),
                ["failures", []]
            ]),
        ),
        (
            vec![
                json!(["sink", "m"]),
                json!(["engineReset", []]),
                json!(["engineMessage", "later"]),
                json!(["online", "m", false]),
                json!(["online", "w", true]),
                json!(["pause", "m", true]),
                json!(["clock", 10.0]),
                json!(["pause", "m", false]),
                json!(["clock", 11.0]),
                request("b", "x", json!([9])),
                json!(["add", "w", "b", true]),
                json!(["report"]),
            ],
            json!([
                ["sink"],
                ["reset", []],
                ["reset", []],
                ["contains", false],
                ["received", "later"],
                ["received", "later"],
                ["online", false],
                ["online", true],
                ["paused", true],
                ["paused", false],
                ["added", 0, [9]],
                summaries(
                    0,
                    json!([method("media", 0, 0, json!({"dropped": 1}))]),
                    connection_summary(json!({"online": 4}), 1, None)
                ),
                ["failures", [dropped("media", 4, 11, false, 11)]]
            ]),
        ),
    ]);
}

#[test]
fn delegate_events_reach_the_owner_only_while_it_is_alive() {
    run(vec![
        main_session(),
        (
            vec![
                json!(["engineAuthorizationRequired"]),
                json!(["engineSoftReset"]),
                json!(["engineConnection", false]),
                json!(["lead", "m"]),
                json!(["stop", "m"]),
            ],
            json!([
                ["authorizationRequired"],
                ["softReset"],
                ["connection", false],
                ["awaitLead"],
                ["stop"]
            ]),
        ),
        (
            vec![
                json!(["releaseDelegate"]),
                json!(["engineAuthorizationRequired"]),
                json!(["engineSoftReset"]),
                json!(["engineConnection", true]),
                json!(["requestId", 41]),
            ],
            json!([["requestId", "41"]]),
        ),
    ]);
}

#[test]
fn dropped_connections_are_counted_by_role_until_another_observer_takes_over() {
    run(vec![
        main_session(),
        (
            vec![
                json!(["engineDrop", "probe_timeout", false, 1.25]),
                json!(["report"]),
            ],
            json!([
                summaries(
                    0,
                    json!([]),
                    connection_summary(
                        json!({}),
                        0,
                        Some(json!({"main": {"probe_timeout_unanswered": 1}}))
                    )
                ),
                ["failures", []]
            ]),
        ),
        (
            vec![
                json!(["observe", "m"]),
                json!(["engineDrop", "racer_won", true, 2.5]),
                json!(["report"]),
            ],
            json!([
                ["observed"],
                ["drop", "racer_won", true, 2.5],
                summaries(
                    0,
                    json!([]),
                    connection_summary(
                        json!({}),
                        0,
                        Some(json!({"main": {"probe_timeout_unanswered": 1}}))
                    )
                ),
                ["failures", []]
            ]),
        ),
    ]);
}

#[test]
fn an_engine_that_cannot_tell_why_connections_drop_is_not_observed() {
    run(vec![(
        vec![
            json!(["reportsDrops", false]),
            json!(["session", "m", {"dc": 3}]),
            json!(["observe", "m"]),
            json!(["engineDrop", "probe_timeout", false, 1.0]),
        ],
        json!([["session", 3, "main", false], ["made", 3], ["noObserver"]]),
    )]);
}

#[test]
fn a_counting_engine_counts_requests_by_method_only_after_counting_starts() {
    super::require_linked_backend();
    let actions = json!([
        ["countingKind"],
        ["countingSession", "c", 3],
        ["take"],
        ["pause", "c", false],
        ["online", "c", true],
        ["lead", "c"],
        ["sink", "c"],
        ["observe", "c"],
        ["request", "a", "help.getConfig", [1, 2, 3, 4]],
        ["add", "c", "a", false],
        ["take"],
        ["summary"],
        ["take"],
        ["startCounting"],
        ["add", "c", "a", false],
        ["add", "c", "a", true],
        ["stop", "c"],
        ["take"],
        ["summary"],
        ["take"]
    ]);
    let out = crate::common::batch("linked-net_engine", &[json!({"actions": actions})]);
    let trace = out[0].as_array().unwrap();
    assert_eq!(
        trace[0],
        json!([
            ["kind", true],
            ["activated"],
            ["deactivated"],
            ["session", 3, "main", true],
            ["made", 3]
        ])
    );
    assert_eq!(
        trace[1],
        json!([
            ["paused", false],
            ["online", true],
            ["awaitLead"],
            ["sink"],
            ["observed"],
            ["added", 0, [1, 2, 3, 4]]
        ])
    );
    let summary = |index: usize| trace[index].as_array().unwrap()[0][1].as_str().unwrap();
    assert_eq!(trace[2].as_array().unwrap().len(), 1);
    assert!(
        summary(2)
            .starts_with("count summary path=- polls=0 requestsBeforeTitle=- methods= marks= p="),
        "{}",
        summary(2)
    );
    assert_eq!(
        trace[3],
        json!([
            ["added", 1, [1, 2, 3, 4]],
            ["added", 2, [1, 2, 3, 4]],
            ["stop"]
        ])
    );
    assert!(
        summary(4).starts_with(
            "count summary path=- polls=0 requestsBeforeTitle=2 methods=unknown:2 marks= p="
        ),
        "{}",
        summary(4)
    );
}
