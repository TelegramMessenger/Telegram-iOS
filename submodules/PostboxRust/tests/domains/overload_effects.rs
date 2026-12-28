use super::*;

fn exercise(id: &str, steps: Vec<(Value, Value, Value)>) {
    let mut rows = vec![];
    for (op, reads, events) in steps {
        push(&mut rows, id, op, reads, events);
    }
    export_rows(&rows);
    let want = expected(&rows);
    for exe in backend_paths() {
        let dir = tempfile::tempdir().unwrap();
        fs::create_dir(dir.path().join("db")).unwrap();
        let mut offset = 0;
        for batch in
            rows.split_inclusive(|r| matches!(r["op"][0].as_str(), Some("restart" | "interrupt")))
        {
            let replies = run_batch(&exe, dir.path(), batch);
            let count = batch.len() - usize::from(batch.last().unwrap()["op"][0] == "interrupt");
            let expected = &want[offset..offset + count];
            compare(expected, &replies).unwrap();
            for (index, reply) in replies.iter().enumerate() {
                let step = reply["step"].as_u64().unwrap();
                let change = match (id, step) {
                    ("OP-FILTER", 3 | 4) => Some(("/reads/1/0/2", Value::Null)),
                    ("OP-PREF", 3) => Some(("/events/0/1000", json!("dead"))),
                    ("OP-PREF", 6) => Some(("/events/0/1000", json!(""))),
                    ("OP-DDL", 9) => Some(("/reads/0", json!([]))),
                    ("OP-COPY", 4) => Some(("/reads/1", json!(true))),
                    ("OP-SIGNED", 4) => Some(("/reads/0", json!([]))),
                    ("OP-ENTRY", 5) => Some(("/reads/0", Value::Null)),
                    ("OP-NOTICE", 5) => Some(("/reads/0/0002aa", Value::Null)),
                    _ => None,
                };
                if let Some((path, replacement)) = change {
                    let mut wrong = reply.clone();
                    *wrong.pointer_mut(path).unwrap() = replacement;
                    if id == "OP-FILTER" {
                        wrong["reads"][1][0].as_array_mut().unwrap().pop();
                        wrong["reads"][1][1].as_array_mut().unwrap().pop();
                    }
                    assert!(compare(&expected[index..=index], &[wrong]).is_err());
                }
                for field in ["reads", "events"] {
                    let mut wrong = reply.clone();
                    let items = wrong[field].as_array_mut().unwrap();
                    if items.is_empty() {
                        items.push(json!("unexpected"));
                    } else {
                        items.pop();
                    }
                    assert!(compare(&expected[index..=index], &[wrong]).is_err());
                }
            }
            offset += batch.len();
        }
        assert_eq!(offset, rows.len());
    }
}

fn step(op: Value, reads: Value) -> (Value, Value, Value) {
    (op, reads, json!([]))
}

fn restart() -> (Value, Value, Value) {
    step(json!(["restart"]), json!([]))
}

#[test]
fn preference_crashes_preserve_prefix_neighbors_and_replay_silence() {
    exercise(
        "OP-PREF",
        vec![
            step(
                json!([
                    "tx",
                    ["put", "10", "aa"],
                    ["put", "1000", ""],
                    ["put", "1001", "bb"]
                ]),
                json!([]),
            ),
            step(json!(["interrupt", "1000", "dead"]), json!([])),
            (
                json!(["watch", "10", "1000", "1001"]),
                json!([]),
                json!([{"10":"aa","1000":"","1001":"bb"}]),
            ),
            step(
                json!(["tx", ["get", "1000"], ["replace", "1000", ""], ["scan"]]),
                json!(["", "", ["aa", "", "bb"]]),
            ),
            step(
                json!(["interrupt", "1000", "00ff", "afterCommit"]),
                json!([]),
            ),
            (
                json!(["watch", "10", "1000", "1001"]),
                json!([]),
                json!([{"10":"aa","1000":"00ff","1001":"bb"}]),
            ),
            step(
                json!(["tx", ["replace", "1000", "00ff"], ["get", "1000"]]),
                json!(["00ff", "00ff"]),
            ),
            (
                json!([
                    "tx",
                    ["delete", "1000"],
                    ["delete", "1000"],
                    ["get", "1000"],
                    ["scan"]
                ]),
                json!([null, ["aa", "00ff", "bb"]]),
                json!([{"10":"aa","1001":"bb"}]),
            ),
            restart(),
            step(
                json!([
                    "tx",
                    ["get", "10"],
                    ["get", "1000"],
                    ["get", "1001"],
                    ["scan"]
                ]),
                json!(["aa", null, "bb", ["aa", "bb"]]),
            ),
        ],
    );
}

