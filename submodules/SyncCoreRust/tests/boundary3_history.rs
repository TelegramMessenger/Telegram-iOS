mod common;

#[test]
fn history_stage_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary3History",
        &[
            "eq:History.Stage:5:5",
            "repr:History.Stage:5:5",
            "argument:History.Stage:5:5",
            "match:History.Stage:5:5",
            "default:History.Stage:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6/7/8/9/10/11/12/13/14",
        concat!(
            "SyncCore.History.Stage.request 5 | SyncCore.History.Stage.reading (some 12) (6, ",
            "7) 7 | SyncCore.History.Stage.reading none (6, 7) 7 | ",
            "SyncCore.History.Stage.confirming (some 12) (6, 7) 7 | ",
            "SyncCore.History.Stage.confirming none (6, 7) 7 | ",
            "SyncCore.History.Stage.committing"
        ),
        concat!(
            "(SyncCore.History.Stage.request 5) | ",
            "(SyncCore.History.Stage.reading (some 12) (6, 7) 7) | ",
            "(SyncCore.History.Stage.reading none (6, 7) 7) | ",
            "(SyncCore.History.Stage.confirming (some 12) (6, 7) 7) | ",
            "(SyncCore.History.Stage.confirming none (6, 7) 7) | ",
            "(SyncCore.History.Stage.committing)"
        ),
        "request,reading,confirming,committing",
        "SyncCore.History.Stage.request 0 | SyncCore.History.Stage.request 0",
    ];
    assert_eq!(actual, expected);
}

