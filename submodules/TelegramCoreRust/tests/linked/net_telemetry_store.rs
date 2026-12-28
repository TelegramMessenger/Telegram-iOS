use serde_json::{json, Value};

const ONLINE: [bool; 4] = [true, true, false, false];

fn run(actions: Vec<Value>) -> Vec<Value> {
    run_files(json!({"actions": actions}))
}

fn state(flags: [bool; 4], proxy: Option<&str>, issues: bool) -> Value {
    json!([
        "connection",
        [flags[0], flags[1], flags[2], flags[3], proxy, issues]
    ])
}

fn run_files(input: Value) -> Vec<Value> {
    super::require_linked_backend();
    let out = crate::common::batch("linked-net_telemetry_store", &[input]);
    out[0].as_array().unwrap().clone()
}

const ZEROS: &str = "[0,0,0,0,0,0,0,0,0,0,0,0,0,0]";

fn stored(sequence: i64, failure: &str, code: i64, error: &str) -> String {
    format!("{{\"app\":\"1.0\",\"cellular\":false,\"code\":{code},\"connection\":[],\"datacenter\":2,\"duration\":0,\"engine\":\"rust\",\"error\":\"{error}\",\"expected_bytes\":0,\"failure\":\"{failure}\",\"flood_wait\":0,\"hour\":7200,\"latency_samples\":0,\"layer\":214,\"method\":\"help.getConfig\",\"request_bytes\":128,\"retries\":0,\"role\":\"main\",\"schema\":1,\"sequence\":{sequence},\"server_errors\":0,\"spanned_suspension\":false,\"system\":\"macos-1.0.0\",\"uptime\":0,\"via_proxy\":false}}\n")
}

fn method(name: &str, count: i64, failures: &str) -> String {
    format!("{{\"count\":{count},\"engine\":\"rust\",\"failures\":{failures},\"latency\":{ZEROS},\"method\":\"{name}\",\"retries\":0,\"role\":\"main\"}}")
}

fn period(from: i64, app: &str, variant: Option<&str>) -> String {
    let variant = variant
        .map(|v| format!(",\"variant\":\"{v}\""))
        .unwrap_or_default();
    format!("{{\"app\":\"{app}\",\"connection_seconds\":{{}},\"disconnects\":0,\"dropped_failures\":0,\"from_time\":{from},\"layer\":214,\"session_resets\":0,\"system\":\"macos-1.0.0\",\"time_to_online\":{ZEROS},\"transitions\":0{variant}}}")
}

fn state_file(ended: &str, methods: &str, next: i64, period: &str, schema: i64) -> String {
    format!("{{\"ended\":[{ended}],\"methods\":[{methods}],\"next_sequence\":{next},\"period\":{period},\"schema\":{schema}}}")
}

fn fail(id: &str, error: &str) -> Vec<Value> {
    vec![
        json!(["begin", id, "help.getConfig", "main", 2, 100, 0]),
        json!(["fail", id, 400, error, 0]),
    ]
}

fn files() -> Value {
    json!(["files", ["failures.jsonl", "state.json"]])
}

fn actions(parts: Vec<Vec<Value>>) -> Vec<Value> {
    parts.into_iter().flatten().collect()
}

