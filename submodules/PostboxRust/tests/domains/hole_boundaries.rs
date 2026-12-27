use super::*;

const LAST_ID: i32 = i32::MAX - 1;

fn transaction(rows: &mut Vec<Value>, case: &str, actions: Value, reads: Value) {
    let mut operation = vec![json!("holes"), json!("tx")];
    operation.extend(actions.as_array().unwrap().iter().cloned());
    push(rows, case, json!(operation), reads, json!([]));
}

fn empty_history(case: &str, actions: Value, reads: Value) {
    let mut rows = vec![];
    let mut seeded = vec![json!(["close", 900, 0, null, [], 1, LAST_ID])];
    seeded.extend(actions.as_array().unwrap().iter().cloned());
    transaction(&mut rows, case, json!(seeded), reads);
    check(rows);
}

#[test]
fn hole_open_clips_a_range_crossing_the_first_valid_id() {
    empty_history(
        "HBND01",
        json!([
            ["open", 900, 0, null, [], -4, 2],
            ["list", 900, 0, null, [], 0, 5],
            ["contains", 900, 0, null, 0],
            ["contains", 900, 0, null, 1]
        ]),
        json!([[[1, 2]], {}, {".everywhere": [1, 2]}]),
    );
}

#[test]
fn hole_open_clips_a_range_crossing_the_last_valid_id() {
    empty_history(
        "HBND02",
        json!([
            ["open", 900, 0, null, [], LAST_ID - 2, i32::MAX],
            ["list", 900, 0, null, [], LAST_ID - 1, i32::MAX],
            ["contains", 900, 0, null, LAST_ID],
            ["contains", 900, 0, null, i32::MAX]
        ]),
        json!([
            [[LAST_ID - 1, LAST_ID]],
            {".everywhere": [LAST_ID - 2, LAST_ID]},
            {}
        ]),
    );
}

#[test]
fn invalid_singleton_hole_opens_leave_the_index_empty() {
    empty_history(
        "HBND03",
        json!([
            ["open", 900, 0, null, [], 0, 0],
            ["open", 900, 0, null, [], i32::MAX, i32::MAX],
            ["list", 900, 0, null, [], 0, i32::MAX]
        ]),
        json!([[]]),
    );
}

#[test]
fn singleton_hole_bridges_two_adjacent_ranges() {
    empty_history(
        "HBND04",
        json!([
            ["open", 900, 0, null, [], 8, 10],
            ["open", 900, 0, null, [], 3, 6],
            ["list", 900, 0, null, [], 1, 12],
            ["open", 900, 0, null, [], 7, 7],
            ["contains", 900, 0, null, 7],
            ["list", 900, 0, null, [], 1, 12]
        ]),
        json!([[[3, 6], [8, 10]], {".everywhere": [3, 10]}, [[3, 10]]]),
    );
}

#[test]
fn one_unholed_id_keeps_neighboring_holes_separate() {
    empty_history(
        "HBND05",
        json!([
            ["open", 900, 0, null, [], 6, 8],
            ["open", 900, 0, null, [], 2, 4],
            ["list", 900, 0, null, [], 4, 6],
            ["contains", 900, 0, null, 5]
        ]),
        json!([[[4, 4], [6, 6]], {}]),
    );
}

#[test]
fn duplicate_and_nested_additions_keep_the_original_endpoints() {
    empty_history(
        "HBND06",
        json!([
            ["open", 900, 0, null, [], 5, 15],
            ["open", 900, 0, null, [], 5, 15],
            ["open", 900, 0, null, [], 8, 12],
            ["contains", 900, 0, null, 5],
            ["contains", 900, 0, null, 15]
        ]),
        json!([{".everywhere": [5, 15]}, {".everywhere": [5, 15]}]),
    );
}

#[test]
fn enclosing_addition_replaces_multiple_stored_ranges() {
    empty_history(
        "HBND07",
        json!([
            ["open", 900, 0, null, [], 3, 5],
            ["open", 900, 0, null, [], 8, 10],
            ["open", 900, 0, null, [], 14, 16],
            ["open", 900, 0, null, [], 2, 17],
            ["contains", 900, 0, null, 4],
            ["contains", 900, 0, null, 12],
            ["list", 900, 0, null, [], 1, 20]
        ]),
        json!([{".everywhere": [2, 17]}, {".everywhere": [2, 17]}, [[2, 17]]]),
    );
}

