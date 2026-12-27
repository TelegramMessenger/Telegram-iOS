use super::*;

fn open_case(id: &str, steps: Vec<(Value, Value)>) {
    let mut rows = Vec::new();
    for (op, reads) in steps {
        push(&mut rows, id, op, reads, json!([]));
    }
    check(rows);
}

#[test]
fn opening_legacy_postbox_reports_progress_and_commits_the_schema_chain() {
    open_case(
        "OPEN01",
        vec![
            (
                json!(["open", "seed", "legacy", 21, [["01", "00ff"], ["02", ""]]]),
                json!([]),
            ),
            (
                json!(["open", "inspect", "legacy", ["01", "02", "03"]]),
                json!([21, 1234, false, false, ["00ff", "", null]]),
            ),
            (
                json!(["open", "connect", "legacy", "temp", "temporary", 0, true]),
                json!(["error", [], null]),
            ),
            (
                json!(["open", "connect", "legacy", "read", "reader", 0, true]),
                json!(["error", [], null]),
            ),
            (
                json!(["open", "inspect", "legacy", ["01", "02"]]),
                json!([21, 1234, false, false, ["00ff", ""]]),
            ),
            (
                json!(["open", "connect", "legacy", "writer", "owner", 0, false]),
                json!(["open", [0, 1], false]),
            ),
            (
                json!([
                    "open",
                    "tx",
                    "writer",
                    ["get", "01"],
                    ["get", "02"],
                    ["get", "03"],
                    ["put", "03", "ab"]
                ]),
                json!(["00ff", "", null]),
            ),
            (json!(["open", "disconnect", "writer"]), json!([])),
            (
                json!(["open", "inspect", "legacy", ["01", "02", "03"]]),
                json!([25, 1234, true, false, ["00ff", "", "ab"]]),
            ),
            (json!(["restart"]), json!([])),
            (
                json!(["open", "connect", "legacy", "read", "reader", 0, true]),
                json!(["open", [], false]),
            ),
            (
                json!([
                    "open",
                    "tx",
                    "read",
                    ["get", "01"],
                    ["get", "02"],
                    ["get", "03"]
                ]),
                json!(["00ff", "", "ab"]),
            ),
            (json!(["open", "disconnect", "read"]), json!([])),
            (
                json!(["open", "inspect", "legacy", ["01", "02", "03"]]),
                json!([25, 1234, true, false, ["00ff", "", "ab"]]),
            ),
        ],
    );
}

#[test]
fn opening_a_copy_isolates_upgrades_writes_and_media_key_creation() {
    open_case(
        "OPEN02",
        vec![
            (
                json!(["open", "seed", "original", 24, [["01", "a1"], ["02", "b2"]]]),
                json!([]),
            ),
            (
                json!(["open", "connect", "original", "copy", "copy", 0, true]),
                json!(["open", [], false]),
            ),
            (
                json!([
                    "open",
                    "tx",
                    "copy",
                    ["get", "01"],
                    ["put", "01", "22"],
                    ["put", "02", null],
                    ["put", "03", "33"],
                    ["get", "01"],
                    ["get", "02"],
                    ["get", "03"]
                ]),
                json!(["a1", "22", null, "33"]),
            ),
            (json!(["open", "disconnect", "copy"]), json!([])),
            (
                json!(["open", "inspect", "original", ["01", "02", "03"]]),
                json!([24, 1234, false, false, ["a1", "b2", null]]),
            ),
            (
                json!(["open", "connect", "original", "copy2", "copy", 0, false]),
                json!(["open", [], false]),
            ),
            (
                json!([
                    "open",
                    "tx",
                    "copy2",
                    ["get", "01"],
                    ["get", "02"],
                    ["get", "03"]
                ]),
                json!(["a1", "b2", null]),
            ),
            (json!(["open", "disconnect", "copy2"]), json!([])),
            (
                json!(["open", "connect", "original", "owner", "owner", 0, true]),
                json!(["open", [], true]),
            ),
            (json!(["open", "disconnect", "owner"]), json!([])),
            (
                json!(["open", "inspect", "original", ["01", "02", "03"]]),
                json!([25, 1234, true, true, ["a1", "b2", null]]),
            ),
            (json!(["restart"]), json!([])),
            (
                json!(["open", "connect", "original", "read", "reader", 0, false]),
                json!(["open", [], true]),
            ),
            (
                json!([
                    "open",
                    "tx",
                    "read",
                    ["get", "01"],
                    ["get", "02"],
                    ["get", "03"]
                ]),
                json!(["a1", "b2", null]),
            ),
            (json!(["open", "disconnect", "read"]), json!([])),
        ],
    );
}

