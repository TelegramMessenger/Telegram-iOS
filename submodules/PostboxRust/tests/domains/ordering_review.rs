use super::*;

fn step(rows: &mut Vec<Value>, case: &str, op: Value, reads: Value) {
    push(rows, case, op, reads, json!([]));
}

#[test]
fn message_id_index_and_anchor_order_at_signed_boundaries() {
    let indices = [
        [19, 1, i32::MIN, 0],
        [17, 0, i32::MAX, i32::MIN],
        [19, 0, i32::MIN, 0],
        [17, 0, 0, 0],
        [17, 0, i32::MIN, 0],
        [17, 0, i32::MIN, i32::MAX],
        [17, 0, i32::MIN, 0],
        [17, 0, -1, 0],
    ];
    let id_order = |[peer, namespace, id]: [i32; 3]| (namespace, id, peer);
    let index_order =
        |[peer, namespace, id, timestamp]: [i32; 4]| (timestamp, id_order([peer, namespace, id]));
    let mut ids = indices.map(|[peer, namespace, id, _]| [peer, namespace, id]);
    ids.sort_by_key(|id| id_order(*id));
    let mut ordered_indices = indices;
    ordered_indices.sort_by_key(|index| index_order(*index));

    let mut rows = Vec::new();
    step(
        &mut rows,
        "ORDR01",
        json!(["groups", ["ordering", indices]]),
        json!([[ids, ordered_indices]]),
    );
    let matrix = indices.map(|lhs| {
        indices.map(|rhs| {
            let lhs = index_order(lhs);
            let rhs = index_order(rhs);
            [lhs < rhs, lhs == rhs, lhs < rhs, lhs <= rhs]
        })
    });
    step(
        &mut rows,
        "ORDR01",
        json!(["anchor", "compare", indices]),
        json!(matrix),
    );
    check(rows);
}

#[test]
fn global_tag_cursors_page_across_tied_messages_and_a_hole_after_reopen() {
    let case = "ORDR02";
    let older = [19, 1, 1, 24];
    let first = [17, 0, 9, 25];
    let hole = [17, 0, 9, 23];
    let pivot = [31, 0, 9, 25];
    let last = [17, 1, 1, 25];
    let newer = [18, 0, 1, 26];
    let other_tag = [16, 0, 9, 25];
    let message = |index| json!(["message", index]);
    let gap = json!(["hole", hole]);
    let records = [newer, pivot, older, last, first].map(|index| json!([index, null, 0, 1, 0, []]));
    let mut rows = Vec::new();
    step(
        &mut rows,
        case,
        json!([
            "taggaps",
            ["global-replace-hole", 1, null, hole],
            ["global-replace-hole", 2, null, null],
            ["put", records],
            ["put", [[other_tag, null, 0, 2, 0, []]]],
            ["global-get", 1, other_tag],
            ["global-get", 2, other_tag],
            ["global-window", 1, pivot, 3]
        ]),
        json!([
            null,
            message(other_tag),
            [
                [message(first), message(pivot), message(last)],
                message(older),
                message(newer)
            ]
        ]),
    );
    step(&mut rows, case, json!(["restart"]), json!([]));
    step(
        &mut rows,
        case,
        json!([
            "taggaps",
            ["global-earlier", 1, pivot, 2],
            ["global-earlier", 1, first, 2],
            ["global-later", 1, first, 2],
            ["global-later", 1, pivot, 2],
            ["global-replace-hole", 1, hole, null],
            ["delete", [pivot]],
            ["global-get", 1, hole],
            ["global-get", 1, pivot],
            ["global-earlier", 1, last, 2],
            ["global-later", 1, first, 2]
        ]),
        json!([
            [message(first), message(older)],
            [message(older), gap],
            [message(pivot), message(last)],
            [message(last), message(newer)],
            null,
            null,
            [message(first), message(older)],
            [message(last), message(newer)]
        ]),
    );
    check(rows);
}

#[test]
fn migration_22_rekeys_overlapping_history_and_tag_keys_without_overwriting_rows() {
    let peer = "000000000000002a";
    let legacy_first = "000000020000000100000007";
    let legacy_second = "000000010000000200000007";
    let legacy_negative_time = "ffffffff0000000100000009";
    let migrated_negative_time = "00000001ffffffff00000009";
    let tag = "00000004";
    let history = |suffix: &str| format!("{peer}{suffix}");
    let tagged = |suffix: &str| format!("{peer}{tag}{suffix}");

    let mut rows = Vec::new();
    step(
        &mut rows,
        "ORDR03",
        json!([
            "p3mig",
            "step",
            22,
            [
                [7, history(legacy_negative_time), "ff0009"],
                [7, history(legacy_first), "010007"],
                [7, history(legacy_second), "020007"],
                [12, tagged(legacy_second), "bb"],
                [12, tagged(legacy_negative_time), ""],
                [12, tagged(legacy_first), "aa"]
            ],
            [
                [7, "keys"],
                [12, "keys"],
                [7, history(legacy_second)],
                [7, history(legacy_first)],
                [7, history(migrated_negative_time)],
                [7, history(legacy_negative_time)],
                [12, tagged(legacy_second)],
                [12, tagged(legacy_first)],
                [12, tagged(migrated_negative_time)],
                [12, tagged(legacy_negative_time)],
                [99, "count"],
                [100, "count"]
            ]
        ]),
        json!([
            "inplace",
            22,
            23,
            1234,
            true,
            [0, -1667, 0, 1667, 3333, 5000, 6667, 10000],
            [
                history(legacy_second),
                history(migrated_negative_time),
                history(legacy_first)
            ],
            [
                tagged(legacy_second),
                tagged(migrated_negative_time),
                tagged(legacy_first)
            ],
            "010007",
            "020007",
            "ff0009",
            null,
            "aa",
            "bb",
            "",
            null,
            0,
            0
        ]),
    );
    check(rows);
}

#[test]
fn migration_22_progress_sampling_switches_at_200_combined_rows() {
    let mut rows = Vec::new();
    for tag_count in [98, 99] {
        let history_count = 101;
        let mut seeds = Vec::new();
        for id in (1..=history_count).rev() {
            let key = format!("000000000000002a0000006400000001{id:08x}");
            seeds.push(json!([7, key, "00"]));
        }
        for id in (1..=tag_count).rev() {
            let key = format!("000000000000002a000000040000006400000001{id:08x}");
            seeds.push(json!([12, key, ""]));
        }

        let mut progress = vec![0];
        if tag_count == 98 {
            progress.push(-50);
            progress.extend((0..=197).map(|index| (10_000 * index + 99) / 199));
        } else {
            progress.extend((0..=198).step_by(2).map(|index| 50 * index));
        }
        progress.push(10_000);

        step(
            &mut rows,
            "ORDR04",
            json!(["p3mig", "step", 22, seeds, [[7, "count"], [12, "count"]]]),
            json!([
                "inplace",
                22,
                23,
                1234,
                true,
                progress,
                history_count,
                tag_count
            ]),
        );
    }
    check(rows);
}
