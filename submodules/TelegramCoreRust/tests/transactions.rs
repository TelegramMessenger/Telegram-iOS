mod common;

use common::invoke;
use serde_json::json;

#[test]
fn notification_replacement_removes_legacy_duplicates_and_keeps_order() {
    let input = json!({
        "seed": [["e\u{301}", "10", 0, 1], ["B", "20", 2, 2], ["é", "11", 1, 3], ["C", "30", 3, 4]],
        "set": [["", "50", 9, 9], ["é", "9007199254740993", -1, 5], ["B", "21", 2, 6]],
        "get": ["B", "e\u{301}", "", "C"]
    });

    let actual = invoke("notification-cache", input);

    assert_eq!(
        actual,
        json!({
            "writes": 2, "requests": ["C", "é", "B"],
            "results": [["21", 2, 6], ["9007199254740993", -1, 5], null, ["30", 3, 4]]
        })
    );
}

#[test]
fn notification_refresh_saves_the_oldest_link_from_two_evictions() {
    let seed: Vec<_> = (1..=256)
        .map(|id| json!([format!("entry-{id}"), "1", 0, id]))
        .collect();
    let input = json!({
        "seed": seed,
        "set": [["entry-1", "2", 1, 11], ["entry-257", "3", 0, 257], ["entry-258", "4", 0, 258]],
        "get": ["entry-1", "entry-2", "entry-3", "entry-4", "entry-258"]
    });

    let actual = invoke("notification-cache", input);

    let mut retained: Vec<_> = (4..=256).map(|id| format!("entry-{id}")).collect();
    retained.extend(["entry-1", "entry-257", "entry-258"].map(String::from));
    assert_eq!(
        actual,
        json!({
            "writes": 3, "requests": retained,
            "results": [["2", 1, 11], null, null, ["1", 0, 4], ["4", 0, 258]]
        })
    );
}

#[test]
fn notification_encoding_failure_leaves_every_seeded_link_intact() {
    let input = json!({
        "seed": [["existing", "1", 0, 1], ["existing", "2", 3, 4]],
        "set": [["existing", "3", 0, 9], ["new", "4", 0, 10]],
        "get": ["existing", "new"], "failEncoding": true
    });

    let actual = invoke("notification-cache", input);

    assert_eq!(
        actual,
        json!({
            "writes": 0, "requests": ["existing", "existing"], "results": [["2", 3, 4], null]
        })
    );
}

#[test]
fn poll_keeps_prior_markers_and_repeated_channel_records_in_order() {
    let input = json!({
        "current": "9007199254740993", "peers": ["11", "22"],
        "records": [
            {"peer": "11", "marker": "9007199254740992", "pts": null},
            {"peer": "22", "marker": "9007199254740993", "pts": 12},
            {"peer": "99", "marker": "0", "pts": 5},
            {"peer": "11", "marker": "0", "pts": 0},
            {"peer": "22", "marker": "-1", "pts": 42}
        ],
        "config": {"pts_total_limit": 400.75}, "override": 25
    });

    let actual = invoke("poll", input);

    assert_eq!(
        actual,
        json!({
            "hasState": true, "disabled": false, "limit": 25, "recorded": [],
            "invalidated": [{"peer": "11", "pts": null}, {"peer": "11", "pts": 0}, {"peer": "22", "pts": 42}]
        })
    );
}

#[test]
fn poll_feature_key_presence_selects_resets_from_refused_replays() {
    let input = json!({
        "current": "10", "peers": ["a", "b", "c"],
        "records": [
            {"peer": "a", "marker": "9", "pts": 6},
            {"peer": "b", "marker": "0", "pts": 8},
            {"peer": "gone", "marker": "0", "pts": 9},
            {"peer": "c", "marker": "0", "pts": null}
        ],
        "config": {"ios_disable_parallel_channel_reset_v2": null, "pts_total_limit": 123}, "override": 0
    });

    let actual = invoke("poll", input);

    assert_eq!(
        actual,
        json!({
            "hasState": true, "disabled": true, "limit": null, "invalidated": [],
            "recorded": [{"peer": "b", "pts": 8}, {"peer": "c", "pts": null}]
        })
    );
}

