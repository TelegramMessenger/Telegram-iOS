use super::*;

fn content_case(name: &str, steps: Vec<(Value, Value)>) {
    let mut rows = vec![];
    for (op, reads) in steps {
        push(&mut rows, name, op, reads, json!([]));
    }
    check(rows);
}

#[test]
fn content_plain_and_protected_read_windows() {
    let data: Vec<u8> = (0..8193).map(|i| ((i * 31 + i / 17) % 256) as u8).collect();
    let encoded: String = data.iter().map(|b| format!("{b:02x}")).collect();
    for (mode, protected) in [("plain", false), ("protected", true)] {
        let mut op = vec![
            json!("content"),
            json!(mode),
            json!(["write", encoded]),
            json!(["info"]),
        ];
        let mut reads = vec![json!(true), json!([data.len(), protected, protected])];
        for (offset, count) in [
            (-4_i64, 7_i64),
            (0, 1),
            (1, 0),
            (17, -2),
            (12, 67),
            (63, 127),
            (4093, 17),
            (8192, 100),
            (9000, 5),
            (0, 9000),
        ] {
            let lo = offset.clamp(0, data.len() as i64) as usize;
            let hi = (offset + count).clamp(lo as i64, data.len() as i64) as usize;
            let expected = &encoded[2 * lo..2 * hi];
            op.push(json!(["slice", offset, count]));
            reads.push(json!([expected, expected, protected]));
        }
        content_case(
            &format!("content-windows-{mode}"),
            vec![
                (Value::Array(op), Value::Array(reads)),
                (json!(["restart"]), json!([])),
                (
                    json!(["content", mode, ["info"], ["read"]]),
                    json!([[data.len(), protected, protected], encoded]),
                ),
            ],
        );
    }
}

#[test]
fn content_append_offsets_after_reopen_and_in_place_migration() {
    content_case(
        "content-append",
        vec![
            (
                json!([
                    "content",
                    "plain",
                    ["append", ["", "001122", "ff", ""]],
                    ["info"],
                    ["read"]
                ]),
                json!([[0, 0, 3, 4], [4, false, false], "001122ff"]),
            ),
            (
                json!([
                    "content",
                    "protected",
                    ["migrate"],
                    ["info"],
                    ["migrate"],
                    ["append", ["deadbeef", "00"]],
                    ["read"]
                ]),
                json!([1, [4, true, true], 0, [4, 8], "001122ffdeadbeef00"]),
            ),
            (json!(["restart"]), json!([])),
            (
                json!([
                    "content",
                    "protected",
                    ["append", ["", "7890"]],
                    ["info"],
                    ["slice", 7, 8]
                ]),
                json!([[9, 9], [11, true, true], ["ef007890", "ef007890", true]]),
            ),
        ],
    );
}

#[test]
fn content_copy_rejects_overwrite_and_export_replaces_destination() {
    for mode in ["plain", "protected"] {
        content_case(
            &format!("content-export-{mode}"),
            vec![(
                json!([
                    "content",
                    mode,
                    ["info"],
                    ["read"],
                    ["export"],
                    ["destination"],
                    ["write", "11223344"],
                    ["copy"],
                    ["destination"],
                    ["write", "80"],
                    ["copy"],
                    ["destination"],
                    ["export"],
                    ["destination"],
                    ["read"]
                ]),
                json!([
                    [null, false, false],
                    null,
                    false,
                    null,
                    true,
                    "copied",
                    "11223344",
                    true,
                    516,
                    "11223344",
                    true,
                    "80",
                    "80"
                ]),
            )],
        );
    }
}

#[test]
fn content_lease_name_reuse_last_release_and_source_purge() {
    for (mode, protected) in [("plain", false), ("protected", true)] {
        for (requested, safe) in [
            ("../../video.mp4", "video.mp4"),
            (".hidden", "_hidden"),
            ("  ", "file"),
            ("a:b", "a_b"),
        ] {
            let mut rows = vec![];
            push(
                &mut rows,
                &format!("content-lease-{mode}-{safe}"),
                json!(["content", mode, ["write", "00ff7f"], ["lease", requested]]),
                json!([
                    true,
                    [safe, protected, true, true, "00ff7f"],
                    true,
                    false,
                    false,
                    0
                ]),
                json!([]),
            );
            export_rows(&rows);
            let want = expected(&rows);
            for exe in backend_paths() {
                let root = tempfile::tempdir().unwrap();
                fs::create_dir(root.path().join("db")).unwrap();
                let mut replies = run_batch(&exe, root.path(), &rows);
                let info = &mut replies[0]["reads"][1];
                let [paths, copy, bytes] = info.as_array().unwrap().as_slice() else {
                    panic!("invalid lease observations: {info}");
                };
                let [first, second, other] = paths.as_array().unwrap().as_slice() else {
                    panic!("invalid lease paths: {paths}");
                };
                let [first, second, other] =
                    [first, second, other].map(|path| path.as_str().unwrap());
                let basename = Path::new(first).file_name().unwrap().to_str().unwrap();
                *info = json!([basename, copy, first == second, other != second, bytes]);
                compare(&want, &replies).unwrap_or_else(|e| panic!("{exe}: {e}"));
            }
        }
    }
}

