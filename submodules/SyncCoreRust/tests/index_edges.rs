mod common;

#[test]
fn hole_moves_have_distinct_constructor_indices_for_main_thread_and_custom_space() {
    assert_eq!(
        common::run("IndexEdges", &["spaces:5", "spaces:6", "spaces:19"]),
        [
            "",
            "1:6-6|5:6-6|3:7.0:6-6|6:7.0:6-6|2:7.3.4:6-6|7:7.3.4:6-6",
            "1:6-19|5:6-19|3:7.0:6-19|6:7.0:6-19|2:7.3.4:6-19|7:7.3.4:6-19"
        ]
    );
}

#[test]
fn marked_threads_protect_their_own_ranges_but_leave_seeded_tag_holes_intact() {
    assert_eq!(
        common::run("IndexEdges", &["every:9", "every:15"]),
        [
            "1:6-9|0:7.0.0:12-9|4:7.0:6-9|0:9.0.4:6-9|4:9.4:6-9",
            "1:6-15|0:7.0.0:12-15|4:7.0:6-15|0:9.0.4:6-15|4:9.4:6-15"
        ]
    );
}

#[test]
fn whole_chat_clear_never_lowers_the_anchor_and_thread_deletion_keeps_its_row_id() {
    assert_eq!(
        common::run(
            "IndexEdges",
            &["clear:0", "clear:8", "clear:21", "delete:17", "sent:17"]
        ),
        [
            "13:all|14:0",
            "13:all|5:1-8|8:1-8|14:0|9:13",
            "13:all|5:1-21|8:1-21|14:0|9:21",
            "14:7|0:0.0.0:17-17|0:7.0.0:17-17|12:17",
            "11:17"
        ]
    );
}

#[test]
fn a_fill_mark_advances_only_above_the_floor_through_the_end_of_the_close() {
    assert_eq!(
        common::run("IndexEdges", &["mark:7", "mark:8", "mark:15", "mark:16"]),
        ["", "10:7.8", "10:7.15", ""]
    );
}

#[test]
fn subtracting_an_interval_preserves_input_order_but_uncovered_gaps_follow_id_order() {
    assert_eq!(
        common::run(
            "IndexEdges",
            &["cuts:5", "cuts:11", "cuts:18", "gaps:0", "gaps:19"]
        ),
        [
            "[(10, 12), (3, 4), (4, 4), (6, 6), (17, 18)]",
            "[(12, 12), (3, 4), (4, 4), (17, 18)]",
            "[(3, 4), (4, 4)]",
            "[]",
            "[(1, 2), (7, 9), (13, 16), (19, 19)]"
        ]
    );
}

#[test]
fn page_proof_switches_at_the_close_start_while_anchor_raise_stops_below_the_first_hole() {
    assert_eq!(
        common::run(
            "IndexEdges",
            &[
                "bounds:6",
                "bounds:9",
                "bounds:10",
                "bounds:11",
                "bounds:12"
            ]
        ),
        [
            "6/false/false/some 8/none",
            "8/false/false/some 9/some 9",
            "8/true/true/some 10/some 10",
            "11/true/true/some 11/some 11",
            "11/true/true/some 12/some 11",
        ]
    );
}

#[test]
fn multi_thread_store_read_retains_order_custom_mark_and_existing_item_tags() {
    assert_eq!(common::run("IndexEdges",&["store:17"]),[concat!(
        "{ anchor := none, newest := some 8, lowestAboveAnchor := none, lowestAboveBatch := some 28, ",
        "threads := [{ thread := 7, mark := 11, custom := 0 }, { thread := 9, mark := 0, custom := 4 }], ",
        "items := [{ id := 17, stored := false, thread := 7, tags := [], custom := [] }, ",
        "{ id := 8, stored := true, thread := 9, tags := [3], custom := [1] }] }"
    )]);
}