#[test]
fn history_fill_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary3History",
        &[
            "eq:History.Fill:5:5",
            "repr:History.Fill:5:5",
            "argument:History.Fill:5:5",
            "default:History.Fill:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5",
        concat!(
            "{ token := { n := 5 }, source := SyncCore.History.Source.opener, ",
            "entry := { key := { peer := 7, thread := some 8, space := 9 }, ",
            "direction := SyncCore.History.Direction.range 8 9, count := 9, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } }, ",
            "stage := SyncCore.History.Stage.request 8 }"
        ),
        concat!(
            "{ token := { n := 5 }, source := SyncCore.History.Source.opener, ",
            "entry := { key := { peer := 7, thread := some 8, space := 9 }, ",
            "direction := SyncCore.History.Direction.range 8 9, count := 9, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } }, ",
            "stage := SyncCore.History.Stage.request 8 }"
        ),
        concat!(
            "{ token := { n := 0 }, source := SyncCore.History.Source.opener, ",
            "entry := { key := { peer := 0, thread := none, space := 0 }, ",
            "direction := SyncCore.History.Direction.range 0 0, count := 0, ",
            "shape := { aroundInfers := false, sparseAround := false, implicit := false, ",
            "reconciles := false, validates := false, occupied := false } }, ",
            "stage := SyncCore.History.Stage.request 0 } | { token := { n := 0 }, ",
            "source := SyncCore.History.Source.opener, entry := { key := { peer := 0, ",
            "thread := none, space := 0 }, ",
            "direction := SyncCore.History.Direction.range 0 0, count := 0, ",
            "shape := { aroundInfers := false, sparseAround := false, implicit := false, ",
            "reconciles := false, validates := false, occupied := false } }, ",
            "stage := SyncCore.History.Stage.request 0 }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn history_waiting_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary3History",
        &[
            "eq:History.Waiting:5:5",
            "repr:History.Waiting:5:5",
            "argument:History.Waiting:5:5",
            "default:History.Waiting:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4",
        concat!(
            "{ entry := { key := { peer := 5, thread := some 6, space := 7 }, ",
            "direction := SyncCore.History.Direction.range 6 7, count := 7, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } }, ",
            "timer := some { n := 6 }, failures := 7 } | { entry := { key := { peer := 5, ",
            "thread := some 6, space := 7 }, ",
            "direction := SyncCore.History.Direction.range 6 7, count := 7, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } }, timer := none, ",
            "failures := 7 }"
        ),
        concat!(
            "{ entry := { key := { peer := 5, thread := some 6, space := 7 }, ",
            "direction := SyncCore.History.Direction.range 6 7, count := 7, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } }, ",
            "timer := some { n := 6 }, failures := 7 } | { entry := { key := { peer := 5, ",
            "thread := some 6, space := 7 }, ",
            "direction := SyncCore.History.Direction.range 6 7, count := 7, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } }, timer := none, ",
            "failures := 7 }"
        ),
        concat!(
            "{ entry := { key := { peer := 0, thread := none, space := 0 }, ",
            "direction := SyncCore.History.Direction.range 0 0, count := 0, ",
            "shape := { aroundInfers := false, sparseAround := false, implicit := false, ",
            "reconciles := false, validates := false, occupied := false } }, timer := none, ",
            "failures := 0 } | { entry := { key := { peer := 0, thread := none, ",
            "space := 0 }, direction := SyncCore.History.Direction.range 0 0, count := 0, ",
            "shape := { aroundInfers := false, sparseAround := false, implicit := false, ",
            "reconciles := false, validates := false, occupied := false } }, timer := none, ",
            "failures := 0 }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn history_state_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary3History",
        &[
            "eq:History.State:5:5",
            "repr:History.State:5:5",
            "argument:History.State:5:5",
            "default:History.State:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6/7/8/9/10/11/12/13",
        concat!(
            "{ wanted := [(SyncCore.History.Source.opener, { key := { peer := 6, ",
            "thread := some 7, space := 8 }, ",
            "direction := SyncCore.History.Direction.range 7 8, count := 8, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } })], ",
            "running := [{ token := { n := 6 }, source := SyncCore.History.Source.opener, ",
            "entry := { key := { peer := 8, thread := none, space := 10 }, ",
            "direction := SyncCore.History.Direction.range 9 10, count := 10, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } }, ",
            "stage := SyncCore.History.Stage.committing }], ",
            "waiting := [{ entry := { key := { peer := 7, thread := none, space := 9 }, ",
            "direction := SyncCore.History.Direction.range 8 9, count := 9, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } }, ",
            "timer := some { n := 8 }, failures := 9 }], paused := [({ key := { peer := 8, ",
            "thread := some 9, space := 10 }, ",
            "direction := SyncCore.History.Direction.range 9 10, count := 10, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } }, { n := 9 })], ",
            "nextToken := 9 } | { wanted := [], running := [], waiting := [], paused := [], ",
            "nextToken := 9 } | { wanted := [(SyncCore.History.Source.opener, ",
            "{ key := { peer := 6, thread := some 7, space := 8 }, ",
            "direction := SyncCore.History.Direction.range 7 8, count := 8, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } }), ",
            "(SyncCore.History.Source.view, { key := { peer := 6, thread := some 7, ",
            "space := 8 }, direction := SyncCore.History.Direction.range 7 8, count := 8, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } }), ",
            "(SyncCore.History.Source.opener, { key := { peer := 6, thread := some 7, ",
            "space := 8 }, direction := SyncCore.History.Direction.range 7 8, count := 8, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } })], ",
            "running := [{ token := { n := 6 }, source := SyncCore.History.Source.opener, ",
            "entry := { key := { peer := 8, thread := none, space := 10 }, ",
            "direction := SyncCore.History.Direction.range 9 10, count := 10, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } }, ",
            "stage := SyncCore.History.Stage.committing }, { token := { n := 7 }, ",
            "source := SyncCore.History.Source.opener, entry := { key := { peer := 8, ",
            "thread := none, space := 10 }, ",
            "direction := SyncCore.History.Direction.range 9 10, count := 10, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } }, ",
            "stage := SyncCore.History.Stage.committing }, { token := { n := 6 }, ",
            "source := SyncCore.History.Source.opener, entry := { key := { peer := 8, ",
            "thread := none, space := 10 }, ",
            "direction := SyncCore.History.Direction.range 9 10, count := 10, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } }, ",
            "stage := SyncCore.History.Stage.committing }], ",
            "waiting := [{ entry := { key := { peer := 7, thread := none, space := 9 }, ",
            "direction := SyncCore.History.Direction.range 8 9, count := 9, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } }, ",
            "timer := some { n := 8 }, failures := 9 }, { entry := { key := { peer := 8, ",
            "thread := none, space := 9 }, ",
            "direction := SyncCore.History.Direction.range 8 9, count := 9, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } }, ",
            "timer := some { n := 8 }, failures := 9 }, { entry := { key := { peer := 7, ",
            "thread := none, space := 9 }, ",
            "direction := SyncCore.History.Direction.range 8 9, count := 9, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } }, ",
            "timer := some { n := 8 }, failures := 9 }], paused := [({ key := { peer := 8, ",
            "thread := some 9, space := 10 }, ",
            "direction := SyncCore.History.Direction.range 9 10, count := 10, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } }, { n := 9 }), ",
            "({ key := { peer := 9, thread := some 9, space := 10 }, ",
            "direction := SyncCore.History.Direction.range 9 10, count := 10, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } }, { n := 9 }), ",
            "({ key := { peer := 8, thread := some 9, space := 10 }, ",
            "direction := SyncCore.History.Direction.range 9 10, count := 10, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } }, { n := 9 })], ",
            "nextToken := 9 }"
        ),
        concat!(
            "{ wanted := [(SyncCore.History.Source.opener, { key := { peer := 6, ",
            "thread := some 7, space := 8 }, ",
            "direction := SyncCore.History.Direction.range 7 8, count := 8, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } })], ",
            "running := [{ token := { n := 6 }, source := SyncCore.History.Source.opener, ",
            "entry := { key := { peer := 8, thread := none, space := 10 }, ",
            "direction := SyncCore.History.Direction.range 9 10, count := 10, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } }, ",
            "stage := SyncCore.History.Stage.committing }], ",
            "waiting := [{ entry := { key := { peer := 7, thread := none, space := 9 }, ",
            "direction := SyncCore.History.Direction.range 8 9, count := 9, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } }, ",
            "timer := some { n := 8 }, failures := 9 }], paused := [({ key := { peer := 8, ",
            "thread := some 9, space := 10 }, ",
            "direction := SyncCore.History.Direction.range 9 10, count := 10, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } }, { n := 9 })], ",
            "nextToken := 9 } | { wanted := [], running := [], waiting := [], paused := [], ",
            "nextToken := 9 } | { wanted := [(SyncCore.History.Source.opener, ",
            "{ key := { peer := 6, thread := some 7, space := 8 }, ",
            "direction := SyncCore.History.Direction.range 7 8, count := 8, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } }), ",
            "(SyncCore.History.Source.view, { key := { peer := 6, thread := some 7, ",
            "space := 8 }, direction := SyncCore.History.Direction.range 7 8, count := 8, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } }), ",
            "(SyncCore.History.Source.opener, { key := { peer := 6, thread := some 7, ",
            "space := 8 }, direction := SyncCore.History.Direction.range 7 8, count := 8, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } })], ",
            "running := [{ token := { n := 6 }, source := SyncCore.History.Source.opener, ",
            "entry := { key := { peer := 8, thread := none, space := 10 }, ",
            "direction := SyncCore.History.Direction.range 9 10, count := 10, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } }, ",
            "stage := SyncCore.History.Stage.committing }, { token := { n := 7 }, ",
            "source := SyncCore.History.Source.opener, entry := { key := { peer := 8, ",
            "thread := none, space := 10 }, ",
            "direction := SyncCore.History.Direction.range 9 10, count := 10, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } }, ",
            "stage := SyncCore.History.Stage.committing }, { token := { n := 6 }, ",
            "source := SyncCore.History.Source.opener, entry := { key := { peer := 8, ",
            "thread := none, space := 10 }, ",
            "direction := SyncCore.History.Direction.range 9 10, count := 10, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } }, ",
            "stage := SyncCore.History.Stage.committing }], ",
            "waiting := [{ entry := { key := { peer := 7, thread := none, space := 9 }, ",
            "direction := SyncCore.History.Direction.range 8 9, count := 9, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } }, ",
            "timer := some { n := 8 }, failures := 9 }, { entry := { key := { peer := 8, ",
            "thread := none, space := 9 }, ",
            "direction := SyncCore.History.Direction.range 8 9, count := 9, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } }, ",
            "timer := some { n := 8 }, failures := 9 }, { entry := { key := { peer := 7, ",
            "thread := none, space := 9 }, ",
            "direction := SyncCore.History.Direction.range 8 9, count := 9, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } }, ",
            "timer := some { n := 8 }, failures := 9 }], paused := [({ key := { peer := 8, ",
            "thread := some 9, space := 10 }, ",
            "direction := SyncCore.History.Direction.range 9 10, count := 10, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } }, { n := 9 }), ",
            "({ key := { peer := 9, thread := some 9, space := 10 }, ",
            "direction := SyncCore.History.Direction.range 9 10, count := 10, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } }, { n := 9 }), ",
            "({ key := { peer := 8, thread := some 9, space := 10 }, ",
            "direction := SyncCore.History.Direction.range 9 10, count := 10, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } }, { n := 9 })], ",
            "nextToken := 9 }"
        ),
        concat!(
            "{ wanted := [], running := [], waiting := [], paused := [], nextToken := 0 } | ",
            "{ wanted := [], running := [], waiting := [], paused := [], nextToken := 0 }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn history_stepped_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary3History",
        &[
            "eq:History.Stepped:5:5",
            "repr:History.Stepped:5:5",
            "argument:History.Stepped:5:5",
            "default:History.Stepped:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4",
        concat!(
            "{ state := { wanted := [(SyncCore.History.Source.opener, { key := { peer := 6, ",
            "thread := none, space := 8 }, ",
            "direction := SyncCore.History.Direction.range 7 8, count := 8, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } })], ",
            "running := [{ token := { n := 6 }, source := SyncCore.History.Source.opener, ",
            "entry := { key := { peer := 8, thread := none, space := 10 }, ",
            "direction := SyncCore.History.Direction.range 9 10, count := 10, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } }, ",
            "stage := SyncCore.History.Stage.committing }], ",
            "waiting := [{ entry := { key := { peer := 7, thread := none, space := 9 }, ",
            "direction := SyncCore.History.Direction.range 8 9, count := 9, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } }, ",
            "timer := some { n := 8 }, failures := 9 }], paused := [({ key := { peer := 8, ",
            "thread := none, space := 10 }, ",
            "direction := SyncCore.History.Direction.range 9 10, count := 10, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } }, { n := 9 })], ",
            "nextToken := 9 }, ",
            "effects := #[SyncCore.History.Effect.send { n := 6 } { key := { peer := 7, ",
            "thread := none, space := 9 }, ",
            "direction := SyncCore.History.Direction.range 8 9, count := 9, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } } { offsetId := 8, ",
            "addOffset := 9, limit := 10, maxId := 11, minId := 12, lo := 13, ",
            "hi := 14 }] } | { state := { wanted := [(SyncCore.History.Source.opener, ",
            "{ key := { peer := 6, thread := none, space := 8 }, ",
            "direction := SyncCore.History.Direction.range 7 8, count := 8, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } })], ",
            "running := [{ token := { n := 6 }, source := SyncCore.History.Source.opener, ",
            "entry := { key := { peer := 8, thread := none, space := 10 }, ",
            "direction := SyncCore.History.Direction.range 9 10, count := 10, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } }, ",
            "stage := SyncCore.History.Stage.committing }], ",
            "waiting := [{ entry := { key := { peer := 7, thread := none, space := 9 }, ",
            "direction := SyncCore.History.Direction.range 8 9, count := 9, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } }, ",
            "timer := some { n := 8 }, failures := 9 }], paused := [({ key := { peer := 8, ",
            "thread := none, space := 10 }, ",
            "direction := SyncCore.History.Direction.range 9 10, count := 10, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } }, { n := 9 })], ",
            "nextToken := 9 }, effects := #[] } | ",
            "{ state := { wanted := [(SyncCore.History.Source.opener, { key := { peer := 6, ",
            "thread := none, space := 8 }, ",
            "direction := SyncCore.History.Direction.range 7 8, count := 8, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } })], ",
            "running := [{ token := { n := 6 }, source := SyncCore.History.Source.opener, ",
            "entry := { key := { peer := 8, thread := none, space := 10 }, ",
            "direction := SyncCore.History.Direction.range 9 10, count := 10, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } }, ",
            "stage := SyncCore.History.Stage.committing }], ",
            "waiting := [{ entry := { key := { peer := 7, thread := none, space := 9 }, ",
            "direction := SyncCore.History.Direction.range 8 9, count := 9, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } }, ",
            "timer := some { n := 8 }, failures := 9 }], paused := [({ key := { peer := 8, ",
            "thread := none, space := 10 }, ",
            "direction := SyncCore.History.Direction.range 9 10, count := 10, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } }, { n := 9 })], ",
            "nextToken := 9 }, ",
            "effects := #[SyncCore.History.Effect.send { n := 6 } { key := { peer := 7, ",
            "thread := none, space := 9 }, ",
            "direction := SyncCore.History.Direction.range 8 9, count := 9, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } } { offsetId := 8, ",
            "addOffset := 9, limit := 10, maxId := 11, minId := 12, lo := 13, hi := 14 }, ",
            "SyncCore.History.Effect.send { n := 7 } { key := { peer := 7, thread := none, ",
            "space := 9 }, direction := SyncCore.History.Direction.range 8 9, count := 9, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } } { offsetId := 8, ",
            "addOffset := 9, limit := 10, maxId := 11, minId := 12, lo := 13, hi := 14 }, ",
            "SyncCore.History.Effect.send { n := 6 } { key := { peer := 7, thread := none, ",
            "space := 9 }, direction := SyncCore.History.Direction.range 8 9, count := 9, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } } { offsetId := 8, ",
            "addOffset := 9, limit := 10, maxId := 11, minId := 12, lo := 13, hi := 14 }] }"
        ),
        concat!(
            "{ state := { wanted := [(SyncCore.History.Source.opener, { key := { peer := 6, ",
            "thread := none, space := 8 }, ",
            "direction := SyncCore.History.Direction.range 7 8, count := 8, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } })], ",
            "running := [{ token := { n := 6 }, source := SyncCore.History.Source.opener, ",
            "entry := { key := { peer := 8, thread := none, space := 10 }, ",
            "direction := SyncCore.History.Direction.range 9 10, count := 10, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } }, ",
            "stage := SyncCore.History.Stage.committing }], ",
            "waiting := [{ entry := { key := { peer := 7, thread := none, space := 9 }, ",
            "direction := SyncCore.History.Direction.range 8 9, count := 9, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } }, ",
            "timer := some { n := 8 }, failures := 9 }], paused := [({ key := { peer := 8, ",
            "thread := none, space := 10 }, ",
            "direction := SyncCore.History.Direction.range 9 10, count := 10, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } }, { n := 9 })], ",
            "nextToken := 9 }, ",
            "effects := #[SyncCore.History.Effect.send { n := 6 } { key := { peer := 7, ",
            "thread := none, space := 9 }, ",
            "direction := SyncCore.History.Direction.range 8 9, count := 9, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } } { offsetId := 8, ",
            "addOffset := 9, limit := 10, maxId := 11, minId := 12, lo := 13, ",
            "hi := 14 }] } | { state := { wanted := [(SyncCore.History.Source.opener, ",
            "{ key := { peer := 6, thread := none, space := 8 }, ",
            "direction := SyncCore.History.Direction.range 7 8, count := 8, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } })], ",
            "running := [{ token := { n := 6 }, source := SyncCore.History.Source.opener, ",
            "entry := { key := { peer := 8, thread := none, space := 10 }, ",
            "direction := SyncCore.History.Direction.range 9 10, count := 10, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } }, ",
            "stage := SyncCore.History.Stage.committing }], ",
            "waiting := [{ entry := { key := { peer := 7, thread := none, space := 9 }, ",
            "direction := SyncCore.History.Direction.range 8 9, count := 9, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } }, ",
            "timer := some { n := 8 }, failures := 9 }], paused := [({ key := { peer := 8, ",
            "thread := none, space := 10 }, ",
            "direction := SyncCore.History.Direction.range 9 10, count := 10, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } }, { n := 9 })], ",
            "nextToken := 9 }, effects := #[] } | ",
            "{ state := { wanted := [(SyncCore.History.Source.opener, { key := { peer := 6, ",
            "thread := none, space := 8 }, ",
            "direction := SyncCore.History.Direction.range 7 8, count := 8, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } })], ",
            "running := [{ token := { n := 6 }, source := SyncCore.History.Source.opener, ",
            "entry := { key := { peer := 8, thread := none, space := 10 }, ",
            "direction := SyncCore.History.Direction.range 9 10, count := 10, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } }, ",
            "stage := SyncCore.History.Stage.committing }], ",
            "waiting := [{ entry := { key := { peer := 7, thread := none, space := 9 }, ",
            "direction := SyncCore.History.Direction.range 8 9, count := 9, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } }, ",
            "timer := some { n := 8 }, failures := 9 }], paused := [({ key := { peer := 8, ",
            "thread := none, space := 10 }, ",
            "direction := SyncCore.History.Direction.range 9 10, count := 10, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } }, { n := 9 })], ",
            "nextToken := 9 }, ",
            "effects := #[SyncCore.History.Effect.send { n := 6 } { key := { peer := 7, ",
            "thread := none, space := 9 }, ",
            "direction := SyncCore.History.Direction.range 8 9, count := 9, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } } { offsetId := 8, ",
            "addOffset := 9, limit := 10, maxId := 11, minId := 12, lo := 13, hi := 14 }, ",
            "SyncCore.History.Effect.send { n := 7 } { key := { peer := 7, thread := none, ",
            "space := 9 }, direction := SyncCore.History.Direction.range 8 9, count := 9, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } } { offsetId := 8, ",
            "addOffset := 9, limit := 10, maxId := 11, minId := 12, lo := 13, hi := 14 }, ",
            "SyncCore.History.Effect.send { n := 6 } { key := { peer := 7, thread := none, ",
            "space := 9 }, direction := SyncCore.History.Direction.range 8 9, count := 9, ",
            "shape := { aroundInfers := true, sparseAround := true, implicit := true, ",
            "reconciles := true, validates := true, occupied := true } } { offsetId := 8, ",
            "addOffset := 9, limit := 10, maxId := 11, minId := 12, lo := 13, hi := 14 }] }"
        ),
        concat!(
            "{ state := { wanted := [], running := [], waiting := [], paused := [], ",
            "nextToken := 0 }, effects := #[] } | { state := { wanted := [], running := [], ",
            "waiting := [], paused := [], nextToken := 0 }, effects := #[] }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn history_id_range_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary3History",
        &[
            "eq:History.IdRange:5:5",
            "repr:History.IdRange:5:5",
            "argument:History.IdRange:5:5",
            "default:History.IdRange:5:5",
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
fn a_fresh_machine_and_default_host_values_are_empty() {
    let actual = common::run("Boundary3History", &["blank:5"]);
    let expected = ["w[] r[] b[] p[] n0 0/0/-/0-0/[] cancel(0) 5"];
    assert_eq!(actual, expected);
}

#[test]
fn views_preempt_the_preloader_which_keeps_three_slots() {
    let actual = common::run("Boundary3History", &["slots:5"]);
    let expected = [concat!(
        "send(0,A,11/0/100/11/0/1-10) ; cancel(0) send(1,B,50/-50/100/M/0/1-T) ; send(2,",
        "C,4/-100/100/21/4/5-20) ; send(3,D,7/-50/100/M/0/1-T) ; send(4,E,31/0/60/31/0/",
        "1-30) ; - ; - ; cancel(4) send(5,F,31/0/60/31/0/",
        "1-30) ; - ; cancel(1) ; - ; w[p:F,p:D,p:C] r[5:p:F:q0,3:p:D:q0,",
        "2:p:C:q0] b[] p[] n6"
    )];
    assert_eq!(actual, expected);
}

#[test]
fn fills_confirm_commit_pause_and_back_off_stale_tokens_ignored() {
    let actual = common::run("Boundary3History", &["flow:5"]);
    let expected = [concat!(
        "send(0,A,11/0/100/11/0/1-10) ; read(1,A,6-10,[8,6],77) ; - ; - ; confirm(2,A,[9,",
        "7],77) ; - ; commit(3,A,6-10,[7],77) ; - ; - ; - ; - ; - ; - ; timer(4,",
        "20000) send(5,B,50/-50/100/M/0/",
        "1-T) ; w[v:B] r[5:v:B:q0] b[] p[A:4] n6 ; - ; - ; timer(6,200) ; send(7,A,11/0/",
        "100/11/0/1-10) ; read(8,A,1-10,[],-) ; commit(9,A,1-10,[],-) ; timer(10,",
        "200) ; send(11,B,50/-50/100/M/0/1-T) ; timer(12,400) ; send(13,A,11/0/100/11/0/",
        "1-10) ; read(14,A,1-10,[],5) ; confirm(15,A,[3],5) ; timer(16,400) ; w[v:A,",
        "v:B] r[] b[A:16f2,B:12f2] p[] n17 ; - ; - ; - ; w[] r[] b[] p[] n17"
    )];
    assert_eq!(actual, expected);
}

#[test]
fn fills_end_on_definite_errors_openers_and_peer_resets_end_pauses() {
    let actual = common::run("Boundary3History", &["ends:5"]);
    let expected = [concat!(
        "send(0,C,4/-100/100/21/4/5-20) ; timer(1,20000) ; send(2,C,4/-100/100/21/4/",
        "5-20) ; timer(3,20000) ; send(4,C,4/-100/100/21/4/5-20) ; commit(5,C,5-12,[],",
        "9) ; send(6,D,7/-50/100/M/0/1-T) ; - ; timer(7,20000) ; commit(8,D,7-7,[],",
        "1) ; timer(9,20000) ; send(10,C,4/-100/100/21/4/5-20) ; send(11,A,11/0/100/11/0/",
        "1-10) ; read(12,A,4-10,[4],3) ; confirm(13,A,[5],3) ; timer(14,20000) ; w[v:A,",
        "v:D,o:C,v:C] r[10:o:C:q0] b[] p[A:14,D:9] n15"
    )];
    assert_eq!(actual, expected);
}

#[test]
fn an_ending_fill_replaces_an_older_pause_and_backoff_of_its_entry() {
    let actual = common::run("Boundary3History", &["stale:5"]);
    let expected = ["timer(7,20000) ; w[v:A] r[] b[] p[A:7,C:6] n8"];
    assert_eq!(actual, expected);
}
