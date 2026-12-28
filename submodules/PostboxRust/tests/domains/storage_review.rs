use super::*;

#[test]
fn closing_value_box_rolls_back_rows_and_table_rename_together() {
    let case = "STORE-REVIEW-ROLLBACK";
    let mut rows = Vec::new();
    push(
        &mut rows,
        case,
        json!([
            "storage",
            "compact",
            ["begin"],
            ["set", "31", "00ff"],
            ["set", "3100", ""],
            ["commit"],
            ["begin"],
            ["set", "31", "ff00"],
            ["remove", "3100", false],
            ["set", "32", "aa"],
            ["copy", "31", "binary", "a1"],
            ["scan", 0],
            ["rename", "spare"],
            ["scanKeys", 0]
        ]),
        json!([[["31", "ff00"], ["32", "aa"]], []]),
        json!([]),
    );
    push(&mut rows, case, json!(["restart"]), json!([]), json!([]));
    push(
        &mut rows,
        case,
        json!(["storage", "spare", ["count"], ["get", "31"]]),
        json!([0, null]),
        json!([]),
    );
    push(
        &mut rows,
        case,
        json!(["storage", "binary", ["count"], ["get", "a1"]]),
        json!([0, null]),
        json!([]),
    );
    push(
        &mut rows,
        case,
        json!([
            "storage",
            "compact",
            ["scan", 0],
            ["get", "32"],
            ["begin"],
            ["set", "33", "80"],
            ["commit"]
        ]),
        json!([[["31", "00ff"], ["3100", ""]], null]),
        json!([]),
    );
    push(&mut rows, case, json!(["restart"]), json!([]), json!([]));
    push(
        &mut rows,
        case,
        json!(["storage", "compact", ["scan", 0]]),
        json!([[["31", "00ff"], ["3100", ""], ["33", "80"]]]),
        json!([]),
    );
    check(rows);
}

#[test]
fn conflicting_value_box_copy_preserves_destination_and_allows_later_copies() {
    let case = "STORE-REVIEW-COPY";
    let mut rows = Vec::new();
    push(
        &mut rows,
        case,
        json!([
            "storage",
            "compact",
            ["begin"],
            ["set", "91", "de00ad"],
            ["commit"]
        ]),
        json!([]),
        json!([]),
    );
    push(
        &mut rows,
        case,
        json!([
            "storage",
            "int64",
            ["begin"],
            ["set", "-9", "80ff"],
            ["set", "9", ""],
            ["copy", "-9", "compact", "91"],
            ["copy", "404", "compact", "92"],
            ["copy", "9", "compact", "93"],
            ["copy", "-9", "compact", "94"],
            ["commit"],
            ["scan", 0]
        ]),
        json!([[["-9", "80ff"], ["9", ""]]]),
        json!([]),
    );
    push(&mut rows, case, json!(["restart"]), json!([]), json!([]));
    push(
        &mut rows,
        case,
        json!(["storage", "compact", ["scan", 0], ["exists", "92"]]),
        json!([[["91", "de00ad"], ["93", ""], ["94", "80ff"]], false]),
        json!([]),
    );
    check(rows);
}

#[test]
fn interrupted_preference_insertion_stays_absent_from_fresh_observer() {
    let case = "STORE-REVIEW-INTERRUPT-INSERT";
    let mut rows = Vec::new();
    push(
        &mut rows,
        case,
        json!(["tx", ["put", "77", ""], ["put", "7700", "00ff"]]),
        json!([]),
        json!([]),
    );
    push(
        &mut rows,
        case,
        json!(["interrupt", "7701", "ab00"]),
        json!([]),
        json!([]),
    );
    push(
        &mut rows,
        case,
        json!(["watch", "77", "7700", "7701"]),
        json!([]),
        json!([{"77": "", "7700": "00ff"}]),
    );
    push(
        &mut rows,
        case,
        json!([
            "tx",
            ["get", "7701"],
            ["put", "7701", "cafe"],
            ["get", "7701"]
        ]),
        json!([null, "cafe"]),
        json!([{"77": "", "7700": "00ff", "7701": "cafe"}]),
    );
    push(&mut rows, case, json!(["restart"]), json!([]), json!([]));
    push(
        &mut rows,
        case,
        json!(["tx", ["get", "77"], ["get", "7700"], ["get", "7701"]]),
        json!(["", "00ff", "cafe"]),
        json!([]),
    );

    export_rows(&rows);
    let want = expected(&rows);
    for exe in backend_paths() {
        let dir = tempfile::tempdir().unwrap();
        fs::create_dir(dir.path().join("db")).unwrap();
        for (requests, replies) in [
            (&rows[..2], &want[..1]),
            (&rows[2..5], &want[2..5]),
            (&rows[5..], &want[5..]),
        ] {
            compare(replies, &run_batch(&exe, dir.path(), requests))
                .unwrap_or_else(|error| panic!("{exe}: {error}"));
        }
    }
}