#[test]
fn failures_and_the_current_period_are_written_and_restored_across_launches() {
    let trace = run_files(json!({"actions": actions(vec![
        vec![json!(["wall", 7210.0]), json!(["open", {}])],
        fail("a", "FIRST"),
        vec![json!(["write"]), files(), json!(["write"]), json!(["close"]), json!(["wall", 7300.0]), json!(["open", {}]), json!(["state"])],
        fail("b", "SECOND"),
        vec![json!(["write"]), files(), json!(["close"]), json!(["wall", 7400.0]), json!(["open", {"app": "2.0 beta"}]), json!(["state"]), json!(["write"]), files(), json!(["report", 10])],
    ])}));
    let first = stored(1, "client", 400, "FIRST");
    let second = stored(2, "client", 400, "SECOND");
    assert_eq!(
        trace[0],
        json!({"failures.jsonl": first, "state.json": state_file("", &method("help.getConfig", 1, "{\"client\":1}"), 2, &period(7210, "1.0", None), 1)})
    );
    assert_eq!(trace[1], json!([7210, 0, 1]));
    assert_eq!(
        trace[2],
        json!({"failures.jsonl": format!("{first}{second}"), "state.json": state_file("", &method("help.getConfig", 2, "{\"client\":2}"), 3, &period(7210, "1.0", None), 1)})
    );
    assert_eq!(trace[3], json!([7400, 1, 2]));
    let ended = format!(
        "{{\"app\":\"1.0\",\"connection\":{{\"disconnects\":0,\"seconds\":{{}},\"session_resets\":0,\"time_to_online\":{ZEROS},\"transitions\":0}},\"dropped_failures\":0,\"from_hour\":7200,\"layer\":214,\"methods\":[{}],\"requests\":2,\"schema\":1,\"system\":\"macos-1.0.0\",\"to_hour\":7200}}",
        method("help.getConfig", 2, "{\"client\":2}")
    );
    assert_eq!(
        trace[4]["state.json"],
        state_file(&ended, "", 3, &period(7400, "2.0_beta", None), 1)
    );
    assert_eq!(trace[5]["summaries"].as_array().unwrap().len(), 2);
    assert_eq!(trace[5]["summaries"][1]["app"], "2.0_beta");
    assert_eq!(trace[5]["summaries"][1]["requests"], 0);
}

#[test]
fn damaged_or_foreign_state_keeps_only_what_is_still_meaningful() {
    let many: String = (1..=300).map(|n| stored(n, "client", 400, "OLD")).collect();
    let damaged = format!(
        "not json\n{}{}",
        stored(7, "server", 500, "A"),
        stored(9, "server", 500, "B")
    );
    let ended = format!(
        "{{\"app\":\"0.9\",\"connection\":{{\"disconnects\":0,\"seconds\":{{}},\"session_resets\":0,\"time_to_online\":{ZEROS},\"transitions\":0}},\"dropped_failures\":0,\"from_hour\":0,\"layer\":200,\"methods\":[],\"requests\":0,\"schema\":1,\"system\":\"x\",\"to_hour\":0}}"
    );
    let nine = vec![ended.clone(); 9].join(",");
    let short = period(100, "1.0", None).replace(ZEROS, "[0]");
    let unknown = method("help.getNearestDc", 4, "{}").replace("\"rust\"", "\"swift\"");
    let mixed = format!("{unknown},{}", method("help.getConfig", 3, "{}"));
    let cases: Vec<(Value, Value)> = vec![
        (json!({"failures.jsonl": many}), json!([7210, 0, 256])),
        (
            json!({"failures.jsonl": damaged, "state.json": state_file(&nine, &mixed, 2, &period(100, "1.0", None), 2)}),
            json!([7210, 0, 2]),
        ),
        (
            json!({"state.json": state_file(&nine, &mixed, 41, &short, 1)}),
            json!([7210, 8, 0]),
        ),
        (
            json!({"state.json": state_file(&nine, &mixed, 41, &period(100, "1.0", None), 1)}),
            json!([100, 8, 0]),
        ),
        (json!({"state.json": "{"}), json!([7210, 0, 0])),
    ];
    let expected_requests = [
        vec![0],
        vec![0],
        vec![0, 0, 0, 0, 0, 0, 0, 0, 0],
        vec![0, 0, 0, 0, 0, 0, 0, 0, 3],
        vec![0],
    ];
    let expected_sequence = [301, 10, 41, 41, 1];
    for (index, (contents, restored)) in cases.into_iter().enumerate() {
        let mut list = vec![
            json!(["wall", 7210.0]),
            json!(["open", {}]),
            json!(["state"]),
            json!(["report", 0]),
        ];
        list.extend(fail("n", "NEW"));
        list.push(json!(["sequences"]));
        let trace = run_files(json!({"files": contents, "actions": list}));
        assert_eq!(trace[0], restored, "case {index}");
        let requests: Vec<i64> = trace[1]["summaries"]
            .as_array()
            .unwrap()
            .iter()
            .map(|s| s["requests"].as_i64().unwrap())
            .collect();
        assert_eq!(requests, expected_requests[index], "case {index}");
        assert_eq!(trace[2][2], expected_sequence[index], "case {index}");
    }
}

