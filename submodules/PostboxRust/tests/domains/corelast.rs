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
    export_rows(&rows);
    let want = expected(&rows);
    for exe in backend_paths() {
        let root = tempfile::tempdir().unwrap();
        fs::create_dir(root.path().join("db")).unwrap();
        let mut replies = run_batch(&exe, root.path(), &rows);
        for reply in &mut replies {
            let reads = reply["reads"].as_array_mut().unwrap();
            assert_eq!(reads.len(), 9);
            let [entry, preference] = reads[2].as_array().unwrap().as_slice() else {
                panic!("invalid entry payloads: {}", reads[2]);
            };
            reads[2] = json!(entry.as_str().unwrap() == preference.as_str().unwrap());
            for index in [3, 5, 7, 8] {
                reads[index] = json!(reads[index].is_null());
            }
        }
        compare(&want, &replies).unwrap_or_else(|e| panic!("{exe}: {e}"));
    }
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
    export_rows(&rows);
    let want = expected(&rows);
    for exe in backend_paths() {
        let root = tempfile::tempdir().unwrap();
        fs::create_dir(root.path().join("db")).unwrap();
        let mut replies = run_batch(&exe, root.path(), &rows);
        let reads = replies[0]["reads"].as_array_mut().unwrap();
        assert_eq!(reads.len(), 4);
        let messages = reads[1].as_array().unwrap();
        reads[1] = json!(messages.iter().any(|message| {
            let message = message.as_str().unwrap();
            message.contains("Postbox memory caches trimmed:")
                && message.contains("CachedPeerDataTable")
        }));
        let peers = reads[3].as_array().unwrap();
        assert_eq!(peers.len(), 1025);
        for (n, peer_ids) in (1..=1025).zip(peers) {
            assert_eq!(peer_ids, &json!([n + 5000]), "cached peer {n}");
        }
        reads[3] = json!(peers.len());
        compare(&want, &replies).unwrap_or_else(|e| panic!("{exe}: {e}"));
    }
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
