use super::*;

fn partial_case(name: &str, steps: Vec<(Value, Value)>) {
    let mut rows = vec![];
    for (op, reads) in steps {
        push(&mut rows, name, op, reads, json!([]));
    }
    check(rows);
}

#[test]
fn partial_encrypted_overlap_rewrite_preserves_disjoint_ranges_across_reopen() {
    partial_case(
        "partial-overlap",
        vec![
            (
                json!([
                    "partial",
                    "sealed",
                    ["begin"],
                    ["push", 6, "ff06070809ff", false, 1, 5],
                    ["push", 0, "000102", false],
                    ["push", 1, "010203", false],
                    ["push", 0, "", false],
                    ["ranges"],
                    ["meta"],
                    ["state"],
                    ["data", 6, 10],
                    ["events"]
                ]),
                json!([
                    [[0, 4], [6, 10]],
                    [8, null, [[0, 4], [6, 10]]],
                    [true, true, false, true, false],
                    [true, 6, 4, "06070809"],
                    ["started"]
                ]),
            ),
            (json!(["restart"]), json!([])),
            (
                json!([
                    "partial",
                    "sealed",
                    ["ranges"],
                    ["begin", 1, 4],
                    ["events"],
                    ["begin"],
                    ["size", 10],
                    ["header", "ffaa"],
                    ["data", 0, 4],
                    ["data", 6, 10],
                    ["push", 4, "0405", false],
                    ["events"],
                    ["meta"],
                    ["state"],
                    ["read"],
                    ["data", 7, 12],
                    ["data", 20, 30],
                    ["status"],
                    ["begin"],
                    ["begin", 3, 7],
                    ["events"]
                ]),
                json!([
                    [[0, 4], [6, 10]],
                    ["done"],
                    [true, 0, 4, "ffaa0203"],
                    [true, 6, 4, "06070809"],
                    ["started", "done"],
                    [10, 10, [[0, 10]]],
                    [true, true, true, true, true],
                    "ffaa0203040506070809",
                    [true, 7, 3, "070809"],
                    [true, 10, 0, ""],
                    ["local", "done"],
                    ["done", "done"]
                ]),
            ),
        ],
    );
}

#[test]
fn partial_encrypted_reset_restarts_with_a_shorter_payload() {
    partial_case(
        "partial-reset",
        vec![(
            json!([
                "partial",
                "sealed",
                ["begin"],
                ["push", 0, "000102030405", false],
                ["size", 8],
                ["reset"],
                ["ranges"],
                ["meta"],
                ["state"],
                ["push", 0, "ff00", true],
                ["events"],
                ["state"],
                ["read"]
            ]),
            json!([
                [],
                [0, null, []],
                [true, true, false, false, false],
                ["started", "done"],
                [true, true, true, true, true],
                "ff00"
            ]),
        )],
    );
}

#[test]
fn partial_stale_map_and_bad_metadata_discard_unavailable_bytes() {
    for mode in ["plain", "sealed"] {
        for damage in [
            json!(["shorten", if mode == "sealed" { 66 } else { 2 }]),
            json!(["meta", "ff"]),
        ] {
            let mut reads = vec![];
            if damage[0] == "meta" {
                reads.push(Value::Null);
            }
            partial_case(
                &format!("partial-reopen-{mode}-{}", damage[0]),
                vec![
                    (
                        json!(["partial", mode, ["store", 0, "000102030405"], damage]),
                        Value::Array(reads),
                    ),
                    (json!(["restart"]), json!([])),
                    (
                        json!([
                            "partial",
                            mode,
                            ["ranges"],
                            ["begin"],
                            ["push", 0, "998877665544", true],
                            ["events"],
                            ["read"],
                            ["meta"]
                        ]),
                        json!([[], ["started", "done"], "998877665544", [6, 6, [[0, 6]]]]),
                    ),
                ],
            );
        }
    }
}

#[test]
fn partial_locked_content_rejects_new_writes_and_reopens_with_original_key() {
    partial_case(
        "partial-locked",
        vec![
            (
                json!(["partial", "sealed", ["store", 0, "010203"], ["meta"]]),
                json!([[3, null, [[0, 3]]]]),
            ),
            (json!(["restart"]), json!([])),
            (
                json!([
                    "partial",
                    "locked",
                    ["begin"],
                    ["push", 3, "04", true],
                    ["events"],
                    ["meta"],
                    ["read"]
                ]),
                json!([["started", "error"], [3, null, [[0, 3]]], null]),
            ),
            (
                json!([
                    "partial",
                    "wrong",
                    ["begin"],
                    ["header", "ffff"],
                    ["events"],
                    ["meta"],
                    ["read"]
                ]),
                json!([["started", "error"], [3, null, [[0, 3]]], null]),
            ),
            (
                json!([
                    "partial",
                    "sealed",
                    ["begin"],
                    ["push", 3, "04", true],
                    ["events"],
                    ["read"]
                ]),
                json!([["started", "done"], "01020304"]),
            ),
        ],
    );
}

#[test]
fn partial_failed_local_store_preserves_inflight_request_and_failed_fetch_retries() {
    for mode in ["sealed", "plain"] {
        partial_case(
            &format!("partial-blocked-{mode}"),
            vec![(
                json!([
                    "partial",
                    mode,
                    ["block", false],
                    ["begin"],
                    ["store", 0, "0102"],
                    ["events"],
                    ["status"],
                    ["push", 0, "abcd", true],
                    ["events"],
                    ["ranges"],
                    ["status"],
                    ["read"],
                    ["repair", false],
                    ["begin"],
                    ["push", 0, "1234", true],
                    ["events"],
                    ["read"]
                ]),
                json!([
                    ["started"],
                    ["fetching"],
                    ["error"],
                    [],
                    ["remote"],
                    null,
                    ["started", "done"],
                    "1234"
                ]),
            )],
        );
    }
}

