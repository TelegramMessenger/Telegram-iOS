use serde_json::{json, Value};

const SUITE: &str = "linked-r8_release";

fn check(cases: Vec<(Value, Value)>) {
    super::require_linked_backend();
    let (inputs, expected): (Vec<_>, Vec<_>) = cases.into_iter().unzip();
    assert_eq!(crate::common::batch(SUITE, &inputs), expected);
}

fn added(mode: &str, asked: u32) -> (Value, Value) {
    (
        json!({"kind": "addedFeed", "mode": mode}),
        json!({
            "asked": asked,
            "duringRelease": [true],
            "publishedAfter": 0,
            "completions": [],
            "readStored": false,
            "readRequests": 0
        }),
    )
}

#[test]
fn a_released_added_feed_ignores_pages_answered_while_it_is_torn_down() {
    check(vec![added("newer", 3), added("older", 3), added("jump", 3)]);
}

#[test]
fn a_released_added_feed_drops_a_read_whose_delay_ends_while_it_is_torn_down() {
    check(vec![added("read", 2)]);
}

#[test]
fn released_sponsored_messages_ignore_a_cache_or_answer_arriving_while_torn_down() {
    check(vec![
        (
            json!({"kind": "sponsored", "mode": "cache"}),
            json!({"asked": 0, "duringRelease": [true], "publishedAfter": 0, "stored": 0}),
        ),
        (
            json!({"kind": "sponsored", "mode": "request"}),
            json!({"asked": 1, "duringRelease": [true], "publishedAfter": 0, "stored": 0}),
        ),
    ]);
}

#[test]
fn a_released_for_you_feed_ignores_a_refresh_failing_while_it_is_torn_down() {
    check(vec![(
        json!({"kind": "forYou"}),
        json!({"asked": 2, "duringRelease": [true], "publishedAfter": 0}),
    )]);
}

#[test]
fn a_search_released_off_the_main_queue_never_publishes_the_queued_local_result() {
    let case = |emoji: bool, release: bool| {
        let states = if release {
            json!([[0, 0, 1]])
        } else {
            json!([[0, 0, 1], [0, 0, 1]])
        };
        let hooked = if release { json!([true]) } else { json!([]) };
        (
            json!({"kind": "stickers", "emoji": emoji, "release": release}),
            json!({"duringRelease": hooked, "states": states}),
        )
    };
    check(vec![
        case(false, false),
        case(false, true),
        case(true, false),
        case(true, true),
    ]);
}

#[test]
fn a_sim_check_answered_while_its_flow_is_cancelled_sends_no_report() {
    check(vec![(
        json!({"kind": "simBind", "mode": "staleCheck"}),
        json!({"duringCancel": [true], "idle": true, "reports": 0}),
    )]);
}

#[test]
fn a_reporter_released_during_its_check_ignores_the_answer_and_the_due_time() {
    check(vec![(
        json!({"kind": "simBind", "mode": "reporter"}),
        json!({"duringRelease": [true], "running": [true], "checks": 1, "reports": 0}),
    )]);
}

#[test]
fn released_diagnostics_ignore_a_queue_read_delivered_while_they_are_torn_down() {
    check(vec![
        (
            json!({"kind": "simBind", "mode": "diagnosticsLoad"}),
            json!({"duringRelease": [true], "events": [], "sent": 0}),
        ),
        (
            json!({"kind": "simBind", "mode": "diagnosticsSend"}),
            json!({"duringRelease": [true], "events": ["00000000000000aa"], "sent": 0}),
        ),
    ]);
}

#[test]
fn a_retry_probe_coming_due_while_the_context_is_torn_down_is_not_sent() {
    check(vec![(
        json!({"kind": "simBind", "mode": "probeTimer"}),
        json!({"duringRelease": [true], "probes": 2}),
    )]);
}
