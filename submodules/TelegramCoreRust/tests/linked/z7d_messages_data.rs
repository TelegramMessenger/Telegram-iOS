use crate::common::batch;
use serde_json::json;

#[test]
fn unread_state_and_total_counters_fall_back_to_zero_when_view_has_no_matching_entries() {
    super::require_linked_backend();
    let actual = batch("linked-z7d_messages_data", &[json!({"peer": 1501})])
        .pop()
        .unwrap();
    assert_eq!(
        actual,
        json!({
            "peerCount": 0,
            "peerMarkedUnread": false,
            "totalAbsoluteEmpty": true,
            "totalFilteredEmpty": true
        })
    );
}
