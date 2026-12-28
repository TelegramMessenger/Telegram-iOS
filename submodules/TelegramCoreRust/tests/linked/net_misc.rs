use serde_json::{json, Value};

fn run(actions: Value) -> Vec<Value> {
    super::require_linked_backend();
    let out = crate::common::batch("linked-net_misc", &[json!({"actions": actions})]);
    out[0].as_array().unwrap().clone()
}

fn on_ios(value: Value, elsewhere: Value) -> Value {
    if super::reference_platform() == "ios" {
        value
    } else {
        elsewhere
    }
}

fn download(network_type: i64, datacenter: i64, bandwidth: i64, delay: Value) -> Value {
    json!([
        "download",
        0,
        {"b": bandwidth, "d": datacenter, "n": network_type, "nd": delay},
        "-"
    ])
}

const MIB: i64 = 1024 * 1024;

#[test]
fn download_statistics_are_logged_as_averages_once_enough_has_arrived_only_where_legacy_events_are_allowed(
) {
    let trace = run(json!([
        [
            "stats",
            [[999, 0, 2, 1.0, 1.0, 3.0], [5, 0, 2, 7.0, 0.0, 1.0]]
        ],
        ["stats", [[1, 0, 2, 1001.0, 1.0, 3.0]]],
        ["logged"],
        [
            "stats",
            [
                [1, 0, 1, (4 * MIB - 1) as f64, 1.0, 1.0],
                [1, 1, 4, (2 * MIB) as f64, 2.0, 3.0]
            ]
        ],
        ["stats", [[1, 1, 4, (2 * MIB) as f64, 4.0, 4.5]]],
        ["logged"],
        ["stats", [[1, 1, 4, (4 * MIB) as f64, 0.5, 0.75]]],
        ["logged"]
    ]));
    let first = download(0, 2, 2, json!(2));
    let second = download(1, 4, 786432, json!(0.75));
    let third = download(1, 4, 8 * MIB, json!(0.25));
    assert_eq!(trace[0], on_ios(json!([first]), json!([])));
    assert_eq!(trace[1], on_ios(json!([first, second]), json!([])));
    assert_eq!(trace[2], on_ios(json!([first, second, third]), json!([])));
}

fn sample(count: u32, network: i32, dc: i32, bytes: f64, elapsed: f64, issue: f64) -> Value {
    json!([count, network, dc, bytes, elapsed, issue])
}

fn sort_downloads(snapshot: &mut Value) {
    snapshot.as_array_mut().unwrap().sort_by_key(|event| {
        (
            event[2]["n"].as_i64().unwrap(),
            event[2]["d"].as_i64().unwrap(),
        )
    });
}

#[test]
fn download_counts_are_per_network_and_datacenter_and_reset_after_flushing() {
    let mut trace = run(json!([
        ["stats", []],
        ["logged"],
        [
            "stats",
            [
                sample(999, 0, 2, 4.0, 2.0, 3.0),
                sample(1, 0, 2, 4_194_304.0, 0.0, 9.0),
                sample(999, 0, 3, 2.0, 2.0, 5.0),
                sample(999, 1, 2, 32.0, 4.0, 5.0)
            ]
        ],
        ["logged"],
        ["stats", [sample(1, 0, 2, 2002.0, 1.0, 1002.0)]],
        ["logged"],
        [
            "stats",
            [
                sample(1, 0, 3, 2.0, 2.0, 5.0),
                sample(1, 1, 2, 32.0, 4.0, 5.0),
                sample(1, 0, 2, 5.0, 1.0, 1.0)
            ]
        ],
        ["logged"],
        ["stats", [sample(1000, 0, 2, 5.0, 1.0, 1.0)]],
        ["logged"]
    ]));
    for snapshot in &mut trace {
        sort_downloads(snapshot);
    }
    let wifi = download(0, 2, 4, json!(2));
    let other_dc = download(0, 3, 1, json!(3));
    let cellular = download(1, 2, 8, json!(1));
    let wifi_again = download(0, 2, 5, json!(0));
    assert_eq!(
        json!(trace),
        on_ios(
            json!([
                [],
                [],
                [wifi],
                [wifi, other_dc, cellular],
                [wifi, wifi_again, other_dc, cellular]
            ]),
            json!([[], [], [], [], []])
        )
    );
}

