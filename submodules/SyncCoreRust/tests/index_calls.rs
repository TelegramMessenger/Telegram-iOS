mod common;

fn check(cases: &[(&str, String)]) {
    let inputs: Vec<_> = cases.iter().map(|(input, _)| *input).collect();
    let actual = common::run("IndexCalls", &inputs);
    for ((input, expected), row) in cases.iter().zip(actual) {
        assert_eq!(&row, expected, "{input}");
    }
}

fn writes(prims: &[&str]) -> String {
    let items: Vec<_> = prims
        .iter()
        .map(|s| format!("SyncCore.Index.Prim.{s}"))
        .collect();
    format!("#[{}]", items.join(", "))
}

fn hole(kind: &str, thread: u64, tag: u64, custom: u64, lo: u64, hi: u64) -> String {
    format!("{kind} {{ thread := {thread}, tag := {tag}, custom := {custom} }} {lo} {hi}")
}

#[test]
fn batch_filter_skips_seeded_ids_and_retains_the_first_fresh_rows_metadata() {
    let rows = "7:new:0:-:-,8:new:3:2+8:0+5,8:new:9:3:-,9:held:3:-:-,10:new:0:-:3";
    let eight = "{ id := 8, stored := false, thread := 3, tags := [2, 8], custom := [0, 5] }";
    let ten = "{ id := 10, stored := false, thread := 0, tags := [], custom := [3] }";
    check(&[
        (&format!("fresh 7 {rows}"), format!("[{eight}, {ten}]")),
        (&format!("fresh 10+7 {rows}"), format!("[{eight}]")),
        (&format!("fresh 10+7+8 {rows}"), "[]".into()),
        ("fresh - -", "[]".into()),
    ]);
}

#[test]
fn hole_detection_checks_late_rows_and_handles_zero_and_wide_ids_without_wrapping() {
    check(&[
        ("holes 0 -", "false".into()),
        ("holes 0 0:new:0:-:-,1:new:0:-:-", "false".into()),
        ("holes 0 1:new:0:-:-,2:new:0:-:-", "true".into()),
        ("holes 4294967295 4294967296:new:0:-:-", "false".into()),
        (
            "holes 4294967295 4294967296:new:0:-:-,4294967297:new:0:-:-",
            "true".into(),
        ),
    ]);
}

#[test]
fn host_and_list_fanout_preserve_unmarked_custom_spaces_and_protected_thread_bounds() {
    let marks = "3:19:0,3:0:1,0:0:1,5:12:0";
    let fan = writes(&[
        "addEverywhere 12 15",
        &hole("add", 3, 0, 0, 20, 15),
        "addThreadTags 3 0 12 15",
        &hole("add", 3, 0, 1, 12, 15),
        "addThreadTags 3 1 12 15",
        &hole("add", 0, 0, 1, 12, 15),
        "addThreadTags 0 1 12 15",
        &hole("add", 5, 0, 0, 13, 15),
        "addThreadTags 5 0 12 15",
    ]);
    let empty = writes(&[
        "addEverywhere 9 8",
        &hole("add", 3, 0, 0, 9, 8),
        "addThreadTags 3 0 9 8",
    ]);
    check(&[
        (&format!("fan {marks} 12:15"), fan.clone()),
        (&format!("hostFan {marks} 12:15"), fan),
        ("fan 3:4:0 9:8", empty.clone()),
        ("hostFan 3:4:0 9:8", empty),
        ("fan - 1:1", writes(&["addEverywhere 1 1"])),
        ("hostFan - 1:1", writes(&["addEverywhere 1 1"])),
    ]);
}

#[test]
fn empty_deliveries_emit_only_the_pre_store_raise_and_replays_respect_the_new_floor() {
    let raised = writes(&["setAnchor 16"]);
    check(&[
        ("ordered 9/30/17/29/-/-", raised.clone()),
        ("upper 9/30/17/29/-/-", raised.clone()),
        ("random 9/30/17/29/-/-", raised.clone()),
        (
            "ordered 9/30/17/29/-/13:held:4:3:0",
            writes(&["setAnchor 16", "setAnchor 16"]),
        ),
        ("upper 9/30/17/29/-/13:held:4:3:0", raised),
        ("ordered -/-/-/-/-/-", writes(&[])),
        ("upper -/-/-/-/-/-", writes(&[])),
    ]);
}

#[test]
fn main_fill_distinguishes_a_gap_before_the_page_from_a_hole_in_the_covered_range() {
    let rows = "10:new:0:4:-,11:new:0:8:-";
    check(&[
        (
            &format!("fill 7 7 - 0:0:0 7 0 8:12 {rows}"),
            writes(&[
                "noteStored 10",
                "noteStored 11",
                &hole("add", 0, 0, 0, 8, 7),
                &hole("add", 0, 4, 0, 8, 7),
                &hole("add", 0, 8, 0, 8, 7),
                "setAnchor 11",
            ]),
        ),
        (
            &format!("fill 7 7 - 0:0:0 7 0 10:12 {rows}"),
            writes(&[
                "noteStored 10",
                "noteStored 11",
                &hole("add", 0, 0, 0, 8, 9),
                &hole("add", 0, 4, 0, 8, 9),
                &hole("add", 0, 8, 0, 8, 9),
            ]),
        ),
        (
            &format!("fill 7 7 9 0:0:0 7 0 13:20 {rows}"),
            writes(&[
                "noteStored 10",
                "noteStored 11",
                &hole("add", 0, 0, 0, 8, 9),
                &hole("add", 0, 4, 0, 8, 12),
                &hole("add", 0, 8, 0, 8, 12),
            ]),
        ),
        (
            "fill 7 12 9 0:0:0 12 0 16:20 16:new:0:-:-",
            writes(&[
                "setAnchor 8",
                "noteStored 16",
                &hole("add", 0, 0, 0, 13, 15),
            ]),
        ),
    ]);
}

