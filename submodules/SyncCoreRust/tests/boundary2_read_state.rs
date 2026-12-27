mod common;

#[test]
fn read_state_key_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2ReadState",
        &[
            "eq:ReadState.Key:5:5",
            "repr:ReadState.Key:5:5",
            "argument:ReadState.Key:5:5",
            "default:ReadState.Key:5:5",
        ],
    );
    let expected = [
        "0/1/2/3",
        "{ peer := 5, thread := some 6 } | { peer := 5, thread := none }",
        "{ peer := 5, thread := some 6 } | { peer := 5, thread := none }",
        "{ peer := 0, thread := none } | { peer := 0, thread := none }",
    ];
    assert_eq!(actual, expected);
}

#[test]
fn read_state_request_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2ReadState",
        &[
            "eq:ReadState.Request:5:5",
            "repr:ReadState.Request:5:5",
            "argument:ReadState.Request:5:5",
            "match:ReadState.Request:5:5",
            "default:ReadState.Request:5:5",
        ],
    );
    let expected = [
        "0/1/2",
        "SyncCore.ReadState.Request.push 5 | SyncCore.ReadState.Request.validate",
        "(SyncCore.ReadState.Request.push 5) | (SyncCore.ReadState.Request.validate)",
        "push,validate",
        "SyncCore.ReadState.Request.push 0 | SyncCore.ReadState.Request.push 0",
    ];
    assert_eq!(actual, expected);
}

