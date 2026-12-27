use super::*;

#[test]
fn story_top_replacement_replay_updates_only_matching_peers() {
    let mut rows = vec![];
    push(
        &mut rows,
        "IXC01",
        json!(["indexchecks", "story"]),
        json!([
            0,
            [true, true],
            [false, false, null, null, null, null],
            [
                true,
                true,
                [1, 1, true],
                [1, 1, false],
                [1, 1, true],
                [1, 1, false]
            ],
            [
                false,
                false,
                [1, 1, true],
                [1, 1, false],
                [1, 1, true],
                [1, 1, false]
            ],
            [true, true, [1, 1, true], null, [1, 1, true], null]
        ]),
        json!([]),
    );
    check(rows);
}

#[test]
fn direct_index_primitives_preserve_empty_ranges_and_skip_missing_rows() {
    let mut rows = vec![];
    push(
        &mut rows,
        "IXC02",
        json!(["indexchecks", "primitives"]),
        json!([
            [3, 6],
            [1, 2, 3, 4, 5, 6, 7, 8, 9, 10],
            [2, 3, 4],
            [1, 2, 3, 4, 5, 6, 7, 8, 9, 10],
            3,
            0,
            0,
            false
        ]),
        json!([]),
    );
    check(rows);
}

#[test]
fn index_views_handle_orphan_rows_and_a_timestamp_collision() {
    let mut rows = vec![];
    push(
        &mut rows,
        "IXC03",
        json!(["indexchecks", "rows"]),
        json!([
            [16],
            2,
            null,
            true,
            true,
            [200],
            true,
            [50, 100],
            true,
            [100]
        ]),
        json!([]),
    );
    check(rows);
}