#[test]
fn the_failure_file_is_trimmed_and_committed_reports_are_removed_from_it() {
    let many: String = (1..=511).map(|n| stored(n, "client", 400, "OLD")).collect();
    let trace = run_files(
        json!({"files": {"failures.jsonl": many}, "actions": actions(vec![
            vec![json!(["wall", 7210.0]), json!(["open", {}]), json!(["lines"])],
            fail("n", "NEW"),
            vec![json!(["lines"]), json!(["sequences"]), json!(["take", 100]), json!(["commit"]), json!(["commit"]), json!(["sequences"]), json!(["lines"]), json!(["take", 1000]), json!(["commit"]), json!(["sequences"]), json!(["lines"]), json!(["take", -1]), json!(["commit"]), json!(["files", ["failures.jsonl"]])],
        ])}),
    );
    assert_eq!(trace[0], 511);
    assert_eq!(trace[1], 256);
    assert_eq!(trace[2], json!([256, 257, 512]));
    assert_eq!(trace[3]["failures"].as_array().unwrap().len(), 100);
    assert_eq!(trace[3]["failures"][99]["sequence"], 356);
    assert_eq!(trace[4], json!([156, 357, 512]));
    assert_eq!(trace[5], 156);
    assert_eq!(trace[6]["failures"].as_array().unwrap().len(), 156);
    assert_eq!(trace[7], json!([0, 0, 0]));
    assert_eq!(trace[8], 0);
    assert_eq!(trace[9]["failures"], json!([]));
    assert_eq!(trace[10], json!({"failures.jsonl": ""}));
}

#[test]
fn memory_only_recorders_report_without_files() {
    for directory in ["none", "blocked"] {
        let trace = run_files(json!({"actions": actions(vec![
            vec![json!(["wall", 7210.0]), json!(["open", {"directory": directory}])],
            fail("a", "X"),
            vec![json!(["write"]), json!(["sequences"]), json!(["take", 5]), json!(["commit"]), json!(["sequences"]), files()],
        ])}));
        assert_eq!(trace[0], json!([1, 1, 1]), "{directory}");
        assert_eq!(trace[2], json!([0, 0, 0]));
        assert_eq!(
            trace[3],
            json!({"failures.jsonl": null, "state.json": null})
        );
    }
}

#[test]
fn a_delayed_flush_saves_at_most_once_a_minute() {
    let trace = run_files(json!({"actions": [
        ["wall", 7210.0], ["open", {}],
        ["begin", "a", "help.getConfig", "main", 2, 100, 0], ["complete", "a", 0],
        ["sleep", 5.6], ["files", ["state.json"]],
        ["clock", 10.0],
        ["begin", "b", "help.getConfig", "main", 2, 100, 0], ["complete", "b", 0],
        ["sleep", 5.6], ["files", ["state.json"]],
        ["begin", "c", "help.getConfig", "main", 2, 100, 0], ["complete", "c", 0],
        ["clock", 59.8],
        ["sleep", 5.6], ["files", ["state.json"]],
        ["variant", "next"], ["files", ["state.json"]]
    ]}));
    let counts: Vec<String> = trace
        .iter()
        .map(|t| {
            let state: Value = serde_json::from_str(t["state.json"].as_str().unwrap()).unwrap();
            format!(
                "{} {}",
                state["methods"]
                    .get(0)
                    .map(|m| m["count"].clone())
                    .unwrap_or(json!(0)),
                state["ended"].as_array().unwrap().len()
            )
        })
        .collect();
    assert_eq!(counts, ["1 0", "1 0", "1 0", "0 1"]);
}