#[test]
fn missing_paths_and_temporary_startup_do_not_run_owner_remediation() {
    open_case(
        "OPEN03",
        vec![
            (
                json!(["open", "files", "missing-copy"]),
                json!([false, false, false]),
            ),
            (
                json!(["open", "connect", "missing-copy", "copy", "copy", 0, true]),
                json!(["error", [], null]),
            ),
            (
                json!(["open", "files", "missing-copy"]),
                json!([true, false, false]),
            ),
            (
                json!(["open", "files", "missing-read"]),
                json!([false, false, false]),
            ),
            (
                json!(["open", "connect", "missing-read", "read", "reader", 0, true]),
                json!(["error", [], null]),
            ),
            (
                json!(["open", "files", "missing-read"]),
                json!([true, true, false]),
            ),
            (
                json!(["open", "seed", "missing-read", null, [["01", "aa"]]]),
                json!([]),
            ),
            (
                json!(["open", "inspect", "missing-read", ["01"]]),
                json!([null, 1234, false, false, ["aa"]]),
            ),
            (
                json!([
                    "open",
                    "connect",
                    "missing-read",
                    "owner",
                    "owner",
                    0,
                    false
                ]),
                json!(["open", [], false]),
            ),
            (
                json!([
                    "open",
                    "tx",
                    "owner",
                    ["pending", 1, 100],
                    ["pending", 2, 101],
                    ["get", "01"]
                ]),
                json!(["aa"]),
            ),
            (json!(["open", "disconnect", "owner"]), json!([])),
            (
                json!([
                    "open",
                    "connect",
                    "missing-read",
                    "temp",
                    "temporary",
                    700,
                    true
                ]),
                json!(["open", [], false]),
            ),
            (
                json!([
                    "open",
                    "tx",
                    "temp",
                    ["message", 1],
                    ["message", 2],
                    ["put", "02", "bb"]
                ]),
                json!([[100, true, true, false], [101, true, true, false]]),
            ),
            (json!(["open", "disconnect", "temp"]), json!([])),
            (
                json!([
                    "open",
                    "connect",
                    "missing-read",
                    "read",
                    "reader",
                    700,
                    true
                ]),
                json!(["open", [], false]),
            ),
            (
                json!(["open", "tx", "read", ["message", 1], ["get", "02"]]),
                json!([[100, true, true, false], "bb"]),
            ),
            (json!(["open", "disconnect", "read"]), json!([])),
            (
                json!([
                    "open",
                    "connect",
                    "missing-read",
                    "owner",
                    "owner",
                    700,
                    false
                ]),
                json!(["open", [], false]),
            ),
            (
                json!([
                    "open",
                    "tx",
                    "owner",
                    ["message", 1],
                    ["message", 2],
                    ["message", 3],
                    ["get", "02"]
                ]),
                json!([
                    [100, false, false, true],
                    [101, true, true, false],
                    null,
                    "bb"
                ]),
            ),
            (json!(["open", "disconnect", "owner"]), json!([])),
            (
                json!(["open", "inspect", "missing-read", ["01", "02"]]),
                json!([25, 1234, true, false, ["aa", "bb"]]),
            ),
        ],
    );
}

#[test]
fn owner_reports_conversion_progress_and_reopens_the_original_preference() {
    open_case(
        "OPEN-PLAIN",
        vec![
            (json!(["open", "plain", "plaintext"]), json!([])),
            (
                json!(["open", "connect", "plaintext", "first", "owner", 0, false]),
                json!(["open", [0], false]),
            ),
            (
                json!(["open", "tx", "first", ["get", "44"]]),
                json!(["00ff10"]),
            ),
            (json!(["open", "disconnect", "first"]), json!([])),
            (
                json!(["open", "connect", "plaintext", "second", "owner", 0, false]),
                json!(["open", [], false]),
            ),
            (
                json!(["open", "tx", "second", ["get", "44"]]),
                json!(["00ff10"]),
            ),
        ],
    );
}
