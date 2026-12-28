use serde_json::json;

#[test]
fn z3b_ops_contracts() {
    super::require_linked_backend();
    let inputs = vec![
        json!({"op": "app_changelog"}),
        json!({"op": "app_log_collection"}),
        json!({"op": "app_log_send_describe"}),
        json!({"op": "emoji_keywords_describe_and_foreign"}),
        json!({"op": "foreign_op_entries_legacy"}),
        json!({"op": "foreign_op_entries_core"}),
        json!({"op": "revalidation_nil_file_reference"}),
        json!({"op": "global_notifications_edge"}),
    ];
    let expected = vec![
        json!({"emitted": false, "completed": false}),
        json!({
            "deniedCompleted": true,
            "produced": true,
            "invalidatedCompleted": true,
            "purged": 2
        }),
        json!({"hasDescribe": true}),
        json!({"settled": true, "hasDiffDescribe": true, "hasFullDescribe": true}),
        json!({"settled": true}),
        json!({"settled": true}),
        json!({"settled": true, "gif": 1, "sticker": 1, "recent": 1}),
        json!({"settled": true}),
    ];
    assert_eq!(crate::common::batch("linked-z3b_ops", &inputs), expected);
}
