mod common;

fn check(cases: &[(&str, &str)]) {
    let inputs: Vec<&str> = cases.iter().map(|case| case.0).collect();
    let observed = common::run("Step2Index", &inputs);
    for ((input, expected), actual) in cases.iter().zip(&observed) {
        assert_eq!(actual, expected, "{input}");
    }
}

#[test]
fn step2_history_space_observe_derived_behavior() {
    check(&[
        ("Space|zero", "{ thread := 0, tag := 0, custom := 0 }"),
        (
            "Space|repr|3.7.12|0",
            "{ thread := 3, tag := 7, custom := 12 }",
        ),
        ("Space|eq|3.7.12|3.7.12", "11111"),
        ("Space|eq|3.7.12|4.7.12", "00100"),
        ("Space|eq|3.7.12|3.8.12", "00100"),
        ("Space|eq|3.7.12|3.7.11", "00100"),
    ]);
}

#[test]
fn step2_batch_item_observe_derived_behavior() {
    check(&[
        (
            "Item|zero",
            "{ id := 0, stored := false, thread := 0, tags := [], custom := [] }",
        ),
        (
            "Item|repr|8 1 3 1,2 5|0",
            "{ id := 8, stored := true, thread := 3, tags := [1, 2], custom := [5] }",
        ),
        ("Item|eq|8 1 3 1,2 5|8 1 3 1,2 5", "11111"),
        ("Item|eq|8 1 3 1,2 5|9 1 3 1,2 5", "00100"),
        ("Item|eq|8 1 3 1,2 5|8 0 3 1,2 5", "00100"),
        ("Item|eq|8 1 3 1,2 5|8 1 4 1,2 5", "00100"),
        ("Item|eq|8 1 3 1,2 5|8 1 3 1 5", "00100"),
        ("Item|eq|8 1 3 1,2 5|8 1 3 1,2 6", "00100"),
    ]);
}

#[test]
fn step2_thread_mark_observe_derived_behavior() {
    check(&[
        ("ThreadMark|zero", "{ thread := 0, mark := 0, custom := 0 }"),
        (
            "ThreadMark|repr|3 9 2|0",
            "{ thread := 3, mark := 9, custom := 2 }",
        ),
        ("ThreadMark|eq|3 9 2|3 9 2", "11111"),
        ("ThreadMark|eq|3 9 2|4 9 2", "00100"),
        ("ThreadMark|eq|3 9 2|3 8 2", "00100"),
        ("ThreadMark|eq|3 9 2|3 9 0", "00100"),
    ]);
}

#[test]
fn step2_store_view_observe_derived_behavior() {
    check(&[
        ("StoreView|zero", "{ anchor := none, newest := none, lowestAboveAnchor := none, lowestAboveBatch := none, threads := [], items := [] }"),
        ("StoreView|repr|5 9 6 11 3_9_0+4_0_2 8_1_3_1,2_-+9_0_0_-_7|0", "{ anchor := some 5, newest := some 9, lowestAboveAnchor := some 6, lowestAboveBatch := some 11, threads := [{ thread := 3, mark := 9, custom := 0 }, { thread := 4, mark := 0, custom := 2 }], items := [{ id := 8, stored := true, thread := 3, tags := [1, 2], custom := [] }, { id := 9, stored := false, thread := 0, tags := [], custom := [7] }] }"),
        ("StoreView|eq|5 9 6 11 3_9_0+4_0_2 8_1_3_1,2_-+9_0_0_-_7|5 9 6 11 3_9_0+4_0_2 8_1_3_1,2_-+9_0_0_-_7", "11111"),
        ("StoreView|eq|5 9 6 11 3_9_0+4_0_2 8_1_3_1,2_-+9_0_0_-_7|- 9 6 11 3_9_0+4_0_2 8_1_3_1,2_-+9_0_0_-_7", "00100"),
        ("StoreView|eq|5 9 6 11 3_9_0+4_0_2 8_1_3_1,2_-+9_0_0_-_7|5 8 6 11 3_9_0+4_0_2 8_1_3_1,2_-+9_0_0_-_7", "00100"),
        ("StoreView|eq|5 9 6 11 3_9_0+4_0_2 8_1_3_1,2_-+9_0_0_-_7|5 9 - 11 3_9_0+4_0_2 8_1_3_1,2_-+9_0_0_-_7", "00100"),
        ("StoreView|eq|5 9 6 11 3_9_0+4_0_2 8_1_3_1,2_-+9_0_0_-_7|5 9 6 12 3_9_0+4_0_2 8_1_3_1,2_-+9_0_0_-_7", "00100"),
        ("StoreView|eq|5 9 6 11 3_9_0+4_0_2 8_1_3_1,2_-+9_0_0_-_7|5 9 6 11 3_9_0 8_1_3_1,2_-+9_0_0_-_7", "00100"),
        ("StoreView|eq|5 9 6 11 3_9_0+4_0_2 8_1_3_1,2_-+9_0_0_-_7|5 9 6 11 3_9_0+4_0_2 8_1_3_1,2_-", "00100"),
    ]);
}