#[test]
fn global_custom_fill_skips_only_its_exact_space_and_keeps_sibling_custom_ids_distinct() {
    check(&[
        (
            "fill 4 4 - 0:0:1 5 0 9:14 10:new:6:-:0+7",
            writes(&[
                "noteStored 10",
                &hole("add", 0, 0, 0, 5, 9),
                &hole("add", 6, 0, 0, 5, 9),
                &hole("add", 6, 0, 1, 5, 9),
                &hole("add", 0, 0, 8, 5, 9),
                &hole("add", 6, 0, 8, 5, 9),
                &hole("addIn", 0, 0, 1, 6, 8),
            ]),
        ),
        (
            "fill 4 5 - 0:0:1 5 0 6:9 6:new:6:-:0+7,5:held:0:-:0",
            writes(&[
                "setAnchor 5",
                "noteStored 6",
                &hole("addIn", 0, 0, 1, 6, 5),
                "setAnchor 6",
            ]),
        ),
        (
            "fill - - - 0:0:1 - 0 1:9 -",
            writes(&[&hole("addIn", 0, 0, 1, 1, 0)]),
        ),
    ]);
}

#[test]
fn mark_coverage_accepts_overlapping_out_of_order_ranges_only_when_the_close_reaches_top() {
    let raised = writes(&["setMark 51 24"]);
    check(&[
        (
            "mark 11 8 20:24,12:14,19:22 17:20,14:17 51 24",
            raised.clone(),
        ),
        ("mark 8 11 20:24,12:14,19:22 17:20,14:15 51 24", writes(&[])),
        ("mark 8 11 20:23,12:14,19:22 14:24 51 24", writes(&[])),
        ("mark 8 11 20:24,12:14,19:22 14:24 51 24", raised.clone()),
        ("mark 23 8 24:24 - 51 24", raised),
        ("mark 24 8 24:24 - 51 24", writes(&[])),
    ]);
}

#[test]
fn retag_requires_one_held_row_and_preserves_the_join_order_even_below_the_anchor() {
    let joined = "6:8:1,0:8:1,6:0:1";
    check(&[
        (
            &format!("retag 14/18/15/-/-/11:held:6:8:0 {joined}"),
            writes(&[
                &hole("add", 6, 8, 1, 15, 10),
                &hole("add", 0, 8, 1, 15, 10),
                &hole("add", 6, 0, 1, 15, 10),
            ]),
        ),
        (
            &format!("retag -/11/-/-/-/11:held:6:8:0 {joined}"),
            writes(&[
                &hole("add", 6, 8, 1, 1, 10),
                &hole("add", 0, 8, 1, 1, 10),
                &hole("add", 6, 0, 1, 1, 10),
            ]),
        ),
        (&format!("retag -/11/-/-/-/- {joined}"), writes(&[])),
        (
            &format!("retag -/11/-/-/-/11:held:6:8:0,9:held:6:8:0 {joined}"),
            writes(&[]),
        ),
        ("retag -/11/-/-/-/11:held:6:8:0 -", writes(&[])),
    ]);
}

#[test]
fn thread_clear_clamps_holes_but_deletes_original_ids_in_input_order() {
    let hi = 2147483646;
    check(&[
        (
            "clear 6 2147483647 - 2147483647:held:9:-:0,0:held:9:-:- 9",
            writes(&[
                "dropMarks 9",
                &hole("add", 0, 0, 0, 1, hi),
                &hole("add", 9, 0, 0, 1, hi),
                &hole("add", 0, 0, 1, 1, hi),
                &hole("add", 9, 0, 1, 1, hi),
                &hole("add", 0, 0, 0, 1, hi),
                &hole("add", 9, 0, 0, 1, hi),
                "noteDeleted 2147483647",
                "noteDeleted 0",
            ]),
        ),
        (
            "clear - - 9:18:0,0:0:1 - 0",
            writes(&[
                "dropMarks 0",
                "addEverywhere 1 0",
                &hole("add", 9, 0, 0, 1, 0),
                "addThreadTags 9 0 1 0",
                &hole("add", 0, 0, 1, 1, 0),
                "addThreadTags 0 1 1 0",
                "noteCleared",
            ]),
        ),
        (
            "clear 10 23 9:18:0 - 0",
            writes(&[
                "dropMarks 0",
                "addEverywhere 1 23",
                &hole("add", 9, 0, 0, 1, 23),
                "addThreadTags 9 0 1 23",
                "noteCleared",
            ]),
        ),
    ]);
}