#[test]
fn close_overlapping_the_left_endpoint_retains_the_suffix() {
    empty_history(
        "HBND08",
        json!([
            ["open", 900, 0, null, [], 5, 12],
            ["close", 900, 0, null, [], 2, 5],
            ["contains", 900, 0, null, 5],
            ["contains", 900, 0, null, 6],
            ["list", 900, 0, null, [], 1, 15]
        ]),
        json!([{}, {".everywhere": [6, 12]}, [[6, 12]]]),
    );
}

#[test]
fn close_overlapping_the_right_endpoint_retains_the_prefix() {
    empty_history(
        "HBND09",
        json!([
            ["open", 900, 0, null, [], 5, 12],
            ["close", 900, 0, null, [], 12, 15],
            ["contains", 900, 0, null, 11],
            ["contains", 900, 0, null, 12],
            ["list", 900, 0, null, [], 1, 15]
        ]),
        json!([{".everywhere": [5, 11]}, {}, [[5, 11]]]),
    );
}

#[test]
fn closing_the_middle_of_three_ids_leaves_two_singleton_holes() {
    empty_history(
        "HBND10",
        json!([
            ["open", 900, 0, null, [], 11, 13],
            ["close", 900, 0, null, [], 12, 12],
            ["contains", 900, 0, null, 11],
            ["contains", 900, 0, null, 12],
            ["contains", 900, 0, null, 13],
            ["list", 900, 0, null, [], 10, 14]
        ]),
        json!([
            {".everywhere": [11, 11]},
            {},
            {".everywhere": [13, 13]},
            [[11, 11], [13, 13]]
        ]),
    );
}

#[test]
fn spanning_close_deletes_inner_holes_and_trims_both_outer_holes() {
    empty_history(
        "HBND11",
        json!([
            ["open", 900, 0, null, [], 3, 7],
            ["open", 900, 0, null, [], 10, 14],
            ["open", 900, 0, null, [], 18, 23],
            ["close", 900, 0, null, [], 6, 20],
            ["list", 900, 0, null, [], 1, 25],
            ["list", 900, 0, null, [], 6, 20]
        ]),
        json!([[[3, 5], [21, 23]], []]),
    );
}

#[test]
fn repeated_exact_close_keeps_neighboring_ranges() {
    empty_history(
        "HBND12",
        json!([
            ["open", 900, 0, null, [], 3, 7],
            ["open", 900, 0, null, [], 9, 11],
            ["open", 900, 0, null, [], 13, 18],
            ["close", 900, 0, null, [], 9, 11],
            ["close", 900, 0, null, [], 9, 11],
            ["list", 900, 0, null, [], 1, 20]
        ]),
        json!([[[3, 7], [13, 18]]]),
    );
}

#[test]
fn intersection_clips_both_ends_of_a_single_stored_hole() {
    empty_history(
        "HBND13",
        json!([
            ["open", 900, 0, null, [], 10, 30],
            ["list", 900, 0, null, [], 13, 20],
            ["list", 900, 0, null, [], 10, 10],
            ["list", 900, 0, null, [], 30, 30],
            ["contains", 900, 0, null, 16]
        ]),
        json!([[[13, 20]], [[10, 10]], [[30, 30]], {".everywhere": [10, 30]}]),
    );
}

#[test]
fn intersection_excludes_holes_immediately_outside_the_query() {
    empty_history(
        "HBND14",
        json!([
            ["open", 900, 0, null, [], 4, 8],
            ["open", 900, 0, null, [], 13, 16],
            ["list", 900, 0, null, [], 9, 12],
            ["list", 900, 0, null, [], 8, 13]
        ]),
        json!([[], [[8, 8], [13, 13]]]),
    );
}

#[test]
fn containment_checks_each_tag_space_at_its_own_endpoints() {
    empty_history(
        "HBND15",
        json!([
            ["open", 900, 0, null, [], 8, 11],
            ["open", 900, 0, null, [2], 11, 13],
            ["open", 900, 0, null, [4], 6, 10],
            ["contains", 900, 0, null, 10],
            ["contains", 900, 0, null, 11],
            ["contains", 900, 0, null, 12]
        ]),
        json!([
            {".everywhere": [8, 11], ".tag4": [6, 10]},
            {".everywhere": [8, 11], ".tag2": [11, 13]},
            {".tag2": [11, 13]}
        ]),
    );
}

