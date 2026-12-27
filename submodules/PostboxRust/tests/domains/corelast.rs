use super::*;
#[test]
fn draft_equality_uses_attribute_bytes_and_ignores_namespace_and_arrival_time() {
    let mut rows = vec![];
    push(
        &mut rows,
        "CORE-DRAFT",
        json!([
            "corelast",
            "draft",
            "id",
            "namespace",
            "stable",
            "version",
            "thread",
            "author",
            "timestamp",
            "text",
            "stop",
            "count",
            "bytes",
            "copy",
            "added"
        ]),
        json!([
            false, true, false, false, false, false, false, false, false, false, false, true, true
        ]),
        json!([]),
    );
    check(rows)
}
#[test]
fn entry_wrappers_agree_on_wire_format_and_reject_absent_or_wrong_legacy_type() {
    let mut rows = vec![];
    for v in [i32::MIN, -1, 0, i32::MAX] {
        push(
            &mut rows,
            "CORE-ENTRY",
            json!(["corelast", "entry", v]),
            json!([v, v, true, true, 0, true, "aabb", true, true]),
            json!([]),
        );
    }
    check(rows)
}
#[test]
fn preference_age_and_clear_keep_pending_write_and_drop_unmodified_values() {
    let mut rows = vec![];
    push(
        &mut rows,
        "CORE-AGE",
        json!(["corelast", "cache"]),
        json!(["aa", 2, 1, "cc", "aa"]),
        json!([]),
    );
    check(rows)
}
#[test]
fn log_sync_delimits_ordered_messages() {
    let mut rows = vec![];
    push(
        &mut rows,
        "CORE-LOG",
        json!(["corelast", "log", "test-a", null, "test-b", null]),
        json!(["test-a", "sync", "test-b", "sync"]),
        json!([]),
    );
    check(rows)
}

#[test]
fn unique_ids_advance_in_process_and_deferred_unread_reindex_finishes_on_reopen() {
    let mut rows = vec![];
    for (command, reads) in [
        (json!(["corelast", "nextIds"]), json!([1, 2, 3])),
        (json!(["corelast", "nextIds"]), json!([4, 5, 6])),
        (json!(["corelast", "reindex"]), json!([2, false])),
        (json!(["restart"]), json!([])),
        (json!(["corelast", "reindex"]), json!([2, false])),
        (json!(["corelast", "nextIds"]), json!([1, 2, 3])),
    ] {
        push(&mut rows, "CORE-REINDEX", command, reads, json!([]));
    }
    check(rows)
}

#[test]
fn periodic_trim_evicts_over_limit_cache_and_preserves_all_persisted_peers() {
    let mut rows = vec![];
    push(
        &mut rows,
        "CORE-TRIM",
        json!(["corelast", "scheduled-trim"]),
        json!([1025, true, 0, 1025]),
        json!([]),
    );
    check(rows);
}

#[test]
fn cancelled_reindex_remains_cleared_after_deferred_check() {
    let mut rows = vec![];
    for (op, reads) in [
        (json!(["corelast", "reindex"]), json!([2, false])),
        (json!(["restart"]), json!([])),
        (json!(["corelast", "cancel-reindex"]), json!([true, false])),
    ] {
        push(&mut rows, "CORE-CANCEL", op, reads, json!([]));
    }
    check(rows);
}