#[test]
fn damaged_schema_page_is_preserved_by_read_only_open_and_standalone_migration() {
    let case = "STORE-REVIEW-SCHEMA-DAMAGE";
    let store = "schema-damage";
    let credentials = json!([91, null, true]);
    let original_rows = json!([["08", "00ff"], ["0800", ""]]);
    let repaired_rows = json!([["08", "00ff"], ["0800", ""], ["09", "8000"]]);
    let mut rows = Vec::new();
    push(
        &mut rows,
        case,
        json!([
            "recovery",
            store,
            ["open", null, "owner", null, null, original_rows],
            ["state", credentials]
        ]),
        json!([[true, [], [], original_rows], ["plaintext"]]),
        json!([]),
    );
    push(&mut rows, case, json!(["restart"]), json!([]), json!([]));
    push(
        &mut rows,
        case,
        json!([
            "recovery",
            store,
            ["state", credentials],
            ["open", null, "reader", null, null, []],
            ["migrate", credentials],
            ["exportExists"]
        ]),
        json!([["unreadable"], [false, [], [], []], ["unreadable"], false]),
        json!([]),
    );
    push(&mut rows, case, json!(["restart"]), json!([]), json!([]));
    push(
        &mut rows,
        case,
        json!([
            "recovery",
            store,
            ["state", credentials],
            ["open", null, "reader", null, null, []],
            ["open", null, "owner", null, null, [["09", "8000"]]]
        ]),
        json!([
            ["plaintext"],
            [true, [], [], original_rows],
            [true, [], [], repaired_rows]
        ]),
        json!([]),
    );
    push(&mut rows, case, json!(["restart"]), json!([]), json!([]));
    push(
        &mut rows,
        case,
        json!(["recovery", store, ["open", null, "reader", null, null, []]]),
        json!([[true, [], [], repaired_rows]]),
        json!([]),
    );

    export_rows(&rows);
    let want = expected(&rows);
    for exe in backend_paths() {
        let dir = tempfile::tempdir().unwrap();
        fs::create_dir(dir.path().join("db")).unwrap();
        let database = dir.path().join("db/recovery").join(store).join("db_sqlite");
        let mut offset = 0;
        let mut original = Vec::new();
        let mut damaged = Vec::new();
        for (phase, batch) in rows
            .split_inclusive(|row| row["op"][0] == "restart")
            .enumerate()
        {
            let end = offset + batch.len();
            compare(&want[offset..end], &run_batch(&exe, dir.path(), batch))
                .unwrap_or_else(|error| panic!("{exe}: {error}"));
            offset = end;
            match phase {
                0 => {
                    original = fs::read(&database).unwrap();
                    assert_eq!(original.get(..16), Some(&b"SQLite format 3\0"[..]));
                    let schema_page_type_offset = 100;
                    assert!(matches!(original[schema_page_type_offset], 0x05 | 0x0d));
                    damaged = original.clone();
                    damaged[schema_page_type_offset] = 0;
                    fs::write(&database, &damaged).unwrap();
                }
                1 => {
                    assert!(
                        fs::read(&database).unwrap() == damaged,
                        "{exe} changed the damaged database"
                    );
                    fs::write(&database, &original).unwrap();
                }
                _ => {}
            }
        }
    }
}