#[test]
fn rollback_discards_copies_and_range_deletes_in_both_tables() {
    exercise(
        "OP-COPY",
        vec![
            step(
                json!([
                    "storage",
                    "binary",
                    ["begin"],
                    ["set", "01", "aa"],
                    ["set", "0100", ""],
                    ["set", "02", "bb"],
                    ["copy", "01", "compact", "01"],
                    ["commit"]
                ]),
                json!([]),
            ),
            step(
                json!([
                    "storage",
                    "binary",
                    ["begin"],
                    ["copy", "0100", "compact", "0100"],
                    ["copy", "02", "compact", "02"],
                    ["removeRange", "02", "0100"],
                    ["scan", 0]
                ]),
                json!([[["01", "aa"]]]),
            ),
            restart(),
            step(
                json!([
                    "storage",
                    "compact",
                    ["scan", 0],
                    ["exists", "0100"],
                    ["get", "02"]
                ]),
                json!([[["01", "aa"]], false, null]),
            ),
            step(
                json!([
                    "storage",
                    "binary",
                    ["scan", 0],
                    ["begin"],
                    ["copy", "ff", "compact", "01"],
                    ["copy", "0100", "compact", "0100"],
                    ["copy", "02", "compact", "02"],
                    ["removeRange", "0100", "02"],
                    ["commit"],
                    ["checkpoint"]
                ]),
                json!([[["01", "aa"], ["0100", ""], ["02", "bb"]]]),
            ),
            restart(),
            step(
                json!([
                    "storage",
                    "compact",
                    ["scan", 0],
                    ["get", "0100"],
                    ["exists", "02"]
                ]),
                json!([[["01", "aa"], ["0100", ""], ["02", "bb"]], "", true]),
            ),
            step(
                json!(["storage", "binary", ["scan", 0], ["count"]]),
                json!([[["01", "aa"]], 1]),
            ),
        ],
    );
}

#[test]
fn signed_extremes_survive_uncommitted_clear_and_singleton_removal() {
    let min = i64::MIN.to_string();
    let max = i64::MAX.to_string();
    let keys = json!([min, "-1", "0", max]);
    exercise(
        "OP-SIGNED",
        vec![
            step(
                json!([
                    "storage",
                    "int64",
                    ["begin"],
                    ["set", max, "ff"],
                    ["set", min, ""],
                    ["set", "-1", "ab"],
                    ["set", "0", "00"],
                    ["setOrIgnore", min, "ff"],
                    ["scanKeys", 0],
                    ["get", min],
                    ["commit"]
                ]),
                json!([keys, ""]),
            ),
            step(
                json!([
                    "storage",
                    "int64",
                    ["begin"],
                    ["clear"],
                    ["count"],
                    ["scanKeys", 0]
                ]),
                json!([0, []]),
            ),
            restart(),
            step(
                json!([
                    "storage",
                    "int64",
                    ["scanKeys", 0],
                    ["begin"],
                    ["removeRange", min, min],
                    ["remove", max, true],
                    ["remove", max, false],
                    ["commit"]
                ]),
                json!([keys]),
            ),
            restart(),
            step(
                json!([
                    "storage",
                    "int64",
                    ["scan", 0],
                    ["exists", min],
                    ["get", max],
                    ["count"]
                ]),
                json!([[["-1", "ab"], ["0", "00"]], false, null, 2]),
            ),
        ],
    );
}

#[test]
fn transaction_and_direct_database_entries_replace_empty_values_across_reopens() {
    exercise(
        "OP-ENTRY",
        vec![
            step(
                json!([
                    "states",
                    "tx",
                    ["setKeychain", "entry", ""],
                    ["setKeychain", "entry.1", "ab"],
                    ["keychain", "entry"],
                    ["setKeychain", "entry", "00"],
                    ["keychain", "entry"]
                ]),
                json!(["", "00"]),
            ),
            step(json!(["states", "getKeychain", "entry"]), json!(["00"])),
            step(json!(["states", "setKeychain", "entry", ""]), json!([])),
            restart(),
            step(
                json!([
                    "states",
                    "tx",
                    ["keychain", "entry"],
                    ["keychain", "entry.1"]
                ]),
                json!(["", "ab"]),
            ),
            step(json!(["states", "removeKeychain", "entry"]), json!([])),
            step(json!(["states", "removeKeychain", "entry"]), json!([])),
            restart(),
            step(json!(["states", "getKeychain", "entry"]), json!([null])),
            step(
                json!([
                    "states",
                    "tx",
                    ["keychain", "entry"],
                    ["keychain", "entry.1"]
                ]),
                json!([null, "ab"]),
            ),
        ],
    );
}

