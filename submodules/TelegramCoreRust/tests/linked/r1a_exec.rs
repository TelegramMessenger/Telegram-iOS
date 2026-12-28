use serde_json::{json, Value};

fn w(words: &[u32]) -> Vec<u8> {
    words.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn run(input: Value) -> Value {
    super::require_linked_backend();
    crate::common::batch("linked-r1a_exec", &[input])
        .pop()
        .unwrap()
}

#[test]
fn a_secret_read_push_to_a_peer_that_is_no_secret_chat_is_asked_again() {
    assert_eq!(
        run(json!({ "kind": "secretPush" })),
        json!({
            "sentToAUser": 0,
            "sent": [w(&[0x7f4b690a, 0xf141b5e1, 9, 5, 0, 1000])]
        })
    );
}

#[test]
fn an_outbox_run_completing_after_its_transient_failure_keeps_the_entry() {
    assert_eq!(
        run(json!({ "kind": "outboxCompletion" })),
        json!({
            "inline": 1,
            "keptAfterTheFailure": [1],
            "ran": true,
            "keptAfterTheRetry": [],
            "runs": 2
        })
    );
}

#[test]
fn the_proved_write_applies_a_fill_with_no_candidate() {
    assert_eq!(
        run(json!({ "kind": "historyGuard", "negativeCandidate": false })),
        json!({ "ended": true, "holes": [[21, 30]], "refused": [] })
    );
}

#[test]
fn the_proved_write_refuses_what_the_static_guard_lets_through() {
    assert_eq!(
        run(json!({ "kind": "historyGuard", "negativeCandidate": true })),
        json!({
            "ended": true,
            "holes": [[1, 30]],
            "refused": [
                "history fill direct(2:Id(rawValue: 901), nil space .everywhere: the proved write's guard refused it; writing nothing"
            ]
        })
    );
}

#[test]
fn concurrent_skeleton_registrations_of_one_message_are_released_once() {
    assert_eq!(
        run(json!({ "kind": "skeletonRace" })),
        json!({ "loading": [200], "left": [0] })
    );
}
