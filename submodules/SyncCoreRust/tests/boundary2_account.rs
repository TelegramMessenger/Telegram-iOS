mod common;

#[test]
fn account_request_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2Account",
        &[
            "eq:Account.Request:5:5",
            "repr:Account.Request:5:5",
            "argument:Account.Request:5:5",
            "match:Account.Request:5:5",
            "default:Account.Request:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6",
        concat!(
            "SyncCore.Account.Request.firstPage 5 6 | ",
            "SyncCore.Account.Request.getDifference { pts := 5, qts := 6, date := 7, ",
            "seq := 8 } (some 6) | SyncCore.Account.Request.getDifference { pts := 5, ",
            "qts := 6, date := 7, seq := 8 } none"
        ),
        concat!(
            "(SyncCore.Account.Request.firstPage 5 6) | ",
            "(SyncCore.Account.Request.getDifference { pts := 5, qts := 6, date := 7, ",
            "seq := 8 } (some 6)) | (SyncCore.Account.Request.getDifference { pts := 5, ",
            "qts := 6, date := 7, seq := 8 } none)"
        ),
        "firstPage,getDifference",
        "SyncCore.Account.Request.firstPage 0 0 | SyncCore.Account.Request.firstPage 0 0",
    ];
    assert_eq!(actual, expected);
}

