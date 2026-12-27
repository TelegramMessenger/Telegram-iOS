use super::*;

fn audit_media_case(mode: &str, expected: Value) {
    let mut rows = vec![];
    push(
        &mut rows,
        mode,
        json!(["mediaaudit", mode, "01020304"]),
        expected,
        json!([]),
    );
    check(rows);
}

#[test]
fn mediaaudit_failed_rotation_preserves_the_original_map() {
    for mode in ["lost", "short", "key"] {
        audit_media_case(mode, json!([[], [[0, 4]], 4, false]));
    }
}

#[test]
fn mediaaudit_link_suffix_validation() {
    audit_media_case(
        "suffix",
        json!([true, "01020304", [true, true, false, false, true]]),
    );
}

#[test]
fn mediaaudit_lease_purge_and_grace_release() {
    audit_media_case("lease", json!([true, true, true, "01020304", false]));
}

#[test]
fn mediaaudit_changed_key_schedules_immediate_migration() {
    audit_media_case("migration", json!([true, "01020304"]));
}

#[test]
fn mediaaudit_low_impact_index_removes_binary_and_stale_ids_across_pages() {
    audit_media_case("index", json!([1001, ["6175646974"], 4]));
}

#[test]
fn mediaaudit_usage_counts_linked_bytes_once_but_retains_both_paths() {
    audit_media_case("links", json!([[4], ["audit", "audit_partial"]]));
}

#[test]
fn mediaaudit_missing_fallback_and_unreadable_mapped_ranges() {
    audit_media_case(
        "unavailable",
        json!([["", false], ["", false], true, true, 1, 2, true]),
    );
}

#[test]
fn mediaaudit_cache_replay_and_append_after_key_change() {
    audit_media_case("append", json!([4, "01020304", false, "01020304cc"]));
    audit_media_case(
        "protected-append",
        json!([4, "01020304", true, true, true, "01020304cc"]),
    );
}

#[test]
fn temporary_copy_preserves_bytes_and_leaf_name_at_a_distinct_path() {
    let mut rows = vec![];
    push(
        &mut rows,
        "TEMP-COPY",
        json!(["mediaaudit", "copy", "00ffdd"]),
        json!(["00ffdd", true, "lease.bin"]),
        json!([]),
    );
    check(rows);
}
