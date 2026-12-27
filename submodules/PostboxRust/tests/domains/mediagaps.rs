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
            gap_case(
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
            );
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
