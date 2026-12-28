use serde_json::json;

fn words(parts: &[u32]) -> Vec<u8> {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}

#[test]
fn history_view_revalidates_rejects_custom_and_unfiltered_tags() {
    super::require_linked_backend();
    let inputs = vec![json!({ "kind": "revalidates" })];
    let expected = vec![json!({
        "none": true,
        "photo": true,
        "liveLocation": false,
        "custom": false
    })];
    assert_eq!(
        crate::common::batch("linked-z3a_validation", &inputs),
        expected
    );
}

#[test]
fn validation_context_prunes_completed_ids_when_view_switches_to_thread() {
    super::require_linked_backend();
    let not_modified = words(&[0x74535f21, 0]);
    let inputs = vec![json!({
        "kind": "completedCleanupOnThreadSwitch",
        "historyReply": not_modified
    })];
    let expected = vec![json!({
        "historyRequests": 1,
        "msg1Pts": 5
    })];
    assert_eq!(
        crate::common::batch("linked-z3a_validation", &inputs),
        expected
    );
}

#[test]
fn sync_core_validation_handles_unbuildable_requests_non_channel_confirm_and_empty_commit() {
    super::require_linked_backend();
    let inputs = vec![json!({ "kind": "syncCoreEdgePaths" })];
    let expected = vec![json!({
        "unbuildableCount": 2,
        "getHistoryRequests": 0,
        "getMessagesRequests": 0
    })];
    assert_eq!(
        crate::common::batch("linked-z3a_validation", &inputs),
        expected
    );
}