#[test]
fn download_byte_threshold_uses_whole_bytes_per_event_and_keeps_fractional_averages() {
    let threshold = 4_194_304.0;
    let trace = run(json!([
        ["stats", [sample(1, 1, 4, threshold / 2.0 - 0.25, 1.0, 1.5)]],
        [
            "stats",
            [sample(1, 1, 4, threshold / 2.0 + 0.75, 1.0, 0.75)]
        ],
        ["logged"],
        ["stats", [sample(1, 1, 4, 1.5, 1.0, 0.0)]],
        ["logged"],
        ["stats", [sample(1, 1, 4, threshold + 1.0, 0.5, 0.75)]],
        ["logged"]
    ]));
    let exact = download(1, 4, 1_398_102, json!(-0.25));
    let above = download(1, 4, 8_388_610, json!(0.25));
    assert_eq!(
        json!(trace),
        on_ios(json!([[], [exact], [exact, above]]), json!([[], [], []]))
    );
}

fn app_log(actions: Value) -> Value {
    super::require_linked_backend();
    let input = json!({"actions": actions, "methods": ["help.saveAppLog"]});
    crate::common::batch("linked-synch_app_log", &[input])
        .pop()
        .unwrap()
}

fn app_log_types(output: &Value) -> Vec<Vec<&str>> {
    output["trace"]
        .as_array()
        .unwrap()
        .iter()
        .map(|snapshot| {
            snapshot
                .as_array()
                .unwrap()
                .iter()
                .map(|row| row[2].as_str().unwrap())
                .collect()
        })
        .collect()
}

#[test]
fn app_log_transaction_and_flush_gates_follow_platform_and_live_context() {
    let output = app_log(json!([
        ["event", null, 0, "unscoped", "empty"],
        ["transactionEvent", "transactional"],
        ["invoke"],
        ["log", "appLog"],
        ["context", "scope"],
        ["event", "scope", 0, "scoped", "empty"],
        ["invoke"],
        ["log", "appLog"],
        ["invalidate", "scope"],
        ["invoke"],
        ["log", "appLog"]
    ]));
    assert_eq!(
        json!(app_log_types(&output)),
        on_ios(
            json!([
                ["unscoped", "transactional", "sync"],
                ["unscoped", "transactional", "scoped", "sync"],
                ["unscoped", "transactional", "sync"]
            ]),
            json!([[], ["scoped", "sync"], []])
        )
    );
    assert_eq!(output["requests"]["help.saveAppLog"], json!([]));
}

#[test]
fn both_app_log_managers_apply_the_platform_gate_before_the_first_batch() {
    for lean in [false, true] {
        let output = app_log(json!([
            ["context", "scope"],
            ["raw", null, 5, "legacy", "empty"],
            ["raw", "scope", 5, "expired", "empty"],
            ["recentMany", "scope", 1, "empty"],
            ["log", "appLog"],
            ["start", "loop", "appLog", lean],
            ["log", "appLog"],
            ["stop", "loop"]
        ]));
        assert_eq!(
            json!(app_log_types(&output)),
            on_ios(
                json!([["legacy", "expired", "e0"], ["legacy", "expired", "e0"]]),
                json!([["legacy", "expired", "e0"], ["e0"]])
            ),
            "Lean manager enabled: {lean}"
        );
        assert_eq!(output["requests"]["help.saveAppLog"], json!([]));
    }
}

#[test]
fn an_address_that_is_no_url_never_answers_and_sends_nothing() {
    let trace = run(json!([["http", "", true], ["http", "", false]]));
    assert_eq!(trace, vec![json!([[], []]), json!([[], []])]);
}

#[test]
fn telemetry_reports_run_only_where_a_recording_network_may_report() {
    let trace = run(json!([["managed"], ["recording", true, "arm"]]));
    assert_eq!(trace[0], json!([false, true]));
    assert_eq!(
        trace[1],
        on_ios(json!([true, false, ["arm"]]), json!([false, true, []]))
    );
}
