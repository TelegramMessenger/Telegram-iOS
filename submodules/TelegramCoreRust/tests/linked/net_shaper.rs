use serde_json::{json, Value};

fn trace(actions: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    let out = crate::common::batch("linked-net_shaper", &[json!({"actions": actions})]);
    out[0].as_array().unwrap().clone()
}

fn run(steps: Vec<(Vec<Value>, Value)>) {
    let mut actions = Vec::new();
    let mut expected = Vec::new();
    for (step, row) in steps {
        let count = row.as_array().unwrap().len();
        actions.extend(step);
        actions.push(json!(["take", count]));
        expected.push(row);
    }
    let out = trace(actions);
    assert_eq!(out.len(), expected.len());
    for (index, (row, expected)) in out.iter().zip(&expected).enumerate() {
        assert_eq!(row, expected, "step {index}");
    }
}

#[test]
fn named_profiles_are_fixed_and_custom_ones_take_bandwidth_and_round_trip_milliseconds() {
    run(vec![(
        [
            "wifi",
            "lte",
            "poor-lte",
            "3g",
            "step-down",
            "8000,250",
            "8000,0",
            "0,10",
            "-1,10",
            "8000,-1",
            "8000",
            "8000,10,1",
            "fast,10",
            "8000,slow",
            "",
            "WIFI",
        ]
        .iter()
        .map(|name| json!(["named", name]))
        .collect(),
        json!([
            ["named", ["wifi", [[0, 50000000]], 0.02]],
            ["named", ["lte", [[0, 10000000]], 0.06]],
            ["named", ["poor-lte", [[0, 3000000]], 0.15]],
            ["named", ["3g", [[0, 1500000]], 0.3]],
            [
                "named",
                [
                    "step-down",
                    [[0, 10000000], [30, 1000000], [60, 10000000]],
                    0.08
                ]
            ],
            ["named", ["8000,250", [[0, 8000]], 0.25]],
            ["named", ["8000,0", [[0, 8000]], 0]],
            ["named", null],
            ["named", null],
            ["named", null],
            ["named", null],
            ["named", null],
            ["named", null],
            ["named", null],
            ["named", null],
            ["named", null]
        ]),
    )]);
}

#[test]
fn a_held_response_queues_behind_the_link_and_the_bandwidth_follows_the_step_in_force_when_it_starts(
) {
    run(vec![(
        vec![
            json!(["shaper", [[0.0, 8000.0], [10.0, 16000.0]], 0.5, 100.0]),
            json!(["hold", 1000, 100.0, 100.0]),
            json!(["hold", 1000, 100.0, 101.0]),
            json!(["hold", 2000, 110.0, 110.0]),
            json!(["hold", 0, 110.0, 200.0]),
        ],
        json!([
            ["hold", 1.5],
            ["hold", 1.5],
            [
                "log",
                "DebugNetworkShaper",
                "profile=test responses=3 bytes=4000 meanHoldMs=1500"
            ],
            ["hold", 1.5],
            [
                "log",
                "DebugNetworkShaper",
                "profile=test responses=1 bytes=0 meanHoldMs=0"
            ],
            ["hold", 0]
        ]),
    )]);
}

#[test]
fn a_profile_without_steps_or_with_a_tiny_rate_uses_one_bit_per_second() {
    run(vec![(
        vec![
            json!(["shaper", [], 0.0, 0.0]),
            json!(["hold", 2, 0.0, 0.0]),
            json!(["shaper", [[0.0, 0.25]], 0.0, 0.0]),
            json!(["hold", 1, 0.0, 0.0]),
        ],
        json!([["hold", 16], ["hold", 8]]),
    )]);
}

#[test]
fn responses_are_summarised_to_the_log_at_most_every_two_seconds_from_the_first_one() {
    run(vec![(
        vec![
            json!(["shaper", [[0.0, 8192.0]], 0.0, 0.0]),
            json!(["hold", 1024, 0.0, 0.0]),
            json!(["hold", 1024, 0.0, 1.5]),
            json!(["hold", 512, 0.0, 2.0]),
            json!(["hold", 128, 3.0, 3.0]),
            json!(["hold", 128, 4.5, 4.5]),
        ],
        json!([
            ["hold", 1],
            ["hold", 0.5],
            [
                "log",
                "DebugNetworkShaper",
                "profile=test responses=3 bytes=2560 meanHoldMs=666"
            ],
            ["hold", 0.5],
            ["hold", 0.125],
            [
                "log",
                "DebugNetworkShaper",
                "profile=test responses=2 bytes=256 meanHoldMs=125"
            ],
            ["hold", 0.125]
        ]),
    )]);
}

