mod common;

#[test]
fn writes_l1_call_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary3Writes",
        &[
            "eq:Writes.L1Call:5:5",
            "repr:Writes.L1Call:5:5",
            "argument:Writes.L1Call:5:5",
            "match:Writes.L1Call:5:5",
            "default:Writes.L1Call:5:5",
        ],
    );
    let expected = [
        concat!(
            "0/1/2/3/4/5/6/7/8/9/10/11/12/13/14/15/16/17/18/19/20/21/22/23/24/25/26/27/28/29/",
            "30/31/32/33/34/35/36/37/38/39/40/41/42/43/44/45/46/47"
        ),
        concat!(
            "SyncCore.Writes.L1Call.storeUpper [5] | SyncCore.Writes.L1Call.storeUpper [] | ",
            "SyncCore.Writes.L1Call.storeUpper [5, 6, 5] | ",
            "SyncCore.Writes.L1Call.addHole { thread := 5, tag := 6, custom := 7 } 6 7 | ",
            "SyncCore.Writes.L1Call.addHoleEverywhere 5 6 | ",
            "SyncCore.Writes.L1Call.setAnchor 5 | ",
            "SyncCore.Writes.L1Call.storeFill { thread := 5, tag := 6, custom := 7 } [6] (7, ",
            "8) | SyncCore.Writes.L1Call.storeFill { thread := 5, tag := 6, ",
            "custom := 7 } [] (7, 8) | SyncCore.Writes.L1Call.storeFill { thread := 5, ",
            "tag := 6, custom := 7 } [6, 7, 6] (7, 8) | ",
            "SyncCore.Writes.L1Call.deleteIds [5] | SyncCore.Writes.L1Call.deleteIds [] | ",
            "SyncCore.Writes.L1Call.deleteIds [5, 6, 5] | ",
            "SyncCore.Writes.L1Call.markUnverified [5] | ",
            "SyncCore.Writes.L1Call.markUnverified [] | ",
            "SyncCore.Writes.L1Call.markUnverified [5, 6, 5] | ",
            "SyncCore.Writes.L1Call.closeRange { thread := 5, tag := 6, custom := 7 } 6 7 | ",
            "SyncCore.Writes.L1Call.raiseMark 5 [(6, 7)] 7 | ",
            "SyncCore.Writes.L1Call.raiseMark 5 [] 7 | ",
            "SyncCore.Writes.L1Call.raiseMark 5 [(6, 7), (7, 7), (6, 7)] 7 | ",
            "SyncCore.Writes.L1Call.storeRandom [5] | ",
            "SyncCore.Writes.L1Call.storeRandom [] | SyncCore.Writes.L1Call.storeRandom [5, ",
            "6, 5] | SyncCore.Writes.L1Call.deleteAsReceived [5] | ",
            "SyncCore.Writes.L1Call.deleteAsReceived [] | ",
            "SyncCore.Writes.L1Call.deleteAsReceived [5, 6, 5] | ",
            "SyncCore.Writes.L1Call.dropAnchor | SyncCore.Writes.L1Call.markUnverifiedAll"
        ),
        concat!(
            "(SyncCore.Writes.L1Call.storeUpper [5]) | ",
            "(SyncCore.Writes.L1Call.storeUpper []) | (SyncCore.Writes.L1Call.storeUpper [5, ",
            "6, 5]) | (SyncCore.Writes.L1Call.addHole { thread := 5, tag := 6, ",
            "custom := 7 } 6 7) | (SyncCore.Writes.L1Call.addHoleEverywhere 5 6) | ",
            "(SyncCore.Writes.L1Call.setAnchor 5) | ",
            "(SyncCore.Writes.L1Call.storeFill { thread := 5, tag := 6, ",
            "custom := 7 } [6] (7, 8)) | (SyncCore.Writes.L1Call.storeFill { thread := 5, ",
            "tag := 6, custom := 7 } [] (7, 8)) | ",
            "(SyncCore.Writes.L1Call.storeFill { thread := 5, tag := 6, custom := 7 } [6, 7, ",
            "6] (7, 8)) | (SyncCore.Writes.L1Call.deleteIds [5]) | ",
            "(SyncCore.Writes.L1Call.deleteIds []) | (SyncCore.Writes.L1Call.deleteIds [5, ",
            "6, 5]) | (SyncCore.Writes.L1Call.markUnverified [5]) | ",
            "(SyncCore.Writes.L1Call.markUnverified []) | ",
            "(SyncCore.Writes.L1Call.markUnverified [5, 6, 5]) | ",
            "(SyncCore.Writes.L1Call.closeRange { thread := 5, tag := 6, ",
            "custom := 7 } 6 7) | (SyncCore.Writes.L1Call.raiseMark 5 [(6, 7)] 7) | ",
            "(SyncCore.Writes.L1Call.raiseMark 5 [] 7) | ",
            "(SyncCore.Writes.L1Call.raiseMark 5 [(6, 7), (7, 7), (6, 7)] 7) | ",
            "(SyncCore.Writes.L1Call.storeRandom [5]) | ",
            "(SyncCore.Writes.L1Call.storeRandom []) | ",
            "(SyncCore.Writes.L1Call.storeRandom [5, 6, 5]) | ",
            "(SyncCore.Writes.L1Call.deleteAsReceived [5]) | ",
            "(SyncCore.Writes.L1Call.deleteAsReceived []) | ",
            "(SyncCore.Writes.L1Call.deleteAsReceived [5, 6, 5]) | ",
            "(SyncCore.Writes.L1Call.dropAnchor) | (SyncCore.Writes.L1Call.markUnverifiedAll)"
        ),
        concat!(
            "storeUpper,addHole,addHoleEverywhere,setAnchor,storeFill,deleteIds,",
            "markUnverified,closeRange,raiseMark,storeRandom,deleteAsReceived,dropAnchor,",
            "markUnverifiedAll"
        ),
        "SyncCore.Writes.L1Call.storeUpper [] | SyncCore.Writes.L1Call.storeUpper []",
    ];
    assert_eq!(actual, expected);
}

