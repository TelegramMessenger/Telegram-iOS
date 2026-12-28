use serde_json::json;

#[test]
fn managed_cloud_remove_pinned_and_sticker_ops_drop_mismatched_entries_and_log_definite_errors() {
    super::require_linked_backend();
    let inputs = vec![
        json!({ "kind": "cloudRemoveWrongAndMissing" }),
        json!({ "kind": "pinnedAndStickerWrongAndErrors" }),
    ];
    let expected = vec![
        json!({ "deleteRequests": 0 }),
        json!({
            "pinnedReq": 1,
            "savedPinnedReq": 1,
            "loggedPinned": true,
            "loggedSaved": true
        }),
    ];
    assert_eq!(
        crate::common::batch("linked-z3a_managed_ops", &inputs),
        expected
    );
}
