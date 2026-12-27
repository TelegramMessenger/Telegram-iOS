mod common;

use common::invoke;
use serde_json::json;

#[test]
fn fetch_splits_each_priority_around_overlaps_clipping_and_exclusions() {
    let input = json!({
        "required": [
            {"priority": 0, "range": ["0", "24"]},
            {"priority": 1, "range": ["4", "14"]},
            {"priority": 1, "range": ["14", "18"]},
            {"priority": 2, "range": ["7", "10"]}
        ],
        "knownSize": "22",
        "excluded": [["8", "9"], ["20", "22"]]
    });
    let actual = invoke("fetch", input);
    assert_eq!(
        actual,
        json!({
            "initial": [[["0", "4"], ["18", "20"]], [["4", "7"], ["10", "18"]], [["7", "8"], ["9", "10"]]],
            "steps": []
        })
    );
}

#[test]
fn fetch_padding_drains_disconnected_requests_in_both_priority_buckets() {
    let input = json!({
        "required": [
            {"priority": 0, "range": ["0", "16"]},
            {"priority": 2, "range": ["2", "3"]},
            {"priority": 2, "range": ["6", "7"]}
        ],
        "excluded": [["3", "6"]],
        "selection": {"count": 3, "partSize": "8", "minPartSize": "8", "maxPartSize": "8", "alignment": "4", "boundaryLimit": "16"}
    });
    let actual = invoke("fetch", input);
    assert_eq!(
        actual,
        json!({
            "initial": [[["0", "2"], ["7", "16"]], [], [["2", "3"], ["6", "7"]]],
            "steps": [
                {"part": {"requested": ["2", "3"], "fetch": ["0", "8"]}, "remaining": [[["8", "16"]], [], []]},
                {"part": {"requested": ["8", "16"], "fetch": ["8", "16"]}, "remaining": [[], [], []]},
                {"part": null, "remaining": [[], [], []]}
            ]
        })
    );
}

#[test]
fn fetch_splits_large_offsets_at_partitions_and_pads_the_final_range() {
    let input = json!({
        "required": [{"priority": 1, "range": ["9007199254741022", "9007199254741038"]}],
        "knownSize": "9007199254741027",
        "excluded": [],
        "selection": {"count": 2, "partSize": "8", "minPartSize": "4", "maxPartSize": "16", "alignment": "4", "boundaryLimit": "32"}
    });
    let actual = invoke("fetch", input);
    assert_eq!(
        actual,
        json!({
            "initial": [[], [["9007199254741022", "9007199254741027"]], []],
            "steps": [
                {"part": {"requested": ["9007199254741022", "9007199254741024"], "fetch": ["9007199254741020", "9007199254741024"]},
                 "remaining": [[], [["9007199254741024", "9007199254741027"]], []]},
                {"part": {"requested": ["9007199254741024", "9007199254741027"], "fetch": ["9007199254741024", "9007199254741028"]},
                 "remaining": [[], [], []]}
            ]
        })
    );
}

#[test]
fn telemetry_token_limits_unicode_scalars_after_replacement() {
    let input = json!({
        "operation": "token",
        "maxLength": 5,
        "values": ["a🙂/b?c", "e\u{301}X..Z", "AZ09_.", "-._", "", "\t\u{b}"]
    });
    let actual = invoke("network-telemetry", input);
    assert_eq!(actual, json!(["a__b_", "e_X..", "AZ09_", "-._", "", "__"]));
}

#[test]
fn telemetry_error_text_preserves_only_known_text_and_safe_constants() {
    let input = json!({
        "operation": "errorText",
        "values": ["PORT_0", "PORT_00", "_NEED_2FA_9_", "PONG_", "probe timeout", "Probe timeout", "who?", "A_B123_C", "ABCDEFGHIJKLMNOPQRSTUVWXYZ_12"]
    });
    let actual = invoke("network-telemetry", input);
    assert_eq!(
        actual,
        json!([
            "PORT_0",
            "PORT_N",
            "_NEED_X_9_",
            "PONG_",
            "probe timeout",
            "OTHER",
            "OTHER",
            "A_X_C",
            "X_N"
        ])
    );
}

#[test]
fn telemetry_error_class_applies_prefix_and_code_precedence() {
    let input = json!({
        "operation": "failureClass",
        "values": [
            {"code": 520, "text": "TL_TIMEOUT"},
            {"code": 303, "text": "FLOOD_LIMIT"},
            {"code": 406, "text": "FLOOD_PREMIUM_WAIT_0"},
            {"code": 406, "text": "LOGIN"},
            {"code": 419, "text": "Flood_wait_7"},
            {"code": -2147483648_i32, "text": ""}
        ]
    });
    let actual = invoke("network-telemetry", input);
    assert_eq!(
        actual,
        json!(["parse", "migrate", "flood", "auth", "client", "server"])
    );
}