#[test]
fn read_state_answer_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2ReadState",
        &[
            "eq:ReadState.Answer:5:5",
            "repr:ReadState.Answer:5:5",
            "argument:ReadState.Answer:5:5",
            "match:ReadState.Answer:5:5",
            "default:ReadState.Answer:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6/7",
        concat!(
            "SyncCore.ReadState.Answer.pushed 12 | SyncCore.ReadState.Answer.state 5 13 | ",
            "SyncCore.ReadState.Answer.failed (SyncCore.RequestError.floodWait 5)"
        ),
        concat!(
            "(SyncCore.ReadState.Answer.pushed 12) | ",
            "(SyncCore.ReadState.Answer.state 5 13) | ",
            "(SyncCore.ReadState.Answer.failed (SyncCore.RequestError.floodWait 5))"
        ),
        "pushed,state,failed",
        concat!(
            "SyncCore.ReadState.Answer.failed (SyncCore.RequestError.transient) | ",
            "SyncCore.ReadState.Answer.failed (SyncCore.RequestError.transient)"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn read_state_plan_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2ReadState",
        &[
            "eq:ReadState.Plan:5:5",
            "repr:ReadState.Plan:5:5",
            "argument:ReadState.Plan:5:5",
            "match:ReadState.Plan:5:5",
            "default:ReadState.Plan:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6/7/8/9/10/11/12",
        concat!(
            "SyncCore.ReadState.Plan.pushed { peer := 5, thread := some 6 } 6 14 | ",
            "SyncCore.ReadState.Plan.validated { peer := 5, thread := some 6 } 6 14 | ",
            "SyncCore.ReadState.Plan.rejected { peer := 5, ",
            "thread := some 6 } 6 (SyncCore.RequestError.floodWait 7)"
        ),
        concat!(
            "(SyncCore.ReadState.Plan.pushed { peer := 5, thread := some 6 } 6 14) | ",
            "(SyncCore.ReadState.Plan.validated { peer := 5, thread := some 6 } 6 14) | ",
            "(SyncCore.ReadState.Plan.rejected { peer := 5, ",
            "thread := some 6 } 6 (SyncCore.RequestError.floodWait 7))"
        ),
        "pushed,validated,rejected",
        concat!(
            "SyncCore.ReadState.Plan.rejected { peer := 0, ",
            "thread := none } 0 (SyncCore.RequestError.transient) | ",
            "SyncCore.ReadState.Plan.rejected { peer := 0, ",
            "thread := none } 0 (SyncCore.RequestError.transient)"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn read_state_commit_result_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2ReadState",
        &[
            "eq:ReadState.CommitResult:5:5",
            "repr:ReadState.CommitResult:5:5",
            "argument:ReadState.CommitResult:5:5",
            "match:ReadState.CommitResult:5:5",
            "default:ReadState.CommitResult:5:5",
        ],
    );
    let expected = [
        "0/1",
        concat!(
            "SyncCore.ReadState.CommitResult.applied | ",
            "SyncCore.ReadState.CommitResult.superseded"
        ),
        concat!(
            "(SyncCore.ReadState.CommitResult.applied) | ",
            "(SyncCore.ReadState.CommitResult.superseded)"
        ),
        "applied,superseded",
        concat!(
            "SyncCore.ReadState.CommitResult.applied | ",
            "SyncCore.ReadState.CommitResult.applied"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn read_state_input_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2ReadState",
        &[
            "eq:ReadState.Input:5:5",
            "repr:ReadState.Input:5:5",
            "argument:ReadState.Input:5:5",
            "match:ReadState.Input:5:5",
            "default:ReadState.Input:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6/7/8/9/10/11/12/13/14/15/16",
        concat!(
            "SyncCore.ReadState.Input.changed { peer := 5, thread := some 6 } 6 | ",
            "SyncCore.ReadState.Input.validate { peer := 5, thread := some 6 } 6 | ",
            "SyncCore.ReadState.Input.dropped { peer := 5, thread := some 6 } | ",
            "SyncCore.ReadState.Input.answered { n := 5 } (SyncCore.ReadState.Answer.pushed 13) | ",
            "SyncCore.ReadState.Input.committed { n := 5 } (SyncCore.ReadState.CommitResult.applied) | ",
            "SyncCore.ReadState.Input.timerFired { n := 5 }"
        ),
        concat!(
            "(SyncCore.ReadState.Input.changed { peer := 5, thread := some 6 } 6) | ",
            "(SyncCore.ReadState.Input.validate { peer := 5, thread := some 6 } 6) | ",
            "(SyncCore.ReadState.Input.dropped { peer := 5, thread := some 6 }) | ",
            "(SyncCore.ReadState.Input.answered { n := 5 } (SyncCore.ReadState.Answer.pushed 13)) | ",
            "(SyncCore.ReadState.Input.committed { n := 5 } (SyncCore.ReadState.CommitResult.applied)) | ",
            "(SyncCore.ReadState.Input.timerFired { n := 5 })"
        ),
        "changed,validate,dropped,answered,committed,timerFired",
        concat!(
            "SyncCore.ReadState.Input.changed { peer := 0, thread := none } 0 | ",
            "SyncCore.ReadState.Input.changed { peer := 0, thread := none } 0"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn read_state_effect_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2ReadState",
        &[
            "eq:ReadState.Effect:5:5",
            "repr:ReadState.Effect:5:5",
            "argument:ReadState.Effect:5:5",
            "match:ReadState.Effect:5:5",
            "default:ReadState.Effect:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6/7/8/9/10/11/12/13",
        concat!(
            "SyncCore.ReadState.Effect.send { n := 5 } { peer := 6, ",
            "thread := some 7 } (SyncCore.ReadState.Request.push 7) | ",
            "SyncCore.ReadState.Effect.commit { n := 5 } (SyncCore.ReadState.Plan.pushed { peer := 6, ",
            "thread := some 7 } 7 15) | SyncCore.ReadState.Effect.startTimer { n := 5 } 6 | ",
            "SyncCore.ReadState.Effect.cancel { n := 5 }"
        ),
        concat!(
            "(SyncCore.ReadState.Effect.send { n := 5 } { peer := 6, ",
            "thread := some 7 } (SyncCore.ReadState.Request.push 7)) | ",
            "(SyncCore.ReadState.Effect.commit { n := 5 } (SyncCore.ReadState.Plan.pushed { peer := 6, ",
            "thread := some 7 } 7 15)) | ",
            "(SyncCore.ReadState.Effect.startTimer { n := 5 } 6) | ",
            "(SyncCore.ReadState.Effect.cancel { n := 5 })"
        ),
        "send,commit,startTimer,cancel",
        concat!(
            "SyncCore.ReadState.Effect.send { n := 0 } { peer := 0, ",
            "thread := none } (SyncCore.ReadState.Request.push 0) | ",
            "SyncCore.ReadState.Effect.send { n := 0 } { peer := 0, ",
            "thread := none } (SyncCore.ReadState.Request.push 0)"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn read_state_want_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2ReadState",
        &[
            "eq:ReadState.Want:5:5",
            "repr:ReadState.Want:5:5",
            "argument:ReadState.Want:5:5",
            "default:ReadState.Want:5:5",
        ],
    );
    let expected = [
        "0/1/2/3",
        concat!(
            "{ key := { peer := 5, thread := some 6 }, mark := 6, push := true } | ",
            "{ key := { peer := 5, thread := some 6 }, mark := 6, push := false }"
        ),
        concat!(
            "{ key := { peer := 5, thread := some 6 }, mark := 6, push := true } | ",
            "{ key := { peer := 5, thread := some 6 }, mark := 6, push := false }"
        ),
        concat!(
            "{ key := { peer := 0, thread := none }, mark := 0, push := false } | ",
            "{ key := { peer := 0, thread := none }, mark := 0, push := false }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn read_state_stage_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2ReadState",
        &[
            "eq:ReadState.Stage:5:5",
            "repr:ReadState.Stage:5:5",
            "argument:ReadState.Stage:5:5",
            "match:ReadState.Stage:5:5",
            "default:ReadState.Stage:5:5",
        ],
    );
    let expected = [
        "0/1",
        "SyncCore.ReadState.Stage.request | SyncCore.ReadState.Stage.committing",
        "(SyncCore.ReadState.Stage.request) | (SyncCore.ReadState.Stage.committing)",
        "request,committing",
        "SyncCore.ReadState.Stage.request | SyncCore.ReadState.Stage.request",
    ];
    assert_eq!(actual, expected);
}

#[test]
fn read_state_op_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2ReadState",
        &[
            "eq:ReadState.Op:5:5",
            "repr:ReadState.Op:5:5",
            "argument:ReadState.Op:5:5",
            "default:ReadState.Op:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4",
        concat!(
            "{ token := { n := 5 }, want := { key := { peer := 6, thread := some 7 }, ",
            "mark := 7, push := true }, failures := 7, ",
            "stage := SyncCore.ReadState.Stage.request }"
        ),
        concat!(
            "{ token := { n := 5 }, want := { key := { peer := 6, thread := some 7 }, ",
            "mark := 7, push := true }, failures := 7, ",
            "stage := SyncCore.ReadState.Stage.request }"
        ),
        concat!(
            "{ token := { n := 0 }, want := { key := { peer := 0, thread := none }, ",
            "mark := 0, push := false }, failures := 0, ",
            "stage := SyncCore.ReadState.Stage.request } | { token := { n := 0 }, ",
            "want := { key := { peer := 0, thread := none }, mark := 0, push := false }, ",
            "failures := 0, stage := SyncCore.ReadState.Stage.request }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn read_state_waiting_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2ReadState",
        &[
            "eq:ReadState.Waiting:5:5",
            "repr:ReadState.Waiting:5:5",
            "argument:ReadState.Waiting:5:5",
            "default:ReadState.Waiting:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4",
        concat!(
            "{ key := { peer := 5, thread := some 6 }, timer := some { n := 6 }, ",
            "failures := 7 } | { key := { peer := 5, thread := some 6 }, timer := none, ",
            "failures := 7 }"
        ),
        concat!(
            "{ key := { peer := 5, thread := some 6 }, timer := some { n := 6 }, ",
            "failures := 7 } | { key := { peer := 5, thread := some 6 }, timer := none, ",
            "failures := 7 }"
        ),
        concat!(
            "{ key := { peer := 0, thread := none }, timer := none, failures := 0 } | ",
            "{ key := { peer := 0, thread := none }, timer := none, failures := 0 }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn read_state_state_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2ReadState",
        &[
            "eq:ReadState.State:5:5",
            "repr:ReadState.State:5:5",
            "argument:ReadState.State:5:5",
            "default:ReadState.State:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6/7/8/9/10",
        concat!(
            "{ wanted := [{ key := { peer := 5, thread := some 6 }, mark := 6, ",
            "push := true }], running := [{ token := { n := 6 }, ",
            "want := { key := { peer := 7, thread := none }, mark := 8, push := true }, ",
            "failures := 8, stage := SyncCore.ReadState.Stage.request }], ",
            "waiting := [{ key := { peer := 7, thread := some 8 }, timer := some { n := 8 }, ",
            "failures := 9 }], nextToken := 8 } | { wanted := [], running := [], ",
            "waiting := [], nextToken := 8 } | { wanted := [{ key := { peer := 5, ",
            "thread := some 6 }, mark := 6, push := true }, { key := { peer := 6, ",
            "thread := some 6 }, mark := 6, push := true }], ",
            "running := [{ token := { n := 6 }, want := { key := { peer := 7, ",
            "thread := none }, mark := 8, push := true }, failures := 8, ",
            "stage := SyncCore.ReadState.Stage.request }, { token := { n := 7 }, ",
            "want := { key := { peer := 7, thread := none }, mark := 8, push := true }, ",
            "failures := 8, stage := SyncCore.ReadState.Stage.request }], ",
            "waiting := [{ key := { peer := 7, thread := some 8 }, timer := some { n := 8 }, ",
            "failures := 9 }, { key := { peer := 8, thread := some 8 }, ",
            "timer := some { n := 8 }, failures := 9 }], nextToken := 8 }"
        ),
        concat!(
            "{ wanted := [{ key := { peer := 5, thread := some 6 }, mark := 6, ",
            "push := true }], running := [{ token := { n := 6 }, ",
            "want := { key := { peer := 7, thread := none }, mark := 8, push := true }, ",
            "failures := 8, stage := SyncCore.ReadState.Stage.request }], ",
            "waiting := [{ key := { peer := 7, thread := some 8 }, timer := some { n := 8 }, ",
            "failures := 9 }], nextToken := 8 } | { wanted := [], running := [], ",
            "waiting := [], nextToken := 8 } | { wanted := [{ key := { peer := 5, ",
            "thread := some 6 }, mark := 6, push := true }, { key := { peer := 6, ",
            "thread := some 6 }, mark := 6, push := true }], ",
            "running := [{ token := { n := 6 }, want := { key := { peer := 7, ",
            "thread := none }, mark := 8, push := true }, failures := 8, ",
            "stage := SyncCore.ReadState.Stage.request }, { token := { n := 7 }, ",
            "want := { key := { peer := 7, thread := none }, mark := 8, push := true }, ",
            "failures := 8, stage := SyncCore.ReadState.Stage.request }], ",
            "waiting := [{ key := { peer := 7, thread := some 8 }, timer := some { n := 8 }, ",
            "failures := 9 }, { key := { peer := 8, thread := some 8 }, ",
            "timer := some { n := 8 }, failures := 9 }], nextToken := 8 }"
        ),
        concat!(
            "{ wanted := [], running := [], waiting := [], nextToken := 0 } | ",
            "{ wanted := [], running := [], waiting := [], nextToken := 0 }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn read_state_stepped_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2ReadState",
        &[
            "eq:ReadState.Stepped:5:5",
            "repr:ReadState.Stepped:5:5",
            "argument:ReadState.Stepped:5:5",
            "default:ReadState.Stepped:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4",
        concat!(
            "{ state := { wanted := [{ key := { peer := 5, thread := none }, mark := 6, ",
            "push := true }], running := [{ token := { n := 6 }, ",
            "want := { key := { peer := 7, thread := none }, mark := 8, push := true }, ",
            "failures := 8, stage := SyncCore.ReadState.Stage.request }], ",
            "waiting := [{ key := { peer := 7, thread := none }, timer := some { n := 8 }, ",
            "failures := 9 }], nextToken := 8 }, ",
            "effects := #[SyncCore.ReadState.Effect.send { n := 6 } { peer := 7, ",
            "thread := some 8 } (SyncCore.ReadState.Request.validate)] } | ",
            "{ state := { wanted := [{ key := { peer := 5, thread := none }, mark := 6, ",
            "push := true }], running := [{ token := { n := 6 }, ",
            "want := { key := { peer := 7, thread := none }, mark := 8, push := true }, ",
            "failures := 8, stage := SyncCore.ReadState.Stage.request }], ",
            "waiting := [{ key := { peer := 7, thread := none }, timer := some { n := 8 }, ",
            "failures := 9 }], nextToken := 8 }, effects := #[] } | ",
            "{ state := { wanted := [{ key := { peer := 5, thread := none }, mark := 6, ",
            "push := true }], running := [{ token := { n := 6 }, ",
            "want := { key := { peer := 7, thread := none }, mark := 8, push := true }, ",
            "failures := 8, stage := SyncCore.ReadState.Stage.request }], ",
            "waiting := [{ key := { peer := 7, thread := none }, timer := some { n := 8 }, ",
            "failures := 9 }], nextToken := 8 }, ",
            "effects := #[SyncCore.ReadState.Effect.send { n := 6 } { peer := 7, ",
            "thread := some 8 } (SyncCore.ReadState.Request.validate), ",
            "SyncCore.ReadState.Effect.send { n := 7 } { peer := 7, ",
            "thread := some 8 } (SyncCore.ReadState.Request.validate)] }"
        ),
        concat!(
            "{ state := { wanted := [{ key := { peer := 5, thread := none }, mark := 6, ",
            "push := true }], running := [{ token := { n := 6 }, ",
            "want := { key := { peer := 7, thread := none }, mark := 8, push := true }, ",
            "failures := 8, stage := SyncCore.ReadState.Stage.request }], ",
            "waiting := [{ key := { peer := 7, thread := none }, timer := some { n := 8 }, ",
            "failures := 9 }], nextToken := 8 }, ",
            "effects := #[SyncCore.ReadState.Effect.send { n := 6 } { peer := 7, ",
            "thread := some 8 } (SyncCore.ReadState.Request.validate)] } | ",
            "{ state := { wanted := [{ key := { peer := 5, thread := none }, mark := 6, ",
            "push := true }], running := [{ token := { n := 6 }, ",
            "want := { key := { peer := 7, thread := none }, mark := 8, push := true }, ",
            "failures := 8, stage := SyncCore.ReadState.Stage.request }], ",
            "waiting := [{ key := { peer := 7, thread := none }, timer := some { n := 8 }, ",
            "failures := 9 }], nextToken := 8 }, effects := #[] } | ",
            "{ state := { wanted := [{ key := { peer := 5, thread := none }, mark := 6, ",
            "push := true }], running := [{ token := { n := 6 }, ",
            "want := { key := { peer := 7, thread := none }, mark := 8, push := true }, ",
            "failures := 8, stage := SyncCore.ReadState.Stage.request }], ",
            "waiting := [{ key := { peer := 7, thread := none }, timer := some { n := 8 }, ",
            "failures := 9 }], nextToken := 8 }, ",
            "effects := #[SyncCore.ReadState.Effect.send { n := 6 } { peer := 7, ",
            "thread := some 8 } (SyncCore.ReadState.Request.validate), ",
            "SyncCore.ReadState.Effect.send { n := 7 } { peer := 7, ",
            "thread := some 8 } (SyncCore.ReadState.Request.validate)] }"
        ),
        concat!(
            "{ state := { wanted := [], running := [], waiting := [], nextToken := 0 }, ",
            "effects := #[] } | { state := { wanted := [], running := [], waiting := [], ",
            "nextToken := 0 }, effects := #[] }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn stepping_a_uniquely_owned_state_traces_merging_backoff_cancellation_and_commits() {
    let actual = common::run("Boundary2ReadState", &["consume:5"]);
    let expected = [
        concat!(
            "send 0 7 push 5|send 1 8.3 push 5|send 2 9 push 5|||||commit 3 pushed 7 5 100|send 4 10 push 8|commit 5 rejected 9 5 400X|timer 6 200;send 7 8.3 push 5|send 8 7 push 9|||cancel 7;send 9 10 push 8|commit 10 validated 10 8 300||timer 11 200|w[7:9p] r[10=10:8p#1c] b[7@11#1,",
            "10@-#1] n12"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn stepping_a_retained_state_leaves_every_earlier_snapshot_unchanged() {
    let actual = common::run("Boundary2ReadState", &["retain:5"]);
    let expected = [concat!(
        "true w[] r[] b[] n0|w[] r[0=7:5p#0q] b[] n1|w[] r[0=7:5p#0q,",
        "1=8.3:5p#0q] b[] n2|w[] r[0=7:5p#0q,1=8.3:5p#0q,",
        "2=9:5p#0q] b[] n3|w[10:5p] r[0=7:5p#0q,1=8.3:5p#0q,",
        "2=9:5p#0q] b[] n3|w[10:5p] r[0=7:5p#0q,1=8.3:5p#0q,2=9:5p#0q] b[] n3|w[7:9p,",
        "10:5p] r[0=7:5p#0q,1=8.3:5p#0q,2=9:5p#0q] b[] n3|w[10:8p,7:9p] r[0=7:5p#0q,",
        "1=8.3:5p#0q,2=9:5p#0q] b[] n3"
    )];
    assert_eq!(actual, expected);
}

#[test]
fn lookups_and_want_rules_answer_for_busy_waiting_and_absent_slots() {
    let actual = common::run("Boundary2ReadState", &["lookups:5", "rules:5"]);
    let expected = [
        concat!(
            "3 true,false,false,true,0/true,false,false,false,0/false,false,true,true,0/",
            "false,false,true,false,0 10:5p"
        ),
        concat!(
            "[push 5, validate] [true, false, false, true] [false, false, true] [7:5p, 7:6p,",
            "8.3:1v, 8.3:1v,7:6v]"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn freeing_a_slot_starts_the_waiting_want_and_chained_effects_keep_order() {
    let actual = common::run("Boundary2ReadState", &["moves:5"]);
    let expected = [concat!(
        "w[10:5p] r[0=7:5p#0q,2=9:5p#0q] b[] n3 / none /",
        " send 3 10 push 5 => w[] r[0=7:5p#0q,2=9:5p#0q,3=10:5p#0q] b[] n4 /",
        "  => w[10:5p] r[0=7:5p#0q,2=9:5p#0q] b[] n3 /",
        " send 3 10 push 5 => w[] r[0=7:5p#0q,2=9:5p#0q,3=10:5p#0q] b[] n4 /",
        " w[10:5p] r[3=7:5p#0c,1=8.3:5p#0q,2=9:5p#0q] b[] n4 /  => w[10:5p] r[0=7:5p#0q,",
        "1=8.3:5p#0q,2=9:5p#0q] b[] n3 / cancel 7;cancel 8 => w[10:5p] r[1=8.3:5p#0q,",
        "2=9:5p#0q] b[] n3"
    )];
    assert_eq!(actual, expected);
}

#[test]
fn each_handler_applies_its_own_transition_to_the_same_snapshot() {
    let actual = common::run("Boundary2ReadState", &["handlers:5"]);
    let expected = [concat!(
        " => w[10:6p] r[0=7:5p#0q,1=8.3:5p#0q,2=9:5p#0q] b[] n3 /",
        " cancel 0;send 3 10 push 5 => w[] r[1=8.3:5p#0q,2=9:5p#0q,3=10:5p#0q] b[] n4 /",
        " timer 3 600;send 4 10 push 5 => w[7:5p] r[1=8.3:5p#0q,2=9:5p#0q,",
        "4=10:5p#0q] b[7@3#3] n5 / send 3 10 push 5 => w[7:5p] r[1=8.3:5p#0q,2=9:5p#0q,",
        "3=10:5p#0q] b[] n4 / commit 3 pushed 7 1 2 => w[10:5p] r[3=7:5p#0c,1=8.3:5p#0q,",
        "2=9:5p#0q] b[] n4 / commit 3 validated 7 5 9 => w[10:5p] r[3=7:5p#0c,",
        "1=8.3:5p#0q,2=9:5p#0q] b[] n4 / send 3 10 push 5 => w[] r[1=8.3:5p#0q,2=9:5p#0q,",
        "3=10:5p#0q] b[] n4 /  => w[10:5p] r[0=7:5p#0q,1=8.3:5p#0q,2=9:5p#0q] b[] n3"
    )];
    assert_eq!(actual, expected);
}
