use super::*;

#[test]
fn failed_export_close_preserves_destination_and_removes_temporary_file() {
    let input = [0, 17, 128, 255];
    let previous = [198, 73, 0];
    let operation = json!(["ioFault", "export", input, previous]);

    assert_eq!(
        fault(operation.clone(), ""),
        json!([true, input, input, ["source", "target"]])
    );
    assert_eq!(
        fault(operation, "export-close"),
        json!([false, input, previous, ["source", "target"]])
    );
}

#[test]
fn failed_migration_sync_preserves_plain_partial_and_map_and_removes_staging() {
    let input = [9, 0, 118, 255];
    let modified = 1_700_000_000;
    let now = modified + 2 * 3600;
    let operation = json!(["ioFault", "migration", input, modified, now]);

    let control = fault(operation.clone(), "");
    assert_eq!(control[0], json!([1, 0, 0, 0]));
    assert_eq!(control[1], json!(1));
    assert_eq!(control[2], json!([true, input]));
    assert!(control[3].is_array());
    assert_ne!(control[3], json!(input));
    assert!(control[4].is_array());
    assert_eq!(control[5], control[4]);
    assert_eq!(control[6], json!(false));
    assert_eq!(control[7], json!(false));

    let failed = fault(operation, "migration-sync");
    assert_eq!(failed[0], json!([0, 1, 0, 0]));
    assert_eq!(failed[1], json!(0));
    assert_eq!(failed[2], json!([false, input]));
    assert_eq!(failed[3], json!(input));
    assert_eq!(failed[4], control[4]);
    assert_eq!(failed[5], failed[4]);
    assert_eq!(failed[6], json!(false));
    assert_eq!(failed[7], json!(false));
}

#[test]
fn failed_overlap_sync_preserves_ciphertext_and_map_and_removes_rotation_file() {
    let original = [10, 20, 30, 40];
    let offset = 2;
    let replacement = [100, 110, 120, 130];
    let operation = json!(["ioFault", "overlap", original, offset, replacement]);
    let rewritten = [&original[..offset], &replacement].concat();

    for injection in ["", "overlap-sync"] {
        let result = fault(operation.clone(), injection);
        let before = &result[0];
        let after = &result[1];
        assert_eq!(before[0], json!([true, original]));
        assert!(before[1].is_array());
        assert_eq!(before[2], json!([[0, original.len()]]));
        assert!(before[3].is_array());
        assert_eq!(result[2], json!(false));
        assert_eq!(result[3], json!(false));
        if injection.is_empty() {
            assert_eq!(after[0], json!([true, rewritten]));
            assert!(after[1].is_array());
            assert_ne!(after[1], before[1]);
            assert_eq!(after[2], json!([[0, rewritten.len()]]));
            assert!(after[3].is_array());
            assert_ne!(after[3], before[3]);
        } else {
            assert_eq!(after, before);
        }
    }
}