#[test]
fn an_unshaped_response_passes_through_with_its_errors_and_completion() {
    run(vec![
        (
            vec![
                json!(["shaper", [[0.0, 1e18]], 0.0, null]),
                json!(["shaped", "a"]),
                json!(["next", "a", 4]),
                json!(["next", "a", 5]),
                json!(["complete", "a"]),
            ],
            json!([
                ["measured", "a", 4],
                ["value", "a", 4],
                ["measured", "a", 5],
                ["value", "a", 5],
                ["completed", "a"],
                ["disposed", "a"]
            ]),
        ),
        (
            vec![json!(["shaped", "b"]), json!(["fail", "b", "no"])],
            json!([["error", "b", "no"], ["disposed", "b"]]),
        ),
    ]);
}

#[test]
fn a_held_response_is_delivered_later_and_only_the_newest_value_survives() {
    run(vec![(
        vec![
            json!(["shaper", [[0.0, 1e18]], 0.2, null]),
            json!(["shaped", "a"]),
            json!(["next", "a", 4]),
            json!(["next", "a", 5]),
            json!(["complete", "a"]),
        ],
        json!([
            ["measured", "a", 4],
            ["measured", "a", 5],
            ["disposed", "a"],
            ["value", "a", 5],
            ["completed", "a"]
        ]),
    )]);
}

#[test]
fn a_held_response_is_lost_when_the_source_fails_before_it_is_delivered() {
    run(vec![
        (
            vec![
                json!(["shaper", [[0.0, 1e18]], 0.2, null]),
                json!(["shaped", "a"]),
                json!(["next", "a", 4]),
                json!(["fail", "a", "late"]),
            ],
            json!([
                ["measured", "a", 4],
                ["error", "a", "late"],
                ["disposed", "a"]
            ]),
        ),
        (
            vec![
                json!(["shaped", "b"]),
                json!(["next", "b", 4]),
                json!(["dispose", "b"]),
            ],
            json!([["measured", "b", 4], ["disposed", "b"]]),
        ),
    ]);
}

#[test]
fn simulating_the_premium_speed_limit_is_a_switch_that_publishes_only_changes() {
    run(vec![
        (
            vec![json!(["watchPremium"])],
            json!([["premiumChanged", false]]),
        ),
        (
            vec![
                json!(["premium", false]),
                json!(["premium", true]),
                json!(["premium", true]),
                json!(["premium", false]),
            ],
            json!([
                ["premium", false],
                ["premiumChanged", true],
                ["premium", true],
                ["premium", true],
                ["premiumChanged", false],
                ["premium", false]
            ]),
        ),
    ]);
}

#[test]
fn media_parts_are_recognised_by_their_little_endian_constructor() {
    run(vec![(
        [
            vec![0x21, 0xa6, 0x04, 0xb3],
            vec![0x3d, 0x67, 0x7b, 0xde, 1, 2],
            vec![0xbe, 0x35, 0x53, 0xbe],
            vec![0xda, 0x69, 0x5f, 0x39],
            vec![0xb3, 0x04, 0xa6, 0x21],
            vec![0x21, 0xa6, 0x04],
            vec![0xa1, 0xcf, 0x72, 0x30],
            vec![],
        ]
        .iter()
        .map(|bytes| json!(["mediaPart", bytes]))
        .collect(),
        json!([
            ["mediaPart", true],
            ["mediaPart", true],
            ["mediaPart", true],
            ["mediaPart", true],
            ["mediaPart", false],
            ["mediaPart", false],
            ["mediaPart", false],
            ["mediaPart", false]
        ]),
    )]);
}

#[test]
fn a_simulated_wait_is_handed_to_the_request_policy_and_its_answer_is_ignored() {
    run(vec![(
        vec![json!(["answer", true]), json!(["answer", false])],
        json!([
            ["policy", 0, "FLOOD_PREMIUM_WAIT_0", 0],
            ["policy", 0, "FLOOD_PREMIUM_WAIT_0", 0]
        ]),
    )]);
}

#[test]
fn every_reachability_other_than_none_counts_as_wifi_on_desktop_only() {
    let cellular = if super::reference_platform() == "ios" {
        "cellular"
    } else {
        "wifi"
    };
    run(vec![(
        vec![json!(["mapTypes"])],
        json!([[
            "mapped",
            [["none", "none"], ["wifi", "wifi"], ["cellular", cellular]]
        ]]),
    )]);
}

#[test]
fn the_current_network_type_follows_reachability_through_the_mapping_without_repeats() {
    let out = trace(vec![json!(["currentType"])]);
    let rows = out[0].as_array().unwrap();
    let values = |kind: &str| -> Vec<String> {
        rows.iter()
            .filter(|row| row[0] == kind)
            .map(|row| row[1].as_str().unwrap().to_owned())
            .collect()
    };
    let mut mapped: Vec<String> = values("reachability")
        .iter()
        .map(|value| match value.as_str() {
            "cellular" if super::reference_platform() == "ios" => "cellular".to_owned(),
            "none" => "none".to_owned(),
            _ => "wifi".to_owned(),
        })
        .collect();
    mapped.dedup();
    let settled = |mut values: Vec<String>| {
        if values.len() > 1 && values[0] == "none" {
            values.remove(0);
        }
        values
    };
    assert!(!mapped.is_empty());
    assert_eq!(settled(values("type")), settled(mapped));
}
