use serde_json::{json, Value};

const VECTOR: u32 = 0x1cb5c415;

fn words(parts: &[u32]) -> Vec<u8> {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn run(input: Value) -> Value {
    super::require_linked_backend();
    crate::common::batch("linked-statemore_hub", &[input])
        .into_iter()
        .next()
        .expect("no output")["log"]
        .take()
}

#[test]
fn a_dispatch_hands_storage_free_events_over_before_the_notification_read_completes() {
    let log = run(json!({
        "messages": [{"id": 1}, {"id": 2, "replyThread": 1}, {"id": 3}],
        "threadInfo": 1,
        "steps": [
            ["dispatch", {
                "wasScheduled": [2, 3, 9],
                "reactionAges": [100, 0, 1],
                "alerts": ["!drop", "keep"],
                "dismiss": [41, 40],
                "decisions": [8, 7],
                "external": [12, 11],
                "authList": true,
                "deletedGlobal": [5],
                "deleted": [6],
                "config": true,
                "premium": true
            }],
            ["dispatch", {}],
            ["dispatch", {"wasScheduled": [3, 2]}],
            ["dispatch", {"wasScheduled": [9]}]
        ]
    }));
    assert_eq!(
        log,
        json!([
            ["reactions", [[1, true], [1, true]]],
            ["alerts", [["!drop", true], ["keep", false]]],
            ["dismiss", [41, 40]],
            ["decisions", [8, 7]],
            ["external", [11, 12]],
            ["authList"],
            ["deleted", [["global", 5], ["message", 6]]],
            ["configRequested"],
            ["premiumUpdated"],
            ["returned"],
            ["notifications", [[[2, 3], true, "topic 1"]]],
            ["completed"],
            ["reactions", []],
            ["returned"],
            ["notifications", []],
            ["completed"],
            ["reactions", []],
            ["returned"],
            ["notifications", [[[3, 2], true, null]]],
            ["completed"],
            ["reactions", []],
            ["returned"],
            ["notifications", []],
            ["completed"]
        ])
    );
}

#[test]
fn webpage_subscribers_hear_changes_and_removals_of_their_page_until_they_leave() {
    let log = run(json!({
        "steps": [
            ["subscribe", "a", 1],
            ["subscribe", "b", 1],
            ["subscribe", "c", 2],
            ["after", {"webpages": [[1, "one"]]}],
            ["after", {"webpages": [[1, null], [3, "three"]]}],
            ["unsubscribe", "a"],
            ["after", {"webpages": [[1, "again"]]}],
            ["unsubscribe", "b"],
            ["subscribe", "d", 1],
            ["after", {"webpages": [[1, "back"]]}],
            ["after", {"webpages": [[2, "two"]]}],
            ["starRef", "https://t.me/ref"],
            ["confirmed", []],
            ["confirmed", [3, 4]],
            ["deletedNow", [2]]
        ]
    }));
    assert_eq!(
        log,
        json!([
            ["webpage", "a", "one"],
            ["webpage", "b", "one"],
            ["webpage", "a", null],
            ["webpage", "b", null],
            ["webpage", "b", "again"],
            ["webpage", "d", "back"],
            ["webpage", "c", "two"],
            ["starRef", 7, "https://t.me/ref"],
            ["deleted", [["global", 3], ["global", 4]]],
            ["deleted", [["message", 2]]]
        ])
    );
}

#[test]
fn delivery_reports_of_dispatched_messages_reach_the_server_grouped_by_chat() {
    let log = run(json!({
        "replies": [["messages.reportMessagesDelivery", words(&[0x997275b5])]],
        "steps": [
            ["after", {"report": [4]}],
            ["request", "messages.reportMessagesDelivery"]
        ]
    }));
    let payload = [
        words(&[0x5a6d7395, 0, 0xdde8a54c]),
        7i64.to_le_bytes().to_vec(),
        77i64.to_le_bytes().to_vec(),
        words(&[VECTOR, 1, 4]),
    ]
    .concat();
    assert_eq!(log, json!([["request", [payload]]]));
}
