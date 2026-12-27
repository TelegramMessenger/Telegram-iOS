mod common;

#[test]
fn chat_list_hole_index_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2ChatList",
        &[
            "eq:ChatList.HoleIndex:5:5",
            "repr:ChatList.HoleIndex:5:5",
            "argument:ChatList.HoleIndex:5:5",
            "default:ChatList.HoleIndex:5:5",
        ],
    );
    let expected = [
        "0/1/2/3",
        "{ timestamp := 5, messageId := 6, peer := 7 }",
        "{ timestamp := 5, messageId := 6, peer := 7 }",
        concat!(
            "{ timestamp := 0, messageId := 0, peer := 0 } | { timestamp := 0, ",
            "messageId := 0, peer := 0 }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn chat_list_hole_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2ChatList",
        &[
            "eq:ChatList.Hole:5:5",
            "repr:ChatList.Hole:5:5",
            "argument:ChatList.Hole:5:5",
            "default:ChatList.Hole:5:5",
        ],
    );
    let expected = [
        "0/1/2",
        "{ folder := 5, index := { timestamp := 6, messageId := 7, peer := 8 } }",
        "{ folder := 5, index := { timestamp := 6, messageId := 7, peer := 8 } }",
        concat!(
            "{ folder := 0, index := { timestamp := 0, messageId := 0, peer := 0 } } | ",
            "{ folder := 0, index := { timestamp := 0, messageId := 0, peer := 0 } }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn chat_list_answer_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2ChatList",
        &[
            "eq:ChatList.Answer:5:5",
            "repr:ChatList.Answer:5:5",
            "argument:ChatList.Answer:5:5",
            "match:ChatList.Answer:5:5",
            "default:ChatList.Answer:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6",
        concat!(
            "SyncCore.ChatList.Answer.page 12 | SyncCore.ChatList.Answer.notModified | ",
            "SyncCore.ChatList.Answer.stale | ",
            "SyncCore.ChatList.Answer.failed (SyncCore.RequestError.floodWait 5)"
        ),
        concat!(
            "(SyncCore.ChatList.Answer.page 12) | (SyncCore.ChatList.Answer.notModified) | ",
            "(SyncCore.ChatList.Answer.stale) | ",
            "(SyncCore.ChatList.Answer.failed (SyncCore.RequestError.floodWait 5))"
        ),
        "page,notModified,stale,failed",
        "SyncCore.ChatList.Answer.notModified | SyncCore.ChatList.Answer.notModified",
    ];
    assert_eq!(actual, expected);
}

#[test]
fn chat_list_plan_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2ChatList",
        &[
            "eq:ChatList.Plan:5:5",
            "repr:ChatList.Plan:5:5",
            "argument:ChatList.Plan:5:5",
            "default:ChatList.Plan:5:5",
        ],
    );
    let expected = [
        "0/1/2/3",
        concat!(
            "{ hole := { folder := 5, index := { timestamp := 6, messageId := 7, ",
            "peer := 8 } }, content := some 13 } | { hole := { folder := 5, ",
            "index := { timestamp := 6, messageId := 7, peer := 8 } }, content := none }"
        ),
        concat!(
            "{ hole := { folder := 5, index := { timestamp := 6, messageId := 7, ",
            "peer := 8 } }, content := some 13 } | { hole := { folder := 5, ",
            "index := { timestamp := 6, messageId := 7, peer := 8 } }, content := none }"
        ),
        concat!(
            "{ hole := { folder := 0, index := { timestamp := 0, messageId := 0, ",
            "peer := 0 } }, content := none } | { hole := { folder := 0, ",
            "index := { timestamp := 0, messageId := 0, peer := 0 } }, content := none }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn chat_list_commit_result_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2ChatList",
        &[
            "eq:ChatList.CommitResult:5:5",
            "repr:ChatList.CommitResult:5:5",
            "argument:ChatList.CommitResult:5:5",
            "match:ChatList.CommitResult:5:5",
            "default:ChatList.CommitResult:5:5",
        ],
    );
    let expected = [
        "0/1",
        "SyncCore.ChatList.CommitResult.applied | SyncCore.ChatList.CommitResult.holeGone",
        concat!(
            "(SyncCore.ChatList.CommitResult.applied) | ",
            "(SyncCore.ChatList.CommitResult.holeGone)"
        ),
        "applied,holeGone",
        "SyncCore.ChatList.CommitResult.applied | SyncCore.ChatList.CommitResult.applied",
    ];
    assert_eq!(actual, expected);
}

#[test]
fn chat_list_input_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2ChatList",
        &[
            "eq:ChatList.Input:5:5",
            "repr:ChatList.Input:5:5",
            "argument:ChatList.Input:5:5",
            "match:ChatList.Input:5:5",
            "default:ChatList.Input:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6/7/8/9/10/11/12",
        concat!(
            "SyncCore.ChatList.Input.wanted { folder := 5, index := { timestamp := 6, ",
            "messageId := 7, peer := 8 } } | SyncCore.ChatList.Input.unwanted { folder := 5, ",
            "index := { timestamp := 6, messageId := 7, peer := 8 } } | ",
            "SyncCore.ChatList.Input.answered { n := 5 } (SyncCore.ChatList.Answer.page 13) | ",
            "SyncCore.ChatList.Input.committed { n := 5 } (SyncCore.ChatList.CommitResult.applied) | ",
            "SyncCore.ChatList.Input.timerFired { n := 5 }"
        ),
        concat!(
            "(SyncCore.ChatList.Input.wanted { folder := 5, index := { timestamp := 6, ",
            "messageId := 7, peer := 8 } }) | ",
            "(SyncCore.ChatList.Input.unwanted { folder := 5, index := { timestamp := 6, ",
            "messageId := 7, peer := 8 } }) | ",
            "(SyncCore.ChatList.Input.answered { n := 5 } (SyncCore.ChatList.Answer.page 13)) | ",
            "(SyncCore.ChatList.Input.committed { n := 5 } (SyncCore.ChatList.CommitResult.applied)) | ",
            "(SyncCore.ChatList.Input.timerFired { n := 5 })"
        ),
        "wanted,unwanted,answered,committed,timerFired",
        concat!(
            "SyncCore.ChatList.Input.wanted { folder := 0, index := { timestamp := 0, ",
            "messageId := 0, peer := 0 } } | SyncCore.ChatList.Input.wanted { folder := 0, ",
            "index := { timestamp := 0, messageId := 0, peer := 0 } }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn chat_list_effect_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2ChatList",
        &[
            "eq:ChatList.Effect:5:5",
            "repr:ChatList.Effect:5:5",
            "argument:ChatList.Effect:5:5",
            "match:ChatList.Effect:5:5",
            "default:ChatList.Effect:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6/7/8/9/10",
        concat!(
            "SyncCore.ChatList.Effect.send { n := 5 } { folder := 6, ",
            "index := { timestamp := 7, messageId := 8, peer := 9 } } | ",
            "SyncCore.ChatList.Effect.commit { n := 5 } { hole := { folder := 6, ",
            "index := { timestamp := 7, messageId := 8, peer := 9 } }, ",
            "content := some 14 } | SyncCore.ChatList.Effect.startTimer { n := 5 } 6 | ",
            "SyncCore.ChatList.Effect.cancel { n := 5 }"
        ),
        concat!(
            "(SyncCore.ChatList.Effect.send { n := 5 } { folder := 6, ",
            "index := { timestamp := 7, messageId := 8, peer := 9 } }) | ",
            "(SyncCore.ChatList.Effect.commit { n := 5 } { hole := { folder := 6, ",
            "index := { timestamp := 7, messageId := 8, peer := 9 } }, ",
            "content := some 14 }) | (SyncCore.ChatList.Effect.startTimer { n := 5 } 6) | ",
            "(SyncCore.ChatList.Effect.cancel { n := 5 })"
        ),
        "send,commit,startTimer,cancel",
        concat!(
            "SyncCore.ChatList.Effect.send { n := 0 } { folder := 0, ",
            "index := { timestamp := 0, messageId := 0, peer := 0 } } | ",
            "SyncCore.ChatList.Effect.send { n := 0 } { folder := 0, ",
            "index := { timestamp := 0, messageId := 0, peer := 0 } }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn chat_list_running_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2ChatList",
        &[
            "eq:ChatList.Running:5:5",
            "repr:ChatList.Running:5:5",
            "argument:ChatList.Running:5:5",
            "match:ChatList.Running:5:5",
            "default:ChatList.Running:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6",
        concat!(
            "SyncCore.ChatList.Running.request { n := 5 } { folder := 6, ",
            "index := { timestamp := 7, messageId := 8, peer := 9 } } 7 | ",
            "SyncCore.ChatList.Running.commit { n := 5 } { folder := 6, ",
            "index := { timestamp := 7, messageId := 8, peer := 9 } }"
        ),
        concat!(
            "(SyncCore.ChatList.Running.request { n := 5 } { folder := 6, ",
            "index := { timestamp := 7, messageId := 8, peer := 9 } } 7) | ",
            "(SyncCore.ChatList.Running.commit { n := 5 } { folder := 6, ",
            "index := { timestamp := 7, messageId := 8, peer := 9 } })"
        ),
        "request,commit",
        concat!(
            "SyncCore.ChatList.Running.request { n := 0 } { folder := 0, ",
            "index := { timestamp := 0, messageId := 0, peer := 0 } } 0 | ",
            "SyncCore.ChatList.Running.request { n := 0 } { folder := 0, ",
            "index := { timestamp := 0, messageId := 0, peer := 0 } } 0"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn chat_list_waiting_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2ChatList",
        &[
            "eq:ChatList.Waiting:5:5",
            "repr:ChatList.Waiting:5:5",
            "argument:ChatList.Waiting:5:5",
            "default:ChatList.Waiting:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4",
        concat!(
            "{ hole := { folder := 5, index := { timestamp := 6, messageId := 7, ",
            "peer := 8 } }, timer := some { n := 6 }, failures := 7 } | ",
            "{ hole := { folder := 5, index := { timestamp := 6, messageId := 7, ",
            "peer := 8 } }, timer := none, failures := 7 }"
        ),
        concat!(
            "{ hole := { folder := 5, index := { timestamp := 6, messageId := 7, ",
            "peer := 8 } }, timer := some { n := 6 }, failures := 7 } | ",
            "{ hole := { folder := 5, index := { timestamp := 6, messageId := 7, ",
            "peer := 8 } }, timer := none, failures := 7 }"
        ),
        concat!(
            "{ hole := { folder := 0, index := { timestamp := 0, messageId := 0, ",
            "peer := 0 } }, timer := none, failures := 0 } | { hole := { folder := 0, ",
            "index := { timestamp := 0, messageId := 0, peer := 0 } }, timer := none, ",
            "failures := 0 }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn chat_list_state_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2ChatList",
        &[
            "eq:ChatList.State:5:5",
            "repr:ChatList.State:5:5",
            "argument:ChatList.State:5:5",
            "default:ChatList.State:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6/7/8/9",
        concat!(
            "{ wanted := [{ folder := 5, index := { timestamp := 6, messageId := 7, ",
            "peer := 8 } }], ",
            "running := some (SyncCore.ChatList.Running.request { n := 6 } { folder := 7, ",
            "index := { timestamp := 8, messageId := 9, peer := 10 } } 8), ",
            "waiting := [{ hole := { folder := 7, index := { timestamp := 8, messageId := 9, ",
            "peer := 10 } }, timer := some { n := 8 }, failures := 9 }], nextToken := 8 } | ",
            "{ wanted := [], running := none, waiting := [], nextToken := 8 } | ",
            "{ wanted := [{ folder := 5, index := { timestamp := 6, messageId := 7, ",
            "peer := 8 } }, { folder := 6, index := { timestamp := 6, messageId := 7, ",
            "peer := 8 } }], ",
            "running := some (SyncCore.ChatList.Running.request { n := 6 } { folder := 7, ",
            "index := { timestamp := 8, messageId := 9, peer := 10 } } 8), ",
            "waiting := [{ hole := { folder := 7, index := { timestamp := 8, messageId := 9, ",
            "peer := 10 } }, timer := some { n := 8 }, failures := 9 }, ",
            "{ hole := { folder := 8, index := { timestamp := 8, messageId := 9, ",
            "peer := 10 } }, timer := some { n := 8 }, failures := 9 }], nextToken := 8 }"
        ),
        concat!(
            "{ wanted := [{ folder := 5, index := { timestamp := 6, messageId := 7, ",
            "peer := 8 } }], ",
            "running := some (SyncCore.ChatList.Running.request { n := 6 } { folder := 7, ",
            "index := { timestamp := 8, messageId := 9, peer := 10 } } 8), ",
            "waiting := [{ hole := { folder := 7, index := { timestamp := 8, messageId := 9, ",
            "peer := 10 } }, timer := some { n := 8 }, failures := 9 }], nextToken := 8 } | ",
            "{ wanted := [], running := none, waiting := [], nextToken := 8 } | ",
            "{ wanted := [{ folder := 5, index := { timestamp := 6, messageId := 7, ",
            "peer := 8 } }, { folder := 6, index := { timestamp := 6, messageId := 7, ",
            "peer := 8 } }], ",
            "running := some (SyncCore.ChatList.Running.request { n := 6 } { folder := 7, ",
            "index := { timestamp := 8, messageId := 9, peer := 10 } } 8), ",
            "waiting := [{ hole := { folder := 7, index := { timestamp := 8, messageId := 9, ",
            "peer := 10 } }, timer := some { n := 8 }, failures := 9 }, ",
            "{ hole := { folder := 8, index := { timestamp := 8, messageId := 9, ",
            "peer := 10 } }, timer := some { n := 8 }, failures := 9 }], nextToken := 8 }"
        ),
        concat!(
            "{ wanted := [], running := none, waiting := [], nextToken := 0 } | ",
            "{ wanted := [], running := none, waiting := [], nextToken := 0 }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn chat_list_stepped_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2ChatList",
        &[
            "eq:ChatList.Stepped:5:5",
            "repr:ChatList.Stepped:5:5",
            "argument:ChatList.Stepped:5:5",
            "default:ChatList.Stepped:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4",
        concat!(
            "{ state := { wanted := [{ folder := 5, index := { timestamp := 6, ",
            "messageId := 7, peer := 8 } }], ",
            "running := some (SyncCore.ChatList.Running.request { n := 6 } { folder := 7, ",
            "index := { timestamp := 8, messageId := 9, peer := 10 } } 8), ",
            "waiting := [{ hole := { folder := 7, index := { timestamp := 8, messageId := 9, ",
            "peer := 10 } }, timer := some { n := 8 }, failures := 9 }], nextToken := 8 }, ",
            "effects := #[SyncCore.ChatList.Effect.send { n := 6 } { folder := 7, ",
            "index := { timestamp := 8, messageId := 9, peer := 10 } }] } | ",
            "{ state := { wanted := [{ folder := 5, index := { timestamp := 6, ",
            "messageId := 7, peer := 8 } }], ",
            "running := some (SyncCore.ChatList.Running.request { n := 6 } { folder := 7, ",
            "index := { timestamp := 8, messageId := 9, peer := 10 } } 8), ",
            "waiting := [{ hole := { folder := 7, index := { timestamp := 8, messageId := 9, ",
            "peer := 10 } }, timer := some { n := 8 }, failures := 9 }], nextToken := 8 }, ",
            "effects := #[] } | { state := { wanted := [{ folder := 5, ",
            "index := { timestamp := 6, messageId := 7, peer := 8 } }], ",
            "running := some (SyncCore.ChatList.Running.request { n := 6 } { folder := 7, ",
            "index := { timestamp := 8, messageId := 9, peer := 10 } } 8), ",
            "waiting := [{ hole := { folder := 7, index := { timestamp := 8, messageId := 9, ",
            "peer := 10 } }, timer := some { n := 8 }, failures := 9 }], nextToken := 8 }, ",
            "effects := #[SyncCore.ChatList.Effect.send { n := 6 } { folder := 7, ",
            "index := { timestamp := 8, messageId := 9, peer := 10 } }, ",
            "SyncCore.ChatList.Effect.send { n := 7 } { folder := 7, ",
            "index := { timestamp := 8, messageId := 9, peer := 10 } }] }"
        ),
        concat!(
            "{ state := { wanted := [{ folder := 5, index := { timestamp := 6, ",
            "messageId := 7, peer := 8 } }], ",
            "running := some (SyncCore.ChatList.Running.request { n := 6 } { folder := 7, ",
            "index := { timestamp := 8, messageId := 9, peer := 10 } } 8), ",
            "waiting := [{ hole := { folder := 7, index := { timestamp := 8, messageId := 9, ",
            "peer := 10 } }, timer := some { n := 8 }, failures := 9 }], nextToken := 8 }, ",
            "effects := #[SyncCore.ChatList.Effect.send { n := 6 } { folder := 7, ",
            "index := { timestamp := 8, messageId := 9, peer := 10 } }] } | ",
            "{ state := { wanted := [{ folder := 5, index := { timestamp := 6, ",
            "messageId := 7, peer := 8 } }], ",
            "running := some (SyncCore.ChatList.Running.request { n := 6 } { folder := 7, ",
            "index := { timestamp := 8, messageId := 9, peer := 10 } } 8), ",
            "waiting := [{ hole := { folder := 7, index := { timestamp := 8, messageId := 9, ",
            "peer := 10 } }, timer := some { n := 8 }, failures := 9 }], nextToken := 8 }, ",
            "effects := #[] } | { state := { wanted := [{ folder := 5, ",
            "index := { timestamp := 6, messageId := 7, peer := 8 } }], ",
            "running := some (SyncCore.ChatList.Running.request { n := 6 } { folder := 7, ",
            "index := { timestamp := 8, messageId := 9, peer := 10 } } 8), ",
            "waiting := [{ hole := { folder := 7, index := { timestamp := 8, messageId := 9, ",
            "peer := 10 } }, timer := some { n := 8 }, failures := 9 }], nextToken := 8 }, ",
            "effects := #[SyncCore.ChatList.Effect.send { n := 6 } { folder := 7, ",
            "index := { timestamp := 8, messageId := 9, peer := 10 } }, ",
            "SyncCore.ChatList.Effect.send { n := 7 } { folder := 7, ",
            "index := { timestamp := 8, messageId := 9, peer := 10 } }] }"
        ),
        concat!(
            "{ state := { wanted := [], running := none, waiting := [], nextToken := 0 }, ",
            "effects := #[] } | { state := { wanted := [], running := none, waiting := [], ",
            "nextToken := 0 }, effects := #[] }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn stepping_a_uniquely_owned_state_traces_priority_backoff_cancellation_and_commits() {
    let actual = common::run("Boundary2ChatList", &["consume:5"]);
    let expected = [
        concat!(
            "send 0 0:5.1.2||||timer 1 200;send 2 0:9.1.2|cancel 2;send 3 0:7.1.2|commit 4 0:7.1.2 none||send 5 0:5.1.2|timer 6 400|||||send 7 1:20.1.2||commit 8 1:20.1.2 (some 100)||send 9 0:9.1.2|w[0:9.1.2] r[q9=0:9.1.2#0] b[] n10"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn stepping_a_retained_state_leaves_every_earlier_snapshot_unchanged() {
    let actual = common::run("Boundary2ChatList", &["retain:5"]);
    let expected = [concat!(
        "true w[] r[-] b[] n0|w[0:5.1.2] r[q0=0:5.1.2#0] b[] n1|w[0:9.1.2,",
        "0:5.1.2] r[q0=0:5.1.2#0] b[] n1|w[0:7.1.2,0:9.1.2,",
        "0:5.1.2] r[q0=0:5.1.2#0] b[] n1|w[0:7.1.2,0:9.1.2,",
        "0:5.1.2] r[q0=0:5.1.2#0] b[] n1|w[0:7.1.2,0:9.1.2,",
        "0:5.1.2] r[q2=0:9.1.2#0] b[0:5.1.2@1#1] n3|w[0:7.1.2,",
        "0:5.1.2] r[q3=0:7.1.2#0] b[0:5.1.2@1#1] n4"
    )];
    assert_eq!(actual, expected);
}

#[test]
fn lookups_pick_the_highest_hole_and_project_the_running_request() {
    let actual = common::run("Boundary2ChatList", &["lookups:5"]);
    let expected = ["1 false 0 0:9.1.2 [-, 0:9.1.2, 0:5.1.2, 1:5.1.2] [5=0:5.1.2, 6=0:9.1.2]"];
    assert_eq!(actual, expected);
}

#[test]
fn each_handler_applies_its_own_transition_to_the_same_snapshot() {
    let actual = common::run("Boundary2ChatList", &["handlers:5"]);
    let expected = [concat!(
        " => w[0:7.1.2,0:9.1.2,0:5.1.2] r[q0=0:5.1.2#0] b[] n1 /  => w[1:20.1.2,0:7.1.2,",
        "0:9.1.2,0:5.1.2] r[q0=0:5.1.2#0] b[] n1 / cancel 0;send 1 0:9.1.2 => w[0:7.1.2,",
        "0:9.1.2] r[q1=0:9.1.2#0] b[] n2 /  => w[0:9.1.2,",
        "0:5.1.2] r[q0=0:5.1.2#0] b[] n1 / timer 1 600;send 2 0:9.1.2 => w[0:7.1.2,",
        "0:9.1.2,0:5.1.2] r[q2=0:9.1.2#0] b[0:5.1.2@1#3] n3 /",
        " commit 1 0:5.1.2 (some 3) => w[0:7.1.2,0:9.1.2,0:5.1.2] r[c1=0:5.1.2] b[] n2 /",
        " timer 1 400;send 2 0:9.1.2 => w[0:7.1.2,0:9.1.2,",
        "0:5.1.2] r[q2=0:9.1.2#0] b[0:5.1.2@1#2] n3 / send 1 0:9.1.2 => w[0:7.1.2,",
        "0:9.1.2] r[q1=0:9.1.2#0] b[] n2 /  => w[0:7.1.2,0:9.1.2,",
        "0:5.1.2] r[q0=0:5.1.2#0] b[] n1 /  => w[0:7.1.2,0:9.1.2,",
        "0:5.1.2] r[q0=0:5.1.2#0] b[] n1 / cancel 7;cancel 8 => w[0:7.1.2,0:9.1.2,",
        "0:5.1.2] r[-] b[] n1 / 0:5.1.2@-#3"
    )];
    assert_eq!(actual, expected);
}
