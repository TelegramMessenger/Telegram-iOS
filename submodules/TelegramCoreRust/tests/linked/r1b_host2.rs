use serde_json::{json, Value};

const STARTED: &str = "SyncCoreHost: a state is stored; the other machines start";
const CHAIN: &str = "SyncCoreHost: chain ended, pts none, channel resets running false";
const HOLD: &str = "SyncCoreHost: a catch-up holds background work";
const IDLE: &str = "SyncCoreHost: priority status idle";
const CURRENT: &str = "SyncCoreHost: priority status chatListCurrent";
const RELEASED: &str = "SyncCoreHost: background work released";
const CAPPED: &str = "SyncCoreHost: background work released by the 10 s cap";

fn run(input: Value) -> Value {
    super::require_linked_backend();
    crate::common::batch("linked-r1b_host2", &[input])
        .pop()
        .unwrap()
}

fn page(domain: &str) -> Value {
    run(json!({"kind": "pageCommitted", "domain": domain}))
}

fn words(values: &[u32]) -> String {
    values
        .iter()
        .flat_map(|x| x.to_le_bytes())
        .map(|byte| format!("{byte:02x}"))
        .collect()
}

fn refresh(entry: &str) -> String {
    format!("SyncCoreHost: refresh {entry}")
}

fn first_refreshes() -> Vec<String> {
    [
        "appConfiguration",
        "termsOfService",
        "appUpdate",
        "promoData",
    ]
    .iter()
    .map(|entry| refresh(entry))
    .collect()
}

fn started(mut lines: Vec<String>) -> Vec<String> {
    lines.insert(0, STARTED.to_string());
    lines
}

#[test]
fn a_committed_account_page_runs_the_account_input() {
    assert_eq!(
        page("account"),
        json!({"recorded": 1, "request": words(&[0x19c2f763, 1, 10, 10000, 100, 1])})
    );
}

#[test]
fn a_committed_channel_page_polls_the_pushed_channel() {
    assert_eq!(
        page("channels"),
        json!({"request": words(&[0x03173d78, 0, 0xf35aec28, 952, 0, 1052, 0, 0x94d42ee7, 10, 2])})
    );
}

#[test]
fn a_committed_history_page_withdraws_the_shown_hole() {
    assert_eq!(
        page("history"),
        json!({"settledBefore": false, "settledAfter": true})
    );
}

#[test]
fn a_committed_read_state_page_pushes_the_read() {
    assert_eq!(
        page("readState"),
        json!({"request": words(&[0x0e306d3a, 0xdde8a54c, 951, 0, 1951, 0, 10])})
    );
}

#[test]
fn a_committed_outbox_page_runs_the_added_entry() {
    assert_eq!(page("outbox"), json!({"carried": [[1]]}));
}

#[test]
fn a_committed_priority_page_holds_background_work() {
    assert_eq!(
        page("priority"),
        json!({"heldBefore": false, "heldAfter": true, "lines": [STARTED, HOLD]})
    );
}

#[test]
fn a_committed_refs_page_asks_the_follow_up() {
    assert_eq!(
        page("refs"),
        json!({"request": words(&[0x63c66506, 0x1cb5c415, 0])})
    );
}

#[test]
fn a_committed_counters_page_fills_the_hole() {
    assert_eq!(
        page("counters"),
        json!({"request": words(&[0xf107e790, 0, 0xdde8a54c, 951, 0, 1951, 0, 1, 0xffffff9c, 100, 6, 0])})
    );
}

#[test]
fn a_committed_refresh_page_launches_the_first_four_entries() {
    assert_eq!(
        page("refresh"),
        json!({"heldBefore": false, "heldAfter": false, "lines": started(first_refreshes())})
    );
}

fn cancel_break(domain: &str) {
    for torn in [true, false] {
        assert_eq!(
            run(json!({"kind": "cancelBreak", "domain": domain, "torn": torn})),
            json!({"cancelled": 1, "settled": torn}),
            "{domain} torn {torn}"
        );
    }
}

#[test]
fn a_teardown_on_a_chat_list_cancel_drops_the_next_send() {
    cancel_break("chatList");
}

#[test]
fn a_teardown_on_a_history_cancel_drops_the_next_send() {
    cancel_break("history");
}

