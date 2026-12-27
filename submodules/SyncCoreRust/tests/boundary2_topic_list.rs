mod common;

#[test]
fn topic_list_topic_index_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2TopicList",
        &[
            "eq:TopicList.TopicIndex:5:5",
            "repr:TopicList.TopicIndex:5:5",
            "argument:TopicList.TopicIndex:5:5",
            "default:TopicList.TopicIndex:5:5",
        ],
    );
    let expected = [
        "0/1/2/3",
        "{ timestamp := 5, messageId := 6, thread := 7 }",
        "{ timestamp := 5, messageId := 6, thread := 7 }",
        concat!(
            "{ timestamp := 0, messageId := 0, thread := 0 } | { timestamp := 0, ",
            "messageId := 0, thread := 0 }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn topic_list_hole_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2TopicList",
        &[
            "eq:TopicList.Hole:5:5",
            "repr:TopicList.Hole:5:5",
            "argument:TopicList.Hole:5:5",
            "default:TopicList.Hole:5:5",
        ],
    );
    let expected = [
        "0/1/2/3",
        concat!(
            "{ peer := 5, index := some { timestamp := 6, messageId := 7, thread := 8 } } | ",
            "{ peer := 5, index := none }"
        ),
        concat!(
            "{ peer := 5, index := some { timestamp := 6, messageId := 7, thread := 8 } } | ",
            "{ peer := 5, index := none }"
        ),
        "{ peer := 0, index := none } | { peer := 0, index := none }",
    ];
    assert_eq!(actual, expected);
}

#[test]
fn topic_list_answer_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2TopicList",
        &[
            "eq:TopicList.Answer:5:5",
            "repr:TopicList.Answer:5:5",
            "argument:TopicList.Answer:5:5",
            "match:TopicList.Answer:5:5",
            "default:TopicList.Answer:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6/7/8",
        concat!(
            "SyncCore.TopicList.Answer.page 12 [6] | SyncCore.TopicList.Answer.page 12 [] | ",
            "SyncCore.TopicList.Answer.page 12 [6, 7] | SyncCore.TopicList.Answer.stale | ",
            "SyncCore.TopicList.Answer.failed (SyncCore.RequestError.floodWait 5)"
        ),
        concat!(
            "(SyncCore.TopicList.Answer.page 12 [6]) | ",
            "(SyncCore.TopicList.Answer.page 12 []) | (SyncCore.TopicList.Answer.page 12 [6, ",
            "7]) | (SyncCore.TopicList.Answer.stale) | ",
            "(SyncCore.TopicList.Answer.failed (SyncCore.RequestError.floodWait 5))"
        ),
        "page,stale,failed",
        "SyncCore.TopicList.Answer.stale | SyncCore.TopicList.Answer.stale",
    ];
    assert_eq!(actual, expected);
}

