use serde_json::json;

#[test]
fn z3b_managers_contracts() {
    super::require_linked_backend();
    let inputs = vec![
        json!({"op": "preupload_media_edges"}),
        json!({"op": "deletion_reporters_released_self"}),
        json!({"op": "widget_polling_edges"}),
        json!({"op": "message_counter_executors_edges"}),
        json!({"op": "released_self_disposables"}),
        json!({"op": "retrying_on_error_disposed"}),
        json!({"op": "wallet_transfer_wrong_action"}),
    ];
    let expected = vec![
        json!({"evicted": true, "failedAfterRelease": true}),
        json!({"disposed": true}),
        json!({
            "emptyAfterRelease": true,
            "readDroppedOnRelease": true,
            "emptyWriteCalls": 1,
            "equalSkipCalls": 2
        }),
        json!({"readAllNil": true, "missingVersionCount": 0}),
        json!({"inputDone": true, "preloadDone": true}),
        json!({"attempts": 1}),
        json!({"ran": true}),
    ];
    assert_eq!(
        crate::common::batch("linked-z3b_managers", &inputs),
        expected
    );
}
