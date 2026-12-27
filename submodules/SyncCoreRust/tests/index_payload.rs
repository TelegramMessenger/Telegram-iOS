mod common;

fn distinct(n: usize) -> String {
    (0..n).map(|i| i.to_string()).collect::<Vec<_>>().join("/")
}

#[test]
fn store_rows_preserve_message_order_tags_custom_ids_and_nested_thread_marks() {
    let actual = common::run("IndexPayload", &["store:9", "store:18446744073709551616"]);
    assert_eq!(actual, [distinct(15), distinct(15)]);
}

#[test]
fn fills_include_every_space_coordinate_mark_range_endpoint_and_floor_input() {
    assert_eq!(common::run("IndexPayload", &["fill:9"]), [distinct(12)]);
}

#[test]
fn absent_anchors_ordered_ranges_seeded_spaces_and_deleted_rows_are_distinct() {
    assert_eq!(
        common::run(
            "IndexPayload",
            &["anchor:0", "mark:7", "start:5", "clear:5"]
        ),
        [distinct(4), distinct(5), distinct(3), distinct(5)]
    );
}

#[test]
fn write_identity_tracks_only_its_thread_custom_tag_lower_and_upper_arguments() {
    assert_eq!(
        common::run("IndexPayload", &["identity:5", "change:5"]),
        [
            distinct(15),
            "1111/0011/1111/1111/1111/0011/1111/1111/0011/0001/1001/0001/0001/0000/1000".into()
        ]
    );
}

#[test]
fn defaults_use_main_space_and_leave_custom_tags_unset() {
    assert_eq!(common::run("IndexPayload", &["defaults:5","empty:0"]), [
        concat!(
            "{ thread := 0, tag := 0, custom := 0 }|",
            "{ thread := 5, mark := 7, custom := 0 }|",
            "{ id := 9, stored := false, thread := 5, tags := [3], custom := [] }|",
            "add { thread := 0, tag := 0, custom := 0 } 0 0"
        ),
        concat!(
            "{ anchor := none, newest := none, lowestAboveAnchor := none, lowestAboveBatch := none, threads := [], items := [] }|",
            "{ anchor := none, newest := none, lowestAboveAnchor := none, space := { thread := 0, tag := 0, custom := 0 }, spaceNewest := none, mark := 0, closed := (0, 0), items := [] }|",
            "{ anchor := none, newest := none, lowestAbove := none }|",
            "{ anchor := none, mark := 0, closed := [], holes := [] }|{ spaces := [] }|",
            "{ anchor := none, newest := none, threads := [], items := [] }"
        )
    ]);
}

#[test]
fn write_descriptions_identify_scope_and_keep_inclusive_endpoints_in_order() {
    assert_eq!(
        common::run("IndexPayload", &["writes:5"]),
        [concat!(
            "add { thread := 5, tag := 3, custom := 1 } 9 12|addEverywhere 9 12|",
            "addIn { thread := 5, tag := 3, custom := 1 } 9 12|",
            "addThreadEverywhere 5 1 9 12|addThreadTags 5 1 9 12|",
            "removeEverywhere 9 12|removeThreadEverywhere 5 1 9 12|",
            "removeIn { thread := 5, tag := 3, custom := 1 } 9 12|removeWritten 9 12|",
            "setAnchor 12|setMark 5 12|noteStored 12|noteDeleted 12|noteCleared|dropMarks 5"
        )]
    );
}

#[test]
fn index_diagnostics_preserve_mark_and_hole_ranges_and_nested_row_metadata() {
    assert_eq!(common::run("IndexPayload", &["views:5"]), [concat!(
        "{ anchor := none, newest := some 5, lowestAboveAnchor := none, lowestAboveBatch := some 19, ",
        "threads := [{ thread := 5, mark := 11, custom := 0 }], ",
        "items := [{ id := 5, stored := true, thread := 5, tags := [3, 7], custom := [0, 4] }] }|",
        "{ anchor := some 2, newest := some 11, lowestAboveAnchor := some 6, ",
        "space := { thread := 5, tag := 3, custom := 1 }, spaceNewest := some 8, mark := 7, closed := (9, 12), ",
        "items := [{ id := 5, stored := true, thread := 5, tags := [3, 7], custom := [0, 4] }] }|",
        "{ anchor := none, newest := some 5, lowestAbove := some 13 }|",
        "{ anchor := some 2, mark := 5, closed := [(6, 8), (9, 12)], holes := [(13, 16)] }|",
        "{ spaces := [{ thread := 0, tag := 0, custom := 0 }, { thread := 5, tag := 3, custom := 0 }] }|",
        "{ anchor := some 2, newest := some 9, threads := [{ thread := 5, mark := 7, custom := 0 }], ",
        "items := [{ id := 9, stored := false, thread := 5, tags := [3], custom := [] }] }"
    )]);
}