#[test]
fn account_answer_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2Account",
        &[
            "eq:Account.Answer:5:5",
            "repr:Account.Answer:5:5",
            "argument:Account.Answer:5:5",
            "match:Account.Answer:5:5",
            "default:Account.Answer:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6/7/8/9/10/11/12/13/14/15/16/17/18/19/20/21/22/23/24/25/26/27/28",
        concat!(
            "SyncCore.Account.Answer.firstPage { pts := 5, qts := 6, date := 7, seq := 8 } | ",
            "SyncCore.Account.Answer.differenceEmpty 5 6 14 | ",
            "SyncCore.Account.Answer.difference #[{ key := { peer := SyncCore.PeerId.user { id := 5 }, ",
            "id := 6 }, date := 6, editDate := some 7, ",
            "content := 15 }] #[{ span := some { last := 6, count := 7 }, ",
            "kind := SyncCore.UpdateKind.webPage, content := 15 }] { pts := 7, qts := 8, ",
            "date := 9, seq := 10 } 15 | ",
            "SyncCore.Account.Answer.difference #[] #[] { pts := 7, qts := 8, date := 9, ",
            "seq := 10 } 15 | ",
            "SyncCore.Account.Answer.difference #[{ key := { peer := SyncCore.PeerId.user { id := 5 }, ",
            "id := 6 }, date := 6, editDate := some 7, content := 15 }, ",
            "{ key := { peer := SyncCore.PeerId.user { id := 6 }, id := 6 }, date := 6, ",
            "editDate := some 7, content := 15 }] #[{ span := some { last := 6, ",
            "count := 7 }, kind := SyncCore.UpdateKind.webPage, content := 15 }, ",
            "{ span := none, kind := SyncCore.UpdateKind.webPage, ",
            "content := 15 }] { pts := 7, qts := 8, date := 9, seq := 10 } 15 | ",
            "SyncCore.Account.Answer.differenceSlice #[{ key := { peer := SyncCore.PeerId.user { id := 5 }, ",
            "id := 6 }, date := 6, editDate := some 7, ",
            "content := 15 }] #[{ span := some { last := 6, count := 7 }, ",
            "kind := SyncCore.UpdateKind.webPage, content := 15 }] { pts := 7, qts := 8, ",
            "date := 9, seq := 10 } 15 | ",
            "SyncCore.Account.Answer.differenceSlice #[] #[] { pts := 7, qts := 8, ",
            "date := 9, seq := 10 } 15 | ",
            "SyncCore.Account.Answer.differenceSlice #[{ key := { peer := SyncCore.PeerId.user { id := 5 }, ",
            "id := 6 }, date := 6, editDate := some 7, content := 15 }, ",
            "{ key := { peer := SyncCore.PeerId.user { id := 6 }, id := 6 }, date := 6, ",
            "editDate := some 7, content := 15 }] #[{ span := some { last := 6, ",
            "count := 7 }, kind := SyncCore.UpdateKind.webPage, content := 15 }, ",
            "{ span := none, kind := SyncCore.UpdateKind.webPage, ",
            "content := 15 }] { pts := 7, qts := 8, date := 9, seq := 10 } 15 | ",
            "SyncCore.Account.Answer.differenceTooLong 5 | ",
            "SyncCore.Account.Answer.failed (SyncCore.RequestError.floodWait 5)"
        ),
        concat!(
            "(SyncCore.Account.Answer.firstPage { pts := 5, qts := 6, date := 7, ",
            "seq := 8 }) | (SyncCore.Account.Answer.differenceEmpty 5 6 14) | ",
            "(SyncCore.Account.Answer.difference #[{ key := { peer := SyncCore.PeerId.user { id := 5 }, ",
            "id := 6 }, date := 6, editDate := some 7, ",
            "content := 15 }] #[{ span := some { last := 6, count := 7 }, ",
            "kind := SyncCore.UpdateKind.webPage, content := 15 }] { pts := 7, qts := 8, ",
            "date := 9, seq := 10 } 15) | ",
            "(SyncCore.Account.Answer.difference #[] #[] { pts := 7, qts := 8, date := 9, ",
            "seq := 10 } 15) | ",
            "(SyncCore.Account.Answer.difference #[{ key := { peer := SyncCore.PeerId.user { id := 5 }, ",
            "id := 6 }, date := 6, editDate := some 7, content := 15 }, ",
            "{ key := { peer := SyncCore.PeerId.user { id := 6 }, id := 6 }, date := 6, ",
            "editDate := some 7, content := 15 }] #[{ span := some { last := 6, ",
            "count := 7 }, kind := SyncCore.UpdateKind.webPage, content := 15 }, ",
            "{ span := none, kind := SyncCore.UpdateKind.webPage, ",
            "content := 15 }] { pts := 7, qts := 8, date := 9, seq := 10 } 15) | ",
            "(SyncCore.Account.Answer.differenceSlice #[{ key := { peer := SyncCore.PeerId.user { id := 5 }, ",
            "id := 6 }, date := 6, editDate := some 7, ",
            "content := 15 }] #[{ span := some { last := 6, count := 7 }, ",
            "kind := SyncCore.UpdateKind.webPage, content := 15 }] { pts := 7, qts := 8, ",
            "date := 9, seq := 10 } 15) | ",
            "(SyncCore.Account.Answer.differenceSlice #[] #[] { pts := 7, qts := 8, ",
            "date := 9, seq := 10 } 15) | ",
            "(SyncCore.Account.Answer.differenceSlice #[{ key := { peer := SyncCore.PeerId.user { id := 5 }, ",
            "id := 6 }, date := 6, editDate := some 7, content := 15 }, ",
            "{ key := { peer := SyncCore.PeerId.user { id := 6 }, id := 6 }, date := 6, ",
            "editDate := some 7, content := 15 }] #[{ span := some { last := 6, ",
            "count := 7 }, kind := SyncCore.UpdateKind.webPage, content := 15 }, ",
            "{ span := none, kind := SyncCore.UpdateKind.webPage, ",
            "content := 15 }] { pts := 7, qts := 8, date := 9, seq := 10 } 15) | ",
            "(SyncCore.Account.Answer.differenceTooLong 5) | ",
            "(SyncCore.Account.Answer.failed (SyncCore.RequestError.floodWait 5))"
        ),
        "firstPage,differenceEmpty,difference,differenceSlice,differenceTooLong,failed",
        concat!(
            "SyncCore.Account.Answer.firstPage { pts := 0, qts := 0, date := 0, seq := 0 } | ",
            "SyncCore.Account.Answer.firstPage { pts := 0, qts := 0, date := 0, seq := 0 }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn account_plan_origin_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2Account",
        &[
            "eq:Account.PlanOrigin:5:5",
            "repr:Account.PlanOrigin:5:5",
            "argument:Account.PlanOrigin:5:5",
            "match:Account.PlanOrigin:5:5",
            "default:Account.PlanOrigin:5:5",
        ],
    );
    let expected = [
        "0/1",
        "SyncCore.Account.PlanOrigin.batch | SyncCore.Account.PlanOrigin.difference",
        "(SyncCore.Account.PlanOrigin.batch) | (SyncCore.Account.PlanOrigin.difference)",
        "batch,difference",
        "SyncCore.Account.PlanOrigin.batch | SyncCore.Account.PlanOrigin.batch",
    ];
    assert_eq!(actual, expected);
}

