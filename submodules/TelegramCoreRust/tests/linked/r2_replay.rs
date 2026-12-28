use crate::common::batch;
use serde_json::json;

#[test]
fn state_operations_in_content_and_draft_reduction() {
    super::require_linked_backend();
    let inputs = vec![
        json!({
            "case": "state_operations_as_content",
            "channel": 400,
            "state": [50, 7, 2000, 9],
            "channelPts": 31,
            "invalidatedPts": 44,
            "until": 120
        }),
        json!({
            "case": "cancels_offset_pending",
            "user": 200,
            "cancels": [1800, 1700],
            "pendingAt": 100
        }),
        json!({
            "case": "empty_updates_keep_draft",
            "user": 200,
            "text": "typing"
        }),
    ];
    let outputs = batch("linked-r2_replay", &inputs);
    assert_eq!(
        outputs[0],
        json!({
            "state": [50, 7, 2000, 9],
            "channel": {"pts": 31, "invalidatedPts": 44, "synchronizedUntil": null},
            "raise": 120
        })
    );
    assert_eq!(outputs[1], json!({"pendingTimestamp": 1800, "draft": null}));
    assert_eq!(
        outputs[2],
        json!({
            "seeded": {"id": 91, "text": "typing", "stopped": false},
            "afterEmpty": {"id": 91, "text": "typing", "stopped": false}
        })
    );
}