#[test]
fn topic_list_plan_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2TopicList",
        &[
            "eq:TopicList.Plan:5:5",
            "repr:TopicList.Plan:5:5",
            "argument:TopicList.Plan:5:5",
            "default:TopicList.Plan:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5",
        concat!(
            "{ hole := { peer := 5, index := some { timestamp := 6, messageId := 7, ",
            "thread := 8 } }, content := 13, removed := [7] } | { hole := { peer := 5, ",
            "index := some { timestamp := 6, messageId := 7, thread := 8 } }, content := 13, ",
            "removed := [] } | { hole := { peer := 5, index := some { timestamp := 6, ",
            "messageId := 7, thread := 8 } }, content := 13, removed := [7, 8] }"
        ),
        concat!(
            "{ hole := { peer := 5, index := some { timestamp := 6, messageId := 7, ",
            "thread := 8 } }, content := 13, removed := [7] } | { hole := { peer := 5, ",
            "index := some { timestamp := 6, messageId := 7, thread := 8 } }, content := 13, ",
            "removed := [] } | { hole := { peer := 5, index := some { timestamp := 6, ",
            "messageId := 7, thread := 8 } }, content := 13, removed := [7, 8] }"
        ),
        concat!(
            "{ hole := { peer := 0, index := none }, content := 0, removed := [] } | ",
            "{ hole := { peer := 0, index := none }, content := 0, removed := [] }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn topic_list_commit_result_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2TopicList",
        &[
            "eq:TopicList.CommitResult:5:5",
            "repr:TopicList.CommitResult:5:5",
            "argument:TopicList.CommitResult:5:5",
            "match:TopicList.CommitResult:5:5",
            "default:TopicList.CommitResult:5:5",
        ],
    );
    let expected = [
        "0/1",
        concat!(
            "SyncCore.TopicList.CommitResult.applied | ",
            "SyncCore.TopicList.CommitResult.boundaryMoved"
        ),
        concat!(
            "(SyncCore.TopicList.CommitResult.applied) | ",
            "(SyncCore.TopicList.CommitResult.boundaryMoved)"
        ),
        "applied,boundaryMoved",
        concat!(
            "SyncCore.TopicList.CommitResult.applied | ",
            "SyncCore.TopicList.CommitResult.applied"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn topic_list_input_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2TopicList",
        &[
            "eq:TopicList.Input:5:5",
            "repr:TopicList.Input:5:5",
            "argument:TopicList.Input:5:5",
            "match:TopicList.Input:5:5",
            "default:TopicList.Input:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6/7/8/9/10/11/12/13/14/15/16/17/18/19/20/21/22",
        concat!(
            "SyncCore.TopicList.Input.wanted { peer := 5, index := some { timestamp := 6, ",
            "messageId := 7, thread := 8 } } | ",
            "SyncCore.TopicList.Input.unwanted { peer := 5, index := some { timestamp := 6, ",
            "messageId := 7, thread := 8 } } | ",
            "SyncCore.TopicList.Input.answered { n := 5 } (SyncCore.TopicList.Answer.page 13 [7]) | ",
            "SyncCore.TopicList.Input.confirmed { n := 5 } { peer := 6, ",
            "index := some { timestamp := 7, messageId := 8, thread := 9 } } [7] | ",
            "SyncCore.TopicList.Input.confirmed { n := 5 } { peer := 6, ",
            "index := some { timestamp := 7, messageId := 8, thread := 9 } } [] | ",
            "SyncCore.TopicList.Input.confirmed { n := 5 } { peer := 6, ",
            "index := some { timestamp := 7, messageId := 8, thread := 9 } } [7, 8] | ",
            "SyncCore.TopicList.Input.confirmFailed { n := 5 } (SyncCore.RequestError.floodWait 6) | ",
            "SyncCore.TopicList.Input.committed { n := 5 } (SyncCore.TopicList.CommitResult.applied) | ",
            "SyncCore.TopicList.Input.timerFired { n := 5 }"
        ),
        concat!(
            "(SyncCore.TopicList.Input.wanted { peer := 5, index := some { timestamp := 6, ",
            "messageId := 7, thread := 8 } }) | ",
            "(SyncCore.TopicList.Input.unwanted { peer := 5, index := some { timestamp := 6, ",
            "messageId := 7, thread := 8 } }) | ",
            "(SyncCore.TopicList.Input.answered { n := 5 } (SyncCore.TopicList.Answer.page 13 [7])) | ",
            "(SyncCore.TopicList.Input.confirmed { n := 5 } { peer := 6, ",
            "index := some { timestamp := 7, messageId := 8, thread := 9 } } [7]) | ",
            "(SyncCore.TopicList.Input.confirmed { n := 5 } { peer := 6, ",
            "index := some { timestamp := 7, messageId := 8, thread := 9 } } []) | ",
            "(SyncCore.TopicList.Input.confirmed { n := 5 } { peer := 6, ",
            "index := some { timestamp := 7, messageId := 8, thread := 9 } } [7, 8]) | ",
            "(SyncCore.TopicList.Input.confirmFailed { n := 5 } (SyncCore.RequestError.floodWait 6)) | ",
            "(SyncCore.TopicList.Input.committed { n := 5 } (SyncCore.TopicList.CommitResult.applied)) | ",
            "(SyncCore.TopicList.Input.timerFired { n := 5 })"
        ),
        "wanted,unwanted,answered,confirmed,confirmFailed,committed,timerFired",
        concat!(
            "SyncCore.TopicList.Input.wanted { peer := 0, index := none } | ",
            "SyncCore.TopicList.Input.wanted { peer := 0, index := none }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn topic_list_effect_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2TopicList",
        &[
            "eq:TopicList.Effect:5:5",
            "repr:TopicList.Effect:5:5",
            "argument:TopicList.Effect:5:5",
            "match:TopicList.Effect:5:5",
            "default:TopicList.Effect:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6/7/8/9/10/11/12/13/14/15/16",
        concat!(
            "SyncCore.TopicList.Effect.send { n := 5 } { peer := 6, ",
            "index := some { timestamp := 7, messageId := 8, thread := 9 } } | ",
            "SyncCore.TopicList.Effect.confirm { n := 5 } { peer := 6, ",
            "index := some { timestamp := 7, messageId := 8, thread := 9 } } [7] | ",
            "SyncCore.TopicList.Effect.confirm { n := 5 } { peer := 6, ",
            "index := some { timestamp := 7, messageId := 8, thread := 9 } } [] | ",
            "SyncCore.TopicList.Effect.confirm { n := 5 } { peer := 6, ",
            "index := some { timestamp := 7, messageId := 8, thread := 9 } } [7, 8] | ",
            "SyncCore.TopicList.Effect.commit { n := 5 } { hole := { peer := 6, ",
            "index := some { timestamp := 7, messageId := 8, thread := 9 } }, content := 14, ",
            "removed := [8] } | SyncCore.TopicList.Effect.startTimer { n := 5 } 6 | ",
            "SyncCore.TopicList.Effect.cancel { n := 5 }"
        ),
        concat!(
            "(SyncCore.TopicList.Effect.send { n := 5 } { peer := 6, ",
            "index := some { timestamp := 7, messageId := 8, thread := 9 } }) | ",
            "(SyncCore.TopicList.Effect.confirm { n := 5 } { peer := 6, ",
            "index := some { timestamp := 7, messageId := 8, thread := 9 } } [7]) | ",
            "(SyncCore.TopicList.Effect.confirm { n := 5 } { peer := 6, ",
            "index := some { timestamp := 7, messageId := 8, thread := 9 } } []) | ",
            "(SyncCore.TopicList.Effect.confirm { n := 5 } { peer := 6, ",
            "index := some { timestamp := 7, messageId := 8, thread := 9 } } [7, 8]) | ",
            "(SyncCore.TopicList.Effect.commit { n := 5 } { hole := { peer := 6, ",
            "index := some { timestamp := 7, messageId := 8, thread := 9 } }, content := 14, ",
            "removed := [8] }) | (SyncCore.TopicList.Effect.startTimer { n := 5 } 6) | ",
            "(SyncCore.TopicList.Effect.cancel { n := 5 })"
        ),
        "send,confirm,commit,startTimer,cancel",
        concat!(
            "SyncCore.TopicList.Effect.send { n := 0 } { peer := 0, index := none } | ",
            "SyncCore.TopicList.Effect.send { n := 0 } { peer := 0, index := none }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn topic_list_stage_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2TopicList",
        &[
            "eq:TopicList.Stage:5:5",
            "repr:TopicList.Stage:5:5",
            "argument:TopicList.Stage:5:5",
            "match:TopicList.Stage:5:5",
            "default:TopicList.Stage:5:5",
        ],
    );
    let expected = [
        "0/1/2/3",
        concat!(
            "SyncCore.TopicList.Stage.request | SyncCore.TopicList.Stage.confirming 12 | ",
            "SyncCore.TopicList.Stage.committing"
        ),
        concat!(
            "(SyncCore.TopicList.Stage.request) | (SyncCore.TopicList.Stage.confirming 12) | ",
            "(SyncCore.TopicList.Stage.committing)"
        ),
        "request,confirming,committing",
        "SyncCore.TopicList.Stage.request | SyncCore.TopicList.Stage.request",
    ];
    assert_eq!(actual, expected);
}

#[test]
fn topic_list_fill_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2TopicList",
        &[
            "eq:TopicList.Fill:5:5",
            "repr:TopicList.Fill:5:5",
            "argument:TopicList.Fill:5:5",
            "default:TopicList.Fill:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5",
        concat!(
            "{ token := { n := 5 }, hole := { peer := 6, index := some { timestamp := 7, ",
            "messageId := 8, thread := 9 } }, failures := 7, ",
            "stage := SyncCore.TopicList.Stage.confirming 15 }"
        ),
        concat!(
            "{ token := { n := 5 }, hole := { peer := 6, index := some { timestamp := 7, ",
            "messageId := 8, thread := 9 } }, failures := 7, ",
            "stage := SyncCore.TopicList.Stage.confirming 15 }"
        ),
        concat!(
            "{ token := { n := 0 }, hole := { peer := 0, index := none }, failures := 0, ",
            "stage := SyncCore.TopicList.Stage.request } | { token := { n := 0 }, ",
            "hole := { peer := 0, index := none }, failures := 0, ",
            "stage := SyncCore.TopicList.Stage.request }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn topic_list_waiting_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2TopicList",
        &[
            "eq:TopicList.Waiting:5:5",
            "repr:TopicList.Waiting:5:5",
            "argument:TopicList.Waiting:5:5",
            "default:TopicList.Waiting:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4",
        concat!(
            "{ hole := { peer := 5, index := some { timestamp := 6, messageId := 7, ",
            "thread := 8 } }, timer := some { n := 6 }, failures := 7 } | ",
            "{ hole := { peer := 5, index := some { timestamp := 6, messageId := 7, ",
            "thread := 8 } }, timer := none, failures := 7 }"
        ),
        concat!(
            "{ hole := { peer := 5, index := some { timestamp := 6, messageId := 7, ",
            "thread := 8 } }, timer := some { n := 6 }, failures := 7 } | ",
            "{ hole := { peer := 5, index := some { timestamp := 6, messageId := 7, ",
            "thread := 8 } }, timer := none, failures := 7 }"
        ),
        concat!(
            "{ hole := { peer := 0, index := none }, timer := none, failures := 0 } | ",
            "{ hole := { peer := 0, index := none }, timer := none, failures := 0 }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn topic_list_state_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2TopicList",
        &[
            "eq:TopicList.State:5:5",
            "repr:TopicList.State:5:5",
            "argument:TopicList.State:5:5",
            "default:TopicList.State:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6/7/8/9/10",
        concat!(
            "{ wanted := [{ peer := 5, index := some { timestamp := 6, messageId := 7, ",
            "thread := 8 } }], running := [{ token := { n := 6 }, hole := { peer := 7, ",
            "index := some { timestamp := 8, messageId := 9, thread := 10 } }, ",
            "failures := 8, stage := SyncCore.TopicList.Stage.request }], ",
            "waiting := [{ hole := { peer := 7, index := some { timestamp := 8, ",
            "messageId := 9, thread := 10 } }, timer := some { n := 8 }, failures := 9 }], ",
            "nextToken := 8 } | { wanted := [], running := [], waiting := [], ",
            "nextToken := 8 } | { wanted := [{ peer := 5, index := some { timestamp := 6, ",
            "messageId := 7, thread := 8 } }, { peer := 6, index := some { timestamp := 6, ",
            "messageId := 7, thread := 8 } }], running := [{ token := { n := 6 }, ",
            "hole := { peer := 7, index := some { timestamp := 8, messageId := 9, ",
            "thread := 10 } }, failures := 8, stage := SyncCore.TopicList.Stage.request }, ",
            "{ token := { n := 7 }, hole := { peer := 7, index := some { timestamp := 8, ",
            "messageId := 9, thread := 10 } }, failures := 8, ",
            "stage := SyncCore.TopicList.Stage.request }], ",
            "waiting := [{ hole := { peer := 7, index := some { timestamp := 8, ",
            "messageId := 9, thread := 10 } }, timer := some { n := 8 }, failures := 9 }, ",
            "{ hole := { peer := 8, index := some { timestamp := 8, messageId := 9, ",
            "thread := 10 } }, timer := some { n := 8 }, failures := 9 }], nextToken := 8 }"
        ),
        concat!(
            "{ wanted := [{ peer := 5, index := some { timestamp := 6, messageId := 7, ",
            "thread := 8 } }], running := [{ token := { n := 6 }, hole := { peer := 7, ",
            "index := some { timestamp := 8, messageId := 9, thread := 10 } }, ",
            "failures := 8, stage := SyncCore.TopicList.Stage.request }], ",
            "waiting := [{ hole := { peer := 7, index := some { timestamp := 8, ",
            "messageId := 9, thread := 10 } }, timer := some { n := 8 }, failures := 9 }], ",
            "nextToken := 8 } | { wanted := [], running := [], waiting := [], ",
            "nextToken := 8 } | { wanted := [{ peer := 5, index := some { timestamp := 6, ",
            "messageId := 7, thread := 8 } }, { peer := 6, index := some { timestamp := 6, ",
            "messageId := 7, thread := 8 } }], running := [{ token := { n := 6 }, ",
            "hole := { peer := 7, index := some { timestamp := 8, messageId := 9, ",
            "thread := 10 } }, failures := 8, stage := SyncCore.TopicList.Stage.request }, ",
            "{ token := { n := 7 }, hole := { peer := 7, index := some { timestamp := 8, ",
            "messageId := 9, thread := 10 } }, failures := 8, ",
            "stage := SyncCore.TopicList.Stage.request }], ",
            "waiting := [{ hole := { peer := 7, index := some { timestamp := 8, ",
            "messageId := 9, thread := 10 } }, timer := some { n := 8 }, failures := 9 }, ",
            "{ hole := { peer := 8, index := some { timestamp := 8, messageId := 9, ",
            "thread := 10 } }, timer := some { n := 8 }, failures := 9 }], nextToken := 8 }"
        ),
        concat!(
            "{ wanted := [], running := [], waiting := [], nextToken := 0 } | ",
            "{ wanted := [], running := [], waiting := [], nextToken := 0 }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn topic_list_stepped_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2TopicList",
        &[
            "eq:TopicList.Stepped:5:5",
            "repr:TopicList.Stepped:5:5",
            "argument:TopicList.Stepped:5:5",
            "default:TopicList.Stepped:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4",
        concat!(
            "{ state := { wanted := [{ peer := 5, index := some { timestamp := 6, ",
            "messageId := 7, thread := 8 } }], running := [{ token := { n := 6 }, ",
            "hole := { peer := 7, index := none }, failures := 8, ",
            "stage := SyncCore.TopicList.Stage.request }], ",
            "waiting := [{ hole := { peer := 7, index := none }, timer := some { n := 8 }, ",
            "failures := 9 }], nextToken := 8 }, ",
            "effects := #[SyncCore.TopicList.Effect.send { n := 6 } { peer := 7, ",
            "index := some { timestamp := 8, messageId := 9, thread := 10 } }] } | ",
            "{ state := { wanted := [{ peer := 5, index := some { timestamp := 6, ",
            "messageId := 7, thread := 8 } }], running := [{ token := { n := 6 }, ",
            "hole := { peer := 7, index := none }, failures := 8, ",
            "stage := SyncCore.TopicList.Stage.request }], ",
            "waiting := [{ hole := { peer := 7, index := none }, timer := some { n := 8 }, ",
            "failures := 9 }], nextToken := 8 }, effects := #[] } | ",
            "{ state := { wanted := [{ peer := 5, index := some { timestamp := 6, ",
            "messageId := 7, thread := 8 } }], running := [{ token := { n := 6 }, ",
            "hole := { peer := 7, index := none }, failures := 8, ",
            "stage := SyncCore.TopicList.Stage.request }], ",
            "waiting := [{ hole := { peer := 7, index := none }, timer := some { n := 8 }, ",
            "failures := 9 }], nextToken := 8 }, ",
            "effects := #[SyncCore.TopicList.Effect.send { n := 6 } { peer := 7, ",
            "index := some { timestamp := 8, messageId := 9, thread := 10 } }, ",
            "SyncCore.TopicList.Effect.send { n := 7 } { peer := 7, ",
            "index := some { timestamp := 8, messageId := 9, thread := 10 } }] }"
        ),
        concat!(
            "{ state := { wanted := [{ peer := 5, index := some { timestamp := 6, ",
            "messageId := 7, thread := 8 } }], running := [{ token := { n := 6 }, ",
            "hole := { peer := 7, index := none }, failures := 8, ",
            "stage := SyncCore.TopicList.Stage.request }], ",
            "waiting := [{ hole := { peer := 7, index := none }, timer := some { n := 8 }, ",
            "failures := 9 }], nextToken := 8 }, ",
            "effects := #[SyncCore.TopicList.Effect.send { n := 6 } { peer := 7, ",
            "index := some { timestamp := 8, messageId := 9, thread := 10 } }] } | ",
            "{ state := { wanted := [{ peer := 5, index := some { timestamp := 6, ",
            "messageId := 7, thread := 8 } }], running := [{ token := { n := 6 }, ",
            "hole := { peer := 7, index := none }, failures := 8, ",
            "stage := SyncCore.TopicList.Stage.request }], ",
            "waiting := [{ hole := { peer := 7, index := none }, timer := some { n := 8 }, ",
            "failures := 9 }], nextToken := 8 }, effects := #[] } | ",
            "{ state := { wanted := [{ peer := 5, index := some { timestamp := 6, ",
            "messageId := 7, thread := 8 } }], running := [{ token := { n := 6 }, ",
            "hole := { peer := 7, index := none }, failures := 8, ",
            "stage := SyncCore.TopicList.Stage.request }], ",
            "waiting := [{ hole := { peer := 7, index := none }, timer := some { n := 8 }, ",
            "failures := 9 }], nextToken := 8 }, ",
            "effects := #[SyncCore.TopicList.Effect.send { n := 6 } { peer := 7, ",
            "index := some { timestamp := 8, messageId := 9, thread := 10 } }, ",
            "SyncCore.TopicList.Effect.send { n := 7 } { peer := 7, ",
            "index := some { timestamp := 8, messageId := 9, thread := 10 } }] }"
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
fn stepping_a_uniquely_owned_state_traces_confirmation_backoff_cancellation_and_commits() {
    let actual = common::run("Boundary2TopicList", &["consume:5"]);
    let expected = [concat!(
        "send 0 5|send 1 6/10.11.12|send 2 7||||commit 3 5 100 []|confirm 4 6/",
        "10.11.12 [4, 9]|timer 5 200;send 6 8||commit 7 6/10.11.12 200 [9]|send 8 5/",
        "1.2.3|confirm 9 8 [1]|timer 10 200|send 11 7|||cancel 11||timer 12 200||send 13 5/",
        "1.2.3|commit 14 5/1.2.3 400 []|w[5/1.2.3] r[14=5/1.2.3#1c] b[5/1.2.3@-#1] n15"
    )];
    assert_eq!(actual, expected);
}

#[test]
fn stepping_a_retained_state_leaves_every_earlier_snapshot_unchanged() {
    let actual = common::run("Boundary2TopicList", &["retain:5"]);
    let expected = [concat!(
        "true w[] r[] b[] n0|w[5] r[0=5#0q] b[] n1|w[6/10.11.12,5] r[0=5#0q,1=6/",
        "10.11.12#0q] b[] n2|w[7,6/10.11.12,5] r[0=5#0q,1=6/10.11.12#0q,",
        "2=7#0q] b[] n3|w[8,7,6/10.11.12,5] r[0=5#0q,1=6/10.11.12#0q,2=7#0q] b[] n3|w[8,",
        "7,6/10.11.12,5] r[0=5#0q,1=6/10.11.12#0q,2=7#0q] b[] n3|w[5/1.2.3,8,7,6/",
        "10.11.12,5] r[0=5#0q,1=6/10.11.12#0q,2=7#0q] b[] n3|w[5/1.2.3,8,7,6/10.11.12,",
        "5] r[3=5#0c,1=6/10.11.12#0q,2=7#0q] b[] n4|w[5/1.2.3,8,7,6/10.11.12,5] r[3=5#0c,",
        "4=6/10.11.12#0f200,2=7#0q] b[] n5|w[5/1.2.3,8,7,6/10.11.12,5] r[3=5#0c,4=6/",
        "10.11.12#0f200,6=8#0q] b[7@5#1] n7"
    )];
    assert_eq!(actual, expected);
}

#[test]
fn lookups_and_index_order_answer_for_running_and_absent_holes() {
    let actual = common::run("Boundary2TopicList", &["lookups:5"]);
    let expected = [concat!(
        "3 false,false,0/false,false,0/false,true,0/false,true,0 8 [true, true, true, ",
        "false, false] w[] r[] b[] n0"
    )];
    assert_eq!(actual, expected);
}

#[test]
fn freeing_a_slot_starts_the_next_hole_and_chained_effects_keep_order() {
    let actual = common::run("Boundary2TopicList", &["moves:5"]);
    let expected = [concat!(
        "w[8,7,6/10.11.12,5] r[0=5#0q,2=7#0q] b[] n3 / none / send 3 8 => w[8,7,6/",
        "10.11.12,5] r[0=5#0q,2=7#0q,3=8#0q] b[] n4 /  => w[8,7,6/10.11.12,5] r[0=5#0q,",
        "2=7#0q] b[] n3 / send 3 8 => w[8,7,6/10.11.12,5] r[0=5#0q,2=7#0q,",
        "3=8#0q] b[] n4 / w[8,7,6/10.11.12,5] r[3=5#0c,1=6/10.11.12#0q,2=7#0q] b[] n4 /",
        "  => w[8,7,6/10.11.12,5] r[0=5#0q,1=6/10.11.12#0q,2=7#0q] b[] n3 /",
        " cancel 7;cancel 8 => w[8,7,6/10.11.12,5] r[1=6/10.11.12#0q,2=7#0q] b[] n3"
    )];
    assert_eq!(actual, expected);
}

#[test]
fn each_handler_applies_its_own_transition_to_the_same_snapshot() {
    let actual = common::run("Boundary2TopicList", &["handlers:5"]);
    let expected = [concat!(
        " => w[8,7,6/10.11.12,5] r[0=5#0q,1=6/10.11.12#0q,2=7#0q] b[] n3 /  => w[13,8,7,",
        "6/10.11.12,5] r[0=5#0q,1=6/10.11.12#0q,2=7#0q] b[] n3 /",
        " cancel 0;send 3 8 => w[8,7,6/10.11.12] r[1=6/10.11.12#0q,2=7#0q,",
        "3=8#0q] b[] n4 / timer 3 600;send 4 8 => w[8,7,6/10.11.12,5] r[1=6/10.11.12#0q,",
        "2=7#0q,4=8#0q] b[5@3#3] n5 / commit 3 5 9 [1, 2] => w[8,7,6/10.11.12,",
        "5] r[3=5#0c,1=6/10.11.12#0q,2=7#0q] b[] n4 / confirm 3 5 [7] => w[8,7,6/",
        "10.11.12,5] r[3=5#0f9,1=6/10.11.12#0q,2=7#0q] b[] n4 / send 3 8 => w[8,7,6/",
        "10.11.12] r[1=6/10.11.12#0q,2=7#0q,3=8#0q] b[] n4 /  => w[8,7,6/10.11.12,",
        "5] r[0=5#0q,1=6/10.11.12#0q,2=7#0q] b[] n3 / 5@-#3"
    )];
    assert_eq!(actual, expected);
}
