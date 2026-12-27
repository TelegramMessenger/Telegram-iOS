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
    check(rows);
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
