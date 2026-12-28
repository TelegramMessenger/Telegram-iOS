use super::*;

fn observe(id: &str, operation: Value, reads: Value) {
    let mut rows = Vec::new();
    push(&mut rows, id, operation, reads, json!([]));
    check(rows);
}

fn check_release(id: &str, operation: Value, caches: usize, contents: Value) {
    let mut rows = Vec::new();
    push(
        &mut rows,
        id,
        operation,
        json!([vec![true; caches], vec![true; caches], contents, contents]),
        json!([]),
    );
    export_rows(&rows);
    let want = expected(&rows);
    for exe in backend_paths() {
        let root = tempfile::tempdir().unwrap();
        fs::create_dir(root.path().join("db")).unwrap();
        let mut replies = run_batch(&exe, root.path(), &rows);
        let reads = replies[0]["reads"].as_array_mut().unwrap();
        assert_eq!(reads.len(), 5);
        let bytes: Vec<Vec<u64>> = reads
            .drain(..3)
            .map(|v| {
                let sample = v.as_array().unwrap();
                assert_eq!(sample.len(), caches);
                sample.iter().map(|n| n.as_u64().unwrap()).collect()
            })
            .collect();
        let released: Vec<_> = (0..caches).map(|i| bytes[1][i] < bytes[0][i]).collect();
        let reloaded: Vec<_> = (0..caches).map(|i| bytes[2][i] > bytes[1][i]).collect();
        reads.insert(0, json!(reloaded));
        reads.insert(0, json!(released));
        compare(&want, &replies).unwrap_or_else(|e| panic!("{exe} cache samples {bytes:?}: {e}"));
    }
}

fn storage_fixture(prefix: &str, peer: i64) -> (Vec<Value>, Vec<Value>) {
    (1..=16)
        .map(|message| {
            let name = format!("{prefix}-{message}-{}", "data".repeat(64));
            (
                json!([name, peer, 2, message, 1, 200 + message]),
                json!([name, [[peer, 2, message]]]),
            )
        })
        .unzip()
}

#[test]
fn value_box_release_evicts_pages_and_reads_the_committed_value() {
    let payload = "12c0ff00".repeat(2048);
    check_release(
        "D02-valuebox-release",
        json!(["maintenance", "valuebox-release", "01ff", payload]),
        1,
        json!(payload),
    );
}

#[test]
fn storage_box_release_evicts_pages_and_reads_the_committed_references() {
    let (items, entries) = storage_fixture("media", 17);
    check_release(
        "D11-storage-release",
        json!(["maintenance", "storage-release", items]),
        1,
        json!(entries),
    );
}

#[test]
fn postbox_release_evicts_the_primary_and_both_media_caches() {
    let payload = "013bc7ff".repeat(2048);
    let (media_items, media_entries) = storage_fixture("media", 17);
    let (cache_items, cache_entries) = storage_fixture("cache", 23);
    check_release(
        "D04-postbox-release",
        json!([
            "maintenance",
            "postbox-release",
            "0200",
            payload,
            media_items,
            cache_items
        ]),
        3,
        json!([[payload], media_entries, cache_entries]),
    );
}

#[test]
fn open_file_diagnostics_follow_descriptor_lifetimes() {
    observe(
        "D11-open-files",
        json!([
            "maintenance",
            "open-files",
            [
                ["snapshot"],
                ["open", "zeta.bin"],
                ["open", "alpha with space.bin"],
                ["snapshot"],
                ["close", "zeta.bin"],
                ["snapshot"],
                ["close", "alpha with space.bin"],
                ["snapshot"]
            ]
        ]),
        json!([
            [],
            ["alpha with space.bin", "zeta.bin"],
            ["alpha with space.bin"],
            []
        ]),
    );
}

#[test]
fn released_owner_stays_absent_when_its_captured_draft_timer_runs() {
    let text = "draft before teardown";
    observe(
        "D04-released-timer",
        json!(["maintenance", "released-owner", 42, 991, 100, text]),
        json!([text, true, false, false]),
    );
}

#[test]
fn synchronizing_an_empty_mapping_reports_invalid_argument_after_each_shrink() {
    observe(
        "D02-mapping-sync",
        json!(["maintenance", "mapping-sync", 0, 1, 0, 4096, 0]),
        json!([
            [0, "EINVAL"],
            [1, "0"],
            [0, "EINVAL"],
            [4096, "0"],
            [0, "EINVAL"]
        ]),
    );
}