#[test]
fn telemetry_size_buckets_round_up_and_saturate_for_large_sizes() {
    let input = json!({
        "operation": "sizeBucket",
        "values": ["0", "1023", "1024", "1025", "1073741822", "1073741824", "9007199254740993"]
    });
    let actual = invoke("network-telemetry", input);
    assert_eq!(
        actual,
        json!([0, 1024, 1024, 2048, 1073741824, 1073741824, 1073741824])
    );
}

#[test]
fn throughput_measures_interval_union_per_network_at_the_window_cutoff() {
    let input = json!({
        "configuration": {"minimumBytes": "1", "window": 4},
        "steps": [
            {"add": {"bytes": "512", "duration": 2, "wifi": true, "completedAt": 11}},
            {"add": {"bytes": "1024", "duration": 2, "wifi": true, "completedAt": 10}},
            {"add": {"bytes": "4096", "duration": 4, "wifi": false, "completedAt": 11}},
            {"estimate": {"wifi": true, "now": 14}},
            {"estimate": {"wifi": false, "now": 14}},
            {"estimate": {"wifi": true, "now": 14.5}},
            {"estimate": {"wifi": true, "now": 15}},
            {"estimate": {"wifi": true, "now": 16}}
        ]
    });
    let actual = invoke("throughput", input);
    assert_eq!(actual, json!([4096, 8192, 2048, 2048, null]));
}

#[test]
fn throughput_ignores_invalid_samples_and_evicts_valid_ones_at_capacity() {
    let input = json!({
        "configuration": {"minimumBytes": "10", "minimumBusyTime": 0.125, "maximumSamples": 1},
        "steps": [
            {"add": {"bytes": "10", "duration": 0.125, "wifi": true, "completedAt": 0.125}},
            {"add": {"bytes": "1000", "duration": "inf", "wifi": true, "completedAt": 1}},
            {"add": {"bytes": "-1000", "duration": 1, "wifi": true, "completedAt": 1}},
            {"estimate": {"wifi": true, "now": 1}},
            {"add": {"bytes": "1000", "duration": 0.0625, "wifi": true, "completedAt": 1.0625}},
            {"estimate": {"wifi": true, "now": 2}},
            {"add": {"bytes": "9", "duration": 0.25, "wifi": true, "completedAt": 2.25}},
            {"estimate": {"wifi": true, "now": 3}},
            {"add": {"bytes": "16", "duration": 0.25, "wifi": true, "completedAt": 3.25}},
            {"estimate": {"wifi": true, "now": 4}}
        ]
    });
    let actual = invoke("throughput", input);
    assert_eq!(actual, json!([640, null, null, 512]));
}

#[test]
fn throughput_accumulates_exact_byte_counts_before_converting_to_rates() {
    let input = json!({
        "configuration": {"minimumBytes": "1"},
        "steps": [
            {"add": {"bytes": "9007199254740995", "duration": 8, "wifi": true, "completedAt": 8}},
            {"add": {"bytes": "3", "duration": 4, "wifi": true, "completedAt": 8}},
            {"add": {"bytes": "5", "duration": 16, "wifi": false, "completedAt": 16}},
            {"estimate": {"wifi": true, "now": 16}},
            {"estimate": {"wifi": false, "now": 16}}
        ]
    });
    let actual = invoke("throughput", input);
    assert_eq!(actual, json!([9007199254740998_i64, 2.5]));
}

#[test]
fn speed_limit_with_zero_interval_still_requires_a_later_timestamp() {
    let input = json!({
        "interval": 0,
        "steps": [
            {"op": "canNotify", "direction": "upload", "at": -2},
            {"op": "claim", "direction": "upload", "at": -2},
            {"op": "canNotify", "direction": "upload", "at": -3},
            {"op": "claim", "direction": "upload", "at": -2},
            {"op": "claim", "direction": "upload", "at": -1.75},
            {"op": "canNotify", "direction": "upload", "at": -1.75},
            {"op": "claim", "direction": "download", "messageId": 8, "at": -1.75},
            {"op": "claim", "direction": "download", "messageId": 9, "at": -1.75},
            {"op": "claim", "direction": "download", "messageId": 9, "at": -1.5}
        ]
    });
    let actual = invoke("speed-limit", input);
    assert_eq!(
        actual,
        json!([true, true, false, false, true, false, true, false, true])
    );
}