#[test]
fn pending_notice_removal_and_reinsertion_preserve_other_namespaces() {
    exercise(
        "OP-NOTICE",
        vec![
            step(
                json!([
                    "states",
                    "tx",
                    ["setNotice", "0001", "aa", "11"],
                    ["setNotice", "0002", "aa", "22"],
                    ["setNotice", "0001", "aa", null],
                    ["notice", "0001", "aa"],
                    ["setNotice", "0001", "aa", ""],
                    ["notice", "0001", "aa"]
                ]),
                json!([null, ""]),
            ),
            restart(),
            step(
                json!([
                    "states",
                    "tx",
                    ["allNotices"],
                    ["setNotice", "0001", "aa", null],
                    ["setNotice", "0001", "aa", null],
                    ["notice", "0001", "aa"],
                    ["notice", "0002", "aa"]
                ]),
                json!([{"0001aa":"","0002aa":"22"},null,"22"]),
            ),
            restart(),
            step(
                json!([
                    "states",
                    "tx",
                    ["allNotices"],
                    ["notice", "0001", "aa"],
                    ["notice", "0002", "aa"]
                ]),
                json!([{"0002aa":"22"},null,"22"]),
            ),
        ],
    );
}

#[test]
fn mixed_first_page_distinguishes_key_and_value_filter_limits() {
    exercise(
        "OP-FILTER",
        vec![
            step(
                json!([
                    "storage",
                    "binary",
                    ["begin"],
                    ["set", "01", "a1"],
                    ["set", "02", "a2"],
                    ["set", "03", "a3"],
                    ["set", "04", "a4"],
                    ["set", "05", "a5"],
                    ["commit"]
                ]),
                json!([]),
            ),
            restart(),
            step(
                json!([
                    "storage",
                    "binary",
                    ["filteredRange", "00", "06", 2, ["01"], null],
                    ["filteredRangeKeys", "00", "06", 2, ["01"], null]
                ]),
                json!([
                    [[["02", "a2"], ["03", "a3"]], ["01", "02", "03"]],
                    [["02", "03", "04"], ["01", "02", "03", "04"]]
                ]),
            ),
            step(
                json!([
                    "storage",
                    "binary",
                    ["filteredRange", "06", "00", 2, ["05"], null],
                    ["filteredRangeKeys", "06", "00", 2, ["05"], null],
                    ["filteredRangeKeys", "06", "00", 2, ["05"], "03"]
                ]),
                json!([
                    [[["04", "a4"], ["03", "a3"]], ["05", "04", "03"]],
                    [["04", "03", "02"], ["05", "04", "03", "02"]],
                    [["04"], ["05", "04", "03"]]
                ]),
            ),
            step(
                json!([
                    "storage",
                    "binary",
                    ["countRange", "01", "05"],
                    ["countRange", "05", "01"],
                    ["countRange", "03", "03"],
                    ["rangeKeys", "05", "01", 2, 0],
                    ["range", "05", "01", 2, 0],
                    ["scanKeys", 2]
                ]),
                json!([
                    3,
                    0,
                    0,
                    ["04", "03"],
                    [["04", "a4"], ["03", "a3"]],
                    ["01", "02"]
                ]),
            ),
        ],
    );
}

#[test]
fn table_rename_and_drop_rollback_survive_reopen_before_committed_reuse() {
    exercise(
        "OP-DDL",
        vec![
            step(
                json!([
                    "storage",
                    "binary",
                    ["begin"],
                    ["set", "01", "a1"],
                    ["set", "0100", ""],
                    ["commit"]
                ]),
                json!([]),
            ),
            step(
                json!([
                    "storage",
                    "binary",
                    ["begin"],
                    ["rename", "spare"],
                    ["scanKeys", 0]
                ]),
                json!([[]]),
            ),
            restart(),
            step(
                json!(["storage", "spare", ["exists", "01"], ["scan", 0]]),
                json!([false, []]),
            ),
            step(
                json!([
                    "storage",
                    "binary",
                    ["scan", 0],
                    ["begin"],
                    ["rename", "spare"],
                    ["commit"]
                ]),
                json!([[["01", "a1"], ["0100", ""]]]),
            ),
            restart(),
            step(
                json!([
                    "storage",
                    "spare",
                    ["scan", 0],
                    ["begin"],
                    ["removeTable"],
                    ["exists", "01"]
                ]),
                json!([[["01", "a1"], ["0100", ""]], false]),
            ),
            restart(),
            step(
                json!([
                    "storage",
                    "spare",
                    ["scan", 0],
                    ["begin"],
                    ["removeTable"],
                    ["set", "ff", "beef"],
                    ["commit"]
                ]),
                json!([[["01", "a1"], ["0100", ""]]]),
            ),
            restart(),
            step(
                json!(["storage", "spare", ["scan", 0], ["exists", "01"]]),
                json!([[["ff", "beef"]], false]),
            ),
        ],
    );
}

