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
    let mut rows = vec![];
    push(
        &mut rows,
        "protected-append",
        json!(["mediaaudit", "protected-append", "01020304"]),
        json!([4, "01020304", true, true, true, "01020304cc"]),
        json!([]),
    );
    export_rows(&rows);
    let want = expected(&rows);
    for exe in backend_paths() {
        let dir = tempfile::tempdir().unwrap();
        fs::create_dir(dir.path().join("db")).unwrap();
        let mut replies = run_batch(&exe, dir.path(), &rows);
        let reads = replies[0]["reads"].as_array_mut().unwrap();
        let original = reads[2].as_str().unwrap();
        assert_eq!(
            reads[3], original,
            "disk bytes after an append without a key"
        );
        assert_eq!(
            reads[4], original,
            "disk bytes after an append with a different key"
        );
        drop(reads.splice(2..5, [json!(true), json!(true)]));
        compare(&want, &replies).unwrap_or_else(|e| panic!("{exe}: {e}"));
    }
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
    export_rows(&rows);
    let want = expected(&rows);
    for exe in backend_paths() {
        let dir = tempfile::tempdir().unwrap();
        fs::create_dir(dir.path().join("db")).unwrap();
        let mut replies = run_batch(&exe, dir.path(), &rows);
        let reads = replies[0]["reads"].as_array_mut().unwrap();
        let [source, copy] = reads[1].as_array().unwrap().as_slice() else {
            panic!("expected source and temporary copy paths");
        };
        let (source, copy) = (source.as_str().unwrap(), copy.as_str().unwrap());
        assert_eq!(source, "db/media-audit/source");
        assert_ne!(source, copy, "temporary copy must have a distinct path");
        let name = json!(Path::new(copy).file_name().unwrap().to_str().unwrap());
        drop(reads.splice(1..2, [json!(true), name]));
        compare(&want, &replies).unwrap_or_else(|e| panic!("{exe}: {e}"));
    }
}