#[test]
fn poll_reads_and_caps_the_configured_limit_without_account_state() {
    let input = json!({
        "current": "77", "config": {"ios_disable_parallel_channel_reset_v2": false, "pts_total_limit": 2147483647.5}
    });

    let actual = invoke("poll", input);

    assert_eq!(
        actual,
        json!({
            "hasState": false, "disabled": true, "limit": 2147483647, "invalidated": [], "recorded": []
        })
    );
}

#[test]
fn replay_location_change_flushes_regular_messages_while_other_batches_wait() {
    let input = json!({"operations": [
        ["quick", [3]], ["messages", [1], "Random"], ["scheduled", [4]], ["channel", "a", 10],
        ["messages", [], "UpperHistoryBlock"], ["messages", [2], "UpperHistoryBlock"], ["quick", [3]],
        ["channel", "a", 4], ["delete"], ["quick", [9]], ["scheduled", [8]], ["account", 0]
    ]});

    let actual = invoke("replay-batching", input);

    assert_eq!(
        actual,
        json!({
            "content": [
                ["messages", [1], "Random"], ["messages", [2], "UpperHistoryBlock"],
                ["scheduled", [4]], ["quick", [3, 3]], ["delete"], ["scheduled", [8]], ["quick", [9]]
            ],
            "account": 0, "channel": {"a": 4}, "invalidated": {}, "until": {}
        })
    );
}

#[test]
fn replay_keeps_the_last_advance_separately_for_each_channel_and_kind() {
    let input = json!({"operations": [
        ["channel", "a", 100], ["invalidated", "a", 30], ["until", "a", 60], ["channel", "b", 40],
        ["messages", [8], "Random"], ["account", 12], ["until", "b", 11], ["invalidated", "a", 0],
        ["messages", [9], "Random"], ["config"], ["account", -1], ["channel", "a", 99], ["until", "a", 5]
    ]});

    let actual = invoke("replay-batching", input);

    assert_eq!(
        actual,
        json!({
            "content": [["messages", [8, 9], "Random"], ["config"]],
            "account": -1, "channel": {"a": 99, "b": 40}, "invalidated": {"a": 0}, "until": {"a": 5, "b": 11}
        })
    );
}

#[test]
fn replay_drops_empty_batches_but_retains_state_advance() {
    let input = json!({"operations": [
        ["scheduled", []], ["account", 0], ["messages", [], "Random"], ["until", "b", 0],
        ["messages", [], "UpperHistoryBlock"], ["quick", []], ["invalidated", "a", 5]
    ]});

    let actual = invoke("replay-batching", input);

    assert_eq!(
        actual,
        json!({
            "content": [], "account": 0, "channel": {}, "invalidated": {"a": 5}, "until": {"b": 0}
        })
    );
}

#[test]
fn queue_starts_events_before_a_waiting_batch_and_keeps_absorbed_groups() {
    let input = json!({"steps": [
        ["last", "process", [1]], ["start"], ["last", "batch", [8]], ["absorb", [9, 9]],
        ["insertEvents", 5, 50], ["popProcess"], ["start"], ["popEvents", 5],
        ["start"], ["popBatch"], ["empty"]
    ]});

    let actual = invoke("statequeue", input);

    assert_eq!(
        actual,
        json!({"results": [
        true, [true, "process", [1]], false, true, true, [true, "events", 5, 50], true,
        [true, "batch", [8, 9, 9]], [8, 9, 9], true
    ], "entries": []})
    );
}