#[test]
fn early_enumeration_stop_and_nil_updates_preserve_callback_order_and_silence() {
    exercise(
        "OP-STOP",
        vec![
            step(
                json!(["tx", ["scan", "1"], ["replace", "11"], ["get", "11"]]),
                json!([[], null, null]),
            ),
            step(
                json!([
                    "tx",
                    ["put", "ff", "03"],
                    ["put", "1100", ""],
                    ["put", "11", "01"],
                    ["put", "12", "02"]
                ]),
                json!([]),
            ),
            (
                json!(["watch", "11", "1100", "12"]),
                json!([]),
                json!([{"11":"01","1100":"","12":"02"}]),
            ),
            (
                json!([
                    "tx",
                    ["scan", "1"],
                    ["scan", "2"],
                    ["replace", "1100"],
                    ["get", "1100"],
                    ["replace", "1100"],
                    ["scan", "3"],
                    ["scan"]
                ]),
                json!([
                    ["01"],
                    ["01", ""],
                    "",
                    null,
                    null,
                    ["01", "", "02"],
                    ["01", "", "02", "03"]
                ]),
                json!([{"11":"01","12":"02"}]),
            ),
            step(
                json!(["tx", ["replace", "1100"], ["scan", "2"], ["scan", "8"]]),
                json!([null, ["01", "02"], ["01", "02", "03"]]),
            ),
            restart(),
            step(
                json!([
                    "tx",
                    ["get", "1100"],
                    ["scan", "1"],
                    ["scan", "3"],
                    ["scan"]
                ]),
                json!([null, ["01"], ["01", "02", "03"], ["01", "02", "03"]]),
            ),
        ],
    );
}

#[test]
fn signed_callbacks_distinguish_missing_tables_stops_and_mixed_pages() {
    let min = i64::MIN.to_string();
    let max = i64::MAX.to_string();
    let all = json!([
        ["-2", "a1"],
        ["-1", "a2"],
        ["0", "a3"],
        ["1", "a4"],
        ["2", "a5"]
    ]);
    exercise(
        "OP-CALLBACK",
        vec![
            step(
                json!([
                    "storage",
                    "int64",
                    ["scan", 0],
                    ["scanKeys", 0],
                    ["range", min, max, -1, 0],
                    ["rangeKeys", max, min, -1, 0],
                    ["filteredRange", min, max, -1, [], null],
                    ["filteredRangeKeys", max, min, 2, [], null]
                ]),
                json!([[], [], [], [], [[], []], [[], []]]),
            ),
            step(
                json!([
                    "storage",
                    "int64",
                    ["begin"],
                    ["set", "2", "a5"],
                    ["set", "-2", "a1"],
                    ["set", "0", "a3"],
                    ["set", "1", "a4"],
                    ["set", "-1", "a2"],
                    ["commit"]
                ]),
                json!([]),
            ),
            restart(),
            step(
                json!([
                    "storage",
                    "int64",
                    ["scan", 1],
                    ["scan", 0],
                    ["scanKeys", 2],
                    ["scanKeys", 0],
                    ["range", min, max, -1, 1],
                    ["range", min, max, -1, 0],
                    ["rangeKeys", max, min, -1, 1],
                    ["rangeKeys", max, min, -1, 0]
                ]),
                json!([
                    [["-2", "a1"]],
                    all,
                    ["-2", "-1"],
                    ["-2", "-1", "0", "1", "2"],
                    [["-2", "a1"]],
                    all,
                    ["2"],
                    ["2", "1", "0", "-1", "-2"]
                ]),
            ),
            step(
                json!([
                    "storage",
                    "int64",
                    ["filteredRange", min, max, 2, ["-2"], null],
                    ["filteredRangeKeys", min, max, 2, ["-2"], null],
                    ["filteredRange", max, min, -1, ["1"], "-1"],
                    ["filteredRangeKeys", max, min, -1, ["1"], "-1"]
                ]),
                json!([
                    [[["-1", "a2"], ["0", "a3"]], ["-2", "-1", "0"]],
                    [["-1", "0", "1"], ["-2", "-1", "0", "1"]],
                    [[["2", "a5"], ["0", "a3"]], ["2", "1", "0", "-1"]],
                    [["2", "0"], ["2", "1", "0", "-1"]]
                ]),
            ),
        ],
    );
}
