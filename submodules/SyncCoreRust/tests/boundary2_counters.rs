mod common;

#[test]
fn counters_kind_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2Counters",
        &[
            "eq:Counters.Kind:5:5",
            "repr:Counters.Kind:5:5",
            "argument:Counters.Kind:5:5",
            "match:Counters.Kind:5:5",
            "default:Counters.Kind:5:5",
        ],
    );
    let expected = [
        "0/1/2",
        concat!(
            "SyncCore.Counters.Kind.mention | SyncCore.Counters.Kind.reaction | ",
            "SyncCore.Counters.Kind.pollVote"
        ),
        concat!(
            "(SyncCore.Counters.Kind.mention) | (SyncCore.Counters.Kind.reaction) | ",
            "(SyncCore.Counters.Kind.pollVote)"
        ),
        "mention,reaction,pollVote",
        "SyncCore.Counters.Kind.mention | SyncCore.Counters.Kind.mention",
    ];
    assert_eq!(actual, expected);
}

#[test]
fn counters_key_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2Counters",
        &[
            "eq:Counters.Key:5:5",
            "repr:Counters.Key:5:5",
            "argument:Counters.Key:5:5",
            "default:Counters.Key:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4",
        concat!(
            "{ peer := 5, thread := some 6, kind := SyncCore.Counters.Kind.mention } | ",
            "{ peer := 5, thread := none, kind := SyncCore.Counters.Kind.mention }"
        ),
        concat!(
            "{ peer := 5, thread := some 6, kind := SyncCore.Counters.Kind.mention } | ",
            "{ peer := 5, thread := none, kind := SyncCore.Counters.Kind.mention }"
        ),
        concat!(
            "{ peer := 0, thread := none, kind := SyncCore.Counters.Kind.mention } | ",
            "{ peer := 0, thread := none, kind := SyncCore.Counters.Kind.mention }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn counters_request_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2Counters",
        &[
            "eq:Counters.Request:5:5",
            "repr:Counters.Request:5:5",
            "argument:Counters.Request:5:5",
            "match:Counters.Request:5:5",
            "default:Counters.Request:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6/7/8/9/10",
        concat!(
            "SyncCore.Counters.Request.confirm [{ peer := 5, thread := some 6, ",
            "kind := SyncCore.Counters.Kind.mention }] | ",
            "SyncCore.Counters.Request.confirm [] | ",
            "SyncCore.Counters.Request.confirm [{ peer := 5, thread := some 6, ",
            "kind := SyncCore.Counters.Kind.mention }, { peer := 6, thread := some 6, ",
            "kind := SyncCore.Counters.Kind.mention }] | ",
            "SyncCore.Counters.Request.fill { peer := 5, thread := some 6, ",
            "kind := SyncCore.Counters.Kind.mention } 6 7 | ",
            "SyncCore.Counters.Request.readAll { peer := 5, thread := some 6, ",
            "kind := SyncCore.Counters.Kind.mention } 6"
        ),
        concat!(
            "(SyncCore.Counters.Request.confirm [{ peer := 5, thread := some 6, ",
            "kind := SyncCore.Counters.Kind.mention }]) | ",
            "(SyncCore.Counters.Request.confirm []) | ",
            "(SyncCore.Counters.Request.confirm [{ peer := 5, thread := some 6, ",
            "kind := SyncCore.Counters.Kind.mention }, { peer := 6, thread := some 6, ",
            "kind := SyncCore.Counters.Kind.mention }]) | ",
            "(SyncCore.Counters.Request.fill { peer := 5, thread := some 6, ",
            "kind := SyncCore.Counters.Kind.mention } 6 7) | ",
            "(SyncCore.Counters.Request.readAll { peer := 5, thread := some 6, ",
            "kind := SyncCore.Counters.Kind.mention } 6)"
        ),
        "confirm,fill,readAll",
        "SyncCore.Counters.Request.confirm [] | SyncCore.Counters.Request.confirm []",
    ];
    assert_eq!(actual, expected);
}

#[test]
fn counters_answer_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2Counters",
        &[
            "eq:Counters.Answer:5:5",
            "repr:Counters.Answer:5:5",
            "argument:Counters.Answer:5:5",
            "match:Counters.Answer:5:5",
            "default:Counters.Answer:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4",
        concat!(
            "SyncCore.Counters.Answer.answered 12 | ",
            "SyncCore.Counters.Answer.failed (SyncCore.RequestError.floodWait 5)"
        ),
        concat!(
            "(SyncCore.Counters.Answer.answered 12) | ",
            "(SyncCore.Counters.Answer.failed (SyncCore.RequestError.floodWait 5))"
        ),
        "answered,failed",
        concat!(
            "SyncCore.Counters.Answer.failed (SyncCore.RequestError.transient) | ",
            "SyncCore.Counters.Answer.failed (SyncCore.RequestError.transient)"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn counters_plan_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2Counters",
        &[
            "eq:Counters.Plan:5:5",
            "repr:Counters.Plan:5:5",
            "argument:Counters.Plan:5:5",
            "match:Counters.Plan:5:5",
            "default:Counters.Plan:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6/7/8/9/10/11/12/13/14/15/16/17/18",
        concat!(
            "SyncCore.Counters.Plan.confirmed [{ peer := 5, thread := some 6, ",
            "kind := SyncCore.Counters.Kind.mention }] 13 | ",
            "SyncCore.Counters.Plan.confirmed [] 13 | ",
            "SyncCore.Counters.Plan.confirmed [{ peer := 5, thread := some 6, ",
            "kind := SyncCore.Counters.Kind.mention }, { peer := 6, thread := some 6, ",
            "kind := SyncCore.Counters.Kind.mention }] 13 | ",
            "SyncCore.Counters.Plan.filled { peer := 5, thread := some 6, ",
            "kind := SyncCore.Counters.Kind.mention } 6 7 15 | ",
            "SyncCore.Counters.Plan.read { peer := 5, thread := some 6, ",
            "kind := SyncCore.Counters.Kind.mention } 6 14 | ",
            "SyncCore.Counters.Plan.rejected (SyncCore.Counters.Request.confirm [{ peer := 5, ",
            "thread := some 6, ",
            "kind := SyncCore.Counters.Kind.mention }]) (SyncCore.RequestError.floodWait 6)"
        ),
        concat!(
            "(SyncCore.Counters.Plan.confirmed [{ peer := 5, thread := some 6, ",
            "kind := SyncCore.Counters.Kind.mention }] 13) | ",
            "(SyncCore.Counters.Plan.confirmed [] 13) | ",
            "(SyncCore.Counters.Plan.confirmed [{ peer := 5, thread := some 6, ",
            "kind := SyncCore.Counters.Kind.mention }, { peer := 6, thread := some 6, ",
            "kind := SyncCore.Counters.Kind.mention }] 13) | ",
            "(SyncCore.Counters.Plan.filled { peer := 5, thread := some 6, ",
            "kind := SyncCore.Counters.Kind.mention } 6 7 15) | ",
            "(SyncCore.Counters.Plan.read { peer := 5, thread := some 6, ",
            "kind := SyncCore.Counters.Kind.mention } 6 14) | ",
            "(SyncCore.Counters.Plan.rejected (SyncCore.Counters.Request.confirm [{ peer := 5, ",
            "thread := some 6, ",
            "kind := SyncCore.Counters.Kind.mention }]) (SyncCore.RequestError.floodWait 6))"
        ),
        "confirmed,filled,read,rejected",
        concat!(
            "SyncCore.Counters.Plan.rejected (SyncCore.Counters.Request.confirm []) (SyncCore.RequestError.transient) | ",
            "SyncCore.Counters.Plan.rejected (SyncCore.Counters.Request.confirm []) (SyncCore.RequestError.transient)"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn counters_commit_result_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2Counters",
        &[
            "eq:Counters.CommitResult:5:5",
            "repr:Counters.CommitResult:5:5",
            "argument:Counters.CommitResult:5:5",
            "match:Counters.CommitResult:5:5",
            "default:Counters.CommitResult:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6/7",
        concat!(
            "SyncCore.Counters.CommitResult.done [{ peer := 5, thread := some 6, ",
            "kind := SyncCore.Counters.Kind.mention }] [{ peer := 6, thread := some 7, ",
            "kind := SyncCore.Counters.Kind.mention }] | ",
            "SyncCore.Counters.CommitResult.done [] [] | ",
            "SyncCore.Counters.CommitResult.done [{ peer := 5, thread := some 6, ",
            "kind := SyncCore.Counters.Kind.mention }, { peer := 6, thread := some 6, ",
            "kind := SyncCore.Counters.Kind.mention }] [{ peer := 6, thread := some 7, ",
            "kind := SyncCore.Counters.Kind.mention }, { peer := 7, thread := some 7, ",
            "kind := SyncCore.Counters.Kind.mention }] | SyncCore.Counters.CommitResult.more"
        ),
        concat!(
            "(SyncCore.Counters.CommitResult.done [{ peer := 5, thread := some 6, ",
            "kind := SyncCore.Counters.Kind.mention }] [{ peer := 6, thread := some 7, ",
            "kind := SyncCore.Counters.Kind.mention }]) | ",
            "(SyncCore.Counters.CommitResult.done [] []) | ",
            "(SyncCore.Counters.CommitResult.done [{ peer := 5, thread := some 6, ",
            "kind := SyncCore.Counters.Kind.mention }, { peer := 6, thread := some 6, ",
            "kind := SyncCore.Counters.Kind.mention }] [{ peer := 6, thread := some 7, ",
            "kind := SyncCore.Counters.Kind.mention }, { peer := 7, thread := some 7, ",
            "kind := SyncCore.Counters.Kind.mention }]) | ",
            "(SyncCore.Counters.CommitResult.more)"
        ),
        "done,more",
        concat!(
            "SyncCore.Counters.CommitResult.done [] [] | ",
            "SyncCore.Counters.CommitResult.done [] []"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn counters_input_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2Counters",
        &[
            "eq:Counters.Input:5:5",
            "repr:Counters.Input:5:5",
            "argument:Counters.Input:5:5",
            "match:Counters.Input:5:5",
            "default:Counters.Input:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6/7/8/9/10/11/12/13/14/15/16/17/18/19/20/21/22/23",
        concat!(
            "SyncCore.Counters.Input.visible [{ peer := 5, thread := some 6, ",
            "kind := SyncCore.Counters.Kind.mention }] | ",
            "SyncCore.Counters.Input.visible [] | ",
            "SyncCore.Counters.Input.visible [{ peer := 5, thread := some 6, ",
            "kind := SyncCore.Counters.Kind.mention }, { peer := 6, thread := some 6, ",
            "kind := SyncCore.Counters.Kind.mention }] | ",
            "SyncCore.Counters.Input.stats { peer := 5, thread := some 6, ",
            "kind := SyncCore.Counters.Kind.mention } true | ",
            "SyncCore.Counters.Input.stats { peer := 5, thread := some 6, ",
            "kind := SyncCore.Counters.Kind.mention } false | ",
            "SyncCore.Counters.Input.jump { peer := 5, thread := some 6, ",
            "kind := SyncCore.Counters.Kind.mention } 6 7 | ",
            "SyncCore.Counters.Input.readAll { peer := 5, thread := some 6, ",
            "kind := SyncCore.Counters.Kind.mention } 6 | ",
            "SyncCore.Counters.Input.answered { n := 5 } (SyncCore.Counters.Answer.answered 13) | ",
            "SyncCore.Counters.Input.committed { n := 5 } (SyncCore.Counters.CommitResult.done [{ peer := 6, ",
            "thread := some 7, kind := SyncCore.Counters.Kind.mention }] [{ peer := 7, ",
            "thread := some 8, kind := SyncCore.Counters.Kind.mention }]) | ",
            "SyncCore.Counters.Input.timerFired { n := 5 }"
        ),
        concat!(
            "(SyncCore.Counters.Input.visible [{ peer := 5, thread := some 6, ",
            "kind := SyncCore.Counters.Kind.mention }]) | ",
            "(SyncCore.Counters.Input.visible []) | ",
            "(SyncCore.Counters.Input.visible [{ peer := 5, thread := some 6, ",
            "kind := SyncCore.Counters.Kind.mention }, { peer := 6, thread := some 6, ",
            "kind := SyncCore.Counters.Kind.mention }]) | ",
            "(SyncCore.Counters.Input.stats { peer := 5, thread := some 6, ",
            "kind := SyncCore.Counters.Kind.mention } true) | ",
            "(SyncCore.Counters.Input.stats { peer := 5, thread := some 6, ",
            "kind := SyncCore.Counters.Kind.mention } false) | ",
            "(SyncCore.Counters.Input.jump { peer := 5, thread := some 6, ",
            "kind := SyncCore.Counters.Kind.mention } 6 7) | ",
            "(SyncCore.Counters.Input.readAll { peer := 5, thread := some 6, ",
            "kind := SyncCore.Counters.Kind.mention } 6) | ",
            "(SyncCore.Counters.Input.answered { n := 5 } (SyncCore.Counters.Answer.answered 13)) | ",
            "(SyncCore.Counters.Input.committed { n := 5 } (SyncCore.Counters.CommitResult.done [{ peer := 6, ",
            "thread := some 7, kind := SyncCore.Counters.Kind.mention }] [{ peer := 7, ",
            "thread := some 8, kind := SyncCore.Counters.Kind.mention }])) | ",
            "(SyncCore.Counters.Input.timerFired { n := 5 })"
        ),
        "visible,stats,jump,readAll,answered,committed,timerFired",
        "SyncCore.Counters.Input.visible [] | SyncCore.Counters.Input.visible []",
    ];
    assert_eq!(actual, expected);
}

#[test]
fn counters_effect_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2Counters",
        &[
            "eq:Counters.Effect:5:5",
            "repr:Counters.Effect:5:5",
            "argument:Counters.Effect:5:5",
            "match:Counters.Effect:5:5",
            "default:Counters.Effect:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6/7/8/9/10/11/12",
        concat!(
            "SyncCore.Counters.Effect.send { n := 5 } (SyncCore.Counters.Request.confirm [{ peer := 6, ",
            "thread := some 7, kind := SyncCore.Counters.Kind.mention }]) | ",
            "SyncCore.Counters.Effect.commit { n := 5 } (SyncCore.Counters.Plan.confirmed [{ peer := 6, ",
            "thread := some 7, kind := SyncCore.Counters.Kind.mention }] 14) | ",
            "SyncCore.Counters.Effect.startTimer { n := 5 } 6 | ",
            "SyncCore.Counters.Effect.cancel { n := 5 }"
        ),
        concat!(
            "(SyncCore.Counters.Effect.send { n := 5 } (SyncCore.Counters.Request.confirm [{ peer := 6, ",
            "thread := some 7, kind := SyncCore.Counters.Kind.mention }])) | ",
            "(SyncCore.Counters.Effect.commit { n := 5 } (SyncCore.Counters.Plan.confirmed [{ peer := 6, ",
            "thread := some 7, kind := SyncCore.Counters.Kind.mention }] 14)) | ",
            "(SyncCore.Counters.Effect.startTimer { n := 5 } 6) | ",
            "(SyncCore.Counters.Effect.cancel { n := 5 })"
        ),
        "send,commit,startTimer,cancel",
        concat!(
            "SyncCore.Counters.Effect.send { n := 0 } (SyncCore.Counters.Request.confirm []) | ",
            "SyncCore.Counters.Effect.send { n := 0 } (SyncCore.Counters.Request.confirm [])"
        ),
    ];
    assert_eq!(actual, expected);
}
