mod common;

#[test]
fn channels_channel_state_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2Channels",
        &[
            "eq:Channels.ChannelState:5:5",
            "repr:Channels.ChannelState:5:5",
            "argument:Channels.ChannelState:5:5",
            "default:Channels.ChannelState:5:5",
        ],
    );
    let expected = [
        "0/1/2/3",
        "{ pts := 5, invalidated := some 6 } | { pts := 5, invalidated := none }",
        "{ pts := 5, invalidated := some 6 } | { pts := 5, invalidated := none }",
        "{ pts := 0, invalidated := none } | { pts := 0, invalidated := none }",
    ];
    assert_eq!(actual, expected);
}

#[test]
fn channels_request_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2Channels",
        &[
            "eq:Channels.Request:5:5",
            "repr:Channels.Request:5:5",
            "argument:Channels.Request:5:5",
            "match:Channels.Request:5:5",
            "default:Channels.Request:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5",
        concat!(
            "SyncCore.Channels.Request.difference { id := 5 } 6 7 | ",
            "SyncCore.Channels.Request.dialog { id := 5 }"
        ),
        concat!(
            "(SyncCore.Channels.Request.difference { id := 5 } 6 7) | ",
            "(SyncCore.Channels.Request.dialog { id := 5 })"
        ),
        "difference,dialog",
        concat!(
            "SyncCore.Channels.Request.difference { id := 0 } 0 0 | ",
            "SyncCore.Channels.Request.difference { id := 0 } 0 0"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn channels_answer_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2Channels",
        &[
            "eq:Channels.Answer:5:5",
            "repr:Channels.Answer:5:5",
            "argument:Channels.Answer:5:5",
            "match:Channels.Answer:5:5",
            "default:Channels.Answer:5:5",
        ],
    );
    let expected = [
        concat!(
            "0/1/2/3/4/5/6/7/8/9/10/11/12/13/14/15/16/17/18/19/20/21/22/23/24/25/26/27/28/29/",
            "30/31/32/33/34/35"
        ),
        concat!(
            "SyncCore.Channels.Answer.difference 5 true (some 7) #[{ key := { peer := SyncCore.PeerId.user { id := 8 }, ",
            "id := 9 }, date := 9, editDate := some 10, ",
            "content := 18 }] #[{ span := some { last := 9, count := 10 }, ",
            "kind := SyncCore.UpdateKind.webPage, content := 18 }] 17 | ",
            "SyncCore.Channels.Answer.difference 5 false none #[] #[] 17 | ",
            "SyncCore.Channels.Answer.difference 5 true (some 7) #[{ key := { peer := SyncCore.PeerId.user { id := 8 }, ",
            "id := 9 }, date := 9, editDate := some 10, content := 18 }, ",
            "{ key := { peer := SyncCore.PeerId.user { id := 9 }, id := 9 }, date := 9, ",
            "editDate := some 10, content := 18 }] #[{ span := some { last := 9, ",
            "count := 10 }, kind := SyncCore.UpdateKind.webPage, content := 18 }, ",
            "{ span := none, kind := SyncCore.UpdateKind.webPage, content := 18 }] 17 | ",
            "SyncCore.Channels.Answer.tooLong (some 5) (some 6) (some 7) #[{ key := { peer := SyncCore.PeerId.user { id := 8 }, ",
            "id := 9 }, date := 9, editDate := some 10, content := 18 }] 16 | ",
            "SyncCore.Channels.Answer.tooLong none none none #[] 16 | ",
            "SyncCore.Channels.Answer.tooLong (some 5) (some 6) (some 7) #[{ key := { peer := SyncCore.PeerId.user { id := 8 }, ",
            "id := 9 }, date := 9, editDate := some 10, content := 18 }, ",
            "{ key := { peer := SyncCore.PeerId.user { id := 9 }, id := 9 }, date := 9, ",
            "editDate := some 10, content := 18 }] 16 | ",
            "SyncCore.Channels.Answer.dialog (some 5) (some 6) #[{ key := { peer := SyncCore.PeerId.user { id := 7 }, ",
            "id := 8 }, date := 8, editDate := some 9, content := 17 }] 15 | ",
            "SyncCore.Channels.Answer.dialog none none #[] 15 | ",
            "SyncCore.Channels.Answer.dialog (some 5) (some 6) #[{ key := { peer := SyncCore.PeerId.user { id := 7 }, ",
            "id := 8 }, date := 8, editDate := some 9, content := 17 }, ",
            "{ key := { peer := SyncCore.PeerId.user { id := 8 }, id := 8 }, date := 8, ",
            "editDate := some 9, content := 17 }] 15 | ",
            "SyncCore.Channels.Answer.unavailable | ",
            "SyncCore.Channels.Answer.failed (SyncCore.RequestError.floodWait 5)"
        ),
        concat!(
            "(SyncCore.Channels.Answer.difference 5 true (some 7) #[{ key := { peer := SyncCore.PeerId.user { id := 8 }, ",
            "id := 9 }, date := 9, editDate := some 10, ",
            "content := 18 }] #[{ span := some { last := 9, count := 10 }, ",
            "kind := SyncCore.UpdateKind.webPage, content := 18 }] 17) | ",
            "(SyncCore.Channels.Answer.difference 5 false none #[] #[] 17) | ",
            "(SyncCore.Channels.Answer.difference 5 true (some 7) #[{ key := { peer := SyncCore.PeerId.user { id := 8 }, ",
            "id := 9 }, date := 9, editDate := some 10, content := 18 }, ",
            "{ key := { peer := SyncCore.PeerId.user { id := 9 }, id := 9 }, date := 9, ",
            "editDate := some 10, content := 18 }] #[{ span := some { last := 9, ",
            "count := 10 }, kind := SyncCore.UpdateKind.webPage, content := 18 }, ",
            "{ span := none, kind := SyncCore.UpdateKind.webPage, content := 18 }] 17) | ",
            "(SyncCore.Channels.Answer.tooLong (some 5) (some 6) (some 7) #[{ key := { peer := SyncCore.PeerId.user { id := 8 }, ",
            "id := 9 }, date := 9, editDate := some 10, content := 18 }] 16) | ",
            "(SyncCore.Channels.Answer.tooLong none none none #[] 16) | ",
            "(SyncCore.Channels.Answer.tooLong (some 5) (some 6) (some 7) #[{ key := { peer := SyncCore.PeerId.user { id := 8 }, ",
            "id := 9 }, date := 9, editDate := some 10, content := 18 }, ",
            "{ key := { peer := SyncCore.PeerId.user { id := 9 }, id := 9 }, date := 9, ",
            "editDate := some 10, content := 18 }] 16) | ",
            "(SyncCore.Channels.Answer.dialog (some 5) (some 6) #[{ key := { peer := SyncCore.PeerId.user { id := 7 }, ",
            "id := 8 }, date := 8, editDate := some 9, content := 17 }] 15) | ",
            "(SyncCore.Channels.Answer.dialog none none #[] 15) | ",
            "(SyncCore.Channels.Answer.dialog (some 5) (some 6) #[{ key := { peer := SyncCore.PeerId.user { id := 7 }, ",
            "id := 8 }, date := 8, editDate := some 9, content := 17 }, ",
            "{ key := { peer := SyncCore.PeerId.user { id := 8 }, id := 8 }, date := 8, ",
            "editDate := some 9, content := 17 }] 15) | ",
            "(SyncCore.Channels.Answer.unavailable) | ",
            "(SyncCore.Channels.Answer.failed (SyncCore.RequestError.floodWait 5))"
        ),
        "difference,tooLong,dialog,unavailable,failed",
        "SyncCore.Channels.Answer.unavailable | SyncCore.Channels.Answer.unavailable",
    ];
    assert_eq!(actual, expected);
}

