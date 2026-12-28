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
    let quiet = if super::reference_platform() == "ios" {
        0.0
    } else {
        0.5
    };
    let logged = |count: i64| json!(["logged", on_ios(json!(count), json!(0)), quiet]);
    let trace = run(json!([
        [
            "stats",
            [[999, 0, 2, 1.0, 1.0, 3.0], [5, 0, 2, 7.0, 0.0, 1.0]]
        ],
        ["stats", [[1, 0, 2, 1001.0, 1.0, 3.0]]],
        logged(1),
        [
            "stats",
            [
                [1, 0, 1, (4 * MIB - 1) as f64, 1.0, 1.0],
                [1, 1, 4, (2 * MIB) as f64, 2.0, 3.0]
            ]
        ],
        ["stats", [[1, 1, 4, (2 * MIB) as f64, 4.0, 4.5]]],
        logged(2),
        ["stats", [[1, 1, 4, (4 * MIB) as f64, 0.5, 0.75]]],
        logged(3)
    ]));
    let first = download(0, 2, 2, json!(2));
    let second = download(1, 4, 786432, json!(0.75));
    let third = download(1, 4, 8 * MIB, json!(0.25));
    assert_eq!(trace[0], on_ios(json!([first]), json!([])));
    assert_eq!(trace[1], on_ios(json!([first, second]), json!([])));
    assert_eq!(trace[2], on_ios(json!([first, second, third]), json!([])));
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
