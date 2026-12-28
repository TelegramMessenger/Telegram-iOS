mod common;

#[test]
fn types_generic_dec_eq_repr_and_default_use_boxed_red_arg_entries() {
    let actual = common::run(
        "ClassFBoundaryA",
        &[
            "types:MessageRecord:3",
            "types:UpdateKind:3",
            "types:UpdateRecord:3",
            "types:UpdateGroup:3",
        ],
    );
    assert_eq!(
        actual,
        [
            "true,false",
            "true,false | SyncCore.UpdateKind.delete #[3] | (SyncCore.UpdateKind.delete #[3])",
            "true,false",
            "true,false | SyncCore.UpdateGroup.withPts #[{ span := some { last := 3, count := 4 }, kind := SyncCore.UpdateKind.webPage, content := 5 }] 8 | SyncCore.UpdateGroup.reset",
        ]
    );
}

#[test]
fn account_boundary_generic_instances_use_boxed_red_arg_and_default_entries() {
    let actual = common::run(
        "ClassFBoundaryA",
        &[
            "account:Answer:3",
            "account:WritePlan:3",
            "account:CommitResult:3",
            "account:Input:3",
            "account:Effect:3",
        ],
    );
    assert_eq!(
        actual,
        [
            "true,false | SyncCore.Account.Answer.differenceTooLong 3 | (SyncCore.Account.Answer.failed (SyncCore.RequestError.transient))",
            "true,false",
            "true,false | SyncCore.Account.CommitResult.applied (some 3) true | SyncCore.Account.CommitResult.discarded",
            "true,false | SyncCore.Account.Input.prebuiltAdded 3 | SyncCore.Account.Input.launched",
            "true,false | SyncCore.Account.Effect.replayPrebuilt { n := 3 } 4 | (SyncCore.Account.Effect.status (SyncCore.SyncStatus.idle))",
        ]
    );
}

#[test]
fn channels_boundary_generic_instances_use_boxed_red_arg_and_default_entries() {
    let actual = common::run(
        "ClassFBoundaryA",
        &[
            "channels:Answer:3",
            "channels:WritePlan:3",
            "channels:ChannelGroup:3",
            "channels:Input:3",
            "channels:Effect:3",
        ],
    );
    assert_eq!(
        actual,
        [
            "true,false | SyncCore.Channels.Answer.dialog (some 3) (some 4) #[{ key := { peer := SyncCore.PeerId.user { id := 3 }, id := 4 }, date := 5, editDate := some 6, content := 7 }] 5 | SyncCore.Channels.Answer.unavailable",
            "true,false",
            "true,false | SyncCore.Channels.ChannelGroup.updates { id := 3 } (some { pts := 3, invalidated := some 4 }) true #[{ span := some { last := 3, count := 4 }, kind := SyncCore.UpdateKind.webPage, content := 5 }] | (SyncCore.Channels.ChannelGroup.tooLong { id := 3 } none false (some 3))",
            "true,false | SyncCore.Channels.Input.opened { id := 3 } | SyncCore.Channels.Input.timerFired { n := 3 }",
            "true,false | SyncCore.Channels.Effect.readState { n := 3 } { id := 4 } | SyncCore.Channels.Effect.resetsSettled",
        ]
    );
}