#[test]
fn step2_fill_view_observe_derived_behavior() {
    check(&[
        ("FillView|zero", "{ anchor := none, newest := none, lowestAboveAnchor := none, space := { thread := 0, tag := 0, custom := 0 }, spaceNewest := none, mark := 0, closed := (0, 0), items := [] }"),
        ("FillView|repr|5 9 6 3.0.0 8 2 4:7 6_0_3_-_-|0", "{ anchor := some 5, newest := some 9, lowestAboveAnchor := some 6, space := { thread := 3, tag := 0, custom := 0 }, spaceNewest := some 8, mark := 2, closed := (4, 7), items := [{ id := 6, stored := false, thread := 3, tags := [], custom := [] }] }"),
        ("FillView|eq|5 9 6 3.0.0 8 2 4:7 6_0_3_-_-|5 9 6 3.0.0 8 2 4:7 6_0_3_-_-", "11111"),
        ("FillView|eq|5 9 6 3.0.0 8 2 4:7 6_0_3_-_-|- 9 6 3.0.0 8 2 4:7 6_0_3_-_-", "00100"),
        ("FillView|eq|5 9 6 3.0.0 8 2 4:7 6_0_3_-_-|5 8 6 3.0.0 8 2 4:7 6_0_3_-_-", "00100"),
        ("FillView|eq|5 9 6 3.0.0 8 2 4:7 6_0_3_-_-|5 9 - 3.0.0 8 2 4:7 6_0_3_-_-", "00100"),
        ("FillView|eq|5 9 6 3.0.0 8 2 4:7 6_0_3_-_-|5 9 6 4.0.0 8 2 4:7 6_0_3_-_-", "00100"),
        ("FillView|eq|5 9 6 3.0.0 8 2 4:7 6_0_3_-_-|5 9 6 3.0.0 - 2 4:7 6_0_3_-_-", "00100"),
        ("FillView|eq|5 9 6 3.0.0 8 2 4:7 6_0_3_-_-|5 9 6 3.0.0 8 1 4:7 6_0_3_-_-", "00100"),
        ("FillView|eq|5 9 6 3.0.0 8 2 4:7 6_0_3_-_-|5 9 6 3.0.0 8 2 4:8 6_0_3_-_-", "00100"),
        ("FillView|eq|5 9 6 3.0.0 8 2 4:7 6_0_3_-_-|5 9 6 3.0.0 8 2 4:7 -", "00100"),
    ]);
}

