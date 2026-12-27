mod common;

#[test]
fn index_space_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary3Index",
        &[
            "eq:Index.Space:5:5",
            "repr:Index.Space:5:5",
            "argument:Index.Space:5:5",
            "default:Index.Space:5:5",
        ],
    );
    let expected = [
        "0/1/2/3",
        "{ thread := 5, tag := 6, custom := 7 }",
        "{ thread := 5, tag := 6, custom := 7 }",
        "{ thread := 0, tag := 0, custom := 0 } | { thread := 0, tag := 0, custom := 0 }",
    ];
    assert_eq!(actual, expected);
}

#[test]
fn index_item_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary3Index",
        &[
            "eq:Index.Item:5:5",
            "repr:Index.Item:5:5",
            "argument:Index.Item:5:5",
            "default:Index.Item:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6/7/8/9",
        concat!(
            "{ id := 5, stored := true, thread := 7, tags := [8], custom := [9] } | ",
            "{ id := 5, stored := false, thread := 7, tags := [], custom := [] } | ",
            "{ id := 5, stored := true, thread := 7, tags := [8, 9, 8], custom := [9, 10, ",
            "9] }"
        ),
        concat!(
            "{ id := 5, stored := true, thread := 7, tags := [8], custom := [9] } | ",
            "{ id := 5, stored := false, thread := 7, tags := [], custom := [] } | ",
            "{ id := 5, stored := true, thread := 7, tags := [8, 9, 8], custom := [9, 10, ",
            "9] }"
        ),
        concat!(
            "{ id := 0, stored := false, thread := 0, tags := [], custom := [] } | ",
            "{ id := 0, stored := false, thread := 0, tags := [], custom := [] }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn index_thread_mark_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary3Index",
        &[
            "eq:Index.ThreadMark:5:5",
            "repr:Index.ThreadMark:5:5",
            "argument:Index.ThreadMark:5:5",
            "default:Index.ThreadMark:5:5",
        ],
    );
    let expected = [
        "0/1/2/3",
        "{ thread := 5, mark := 6, custom := 7 }",
        "{ thread := 5, mark := 6, custom := 7 }",
        concat!(
            "{ thread := 0, mark := 0, custom := 0 } | { thread := 0, mark := 0, ",
            "custom := 0 }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn index_store_view_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary3Index",
        &[
            "eq:Index.StoreView:5:5",
            "repr:Index.StoreView:5:5",
            "argument:Index.StoreView:5:5",
            "default:Index.StoreView:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6/7/8/9/10/11/12/13/14",
        concat!(
            "{ anchor := some 5, newest := some 6, lowestAboveAnchor := some 7, ",
            "lowestAboveBatch := some 8, threads := [{ thread := 9, mark := 10, ",
            "custom := 11 }], items := [{ id := 10, stored := true, thread := 12, ",
            "tags := [13], custom := [14] }] } | { anchor := none, newest := none, ",
            "lowestAboveAnchor := none, lowestAboveBatch := none, threads := [], ",
            "items := [] } | { anchor := some 5, newest := some 6, ",
            "lowestAboveAnchor := some 7, lowestAboveBatch := some 8, ",
            "threads := [{ thread := 9, mark := 10, custom := 11 }, { thread := 10, ",
            "mark := 10, custom := 11 }, { thread := 9, mark := 10, custom := 11 }], ",
            "items := [{ id := 10, stored := true, thread := 12, tags := [13], ",
            "custom := [14] }, { id := 11, stored := true, thread := 12, tags := [13], ",
            "custom := [14] }, { id := 10, stored := true, thread := 12, tags := [13], ",
            "custom := [14] }] }"
        ),
        concat!(
            "{ anchor := some 5, newest := some 6, lowestAboveAnchor := some 7, ",
            "lowestAboveBatch := some 8, threads := [{ thread := 9, mark := 10, ",
            "custom := 11 }], items := [{ id := 10, stored := true, thread := 12, ",
            "tags := [13], custom := [14] }] } | { anchor := none, newest := none, ",
            "lowestAboveAnchor := none, lowestAboveBatch := none, threads := [], ",
            "items := [] } | { anchor := some 5, newest := some 6, ",
            "lowestAboveAnchor := some 7, lowestAboveBatch := some 8, ",
            "threads := [{ thread := 9, mark := 10, custom := 11 }, { thread := 10, ",
            "mark := 10, custom := 11 }, { thread := 9, mark := 10, custom := 11 }], ",
            "items := [{ id := 10, stored := true, thread := 12, tags := [13], ",
            "custom := [14] }, { id := 11, stored := true, thread := 12, tags := [13], ",
            "custom := [14] }, { id := 10, stored := true, thread := 12, tags := [13], ",
            "custom := [14] }] }"
        ),
        concat!(
            "{ anchor := none, newest := none, lowestAboveAnchor := none, ",
            "lowestAboveBatch := none, threads := [], items := [] } | { anchor := none, ",
            "newest := none, lowestAboveAnchor := none, lowestAboveBatch := none, ",
            "threads := [], items := [] }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn index_fill_view_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary3Index",
        &[
            "eq:Index.FillView:5:5",
            "repr:Index.FillView:5:5",
            "argument:Index.FillView:5:5",
            "default:Index.FillView:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6/7/8/9/10/11/12/13/14/15",
        concat!(
            "{ anchor := some 5, newest := some 6, lowestAboveAnchor := some 7, ",
            "space := { thread := 8, tag := 9, custom := 10 }, spaceNewest := some 9, ",
            "mark := 10, closed := (11, 12), items := [{ id := 12, stored := true, ",
            "thread := 14, tags := [15], custom := [16] }] } | { anchor := none, ",
            "newest := none, lowestAboveAnchor := none, space := { thread := 8, tag := 9, ",
            "custom := 10 }, spaceNewest := none, mark := 10, closed := (11, 12), ",
            "items := [] } | { anchor := some 5, newest := some 6, ",
            "lowestAboveAnchor := some 7, space := { thread := 8, tag := 9, custom := 10 }, ",
            "spaceNewest := some 9, mark := 10, closed := (11, 12), items := [{ id := 12, ",
            "stored := true, thread := 14, tags := [15], custom := [16] }, { id := 13, ",
            "stored := true, thread := 14, tags := [15], custom := [16] }, { id := 12, ",
            "stored := true, thread := 14, tags := [15], custom := [16] }] }"
        ),
        concat!(
            "{ anchor := some 5, newest := some 6, lowestAboveAnchor := some 7, ",
            "space := { thread := 8, tag := 9, custom := 10 }, spaceNewest := some 9, ",
            "mark := 10, closed := (11, 12), items := [{ id := 12, stored := true, ",
            "thread := 14, tags := [15], custom := [16] }] } | { anchor := none, ",
            "newest := none, lowestAboveAnchor := none, space := { thread := 8, tag := 9, ",
            "custom := 10 }, spaceNewest := none, mark := 10, closed := (11, 12), ",
            "items := [] } | { anchor := some 5, newest := some 6, ",
            "lowestAboveAnchor := some 7, space := { thread := 8, tag := 9, custom := 10 }, ",
            "spaceNewest := some 9, mark := 10, closed := (11, 12), items := [{ id := 12, ",
            "stored := true, thread := 14, tags := [15], custom := [16] }, { id := 13, ",
            "stored := true, thread := 14, tags := [15], custom := [16] }, { id := 12, ",
            "stored := true, thread := 14, tags := [15], custom := [16] }] }"
        ),
        concat!(
            "{ anchor := none, newest := none, lowestAboveAnchor := none, ",
            "space := { thread := 0, tag := 0, custom := 0 }, spaceNewest := none, ",
            "mark := 0, closed := (0, 0), items := [] } | { anchor := none, newest := none, ",
            "lowestAboveAnchor := none, space := { thread := 0, tag := 0, custom := 0 }, ",
            "spaceNewest := none, mark := 0, closed := (0, 0), items := [] }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn index_anchor_view_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary3Index",
        &[
            "eq:Index.AnchorView:5:5",
            "repr:Index.AnchorView:5:5",
            "argument:Index.AnchorView:5:5",
            "default:Index.AnchorView:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6",
        concat!(
            "{ anchor := some 5, newest := some 6, lowestAbove := some 7 } | ",
            "{ anchor := none, newest := none, lowestAbove := none }"
        ),
        concat!(
            "{ anchor := some 5, newest := some 6, lowestAbove := some 7 } | ",
            "{ anchor := none, newest := none, lowestAbove := none }"
        ),
        concat!(
            "{ anchor := none, newest := none, lowestAbove := none } | { anchor := none, ",
            "newest := none, lowestAbove := none }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn index_mark_view_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary3Index",
        &[
            "eq:Index.MarkView:5:5",
            "repr:Index.MarkView:5:5",
            "argument:Index.MarkView:5:5",
            "default:Index.MarkView:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6/7/8/9",
        concat!(
            "{ anchor := some 5, mark := 6, closed := [(7, 8)], holes := [(8, 9)] } | ",
            "{ anchor := none, mark := 6, closed := [], holes := [] } | { anchor := some 5, ",
            "mark := 6, closed := [(7, 8), (8, 8), (7, 8)], holes := [(8, 9), (9, 9), (8, ",
            "9)] }"
        ),
        concat!(
            "{ anchor := some 5, mark := 6, closed := [(7, 8)], holes := [(8, 9)] } | ",
            "{ anchor := none, mark := 6, closed := [], holes := [] } | { anchor := some 5, ",
            "mark := 6, closed := [(7, 8), (8, 8), (7, 8)], holes := [(8, 9), (9, 9), (8, ",
            "9)] }"
        ),
        concat!(
            "{ anchor := none, mark := 0, closed := [], holes := [] } | { anchor := none, ",
            "mark := 0, closed := [], holes := [] }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn index_start_view_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary3Index",
        &[
            "eq:Index.StartView:5:5",
            "repr:Index.StartView:5:5",
            "argument:Index.StartView:5:5",
            "default:Index.StartView:5:5",
        ],
    );
    let expected = [
        "0/1/2/3",
        concat!(
            "{ spaces := [{ thread := 5, tag := 6, custom := 7 }] } | { spaces := [] } | ",
            "{ spaces := [{ thread := 5, tag := 6, custom := 7 }, { thread := 6, tag := 6, ",
            "custom := 7 }, { thread := 5, tag := 6, custom := 7 }] }"
        ),
        concat!(
            "{ spaces := [{ thread := 5, tag := 6, custom := 7 }] } | { spaces := [] } | ",
            "{ spaces := [{ thread := 5, tag := 6, custom := 7 }, { thread := 6, tag := 6, ",
            "custom := 7 }, { thread := 5, tag := 6, custom := 7 }] }"
        ),
        "{ spaces := [] } | { spaces := [] }",
    ];
    assert_eq!(actual, expected);
}

#[test]
fn index_clear_view_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary3Index",
        &[
            "eq:Index.ClearView:5:5",
            "repr:Index.ClearView:5:5",
            "argument:Index.ClearView:5:5",
            "default:Index.ClearView:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6/7/8/9/10",
        concat!(
            "{ anchor := some 5, newest := some 6, threads := [{ thread := 7, mark := 8, ",
            "custom := 9 }], items := [{ id := 8, stored := true, thread := 10, ",
            "tags := [11], custom := [12] }] } | { anchor := none, newest := none, ",
            "threads := [], items := [] } | { anchor := some 5, newest := some 6, ",
            "threads := [{ thread := 7, mark := 8, custom := 9 }, { thread := 8, mark := 8, ",
            "custom := 9 }, { thread := 7, mark := 8, custom := 9 }], items := [{ id := 8, ",
            "stored := true, thread := 10, tags := [11], custom := [12] }, { id := 9, ",
            "stored := true, thread := 10, tags := [11], custom := [12] }, { id := 8, ",
            "stored := true, thread := 10, tags := [11], custom := [12] }] }"
        ),
        concat!(
            "{ anchor := some 5, newest := some 6, threads := [{ thread := 7, mark := 8, ",
            "custom := 9 }], items := [{ id := 8, stored := true, thread := 10, ",
            "tags := [11], custom := [12] }] } | { anchor := none, newest := none, ",
            "threads := [], items := [] } | { anchor := some 5, newest := some 6, ",
            "threads := [{ thread := 7, mark := 8, custom := 9 }, { thread := 8, mark := 8, ",
            "custom := 9 }, { thread := 7, mark := 8, custom := 9 }], items := [{ id := 8, ",
            "stored := true, thread := 10, tags := [11], custom := [12] }, { id := 9, ",
            "stored := true, thread := 10, tags := [11], custom := [12] }, { id := 8, ",
            "stored := true, thread := 10, tags := [11], custom := [12] }] }"
        ),
        concat!(
            "{ anchor := none, newest := none, threads := [], items := [] } | ",
            "{ anchor := none, newest := none, threads := [], items := [] }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn index_prim_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary3Index",
        &[
            "eq:Index.Prim:5:5",
            "repr:Index.Prim:5:5",
            "argument:Index.Prim:5:5",
            "match:Index.Prim:5:5",
            "default:Index.Prim:5:5",
        ],
    );
    let expected = [
        concat!(
            "0/1/2/3/4/5/6/7/8/9/10/11/12/13/14/15/16/17/18/19/20/21/22/23/24/25/26/27/28/29/",
            "30/31/32/33/34/35/36/37/38/39/40/41/42/43/44/45/46/47"
        ),
        concat!(
            "SyncCore.Index.Prim.add { thread := 5, tag := 6, custom := 7 } 6 7 | ",
            "SyncCore.Index.Prim.addEverywhere 5 6 | ",
            "SyncCore.Index.Prim.addIn { thread := 5, tag := 6, custom := 7 } 6 7 | ",
            "SyncCore.Index.Prim.addThreadEverywhere 5 6 7 8 | ",
            "SyncCore.Index.Prim.addThreadTags 5 6 7 8 | ",
            "SyncCore.Index.Prim.removeEverywhere 5 6 | ",
            "SyncCore.Index.Prim.removeThreadEverywhere 5 6 7 8 | ",
            "SyncCore.Index.Prim.removeIn { thread := 5, tag := 6, custom := 7 } 6 7 | ",
            "SyncCore.Index.Prim.removeWritten 5 6 | SyncCore.Index.Prim.setAnchor 5 | ",
            "SyncCore.Index.Prim.setMark 5 6 | SyncCore.Index.Prim.noteStored 5 | ",
            "SyncCore.Index.Prim.noteDeleted 5 | SyncCore.Index.Prim.noteCleared | ",
            "SyncCore.Index.Prim.dropMarks 5"
        ),
        concat!(
            "(SyncCore.Index.Prim.add { thread := 5, tag := 6, custom := 7 } 6 7) | ",
            "(SyncCore.Index.Prim.addEverywhere 5 6) | ",
            "(SyncCore.Index.Prim.addIn { thread := 5, tag := 6, custom := 7 } 6 7) | ",
            "(SyncCore.Index.Prim.addThreadEverywhere 5 6 7 8) | ",
            "(SyncCore.Index.Prim.addThreadTags 5 6 7 8) | ",
            "(SyncCore.Index.Prim.removeEverywhere 5 6) | ",
            "(SyncCore.Index.Prim.removeThreadEverywhere 5 6 7 8) | ",
            "(SyncCore.Index.Prim.removeIn { thread := 5, tag := 6, custom := 7 } 6 7) | ",
            "(SyncCore.Index.Prim.removeWritten 5 6) | (SyncCore.Index.Prim.setAnchor 5) | ",
            "(SyncCore.Index.Prim.setMark 5 6) | (SyncCore.Index.Prim.noteStored 5) | ",
            "(SyncCore.Index.Prim.noteDeleted 5) | (SyncCore.Index.Prim.noteCleared) | ",
            "(SyncCore.Index.Prim.dropMarks 5)"
        ),
        concat!(
            "add,addEverywhere,addIn,addThreadEverywhere,addThreadTags,removeEverywhere,",
            "removeThreadEverywhere,removeIn,removeWritten,setAnchor,setMark,noteStored,",
            "noteDeleted,noteCleared,dropMarks"
        ),
        concat!(
            "SyncCore.Index.Prim.add { thread := 0, tag := 0, custom := 0 } 0 0 | ",
            "SyncCore.Index.Prim.add { thread := 0, tag := 0, custom := 0 } 0 0"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn index_id_range_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary3Index",
        &[
            "eq:Index.IdRange:5:5",
            "repr:Index.IdRange:5:5",
            "argument:Index.IdRange:5:5",
            "default:Index.IdRange:5:5",
        ],
    );
    let expected = [
        "0/1/2",
        "{ lo := 5, hi := 6 }",
        "{ lo := 5, hi := 6 }",
        "{ lo := 0, hi := 0 } | { lo := 0, hi := 0 }",
    ];
    assert_eq!(actual, expected);
}

#[test]
fn index_fill_read_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary3Index",
        &[
            "eq:Index.FillRead:5:5",
            "repr:Index.FillRead:5:5",
            "argument:Index.FillRead:5:5",
            "default:Index.FillRead:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6/7/8/9/10/11/12/13/14",
        concat!(
            "{ anchor := some 5, newest := some 6, lowestAboveAnchor := some 7, ",
            "space := { thread := 8, tag := 9, custom := 10 }, spaceNewest := some 9, ",
            "mark := 10, closed := { lo := 11, hi := 12 }, items := [{ id := 12, ",
            "stored := true, thread := 14, tags := [15], custom := [16] }] } | ",
            "{ anchor := none, newest := none, lowestAboveAnchor := none, ",
            "space := { thread := 8, tag := 9, custom := 10 }, spaceNewest := none, ",
            "mark := 10, closed := { lo := 11, hi := 12 }, items := [] } | ",
            "{ anchor := some 5, newest := some 6, lowestAboveAnchor := some 7, ",
            "space := { thread := 8, tag := 9, custom := 10 }, spaceNewest := some 9, ",
            "mark := 10, closed := { lo := 11, hi := 12 }, items := [{ id := 12, ",
            "stored := true, thread := 14, tags := [15], custom := [16] }, { id := 13, ",
            "stored := true, thread := 14, tags := [15], custom := [16] }, { id := 12, ",
            "stored := true, thread := 14, tags := [15], custom := [16] }] }"
        ),
        concat!(
            "{ anchor := some 5, newest := some 6, lowestAboveAnchor := some 7, ",
            "space := { thread := 8, tag := 9, custom := 10 }, spaceNewest := some 9, ",
            "mark := 10, closed := { lo := 11, hi := 12 }, items := [{ id := 12, ",
            "stored := true, thread := 14, tags := [15], custom := [16] }] } | ",
            "{ anchor := none, newest := none, lowestAboveAnchor := none, ",
            "space := { thread := 8, tag := 9, custom := 10 }, spaceNewest := none, ",
            "mark := 10, closed := { lo := 11, hi := 12 }, items := [] } | ",
            "{ anchor := some 5, newest := some 6, lowestAboveAnchor := some 7, ",
            "space := { thread := 8, tag := 9, custom := 10 }, spaceNewest := some 9, ",
            "mark := 10, closed := { lo := 11, hi := 12 }, items := [{ id := 12, ",
            "stored := true, thread := 14, tags := [15], custom := [16] }, { id := 13, ",
            "stored := true, thread := 14, tags := [15], custom := [16] }, { id := 12, ",
            "stored := true, thread := 14, tags := [15], custom := [16] }] }"
        ),
        concat!(
            "{ anchor := none, newest := none, lowestAboveAnchor := none, ",
            "space := { thread := 0, tag := 0, custom := 0 }, spaceNewest := none, ",
            "mark := 0, closed := { lo := 0, hi := 0 }, items := [] } | { anchor := none, ",
            "newest := none, lowestAboveAnchor := none, space := { thread := 0, tag := 0, ",
            "custom := 0 }, spaceNewest := none, mark := 0, closed := { lo := 0, hi := 0 }, ",
            "items := [] }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn index_mark_read_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary3Index",
        &[
            "eq:Index.MarkRead:5:5",
            "repr:Index.MarkRead:5:5",
            "argument:Index.MarkRead:5:5",
            "default:Index.MarkRead:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6/7/8/9",
        concat!(
            "{ anchor := some 5, mark := 6, closed := [{ lo := 7, hi := 8 }], ",
            "holes := [{ lo := 8, hi := 9 }] } | { anchor := none, mark := 6, closed := [], ",
            "holes := [] } | { anchor := some 5, mark := 6, closed := [{ lo := 7, hi := 8 }, ",
            "{ lo := 8, hi := 8 }, { lo := 7, hi := 8 }], holes := [{ lo := 8, hi := 9 }, ",
            "{ lo := 9, hi := 9 }, { lo := 8, hi := 9 }] }"
        ),
        concat!(
            "{ anchor := some 5, mark := 6, closed := [{ lo := 7, hi := 8 }], ",
            "holes := [{ lo := 8, hi := 9 }] } | { anchor := none, mark := 6, closed := [], ",
            "holes := [] } | { anchor := some 5, mark := 6, closed := [{ lo := 7, hi := 8 }, ",
            "{ lo := 8, hi := 8 }, { lo := 7, hi := 8 }], holes := [{ lo := 8, hi := 9 }, ",
            "{ lo := 9, hi := 9 }, { lo := 8, hi := 9 }] }"
        ),
        concat!(
            "{ anchor := none, mark := 0, closed := [], holes := [] } | { anchor := none, ",
            "mark := 0, closed := [], holes := [] }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn ranges_cut_holes_and_items_name_their_spaces() {
    let actual = common::run("Boundary3Index", &["ranges:5"]);
    let expected = [concat!(
        "[1-2,14-20] ; [1-2,5-6,8-9] ; [] ; 4.0.0,4.1.0,0.0.3,0.1.3,4.0.3,4.1.3,",
        "0.1.0 ; 0.0.6"
    )];
    assert_eq!(actual, expected);
}

#[test]
fn anchor_writes_raise_and_thread_marks_need_cover() {
    let actual = common::run("Boundary3Index", &["anchor:5"]);
    let expected = [concat!(
        "[anchor=9] ; [] ; [anchor=7, anchor=20] ; [anchor=20] ; [mark(2,",
        "8)] ; [] ; [] ; []"
    )];
    assert_eq!(actual, expected);
}

#[test]
fn out_of_order_stores_hole_below_each_new_message() {
    let actual = common::run("Boundary3Index", &["random:5"]);
    let expected = [concat!(
        "[anchor=8, A(0.0.0,9,5), +6] ; [A(0.0.0,1,5), +6, A(4.0.0,1,5), A(4.1.0,1,5), ",
        "A(0.1.0,1,5)] ; [A(0.0.0,6,2), +3] ; [A(0.0.0,2,1), +2, anchor=2] ; [A(0.0.0,1,",
        "0), +1]"
    )];
    assert_eq!(actual, expected);
}

#[test]
fn in_order_delivery_holes_the_gap_and_moves_the_anchor() {
    let actual = common::run("Boundary3Index", &["inorder:5"]);
    let expected = [concat!(
        "[anchor=4] ; [E(1,6), A(4.0.0,3,6), G(4,0,1,6), +7, anchor=9, RE(9,T)] ; [RE(6,",
        "8), +8, anchor=8, anchor=11] ; [+8, anchor=10] ; [E(1,6), +7, anchor=7, ",
        "anchor=24]"
    )];
    assert_eq!(actual, expected);
}

#[test]
fn dialog_top_stores_hole_and_reopen_above_the_anchor() {
    let actual = common::run("Boundary3Index", &["upper:5"]);
    let expected = [concat!(
        "[anchor=4] ; [A(0.0.0,1,0), +1, RE(1,T)] ; [A(0.0.0,2,1), +2, RE(2,T), ",
        "anchor=2] ; [anchor=2, RE(9,T)] ; [anchor=6, A(0.0.0,7,7), +8] ; [A(0.0.0,1,2), ",
        "+3, RE(3,T)]"
    )];
    assert_eq!(actual, expected);
}

#[test]
fn fill_stores_hole_below_the_page_from_the_floor() {
    let actual = common::run("Boundary3Index", &["fill:5"]);
    let expected = [concat!(
        "[anchor=4, +9, A(0.0.0,5,7), A(0.1.0,5,7)] ; [anchor=9, +7, +10, A(0.0.0,10,4), ",
        "anchor=10] ; [A(0.0.0,1,0)] ; [+35, A(0.0.0,1,29)] ; [+11, A(0.0.0,3,10), ",
        "A(4.1.0,3,10), A(0.1.0,3,10), I(4.0.0,9,9)] ; [+3, I(4.0.0,3,0), ",
        "anchor=3] ; [+5, A(0.0.0,1,2)] ; [I(4.0.0,1,0)] ; [A(0.0.0,10,0)]"
    )];
    assert_eq!(actual, expected);
}

#[test]
fn clears_note_deletions_and_hole_what_was_known() {
    let actual = common::run("Boundary3Index", &["clear:5"]);
    let expected = [concat!(
        "[clear, drop 0] ; [clear, RE(1,5), RW(1,5), drop 0, anchor=5] ; [clear, RE(1,",
        "5), RW(1,5), drop 0, anchor=9] ; [drop 0, E(1,9), A(4.0.0,1,9), G(4,0,1,9), ",
        "clear] ; [drop 0, E(1,0), clear] ; [drop 4, A(0.0.0,6,8), A(4.0.0,6,8), A(4.1.0,",
        "6,8), A(0.1.0,6,8), A(0.0.0,6,8), A(4.0.0,6,8), -8, -6] ; [drop 4]"
    )];
    assert_eq!(actual, expected);
}

#[test]
fn holes_are_added_and_closed_per_space_shape() {
    let actual = common::run("Boundary3Index", &["holes:4"]);
    let expected = [concat!(
        "[] ; [E(1,2)] ; [T(4,0,1,2)] ; [I(4.1.0,1,2)] ; [I(0.0.3,1,2)] ; [E(1,9), ",
        "A(4.0.0,8,9), G(4,0,1,9), A(0.0.3,1,9), G(0,3,1,9)] ; [] ; [RE(1,2)] ; [RT(4,0,",
        "1,2)] ; [RI(4.1.0,1,2)] ; [RI(0.0.3,1,2)]"
    )];
    assert_eq!(actual, expected);
}

#[test]
fn history_start_retag_and_sent_message_writes() {
    let actual = common::run("Boundary3Index", &["start:5"]);
    let expected = [concat!(
        "[RE(1,4), RI(4.0.0,1,4), RI(0.1.0,1,4)] ; [RT(4,0,1,4)] ; [A(0.1.0,3,8), ",
        "A(4.0.0,3,8)] ; [] ; [] ; [] ; [+9] ; [A(0.0.0,3,8), +9] ; [A(0.0.0,1,4), ",
        "+5] ; [] ; [] ; []"
    )];
    assert_eq!(actual, expected);
}