#[test]
fn speed_limit_interval_changes_use_each_directions_last_claim() {
    let input = json!({
        "steps": [
            {"op": "claim", "direction": "upload", "at": 100},
            {"op": "claim", "direction": "download", "messageId": 1, "at": 102},
            {"op": "setInterval", "interval": 10},
            {"op": "claim", "direction": "upload", "at": 110},
            {"op": "claim", "direction": "upload", "at": 110.5},
            {"op": "canNotify", "direction": "download", "messageId": 1, "at": 112.5},
            {"op": "setInterval", "interval": 40},
            {"op": "canNotify", "direction": "download", "messageId": 1, "at": 142},
            {"op": "claim", "direction": "download", "messageId": 1, "at": 142.25},
            {"op": "canNotify", "direction": "upload", "at": 150.75}
        ]
    });
    let actual = invoke("speed-limit", input);
    assert_eq!(
        actual,
        json!([true, true, false, true, true, false, true, true])
    );
}

#[test]
fn speed_limit_reset_frees_both_directions_for_new_claims() {
    let input = json!({
        "steps": [
            {"op": "claim", "direction": "upload", "at": 0},
            {"op": "claim", "direction": "download", "messageId": 8, "at": 1},
            {"op": "canNotify", "direction": "upload", "at": 3599.5},
            {"op": "canNotify", "direction": "download", "messageId": 9, "at": 3600.5},
            {"op": "reset"},
            {"op": "canNotify", "direction": "download", "messageId": 9, "at": 3600.5},
            {"op": "claim", "direction": "download", "messageId": 9, "at": 3600.5},
            {"op": "canNotify", "direction": "download", "messageId": 8, "at": 3600.5},
            {"op": "claim", "direction": "upload", "at": 3600.5}
        ]
    });
    let actual = invoke("speed-limit", input);
    assert_eq!(
        actual,
        json!([true, true, false, false, true, true, false, true])
    );
}

#[test]
fn widget_polling_fans_out_to_remaining_registrations_in_order() {
    let input = json!({
        "steps": [
            {"op": "register", "widget": "17", "message": 900, "hash": "123", "data": "AQI=", "now": 10},
            {"op": "register", "widget": "17", "message": 10, "now": 11},
            {"op": "register", "widget": "17", "message": 900, "hash": "123", "now": 12},
            {"op": "start", "widget": "17"},
            {"op": "unregister", "token": "1"},
            {"op": "inspect", "widget": "17"},
            {"op": "answer", "widget": "17", "hash": "-5", "data": "AP8=", "period": 5, "now": 13}
        ]
    });
    let actual = invoke("widget-polling", input);
    assert_eq!(
        actual,
        json!([
            ["1", 10, false],
            ["2", null, true],
            ["3", null, false],
            null,
            [10, "123", "AQI="],
            [[10, 900], 18]
        ])
    );
}

#[test]
fn widget_polling_new_registration_accelerates_a_failed_disagreement_retry() {
    let input = json!({
        "steps": [
            {"op": "register", "widget": "-1", "message": 1, "hash": "30", "data": "AQ==", "now": 100},
            {"op": "start", "widget": "-1"},
            {"op": "register", "widget": "-1", "message": 2, "hash": "29", "data": "Ag==", "now": 101},
            {"op": "fail", "widget": "-1", "now": 101.5},
            {"op": "register", "widget": "-1", "message": 3, "hash": "31", "now": 102},
            {"op": "inspect", "widget": "-1"},
            {"op": "start", "widget": "-1"},
            {"op": "answer", "widget": "-1", "hash": "0", "data": "", "period": 0, "now": 103},
            {"op": "inspect", "widget": "-1"},
            {"op": "register", "widget": "-1", "message": 4, "now": 104}
        ]
    });
    let actual = invoke("widget-polling", input);
    assert_eq!(
        actual,
        json!([
            ["1", 100, false],
            ["2", null, false],
            131.5,
            ["3", 102, false],
            [1, "0", "AQ=="],
            [[1, 2, 3], 108],
            [1, "0", ""],
            ["4", null, true]
        ])
    );
}

#[test]
fn widget_polling_full_retry_clears_disagreement_even_if_unchanged() {
    let input = json!({
        "steps": [
            {"op": "register", "widget": "1", "message": 20, "hash": "4", "data": "AA==", "now": 0},
            {"op": "start", "widget": "1"},
            {"op": "register", "widget": "1", "message": 21, "hash": "5", "now": 1},
            {"op": "answer", "widget": "1", "period": 100, "now": 2},
            {"op": "start", "widget": "1"},
            {"op": "answer", "widget": "1", "period": 6, "now": 3},
            {"op": "register", "widget": "1", "message": 22, "hash": "7", "data": "Ag==", "now": 4},
            {"op": "inspect", "widget": "1"}
        ]
    });
    let actual = invoke("widget-polling", input);
    assert_eq!(
        actual,
        json!([
            ["1", 0, false],
            ["2", null, false],
            [[], 2],
            [[], 9],
            ["3", null, false],
            [20, "7", "Ag=="]
        ])
    );
}
