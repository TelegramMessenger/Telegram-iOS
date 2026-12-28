use serde_json::{json, Value};

fn w(words: &[u32]) -> Vec<u8> {
    words.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn join(parts: &[Vec<u8>]) -> Vec<u8> {
    parts.concat()
}

fn vector(items: &[Vec<u8>]) -> Vec<u8> {
    join(&[w(&[0x1cb5c415, items.len() as u32]), items.concat()])
}

fn dialogs_empty() -> Vec<u8> {
    join(&[
        w(&[0x2dfdd993, 0]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
    ])
}

fn no_folders() -> Vec<u8> {
    w(&[0x2ad93719, 0, 0x1cb5c415, 0])
}

fn run(input: Value) -> Value {
    super::require_linked_backend();
    crate::common::batch("linked-r1a_released", &[input])
        .pop()
        .unwrap()
}

fn released_timer_does_nothing(name: &str) {
    assert_eq!(
        run(json!({ "kind": "timer", "name": name })),
        json!({ "live": true, "gated": true, "gone": true, "released": 0 })
    );
}

#[test]
fn a_due_account_retry_of_a_released_host_sends_no_poll() {
    released_timer_does_nothing("account");
}

#[test]
fn a_due_chat_list_backoff_of_a_released_host_sends_no_page() {
    released_timer_does_nothing("chatList");
}

#[test]
fn a_due_history_backoff_of_a_released_host_sends_no_fill() {
    released_timer_does_nothing("history");
}

#[test]
fn a_due_topic_list_backoff_of_a_released_host_sends_no_page() {
    released_timer_does_nothing("topicList");
}

#[test]
fn a_due_read_push_backoff_of_a_released_host_sends_no_push() {
    released_timer_does_nothing("readState");
}

#[test]
fn a_due_outbox_backoff_of_a_released_host_runs_no_entry() {
    released_timer_does_nothing("outbox");
}

#[test]
fn a_due_counter_arrival_timer_of_a_released_host_asks_nothing() {
    released_timer_does_nothing("counters");
}

#[test]
fn a_due_channel_backoff_of_a_released_host_sends_nothing() {
    released_timer_does_nothing("channel");
}

#[test]
fn a_due_follow_up_backoff_of_a_released_host_asks_nothing() {
    released_timer_does_nothing("refs");
}

#[test]
fn a_due_refresh_lease_of_a_released_host_starts_no_refresh() {
    released_timer_does_nothing("refresh");
}

#[test]
fn a_due_resume_hold_of_a_released_host_starts_no_refresh() {
    released_timer_does_nothing("resume");
}

#[test]
fn counter_stats_arriving_after_their_host_is_released_ask_nothing() {
    assert_eq!(
        run(json!({ "kind": "counterStats" })),
        json!({ "gone": true, "confirmed": false, "asked": 0 })
    );
}

#[test]
fn a_counter_commit_ending_after_its_host_is_released_runs_no_fill_waiter() {
    assert_eq!(
        run(json!({ "kind": "counterCommit" })),
        json!({
            "held": { "completed": 1, "gone": false },
            "released": { "completed": 0, "gone": true }
        })
    );
}

#[test]
fn an_account_reset_ending_while_its_manager_is_released_keeps_its_write() {
    assert_eq!(
        run(json!({
            "kind": "accountReset",
            "replies": {
                "messages.getDialogs": [dialogs_empty()],
                "messages.getDialogFilters": [no_folders()],
                "messages.getPinnedDialogs": [w(&[0xa749f3e5, 0, 0x1cb5c415, 0, 0x1cb5c415, 0, 0x1cb5c415, 0, 0x1cb5c415, 0, 0xa56c2a3e, 40, 1, 100, 1, 0])]
            }
        })),
        json!({ "sent": true, "gated": true, "gone": true, "pts": 40 })
    );
}
