use super::*;

#[test]
fn leasenext_item_directory_failure_allows_retry() {
    let payload = "13579bdf2468ace0";
    let mut rows = vec![];
    push(
        &mut rows,
        "immutable lease parent",
        json!(["leasenext", payload]),
        json!([true, [], [], payload, payload, false]),
        json!([]),
    );
    check(rows);
}

#[test]
fn lease_owner_drop_preserves_files_after_both_release_deadlines() {
    let payload = "fa1200ab";
    let mut rows = vec![];
    push(
        &mut rows,
        "LEASE-OWNER",
        json!(["leasenext", payload, "drop-owner"]),
        json!([true, true, payload, payload, payload, payload]),
        json!([]),
    );
    export_rows(&rows);
    let want = expected(&rows);
    for exe in backend_paths() {
        let root = tempfile::tempdir().unwrap();
        fs::create_dir(root.path().join("db")).unwrap();
        let mut replies = run_batch(&exe, root.path(), &rows);
        let paths = &mut replies[0]["reads"][1];
        let [first, second] = paths.as_array().unwrap().as_slice() else {
            panic!("invalid lease paths: {paths}");
        };
        assert_eq!(first.as_array().unwrap().last().unwrap(), "first.bin");
        assert_eq!(second.as_array().unwrap().last().unwrap(), "second.bin");
        *paths = json!(first != second);
        compare(&want, &replies).unwrap_or_else(|e| panic!("{exe}: {e}"));
    }
}

fn lease_interleaving(mode: &str, expected: Value) {
    let mut rows = vec![];
    push(
        &mut rows,
        mode,
        json!(["leasenext", "0134ff00", mode]),
        expected,
        json!([]),
    );
    check(rows);
}

#[test]
fn cleanup_parity_purge_during_decryption_discards_copy_and_allows_retry() {
    lease_interleaving("purge", json!([true, false, [0, 0], "0134ff00", [0, 0]]));
}

#[test]
fn cleanup_parity_competing_lease_shares_winner_until_last_release() {
    lease_interleaving(
        "compete",
        json!([
            true,
            true,
            [1, 1],
            true,
            true,
            [1, 1],
            "0134ff00",
            [0, 0],
            "0134ff00",
            [0, 0]
        ]),
    );
}