#[test]
fn a_teardown_on_a_topic_list_cancel_drops_the_next_send() {
    cancel_break("topicList");
}

#[test]
fn a_teardown_on_a_read_state_cancel_drops_the_next_send() {
    cancel_break("readState");
}

#[test]
fn a_teardown_on_a_refs_cancel_drops_the_next_send() {
    cancel_break("refs");
}

#[test]
fn a_teardown_on_an_outbox_cancel_drops_the_next_send() {
    assert_eq!(
        run(json!({"kind": "outboxBreak", "torn": true})),
        json!({"cancelled": 1, "ran": [961, 962, 963]})
    );
    assert_eq!(
        run(json!({"kind": "outboxBreak", "torn": false})),
        json!({"cancelled": 1, "ran": [961, 962, 963, 964]})
    );
}

fn drain_break(drain: &str, torn: &[&str], live: &[&str]) {
    assert_eq!(
        run(json!({"kind": "drainBreak", "drain": drain, "torn": true})),
        json!({"lines": torn}),
        "{drain} torn"
    );
    assert_eq!(
        run(json!({"kind": "drainBreak", "drain": drain, "torn": false})),
        json!({"lines": live}),
        "{drain} live"
    );
}

#[test]
fn a_teardown_on_the_idle_status_stops_the_account_step() {
    drain_break(
        "account",
        &[HOLD, CHAIN, IDLE],
        &[HOLD, CHAIN, IDLE, RELEASED],
    );
}

#[test]
fn a_teardown_on_the_current_status_stops_the_channel_step() {
    drain_break(
        "channel",
        &[STARTED, HOLD, CURRENT],
        &[STARTED, HOLD, CURRENT, RELEASED],
    );
}

#[test]
fn a_teardown_on_the_current_status_stops_the_priority_step() {
    drain_break(
        "priority",
        &[STARTED, HOLD, CURRENT],
        &[STARTED, HOLD, CURRENT, RELEASED],
    );
}

#[test]
fn a_teardown_on_the_current_status_stops_the_made_step() {
    drain_break(
        "made",
        &[STARTED, HOLD, CURRENT],
        &[STARTED, HOLD, CURRENT, RELEASED],
    );
}

#[test]
fn a_teardown_on_the_first_refresh_stops_the_other_sends() {
    let all: Vec<String> = [STARTED, HOLD, IDLE, RELEASED]
        .iter()
        .map(|line| line.to_string())
        .chain(first_refreshes())
        .collect();
    let torn: Vec<&str> = all[..5].iter().map(String::as_str).collect();
    let live: Vec<&str> = all.iter().map(String::as_str).collect();
    drain_break("refresh", &torn, &live);
}

#[test]
fn the_resume_cap_sends_the_next_due_refresh_from_a_made_input() {
    let mut after = first_refreshes();
    after.push(refresh("contactBirthdays"));
    assert_eq!(
        run(json!({"kind": "resumeCap"})),
        json!({
            "released": first_refreshes(),
            "held": first_refreshes(),
            "capped": true,
            "after": after
        })
    );
}

#[test]
fn a_timer_due_after_teardown_wakes_nothing() {
    assert_eq!(
        run(json!({"kind": "tornWake", "torn": true})),
        json!({"held": true, "capReleases": 0, "lines": []})
    );
    assert_eq!(
        run(json!({"kind": "tornWake", "torn": false})),
        json!({"held": false, "capReleases": 1, "lines": [CAPPED]})
    );
}

#[test]
fn a_torn_down_host_never_flushes_a_history_unwant() {
    let wanted = |peer: u32| {
        format!(
            "SyncCoreHost: history wanted by preload: peer {peer} thread - space 0 1...5 count 10"
        )
    };
    assert_eq!(
        run(json!({"kind": "tornUnwant"})),
        json!({
            "flushed": true,
            "lines": [
                wanted(951),
                wanted(952),
                "SyncCoreHost: history unwanted by preload: peer 952 thread - space 0 1...5 count 10",
                "SyncCoreHost: history fill 0 cancelled"
            ]
        })
    );
}

#[test]
fn a_released_host_ignores_later_counter_stats() {
    assert_eq!(
        run(json!({"kind": "releasedStats"})),
        json!({"released": true, "confirmed": true, "confirmations": 0})
    );
}
