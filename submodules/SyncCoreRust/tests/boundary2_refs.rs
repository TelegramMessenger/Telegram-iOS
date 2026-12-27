mod common;

#[test]
fn refs_kind_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2Refs",
        &[
            "eq:Refs.Kind:5:5",
            "repr:Refs.Kind:5:5",
            "argument:Refs.Kind:5:5",
            "match:Refs.Kind:5:5",
            "default:Refs.Kind:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4",
        concat!(
            "SyncCore.Refs.Kind.reply | SyncCore.Refs.Kind.message | ",
            "SyncCore.Refs.Kind.story | SyncCore.Refs.Kind.topic | SyncCore.Refs.Kind.emoji"
        ),
        concat!(
            "(SyncCore.Refs.Kind.reply) | (SyncCore.Refs.Kind.message) | ",
            "(SyncCore.Refs.Kind.story) | (SyncCore.Refs.Kind.topic) | ",
            "(SyncCore.Refs.Kind.emoji)"
        ),
        "reply,message,story,topic,emoji",
        "SyncCore.Refs.Kind.reply | SyncCore.Refs.Kind.reply",
    ];
    assert_eq!(actual, expected);
}

#[test]
fn refs_key_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2Refs",
        &[
            "eq:Refs.Key:5:5",
            "repr:Refs.Key:5:5",
            "argument:Refs.Key:5:5",
            "default:Refs.Key:5:5",
        ],
    );
    let expected = [
        "0/1/2",
        "{ peer := 5, kind := SyncCore.Refs.Kind.reply }",
        "{ peer := 5, kind := SyncCore.Refs.Kind.reply }",
        concat!(
            "{ peer := 0, kind := SyncCore.Refs.Kind.reply } | { peer := 0, ",
            "kind := SyncCore.Refs.Kind.reply }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn refs_request_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2Refs",
        &[
            "eq:Refs.Request:5:5",
            "repr:Refs.Request:5:5",
            "argument:Refs.Request:5:5",
            "default:Refs.Request:5:5",
        ],
    );
    let expected = [
        "0/1",
        "{ gen := 5 }",
        "{ gen := 5 }",
        "{ gen := 0 } | { gen := 0 }",
    ];
    assert_eq!(actual, expected);
}

