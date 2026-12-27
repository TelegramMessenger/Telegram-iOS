use super::*;

fn txextra_case(id: &str, steps: Vec<(Value, Value)>) {
    let mut rows = Vec::new();
    for (op, reads) in steps {
        push(&mut rows, id, op, reads, json!([]));
    }
    check(rows);
}

#[test]
fn hole_addition_marks_scope_overlap_and_retained_watermark() {
    let channel = "12884901930";
    let other = "12884901931";
    txextra_case(
        "TXE01",
        vec![
            (
                json!([
                    "txextra",
                    ["hole-mark"],
                    ["hole-since", channel, 0, 10, 20, "0"],
                    ["add-hole", channel, 0, 10, 20, 1, null],
                    ["add-hole", channel, 0, 10, 20, 1, 77],
                    ["hole-mark"],
                    ["hole-since", channel, 0, 20, 20, "1"],
                    ["hole-since", channel, 0, 21, 25, "0"],
                    ["hole-since", other, 0, 10, 20, "0"],
                    ["hole-since", channel, 1, 10, 20, "0"],
                    ["hole-since", channel, 0, 10, 20, "2"]
                ]),
                json!(["0", false, "2", true, false, false, false, false]),
            ),
            (
                json!([
                    "txextra",
                    ["reset-custom"],
                    ["hole-mark"],
                    ["hole-since", other, 7, 1, 5, "2"],
                    ["hole-since", channel, 0, 10, 20, "3"]
                ]),
                json!(["3", true, false]),
            ),
            (
                json!([
                    "txextra",
                    ["add-hole", channel, 0, 10, 20, 1022, null],
                    ["hole-mark"],
                    ["hole-since", other, 5, 100, 100, "512"],
                    ["hole-since", other, 5, 100, 100, "513"],
                    ["hole-since", channel, 0, 20, 20, "1024"],
                    ["hole-since", channel, 0, 20, 20, "1025"]
                ]),
                json!(["1025", true, false, true, false]),
            ),
            (json!(["restart"]), json!([])),
            (
                json!([
                    "txextra",
                    ["hole-mark"],
                    ["hole-since", channel, 0, 10, 20, "0"]
                ]),
                json!(["0", false]),
            ),
        ],
    );
}

#[test]
fn pending_inclusion_changes_overlay_persisted_pins_before_commit() {
    txextra_case(
        "TXE02",
        vec![
            (
                json!([
                    "txextra",
                    ["peers", "42", "43", "44"],
                    ["put", "42", 0, 1, 101, null],
                    ["put", "43", 0, 1, 102, null],
                    ["put", "44", 0, 1, 103, null],
                    ["inclusion", "42", 0, 0],
                    ["inclusion", "43", 0, 1],
                    ["inclusion", "44", 0, null],
                    ["pins", 0],
                    ["pins", 1]
                ]),
                json!([["42", "43"], []]),
            ),
            (
                json!([
                    "txextra",
                    ["pins", 0],
                    ["get-inclusion", "43"],
                    ["inclusion", "42", 1, 0],
                    ["inclusion", "43", null, null],
                    ["inclusion", "44", 0, 2],
                    ["get-inclusion", "42"],
                    ["get-inclusion", "43"],
                    ["get-inclusion", "44"],
                    ["pins", 0],
                    ["pins", 1]
                ]),
                json!([["42", "43"], [0, 1], [1, 0], null, [0, 2], ["44"], ["42"]]),
            ),
            (
                json!([
                    "txextra",
                    ["pins", 0],
                    ["pins", 1],
                    ["inclusion", "44", 0, null],
                    ["pins", 0],
                    ["pins", 1]
                ]),
                json!([["44"], ["42"], [], ["42"]]),
            ),
            (json!(["restart"]), json!([])),
            (
                json!(["txextra", ["pins", 0], ["pins", 1], ["get-inclusion", "44"]]),
                json!([[], ["42"], [0, null]]),
            ),
        ],
    );
}

#[test]
fn thread_count_uses_closest_stored_boundary_and_keeps_namespace_scope() {
    txextra_case(
        "TXE03",
        vec![
            (
                json!([
                    "txextra",
                    ["top", "42"],
                    ["put", "42", 0, 1, 101, 7],
                    ["put", "42", 0, 3, 103, 7],
                    ["put", "42", 0, 4, 104, 8],
                    ["put", "42", 0, 5, 105, 7],
                    ["put", "42", 1, 8, 108, 7],
                    ["set-thread", "42", 7, "01"],
                    ["set-thread", "42", 8, "02"],
                    ["thread-count", "42", 0, 7, null, 5, 105],
                    ["thread-count", "42", 0, 7, 2, 5, 105],
                    ["thread-count", "42", 0, 7, 3, 5, 105],
                    ["thread-count", "42", 0, 8, 2, 5, 105],
                    ["thread-count", "43", 0, 7, 2, 5, 105],
                    ["top", "42"],
                    ["stored", "42", 0, 108],
                    ["stored", "42", 1, 108],
                    ["stored", "42", 0, 103]
                ]),
                json!([null, null, 2, 1, 1, null, [0, 5, 105], null, 8, 3]),
            ),
            (
                json!([
                    "txextra",
                    ["threads", "42"],
                    ["get-thread", "42", 7],
                    ["get-thread", "42", 9],
                    ["set-thread", "42", 7, null],
                    ["get-thread", "42", 7]
                ]),
                json!([[7, 8], "01", null, null]),
            ),
            (
                json!([
                    "txextra",
                    ["threads", "42"],
                    ["thread-count", "42", 0, 7, 2, 5, 105],
                    ["get-thread", "42", 8]
                ]),
                json!([[8], 2, "02"]),
            ),
        ],
    );
}

#[test]
fn explicit_incoming_count_respects_read_and_known_limits_without_insert() {
    txextra_case(
        "TXE04",
        vec![
            (
                json!([
                    "txextra",
                    ["unread", "42"],
                    ["count-incoming", "42", 0, 10],
                    ["unread", "42"],
                    ["read-reset", "42", 0, 4, 7, 2],
                    ["count-incoming", "42", 0, 4],
                    ["count-incoming", "42", 0, 7],
                    ["count-incoming", "42", 1, 20],
                    ["unread", "42"],
                    ["count-incoming", "42", 0, 8],
                    ["unread", "42"],
                    ["exists", "42", 0, 8]
                ]),
                json!([null, null, 2, 3, false]),
            ),
            (
                json!([
                    "txextra",
                    ["unread", "42"],
                    ["count-incoming", "42", 0, 9],
                    ["count-incoming", "43", 0, 9],
                    ["unread", "42"],
                    ["unread", "43"]
                ]),
                json!([3, 4, null]),
            ),
            (json!(["restart"]), json!([])),
            (
                json!(["txextra", ["unread", "42"], ["exists", "42", 0, 9]]),
                json!([4, false]),
            ),
        ],
    );
}

#[test]
fn edge_review_single_change_keeps_transaction_visible() {
    txextra_case(
        "TX-DELTA",
        vec![(
            json!([
                "txextra",
                ["empty-delta", "none"],
                ["empty-delta", "timestamp"],
                ["empty-delta", "unsent"],
                ["empty-delta", "local"],
                ["empty-delta", "summary"],
                ["empty-delta", "failed"],
                ["empty-delta", "subscriptions"],
                ["empty-delta", "none"]
            ]),
            json!([true, false, false, false, false, false, false, true]),
        )],
    );
}