#[test]
fn channels_plan_origin_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2Channels",
        &[
            "eq:Channels.PlanOrigin:5:5",
            "repr:Channels.PlanOrigin:5:5",
            "argument:Channels.PlanOrigin:5:5",
            "match:Channels.PlanOrigin:5:5",
            "default:Channels.PlanOrigin:5:5",
        ],
    );
    let expected = [
        "0/1/2/3",
        concat!(
            "SyncCore.Channels.PlanOrigin.push | SyncCore.Channels.PlanOrigin.difference | ",
            "SyncCore.Channels.PlanOrigin.tooLong | SyncCore.Channels.PlanOrigin.reset"
        ),
        concat!(
            "(SyncCore.Channels.PlanOrigin.push) | ",
            "(SyncCore.Channels.PlanOrigin.difference) | ",
            "(SyncCore.Channels.PlanOrigin.tooLong) | (SyncCore.Channels.PlanOrigin.reset)"
        ),
        "push,difference,tooLong,reset",
        "SyncCore.Channels.PlanOrigin.push | SyncCore.Channels.PlanOrigin.push",
    ];
    assert_eq!(actual, expected);
}

#[test]
fn channels_write_plan_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2Channels",
        &[
            "eq:Channels.WritePlan:5:5",
            "repr:Channels.WritePlan:5:5",
            "argument:Channels.WritePlan:5:5",
            "default:Channels.WritePlan:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6/7/8/9/10/11/12/13/14/15/16",
        concat!(
            "{ origin := SyncCore.Channels.PlanOrigin.push, channel := { id := 6 }, ",
            "guard := some { pts := 7, invalidated := some 8 }, sources := #[15], ",
            "messages := #[{ key := { peer := SyncCore.PeerId.user { id := 9 }, id := 10 }, ",
            "date := 10, editDate := some 11, content := 19 }], ",
            "updates := #[{ span := some { last := 10, count := 11 }, ",
            "kind := SyncCore.UpdateKind.webPage, content := 19 }], hole := some (some 11), ",
            "state := { pts := 12, invalidated := some 13 } } | ",
            "{ origin := SyncCore.Channels.PlanOrigin.push, channel := { id := 6 }, ",
            "guard := none, sources := #[], messages := #[], updates := #[], hole := none, ",
            "state := { pts := 12, invalidated := some 13 } } | ",
            "{ origin := SyncCore.Channels.PlanOrigin.push, channel := { id := 6 }, ",
            "guard := some { pts := 7, invalidated := some 8 }, sources := #[15, 16], ",
            "messages := #[{ key := { peer := SyncCore.PeerId.user { id := 9 }, id := 10 }, ",
            "date := 10, editDate := some 11, content := 19 }, ",
            "{ key := { peer := SyncCore.PeerId.user { id := 10 }, id := 10 }, date := 10, ",
            "editDate := some 11, content := 19 }], ",
            "updates := #[{ span := some { last := 10, count := 11 }, ",
            "kind := SyncCore.UpdateKind.webPage, content := 19 }, { span := none, ",
            "kind := SyncCore.UpdateKind.webPage, content := 19 }], hole := some (some 11), ",
            "state := { pts := 12, invalidated := some 13 } }"
        ),
        concat!(
            "{ origin := SyncCore.Channels.PlanOrigin.push, channel := { id := 6 }, ",
            "guard := some { pts := 7, invalidated := some 8 }, sources := #[15], ",
            "messages := #[{ key := { peer := SyncCore.PeerId.user { id := 9 }, id := 10 }, ",
            "date := 10, editDate := some 11, content := 19 }], ",
            "updates := #[{ span := some { last := 10, count := 11 }, ",
            "kind := SyncCore.UpdateKind.webPage, content := 19 }], hole := some (some 11), ",
            "state := { pts := 12, invalidated := some 13 } } | ",
            "{ origin := SyncCore.Channels.PlanOrigin.push, channel := { id := 6 }, ",
            "guard := none, sources := #[], messages := #[], updates := #[], hole := none, ",
            "state := { pts := 12, invalidated := some 13 } } | ",
            "{ origin := SyncCore.Channels.PlanOrigin.push, channel := { id := 6 }, ",
            "guard := some { pts := 7, invalidated := some 8 }, sources := #[15, 16], ",
            "messages := #[{ key := { peer := SyncCore.PeerId.user { id := 9 }, id := 10 }, ",
            "date := 10, editDate := some 11, content := 19 }, ",
            "{ key := { peer := SyncCore.PeerId.user { id := 10 }, id := 10 }, date := 10, ",
            "editDate := some 11, content := 19 }], ",
            "updates := #[{ span := some { last := 10, count := 11 }, ",
            "kind := SyncCore.UpdateKind.webPage, content := 19 }, { span := none, ",
            "kind := SyncCore.UpdateKind.webPage, content := 19 }], hole := some (some 11), ",
            "state := { pts := 12, invalidated := some 13 } }"
        ),
        concat!(
            "{ origin := SyncCore.Channels.PlanOrigin.push, channel := { id := 0 }, ",
            "guard := none, sources := #[], messages := #[], updates := #[], hole := none, ",
            "state := { pts := 0, invalidated := none } } | ",
            "{ origin := SyncCore.Channels.PlanOrigin.push, channel := { id := 0 }, ",
            "guard := none, sources := #[], messages := #[], updates := #[], hole := none, ",
            "state := { pts := 0, invalidated := none } }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn channels_commit_result_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2Channels",
        &[
            "eq:Channels.CommitResult:5:5",
            "repr:Channels.CommitResult:5:5",
            "argument:Channels.CommitResult:5:5",
            "match:Channels.CommitResult:5:5",
            "default:Channels.CommitResult:5:5",
        ],
    );
    let expected = [
        "0/1/2/3",
        concat!(
            "SyncCore.Channels.CommitResult.applied | ",
            "SyncCore.Channels.CommitResult.rejected (some { pts := 5, ",
            "invalidated := some 6 }) | SyncCore.Channels.CommitResult.rejected none"
        ),
        concat!(
            "(SyncCore.Channels.CommitResult.applied) | ",
            "(SyncCore.Channels.CommitResult.rejected (some { pts := 5, ",
            "invalidated := some 6 })) | (SyncCore.Channels.CommitResult.rejected none)"
        ),
        "applied,rejected",
        "SyncCore.Channels.CommitResult.applied | SyncCore.Channels.CommitResult.applied",
    ];
    assert_eq!(actual, expected);
}

