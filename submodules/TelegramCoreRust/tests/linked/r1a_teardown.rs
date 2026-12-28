use serde_json::{json, Value};

fn pair(kind: &str, name: &str) -> (Value, Value) {
    super::require_linked_backend();
    let inputs = [
        json!({ "kind": kind, "name": name, "torn": false }),
        json!({ "kind": kind, "name": name, "torn": true }),
    ];
    let mut observed = crate::common::batch("linked-r1a_teardown", &inputs);
    let torn = observed.pop().unwrap();
    (observed.pop().unwrap(), torn)
}

const REFRESH: [&str; 4] = [
    "refresh appConfiguration",
    "refresh termsOfService",
    "refresh appUpdate",
    "refresh promoData",
];

#[test]
fn a_teardown_as_the_other_machines_start_drops_every_kept_input() {
    let (live, torn) = pair("log", "keptAtStart");
    let start = json!(["a state is stored; the other machines start with 1 kept inputs"]);
    assert_eq!(live, json!({ "start": start, "refresh": REFRESH }));
    assert_eq!(torn, json!({ "start": start, "refresh": [] }));
}

#[test]
fn a_teardown_during_a_refresh_send_performs_none_of_the_step_rest() {
    let (live, torn) = pair("log", "refresh");
    assert_eq!(live, json!({ "refresh": REFRESH }));
    assert_eq!(torn, json!({ "refresh": [REFRESH[0]] }));
}

#[test]
fn a_teardown_during_a_channel_effect_leaves_the_next_channel_unperformed() {
    let (live, torn) = pair("log", "channelResets");
    let first = "channel 501's reset waits for the first page";
    let second = "channel 502's reset waits for the first page";
    assert_eq!(live, json!({ "waiting": [first, second] }));
    assert_eq!(torn, json!({ "waiting": [first] }));
}

#[test]
fn a_teardown_while_held_channel_effects_are_replayed_stops_the_replay() {
    let (live, torn) = pair("log", "heldResets");
    let first = "channel 501's reset waits for the first page";
    let second = "channel 502's reset waits for the first page";
    assert_eq!(
        live,
        json!({ "waiting": [first, second], "again": [first, second] })
    );
    assert_eq!(
        torn,
        json!({ "waiting": [first, second], "again": [first] })
    );
}

#[test]
fn a_torn_down_host_flushes_no_history_unwant() {
    let (live, torn) = pair("log", "historyUnwant");
    let entry = "peer 701 thread - space 0 1...5 count 10";
    let wanted = json!([format!("history wanted by preload: {entry}")]);
    assert_eq!(
        live,
        json!({ "wanted": wanted, "unwanted": [format!("history unwanted by preload: {entry}")] })
    );
    assert_eq!(torn, json!({ "wanted": wanted, "unwanted": [] }));
}

#[test]
fn a_teardown_from_the_hold_performs_neither_the_cap_timer_nor_the_poll() {
    let (live, torn) = pair("account", "priority");
    let hold = json!(["a catch-up holds background work"]);
    assert_eq!(
        live,
        json!({ "after": 1, "hold": hold, "cancelled": false })
    );
    assert_eq!(
        torn,
        json!({ "after": 0, "hold": hold, "cancelled": false })
    );
}

#[test]
fn a_teardown_from_a_cancelled_chat_list_request_sends_no_next_page() {
    let (live, torn) = pair("account", "chatList");
    assert_eq!(live, json!({ "before": 1, "after": 2, "cancelled": false }));
    assert_eq!(torn, json!({ "before": 1, "after": 1, "cancelled": true }));
}

#[test]
fn a_teardown_from_a_cancelled_topic_list_request_sends_no_next_page() {
    let (live, torn) = pair("account", "topicList");
    assert_eq!(live, json!({ "before": 3, "after": 4, "cancelled": false }));
    assert_eq!(torn, json!({ "before": 3, "after": 3, "cancelled": true }));
}

#[test]
fn a_teardown_from_a_cancelled_read_push_sends_no_next_push() {
    let (live, torn) = pair("account", "readState");
    assert_eq!(live, json!({ "before": 3, "after": 4, "cancelled": false }));
    assert_eq!(torn, json!({ "before": 3, "after": 3, "cancelled": true }));
}

#[test]
fn a_teardown_from_a_cancelled_history_fill_sends_no_preempting_fill() {
    let (live, torn) = pair("account", "history");
    let cancel = json!(["history fill 0 cancelled"]);
    assert_eq!(
        live,
        json!({ "before": 1, "after": 2, "cancel": cancel, "cancelled": false })
    );
    assert_eq!(
        torn,
        json!({ "before": 1, "after": 1, "cancel": cancel, "cancelled": false })
    );
}

#[test]
fn a_teardown_from_a_cancelled_outbox_run_starts_no_next_entry() {
    let (live, torn) = pair("account", "outbox");
    assert_eq!(
        live,
        json!({ "before": 3, "after": 4, "peers": [701, 702, 703, 704], "cancelled": false })
    );
    assert_eq!(
        torn,
        json!({ "before": 3, "after": 3, "peers": [701, 702, 703], "cancelled": true })
    );
}

#[test]
fn a_teardown_from_a_cancelled_follow_up_request_asks_no_next_key() {
    let (live, torn) = pair("account", "refs");
    assert_eq!(live, json!({ "before": 3, "after": 4, "cancelled": false }));
    assert_eq!(torn, json!({ "before": 3, "after": 3, "cancelled": true }));
}