#[test]
fn connection_history_drops_and_labels_travel_with_failures_and_summaries() {
    let mut list = vec![
        json!(["wall", 7210.0]),
        json!(["open", {"variant": "a"}]),
        state([false, false, false, false], None, false),
        state([true, false, false, false], None, false),
        json!(["clock", 2.0]),
        state([true, false, false, false], Some("proxy"), true),
        json!(["clock", 3.0]),
        state([true, true, true, false], Some("proxy"), false),
        json!(["clock", 4.0]),
        state([true, true, false, true], Some("proxy"), false),
        state(ONLINE, Some("proxy"), false),
        json!(["online", true]),
        json!(["reset"]),
        json!(["connDrop", "main", "probe_timeout", true, 1.25]),
        json!(["connDrop", "main", "Probe Timeout!", false, 0.5]),
        json!(["connDrop", "media", "racer_won", false, 2.0]),
        json!(["clock", 10.0]),
    ];
    list.extend(fail("a", "X"));
    list.push(json!([
        "failures",
        [
            "connection",
            "drops",
            "since_online",
            "user_online",
            "via_proxy",
            "variant"
        ]
    ]));
    list.push(json!(["report", 0]));
    let trace = run(list);
    assert_eq!(
        trace[0],
        json!([{
            "variant": "a", "via_proxy": true, "user_online": true, "since_online": 0,
            "connection": [
                {"ago": 10, "state": "waiting_network"}, {"ago": 10, "state": "connecting"},
                {"ago": 8, "state": "connecting_proxy_issues"}, {"ago": 7, "state": "updating"},
                {"ago": 6, "state": "online"}
            ],
            "drops": [
                {"ago": 6, "reason": "probe_timeout", "answered": true, "age": 1.25},
                {"ago": 6, "reason": "other", "answered": false, "age": 0.5}
            ]
        }])
    );
    let summary = &trace[1]["summaries"][0];
    assert_eq!(summary["variant"], "a");
    assert_eq!(
        summary["connection"],
        json!({"seconds": {"waiting_network": 0, "connecting": 2, "connecting_proxy_issues": 1, "updating": 1, "online": 6},
               "transitions": 4, "disconnects": 0, "time_to_online": [0,0,0,0,0,0,0,0,1,0,0,0,0,0], "session_resets": 1,
               "drops": {"main": {"probe_timeout": 1, "other_unanswered": 1}, "media": {"racer_won_unanswered": 1}}})
    );
}

