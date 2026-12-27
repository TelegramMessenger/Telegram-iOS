use crate::common::batch;
use serde_json::{json, Value};

fn launched() -> Value {
    json!({"input":"launched","effects":[{"readPollInputs":{"token":{"n":0}}}]})
}

fn no_state(effects: Value) -> Value {
    json!({"input":{"pollInputs":{"token":{"n":0},"inputs":{"stored":null,"ptsTotalLimit":null}}},"effects":effects})
}

fn check(extension: bool, actions: Value, expected: impl Fn(bool) -> (Vec<Value>, Value)) {
    super::require_linked_backend();
    let inputs = [false, true]
        .map(|single| json!({"single":single,"extension":extension,"gap":2.125,"actions":actions}));
    let kind = if extension {
        "notificationExtension"
    } else {
        "mainApp"
    };
    for (single, result) in [false, true]
        .into_iter()
        .zip(batch("linked-sync_hosts", &inputs))
    {
        let (entries, snapshots) = expected(single);
        assert_eq!(
            result,
            json!({"trace":{"entries":entries,"recorded":entries.len(),"policy":{"kind":kind,"gapWaitMillis":2125}},"snapshots":snapshots}),
            "single machine {single}"
        );
    }
}

#[test]
fn missing_state_requests_both_initial_pages_while_priority_is_held() {
    check(
        false,
        json!([{"op":"launch"},{"op":"read","token":0},{"op":"snapshot"}]),
        |_| {
            (
                vec![
                    launched(),
                    no_state(
                        json!([{"send":{"request":{"firstPage":{"archiveLimit":32,"rootLimit":50}},"token":{"n":1}}}]),
                    ),
                ],
                json!([[2, true, false, []]]),
            )
        },
    );
}

#[test]
fn repeated_extension_polls_release_waiters_in_order_before_the_next_read() {
    check(
        true,
        json!([{"op":"poll","id":41},{"op":"poll","id":42},{"op":"read","token":0},{"op":"snapshot"}]),
        |_| {
            (
                vec![
                    launched(),
                    json!({"input":"launched","effects":[]}),
                    no_state(json!([
                        {"status":{"status":"idle"}},{"status":{"status":"catchingUp"}},{"readPollInputs":{"token":{"n":1}}}
                    ])),
                ],
                json!([[3, false, false, [41, 42]]]),
            )
        },
    );
}

#[test]
fn stale_store_callback_and_relaunch_do_not_issue_another_immediate_read() {
    check(
        false,
        json!([{"op":"launch"},{"op":"read","token":10,"limit":1},{"op":"launch"},{"op":"snapshot"}]),
        |_| {
            (
                vec![
                    launched(),
                    json!({"input":{"pollInputs":{"token":{"n":10},"inputs":{"stored":null,"ptsTotalLimit":1}}},"effects":[]}),
                    json!({"input":"launched","effects":[]}),
                ],
                json!([[3, true, false, []]]),
            )
        },
    );
}

#[test]
fn subscriber_keys_retain_all_signed_bits_and_removal_is_idempotent() {
    check(
        false,
        json!([{"op":"barrier","id":-1},{"op":"remove","id":-1},{"op":"remove","id":-1},{"op":"snapshot"}]),
        |_| {
            (
                vec![
                    json!({"input":{"barrierAdded":{"subscriber":4294967295u64}},"effects":[{"probe":{"token":{"n":0}}}]}),
                    json!({"input":{"barrierRemoved":{"subscriber":4294967295u64}},"effects":[]}),
                ],
                json!([[2, false, false, []]]),
            )
        },
    );
}

#[test]
fn teardown_discards_outstanding_read_responses() {
    check(
        false,
        json!([{"op":"launch"},{"op":"stop"},{"op":"read","token":0},{"op":"snapshot"}]),
        |_| (vec![launched()], json!([[1, true, false, []]])),
    );
}

#[test]
fn refresh_and_explicit_channel_resets_leave_the_launch_read_outstanding() {
    check(
        false,
        json!([{"op":"refresh"},{"op":"launch"},{"op":"start"},{"op":"reset","channels":[101,102,101]},{"op":"snapshot"}]),
        |_| (vec![launched()], json!([[1, true, false, []]])),
    );
}

#[test]
fn empty_difference_preserves_the_guard_and_ends_the_chain_once() {
    check(
        false,
        json!([
            {"op":"snapshot"},{"op":"launch"},{"op":"snapshot"},{"op":"read","state":[11,2,100,1],"token":0,"limit":10000},
            {"op":"snapshot"},{"op":"answer","token":1,"date":105,"seq":2},{"op":"commit","token":2,"force":false},
            {"op":"snapshot"},{"op":"end","token":3,"taken":false},{"op":"snapshot"}
        ]),
        |single| {
            let state = json!({"qts":2,"seq":1,"pts":11,"date":100});
            let end = json!({"chainEnded":{"token":{"n":3},"taken":false}});
            let mut entries = vec![
                launched(),
                json!({"input":{"pollInputs":{"token":{"n":0},"inputs":{"stored":state,"ptsTotalLimit":10000}}},
                "effects":[{"send":{"token":{"n":1},"request":{"getDifference":{"state":state,"ptsTotalLimit":10000}}}}]}),
                json!({"input":{"answered":{"token":{"n":1},"answer":{"differenceEmpty":{"date":105,"seq":2,"content":{"handle":0}}}}},
                "effects":[{"commit":{"token":{"n":2},"plan":{"guard":{"state":{"s":state}},"state":{"pts":11,"qts":2,"seq":2,"date":105},
                    "sources":[{"handle":0}],"origin":"difference","updatesDate":null,"merges":[],"messages":[],"updates":[]}}}]}),
                json!({"input":{"committed":{"token":{"n":2},"result":{"applied":{"events":null,"forcesPoll":false}}}},
                "effects":[{"endChain":{"token":{"n":3},"events":[]}}]}),
                json!({"input":end,"effects":[{"status":{"status":"idle"}}]}),
            ];
            let mut snapshots = vec![
                json!([0, false, false, []]),
                json!([1, true, false, []]),
                json!([2, true, false, []]),
            ];
            if single {
                entries.push(json!({"input":end,"effects":[]}));
                snapshots.extend([json!([5, false, false, []]), json!([6, false, false, []])]);
            } else {
                snapshots.extend([json!([4, true, false, []]), json!([5, false, false, []])]);
            }
            (entries, json!(snapshots))
        },
    );
}
