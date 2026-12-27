use super::*;
#[test]
fn state_view_publishes_final_write_of_each_transaction() {
    let mut rows = vec![];
    push(
        &mut rows,
        "B01",
        json!(["misc", "state", ["A", "B"], [], ["C"]]),
        json!([null, "B", "C"]),
        json!([]),
    );
    push(&mut rows, "B01", json!(["restart"]), json!([]), json!([]));
    push(
        &mut rows,
        "B01",
        json!(["misc", "state", ["D"]]),
        json!(["C", "D"]),
        json!([]),
    );
    check(rows)
}
#[test]
fn mapped_file_resize_preserves_prefix_and_clear_zeros() {
    let mut rows = vec![];
    for (n, s) in [(2, "ffaa"), (4, "ffaa1000"), (6, "ffaa10000000")] {
        push(
            &mut rows,
            "B02",
            json!(["misc", "mapped", "ffaa1000", n]),
            json!([4, n, s, "00".repeat(n)]),
            json!([]),
        );
    }
    check(rows)
}
#[test]
fn locations_and_set_membership() {
    let mut rows = vec![];
    push(
        &mut rows,
        "B03",
        json!(["misc", "set", [1, 7, 7, 0, -1], [1, 3, 7, 0, -1, 42]]),
        json!([true, false, true, true, true, false]),
        json!([]),
    );
    push(
        &mut rows,
        "B03",
        json!(["misc", "location", 72, 15]),
        json!([[72, null], [72, 15], [72, 15], [null, null]]),
        json!([]),
    );
    check(rows)
}

#[test]
fn presence_equality_and_stable_type_ids() {
    let mut rows = vec![];
    push(
        &mut rows,
        "B04",
        json!([
            "misc",
            "presence",
            [null, null],
            [null, 1],
            [1, null],
            [7, 7],
            [7, 8]
        ]),
        json!([true, false, false, true, false]),
        json!([]),
    );
    push(
        &mut rows,
        "B04",
        json!([
            "misc",
            "hash",
            "CodingProbeRecord",
            "CodingProbeValue",
            "CodingProbeEnvelope"
        ]),
        json!([
            [2028403628, 2028403628],
            [1892648283, 1892648283],
            [-24798809, -24798809]
        ]),
        json!([]),
    );
    check(rows)
}

#[test]
fn shared_resource_overwrite_and_restart() {
    let mut rows = vec![];
    push(
        &mut rows,
        "B05",
        json!(["misc", "shared", null, "010203", "ff"]),
        json!([null, "010203", "ff"]),
        json!([]),
    );
    push(&mut rows, "B05", json!(["restart"]), json!([]), json!([]));
    push(
        &mut rows,
        "B05",
        json!(["misc", "shared", null, ""]),
        json!(["ff", ""]),
        json!([]),
    );
    check(rows)
}

#[test]
fn deletion_view_ignores_reinsert_and_reports_real_removal() {
    let mut rows = vec![];
    push(
        &mut rows,
        "B06",
        json!([
            "misc",
            "deleted",
            [["add", 3, 100, "text", null, 0]],
            [["delete", [3]], ["add", 3, 102, "again", null, 0]],
            [["delete", [3]]],
            [["delete", [3]]]
        ]),
        json!([[], [3]]),
        json!([]),
    );
    check(rows)
}

#[test]
fn global_message_lookup_preserves_input_order_and_deletion_tombstones() {
    let mut rows = vec![];
    let a = (1_i64 << 32) + 123;
    let b = a + 1;
    push(
        &mut rows,
        "B07",
        json!([
            "messages",
            a,
            0,
            ["add", 7, 100, "a", null, 0],
            ["stored", [1, 7, 7, 9]]
        ]),
        json!([[7]]),
        json!([]),
    );
    push(
        &mut rows,
        "B07",
        json!([
            "messages",
            b,
            0,
            ["add", 8, 200, "b", null, 0],
            ["global", [8, 1, 7, 8]]
        ]),
        json!([[[b, 8], [a, 7], [b, 8]]]),
        json!([]),
    );
    push(&mut rows, "B07", json!(["restart"]), json!([]), json!([]));
    push(
        &mut rows,
        "B07",
        json!([
            "messages",
            a,
            0,
            ["global", [7, 8]],
            ["delete-global", [7, 99]],
            ["stored", [7]],
            ["global", [7, 8]],
            ["recent", 7],
            ["recent", 99]
        ]),
        json!([[[a, 7], [b, 8]], [], [[b, 8]], true, true]),
        json!([]),
    );
    push(
        &mut rows,
        "B07",
        json!([
            "messages",
            b,
            0,
            ["recent", 7],
            ["recent", 99],
            ["stored", [7, 8]]
        ]),
        json!([true, true, [8]]),
        json!([]),
    );
    push(&mut rows, "B07", json!(["restart"]), json!([]), json!([]));
    push(
        &mut rows,
        "B07",
        json!(["messages", a, 0, ["global", [7, 8]], ["recent", 99]]),
        json!([[[b, 8]], false]),
        json!([]),
    );
    check(rows)
}

#[test]
fn ipc_missing_parent_emits_one_error_without_creating_a_file() {
    let mut rows = vec![];
    push(
        &mut rows,
        "IPC01",
        json!(["misc", "missingIpcParent"]),
        json!([true, ["error"], false]),
        json!([]),
    );
    check(rows)
}