#[test]
fn connection_and_drop_histories_keep_only_their_latest_entries() {
    let mut list = vec![json!(["wall", 7210.0]), json!(["open", {}])];
    for index in 0..30 {
        list.push(json!(["clock", index]));
        list.push(state([index % 2 == 0, false, false, false], None, false));
    }
    for index in 0..40 {
        list.push(json!(["clock", 100 + index]));
        list.push(json!([
            "connDrop",
            "worker",
            format!("reason_{index}"),
            true,
            1.0
        ]));
    }
    list.push(json!(["connDrop", "worker", "reason_0", true, 1.0]));
    list.push(json!(["clock", 140.0]));
    list.extend(fail("m", "X"));
    list.push(json!(["begin", "w", "help.getConfig", "worker", 2, 100, 0]));
    list.push(json!(["fail", "w", 400, "X", 0]));
    list.push(json!(["clock", 300.0]));
    list.push(json!([
        "begin",
        "late",
        "help.getConfig",
        "worker",
        2,
        100,
        0
    ]));
    list.push(json!(["fail", "late", 400, "X", 0]));
    list.push(json!(["failures", ["connection", "drops", "since_online"]]));
    list.push(json!(["report", 0]));
    let trace = run(list);
    let records = trace[0].as_array().unwrap();
    assert_eq!(records[0].get("drops"), Some(&Value::Null));
    assert_eq!(records[0]["since_online"], Value::Null);
    let connection = records[0]["connection"].as_array().unwrap();
    assert_eq!(connection.len(), 24);
    assert_eq!(connection[0], json!({"ago": 134, "state": "connecting"}));
    assert_eq!(
        connection[23],
        json!({"ago": 111, "state": "waiting_network"})
    );
    let drops: Vec<Value> = (33..40)
        .map(|index| json!({"ago": 40 - index, "reason": format!("reason_{index}"), "answered": true, "age": 1}))
        .chain([json!({"ago": 1, "reason": "reason_0", "answered": true, "age": 1})])
        .collect();
    assert_eq!(records[1]["drops"], Value::Array(drops));
    assert_eq!(records[2]["drops"], Value::Null);
    let counts = trace[1]["summaries"][0]["connection"]["drops"]["worker"]
        .as_object()
        .unwrap()
        .clone();
    assert_eq!(counts.len(), 32);
    assert_eq!(counts["reason_0"], 2);
    assert_eq!(counts["reason_31"], 1);
    assert!(!counts.contains_key("reason_32"));
}

#[test]
fn a_changed_variant_ends_the_period_and_only_eight_ended_periods_are_kept() {
    let mut list = vec![
        json!(["wall", 7210.0]),
        json!(["open", {}]),
        json!(["variant", null]),
        json!(["variant", "empty"]),
        json!(["state"]),
    ];
    for index in 0..10 {
        list.push(json!(["wall", 7210.0 + 3600.0 * index as f64]));
        list.push(json!(["reset"]));
        list.push(json!(["variant", format!("v{index}")]));
    }
    list.push(json!(["state"]));
    list.push(json!(["report", 0]));
    let trace = run(list);
    assert_eq!(trace[0], json!([7210, 0, 0]));
    assert_eq!(trace[1], json!([39610, 8, 0]));
    let rows: Vec<Value> = trace[2]["summaries"]
        .as_array()
        .unwrap()
        .iter()
        .map(|s| {
            json!([
                s["variant"],
                s["from_hour"],
                s["to_hour"],
                s["connection"]["session_resets"]
            ])
        })
        .collect();
    assert_eq!(rows[0], json!(["v1", 10800, 14400, 1]));
    assert_eq!(rows[7], json!(["v8", 36000, 39600, 1]));
    assert_eq!(rows[8], json!(["v9", 39600, 39600, 0]));
    assert_eq!(rows.len(), 9);
}

#[test]
fn report_due_rules_follow_the_interval_the_buffer_and_ended_periods() {
    let trace = run(vec![json!([
        "due",
        [
            [10000.0, 0.0, 200, 1, false, 3600.0],
            [0.0, 1.0, 0, 0, true, 3600.0],
            [3600.0, 0.0, 0, 0, true, 3600.0],
            [3599.0, 0.0, 200, 1, true, 7200.0],
            [3600.0, 0.0, 127, 0, true, 7200.0],
            [3600.0, 0.0, 128, 0, true, 7200.0],
            [3600.0, 0.0, 0, 1, true, 7200.0]
        ]
    ])]);
    assert_eq!(
        trace[0],
        json!([false, true, true, false, false, true, true])
    );
}