#[test]
fn step2_fill_read_observe_derived_behavior() {
    check(&[
        ("FillRead|zero", "{ anchor := none, newest := none, lowestAboveAnchor := none, space := { thread := 0, tag := 0, custom := 0 }, spaceNewest := none, mark := 0, closed := { lo := 0, hi := 0 }, items := [] }"),
        ("FillRead|repr|5 9 6 3.0.0 8 2 4:7 6_0_3_-_-|0", "{ anchor := some 5, newest := some 9, lowestAboveAnchor := some 6, space := { thread := 3, tag := 0, custom := 0 }, spaceNewest := some 8, mark := 2, closed := { lo := 4, hi := 7 }, items := [{ id := 6, stored := false, thread := 3, tags := [], custom := [] }] }"),
        ("FillRead|eq|5 9 6 3.0.0 8 2 4:7 6_0_3_-_-|5 9 6 3.0.0 8 2 4:7 6_0_3_-_-", "11111"),
        ("FillRead|eq|5 9 6 3.0.0 8 2 4:7 6_0_3_-_-|- 9 6 3.0.0 8 2 4:7 6_0_3_-_-", "00100"),
        ("FillRead|eq|5 9 6 3.0.0 8 2 4:7 6_0_3_-_-|5 8 6 3.0.0 8 2 4:7 6_0_3_-_-", "00100"),
        ("FillRead|eq|5 9 6 3.0.0 8 2 4:7 6_0_3_-_-|5 9 - 3.0.0 8 2 4:7 6_0_3_-_-", "00100"),
        ("FillRead|eq|5 9 6 3.0.0 8 2 4:7 6_0_3_-_-|5 9 6 4.0.0 8 2 4:7 6_0_3_-_-", "00100"),
        ("FillRead|eq|5 9 6 3.0.0 8 2 4:7 6_0_3_-_-|5 9 6 3.0.0 - 2 4:7 6_0_3_-_-", "00100"),
        ("FillRead|eq|5 9 6 3.0.0 8 2 4:7 6_0_3_-_-|5 9 6 3.0.0 8 1 4:7 6_0_3_-_-", "00100"),
        ("FillRead|eq|5 9 6 3.0.0 8 2 4:7 6_0_3_-_-|5 9 6 3.0.0 8 2 4:8 6_0_3_-_-", "00100"),
        ("FillRead|eq|5 9 6 3.0.0 8 2 4:7 6_0_3_-_-|5 9 6 3.0.0 8 2 4:7 -", "00100"),
    ]);
}

#[test]
fn step2_anchor_view_observe_derived_behavior() {
    check(&[
        (
            "AnchorView|zero",
            "{ anchor := none, newest := none, lowestAbove := none }",
        ),
        (
            "AnchorView|repr|5 9 6|0",
            "{ anchor := some 5, newest := some 9, lowestAbove := some 6 }",
        ),
        ("AnchorView|eq|5 9 6|5 9 6", "11111"),
        ("AnchorView|eq|5 9 6|- 9 6", "00100"),
        ("AnchorView|eq|5 9 6|5 8 6", "00100"),
        ("AnchorView|eq|5 9 6|5 9 -", "00100"),
    ]);
}

#[test]
fn step2_mark_view_observe_derived_behavior() {
    check(&[
        (
            "MarkView|zero",
            "{ anchor := none, mark := 0, closed := [], holes := [] }",
        ),
        (
            "MarkView|repr|5 2 1:3,4:4 6:9|0",
            "{ anchor := some 5, mark := 2, closed := [(1, 3), (4, 4)], holes := [(6, 9)] }",
        ),
        ("MarkView|eq|5 2 1:3,4:4 6:9|5 2 1:3,4:4 6:9", "11111"),
        ("MarkView|eq|5 2 1:3,4:4 6:9|- 2 1:3,4:4 6:9", "00100"),
        ("MarkView|eq|5 2 1:3,4:4 6:9|5 1 1:3,4:4 6:9", "00100"),
        ("MarkView|eq|5 2 1:3,4:4 6:9|5 2 1:3 6:9", "00100"),
        ("MarkView|eq|5 2 1:3,4:4 6:9|5 2 1:3,4:4 -", "00100"),
    ]);
}