#[test]
fn channels_channel_group_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2Channels",
        &[
            "eq:Channels.ChannelGroup:5:5",
            "repr:Channels.ChannelGroup:5:5",
            "argument:Channels.ChannelGroup:5:5",
            "match:Channels.ChannelGroup:5:5",
            "default:Channels.ChannelGroup:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6/7/8/9/10/11/12/13/14",
        concat!(
            "SyncCore.Channels.ChannelGroup.updates { id := 5 } (some { pts := 6, ",
            "invalidated := some 7 }) true #[{ span := some { last := 8, count := 9 }, ",
            "kind := SyncCore.UpdateKind.webPage, content := 17 }] | ",
            "SyncCore.Channels.ChannelGroup.updates { id := 5 } none false #[] | ",
            "SyncCore.Channels.ChannelGroup.updates { id := 5 } (some { pts := 6, ",
            "invalidated := some 7 }) true #[{ span := some { last := 8, count := 9 }, ",
            "kind := SyncCore.UpdateKind.webPage, content := 17 }, { span := none, ",
            "kind := SyncCore.UpdateKind.webPage, content := 17 }] | ",
            "SyncCore.Channels.ChannelGroup.tooLong { id := 5 } (some { pts := 6, ",
            "invalidated := some 7 }) true (some 8) | ",
            "SyncCore.Channels.ChannelGroup.tooLong { id := 5 } none false none"
        ),
        concat!(
            "(SyncCore.Channels.ChannelGroup.updates { id := 5 } (some { pts := 6, ",
            "invalidated := some 7 }) true #[{ span := some { last := 8, count := 9 }, ",
            "kind := SyncCore.UpdateKind.webPage, content := 17 }]) | ",
            "(SyncCore.Channels.ChannelGroup.updates { id := 5 } none false #[]) | ",
            "(SyncCore.Channels.ChannelGroup.updates { id := 5 } (some { pts := 6, ",
            "invalidated := some 7 }) true #[{ span := some { last := 8, count := 9 }, ",
            "kind := SyncCore.UpdateKind.webPage, content := 17 }, { span := none, ",
            "kind := SyncCore.UpdateKind.webPage, content := 17 }]) | ",
            "(SyncCore.Channels.ChannelGroup.tooLong { id := 5 } (some { pts := 6, ",
            "invalidated := some 7 }) true (some 8)) | ",
            "(SyncCore.Channels.ChannelGroup.tooLong { id := 5 } none false none)"
        ),
        "updates,tooLong",
        concat!(
            "SyncCore.Channels.ChannelGroup.updates { id := 0 } none false #[] | ",
            "SyncCore.Channels.ChannelGroup.updates { id := 0 } none false #[]"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn channels_input_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2Channels",
        &[
            "eq:Channels.Input:5:5",
            "repr:Channels.Input:5:5",
            "argument:Channels.Input:5:5",
            "match:Channels.Input:5:5",
            "default:Channels.Input:5:5",
        ],
    );
    let expected = [
        concat!(
            "0/1/2/3/4/5/6/7/8/9/10/11/12/13/14/15/16/17/18/19/20/21/22/23/24/25/26/27/28/29/",
            "30/31/32/33/34/35/36"
        ),
        concat!(
            "SyncCore.Channels.Input.pushed (SyncCore.Channels.ChannelGroup.updates { id := 5 } (some { pts := 6, ",
            "invalidated := some 7 }) true #[{ span := some { last := 8, count := 9 }, ",
            "kind := SyncCore.UpdateKind.webPage, content := 17 }]) 13 | ",
            "SyncCore.Channels.Input.resetAsked [{ id := 5 }] true | ",
            "SyncCore.Channels.Input.resetAsked [] false | ",
            "SyncCore.Channels.Input.resetAsked [{ id := 5 }, { id := 6 }] true | ",
            "SyncCore.Channels.Input.sighted { id := 5 } | ",
            "SyncCore.Channels.Input.watched { id := 5 } | ",
            "SyncCore.Channels.Input.unwatched { id := 5 } | ",
            "SyncCore.Channels.Input.opened { id := 5 } | ",
            "SyncCore.Channels.Input.storeChanged { id := 5 } (some { pts := 6, ",
            "invalidated := some 7 }) | ",
            "SyncCore.Channels.Input.storeChanged { id := 5 } none | ",
            "SyncCore.Channels.Input.stateRead { n := 5 } (some { pts := 6, ",
            "invalidated := some 7 }) | SyncCore.Channels.Input.stateRead { n := 5 } none | ",
            "SyncCore.Channels.Input.answered { n := 5 } (SyncCore.Channels.Request.difference { id := 6 } 7 8) (SyncCore.Channels.Answer.difference 7 true (some 9) #[{ key := { peer := SyncCore.PeerId.user { id := 10 }, ",
            "id := 11 }, date := 11, editDate := some 12, ",
            "content := 20 }] #[{ span := some { last := 11, count := 12 }, ",
            "kind := SyncCore.UpdateKind.webPage, content := 20 }] 19) | ",
            "SyncCore.Channels.Input.committed { n := 5 } (SyncCore.Channels.CommitResult.rejected (some { pts := 6, ",
            "invalidated := some 7 })) | SyncCore.Channels.Input.timerFired { n := 5 }"
        ),
        concat!(
            "(SyncCore.Channels.Input.pushed (SyncCore.Channels.ChannelGroup.updates { id := 5 } (some { pts := 6, ",
            "invalidated := some 7 }) true #[{ span := some { last := 8, count := 9 }, ",
            "kind := SyncCore.UpdateKind.webPage, content := 17 }]) 13) | ",
            "(SyncCore.Channels.Input.resetAsked [{ id := 5 }] true) | ",
            "(SyncCore.Channels.Input.resetAsked [] false) | ",
            "(SyncCore.Channels.Input.resetAsked [{ id := 5 }, { id := 6 }] true) | ",
            "(SyncCore.Channels.Input.sighted { id := 5 }) | ",
            "(SyncCore.Channels.Input.watched { id := 5 }) | ",
            "(SyncCore.Channels.Input.unwatched { id := 5 }) | ",
            "(SyncCore.Channels.Input.opened { id := 5 }) | ",
            "(SyncCore.Channels.Input.storeChanged { id := 5 } (some { pts := 6, ",
            "invalidated := some 7 })) | ",
            "(SyncCore.Channels.Input.storeChanged { id := 5 } none) | ",
            "(SyncCore.Channels.Input.stateRead { n := 5 } (some { pts := 6, ",
            "invalidated := some 7 })) | ",
            "(SyncCore.Channels.Input.stateRead { n := 5 } none) | ",
            "(SyncCore.Channels.Input.answered { n := 5 } (SyncCore.Channels.Request.difference { id := 6 } 7 8) (SyncCore.Channels.Answer.difference 7 true (some 9) #[{ key := { peer := SyncCore.PeerId.user { id := 10 }, ",
            "id := 11 }, date := 11, editDate := some 12, ",
            "content := 20 }] #[{ span := some { last := 11, count := 12 }, ",
            "kind := SyncCore.UpdateKind.webPage, content := 20 }] 19)) | ",
            "(SyncCore.Channels.Input.committed { n := 5 } (SyncCore.Channels.CommitResult.rejected (some { pts := 6, ",
            "invalidated := some 7 }))) | (SyncCore.Channels.Input.timerFired { n := 5 })"
        ),
        concat!(
            "pushed,resetAsked,sighted,watched,unwatched,opened,storeChanged,stateRead,",
            "answered,committed,timerFired"
        ),
        concat!(
            "SyncCore.Channels.Input.resetAsked [] false | ",
            "SyncCore.Channels.Input.resetAsked [] false"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn channels_effect_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2Channels",
        &[
            "eq:Channels.Effect:5:5",
            "repr:Channels.Effect:5:5",
            "argument:Channels.Effect:5:5",
            "match:Channels.Effect:5:5",
            "default:Channels.Effect:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6/7/8/9/10/11/12/13",
        concat!(
            "SyncCore.Channels.Effect.readState { n := 5 } { id := 6 } | ",
            "SyncCore.Channels.Effect.send { n := 5 } (SyncCore.Channels.Request.difference { id := 6 } 7 8) | ",
            "SyncCore.Channels.Effect.commit { n := 5 } { origin := SyncCore.Channels.PlanOrigin.push, ",
            "channel := { id := 7 }, guard := some { pts := 8, invalidated := some 9 }, ",
            "sources := #[16], ",
            "messages := #[{ key := { peer := SyncCore.PeerId.user { id := 10 }, id := 11 }, ",
            "date := 11, editDate := some 12, content := 20 }], ",
            "updates := #[{ span := some { last := 11, count := 12 }, ",
            "kind := SyncCore.UpdateKind.webPage, content := 20 }], hole := some (some 12), ",
            "state := { pts := 13, invalidated := some 14 } } | ",
            "SyncCore.Channels.Effect.startTimer { n := 5 } 6 | ",
            "SyncCore.Channels.Effect.resetsSettled"
        ),
        concat!(
            "(SyncCore.Channels.Effect.readState { n := 5 } { id := 6 }) | ",
            "(SyncCore.Channels.Effect.send { n := 5 } (SyncCore.Channels.Request.difference { id := 6 } 7 8)) | ",
            "(SyncCore.Channels.Effect.commit { n := 5 } { origin := SyncCore.Channels.PlanOrigin.push, ",
            "channel := { id := 7 }, guard := some { pts := 8, invalidated := some 9 }, ",
            "sources := #[16], ",
            "messages := #[{ key := { peer := SyncCore.PeerId.user { id := 10 }, id := 11 }, ",
            "date := 11, editDate := some 12, content := 20 }], ",
            "updates := #[{ span := some { last := 11, count := 12 }, ",
            "kind := SyncCore.UpdateKind.webPage, content := 20 }], hole := some (some 12), ",
            "state := { pts := 13, invalidated := some 14 } }) | ",
            "(SyncCore.Channels.Effect.startTimer { n := 5 } 6) | ",
            "(SyncCore.Channels.Effect.resetsSettled)"
        ),
        "readState,send,commit,startTimer,resetsSettled",
        concat!(
            "SyncCore.Channels.Effect.readState { n := 0 } { id := 0 } | ",
            "SyncCore.Channels.Effect.readState { n := 0 } { id := 0 }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn channels_policy_kind_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2Channels",
        &[
            "eq:Channels.PolicyKind:5:5",
            "repr:Channels.PolicyKind:5:5",
            "argument:Channels.PolicyKind:5:5",
            "match:Channels.PolicyKind:5:5",
            "default:Channels.PolicyKind:5:5",
        ],
    );
    let expected = [
        "0/1",
        concat!(
            "SyncCore.Channels.PolicyKind.mainApp | ",
            "SyncCore.Channels.PolicyKind.notificationExtension"
        ),
        concat!(
            "(SyncCore.Channels.PolicyKind.mainApp) | ",
            "(SyncCore.Channels.PolicyKind.notificationExtension)"
        ),
        "mainApp,notificationExtension",
        "SyncCore.Channels.PolicyKind.mainApp | SyncCore.Channels.PolicyKind.mainApp",
    ];
    assert_eq!(actual, expected);
}

#[test]
fn channels_policy_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary2Channels",
        &[
            "eq:Channels.Policy:5:5",
            "repr:Channels.Policy:5:5",
            "argument:Channels.Policy:5:5",
            "default:Channels.Policy:5:5",
        ],
    );
    let expected = [
        "0/1/2",
        "{ limit := 5, kind := SyncCore.Channels.PolicyKind.mainApp }",
        "{ limit := 5, kind := SyncCore.Channels.PolicyKind.mainApp }",
        concat!(
            "{ limit := 100, kind := SyncCore.Channels.PolicyKind.mainApp } | ",
            "{ limit := 100, kind := SyncCore.Channels.PolicyKind.mainApp }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn requests_groups_and_effects_name_their_channel_and_token() {
    let actual = common::run("Boundary2Channels", &["owners:5"]);
    let expected = ["[5, 8] [9, 10] 6 7 8 9 -"];
    assert_eq!(actual, expected);
}