#[test]
fn writes_write_step_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary3Writes",
        &[
            "eq:Writes.WriteStep:5:5",
            "repr:Writes.WriteStep:5:5",
            "argument:Writes.WriteStep:5:5",
            "match:Writes.WriteStep:5:5",
            "default:Writes.WriteStep:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6/7/8/9/10/11/12/13",
        concat!(
            "SyncCore.Writes.WriteStep.call (SyncCore.Writes.L1Call.storeUpper [5]) | ",
            "SyncCore.Writes.WriteStep.closeFill { thread := 5, tag := 6, ",
            "custom := 7 } [6] (7, 8) 8 true | ",
            "SyncCore.Writes.WriteStep.closeFill { thread := 5, tag := 6, ",
            "custom := 7 } [] (7, 8) 8 false | ",
            "SyncCore.Writes.WriteStep.closeFill { thread := 5, tag := 6, custom := 7 } [6, ",
            "7, 6] (7, 8) 8 true | SyncCore.Writes.WriteStep.raiseOverMainHoles 5"
        ),
        concat!(
            "(SyncCore.Writes.WriteStep.call (SyncCore.Writes.L1Call.storeUpper [5])) | ",
            "(SyncCore.Writes.WriteStep.closeFill { thread := 5, tag := 6, ",
            "custom := 7 } [6] (7, 8) 8 true) | ",
            "(SyncCore.Writes.WriteStep.closeFill { thread := 5, tag := 6, ",
            "custom := 7 } [] (7, 8) 8 false) | ",
            "(SyncCore.Writes.WriteStep.closeFill { thread := 5, tag := 6, custom := 7 } [6, ",
            "7, 6] (7, 8) 8 true) | (SyncCore.Writes.WriteStep.raiseOverMainHoles 5)"
        ),
        "call,closeFill,raiseOverMainHoles",
        concat!(
            "SyncCore.Writes.WriteStep.call (SyncCore.Writes.L1Call.storeUpper []) | ",
            "SyncCore.Writes.WriteStep.call (SyncCore.Writes.L1Call.storeUpper [])"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn writes_top_view_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary3Writes",
        &[
            "eq:Writes.TopView:5:5",
            "repr:Writes.TopView:5:5",
            "argument:Writes.TopView:5:5",
            "default:Writes.TopView:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4",
        concat!(
            "{ anchor := some 5, lowestAbove := some 6 } | { anchor := none, ",
            "lowestAbove := none }"
        ),
        concat!(
            "{ anchor := some 5, lowestAbove := some 6 } | { anchor := none, ",
            "lowestAbove := none }"
        ),
        concat!(
            "{ anchor := none, lowestAbove := none } | { anchor := none, ",
            "lowestAbove := none }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn writes_top_args_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary3Writes",
        &[
            "eq:Writes.TopArgs:5:5",
            "repr:Writes.TopArgs:5:5",
            "argument:Writes.TopArgs:5:5",
            "default:Writes.TopArgs:5:5",
        ],
    );
    let expected = [
        "0/1/2/3",
        concat!(
            "{ top := 5, confirms := true, newState := true } | { top := 5, ",
            "confirms := false, newState := false }"
        ),
        concat!(
            "{ top := 5, confirms := true, newState := true } | { top := 5, ",
            "confirms := false, newState := false }"
        ),
        concat!(
            "{ top := 0, confirms := false, newState := false } | { top := 0, ",
            "confirms := false, newState := false }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn writes_fill_commit_view_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary3Writes",
        &[
            "eq:Writes.FillCommitView:5:5",
            "repr:Writes.FillCommitView:5:5",
            "argument:Writes.FillCommitView:5:5",
            "default:Writes.FillCommitView:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6/7/8/9/10/11/12/13/14/15/16/17/18/19/20/21/22/23/24/25/26/27",
        concat!(
            "{ gapMoved := true, invalidated := true, shapeOk := true, filled := (8, 9), ",
            "reconciles := true, cands := some [10], batch := [11], confirmed := true, ",
            "answer := [13], next := 14, sp := { thread := 15, tag := 16, custom := 17 }, ",
            "page := [16], gone := [17], newestAtSend := 18, reopened := [19] } | ",
            "{ gapMoved := false, invalidated := false, shapeOk := false, filled := (8, 9), ",
            "reconciles := false, cands := none, batch := [], confirmed := false, ",
            "answer := [], next := 14, sp := { thread := 15, tag := 16, custom := 17 }, ",
            "page := [], gone := [], newestAtSend := 18, reopened := [] } | ",
            "{ gapMoved := true, invalidated := true, shapeOk := true, filled := (8, 9), ",
            "reconciles := true, cands := some [10], batch := [11, 12, 11], ",
            "confirmed := true, answer := [13, 14, 13], next := 14, sp := { thread := 15, ",
            "tag := 16, custom := 17 }, page := [16, 17, 16], gone := [17, 18, 17], ",
            "newestAtSend := 18, reopened := [19, 20, 19] }"
        ),
        concat!(
            "{ gapMoved := true, invalidated := true, shapeOk := true, filled := (8, 9), ",
            "reconciles := true, cands := some [10], batch := [11], confirmed := true, ",
            "answer := [13], next := 14, sp := { thread := 15, tag := 16, custom := 17 }, ",
            "page := [16], gone := [17], newestAtSend := 18, reopened := [19] } | ",
            "{ gapMoved := false, invalidated := false, shapeOk := false, filled := (8, 9), ",
            "reconciles := false, cands := none, batch := [], confirmed := false, ",
            "answer := [], next := 14, sp := { thread := 15, tag := 16, custom := 17 }, ",
            "page := [], gone := [], newestAtSend := 18, reopened := [] } | ",
            "{ gapMoved := true, invalidated := true, shapeOk := true, filled := (8, 9), ",
            "reconciles := true, cands := some [10], batch := [11, 12, 11], ",
            "confirmed := true, answer := [13, 14, 13], next := 14, sp := { thread := 15, ",
            "tag := 16, custom := 17 }, page := [16, 17, 16], gone := [17, 18, 17], ",
            "newestAtSend := 18, reopened := [19, 20, 19] }"
        ),
        concat!(
            "{ gapMoved := false, invalidated := false, shapeOk := false, filled := (0, 0), ",
            "reconciles := false, cands := none, batch := [], confirmed := false, ",
            "answer := [], next := 0, sp := { thread := 0, tag := 0, custom := 0 }, ",
            "page := [], gone := [], newestAtSend := 0, reopened := [] } | ",
            "{ gapMoved := false, invalidated := false, shapeOk := false, filled := (0, 0), ",
            "reconciles := false, cands := none, batch := [], confirmed := false, ",
            "answer := [], next := 0, sp := { thread := 0, tag := 0, custom := 0 }, ",
            "page := [], gone := [], newestAtSend := 0, reopened := [] }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn writes_fill_outcome_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary3Writes",
        &[
            "eq:Writes.FillOutcome:5:5",
            "repr:Writes.FillOutcome:5:5",
            "argument:Writes.FillOutcome:5:5",
            "match:Writes.FillOutcome:5:5",
            "default:Writes.FillOutcome:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6/7/8/9",
        concat!(
            "SyncCore.Writes.FillOutcome.guarded | SyncCore.Writes.FillOutcome.raced | ",
            "SyncCore.Writes.FillOutcome.stale [SyncCore.Writes.WriteStep.call (SyncCore.Writes.L1Call.dropAnchor)] | ",
            "SyncCore.Writes.FillOutcome.stale [] | ",
            "SyncCore.Writes.FillOutcome.stale [SyncCore.Writes.WriteStep.call (SyncCore.Writes.L1Call.dropAnchor), ",
            "SyncCore.Writes.WriteStep.call (SyncCore.Writes.L1Call.storeUpper [5]), ",
            "SyncCore.Writes.WriteStep.call (SyncCore.Writes.L1Call.dropAnchor)] | ",
            "SyncCore.Writes.FillOutcome.applied [SyncCore.Writes.WriteStep.call (SyncCore.Writes.L1Call.dropAnchor)] | ",
            "SyncCore.Writes.FillOutcome.applied [] | ",
            "SyncCore.Writes.FillOutcome.applied [SyncCore.Writes.WriteStep.call (SyncCore.Writes.L1Call.dropAnchor), ",
            "SyncCore.Writes.WriteStep.call (SyncCore.Writes.L1Call.storeUpper [5]), ",
            "SyncCore.Writes.WriteStep.call (SyncCore.Writes.L1Call.dropAnchor)]"
        ),
        concat!(
            "(SyncCore.Writes.FillOutcome.guarded) | (SyncCore.Writes.FillOutcome.raced) | ",
            "(SyncCore.Writes.FillOutcome.stale [SyncCore.Writes.WriteStep.call (SyncCore.Writes.L1Call.dropAnchor)]) | ",
            "(SyncCore.Writes.FillOutcome.stale []) | ",
            "(SyncCore.Writes.FillOutcome.stale [SyncCore.Writes.WriteStep.call (SyncCore.Writes.L1Call.dropAnchor), ",
            "SyncCore.Writes.WriteStep.call (SyncCore.Writes.L1Call.storeUpper [5]), ",
            "SyncCore.Writes.WriteStep.call (SyncCore.Writes.L1Call.dropAnchor)]) | ",
            "(SyncCore.Writes.FillOutcome.applied [SyncCore.Writes.WriteStep.call (SyncCore.Writes.L1Call.dropAnchor)]) | ",
            "(SyncCore.Writes.FillOutcome.applied []) | ",
            "(SyncCore.Writes.FillOutcome.applied [SyncCore.Writes.WriteStep.call (SyncCore.Writes.L1Call.dropAnchor), ",
            "SyncCore.Writes.WriteStep.call (SyncCore.Writes.L1Call.storeUpper [5]), ",
            "SyncCore.Writes.WriteStep.call (SyncCore.Writes.L1Call.dropAnchor)])"
        ),
        "guarded,raced,stale,applied",
        "SyncCore.Writes.FillOutcome.guarded | SyncCore.Writes.FillOutcome.guarded",
    ];
    assert_eq!(actual, expected);
}

#[test]
fn writes_close_view_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary3Writes",
        &[
            "eq:Writes.CloseView:5:5",
            "repr:Writes.CloseView:5:5",
            "argument:Writes.CloseView:5:5",
            "default:Writes.CloseView:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4",
        concat!(
            "{ proven := 5, keptHoles := [(6, 7)] } | { proven := 5, keptHoles := [] } | ",
            "{ proven := 5, keptHoles := [(6, 7), (7, 7), (6, 7)] }"
        ),
        concat!(
            "{ proven := 5, keptHoles := [(6, 7)] } | { proven := 5, keptHoles := [] } | ",
            "{ proven := 5, keptHoles := [(6, 7), (7, 7), (6, 7)] }"
        ),
        "{ proven := 0, keptHoles := [] } | { proven := 0, keptHoles := [] }",
    ];
    assert_eq!(actual, expected);
}

#[test]
fn writes_raise_view_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary3Writes",
        &[
            "eq:Writes.RaiseView:5:5",
            "repr:Writes.RaiseView:5:5",
            "argument:Writes.RaiseView:5:5",
            "default:Writes.RaiseView:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5",
        concat!(
            "{ anchor := some 5, passed := [(6, 7)] } | { anchor := none, passed := [] } | ",
            "{ anchor := some 5, passed := [(6, 7), (7, 7), (6, 7)] }"
        ),
        concat!(
            "{ anchor := some 5, passed := [(6, 7)] } | { anchor := none, passed := [] } | ",
            "{ anchor := some 5, passed := [(6, 7), (7, 7), (6, 7)] }"
        ),
        "{ anchor := none, passed := [] } | { anchor := none, passed := [] }",
    ];
    assert_eq!(actual, expected);
}

#[test]
fn writes_reset_view_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary3Writes",
        &[
            "eq:Writes.ResetView:5:5",
            "repr:Writes.ResetView:5:5",
            "argument:Writes.ResetView:5:5",
            "default:Writes.ResetView:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6/7",
        concat!(
            "{ anchor := some 5, newest := some 6, above := [7] } | { anchor := none, ",
            "newest := none, above := [] } | { anchor := some 5, newest := some 6, ",
            "above := [7, 8, 7] }"
        ),
        concat!(
            "{ anchor := some 5, newest := some 6, above := [7] } | { anchor := none, ",
            "newest := none, above := [] } | { anchor := some 5, newest := some 6, ",
            "above := [7, 8, 7] }"
        ),
        concat!(
            "{ anchor := none, newest := none, above := [] } | { anchor := none, ",
            "newest := none, above := [] }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn writes_reset_args_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary3Writes",
        &[
            "eq:Writes.ResetArgs:5:5",
            "repr:Writes.ResetArgs:5:5",
            "argument:Writes.ResetArgs:5:5",
            "match:Writes.ResetArgs:5:5",
            "default:Writes.ResetArgs:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6/7/8/9/10/11/12/13/14/15/16/17/18/19/20/21/22/23/24/25",
        concat!(
            "SyncCore.Writes.ResetArgs.unlisted true | ",
            "SyncCore.Writes.ResetArgs.unlisted false | ",
            "SyncCore.Writes.ResetArgs.chat 5 [6] true | ",
            "SyncCore.Writes.ResetArgs.chat 5 [] false | ",
            "SyncCore.Writes.ResetArgs.chat 5 [6, 7, 6] true | ",
            "SyncCore.Writes.ResetArgs.channelPast 5 [6] | ",
            "SyncCore.Writes.ResetArgs.channelPast 5 [] | ",
            "SyncCore.Writes.ResetArgs.channelPast 5 [6, 7, 6] | ",
            "SyncCore.Writes.ResetArgs.channelAt 5 [6] | ",
            "SyncCore.Writes.ResetArgs.channelAt 5 [] | ",
            "SyncCore.Writes.ResetArgs.channelAt 5 [6, 7, 6] | ",
            "SyncCore.Writes.ResetArgs.channelMoved 5 [6] true true | ",
            "SyncCore.Writes.ResetArgs.channelMoved 5 [] false false | ",
            "SyncCore.Writes.ResetArgs.channelMoved 5 [6, 7, 6] true true | ",
            "SyncCore.Writes.ResetArgs.channelNoTop"
        ),
        concat!(
            "(SyncCore.Writes.ResetArgs.unlisted true) | ",
            "(SyncCore.Writes.ResetArgs.unlisted false) | ",
            "(SyncCore.Writes.ResetArgs.chat 5 [6] true) | ",
            "(SyncCore.Writes.ResetArgs.chat 5 [] false) | ",
            "(SyncCore.Writes.ResetArgs.chat 5 [6, 7, 6] true) | ",
            "(SyncCore.Writes.ResetArgs.channelPast 5 [6]) | ",
            "(SyncCore.Writes.ResetArgs.channelPast 5 []) | ",
            "(SyncCore.Writes.ResetArgs.channelPast 5 [6, 7, 6]) | ",
            "(SyncCore.Writes.ResetArgs.channelAt 5 [6]) | ",
            "(SyncCore.Writes.ResetArgs.channelAt 5 []) | ",
            "(SyncCore.Writes.ResetArgs.channelAt 5 [6, 7, 6]) | ",
            "(SyncCore.Writes.ResetArgs.channelMoved 5 [6] true true) | ",
            "(SyncCore.Writes.ResetArgs.channelMoved 5 [] false false) | ",
            "(SyncCore.Writes.ResetArgs.channelMoved 5 [6, 7, 6] true true) | ",
            "(SyncCore.Writes.ResetArgs.channelNoTop)"
        ),
        "unlisted,chat,channelPast,channelAt,channelMoved,channelNoTop",
        concat!(
            "SyncCore.Writes.ResetArgs.unlisted false | ",
            "SyncCore.Writes.ResetArgs.unlisted false"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn writes_reset_write_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary3Writes",
        &[
            "eq:Writes.ResetWrite:5:5",
            "repr:Writes.ResetWrite:5:5",
            "argument:Writes.ResetWrite:5:5",
            "default:Writes.ResetWrite:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6/7/8/9/10/11/12/13/14/15",
        concat!(
            "{ holes := [SyncCore.Writes.L1Call.storeUpper [5]], ",
            "tops := [SyncCore.Writes.L1Call.storeUpper [6]], ",
            "tail := [SyncCore.Writes.L1Call.storeUpper [7]], ",
            "anchor := [SyncCore.Writes.L1Call.storeUpper [8]], ",
            "close := [SyncCore.Writes.L1Call.storeUpper [9]] } | { holes := [], tops := [], ",
            "tail := [], anchor := [], close := [] } | ",
            "{ holes := [SyncCore.Writes.L1Call.storeUpper [5], ",
            "SyncCore.Writes.L1Call.storeUpper [], SyncCore.Writes.L1Call.storeUpper [5]], ",
            "tops := [SyncCore.Writes.L1Call.storeUpper [6], ",
            "SyncCore.Writes.L1Call.storeUpper [], SyncCore.Writes.L1Call.storeUpper [6]], ",
            "tail := [SyncCore.Writes.L1Call.storeUpper [7], ",
            "SyncCore.Writes.L1Call.storeUpper [], SyncCore.Writes.L1Call.storeUpper [7]], ",
            "anchor := [SyncCore.Writes.L1Call.storeUpper [8], ",
            "SyncCore.Writes.L1Call.storeUpper [], SyncCore.Writes.L1Call.storeUpper [8]], ",
            "close := [SyncCore.Writes.L1Call.storeUpper [9], ",
            "SyncCore.Writes.L1Call.storeUpper [], SyncCore.Writes.L1Call.storeUpper [9]] }"
        ),
        concat!(
            "{ holes := [SyncCore.Writes.L1Call.storeUpper [5]], ",
            "tops := [SyncCore.Writes.L1Call.storeUpper [6]], ",
            "tail := [SyncCore.Writes.L1Call.storeUpper [7]], ",
            "anchor := [SyncCore.Writes.L1Call.storeUpper [8]], ",
            "close := [SyncCore.Writes.L1Call.storeUpper [9]] } | { holes := [], tops := [], ",
            "tail := [], anchor := [], close := [] } | ",
            "{ holes := [SyncCore.Writes.L1Call.storeUpper [5], ",
            "SyncCore.Writes.L1Call.storeUpper [], SyncCore.Writes.L1Call.storeUpper [5]], ",
            "tops := [SyncCore.Writes.L1Call.storeUpper [6], ",
            "SyncCore.Writes.L1Call.storeUpper [], SyncCore.Writes.L1Call.storeUpper [6]], ",
            "tail := [SyncCore.Writes.L1Call.storeUpper [7], ",
            "SyncCore.Writes.L1Call.storeUpper [], SyncCore.Writes.L1Call.storeUpper [7]], ",
            "anchor := [SyncCore.Writes.L1Call.storeUpper [8], ",
            "SyncCore.Writes.L1Call.storeUpper [], SyncCore.Writes.L1Call.storeUpper [8]], ",
            "close := [SyncCore.Writes.L1Call.storeUpper [9], ",
            "SyncCore.Writes.L1Call.storeUpper [], SyncCore.Writes.L1Call.storeUpper [9]] }"
        ),
        concat!(
            "{ holes := [], tops := [], tail := [], anchor := [], close := [] } | ",
            "{ holes := [], tops := [], tail := [], anchor := [], close := [] }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn writes_prev_view_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary3Writes",
        &[
            "eq:Writes.PrevView:5:5",
            "repr:Writes.PrevView:5:5",
            "argument:Writes.PrevView:5:5",
            "default:Writes.PrevView:5:5",
        ],
    );
    let expected = [
        "0/1/2/3",
        "{ start := 5, anchor := some 6 } | { start := 5, anchor := none }",
        "{ start := 5, anchor := some 6 } | { start := 5, anchor := none }",
        "{ start := 0, anchor := none } | { start := 0, anchor := none }",
    ];
    assert_eq!(actual, expected);
}

#[test]
fn writes_call_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary3Writes",
        &[
            "eq:Writes.Call:5:5",
            "repr:Writes.Call:5:5",
            "argument:Writes.Call:5:5",
            "match:Writes.Call:5:5",
            "default:Writes.Call:5:5",
        ],
    );
    let expected = [
        concat!(
            "0/1/2/3/4/5/6/7/8/9/10/11/12/13/14/15/16/17/18/19/20/21/22/23/24/25/26/27/28/29/",
            "30/31/32/33/34/35/36/37/38/39/40/41/42/43/44/45/46"
        ),
        concat!(
            "SyncCore.Writes.Call.storeUpper [5] | SyncCore.Writes.Call.storeUpper [] | ",
            "SyncCore.Writes.Call.storeUpper [5, 6, 5] | ",
            "SyncCore.Writes.Call.addHole { thread := 5, tag := 6, custom := 7 } 6 7 | ",
            "SyncCore.Writes.Call.addHoleEverywhere 5 6 | SyncCore.Writes.Call.setAnchor 5 | ",
            "SyncCore.Writes.Call.storeFill { thread := 5, tag := 6, ",
            "custom := 7 } [6] { lo := 7, hi := 8 } | ",
            "SyncCore.Writes.Call.storeFill { thread := 5, tag := 6, ",
            "custom := 7 } [] { lo := 7, hi := 8 } | ",
            "SyncCore.Writes.Call.storeFill { thread := 5, tag := 6, custom := 7 } [6, 7, ",
            "6] { lo := 7, hi := 8 } | SyncCore.Writes.Call.deleteIds [5] | ",
            "SyncCore.Writes.Call.deleteIds [] | SyncCore.Writes.Call.deleteIds [5, 6, 5] | ",
            "SyncCore.Writes.Call.markUnverified [5] | ",
            "SyncCore.Writes.Call.markUnverified [] | ",
            "SyncCore.Writes.Call.markUnverified [5, 6, 5] | ",
            "SyncCore.Writes.Call.closeRange { thread := 5, tag := 6, custom := 7 } 6 7 | ",
            "SyncCore.Writes.Call.raiseMark 5 [{ lo := 6, hi := 7 }] 7 | ",
            "SyncCore.Writes.Call.raiseMark 5 [] 7 | ",
            "SyncCore.Writes.Call.raiseMark 5 [{ lo := 6, hi := 7 }, { lo := 7, hi := 7 }, ",
            "{ lo := 6, hi := 7 }] 7 | SyncCore.Writes.Call.storeRandom [5] | ",
            "SyncCore.Writes.Call.storeRandom [] | SyncCore.Writes.Call.storeRandom [5, 6, ",
            "5] | SyncCore.Writes.Call.deleteAsReceived [5] | ",
            "SyncCore.Writes.Call.deleteAsReceived [] | ",
            "SyncCore.Writes.Call.deleteAsReceived [5, 6, 5] | ",
            "SyncCore.Writes.Call.dropAnchor | SyncCore.Writes.Call.markUnverifiedAll"
        ),
        concat!(
            "(SyncCore.Writes.Call.storeUpper [5]) | (SyncCore.Writes.Call.storeUpper []) | ",
            "(SyncCore.Writes.Call.storeUpper [5, 6, 5]) | ",
            "(SyncCore.Writes.Call.addHole { thread := 5, tag := 6, custom := 7 } 6 7) | ",
            "(SyncCore.Writes.Call.addHoleEverywhere 5 6) | ",
            "(SyncCore.Writes.Call.setAnchor 5) | ",
            "(SyncCore.Writes.Call.storeFill { thread := 5, tag := 6, ",
            "custom := 7 } [6] { lo := 7, hi := 8 }) | ",
            "(SyncCore.Writes.Call.storeFill { thread := 5, tag := 6, ",
            "custom := 7 } [] { lo := 7, hi := 8 }) | ",
            "(SyncCore.Writes.Call.storeFill { thread := 5, tag := 6, custom := 7 } [6, 7, ",
            "6] { lo := 7, hi := 8 }) | (SyncCore.Writes.Call.deleteIds [5]) | ",
            "(SyncCore.Writes.Call.deleteIds []) | (SyncCore.Writes.Call.deleteIds [5, 6, ",
            "5]) | (SyncCore.Writes.Call.markUnverified [5]) | ",
            "(SyncCore.Writes.Call.markUnverified []) | ",
            "(SyncCore.Writes.Call.markUnverified [5, 6, 5]) | ",
            "(SyncCore.Writes.Call.closeRange { thread := 5, tag := 6, custom := 7 } 6 7) | ",
            "(SyncCore.Writes.Call.raiseMark 5 [{ lo := 6, hi := 7 }] 7) | ",
            "(SyncCore.Writes.Call.raiseMark 5 [] 7) | ",
            "(SyncCore.Writes.Call.raiseMark 5 [{ lo := 6, hi := 7 }, { lo := 7, hi := 7 }, ",
            "{ lo := 6, hi := 7 }] 7) | (SyncCore.Writes.Call.storeRandom [5]) | ",
            "(SyncCore.Writes.Call.storeRandom []) | (SyncCore.Writes.Call.storeRandom [5, ",
            "6, 5]) | (SyncCore.Writes.Call.deleteAsReceived [5]) | ",
            "(SyncCore.Writes.Call.deleteAsReceived []) | ",
            "(SyncCore.Writes.Call.deleteAsReceived [5, 6, 5]) | ",
            "(SyncCore.Writes.Call.dropAnchor) | (SyncCore.Writes.Call.markUnverifiedAll)"
        ),
        concat!(
            "storeUpper,addHole,addHoleEverywhere,setAnchor,storeFill,deleteIds,",
            "markUnverified,closeRange,raiseMark,storeRandom,deleteAsReceived,dropAnchor,",
            "markUnverifiedAll"
        ),
        "SyncCore.Writes.Call.storeUpper [] | SyncCore.Writes.Call.storeUpper []",
    ];
    assert_eq!(actual, expected);
}

#[test]
fn writes_step_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary3Writes",
        &[
            "eq:Writes.Step:5:5",
            "repr:Writes.Step:5:5",
            "argument:Writes.Step:5:5",
            "match:Writes.Step:5:5",
            "default:Writes.Step:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6/7/8/9/10/11/12",
        concat!(
            "SyncCore.Writes.Step.call (SyncCore.Writes.Call.storeUpper [5]) | ",
            "SyncCore.Writes.Step.closeFill { thread := 5, tag := 6, ",
            "custom := 7 } [6] { lo := 7, hi := 8 } 8 true | ",
            "SyncCore.Writes.Step.closeFill { thread := 5, tag := 6, ",
            "custom := 7 } [] { lo := 7, hi := 8 } 8 false | ",
            "SyncCore.Writes.Step.closeFill { thread := 5, tag := 6, custom := 7 } [6, 7, ",
            "6] { lo := 7, hi := 8 } 8 true | SyncCore.Writes.Step.raiseOverMainHoles 5"
        ),
        concat!(
            "(SyncCore.Writes.Step.call (SyncCore.Writes.Call.storeUpper [5])) | ",
            "(SyncCore.Writes.Step.closeFill { thread := 5, tag := 6, ",
            "custom := 7 } [6] { lo := 7, hi := 8 } 8 true) | ",
            "(SyncCore.Writes.Step.closeFill { thread := 5, tag := 6, ",
            "custom := 7 } [] { lo := 7, hi := 8 } 8 false) | ",
            "(SyncCore.Writes.Step.closeFill { thread := 5, tag := 6, custom := 7 } [6, 7, ",
            "6] { lo := 7, hi := 8 } 8 true) | (SyncCore.Writes.Step.raiseOverMainHoles 5)"
        ),
        "call,closeFill,raiseOverMainHoles",
        concat!(
            "SyncCore.Writes.Step.call (SyncCore.Writes.Call.storeUpper []) | ",
            "SyncCore.Writes.Step.call (SyncCore.Writes.Call.storeUpper [])"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn writes_outcome_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary3Writes",
        &[
            "eq:Writes.Outcome:5:5",
            "repr:Writes.Outcome:5:5",
            "argument:Writes.Outcome:5:5",
            "match:Writes.Outcome:5:5",
            "default:Writes.Outcome:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6/7/8/9",
        concat!(
            "SyncCore.Writes.Outcome.guarded | SyncCore.Writes.Outcome.raced | ",
            "SyncCore.Writes.Outcome.stale [SyncCore.Writes.Step.call (SyncCore.Writes.Call.dropAnchor)] | ",
            "SyncCore.Writes.Outcome.stale [] | ",
            "SyncCore.Writes.Outcome.stale [SyncCore.Writes.Step.call (SyncCore.Writes.Call.dropAnchor), ",
            "SyncCore.Writes.Step.call (SyncCore.Writes.Call.storeUpper [5]), ",
            "SyncCore.Writes.Step.call (SyncCore.Writes.Call.dropAnchor)] | ",
            "SyncCore.Writes.Outcome.applied [SyncCore.Writes.Step.call (SyncCore.Writes.Call.dropAnchor)] | ",
            "SyncCore.Writes.Outcome.applied [] | ",
            "SyncCore.Writes.Outcome.applied [SyncCore.Writes.Step.call (SyncCore.Writes.Call.dropAnchor), ",
            "SyncCore.Writes.Step.call (SyncCore.Writes.Call.storeUpper [5]), ",
            "SyncCore.Writes.Step.call (SyncCore.Writes.Call.dropAnchor)]"
        ),
        concat!(
            "(SyncCore.Writes.Outcome.guarded) | (SyncCore.Writes.Outcome.raced) | ",
            "(SyncCore.Writes.Outcome.stale [SyncCore.Writes.Step.call (SyncCore.Writes.Call.dropAnchor)]) | ",
            "(SyncCore.Writes.Outcome.stale []) | ",
            "(SyncCore.Writes.Outcome.stale [SyncCore.Writes.Step.call (SyncCore.Writes.Call.dropAnchor), ",
            "SyncCore.Writes.Step.call (SyncCore.Writes.Call.storeUpper [5]), ",
            "SyncCore.Writes.Step.call (SyncCore.Writes.Call.dropAnchor)]) | ",
            "(SyncCore.Writes.Outcome.applied [SyncCore.Writes.Step.call (SyncCore.Writes.Call.dropAnchor)]) | ",
            "(SyncCore.Writes.Outcome.applied []) | ",
            "(SyncCore.Writes.Outcome.applied [SyncCore.Writes.Step.call (SyncCore.Writes.Call.dropAnchor), ",
            "SyncCore.Writes.Step.call (SyncCore.Writes.Call.storeUpper [5]), ",
            "SyncCore.Writes.Step.call (SyncCore.Writes.Call.dropAnchor)])"
        ),
        "guarded,raced,stale,applied",
        "SyncCore.Writes.Outcome.guarded | SyncCore.Writes.Outcome.guarded",
    ];
    assert_eq!(actual, expected);
}

#[test]
fn writes_fill_read_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary3Writes",
        &[
            "eq:Writes.FillRead:5:5",
            "repr:Writes.FillRead:5:5",
            "argument:Writes.FillRead:5:5",
            "default:Writes.FillRead:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6/7/8/9/10/11/12/13/14/15/16/17/18/19/20/21/22/23/24/25/26/27/28",
        concat!(
            "{ gapMoved := true, invalidated := true, shapeOk := true, filled := { lo := 8, ",
            "hi := 9 }, reconciles := true, candsRead := true, cands := [11], batch := [12], ",
            "confirmed := true, answer := [14], next := 15, sp := { thread := 16, tag := 17, ",
            "custom := 18 }, page := [17], gone := [18], newestAtSend := 19, ",
            "reopened := [20] } | { gapMoved := false, invalidated := false, ",
            "shapeOk := false, filled := { lo := 8, hi := 9 }, reconciles := false, ",
            "candsRead := false, cands := [], batch := [], confirmed := false, answer := [], ",
            "next := 15, sp := { thread := 16, tag := 17, custom := 18 }, page := [], ",
            "gone := [], newestAtSend := 19, reopened := [] } | { gapMoved := true, ",
            "invalidated := true, shapeOk := true, filled := { lo := 8, hi := 9 }, ",
            "reconciles := true, candsRead := true, cands := [11, 12, 11], batch := [12, 13, ",
            "12], confirmed := true, answer := [14, 15, 14], next := 15, ",
            "sp := { thread := 16, tag := 17, custom := 18 }, page := [17, 18, 17], ",
            "gone := [18, 19, 18], newestAtSend := 19, reopened := [20, 21, 20] }"
        ),
        concat!(
            "{ gapMoved := true, invalidated := true, shapeOk := true, filled := { lo := 8, ",
            "hi := 9 }, reconciles := true, candsRead := true, cands := [11], batch := [12], ",
            "confirmed := true, answer := [14], next := 15, sp := { thread := 16, tag := 17, ",
            "custom := 18 }, page := [17], gone := [18], newestAtSend := 19, ",
            "reopened := [20] } | { gapMoved := false, invalidated := false, ",
            "shapeOk := false, filled := { lo := 8, hi := 9 }, reconciles := false, ",
            "candsRead := false, cands := [], batch := [], confirmed := false, answer := [], ",
            "next := 15, sp := { thread := 16, tag := 17, custom := 18 }, page := [], ",
            "gone := [], newestAtSend := 19, reopened := [] } | { gapMoved := true, ",
            "invalidated := true, shapeOk := true, filled := { lo := 8, hi := 9 }, ",
            "reconciles := true, candsRead := true, cands := [11, 12, 11], batch := [12, 13, ",
            "12], confirmed := true, answer := [14, 15, 14], next := 15, ",
            "sp := { thread := 16, tag := 17, custom := 18 }, page := [17, 18, 17], ",
            "gone := [18, 19, 18], newestAtSend := 19, reopened := [20, 21, 20] }"
        ),
        concat!(
            "{ gapMoved := false, invalidated := false, shapeOk := false, ",
            "filled := { lo := 0, hi := 0 }, reconciles := false, candsRead := false, ",
            "cands := [], batch := [], confirmed := false, answer := [], next := 0, ",
            "sp := { thread := 0, tag := 0, custom := 0 }, page := [], gone := [], ",
            "newestAtSend := 0, reopened := [] } | { gapMoved := false, ",
            "invalidated := false, shapeOk := false, filled := { lo := 0, hi := 0 }, ",
            "reconciles := false, candsRead := false, cands := [], batch := [], ",
            "confirmed := false, answer := [], next := 0, sp := { thread := 0, tag := 0, ",
            "custom := 0 }, page := [], gone := [], newestAtSend := 0, reopened := [] }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn writes_close_read_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary3Writes",
        &[
            "eq:Writes.CloseRead:5:5",
            "repr:Writes.CloseRead:5:5",
            "argument:Writes.CloseRead:5:5",
            "default:Writes.CloseRead:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4",
        concat!(
            "{ proven := 5, keptHoles := [{ lo := 6, hi := 7 }] } | { proven := 5, ",
            "keptHoles := [] } | { proven := 5, keptHoles := [{ lo := 6, hi := 7 }, ",
            "{ lo := 7, hi := 7 }, { lo := 6, hi := 7 }] }"
        ),
        concat!(
            "{ proven := 5, keptHoles := [{ lo := 6, hi := 7 }] } | { proven := 5, ",
            "keptHoles := [] } | { proven := 5, keptHoles := [{ lo := 6, hi := 7 }, ",
            "{ lo := 7, hi := 7 }, { lo := 6, hi := 7 }] }"
        ),
        "{ proven := 0, keptHoles := [] } | { proven := 0, keptHoles := [] }",
    ];
    assert_eq!(actual, expected);
}

#[test]
fn writes_raise_read_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary3Writes",
        &[
            "eq:Writes.RaiseRead:5:5",
            "repr:Writes.RaiseRead:5:5",
            "argument:Writes.RaiseRead:5:5",
            "default:Writes.RaiseRead:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5",
        concat!(
            "{ anchor := some 5, passed := [{ lo := 6, hi := 7 }] } | { anchor := none, ",
            "passed := [] } | { anchor := some 5, passed := [{ lo := 6, hi := 7 }, ",
            "{ lo := 7, hi := 7 }, { lo := 6, hi := 7 }] }"
        ),
        concat!(
            "{ anchor := some 5, passed := [{ lo := 6, hi := 7 }] } | { anchor := none, ",
            "passed := [] } | { anchor := some 5, passed := [{ lo := 6, hi := 7 }, ",
            "{ lo := 7, hi := 7 }, { lo := 6, hi := 7 }] }"
        ),
        "{ anchor := none, passed := [] } | { anchor := none, passed := [] }",
    ];
    assert_eq!(actual, expected);
}

#[test]
fn writes_reset_calls_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary3Writes",
        &[
            "eq:Writes.ResetCalls:5:5",
            "repr:Writes.ResetCalls:5:5",
            "argument:Writes.ResetCalls:5:5",
            "default:Writes.ResetCalls:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6/7/8/9/10/11/12/13/14/15",
        concat!(
            "{ holes := #[SyncCore.Writes.Call.storeUpper [5]], ",
            "tops := #[SyncCore.Writes.Call.storeUpper [6]], ",
            "tail := #[SyncCore.Writes.Call.storeUpper [7]], ",
            "anchor := #[SyncCore.Writes.Call.storeUpper [8]], ",
            "close := #[SyncCore.Writes.Call.storeUpper [9]] } | { holes := #[], ",
            "tops := #[], tail := #[], anchor := #[], close := #[] } | ",
            "{ holes := #[SyncCore.Writes.Call.storeUpper [5], ",
            "SyncCore.Writes.Call.storeUpper [], SyncCore.Writes.Call.storeUpper [5]], ",
            "tops := #[SyncCore.Writes.Call.storeUpper [6], ",
            "SyncCore.Writes.Call.storeUpper [], SyncCore.Writes.Call.storeUpper [6]], ",
            "tail := #[SyncCore.Writes.Call.storeUpper [7], ",
            "SyncCore.Writes.Call.storeUpper [], SyncCore.Writes.Call.storeUpper [7]], ",
            "anchor := #[SyncCore.Writes.Call.storeUpper [8], ",
            "SyncCore.Writes.Call.storeUpper [], SyncCore.Writes.Call.storeUpper [8]], ",
            "close := #[SyncCore.Writes.Call.storeUpper [9], ",
            "SyncCore.Writes.Call.storeUpper [], SyncCore.Writes.Call.storeUpper [9]] }"
        ),
        concat!(
            "{ holes := #[SyncCore.Writes.Call.storeUpper [5]], ",
            "tops := #[SyncCore.Writes.Call.storeUpper [6]], ",
            "tail := #[SyncCore.Writes.Call.storeUpper [7]], ",
            "anchor := #[SyncCore.Writes.Call.storeUpper [8]], ",
            "close := #[SyncCore.Writes.Call.storeUpper [9]] } | { holes := #[], ",
            "tops := #[], tail := #[], anchor := #[], close := #[] } | ",
            "{ holes := #[SyncCore.Writes.Call.storeUpper [5], ",
            "SyncCore.Writes.Call.storeUpper [], SyncCore.Writes.Call.storeUpper [5]], ",
            "tops := #[SyncCore.Writes.Call.storeUpper [6], ",
            "SyncCore.Writes.Call.storeUpper [], SyncCore.Writes.Call.storeUpper [6]], ",
            "tail := #[SyncCore.Writes.Call.storeUpper [7], ",
            "SyncCore.Writes.Call.storeUpper [], SyncCore.Writes.Call.storeUpper [7]], ",
            "anchor := #[SyncCore.Writes.Call.storeUpper [8], ",
            "SyncCore.Writes.Call.storeUpper [], SyncCore.Writes.Call.storeUpper [8]], ",
            "close := #[SyncCore.Writes.Call.storeUpper [9], ",
            "SyncCore.Writes.Call.storeUpper [], SyncCore.Writes.Call.storeUpper [9]] }"
        ),
        concat!(
            "{ holes := #[], tops := #[], tail := #[], anchor := #[], close := #[] } | ",
            "{ holes := #[], tops := #[], tail := #[], anchor := #[], close := #[] }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn fill_commit_guards_ranges_confirmations_and_raises_at_the_top() {
    let actual = common::run("Boundary3Writes", &["commit:5"]);
    let expected = [concat!(
        "applied[F(0.0.0,[5,8],5-12), D[], close(0.0.0,[5,8],5-12,0,",
        "true)] ; guarded ; guarded ; guarded ; guarded ; guarded ; applied[F(0.0.0,[5,",
        "8],5-12), D[7], close(0.0.0,[5,8],5-12,0,false), H(0.0.0,1,4), H(0.0.0,13,20), ",
        "H(0.0.0,6,6)] ; guarded ; guarded ; guarded ; applied[F(0.0.0,[5,8],5-12), D[], ",
        "close(0.0.0,[5,8],5-12,0,false)] ; applied[F(0.0.0,[8,5],5-12), D[], ",
        "close(0.0.0,[5,8],5-12,0,true), raise(8)] ; applied[F(0.0.0,[],5-12), D[], ",
        "close(0.0.0,[5,8],5-12,0,true)] ; applied[F(4.0.0,[8,5],5-12), D[], close(4.0.0,",
        "[5,8],5-12,0,true)]"
    )];
    assert_eq!(actual, expected);
}

#[test]
fn fill_after_a_gap_writes_unverified_or_races() {
    let actual = common::run("Boundary3Writes", &["stale:5"]);
    let expected = [concat!(
        "stale[F(0.0.0,[5,8],5-12), M[5,8], close(0.0.0,[5,8],5-12,0,",
        "true)] ; raced ; raced ; raced ; raced ; raced ; raced ; raced ; raced ; applied[F(0.0.0,",
        "[5,8],12-5), D[], close(0.0.0,[5,8],12-5,0,true)]"
    )];
    assert_eq!(actual, expected);
}

#[test]
fn rewritten_holes_stay_inside_the_hosts_id_range() {
    let actual = common::run("Boundary3Writes", &["range:5"]);
    let expected = [concat!(
        "applied[F(0.0.0,[5,8],2147483648-2147483649), D[], close(0.0.0,[5,8],",
        "2147483648-2147483649,0,false), H(0.0.0,1,T), H(0.0.0,2147483650,",
        "T)] ; applied[F(0.0.0,[5,8],0-2147483648), D[], close(0.0.0,[5,8],0-2147483648,",
        "0,true), H(0.0.0,7,7)]"
    )];
    assert_eq!(actual, expected);
}

#[test]
fn closes_keep_newer_holes_and_mark_channel_threads() {
    let actual = common::run("Boundary3Writes", &["close:5"]);
    let expected = [concat!(
        "[C(4.0.0,5,14), C(4.0.0,17,20), R(4,[5-14,17-20],9)] ; [C(4.0.0,5,20), R(4,",
        "[5-20],9)] ; [C(4.0.0,5,20), R(4,[5-20],9)] ; [C(4.0.0,5,20), R(4,[5-20],",
        "25)] ; [C(4.0.0,5,14), C(4.0.0,17,20)] ; [C(4.0.0,5,14), C(4.0.0,17,",
        "20)] ; [C(4.1.0,5,14), C(4.1.0,17,20)] ; [C(0.0.0,5,14), C(0.0.0,17,",
        "20)] ; [C(4.0.0,1,2), C(4.0.0,5,6), R(4,[1-2,5-6],6)] ; [C(4.0.0,1,2), C(4.0.0,",
        "5,6)]"
    )];
    assert_eq!(actual, expected);
}

#[test]
fn raise_holes_what_it_passes_and_never_lowers() {
    let actual = common::run("Boundary3Writes", &["raise:5"]);
    let expected = ["[V(2,3), V(7,8), a=10] ; [] ; [V(1,1), a=3] ; [a=0]"];
    assert_eq!(actual, expected);
}

#[test]
fn dialog_tops_hole_and_anchor_by_chat_kind() {
    let actual = common::run("Boundary3Writes", &["top:10"]);
    let expected = [concat!(
        "[U[10], H(0.0.0,12,T)] ; [U[10], V(1,9), a=10] ; [U[10], V(5,9), ",
        "a=10] ; [U[10]] ; [U[10], V(1,9), a=10]"
    )];
    assert_eq!(actual, expected);
}

#[test]
fn previous_state_and_topic_resets_hole_and_raise() {
    let actual = common::run("Boundary3Writes", &["previous:10"]);
    let expected = [concat!(
        "[V(1,T), H(0.1024.0,1,T)] ; [V(5,9), H(0.1024.0,1,9), a=10] ; [] ; [V(1,T), ",
        "H(0.1024.0,1,T), a=2147483656] ; [H(4.0.0,1,T), H(4.1.0,1,T), H(4.2.0,1,",
        "T)] ; [H(4.0.0,10,T), H(4.1.0,10,T), H(4.2.0,10,T)]"
    )];
    assert_eq!(actual, expected);
}

#[test]
fn account_reset_writes_private_chats_by_pass() {
    let actual = common::run("Boundary3Writes", &["account:10"]);
    let expected = [concat!(
        "[V(1,T), drop][][][][] ; [V(1,T)][][][][] ; [V(1,T), drop][N[9,",
        "7]][][a=12][] ; [V(1,T), drop][][][][] ; [V(1,T), drop][][][a=10][] ; [V(1,T), ",
        "drop][U[9,11]][G[13], C(0.0.0,11,T)][a=11][] ; [V(1,T), ",
        "drop][][G[3]][][] ; [V(1,T), drop][][][a=10][]"
    )];
    assert_eq!(actual, expected);
}

#[test]
fn account_reset_writes_channels_by_pts_relation() {
    let actual = common::run("Boundary3Writes", &["channel:10"]);
    let expected = [concat!(
        "[V(1,T)][U[10]][][][] ; [V(1,T)][U[10]][][][C(0.0.0,10,T), a=10] ; [V(1,",
        "T)][U[10]][][][C(0.0.0,10,T)] ; [V(1,T)][U[10]][][][] ; [V(1,",
        "T)][U[10]][][][] ; [V(1,T)][][][][] ; [V(1,T)][U[10]][][a=10][C(0.0.0,10,T), ",
        "unv] ; [V(1,T)][U[10]][][a=10][C(0.0.0,10,T)] ; [V(1,T)][U[10]][][a=10][C(0.0.0,",
        "10,T), unv] ; [V(1,T), drop][][][unv][]"
    )];
    assert_eq!(actual, expected);
}
