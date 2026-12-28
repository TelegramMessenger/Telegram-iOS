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

fn diff_empty() -> Vec<u8> {
    w(&[0x5d75a138, 101, 1])
}

fn app_config_not_modified() -> Vec<u8> {
    w(&[0x7cde641d])
}

fn forum_topics_empty() -> Vec<u8> {
    join(&[
        w(&[0xa9ce6e95, 0, 0]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
        w(&[10]),
    ])
}

fn peer_dialogs_empty() -> Vec<u8> {
    join(&[
        w(&[0xa749f3e5, 0]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
        w(&[0xa56c2a3e, 10, 1, 100, 1, 0]),
    ])
}

fn affected_messages() -> Vec<u8> {
    w(&[0x84d19185, 11, 1])
}

fn transient() -> Value {
    json!({ "error": [500, "INTERNAL"] })
}

fn run(input: Value) -> Value {
    super::require_linked_backend();
    crate::common::batch("linked-z1_host_gaps", &[input])
        .pop()
        .unwrap()
}

fn check_lifecycle(single: bool) {
    let observed = run(json!({
        "kind": "lifecycle",
        "single": single,
        "user": [0, 951],
        "forum1": [2, 952],
        "forum2": [2, 953],
        "replies": {
            "updates.getDifference": [{ "ok": diff_empty(), "gate": "diffGate" }],
            "help.getAppConfig": [
                { "ok": app_config_not_modified() },
                { "ok": app_config_not_modified() }
            ],
            "messages.readHistory": [{ "ok": affected_messages(), "gate": "readGate" }],
            "messages.getForumTopicsByID": [
                { "ok": forum_topics_empty(), "gate": "topicF1" },
                { "ok": forum_topics_empty(), "gate": "topicF2" }
            ],
            "messages.getPeerDialogs": [{ "ok": peer_dialogs_empty() }],
            "updates.getChannelDifference": [transient()]
        }
    }));
    assert_eq!(
        observed,
        json!({
            "endedA": true,
            "endedB": false,
            "appConfigCount": 2,
            "readHistoryCount": 1,
            "forumTopicsCount": 2,
            "peerDialogsCount": 1
        })
    );
}

#[test]
fn host1_lifecycle_covers_before_start_filtering_refresh_triggers_read_cancel_held_confirms_and_teardown(
) {
    check_lifecycle(false);
}

#[test]
fn host2_lifecycle_covers_before_start_filtering_refresh_triggers_read_cancel_held_confirms_settle_timers_and_teardown(
) {
    check_lifecycle(true);
}

#[test]
fn host1_teardown_invalidates_active_timers_across_machines() {
    let observed = run(json!({
        "kind": "timers",
        "single": false,
        "user": [0, 961],
        "forum": [2, 962],
        "replies": {
            "updates.getDifference": [transient()],
            "messages.getDialogs": [transient()],
            "messages.getPinnedDialogs": [transient()],
            "messages.getHistory": [transient()],
            "messages.getForumTopics": [transient()],
            "messages.readHistory": [transient()],
            "messages.getMessages": [transient()],
            "messages.getPeerDialogs": [transient()]
        }
    }));
    assert_eq!(
        observed,
        json!({
            "dialogs": true,
            "history": true,
            "topics": true,
            "readHistory": true,
            "messages": true,
            "peerDialogs": true,
            "appConfig": true,
            "outbox": true
        })
    );
}

#[test]
fn host2_one_step_timer_wakeups_dispatch_all_eight_submachine_domains() {
    let observed = run(json!({
        "kind": "timers",
        "single": true,
        "user": [0, 971],
        "forum": [2, 972],
        "replies": {
            "updates.getDifference": [{ "ok": diff_empty() }],
            "help.getAppConfig": [transient(), { "ok": app_config_not_modified() }],
            "messages.getDialogs": [transient(), transient()],
            "messages.getPinnedDialogs": [transient(), transient()],
            "messages.getHistory": [transient(), transient()],
            "messages.getForumTopics": [transient(), transient()],
            "messages.readHistory": [transient(), transient()],
            "messages.getMessages": [transient(), transient()],
            "messages.getPeerDialogs": [transient(), transient()]
        }
    }));
    assert_eq!(
        observed,
        json!({
            "dialogs": true,
            "history": true,
            "topics": true,
            "readHistory": true,
            "messages": true,
            "peerDialogs": true,
            "appConfig": true,
            "outbox": true
        })
    );
}

#[test]
fn host2_when_channel_work_settled_including_timers_waits_for_backoff_timer() {
    let observed = run(json!({
        "kind": "settleTimers",
        "forum": [2, 981],
        "replies": {
            "updates.getChannelDifference": [transient()]
        }
    }));
    assert_eq!(observed, json!({ "withTimersFiredImmediately": false }));
}