#[test]
fn thread_lookup_at_a_hole_end_advances_while_intersection_includes_that_id() {
    empty_history(
        "HBND16",
        json!([
            ["close", 900, 0, 7, [], 1, LAST_ID],
            ["open", 900, 0, 7, [], 6, 9],
            ["open", 900, 0, 7, [], 14, 17],
            ["contains", 900, 0, 7, 9],
            ["list", 900, 0, 7, [], 9, 9],
            ["contains", 900, 0, 7, 17],
            ["list", 900, 0, 7, [], 17, 17]
        ]),
        json!([{".everywhere": [14, 17]}, [[9, 9]], {}, [[17, 17]]]),
    );
}

#[test]
fn custom_tag_intersection_clips_both_fragments_after_a_split() {
    empty_history(
        "HBND17",
        json!([
            ["close", 900, 0, null, ["da"], 1, LAST_ID],
            ["open", 900, 0, null, ["da"], 8, 25],
            ["close", 900, 0, null, ["da"], 13, 18],
            ["list", 900, 0, null, ["da"], 10, 22],
            ["list", 900, 0, null, ["da"], 13, 18]
        ]),
        json!([[[10, 12], [19, 22]], []]),
    );
}

#[test]
fn merging_one_custom_tag_mask_preserves_the_gap_in_another_mask() {
    empty_history(
        "HBND18",
        json!([
            ["close", 900, 0, 7, ["da", 2], 1, LAST_ID],
            ["close", 900, 0, 7, ["da", 4], 1, LAST_ID],
            ["open", 900, 0, 7, ["da", 2], 6, 8],
            ["open", 900, 0, 7, ["da", 2], 10, 12],
            ["open", 900, 0, 7, ["da", 4], 6, 8],
            ["open", 900, 0, 7, ["da", 4], 10, 12],
            ["open", 900, 0, 7, ["da", 2], 9, 9],
            ["list", 900, 0, 7, ["da", 2], 1, 15],
            ["list", 900, 0, 7, ["da", 4], 1, 15]
        ]),
        json!([[[6, 12]], [[6, 8], [10, 12]]]),
    );
}

#[test]
fn reloaded_split_ranges_can_merge_across_a_filled_gap() {
    let case = "HBND19";
    let mut rows = vec![];
    transaction(
        &mut rows,
        case,
        json!([
            ["close", 900, 0, null, [], 1, LAST_ID],
            ["open", 900, 0, null, [], 4, 18],
            ["close", 900, 0, null, [], 8, 13]
        ]),
        json!([]),
    );
    push(&mut rows, case, json!(["restart"]), json!([]), json!([]));
    transaction(
        &mut rows,
        case,
        json!([
            ["list", 900, 0, null, [], 1, 20],
            ["open", 900, 0, null, [], 8, 13],
            ["contains", 900, 0, null, 18]
        ]),
        json!([[[4, 7], [14, 18]], {".everywhere": [4, 18]}]),
    );
    check(rows);
}

#[test]
fn history_start_at_a_hole_endpoint_keeps_the_start_id() {
    empty_history(
        "HBND20",
        json!([
            ["open", 900, 0, null, [], 8, 12],
            ["open", 900, 0, null, [], 15, 17],
            ["start", 900, 0, null, 1],
            ["list", 900, 0, null, [], 1, 20],
            ["start", 900, 0, null, 12],
            ["list", 900, 0, null, [], 1, 20]
        ]),
        json!([[[8, 12], [15, 17]], [[12, 12], [15, 17]]]),
    );
}

#[test]
fn close_in_one_namespace_preserves_the_same_range_in_another() {
    empty_history(
        "HBND21",
        json!([
            ["open", 900, 0, null, [], 5, 15],
            ["open", 900, 1, null, [], 5, 15],
            ["close", 900, 0, null, [], 8, 12],
            ["list", 900, 0, null, [], 5, 15],
            ["list", 900, 1, null, [], 5, 15]
        ]),
        json!([[[5, 7], [13, 15]], [[5, 15]]]),
    );
}

#[test]
fn thread_start_at_maximum_id_clears_its_last_hole_without_affecting_siblings() {
    empty_history(
        "HBND22",
        json!([
            ["close", 900, 0, 7, [], 1, LAST_ID],
            ["close", 900, 0, 8, [], 1, LAST_ID],
            ["open", 900, 0, 7, [], LAST_ID, LAST_ID],
            ["open", 900, 0, 8, [], LAST_ID, LAST_ID],
            ["start", 900, 0, 7, i32::MAX],
            ["list", 900, 0, 7, [], LAST_ID, LAST_ID],
            ["list", 900, 0, 8, [], LAST_ID, LAST_ID]
        ]),
        json!([[], [[LAST_ID, LAST_ID]]]),
    );
}