#[test]
fn a_report_becomes_a_summary_event_per_busy_period_and_chunked_failure_events() {
    let mut list = vec![
        json!(["wall", 7210.0]),
        json!(["open", {}]),
        json!(["variant", "quiet"]),
        json!(["reset"]),
        json!(["variant", "busy"]),
    ];
    for id in ["a", "b", "c"] {
        list.extend(fail(id, "X"));
    }
    list.push(json!(["take", 3]));
    list.push(json!(["events", -1, 2]));
    list.push(json!(["events", 255, 0]));
    let trace = run(list);
    let report = trace[0].clone();
    let events = trace[1].as_array().unwrap();
    assert_eq!(events.len(), 4);
    for (index, event) in events.iter().take(2).enumerate() {
        let mut expected = report["summaries"][index].clone();
        expected["report_id"] = json!("ffffffffffffffff");
        expected["part"] = json!(index);
        expected["parts"] = json!(2);
        expected["failure_count"] = json!(3);
        assert_eq!(event, &json!(["network_telemetry_summary", expected]));
    }
    for (index, offset) in [(2usize, 0usize), (3, 2)] {
        let records: Vec<Value> = report["failures"].as_array().unwrap()
            [offset..(offset + 2).min(3)]
            .iter()
            .map(|record| {
                let mut record = record.clone();
                for key in ["spanned_suspension", "cellular", "via_proxy"] {
                    let flag = record[key].clone();
                    record[key] = json!(["bool", flag]);
                }
                record
            })
            .collect();
        assert_eq!(
            events[index],
            json!(["network_telemetry_failures", {"schema": 1, "report_id": "ffffffffffffffff", "offset": offset, "records": records}])
        );
    }
    let single = trace[2].as_array().unwrap();
    assert_eq!(single.len(), 5);
    assert_eq!(single[0][1]["report_id"], "ff");
    assert_eq!(single[4][1]["offset"], 2);
}

#[test]
fn the_reporter_commits_a_due_report_as_soon_as_it_is_queued() {
    let trace = run(vec![
        json!(["wall", 7210.0]),
        json!(["open", {}]),
        json!(["reporter", false, null, true]),
        json!(["reporter", true, null, true]),
        json!(["wall", 10810.0]),
        json!(["reporter", true, null, true]),
        json!(["begin", "a", "help.getConfig", "main", 2, 100, 0]),
        json!(["fail", "a", 400, "X", 0]),
        json!(["wall", 14410.0]),
        json!(["reporter", true, null, false]),
        json!(["begin", "b", "help.getConfig", "main", 2, 100, 0]),
        json!(["fail", "b", 400, "X", 0]),
        json!(["wall", 18010.0]),
        json!(["reporter", true, null, true]),
        json!(["state"]),
        json!(["begin", "c", "help.getConfig", "main", 2, 100, 0]),
        json!(["fail", "c", 400, "X", 0]),
        json!(["wall", 25210.0]),
        json!(["reporter", true, "arm", true]),
        json!(["state"]),
        json!(["managed"]),
        json!(["encode"]),
        json!(["shouldRecord"]),
        json!(["system"]),
        json!(["shared"]),
    ]);
    assert_eq!(trace[0], json!([true, [], 0, 0]));
    assert_eq!(trace[1], json!([true, [], 0, 0]));
    assert_eq!(trace[2], json!([true, [], 0, 0]));
    let types = json!([["network_telemetry_summary", "network_telemetry_failures"]]);
    assert_eq!(trace[3], json!([false, types, 1, 0]));
    assert_eq!(trace[4], json!([true, types, 1, 0]));
    assert_eq!(trace[5], json!([18010, 0, 0]));
    assert_eq!(
        &trace[6..8],
        &[json!([true, [], 0, 1]), json!([25210, 1, 1])]
    );
    assert_eq!(&trace[8..10], &[json!(true), json!(true)]);
    assert_eq!(
        trace[10],
        json!({"some_flag": ["bool", true], "count": 3, "ratio": 0.5, "missing": null, "nested": [{"a": null, "b": "c"}]})
    );
    assert_eq!(&trace[11..13], &[json!(true), json!(true)]);
    let records = super::reference_platform() == "ios";
    assert_eq!(trace[13], json!([records, records]));
    let version = trace[14][1].as_str().unwrap();
    assert_eq!(
        trace[14][0],
        format!("{}-{version}", super::reference_platform())
    );
    assert_eq!(trace[15], json!([true, false]));
}