#[test]
fn queue_replacement_merges_waiting_barriers_behind_the_running_operation() {
    let input = json!({"steps": [
        ["last", "custom", 6], ["start"], ["last", "barrier", 11, [100], [7]],
        ["last", "gap"], ["last", "barrier", 12, [100, 101], [8]], ["replace", 13, 130, 14],
        ["cancel", 7], ["incoming", [102]], ["popCustom", 6], ["start"], ["popFetch"],
        ["start"], ["popBarrier", 14]
    ]});

    let actual = invoke("statequeue", input);

    assert_eq!(
        actual,
        json!({"results": [
        true, [true, "custom", 6], false, false, false, 1, true, [true, "fetch", 13, 130],
        true, [true, "barrier", 14, [100, 100, 101, 102], [8]], [[100, 100, 101, 102], [8]]
    ], "entries": []})
    );
}

#[test]
fn queue_front_insertions_run_after_the_current_head_in_reverse_order() {
    let input = json!({"steps": [
        ["last", "fetch", 1, 10], ["start"], ["first", "custom", 2], ["first", "replay", 3],
        ["start"], ["popFetch"], ["start"], ["popReplay"], ["start"]
    ]});

    let actual = invoke("statequeue", input);

    assert_eq!(
        actual,
        json!({
            "results": [true, [true, "fetch", 1, 10], false, false, null, true, [true, "replay", 3], true, [true, "custom", 2]],
            "entries": [[true, "custom", 2]]
        })
    );
}

#[test]
fn currency_cache_is_fresh_at_899_seconds_after_clock_truncation() {
    let rates = json!([{"currency": "GBP", "rateBits": "4598175219545276416"}]);
    let input = json!({"clock": [5000.99], "cache": {"timestamp": 4101, "rates": rates}});

    let actual = invoke("currency", input);

    assert_eq!(
        actual,
        json!({
            "events": [
                {"kind": "cacheRead", "collectionId": 56, "keyLength": 0}, {"kind": "clockRead"},
                {"kind": "next", "rates": rates}, {"kind": "completed"}
            ],
            "cache": {"timestamp": 4101, "rates": rates}
        })
    );
}

#[test]
fn currency_cache_at_ttl_refreshes_with_completion_time_and_exact_rate_bits() {
    let rates = json!([
        {"currency": "CHF", "rateBits": "4607182418800017409"},
        {"currency": "JPY", "rateBits": "4620693217682128896"},
        {"currency": "CHF", "rateBits": "4607182418800017408"}
    ]);
    let input = json!({
        "clock": [5000.75, 5007.875],
        "cache": {"timestamp": 4100, "rates": [{"currency": "USD", "rateBits": "4607182418800017408"}]},
        "rpc": {"rates": rates}
    });

    let actual = invoke("currency", input);

    assert_eq!(
        actual,
        json!({
            "events": [
                {"kind": "cacheRead", "collectionId": 56, "keyLength": 0}, {"kind": "clockRead"},
                {"kind": "request", "method": "payments.getCurrencyRates"}, {"kind": "clockRead"},
                {"kind": "cacheWrite", "collectionId": 56, "keyLength": 0, "entry": {"timestamp": 5007, "rates": rates}},
                {"kind": "next", "rates": rates}, {"kind": "completed"}
            ],
            "cache": {"timestamp": 5007, "rates": rates}
        })
    );
}

#[test]
fn currency_cache_from_the_future_stays_unchanged_when_refresh_fails() {
    let cache = json!({"timestamp": 5001, "rates": [{"currency": "EUR", "rateBits": "4608308318706860032"}]});
    let input = json!({"clock": [5000.99], "cache": cache, "rpc": {"error": "RPC_TIMEOUT"}});

    let actual = invoke("currency", input);

    assert_eq!(
        actual,
        json!({
            "events": [
                {"kind": "cacheRead", "collectionId": 56, "keyLength": 0}, {"kind": "clockRead"},
                {"kind": "request", "method": "payments.getCurrencyRates"}, {"kind": "next", "rates": null},
                {"kind": "completed"}
            ],
            "cache": cache
        })
    );
}