#[test]
fn step2_mark_read_observe_derived_behavior() {
    check(&[
        ("MarkRead|zero", "{ anchor := none, mark := 0, closed := [], holes := [] }"),
        ("MarkRead|repr|5 2 1:3,4:4 6:9|0", "{ anchor := some 5, mark := 2, closed := [{ lo := 1, hi := 3 }, { lo := 4, hi := 4 }], holes := [{ lo := 6, hi := 9 }] }"),
        ("MarkRead|eq|5 2 1:3,4:4 6:9|5 2 1:3,4:4 6:9", "11111"),
        ("MarkRead|eq|5 2 1:3,4:4 6:9|- 2 1:3,4:4 6:9", "00100"),
        ("MarkRead|eq|5 2 1:3,4:4 6:9|5 1 1:3,4:4 6:9", "00100"),
        ("MarkRead|eq|5 2 1:3,4:4 6:9|5 2 1:3 6:9", "00100"),
        ("MarkRead|eq|5 2 1:3,4:4 6:9|5 2 1:3,4:4 -", "00100"),
    ]);
}

#[test]
fn step2_start_view_observe_derived_behavior() {
    check(&[
        ("StartView|zero", "{ spaces := [] }"),
        ("StartView|repr|0.1.0+3.0.0|0", "{ spaces := [{ thread := 0, tag := 1, custom := 0 }, { thread := 3, tag := 0, custom := 0 }] }"),
        ("StartView|eq|0.1.0+3.0.0|0.1.0+3.0.0", "11111"),
        ("StartView|eq|0.1.0+3.0.0|0.1.0", "00100"),
        ("StartView|eq|0.1.0+3.0.0|-", "00100"),
    ]);
}

#[test]
fn step2_clear_view_observe_derived_behavior() {
    check(&[
        ("ClearView|zero", "{ anchor := none, newest := none, threads := [], items := [] }"),
        ("ClearView|repr|5 9 3_9_0 6_1_3_-_-|0", "{ anchor := some 5, newest := some 9, threads := [{ thread := 3, mark := 9, custom := 0 }], items := [{ id := 6, stored := true, thread := 3, tags := [], custom := [] }] }"),
        ("ClearView|eq|5 9 3_9_0 6_1_3_-_-|5 9 3_9_0 6_1_3_-_-", "11111"),
        ("ClearView|eq|5 9 3_9_0 6_1_3_-_-|- 9 3_9_0 6_1_3_-_-", "00100"),
        ("ClearView|eq|5 9 3_9_0 6_1_3_-_-|5 8 3_9_0 6_1_3_-_-", "00100"),
        ("ClearView|eq|5 9 3_9_0 6_1_3_-_-|5 9 - 6_1_3_-_-", "00100"),
        ("ClearView|eq|5 9 3_9_0 6_1_3_-_-|5 9 3_9_0 -", "00100"),
    ]);
}

#[test]
fn step2_id_range_observe_derived_behavior() {
    check(&[
        ("IdRange|zero", "{ lo := 0, hi := 0 }"),
        ("IdRange|repr|4:7|0", "{ lo := 4, hi := 7 }"),
        ("IdRange|eq|4:7|4:7", "11111"),
        ("IdRange|eq|4:7|3:7", "00100"),
        ("IdRange|eq|4:7|4:8", "00100"),
    ]);
}