#[test]
fn refs_answer_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2Refs",
        &[
            "eq:Refs.Answer:5:5",
            "repr:Refs.Answer:5:5",
            "argument:Refs.Answer:5:5",
            "match:Refs.Answer:5:5",
            "default:Refs.Answer:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4",
        concat!(
            "SyncCore.Refs.Answer.resolved 12 | ",
            "SyncCore.Refs.Answer.failed (SyncCore.RequestError.floodWait 5)"
        ),
        concat!(
            "(SyncCore.Refs.Answer.resolved 12) | ",
            "(SyncCore.Refs.Answer.failed (SyncCore.RequestError.floodWait 5))"
        ),
        "resolved,failed",
        concat!(
            "SyncCore.Refs.Answer.failed (SyncCore.RequestError.transient) | ",
            "SyncCore.Refs.Answer.failed (SyncCore.RequestError.transient)"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn refs_plan_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2Refs",
        &[
            "eq:Refs.Plan:5:5",
            "repr:Refs.Plan:5:5",
            "argument:Refs.Plan:5:5",
            "match:Refs.Plan:5:5",
            "default:Refs.Plan:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6/7/8",
        concat!(
            "SyncCore.Refs.Plan.resolved { peer := 5, ",
            "kind := SyncCore.Refs.Kind.reply } 6 14 | ",
            "SyncCore.Refs.Plan.rejected { peer := 5, ",
            "kind := SyncCore.Refs.Kind.reply } 6 (SyncCore.RequestError.floodWait 7)"
        ),
        concat!(
            "(SyncCore.Refs.Plan.resolved { peer := 5, ",
            "kind := SyncCore.Refs.Kind.reply } 6 14) | ",
            "(SyncCore.Refs.Plan.rejected { peer := 5, ",
            "kind := SyncCore.Refs.Kind.reply } 6 (SyncCore.RequestError.floodWait 7))"
        ),
        "resolved,rejected",
        concat!(
            "SyncCore.Refs.Plan.rejected { peer := 0, ",
            "kind := SyncCore.Refs.Kind.reply } 0 (SyncCore.RequestError.transient) | ",
            "SyncCore.Refs.Plan.rejected { peer := 0, ",
            "kind := SyncCore.Refs.Kind.reply } 0 (SyncCore.RequestError.transient)"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn refs_commit_result_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2Refs",
        &[
            "eq:Refs.CommitResult:5:5",
            "repr:Refs.CommitResult:5:5",
            "argument:Refs.CommitResult:5:5",
            "match:Refs.CommitResult:5:5",
            "default:Refs.CommitResult:5:5",
        ],
    );
    let expected = [
        "0/1",
        "SyncCore.Refs.CommitResult.applied | SyncCore.Refs.CommitResult.tooOld",
        "(SyncCore.Refs.CommitResult.applied) | (SyncCore.Refs.CommitResult.tooOld)",
        "applied,tooOld",
        "SyncCore.Refs.CommitResult.applied | SyncCore.Refs.CommitResult.applied",
    ];
    assert_eq!(actual, expected);
}

#[test]
fn refs_input_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2Refs",
        &[
            "eq:Refs.Input:5:5",
            "repr:Refs.Input:5:5",
            "argument:Refs.Input:5:5",
            "match:Refs.Input:5:5",
            "default:Refs.Input:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6/7/8/9/10/11/12/13/14",
        concat!(
            "SyncCore.Refs.Input.wanted { peer := 5, ",
            "kind := SyncCore.Refs.Kind.reply } 6 true | ",
            "SyncCore.Refs.Input.wanted { peer := 5, ",
            "kind := SyncCore.Refs.Kind.reply } 6 false | ",
            "SyncCore.Refs.Input.dropped { peer := 5, kind := SyncCore.Refs.Kind.reply } | ",
            "SyncCore.Refs.Input.answered { n := 5 } (SyncCore.Refs.Answer.resolved 13) | ",
            "SyncCore.Refs.Input.committed { n := 5 } (SyncCore.Refs.CommitResult.applied) | ",
            "SyncCore.Refs.Input.timerFired { n := 5 }"
        ),
        concat!(
            "(SyncCore.Refs.Input.wanted { peer := 5, ",
            "kind := SyncCore.Refs.Kind.reply } 6 true) | ",
            "(SyncCore.Refs.Input.wanted { peer := 5, ",
            "kind := SyncCore.Refs.Kind.reply } 6 false) | ",
            "(SyncCore.Refs.Input.dropped { peer := 5, kind := SyncCore.Refs.Kind.reply }) | ",
            "(SyncCore.Refs.Input.answered { n := 5 } (SyncCore.Refs.Answer.resolved 13)) | ",
            "(SyncCore.Refs.Input.committed { n := 5 } (SyncCore.Refs.CommitResult.applied)) | ",
            "(SyncCore.Refs.Input.timerFired { n := 5 })"
        ),
        "wanted,dropped,answered,committed,timerFired",
        concat!(
            "SyncCore.Refs.Input.wanted { peer := 0, ",
            "kind := SyncCore.Refs.Kind.reply } 0 false | ",
            "SyncCore.Refs.Input.wanted { peer := 0, ",
            "kind := SyncCore.Refs.Kind.reply } 0 false"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn refs_effect_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2Refs",
        &[
            "eq:Refs.Effect:5:5",
            "repr:Refs.Effect:5:5",
            "argument:Refs.Effect:5:5",
            "match:Refs.Effect:5:5",
            "default:Refs.Effect:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6/7/8/9/10/11/12",
        concat!(
            "SyncCore.Refs.Effect.send { n := 5 } { peer := 6, ",
            "kind := SyncCore.Refs.Kind.reply } { gen := 7 } | ",
            "SyncCore.Refs.Effect.commit { n := 5 } (SyncCore.Refs.Plan.resolved { peer := 6, ",
            "kind := SyncCore.Refs.Kind.reply } 7 15) | ",
            "SyncCore.Refs.Effect.startTimer { n := 5 } 6 | ",
            "SyncCore.Refs.Effect.cancel { n := 5 }"
        ),
        concat!(
            "(SyncCore.Refs.Effect.send { n := 5 } { peer := 6, ",
            "kind := SyncCore.Refs.Kind.reply } { gen := 7 }) | ",
            "(SyncCore.Refs.Effect.commit { n := 5 } (SyncCore.Refs.Plan.resolved { peer := 6, ",
            "kind := SyncCore.Refs.Kind.reply } 7 15)) | ",
            "(SyncCore.Refs.Effect.startTimer { n := 5 } 6) | ",
            "(SyncCore.Refs.Effect.cancel { n := 5 })"
        ),
        "send,commit,startTimer,cancel",
        concat!(
            "SyncCore.Refs.Effect.send { n := 0 } { peer := 0, ",
            "kind := SyncCore.Refs.Kind.reply } { gen := 0 } | ",
            "SyncCore.Refs.Effect.send { n := 0 } { peer := 0, ",
            "kind := SyncCore.Refs.Kind.reply } { gen := 0 }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn refs_want_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2Refs",
        &[
            "eq:Refs.Want:5:5",
            "repr:Refs.Want:5:5",
            "argument:Refs.Want:5:5",
            "default:Refs.Want:5:5",
        ],
    );
    let expected = [
        "0/1/2/3",
        concat!(
            "{ key := { peer := 5, kind := SyncCore.Refs.Kind.reply }, gen := 6, ",
            "visible := true } | { key := { peer := 5, kind := SyncCore.Refs.Kind.reply }, ",
            "gen := 6, visible := false }"
        ),
        concat!(
            "{ key := { peer := 5, kind := SyncCore.Refs.Kind.reply }, gen := 6, ",
            "visible := true } | { key := { peer := 5, kind := SyncCore.Refs.Kind.reply }, ",
            "gen := 6, visible := false }"
        ),
        concat!(
            "{ key := { peer := 0, kind := SyncCore.Refs.Kind.reply }, gen := 0, ",
            "visible := false } | { key := { peer := 0, kind := SyncCore.Refs.Kind.reply }, ",
            "gen := 0, visible := false }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn refs_stage_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2Refs",
        &[
            "eq:Refs.Stage:5:5",
            "repr:Refs.Stage:5:5",
            "argument:Refs.Stage:5:5",
            "match:Refs.Stage:5:5",
            "default:Refs.Stage:5:5",
        ],
    );
    let expected = [
        "0/1",
        "SyncCore.Refs.Stage.request | SyncCore.Refs.Stage.committing",
        "(SyncCore.Refs.Stage.request) | (SyncCore.Refs.Stage.committing)",
        "request,committing",
        "SyncCore.Refs.Stage.request | SyncCore.Refs.Stage.request",
    ];
    assert_eq!(actual, expected);
}

#[test]
fn refs_op_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2Refs",
        &[
            "eq:Refs.Op:5:5",
            "repr:Refs.Op:5:5",
            "argument:Refs.Op:5:5",
            "default:Refs.Op:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4",
        concat!(
            "{ token := { n := 5 }, want := { key := { peer := 6, ",
            "kind := SyncCore.Refs.Kind.reply }, gen := 7, visible := true }, failures := 7, ",
            "stage := SyncCore.Refs.Stage.request }"
        ),
        concat!(
            "{ token := { n := 5 }, want := { key := { peer := 6, ",
            "kind := SyncCore.Refs.Kind.reply }, gen := 7, visible := true }, failures := 7, ",
            "stage := SyncCore.Refs.Stage.request }"
        ),
        concat!(
            "{ token := { n := 0 }, want := { key := { peer := 0, ",
            "kind := SyncCore.Refs.Kind.reply }, gen := 0, visible := false }, ",
            "failures := 0, stage := SyncCore.Refs.Stage.request } | { token := { n := 0 }, ",
            "want := { key := { peer := 0, kind := SyncCore.Refs.Kind.reply }, gen := 0, ",
            "visible := false }, failures := 0, stage := SyncCore.Refs.Stage.request }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn refs_waiting_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2Refs",
        &[
            "eq:Refs.Waiting:5:5",
            "repr:Refs.Waiting:5:5",
            "argument:Refs.Waiting:5:5",
            "default:Refs.Waiting:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4",
        concat!(
            "{ key := { peer := 5, kind := SyncCore.Refs.Kind.reply }, ",
            "timer := some { n := 6 }, failures := 7 } | { key := { peer := 5, ",
            "kind := SyncCore.Refs.Kind.reply }, timer := none, failures := 7 }"
        ),
        concat!(
            "{ key := { peer := 5, kind := SyncCore.Refs.Kind.reply }, ",
            "timer := some { n := 6 }, failures := 7 } | { key := { peer := 5, ",
            "kind := SyncCore.Refs.Kind.reply }, timer := none, failures := 7 }"
        ),
        concat!(
            "{ key := { peer := 0, kind := SyncCore.Refs.Kind.reply }, timer := none, ",
            "failures := 0 } | { key := { peer := 0, kind := SyncCore.Refs.Kind.reply }, ",
            "timer := none, failures := 0 }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn refs_state_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2Refs",
        &[
            "eq:Refs.State:5:5",
            "repr:Refs.State:5:5",
            "argument:Refs.State:5:5",
            "default:Refs.State:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6/7/8/9/10",
        concat!(
            "{ wanted := [{ key := { peer := 5, kind := SyncCore.Refs.Kind.reply }, ",
            "gen := 6, visible := true }], running := [{ token := { n := 6 }, ",
            "want := { key := { peer := 7, kind := SyncCore.Refs.Kind.reply }, gen := 8, ",
            "visible := true }, failures := 8, stage := SyncCore.Refs.Stage.request }], ",
            "waiting := [{ key := { peer := 7, kind := SyncCore.Refs.Kind.reply }, ",
            "timer := some { n := 8 }, failures := 9 }], nextToken := 8 } | { wanted := [], ",
            "running := [], waiting := [], nextToken := 8 } | ",
            "{ wanted := [{ key := { peer := 5, kind := SyncCore.Refs.Kind.reply }, ",
            "gen := 6, visible := true }, { key := { peer := 6, ",
            "kind := SyncCore.Refs.Kind.reply }, gen := 6, visible := true }], ",
            "running := [{ token := { n := 6 }, want := { key := { peer := 7, ",
            "kind := SyncCore.Refs.Kind.reply }, gen := 8, visible := true }, failures := 8, ",
            "stage := SyncCore.Refs.Stage.request }, { token := { n := 7 }, ",
            "want := { key := { peer := 7, kind := SyncCore.Refs.Kind.reply }, gen := 8, ",
            "visible := true }, failures := 8, stage := SyncCore.Refs.Stage.request }], ",
            "waiting := [{ key := { peer := 7, kind := SyncCore.Refs.Kind.reply }, ",
            "timer := some { n := 8 }, failures := 9 }, { key := { peer := 8, ",
            "kind := SyncCore.Refs.Kind.reply }, timer := some { n := 8 }, failures := 9 }], ",
            "nextToken := 8 }"
        ),
        concat!(
            "{ wanted := [{ key := { peer := 5, kind := SyncCore.Refs.Kind.reply }, ",
            "gen := 6, visible := true }], running := [{ token := { n := 6 }, ",
            "want := { key := { peer := 7, kind := SyncCore.Refs.Kind.reply }, gen := 8, ",
            "visible := true }, failures := 8, stage := SyncCore.Refs.Stage.request }], ",
            "waiting := [{ key := { peer := 7, kind := SyncCore.Refs.Kind.reply }, ",
            "timer := some { n := 8 }, failures := 9 }], nextToken := 8 } | { wanted := [], ",
            "running := [], waiting := [], nextToken := 8 } | ",
            "{ wanted := [{ key := { peer := 5, kind := SyncCore.Refs.Kind.reply }, ",
            "gen := 6, visible := true }, { key := { peer := 6, ",
            "kind := SyncCore.Refs.Kind.reply }, gen := 6, visible := true }], ",
            "running := [{ token := { n := 6 }, want := { key := { peer := 7, ",
            "kind := SyncCore.Refs.Kind.reply }, gen := 8, visible := true }, failures := 8, ",
            "stage := SyncCore.Refs.Stage.request }, { token := { n := 7 }, ",
            "want := { key := { peer := 7, kind := SyncCore.Refs.Kind.reply }, gen := 8, ",
            "visible := true }, failures := 8, stage := SyncCore.Refs.Stage.request }], ",
            "waiting := [{ key := { peer := 7, kind := SyncCore.Refs.Kind.reply }, ",
            "timer := some { n := 8 }, failures := 9 }, { key := { peer := 8, ",
            "kind := SyncCore.Refs.Kind.reply }, timer := some { n := 8 }, failures := 9 }], ",
            "nextToken := 8 }"
        ),
        concat!(
            "{ wanted := [], running := [], waiting := [], nextToken := 0 } | ",
            "{ wanted := [], running := [], waiting := [], nextToken := 0 }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn refs_stepped_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2Refs",
        &[
            "eq:Refs.Stepped:5:5",
            "repr:Refs.Stepped:5:5",
            "argument:Refs.Stepped:5:5",
            "default:Refs.Stepped:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4",
        concat!(
            "{ state := { wanted := [{ key := { peer := 5, ",
            "kind := SyncCore.Refs.Kind.reply }, gen := 6, visible := true }], ",
            "running := [{ token := { n := 6 }, want := { key := { peer := 7, ",
            "kind := SyncCore.Refs.Kind.reply }, gen := 8, visible := true }, failures := 8, ",
            "stage := SyncCore.Refs.Stage.request }], waiting := [{ key := { peer := 7, ",
            "kind := SyncCore.Refs.Kind.reply }, timer := some { n := 8 }, failures := 9 }], ",
            "nextToken := 8 }, ",
            "effects := #[SyncCore.Refs.Effect.send { n := 6 } { peer := 7, ",
            "kind := SyncCore.Refs.Kind.reply } { gen := 8 }] } | ",
            "{ state := { wanted := [{ key := { peer := 5, ",
            "kind := SyncCore.Refs.Kind.reply }, gen := 6, visible := true }], ",
            "running := [{ token := { n := 6 }, want := { key := { peer := 7, ",
            "kind := SyncCore.Refs.Kind.reply }, gen := 8, visible := true }, failures := 8, ",
            "stage := SyncCore.Refs.Stage.request }], waiting := [{ key := { peer := 7, ",
            "kind := SyncCore.Refs.Kind.reply }, timer := some { n := 8 }, failures := 9 }], ",
            "nextToken := 8 }, effects := #[] } | ",
            "{ state := { wanted := [{ key := { peer := 5, ",
            "kind := SyncCore.Refs.Kind.reply }, gen := 6, visible := true }], ",
            "running := [{ token := { n := 6 }, want := { key := { peer := 7, ",
            "kind := SyncCore.Refs.Kind.reply }, gen := 8, visible := true }, failures := 8, ",
            "stage := SyncCore.Refs.Stage.request }], waiting := [{ key := { peer := 7, ",
            "kind := SyncCore.Refs.Kind.reply }, timer := some { n := 8 }, failures := 9 }], ",
            "nextToken := 8 }, ",
            "effects := #[SyncCore.Refs.Effect.send { n := 6 } { peer := 7, ",
            "kind := SyncCore.Refs.Kind.reply } { gen := 8 }, ",
            "SyncCore.Refs.Effect.send { n := 7 } { peer := 7, ",
            "kind := SyncCore.Refs.Kind.reply } { gen := 8 }] }"
        ),
        concat!(
            "{ state := { wanted := [{ key := { peer := 5, ",
            "kind := SyncCore.Refs.Kind.reply }, gen := 6, visible := true }], ",
            "running := [{ token := { n := 6 }, want := { key := { peer := 7, ",
            "kind := SyncCore.Refs.Kind.reply }, gen := 8, visible := true }, failures := 8, ",
            "stage := SyncCore.Refs.Stage.request }], waiting := [{ key := { peer := 7, ",
            "kind := SyncCore.Refs.Kind.reply }, timer := some { n := 8 }, failures := 9 }], ",
            "nextToken := 8 }, ",
            "effects := #[SyncCore.Refs.Effect.send { n := 6 } { peer := 7, ",
            "kind := SyncCore.Refs.Kind.reply } { gen := 8 }] } | ",
            "{ state := { wanted := [{ key := { peer := 5, ",
            "kind := SyncCore.Refs.Kind.reply }, gen := 6, visible := true }], ",
            "running := [{ token := { n := 6 }, want := { key := { peer := 7, ",
            "kind := SyncCore.Refs.Kind.reply }, gen := 8, visible := true }, failures := 8, ",
            "stage := SyncCore.Refs.Stage.request }], waiting := [{ key := { peer := 7, ",
            "kind := SyncCore.Refs.Kind.reply }, timer := some { n := 8 }, failures := 9 }], ",
            "nextToken := 8 }, effects := #[] } | ",
            "{ state := { wanted := [{ key := { peer := 5, ",
            "kind := SyncCore.Refs.Kind.reply }, gen := 6, visible := true }], ",
            "running := [{ token := { n := 6 }, want := { key := { peer := 7, ",
            "kind := SyncCore.Refs.Kind.reply }, gen := 8, visible := true }, failures := 8, ",
            "stage := SyncCore.Refs.Stage.request }], waiting := [{ key := { peer := 7, ",
            "kind := SyncCore.Refs.Kind.reply }, timer := some { n := 8 }, failures := 9 }], ",
            "nextToken := 8 }, ",
            "effects := #[SyncCore.Refs.Effect.send { n := 6 } { peer := 7, ",
            "kind := SyncCore.Refs.Kind.reply } { gen := 8 }, ",
            "SyncCore.Refs.Effect.send { n := 7 } { peer := 7, ",
            "kind := SyncCore.Refs.Kind.reply } { gen := 8 }] }"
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
    let actual = common::run("Boundary2Refs", &["consume:5"]);
    let expected = [
        concat!(
            "send 0 5.reply 5|send 1 6.message 5|send 2 7.story 5|||||timer 3 200;send 4 8.topic 7|commit 5 resolved 6.message 5 100|commit 6 rejected 7.story 5 400X|send 7 0.emoji 5|send 8 6.message 5||cancel 4;send 9 5.reply 5|timer 10 400|commit 11 resolved 0.emoji 5 200||||w[5.reply:5h] r[8=6.message:5h#0q] b[5.reply@10#2] n12"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn stepping_a_retained_state_leaves_every_earlier_snapshot_unchanged() {
    let actual = common::run("Boundary2Refs", &["retain:5"]);
    let expected = [concat!(
        "true w[] r[] b[] n0|w[] r[0=5.reply:5h#0q] b[] n1|w[] r[0=5.reply:5h#0q,",
        "1=6.message:5h#0q] b[] n2|w[] r[0=5.reply:5h#0q,1=6.message:5h#0q,",
        "2=7.story:5h#0q] b[] n3|w[8.topic:5h] r[0=5.reply:5h#0q,1=6.message:5h#0q,",
        "2=7.story:5h#0q] b[] n3|w[8.topic:5h,0.emoji:5v] r[0=5.reply:5h#0q,",
        "1=6.message:5h#0q,2=7.story:5h#0q] b[] n3|w[8.topic:5h,",
        "0.emoji:5v] r[0=5.reply:5h#0q,1=6.message:5h#0q,",
        "2=7.story:5h#0q] b[] n3|w[8.topic:7v,0.emoji:5v] r[0=5.reply:5h#0q,",
        "1=6.message:5h#0q,2=7.story:5h#0q] b[] n3|w[0.emoji:5v,",
        "5.reply:5h] r[1=6.message:5h#0q,2=7.story:5h#0q,",
        "4=8.topic:7v#0q] b[5.reply@3#1] n5"
    )];
    assert_eq!(actual, expected);
}

#[test]
fn lookups_and_queue_rules_answer_for_running_waiting_and_absent_work() {
    let actual = common::run("Boundary2Refs", &["lookups:5", "rules:5"]);
    let expected = [
        concat!(
            "3 true,false,false,true,0/true,false,false,false,0/false,false,true,true,0/",
            "false,false,true,false,0 0.emoji:5v"
        ),
        concat!(
            "[5, 6] [true, true, false, true] [5.reply:5h, 5.reply:6v,6.message:1h, ",
            "6.message:1h,5.reply:6v] [true, false, false, false]  => w[] r[] b[] n0 /",
            " send 0 5.reply 5 => w[] r[0=5.reply:5h#0q] b[] n1 /",
            " send 0 5.reply 5 => w[] r[0=5.reply:5v#0q] b[] n1 0 w[] r[] b[] n0 /",
            " 1 w[] r[0=5.reply:5h#0q] b[] n1"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn freeing_a_slot_starts_the_next_work_and_chained_effects_keep_order() {
    let actual = common::run("Boundary2Refs", &["moves:5"]);
    let expected = [concat!(
        "w[8.topic:5h,0.emoji:5v] r[0=5.reply:5h#0q,2=7.story:5h#0q] b[] n3 / none /",
        " send 3 0.emoji 5 => w[8.topic:5h] r[0=5.reply:5h#0q,2=7.story:5h#0q,",
        "3=0.emoji:5v#0q] b[] n4 /  => w[8.topic:5h,0.emoji:5v] r[0=5.reply:5h#0q,",
        "2=7.story:5h#0q] b[] n3 / send 3 0.emoji 5 => w[8.topic:5h] r[0=5.reply:5h#0q,",
        "2=7.story:5h#0q,3=0.emoji:5v#0q] b[] n4 / w[8.topic:5h,",
        "0.emoji:5v] r[3=5.reply:5h#0c,1=6.message:5h#0q,2=7.story:5h#0q] b[] n4 /",
        "  => w[8.topic:5h,0.emoji:5v] r[0=5.reply:5h#0q,1=6.message:5h#0q,",
        "2=7.story:5h#0q] b[] n3 / cancel 7;cancel 8 => w[8.topic:5h,",
        "0.emoji:5v] r[1=6.message:5h#0q,2=7.story:5h#0q] b[] n3"
    )];
    assert_eq!(actual, expected);
}

#[test]
fn each_handler_applies_its_own_transition_to_the_same_snapshot() {
    let actual = common::run("Boundary2Refs", &["handlers:5"]);
    let expected = [concat!(
        " => w[8.topic:5h,0.emoji:6v] r[0=5.reply:5h#0q,1=6.message:5h#0q,",
        "2=7.story:5h#0q] b[] n3 /",
        " cancel 0;send 3 0.emoji 5 => w[8.topic:5h] r[1=6.message:5h#0q,2=7.story:5h#0q,",
        "3=0.emoji:5v#0q] b[] n4 / timer 3 600;send 4 0.emoji 5 => w[8.topic:5h,",
        "5.reply:5h] r[1=6.message:5h#0q,2=7.story:5h#0q,",
        "4=0.emoji:5v#0q] b[5.reply@3#3] n5 /",
        " commit 3 rejected 5.reply 1 transient => w[8.topic:5h,",
        "0.emoji:5v] r[3=5.reply:5h#0c,1=6.message:5h#0q,2=7.story:5h#0q] b[] n4 /",
        " commit 3 resolved 5.reply 5 9 => w[8.topic:5h,0.emoji:5v] r[3=5.reply:5h#0c,",
        "1=6.message:5h#0q,2=7.story:5h#0q] b[] n4 /",
        " send 3 0.emoji 5 => w[8.topic:5h] r[1=6.message:5h#0q,2=7.story:5h#0q,",
        "3=0.emoji:5v#0q] b[] n4 / send 3 0.emoji 5 => w[8.topic:5h,",
        "5.reply:5h] r[1=6.message:5h#0q,2=7.story:5h#0q,3=0.emoji:5v#0q] b[] n4 /",
        "  => w[8.topic:5h,0.emoji:5v] r[0=5.reply:5h#0q,1=6.message:5h#0q,",
        "2=7.story:5h#0q] b[] n3"
    )];
    assert_eq!(actual, expected);
}
