use super::*;

fn gap_case(name: &str, op: Value, reads: Value) {
    let mut rows = vec![];
    push(&mut rows, name, op, reads, json!([]));
    check(rows);
}

#[test]
fn mediagaps_cursor_seek_read_and_append_reopen() {
    for protected in [false, true] {
        gap_case(
            &format!("gap-cursor-{protected}"),
            json!([
                "mediagaps",
                "cursor",
                protected,
                "0001020304050607",
                [[3], [0], [-1], [-8, 2], [7, 9], [2], [100, 1], [2, 3]]
            ]),
            json!([
                true,
                true,
                [protected, 0],
                [protected, 8],
                9,
                [3, "000102", 3],
                [0, "", 3],
                [0, "", 3],
                [2, "0001", 2],
                [2, "07ff", 9],
                [0, "", 9],
                [0, "", 100],
                [3, "020304", 5],
                false,
                false,
                512
            ]),
        );
    }
}

#[test]
fn mediagaps_import_export_and_bounded_read_paths() {
    for protected in [false, true] {
        gap_case(
            &format!("gap-transfer-{protected}"),
            json!(["mediagaps", "transfer", protected, "0001020304050607"]),
            json!([
                protected,
                92,
                0,
                true,
                ["020304050607", true],
                ["020304050607", true],
                [protected, "0001020304050607"],
                [null, "0001020304050607", null],
                false
            ]),
        );
    }
}

#[test]
fn mediagaps_shared_custom_replay_and_whole_file_replacement() {
    for protected in [false, true] {
        for source in ["file", "path"] {
            let mut rows = vec![];
            push(
                &mut rows,
                &format!("gap-custom-{source}-{protected}"),
                json!(["mediagaps", "cache", protected, "12345678", source]),
                json!([
                    1,
                    [
                        [[false, 0, null], [false, 2, "1234"]],
                        [[false, 2, "1234"], [true, 4, "12345678"], "done"]
                    ],
                    true,
                    false,
                    [true, true, protected, "12345678"]
                ]),
                json!([]),
            );
            export_rows(&rows);
            let want = expected(&rows);
            for exe in backend_paths() {
                let dir = tempfile::tempdir().unwrap();
                fs::create_dir(dir.path().join("db")).unwrap();
                let mut replies = run_batch(&exe, dir.path(), &rows);
                let suffix = &mut replies[0]["reads"][4][1];
                assert_eq!(*suffix, ".png");
                *suffix = json!(true);
                compare(&want, &replies).unwrap_or_else(|e| panic!("{exe}: {e}"));
            }
        }
    }
}

#[test]
fn mediagaps_custom_last_listener_tears_down_the_fetch() {
    gap_case(
        "gap-custom-cancel",
        json!(["mediagaps", "cache", true, "112233", "cancel"]),
        json!([
            1,
            [[[false, 0, null], [false, 2, "1122"]], [[false, 2, "1122"]]],
            true,
            false
        ]),
    );
}

#[test]
fn mediagaps_queued_custom_and_representation_results_discarded_after_suspend() {
    for custom in [false, true] {
        gap_case(
            &format!("gap-discard-{custom}"),
            json!(["mediagaps", "discard", true, "deadbeef", custom]),
            json!([[0], [false, false]]),
        );
    }
}

#[test]
fn mediagaps_suspended_ranges_finish_and_resume_delivers_extension_link() {
    gap_case(
        "gap-suspended",
        json!(["mediagaps", "suspend", true, "0001020304050607"]),
        json!([
            ["", false],
            ["done"],
            ["error"],
            ["done"],
            ["done"],
            ["done"],
            ["value", "done"],
            ["0001020304050607"],
            ["done"],
            ["done"],
            null
        ]),
    );
}

#[test]
fn mediagaps_missing_copied_file_retry_clips_observers_and_recovers_unlinked_map() {
    gap_case(
        "gap-file-context",
        json!(["mediagaps", "context", false, "00224466"]),
        json!([
            ["error", "done"],
            [[20, 0, false], [4, 0, true]],
            [[0, 4]],
            "rangeComplete",
            "linked",
            "00224466"
        ]),
    );
}

#[test]
fn encrypted_cursor_advances_between_reads_and_clamps_negative_seeks() {
    gap_case(
        "encrypted-cursor-consecutive",
        json!([
            "mediagaps",
            "cursor",
            true,
            "00112233445566778899aabbccddeeff10203040",
            [[5], [3], [17, 256], [100], [-5, 0], [2]]
        ]),
        json!([
            true,
            true,
            [true, 0],
            [true, 20],
            21,
            [5, "0011223344", 5],
            [3, "556677", 8],
            [4, "203040ff", 21],
            [0, "", 21],
            [0, "", 0],
            [2, "0011", 2],
            false,
            false,
            512
        ]),
    );
}

#[test]
fn encrypted_media_range_reads_bound_complete_and_sparse_data() {
    gap_case(
        "encrypted-range-complete",
        json!([
            "mediaextra",
            "window",
            true,
            "0011223344556677",
            false,
            [[2, 7, 3], [6, 12, 8]]
        ]),
        json!([
            ["223344", null],
            ["6677", null],
            ["112233", "0011223344556677", true]
        ]),
    );
    gap_case(
        "encrypted-range-partial",
        json!([
            "mediaextra",
            "window",
            true,
            "00112233",
            true,
            [[1, 3, 2], [2, 6, 4], [5, 7, 2]]
        ]),
        json!([["1122", null], [null, null], [null, null]]),
    );
}

#[test]
fn cleanup_visits_future_files_after_ordinary_files_without_losing_bytes() {
    gap_case(
        "scan-future-time",
        json!([
            "retention",
            "scan",
            [
                ["media/future", 10, 2148483647_i64],
                ["media/normal", 10, 500]
            ],
            [],
            [["media", 0, true]]
        ]),
        json!([[20, 0], [[10, ["media/normal"]], [10, ["media/future"]]]]),
    );
}

#[test]
fn cleanup_visits_the_int32_max_timestamp_before_the_end_sentinel() {
    gap_case(
        "scan-max-time",
        json!([
            "retention",
            "scan",
            [["media/edge", 10, i32::MAX]],
            [],
            [["media", 0, true]]
        ]),
        json!([[10, 0], [[10, ["media/edge"]]]]),
    );
}

#[test]
fn cleanup_unlinks_pre_epoch_file_only_once_and_visits_the_survivor() {
    gap_case(
        "scan-negative-time",
        json!([
            "retention",
            "scan",
            [["media/old", 10, -86400], ["media/normal", 10, 500]],
            [],
            [["media", 0, true], ["media", 0, false]]
        ]),
        json!([[10, 1], [10, 0], [[10, ["media/normal"]]]]),
    );
}

#[test]
fn cleanup_counts_a_single_target_once_and_visits_its_symbolic_alias() {
    gap_case(
        "scan-symbolic-single",
        json!([
            "retention",
            "scan",
            [["media/resource", 1000, 100]],
            [["links/resource.mp4", "media/resource", "symbolic"]],
            [["media", 0, true], ["links", 0, true]]
        ]),
        json!([
            [1000, 0],
            [0, 0],
            [[1000, ["media/resource"]], [0, ["links/resource.mp4"]]]
        ]),
    );
}