#[test]
fn account_write_plan_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2Account",
        &[
            "eq:Account.WritePlan:5:5",
            "repr:Account.WritePlan:5:5",
            "argument:Account.WritePlan:5:5",
            "default:Account.WritePlan:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6/7/8/9/10/11/12/13/14/15/16/17/18/19",
        concat!(
            "{ origin := SyncCore.Account.PlanOrigin.batch, ",
            "guard := SyncCore.StateGuard.state { pts := 6, qts := 7, date := 8, seq := 9 }, ",
            "sources := #[14], merges := #[15], ",
            "messages := #[{ key := { peer := SyncCore.PeerId.user { id := 9 }, id := 10 }, ",
            "date := 10, editDate := some 11, content := 19 }], ",
            "updates := #[{ span := some { last := 10, count := 11 }, ",
            "kind := SyncCore.UpdateKind.webPage, content := 19 }], updatesDate := some 11, ",
            "state := some { pts := 12, qts := 13, date := 14, seq := 15 } } | ",
            "{ origin := SyncCore.Account.PlanOrigin.batch, ",
            "guard := SyncCore.StateGuard.state { pts := 6, qts := 7, date := 8, seq := 9 }, ",
            "sources := #[], merges := #[], messages := #[], updates := #[], ",
            "updatesDate := none, state := none } | ",
            "{ origin := SyncCore.Account.PlanOrigin.batch, ",
            "guard := SyncCore.StateGuard.state { pts := 6, qts := 7, date := 8, seq := 9 }, ",
            "sources := #[14, 15], merges := #[15, 16], ",
            "messages := #[{ key := { peer := SyncCore.PeerId.user { id := 9 }, id := 10 }, ",
            "date := 10, editDate := some 11, content := 19 }, ",
            "{ key := { peer := SyncCore.PeerId.user { id := 10 }, id := 10 }, date := 10, ",
            "editDate := some 11, content := 19 }], ",
            "updates := #[{ span := some { last := 10, count := 11 }, ",
            "kind := SyncCore.UpdateKind.webPage, content := 19 }, { span := none, ",
            "kind := SyncCore.UpdateKind.webPage, content := 19 }], updatesDate := some 11, ",
            "state := some { pts := 12, qts := 13, date := 14, seq := 15 } }"
        ),
        concat!(
            "{ origin := SyncCore.Account.PlanOrigin.batch, ",
            "guard := SyncCore.StateGuard.state { pts := 6, qts := 7, date := 8, seq := 9 }, ",
            "sources := #[14], merges := #[15], ",
            "messages := #[{ key := { peer := SyncCore.PeerId.user { id := 9 }, id := 10 }, ",
            "date := 10, editDate := some 11, content := 19 }], ",
            "updates := #[{ span := some { last := 10, count := 11 }, ",
            "kind := SyncCore.UpdateKind.webPage, content := 19 }], updatesDate := some 11, ",
            "state := some { pts := 12, qts := 13, date := 14, seq := 15 } } | ",
            "{ origin := SyncCore.Account.PlanOrigin.batch, ",
            "guard := SyncCore.StateGuard.state { pts := 6, qts := 7, date := 8, seq := 9 }, ",
            "sources := #[], merges := #[], messages := #[], updates := #[], ",
            "updatesDate := none, state := none } | ",
            "{ origin := SyncCore.Account.PlanOrigin.batch, ",
            "guard := SyncCore.StateGuard.state { pts := 6, qts := 7, date := 8, seq := 9 }, ",
            "sources := #[14, 15], merges := #[15, 16], ",
            "messages := #[{ key := { peer := SyncCore.PeerId.user { id := 9 }, id := 10 }, ",
            "date := 10, editDate := some 11, content := 19 }, ",
            "{ key := { peer := SyncCore.PeerId.user { id := 10 }, id := 10 }, date := 10, ",
            "editDate := some 11, content := 19 }], ",
            "updates := #[{ span := some { last := 10, count := 11 }, ",
            "kind := SyncCore.UpdateKind.webPage, content := 19 }, { span := none, ",
            "kind := SyncCore.UpdateKind.webPage, content := 19 }], updatesDate := some 11, ",
            "state := some { pts := 12, qts := 13, date := 14, seq := 15 } }"
        ),
        concat!(
            "{ origin := SyncCore.Account.PlanOrigin.batch, ",
            "guard := SyncCore.StateGuard.unguarded, sources := #[], merges := #[], ",
            "messages := #[], updates := #[], updatesDate := none, state := none } | ",
            "{ origin := SyncCore.Account.PlanOrigin.batch, ",
            "guard := SyncCore.StateGuard.unguarded, sources := #[], merges := #[], ",
            "messages := #[], updates := #[], updatesDate := none, state := none }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn account_commit_result_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2Account",
        &[
            "eq:Account.CommitResult:5:5",
            "repr:Account.CommitResult:5:5",
            "argument:Account.CommitResult:5:5",
            "match:Account.CommitResult:5:5",
            "default:Account.CommitResult:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6/7",
        concat!(
            "SyncCore.Account.CommitResult.applied (some 12) true | ",
            "SyncCore.Account.CommitResult.applied none false | ",
            "SyncCore.Account.CommitResult.rejected (some { pts := 5, qts := 6, date := 7, ",
            "seq := 8 }) | SyncCore.Account.CommitResult.rejected none | ",
            "SyncCore.Account.CommitResult.discarded"
        ),
        concat!(
            "(SyncCore.Account.CommitResult.applied (some 12) true) | ",
            "(SyncCore.Account.CommitResult.applied none false) | ",
            "(SyncCore.Account.CommitResult.rejected (some { pts := 5, qts := 6, date := 7, ",
            "seq := 8 })) | (SyncCore.Account.CommitResult.rejected none) | ",
            "(SyncCore.Account.CommitResult.discarded)"
        ),
        "applied,rejected,discarded",
        concat!(
            "SyncCore.Account.CommitResult.applied none false | ",
            "SyncCore.Account.CommitResult.applied none false"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn account_poll_inputs_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2Account",
        &[
            "eq:Account.PollInputs:5:5",
            "repr:Account.PollInputs:5:5",
            "argument:Account.PollInputs:5:5",
            "default:Account.PollInputs:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4",
        concat!(
            "{ stored := some { pts := 5, qts := 6, date := 7, seq := 8 }, ",
            "ptsTotalLimit := some 6 } | { stored := none, ptsTotalLimit := none }"
        ),
        concat!(
            "{ stored := some { pts := 5, qts := 6, date := 7, seq := 8 }, ",
            "ptsTotalLimit := some 6 } | { stored := none, ptsTotalLimit := none }"
        ),
        concat!(
            "{ stored := none, ptsTotalLimit := none } | { stored := none, ",
            "ptsTotalLimit := none }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn account_input_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2Account",
        &[
            "eq:Account.Input:5:5",
            "repr:Account.Input:5:5",
            "argument:Account.Input:5:5",
            "match:Account.Input:5:5",
            "default:Account.Input:5:5",
        ],
    );
    let expected = [
        concat!(
            "0/1/2/3/4/5/6/7/8/9/10/11/12/13/14/15/16/17/18/19/20/21/22/23/24/25/26/27/28/29/",
            "30/31/32/33/34/35/36/37/38/39/40/41/42/43/44/45/46/47"
        ),
        concat!(
            "SyncCore.Account.Input.launched | ",
            "SyncCore.Account.Input.storeChanged (some { pts := 5, qts := 6, date := 7, ",
            "seq := 8 }) | SyncCore.Account.Input.storeChanged none | ",
            "SyncCore.Account.Input.pushed #[SyncCore.UpdateGroup.withPts #[{ span := some { last := 5, ",
            "count := 6 }, kind := SyncCore.UpdateKind.webPage, content := 14 }] 13] 13 | ",
            "SyncCore.Account.Input.pushed #[] 13 | ",
            "SyncCore.Account.Input.pushed #[SyncCore.UpdateGroup.withPts #[{ span := some { last := 5, ",
            "count := 6 }, kind := SyncCore.UpdateKind.webPage, content := 14 }] 13, ",
            "SyncCore.UpdateGroup.withPts #[] 13] 13 | ",
            "SyncCore.Account.Input.pollInputs { n := 5 } { stored := some { pts := 6, ",
            "qts := 7, date := 8, seq := 9 }, ptsTotalLimit := some 7 } | ",
            "SyncCore.Account.Input.answered { n := 5 } (SyncCore.Account.Answer.firstPage { pts := 6, ",
            "qts := 7, date := 8, seq := 9 }) | ",
            "SyncCore.Account.Input.committed { n := 5 } (SyncCore.Account.CommitResult.applied (some 13) true) | ",
            "SyncCore.Account.Input.timerFired { n := 5 } | ",
            "SyncCore.Account.Input.resetDone { n := 5 } (some { pts := 6, qts := 7, ",
            "date := 8, seq := 9 }) | SyncCore.Account.Input.resetDone { n := 5 } none | ",
            "SyncCore.Account.Input.dispatched { n := 5 } (some 13) | ",
            "SyncCore.Account.Input.dispatched { n := 5 } none | ",
            "SyncCore.Account.Input.chainEnded { n := 5 } true | ",
            "SyncCore.Account.Input.chainEnded { n := 5 } false | ",
            "SyncCore.Account.Input.channelResetsEnded (some 12) | ",
            "SyncCore.Account.Input.channelResetsEnded none | ",
            "SyncCore.Account.Input.customAdded 5 | ",
            "SyncCore.Account.Input.customDone { n := 5 } | ",
            "SyncCore.Account.Input.barrierAdded 5 | ",
            "SyncCore.Account.Input.barrierRemoved 5 | ",
            "SyncCore.Account.Input.probed { n := 5 } | ",
            "SyncCore.Account.Input.prebuiltAdded 12"
        ),
        concat!(
            "(SyncCore.Account.Input.launched) | ",
            "(SyncCore.Account.Input.storeChanged (some { pts := 5, qts := 6, date := 7, ",
            "seq := 8 })) | (SyncCore.Account.Input.storeChanged none) | ",
            "(SyncCore.Account.Input.pushed #[SyncCore.UpdateGroup.withPts #[{ span := some { last := 5, ",
            "count := 6 }, kind := SyncCore.UpdateKind.webPage, content := 14 }] 13] 13) | ",
            "(SyncCore.Account.Input.pushed #[] 13) | ",
            "(SyncCore.Account.Input.pushed #[SyncCore.UpdateGroup.withPts #[{ span := some { last := 5, ",
            "count := 6 }, kind := SyncCore.UpdateKind.webPage, content := 14 }] 13, ",
            "SyncCore.UpdateGroup.withPts #[] 13] 13) | ",
            "(SyncCore.Account.Input.pollInputs { n := 5 } { stored := some { pts := 6, ",
            "qts := 7, date := 8, seq := 9 }, ptsTotalLimit := some 7 }) | ",
            "(SyncCore.Account.Input.answered { n := 5 } (SyncCore.Account.Answer.firstPage { pts := 6, ",
            "qts := 7, date := 8, seq := 9 })) | ",
            "(SyncCore.Account.Input.committed { n := 5 } (SyncCore.Account.CommitResult.applied (some 13) true)) | ",
            "(SyncCore.Account.Input.timerFired { n := 5 }) | ",
            "(SyncCore.Account.Input.resetDone { n := 5 } (some { pts := 6, qts := 7, ",
            "date := 8, seq := 9 })) | (SyncCore.Account.Input.resetDone { n := 5 } none) | ",
            "(SyncCore.Account.Input.dispatched { n := 5 } (some 13)) | ",
            "(SyncCore.Account.Input.dispatched { n := 5 } none) | ",
            "(SyncCore.Account.Input.chainEnded { n := 5 } true) | ",
            "(SyncCore.Account.Input.chainEnded { n := 5 } false) | ",
            "(SyncCore.Account.Input.channelResetsEnded (some 12)) | ",
            "(SyncCore.Account.Input.channelResetsEnded none) | ",
            "(SyncCore.Account.Input.customAdded 5) | ",
            "(SyncCore.Account.Input.customDone { n := 5 }) | ",
            "(SyncCore.Account.Input.barrierAdded 5) | ",
            "(SyncCore.Account.Input.barrierRemoved 5) | ",
            "(SyncCore.Account.Input.probed { n := 5 }) | ",
            "(SyncCore.Account.Input.prebuiltAdded 12)"
        ),
        concat!(
            "launched,storeChanged,pushed,pollInputs,answered,committed,timerFired,resetDone,",
            "dispatched,chainEnded,channelResetsEnded,customAdded,customDone,barrierAdded,",
            "barrierRemoved,probed,prebuiltAdded"
        ),
        "SyncCore.Account.Input.launched | SyncCore.Account.Input.launched",
    ];
    assert_eq!(actual, expected);
}

#[test]
fn account_effect_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2Account",
        &[
            "eq:Account.Effect:5:5",
            "repr:Account.Effect:5:5",
            "argument:Account.Effect:5:5",
            "match:Account.Effect:5:5",
            "default:Account.Effect:5:5",
        ],
    );
    let expected = [
        concat!(
            "0/1/2/3/4/5/6/7/8/9/10/11/12/13/14/15/16/17/18/19/20/21/22/23/24/25/26/27/28/29/",
            "30/31/32/33/34/35/36/37/38/39/40/41/42/43/44/45/46/47/48"
        ),
        concat!(
            "SyncCore.Account.Effect.readPollInputs { n := 5 } | ",
            "SyncCore.Account.Effect.send { n := 5 } (SyncCore.Account.Request.firstPage 6 7) | ",
            "SyncCore.Account.Effect.commit { n := 5 } { origin := SyncCore.Account.PlanOrigin.batch, ",
            "guard := SyncCore.StateGuard.unguarded, sources := #[15], merges := #[16], ",
            "messages := #[{ key := { peer := SyncCore.PeerId.user { id := 10 }, id := 11 }, ",
            "date := 11, editDate := some 12, content := 20 }], ",
            "updates := #[{ span := some { last := 11, count := 12 }, ",
            "kind := SyncCore.UpdateKind.webPage, content := 20 }], updatesDate := some 12, ",
            "state := some { pts := 13, qts := 14, date := 15, seq := 16 } } | ",
            "SyncCore.Account.Effect.replayPrebuilt { n := 5 } 13 | ",
            "SyncCore.Account.Effect.startTimer { n := 5 } 6 | ",
            "SyncCore.Account.Effect.waitBeforeReset { n := 5 } 6 | ",
            "SyncCore.Account.Effect.resetAccount { n := 5 } 6 | ",
            "SyncCore.Account.Effect.firstLaunchCommit { n := 5 } { n := 6 } { pts := 7, ",
            "qts := 8, date := 9, seq := 10 } | ",
            "SyncCore.Account.Effect.dispatch { n := 5 } #[13] | ",
            "SyncCore.Account.Effect.dispatch { n := 5 } #[] | ",
            "SyncCore.Account.Effect.dispatch { n := 5 } #[13, 14] | ",
            "SyncCore.Account.Effect.endChain { n := 5 } #[13] | ",
            "SyncCore.Account.Effect.endChain { n := 5 } #[] | ",
            "SyncCore.Account.Effect.endChain { n := 5 } #[13, 14] | ",
            "SyncCore.Account.Effect.runCustom { n := 5 } 6 | ",
            "SyncCore.Account.Effect.probe { n := 5 } | ",
            "SyncCore.Account.Effect.barrierPassed #[5] #[13] | ",
            "SyncCore.Account.Effect.barrierPassed #[] #[] | ",
            "SyncCore.Account.Effect.barrierPassed #[5, 6] #[13, 14] | ",
            "SyncCore.Account.Effect.status (SyncCore.SyncStatus.catchingUp)"
        ),
        concat!(
            "(SyncCore.Account.Effect.readPollInputs { n := 5 }) | ",
            "(SyncCore.Account.Effect.send { n := 5 } (SyncCore.Account.Request.firstPage 6 7)) | ",
            "(SyncCore.Account.Effect.commit { n := 5 } { origin := SyncCore.Account.PlanOrigin.batch, ",
            "guard := SyncCore.StateGuard.unguarded, sources := #[15], merges := #[16], ",
            "messages := #[{ key := { peer := SyncCore.PeerId.user { id := 10 }, id := 11 }, ",
            "date := 11, editDate := some 12, content := 20 }], ",
            "updates := #[{ span := some { last := 11, count := 12 }, ",
            "kind := SyncCore.UpdateKind.webPage, content := 20 }], updatesDate := some 12, ",
            "state := some { pts := 13, qts := 14, date := 15, seq := 16 } }) | ",
            "(SyncCore.Account.Effect.replayPrebuilt { n := 5 } 13) | ",
            "(SyncCore.Account.Effect.startTimer { n := 5 } 6) | ",
            "(SyncCore.Account.Effect.waitBeforeReset { n := 5 } 6) | ",
            "(SyncCore.Account.Effect.resetAccount { n := 5 } 6) | ",
            "(SyncCore.Account.Effect.firstLaunchCommit { n := 5 } { n := 6 } { pts := 7, ",
            "qts := 8, date := 9, seq := 10 }) | ",
            "(SyncCore.Account.Effect.dispatch { n := 5 } #[13]) | ",
            "(SyncCore.Account.Effect.dispatch { n := 5 } #[]) | ",
            "(SyncCore.Account.Effect.dispatch { n := 5 } #[13, 14]) | ",
            "(SyncCore.Account.Effect.endChain { n := 5 } #[13]) | ",
            "(SyncCore.Account.Effect.endChain { n := 5 } #[]) | ",
            "(SyncCore.Account.Effect.endChain { n := 5 } #[13, 14]) | ",
            "(SyncCore.Account.Effect.runCustom { n := 5 } 6) | ",
            "(SyncCore.Account.Effect.probe { n := 5 }) | ",
            "(SyncCore.Account.Effect.barrierPassed #[5] #[13]) | ",
            "(SyncCore.Account.Effect.barrierPassed #[] #[]) | ",
            "(SyncCore.Account.Effect.barrierPassed #[5, 6] #[13, 14]) | ",
            "(SyncCore.Account.Effect.status (SyncCore.SyncStatus.catchingUp))"
        ),
        concat!(
            "readPollInputs,send,commit,replayPrebuilt,startTimer,waitBeforeReset,",
            "resetAccount,firstLaunchCommit,dispatch,endChain,runCustom,probe,barrierPassed,",
            "status"
        ),
        concat!(
            "SyncCore.Account.Effect.readPollInputs { n := 0 } | ",
            "SyncCore.Account.Effect.readPollInputs { n := 0 }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn account_policy_kind_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2Account",
        &[
            "eq:Account.PolicyKind:5:5",
            "repr:Account.PolicyKind:5:5",
            "argument:Account.PolicyKind:5:5",
            "match:Account.PolicyKind:5:5",
            "default:Account.PolicyKind:5:5",
        ],
    );
    let expected = [
        "0/1",
        concat!(
            "SyncCore.Account.PolicyKind.mainApp | ",
            "SyncCore.Account.PolicyKind.notificationExtension"
        ),
        concat!(
            "(SyncCore.Account.PolicyKind.mainApp) | ",
            "(SyncCore.Account.PolicyKind.notificationExtension)"
        ),
        "mainApp,notificationExtension",
        "SyncCore.Account.PolicyKind.mainApp | SyncCore.Account.PolicyKind.mainApp",
    ];
    assert_eq!(actual, expected);
}

#[test]
fn account_policy_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2Account",
        &[
            "eq:Account.Policy:5:5",
            "repr:Account.Policy:5:5",
            "argument:Account.Policy:5:5",
            "default:Account.Policy:5:5",
        ],
    );
    let expected = [
        "0/1/2",
        "{ gapWaitMillis := 5, kind := SyncCore.Account.PolicyKind.mainApp }",
        "{ gapWaitMillis := 5, kind := SyncCore.Account.PolicyKind.mainApp }",
        concat!(
            "{ gapWaitMillis := 2000, kind := SyncCore.Account.PolicyKind.mainApp } | ",
            "{ gapWaitMillis := 2000, kind := SyncCore.Account.PolicyKind.mainApp }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn every_awaited_effect_names_its_own_token_and_reports_name_none() {
    let actual = common::run("Boundary2Account", &["tokens:5"]);
    let expected = ["6 7 8 9 10 11 12 13 14 15 16 17 - -"];
    assert_eq!(actual, expected);
}