#[test]
fn step2_index_primitives_observe_derived_behavior() {
    check(&[
        (
            "Prim|zero",
            "SyncCore.Index.Prim.add { thread := 0, tag := 0, custom := 0 } 0 0",
        ),
        (
            "Prim|repr|add 3.7.12 4 9|0",
            "SyncCore.Index.Prim.add { thread := 3, tag := 7, custom := 12 } 4 9",
        ),
        (
            "Prim|repr|addEverywhere 2 6|0",
            "SyncCore.Index.Prim.addEverywhere 2 6",
        ),
        (
            "Prim|repr|addIn 1.0.0 3 5|0",
            "SyncCore.Index.Prim.addIn { thread := 1, tag := 0, custom := 0 } 3 5",
        ),
        (
            "Prim|repr|addThreadEverywhere 3 1 4 9|0",
            "SyncCore.Index.Prim.addThreadEverywhere 3 1 4 9",
        ),
        (
            "Prim|repr|addThreadTags 4 2 5 8|0",
            "SyncCore.Index.Prim.addThreadTags 4 2 5 8",
        ),
        (
            "Prim|repr|removeEverywhere 6 7|0",
            "SyncCore.Index.Prim.removeEverywhere 6 7",
        ),
        (
            "Prim|repr|removeThreadEverywhere 5 3 2 4|0",
            "SyncCore.Index.Prim.removeThreadEverywhere 5 3 2 4",
        ),
        (
            "Prim|repr|removeIn 0.7.0 1 2|0",
            "SyncCore.Index.Prim.removeIn { thread := 0, tag := 7, custom := 0 } 1 2",
        ),
        (
            "Prim|repr|removeWritten 8 9|0",
            "SyncCore.Index.Prim.removeWritten 8 9",
        ),
        (
            "Prim|repr|setAnchor 17|0",
            "SyncCore.Index.Prim.setAnchor 17",
        ),
        (
            "Prim|repr|setMark 3 11|0",
            "SyncCore.Index.Prim.setMark 3 11",
        ),
        (
            "Prim|repr|noteStored 12|0",
            "SyncCore.Index.Prim.noteStored 12",
        ),
        (
            "Prim|repr|noteDeleted 13|0",
            "SyncCore.Index.Prim.noteDeleted 13",
        ),
        ("Prim|repr|noteCleared|0", "SyncCore.Index.Prim.noteCleared"),
        ("Prim|repr|dropMarks 2|0", "SyncCore.Index.Prim.dropMarks 2"),
        ("Prim|eq|add 3.7.12 4 9|add 3.7.12 4 9", "11111"),
        ("Prim|eq|addEverywhere 2 6|addEverywhere 2 6", "11111"),
        ("Prim|eq|addIn 1.0.0 3 5|addIn 1.0.0 3 5", "11111"),
        (
            "Prim|eq|addThreadEverywhere 3 1 4 9|addThreadEverywhere 3 1 4 9",
            "11111",
        ),
        (
            "Prim|eq|addThreadTags 4 2 5 8|addThreadTags 4 2 5 8",
            "11111",
        ),
        ("Prim|eq|removeEverywhere 6 7|removeEverywhere 6 7", "11111"),
        (
            "Prim|eq|removeThreadEverywhere 5 3 2 4|removeThreadEverywhere 5 3 2 4",
            "11111",
        ),
        ("Prim|eq|removeIn 0.7.0 1 2|removeIn 0.7.0 1 2", "11111"),
        ("Prim|eq|removeWritten 8 9|removeWritten 8 9", "11111"),
        ("Prim|eq|setAnchor 17|setAnchor 17", "11111"),
        ("Prim|eq|setMark 3 11|setMark 3 11", "11111"),
        ("Prim|eq|noteStored 12|noteStored 12", "11111"),
        ("Prim|eq|noteDeleted 13|noteDeleted 13", "11111"),
        ("Prim|eq|noteCleared|noteCleared", "11111"),
        ("Prim|eq|dropMarks 2|dropMarks 2", "11111"),
        ("Prim|eq|add 3.7.12 4 9|addEverywhere 2 6", "00100"),
        ("Prim|eq|addEverywhere 2 6|addIn 1.0.0 3 5", "00100"),
        (
            "Prim|eq|addIn 1.0.0 3 5|addThreadEverywhere 3 1 4 9",
            "00100",
        ),
        (
            "Prim|eq|addThreadEverywhere 3 1 4 9|addThreadTags 4 2 5 8",
            "00100",
        ),
        (
            "Prim|eq|addThreadTags 4 2 5 8|removeEverywhere 6 7",
            "00100",
        ),
        (
            "Prim|eq|removeEverywhere 6 7|removeThreadEverywhere 5 3 2 4",
            "00100",
        ),
        (
            "Prim|eq|removeThreadEverywhere 5 3 2 4|removeIn 0.7.0 1 2",
            "00100",
        ),
        ("Prim|eq|removeIn 0.7.0 1 2|removeWritten 8 9", "00100"),
        ("Prim|eq|removeWritten 8 9|setAnchor 17", "00100"),
        ("Prim|eq|setAnchor 17|setMark 3 11", "00100"),
        ("Prim|eq|setMark 3 11|noteStored 12", "00100"),
        ("Prim|eq|noteStored 12|noteDeleted 13", "00100"),
        ("Prim|eq|noteDeleted 13|noteCleared", "00100"),
        ("Prim|eq|noteCleared|dropMarks 2", "00100"),
        ("Prim|eq|dropMarks 2|add 3.7.12 4 9", "00100"),
        ("Prim|eq|add 3.7.12 4 9|add 9.9.9 4 9", "00100"),
        ("Prim|eq|add 3.7.12 4 9|add 3.7.12 24 9", "00100"),
        ("Prim|eq|add 3.7.12 4 9|add 3.7.12 4 29", "00100"),
        ("Prim|eq|addEverywhere 2 6|addEverywhere 22 6", "00100"),
        ("Prim|eq|addEverywhere 2 6|addEverywhere 2 26", "00100"),
        ("Prim|eq|addIn 1.0.0 3 5|addIn 9.9.9 3 5", "00100"),
        ("Prim|eq|addIn 1.0.0 3 5|addIn 1.0.0 23 5", "00100"),
        ("Prim|eq|addIn 1.0.0 3 5|addIn 1.0.0 3 25", "00100"),
        (
            "Prim|eq|addThreadEverywhere 3 1 4 9|addThreadEverywhere 23 1 4 9",
            "00100",
        ),
        (
            "Prim|eq|addThreadEverywhere 3 1 4 9|addThreadEverywhere 3 21 4 9",
            "00100",
        ),
        (
            "Prim|eq|addThreadEverywhere 3 1 4 9|addThreadEverywhere 3 1 24 9",
            "00100",
        ),
        (
            "Prim|eq|addThreadEverywhere 3 1 4 9|addThreadEverywhere 3 1 4 29",
            "00100",
        ),
        (
            "Prim|eq|addThreadTags 4 2 5 8|addThreadTags 24 2 5 8",
            "00100",
        ),
        (
            "Prim|eq|addThreadTags 4 2 5 8|addThreadTags 4 22 5 8",
            "00100",
        ),
        (
            "Prim|eq|addThreadTags 4 2 5 8|addThreadTags 4 2 25 8",
            "00100",
        ),
        (
            "Prim|eq|addThreadTags 4 2 5 8|addThreadTags 4 2 5 28",
            "00100",
        ),
        (
            "Prim|eq|removeEverywhere 6 7|removeEverywhere 26 7",
            "00100",
        ),
        (
            "Prim|eq|removeEverywhere 6 7|removeEverywhere 6 27",
            "00100",
        ),
        (
            "Prim|eq|removeThreadEverywhere 5 3 2 4|removeThreadEverywhere 25 3 2 4",
            "00100",
        ),
        (
            "Prim|eq|removeThreadEverywhere 5 3 2 4|removeThreadEverywhere 5 23 2 4",
            "00100",
        ),
        (
            "Prim|eq|removeThreadEverywhere 5 3 2 4|removeThreadEverywhere 5 3 22 4",
            "00100",
        ),
        (
            "Prim|eq|removeThreadEverywhere 5 3 2 4|removeThreadEverywhere 5 3 2 24",
            "00100",
        ),
        ("Prim|eq|removeIn 0.7.0 1 2|removeIn 9.9.9 1 2", "00100"),
        ("Prim|eq|removeIn 0.7.0 1 2|removeIn 0.7.0 21 2", "00100"),
        ("Prim|eq|removeIn 0.7.0 1 2|removeIn 0.7.0 1 22", "00100"),
        ("Prim|eq|removeWritten 8 9|removeWritten 28 9", "00100"),
        ("Prim|eq|removeWritten 8 9|removeWritten 8 29", "00100"),
        ("Prim|eq|setAnchor 17|setAnchor 37", "00100"),
        ("Prim|eq|setMark 3 11|setMark 23 11", "00100"),
        ("Prim|eq|setMark 3 11|setMark 3 31", "00100"),
        ("Prim|eq|noteStored 12|noteStored 32", "00100"),
        ("Prim|eq|noteDeleted 13|noteDeleted 33", "00100"),
        ("Prim|eq|dropMarks 2|dropMarks 22", "00100"),
        (
            "Prim|tag|v|add 3.7.12 4 9",
            "0 add { thread := 3, tag := 7, custom := 12 } 4 9",
        ),
        (
            "Prim|tag|l|add 3.7.12 4 9",
            "0 add { thread := 3, tag := 7, custom := 12 } 4 9",
        ),
        ("Prim|tag|v|addEverywhere 2 6", "1 addEverywhere 2 6"),
        ("Prim|tag|l|addEverywhere 2 6", "1 addEverywhere 2 6"),
        (
            "Prim|tag|v|addIn 1.0.0 3 5",
            "2 addIn { thread := 1, tag := 0, custom := 0 } 3 5",
        ),
        (
            "Prim|tag|l|addIn 1.0.0 3 5",
            "2 addIn { thread := 1, tag := 0, custom := 0 } 3 5",
        ),
        (
            "Prim|tag|v|addThreadEverywhere 3 1 4 9",
            "3 addThreadEverywhere 3 1 4 9",
        ),
        (
            "Prim|tag|l|addThreadEverywhere 3 1 4 9",
            "3 addThreadEverywhere 3 1 4 9",
        ),
        (
            "Prim|tag|v|addThreadTags 4 2 5 8",
            "4 addThreadTags 4 2 5 8",
        ),
        (
            "Prim|tag|l|addThreadTags 4 2 5 8",
            "4 addThreadTags 4 2 5 8",
        ),
        ("Prim|tag|v|removeEverywhere 6 7", "5 removeEverywhere 6 7"),
        ("Prim|tag|l|removeEverywhere 6 7", "5 removeEverywhere 6 7"),
        (
            "Prim|tag|v|removeThreadEverywhere 5 3 2 4",
            "6 removeThreadEverywhere 5 3 2 4",
        ),
        (
            "Prim|tag|l|removeThreadEverywhere 5 3 2 4",
            "6 removeThreadEverywhere 5 3 2 4",
        ),
        (
            "Prim|tag|v|removeIn 0.7.0 1 2",
            "7 removeIn { thread := 0, tag := 7, custom := 0 } 1 2",
        ),
        (
            "Prim|tag|l|removeIn 0.7.0 1 2",
            "7 removeIn { thread := 0, tag := 7, custom := 0 } 1 2",
        ),
        ("Prim|tag|v|removeWritten 8 9", "8 removeWritten 8 9"),
        ("Prim|tag|l|removeWritten 8 9", "8 removeWritten 8 9"),
        ("Prim|tag|v|setAnchor 17", "9 setAnchor 17"),
        ("Prim|tag|l|setAnchor 17", "9 setAnchor 17"),
        ("Prim|tag|v|setMark 3 11", "10 setMark 3 11"),
        ("Prim|tag|l|setMark 3 11", "10 setMark 3 11"),
        ("Prim|tag|v|noteStored 12", "11 noteStored 12"),
        ("Prim|tag|l|noteStored 12", "11 noteStored 12"),
        ("Prim|tag|v|noteDeleted 13", "12 noteDeleted 13"),
        ("Prim|tag|l|noteDeleted 13", "12 noteDeleted 13"),
        ("Prim|tag|v|noteCleared", "13 noteCleared"),
        ("Prim|tag|l|noteCleared", "13 noteCleared"),
        ("Prim|tag|v|dropMarks 2", "14 dropMarks 2"),
        ("Prim|tag|l|dropMarks 2", "14 dropMarks 2"),
    ]);
}
