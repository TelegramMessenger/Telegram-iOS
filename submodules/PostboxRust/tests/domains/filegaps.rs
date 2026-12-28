use super::*;

fn file_gap_case(id: &str, operation: &str, reads: Value) {
    let mut rows = vec![];
    push(
        &mut rows,
        id,
        json!(["filegaps", operation]),
        reads,
        json!([]),
    );
    check(rows);
}

#[test]
fn encrypted_file_io_failures_keep_existing_destinations_and_clear_staging() {
    file_gap_case(
        "FG01",
        "copy-errors",
        json!([
            true,
            [false, false, false, false, false],
            [false, false, false],
            [false, false, false, false, true],
            [17, 2, 22],
            "01",
            true,
            0
        ]),
    );
}

#[test]
fn media_file_reads_check_reopen_boundaries_and_reject_interrupted_headers() {
    file_gap_case(
        "FG02",
        "read-edges",
        json!([
            true,
            [4, 86, 4, 20],
            [
                ["0000000000", "3344000000", "0000000000"],
                ["0000000000", "3344000000", "0000000000"]
            ],
            true,
            null,
            true,
            false,
            false,
            false,
            false,
            "11223344"
        ]),
    );
}

#[test]
fn migration_checkpoints_observe_key_kind_version_and_valid_time() {
    file_gap_case(
        "FG03",
        "markers",
        json!([
            null,
            true,
            [3000, null, null, null],
            null,
            null,
            null,
            [false, false],
            false,
            [50, 51, 51, 51],
            2
        ]),
    );
}

#[test]
fn migration_retries_incomplete_scan_and_avoids_watermarks_during_clock_and_volume_changes() {
    file_gap_case(
        "FG04",
        "scan",
        json!([
            [[0, 0, 0, 0, 0, 0, 0, null], false, ["plain", "000102"]],
            [[1, 0, 0, 0, 0, 0, 0, 2], true, ["encrypted", "000102"]],
            [[0, 1, 0, 0, 0, 0, 0, null], false],
            [[0, 1, 0, 0, 0, 0, 0, null], false, 2],
            [[0, 0, 0, 0, 1, 0, 0, null], ["unavailable"]],
            ["encrypted", "000102"],
            true,
            false,
            false,
            false
        ]),
    );
}

#[test]
fn migration_defers_active_partials_unreadable_representations_and_suspended_resources() {
    file_gap_case(
        "FG05",
        "busy",
        json!([
            [[0, 0, 0, 3, 0, 0, 0, null], true, true, ["plain", "eeff"]],
            [
                [1, 0, 0, 0, 0, 1, 1, null],
                false,
                false,
                ["encrypted", "eeff"]
            ]
        ]),
    );
}

#[test]
fn migration_recovers_from_failed_staging_missing_source_and_alias_collision() {
    file_gap_case(
        "FG06",
        "staging",
        json!([
            [1, 0, 0, 1, 2, 0, 0, null],
            [
                ["plain", "000102"],
                ["missing"],
                ["plain", "000102"],
                ["encrypted", "000102"],
                ["missing"]
            ],
            [false, false, false, false]
        ]),
    );
}

#[test]
fn partial_migration_preserves_plaintext_until_metadata_is_readable_and_staging_is_writable() {
    file_gap_case(
        "FG07",
        "partial-failures",
        json!([
            [[0, 0, 0, 0, 1, 0, 0, null], ["plain", "eebbaa11"], false],
            [[1, 0, 0, 0, 0, 0, 0, null], ["encrypted", "eebbaa11"]],
            [false, false, false],
            "01"
        ]),
    );
}

#[test]
fn migration_scans_stop_cleanly_on_trailing_link_batches_and_rejoin_three_local_aliases() {
    let mut rows = vec![];
    push(
        &mut rows,
        "FG08",
        json!(["filegaps", "batches"]),
        json!([
            [true, 1, 0],
            [true, 1, 0],
            [["item", ["item", "item.jpg", "item.png"], 3]]
        ]),
        json!([]),
    );
    export_rows(&rows);
    let want = expected(&rows);
    for exe in backend_paths() {
        let root = tempfile::tempdir().unwrap();
        fs::create_dir(root.path().join("db")).unwrap();
        let mut replies = run_batch(&exe, root.path(), &rows);
        for index in [0, 1] {
            let scan = &mut replies[0]["reads"][index];
            let [result, batches, unchanged] = scan.as_array().unwrap().as_slice() else {
                panic!("invalid scan observations: {scan}");
            };
            assert_eq!(batches, &json!([[["item", ["item"], 3]]]));
            let groups = batches
                .as_array()
                .unwrap()
                .iter()
                .map(|batch| batch.as_array().unwrap().len())
                .sum::<usize>();
            *scan = json!([result == "stopped", groups, unchanged]);
        }
        compare(&want, &replies).unwrap_or_else(|e| panic!("{exe}: {e}"));
    }
}