#[test]
fn content_suspended_storage_blocks_writes_until_resume_and_purges_derivatives() {
    for scan in [false, true] {
        content_case(
            &format!("content-purge-{scan}"),
            vec![(
                json!([
                    "content",
                    "storage",
                    ["track"],
                    ["put", "0102"],
                    ["cache", "aa"],
                    ["state"],
                    ["suspend"],
                    ["put", "03"],
                    ["cache", "bb"],
                    ["temp", "55"],
                    ["copyIn"],
                    ["moveOut"],
                    ["state"],
                    ["resume"],
                    ["put", "04"],
                    ["cache", "cc"],
                    ["state"],
                    ["purge", scan],
                    ["state"],
                    ["moveIn"],
                    ["state"],
                    ["resume"],
                    ["moveIn"],
                    ["state"],
                    ["moveOut"],
                    ["state"],
                    ["copyIn"],
                    ["state"]
                ]),
                json!([
                    true,
                    [false, "0102", "aa", null],
                    false,
                    true,
                    false,
                    [true, "0102", "aa", "55"],
                    true,
                    [false, "04", "cc", "55"],
                    [true, null, null, "55"],
                    [true, null, null, "55"],
                    [false, "55", null, null],
                    [false, null, null, "55"],
                    true,
                    [false, "55", null, "55"]
                ]),
            )],
        );
    }
}

#[test]
fn content_partial_data_observers_complete_on_gap_fill_and_clip_at_eof() {
    content_case(
        "content-partial",
        vec![
            (
                json!([
                    "content",
                    "partial",
                    ["ranges"],
                    ["watch", 1, 12, false],
                    ["truncate", 8],
                    ["write", 4, "ff04050607ff", 1, 5],
                    ["size"],
                    ["read", 3, 6],
                    ["read", 5, 12],
                    ["write", 0, "00010203", 0, 4],
                    ["size"],
                    ["read", 1, 12]
                ]),
                json!([
                    [],
                    ["data", 1, 0, false],
                    [],
                    [[4, 8]],
                    4,
                    [null, null, null],
                    ["050607", "050607", "050607"],
                    ["data", 1, 7, true],
                    [[0, 8]],
                    "rangesDone",
                    ["complete", 8],
                    8,
                    ["01020304050607", "01020304050607", "01020304050607"]
                ]),
            ),
            (json!(["restart"]), json!([])),
            (
                json!([
                    "content",
                    "partial",
                    ["size"],
                    ["ranges"],
                    ["status"],
                    ["watch", 2, 4, true]
                ]),
                json!([
                    8,
                    [[0, 8]],
                    "rangesDone",
                    "local",
                    "statusDone",
                    ["data", 2, 2, true]
                ]),
            ),
        ],
    );
}

#[test]
fn content_partial_progress_reset_and_retry() {
    content_case(
        "content-reset",
        vec![(
            json!([
                "content",
                "partial",
                ["status"],
                ["progress", 0.25],
                ["watch", 0, 6, true],
                ["truncate", 8],
                ["write", 0, "aa00", 0, 2],
                ["write", 1, "112233", 0, 3],
                ["size"],
                ["read", 0, 4],
                ["reset"],
                ["size"],
                ["read", 0, 4],
                ["write", 0, "000102030405", 0, 6]
            ]),
            json!([
                ["remote", 0],
                ["remote", 0.25],
                ["remote", 0],
                ["remote", 0.25],
                ["remote", 0.5],
                4,
                ["aa112233", "aa112233", "aa112233"],
                ["data", 0, 0, false],
                ["remote", 0],
                0,
                [null, null, null],
                ["data", 0, 6, true],
                ["remote", 0]
            ]),
        )],
    );
}

#[test]
fn content_partial_requests_prioritize_overlap_and_finish_independently() {
    content_case(
        "content-priority",
        vec![(
            json!([
                "content",
                "partial",
                ["request", 0, 8, 0],
                ["request", 2, 6, 2],
                ["write", 2, "02030405", 0, 4],
                ["write", 0, "0001", 0, 2],
                ["write", 6, "0607", 0, 2],
                ["request", 1, 4, 1],
                ["size"]
            ]),
            json!([
                [[0, 8, 0]],
                [[2, 6, 2], [0, 2, 0], [6, 8, 0]],
                [[0, 2, 0], [6, 8, 0]],
                ["fetched", 2, 6],
                [[6, 8, 0]],
                ["fetched", 0, 8],
                ["fetched", 1, 4],
                8
            ]),
        )],
    );
}