#[test]
fn partial_blocked_rewrite_preserves_original_bytes_and_allows_retry() {
    partial_case(
        "partial-rewrite",
        vec![(
            json!([
                "partial",
                "sealed",
                ["begin"],
                ["push", 0, "aabbccdd", false],
                ["block", true],
                ["header", "1122"],
                ["events"],
                ["meta"],
                ["data", 0, 4],
                ["repair", true],
                ["begin"],
                ["header", "1122"],
                ["size", 4],
                ["events"],
                ["read"]
            ]),
            json!([
                ["started", "error"],
                [4, null, [[0, 4]]],
                [true, 0, 4, "aabbccdd"],
                ["started", "done"],
                "1122ccdd"
            ]),
        )],
    );
}

#[test]
fn partial_old_fetch_queued_data_and_error_do_not_affect_replacement() {
    partial_case(
        "partial-stale-events",
        vec![(
            json!([
                "partial",
                "sealed",
                ["begin"],
                ["late"],
                ["status"],
                ["events"],
                ["ranges"],
                ["read"],
                ["push", 0, "ee00", true],
                ["events"],
                ["read"]
            ]),
            json!([
                ["fetching"],
                ["started", "started"],
                [],
                null,
                ["done"],
                "ee00"
            ]),
        )],
    );
}

#[test]
fn partial_whole_file_transfer_errors_remove_no_bytes_and_can_retry() {
    for mode in ["plain", "sealed"] {
        for method in ["temp", "move", "copy"] {
            partial_case(
                &format!("partial-{mode}-{method}"),
                vec![(
                    json!([
                        "partial",
                        mode,
                        ["begin"],
                        ["push", 0, "0011", false],
                        [method, null],
                        ["events"],
                        ["data", 0, 2],
                        ["begin"],
                        [method, "010203"],
                        ["events"],
                        ["state"],
                        ["read"]
                    ]),
                    json!([
                        ["started", "error"],
                        [true, 0, 2, "0011"],
                        ["started", "done"],
                        [false, false, true, false, mode == "sealed"],
                        "010203"
                    ]),
                )],
            );
        }
    }
}

#[test]
fn partial_plain_in_progress_remains_readable_after_enabling_protection() {
    partial_case(
        "partial-transition",
        vec![
            (
                json!(["partial", "disabled", ["store", 0, "0011"], ["state"]]),
                json!([[true, true, false, false, false]]),
            ),
            (json!(["restart"]), json!([])),
            (
                json!([
                    "partial",
                    "sealed",
                    ["begin"],
                    ["push", 2, "2233", true],
                    ["events"],
                    ["state"],
                    ["read"]
                ]),
                json!([
                    ["started", "done"],
                    [true, true, true, false, false],
                    "00112233"
                ]),
            ),
        ],
    );
}

fn partial_map_fixture(wide: bool, limit: i64, ranges: &[(i64, i64)]) -> Vec<u8> {
    let mut data = vec![];
    for value in
        std::iter::once(limit).chain(ranges.iter().flat_map(|&(offset, length)| [offset, length]))
    {
        data.extend_from_slice(&value.to_le_bytes()[..if wide { 8 } else { 4 }]);
    }
    let mut crc = u32::MAX;
    for byte in &data {
        crc ^= u32::from(*byte);
        for _ in 0..8 {
            crc = (crc >> 1) ^ if crc & 1 == 0 { 0 } else { 0xedb88320 };
        }
    }
    let mut out = vec![];
    if wide {
        out.extend(0x7bac1487_u32.to_le_bytes());
    }
    out.extend((!crc).to_le_bytes());
    out.extend((ranges.len() as i32).to_le_bytes());
    out.extend(data);
    out
}

#[test]
fn partial_map_decodes_both_formats_and_rejects_corruption() {
    let mut op = vec![json!("partial"), json!("plain"), json!(["meta"])];
    let mut reads = vec![Value::Null];
    let mut fixture = |data: &[u8], expected: Value| {
        let raw: String = data.iter().map(|b| format!("{b:02x}")).collect();
        op.push(json!(["meta", raw]));
        reads.push(expected);
    };
    for wide in [false, true] {
        for limit in [-1, 24] {
            let mut data = partial_map_fixture(wide, limit, &[(1, 3), (4, 2), (9, 5)]);
            fixture(
                &data,
                json!([10, (limit >= 0).then_some(limit), [[1, 6], [9, 14]]]),
            );
            for n in 0..data.len() {
                fixture(&data[..n], Value::Null);
            }
            *data.last_mut().unwrap() ^= 0x80;
            fixture(&data, Value::Null);
            let count = if wide { 8 } else { 4 };
            for invalid in [-1_i32, i32::MAX] {
                data[count..count + 4].copy_from_slice(&invalid.to_le_bytes());
                fixture(&data, Value::Null);
            }
        }
    }
    fixture(
        &partial_map_fixture(true, -2, &[(1_i64 << 34, 3)]),
        json!([3, null, [[17179869184_i64, 17179869187_i64]]]),
    );
    partial_case(
        "partial-map-formats",
        vec![(Value::Array(op), Value::Array(reads))],
    );
}
