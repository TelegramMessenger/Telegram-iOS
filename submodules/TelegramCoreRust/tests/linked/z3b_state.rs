use serde_json::json;

#[test]
fn z3b_state_unauthorized_manager() {
    super::require_linked_backend();
    assert_eq!(
        crate::common::batch(
            "linked-z3b_state",
            &[json!({"op": "unauthorized_state_manager"})]
        ),
        vec![json!({"gotSink": true, "loginTokens": 1, "sentCodes": 0, "notifications": 0})]
    );
}

#[test]
fn z3b_state_process_batch_replay_and_barrier() {
    super::require_linked_backend();
    assert_eq!(
        crate::common::batch(
            "linked-z3b_state",
            &[json!({"op": "process_batch_and_replay_prebuilt_and_barrier"})]
        ),
        vec![json!({
            "pts": 11,
            "msg500": true,
            "prebuiltReplayed": true,
            "barrierErrorDone": true,
            "barrierSteppedAsideDone": true
        })]
    );
}

#[test]
fn z3b_state_pending_thread_reads() {
    super::require_linked_backend();
    assert_eq!(
        crate::common::batch("linked-z3b_state", &[json!({"op": "pending_thread_reads"})]),
        vec![json!({"settledMissing": true, "settledReal": true, "readCalls": 3})]
    );
}

#[test]
fn z3b_state_apply_update_message_edges() {
    super::require_linked_backend();
    assert_eq!(
        crate::common::batch(
            "linked-z3b_state",
            &[json!({"op": "apply_update_message_edges"})]
        ),
        vec![json!({"cachedCount": 0})]
    );
}

#[test]
fn z3b_state_reactions_and_emoji_fetch_errors() {
    super::require_linked_backend();
    assert_eq!(
        crate::common::batch(
            "linked-z3b_state",
            &[json!({"op": "reactions_and_emoji_fetch_errors"})]
        ),
        vec![json!({"reactionDone": true, "emojiDone": true})]
    );
}
