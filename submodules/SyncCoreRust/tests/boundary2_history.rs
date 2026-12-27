mod common;

#[test]
fn history_key_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2History",
        &[
            "eq:History.Key:5:5",
            "repr:History.Key:5:5",
            "argument:History.Key:5:5",
            "default:History.Key:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4",
        concat!(
            "{ peer := 5, thread := some 6, space := 7 } | { peer := 5, thread := none, ",
            "space := 7 }"
        ),
        concat!(
            "{ peer := 5, thread := some 6, space := 7 } | { peer := 5, thread := none, ",
            "space := 7 }"
        ),
        concat!(
            "{ peer := 0, thread := none, space := 0 } | { peer := 0, thread := none, ",
            "space := 0 }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn history_direction_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2History",
        &[
            "eq:History.Direction:5:5",
            "repr:History.Direction:5:5",
            "argument:History.Direction:5:5",
            "match:History.Direction:5:5",
            "default:History.Direction:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4",
        "SyncCore.History.Direction.range 5 6 | SyncCore.History.Direction.around 5",
        "(SyncCore.History.Direction.range 5 6) | (SyncCore.History.Direction.around 5)",
        "range,around",
        "SyncCore.History.Direction.range 0 0 | SyncCore.History.Direction.range 0 0",
    ];
    assert_eq!(actual, expected);
}

#[test]
fn history_shape_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2History",
        &[
            "eq:History.Shape:5:5",
            "repr:History.Shape:5:5",
            "argument:History.Shape:5:5",
            "default:History.Shape:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6",
        concat!(
            "{ aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } | ",
            "{ aroundInfers := false, sparseAround := false, implicit := false, ",
            "reconciles := false, validates := false, occupied := false }"
        ),
        concat!(
            "{ aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } | ",
            "{ aroundInfers := false, sparseAround := false, implicit := false, ",
            "reconciles := false, validates := false, occupied := false }"
        ),
        concat!(
            "{ aroundInfers := false, sparseAround := false, implicit := false, ",
            "reconciles := false, validates := false, occupied := false } | ",
            "{ aroundInfers := false, sparseAround := false, implicit := false, ",
            "reconciles := false, validates := false, occupied := false }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn history_entry_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2History",
        &[
            "eq:History.Entry:5:5",
            "repr:History.Entry:5:5",
            "argument:History.Entry:5:5",
            "default:History.Entry:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5",
        concat!(
            "{ key := { peer := 5, thread := some 6, space := 7 }, ",
            "direction := SyncCore.History.Direction.range 6 7, count := 7, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } }"
        ),
        concat!(
            "{ key := { peer := 5, thread := some 6, space := 7 }, ",
            "direction := SyncCore.History.Direction.range 6 7, count := 7, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } }"
        ),
        concat!(
            "{ key := { peer := 0, thread := none, space := 0 }, ",
            "direction := SyncCore.History.Direction.range 0 0, count := 0, ",
            "shape := { aroundInfers := false, sparseAround := false, implicit := false, ",
            "reconciles := false, validates := false, occupied := false } } | ",
            "{ key := { peer := 0, thread := none, space := 0 }, ",
            "direction := SyncCore.History.Direction.range 0 0, count := 0, ",
            "shape := { aroundInfers := false, sparseAround := false, implicit := false, ",
            "reconciles := false, validates := false, occupied := false } }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn history_source_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2History",
        &[
            "eq:History.Source:5:5",
            "repr:History.Source:5:5",
            "argument:History.Source:5:5",
            "match:History.Source:5:5",
            "default:History.Source:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5",
        concat!(
            "SyncCore.History.Source.opener | SyncCore.History.Source.view | ",
            "SyncCore.History.Source.sparse | SyncCore.History.Source.thread | ",
            "SyncCore.History.Source.preload | SyncCore.History.Source.validation"
        ),
        concat!(
            "(SyncCore.History.Source.opener) | (SyncCore.History.Source.view) | ",
            "(SyncCore.History.Source.sparse) | (SyncCore.History.Source.thread) | ",
            "(SyncCore.History.Source.preload) | (SyncCore.History.Source.validation)"
        ),
        "opener,view,sparse,thread,preload,validation",
        "SyncCore.History.Source.opener | SyncCore.History.Source.opener",
    ];
    assert_eq!(actual, expected);
}

#[test]
fn history_bounds_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2History",
        &[
            "eq:History.Bounds:5:5",
            "repr:History.Bounds:5:5",
            "argument:History.Bounds:5:5",
            "default:History.Bounds:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6/7/8",
        concat!(
            "{ offsetId := 5, addOffset := 6, limit := 7, maxId := 8, minId := 9, lo := 10, ",
            "hi := 11 } | { offsetId := 5, addOffset := -6, limit := 7, maxId := 8, ",
            "minId := 9, lo := 10, hi := 11 }"
        ),
        concat!(
            "{ offsetId := 5, addOffset := 6, limit := 7, maxId := 8, minId := 9, lo := 10, ",
            "hi := 11 } | { offsetId := 5, addOffset := -6, limit := 7, maxId := 8, ",
            "minId := 9, lo := 10, hi := 11 }"
        ),
        concat!(
            "{ offsetId := 0, addOffset := 0, limit := 0, maxId := 0, minId := 0, lo := 0, ",
            "hi := 0 } | { offsetId := 0, addOffset := 0, limit := 0, maxId := 0, ",
            "minId := 0, lo := 0, hi := 0 }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn history_answer_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2History",
        &[
            "eq:History.Answer:5:5",
            "repr:History.Answer:5:5",
            "argument:History.Answer:5:5",
            "match:History.Answer:5:5",
            "default:History.Answer:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6/7/8/9/10/11/12/13/14",
        concat!(
            "SyncCore.History.Answer.page 12 [6] (some 7) (some 8) true | ",
            "SyncCore.History.Answer.page 12 [] none none false | ",
            "SyncCore.History.Answer.page 12 [6, 7] (some 7) (some 8) true | ",
            "SyncCore.History.Answer.notModified | ",
            "SyncCore.History.Answer.failed (SyncCore.RequestError.floodWait 5) | ",
            "SyncCore.History.Answer.unavailable"
        ),
        concat!(
            "(SyncCore.History.Answer.page 12 [6] (some 7) (some 8) true) | ",
            "(SyncCore.History.Answer.page 12 [] none none false) | ",
            "(SyncCore.History.Answer.page 12 [6, 7] (some 7) (some 8) true) | ",
            "(SyncCore.History.Answer.notModified) | ",
            "(SyncCore.History.Answer.failed (SyncCore.RequestError.floodWait 5)) | ",
            "(SyncCore.History.Answer.unavailable)"
        ),
        "page,notModified,failed,unavailable",
        "SyncCore.History.Answer.notModified | SyncCore.History.Answer.notModified",
    ];
    assert_eq!(actual, expected);
}

#[test]
fn history_plan_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2History",
        &[
            "eq:History.Plan:5:5",
            "repr:History.Plan:5:5",
            "argument:History.Plan:5:5",
            "default:History.Plan:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6/7/8",
        concat!(
            "{ entry := { key := { peer := 5, thread := some 6, space := 7 }, ",
            "direction := SyncCore.History.Direction.range 6 7, count := 7, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } }, ",
            "content := some 13, closed := (7, 8), gone := [8] } | ",
            "{ entry := { key := { peer := 5, thread := some 6, space := 7 }, ",
            "direction := SyncCore.History.Direction.range 6 7, count := 7, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } }, content := none, ",
            "closed := (7, 8), gone := [] } | { entry := { key := { peer := 5, ",
            "thread := some 6, space := 7 }, ",
            "direction := SyncCore.History.Direction.range 6 7, count := 7, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } }, ",
            "content := some 13, closed := (7, 8), gone := [8, 9] }"
        ),
        concat!(
            "{ entry := { key := { peer := 5, thread := some 6, space := 7 }, ",
            "direction := SyncCore.History.Direction.range 6 7, count := 7, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } }, ",
            "content := some 13, closed := (7, 8), gone := [8] } | ",
            "{ entry := { key := { peer := 5, thread := some 6, space := 7 }, ",
            "direction := SyncCore.History.Direction.range 6 7, count := 7, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } }, content := none, ",
            "closed := (7, 8), gone := [] } | { entry := { key := { peer := 5, ",
            "thread := some 6, space := 7 }, ",
            "direction := SyncCore.History.Direction.range 6 7, count := 7, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } }, ",
            "content := some 13, closed := (7, 8), gone := [8, 9] }"
        ),
        concat!(
            "{ entry := { key := { peer := 0, thread := none, space := 0 }, ",
            "direction := SyncCore.History.Direction.range 0 0, count := 0, ",
            "shape := { aroundInfers := false, sparseAround := false, implicit := false, ",
            "reconciles := false, validates := false, occupied := false } }, ",
            "content := none, closed := (0, 0), gone := [] } | ",
            "{ entry := { key := { peer := 0, thread := none, space := 0 }, ",
            "direction := SyncCore.History.Direction.range 0 0, count := 0, ",
            "shape := { aroundInfers := false, sparseAround := false, implicit := false, ",
            "reconciles := false, validates := false, occupied := false } }, ",
            "content := none, closed := (0, 0), gone := [] }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn history_commit_result_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2History",
        &[
            "eq:History.CommitResult:5:5",
            "repr:History.CommitResult:5:5",
            "argument:History.CommitResult:5:5",
            "match:History.CommitResult:5:5",
            "default:History.CommitResult:5:5",
        ],
    );
    let expected = [
        "0/1/2/3",
        concat!(
            "SyncCore.History.CommitResult.applied | SyncCore.History.CommitResult.stale | ",
            "SyncCore.History.CommitResult.guarded | SyncCore.History.CommitResult.raced"
        ),
        concat!(
            "(SyncCore.History.CommitResult.applied) | ",
            "(SyncCore.History.CommitResult.stale) | ",
            "(SyncCore.History.CommitResult.guarded) | (SyncCore.History.CommitResult.raced)"
        ),
        "applied,stale,guarded,raced",
        "SyncCore.History.CommitResult.applied | SyncCore.History.CommitResult.applied",
    ];
    assert_eq!(actual, expected);
}

#[test]
fn history_input_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2History",
        &[
            "eq:History.Input:5:5",
            "repr:History.Input:5:5",
            "argument:History.Input:5:5",
            "match:History.Input:5:5",
            "default:History.Input:5:5",
        ],
    );
    let expected = [
        concat!(
            "0/1/2/3/4/5/6/7/8/9/10/11/12/13/14/15/16/17/18/19/20/21/22/23/24/25/26/27/28/29/",
            "30"
        ),
        concat!(
            "SyncCore.History.Input.wanted (SyncCore.History.Source.opener) { key := { peer := 6, ",
            "thread := some 7, space := 8 }, ",
            "direction := SyncCore.History.Direction.range 7 8, count := 8, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } } | ",
            "SyncCore.History.Input.unwanted (SyncCore.History.Source.opener) { key := { peer := 6, ",
            "thread := some 7, space := 8 }, ",
            "direction := SyncCore.History.Direction.range 7 8, count := 8, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } } | ",
            "SyncCore.History.Input.answered { n := 5 } (SyncCore.History.Answer.page 13 [7] (some 8) (some 9) true) | ",
            "SyncCore.History.Input.candidates { n := 5 } [6] | ",
            "SyncCore.History.Input.candidates { n := 5 } [] | ",
            "SyncCore.History.Input.candidates { n := 5 } [6, 7] | ",
            "SyncCore.History.Input.confirmed { n := 5 } [6] | ",
            "SyncCore.History.Input.confirmed { n := 5 } [] | ",
            "SyncCore.History.Input.confirmed { n := 5 } [6, 7] | ",
            "SyncCore.History.Input.confirmFailed { n := 5 } (SyncCore.RequestError.floodWait 6) | ",
            "SyncCore.History.Input.committed { n := 5 } (SyncCore.History.CommitResult.applied) | ",
            "SyncCore.History.Input.timerFired { n := 5 } | ",
            "SyncCore.History.Input.resetPeer 5"
        ),
        concat!(
            "(SyncCore.History.Input.wanted (SyncCore.History.Source.opener) { key := { peer := 6, ",
            "thread := some 7, space := 8 }, ",
            "direction := SyncCore.History.Direction.range 7 8, count := 8, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } }) | ",
            "(SyncCore.History.Input.unwanted (SyncCore.History.Source.opener) { key := { peer := 6, ",
            "thread := some 7, space := 8 }, ",
            "direction := SyncCore.History.Direction.range 7 8, count := 8, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } }) | ",
            "(SyncCore.History.Input.answered { n := 5 } (SyncCore.History.Answer.page 13 [7] (some 8) (some 9) true)) | ",
            "(SyncCore.History.Input.candidates { n := 5 } [6]) | ",
            "(SyncCore.History.Input.candidates { n := 5 } []) | ",
            "(SyncCore.History.Input.candidates { n := 5 } [6, 7]) | ",
            "(SyncCore.History.Input.confirmed { n := 5 } [6]) | ",
            "(SyncCore.History.Input.confirmed { n := 5 } []) | ",
            "(SyncCore.History.Input.confirmed { n := 5 } [6, 7]) | ",
            "(SyncCore.History.Input.confirmFailed { n := 5 } (SyncCore.RequestError.floodWait 6)) | ",
            "(SyncCore.History.Input.committed { n := 5 } (SyncCore.History.CommitResult.applied)) | ",
            "(SyncCore.History.Input.timerFired { n := 5 }) | ",
            "(SyncCore.History.Input.resetPeer 5)"
        ),
        concat!(
            "wanted,unwanted,answered,candidates,confirmed,confirmFailed,committed,",
            "timerFired,resetPeer"
        ),
        concat!(
            "SyncCore.History.Input.wanted (SyncCore.History.Source.opener) { key := { peer := 0, ",
            "thread := none, space := 0 }, ",
            "direction := SyncCore.History.Direction.range 0 0, count := 0, ",
            "shape := { aroundInfers := false, sparseAround := false, implicit := false, ",
            "reconciles := false, validates := false, occupied := false } } | ",
            "SyncCore.History.Input.wanted (SyncCore.History.Source.opener) { key := { peer := 0, ",
            "thread := none, space := 0 }, ",
            "direction := SyncCore.History.Direction.range 0 0, count := 0, ",
            "shape := { aroundInfers := false, sparseAround := false, implicit := false, ",
            "reconciles := false, validates := false, occupied := false } }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn history_effect_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2History",
        &[
            "eq:History.Effect:5:5",
            "repr:History.Effect:5:5",
            "argument:History.Effect:5:5",
            "match:History.Effect:5:5",
            "default:History.Effect:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6/7/8/9/10/11/12/13/14/15/16/17/18/19/20/21/22/23/24/25/26/27/28/29",
        concat!(
            "SyncCore.History.Effect.send { n := 5 } { key := { peer := 6, thread := some 7, ",
            "space := 8 }, direction := SyncCore.History.Direction.range 7 8, count := 8, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } } { offsetId := 7, ",
            "addOffset := 8, limit := 9, maxId := 10, minId := 11, lo := 12, hi := 13 } | ",
            "SyncCore.History.Effect.readCandidates { n := 5 } { key := { peer := 6, ",
            "thread := some 7, space := 8 }, ",
            "direction := SyncCore.History.Direction.range 7 8, count := 8, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } } (7, ",
            "8) [8] (some 16) | ",
            "SyncCore.History.Effect.readCandidates { n := 5 } { key := { peer := 6, ",
            "thread := some 7, space := 8 }, ",
            "direction := SyncCore.History.Direction.range 7 8, count := 8, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } } (7, 8) [] none | ",
            "SyncCore.History.Effect.readCandidates { n := 5 } { key := { peer := 6, ",
            "thread := some 7, space := 8 }, ",
            "direction := SyncCore.History.Direction.range 7 8, count := 8, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } } (7, 8) [8, ",
            "9] (some 16) | SyncCore.History.Effect.confirm { n := 5 } { key := { peer := 6, ",
            "thread := some 7, space := 8 }, ",
            "direction := SyncCore.History.Direction.range 7 8, count := 8, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } } [7] (some 15) | ",
            "SyncCore.History.Effect.confirm { n := 5 } { key := { peer := 6, ",
            "thread := some 7, space := 8 }, ",
            "direction := SyncCore.History.Direction.range 7 8, count := 8, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } } [] none | ",
            "SyncCore.History.Effect.confirm { n := 5 } { key := { peer := 6, ",
            "thread := some 7, space := 8 }, ",
            "direction := SyncCore.History.Direction.range 7 8, count := 8, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } } [7, 8] (some 15) | ",
            "SyncCore.History.Effect.commit { n := 5 } { entry := { key := { peer := 6, ",
            "thread := none, space := 8 }, ",
            "direction := SyncCore.History.Direction.range 7 8, count := 8, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } }, ",
            "content := some 14, closed := (8, 9), gone := [9] } | ",
            "SyncCore.History.Effect.startTimer { n := 5 } 6 | ",
            "SyncCore.History.Effect.cancel { n := 5 }"
        ),
        concat!(
            "(SyncCore.History.Effect.send { n := 5 } { key := { peer := 6, ",
            "thread := some 7, space := 8 }, ",
            "direction := SyncCore.History.Direction.range 7 8, count := 8, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } } { offsetId := 7, ",
            "addOffset := 8, limit := 9, maxId := 10, minId := 11, lo := 12, hi := 13 }) | ",
            "(SyncCore.History.Effect.readCandidates { n := 5 } { key := { peer := 6, ",
            "thread := some 7, space := 8 }, ",
            "direction := SyncCore.History.Direction.range 7 8, count := 8, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } } (7, ",
            "8) [8] (some 16)) | ",
            "(SyncCore.History.Effect.readCandidates { n := 5 } { key := { peer := 6, ",
            "thread := some 7, space := 8 }, ",
            "direction := SyncCore.History.Direction.range 7 8, count := 8, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } } (7, 8) [] none) | ",
            "(SyncCore.History.Effect.readCandidates { n := 5 } { key := { peer := 6, ",
            "thread := some 7, space := 8 }, ",
            "direction := SyncCore.History.Direction.range 7 8, count := 8, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } } (7, 8) [8, ",
            "9] (some 16)) | ",
            "(SyncCore.History.Effect.confirm { n := 5 } { key := { peer := 6, ",
            "thread := some 7, space := 8 }, ",
            "direction := SyncCore.History.Direction.range 7 8, count := 8, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } } [7] (some 15)) | ",
            "(SyncCore.History.Effect.confirm { n := 5 } { key := { peer := 6, ",
            "thread := some 7, space := 8 }, ",
            "direction := SyncCore.History.Direction.range 7 8, count := 8, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } } [] none) | ",
            "(SyncCore.History.Effect.confirm { n := 5 } { key := { peer := 6, ",
            "thread := some 7, space := 8 }, ",
            "direction := SyncCore.History.Direction.range 7 8, count := 8, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } } [7, 8] (some 15)) | ",
            "(SyncCore.History.Effect.commit { n := 5 } { entry := { key := { peer := 6, ",
            "thread := none, space := 8 }, ",
            "direction := SyncCore.History.Direction.range 7 8, count := 8, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } }, ",
            "content := some 14, closed := (8, 9), gone := [9] }) | ",
            "(SyncCore.History.Effect.startTimer { n := 5 } 6) | ",
            "(SyncCore.History.Effect.cancel { n := 5 })"
        ),
        "send,readCandidates,confirm,commit,startTimer,cancel",
        concat!(
            "SyncCore.History.Effect.send { n := 0 } { key := { peer := 0, thread := none, ",
            "space := 0 }, direction := SyncCore.History.Direction.range 0 0, count := 0, ",
            "shape := { aroundInfers := false, sparseAround := false, implicit := false, ",
            "reconciles := false, validates := false, occupied := false } } { offsetId := 0, ",
            "addOffset := 0, limit := 0, maxId := 0, minId := 0, lo := 0, hi := 0 } | ",
            "SyncCore.History.Effect.send { n := 0 } { key := { peer := 0, thread := none, ",
            "space := 0 }, direction := SyncCore.History.Direction.range 0 0, count := 0, ",
            "shape := { aroundInfers := false, sparseAround := false, implicit := false, ",
            "reconciles := false, validates := false, occupied := false } } { offsetId := 0, ",
            "addOffset := 0, limit := 0, maxId := 0, minId := 0, lo := 0, hi := 0 }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn a_fill_request_bounds_follow_the_direction_and_stay_inside_the_id_space() {
    let actual = common::run("Boundary2History", &["bounds:5"]);
    let expected = [concat!(
        "4,-10,10,21,4,5,20 1,-100,100,2147483647,0,1,2147483646 2147483646,-5,5,",
        "2147483647,2147483646,2147483647,2147483647 21,0,7,21,5,5,20 2147483647,0,7,",
        "2147483647,0,1,2147483646 2147483649,0,7,2147483649,2147483647,2147483647,",
        "2147483647 50,-4,9,2147483647,0,1,2147483646"
    )];
    assert_eq!(actual, expected);
}

#[test]
fn around_ranges_use_server_positions_and_order_ids_nearest_the_edge() {
    let actual = common::run("Boundary2History", &["ranges:5"]);
    let expected = [concat!(
        "[none, (some 5), none, (some 10)] [none, (some (8, 12)), (some (1, ",
        "2147483646)), (some (8, 2147483646)), (some (8, 12)), (some (8, 12))] [5, 5, ",
        "0] [9, 11] [9, 11] [9, 11, 6, 14]"
    )];
    assert_eq!(actual, expected);
}

#[test]
fn confirmation_cuts_the_range_before_the_nearest_unconfirmed_id() {
    let actual = common::run("Boundary2History", &["confirm:5"]);
    let expected = [concat!(
        "[([9, 11], (7, 13)), ([9], (7, 10)), ([6], (5, 7)), ([18], (9, 20)), ([], (1, ",
        "20))]"
    )];
    assert_eq!(actual, expected);
}

#[test]
fn a_page_closes_the_range_its_shape_and_direction_justify() {
    let actual = common::run("Boundary2History", &["closed:5"]);
    let expected = [concat!(
        "[(3, 30), (31, 30), (3, 30), (8, 12), (3, 30), (8, 12), (1, 2147483646), (10, ",
        "15), (12, 20)]"
    )];
    assert_eq!(actual, expected);
}
