mod common;

#[test]
fn account_and_channels_step_boxed_red_arg_and_default_instances_match_definitions() {
    let actual = common::run(
        "ClassFAllBoxedA",
        &[
            "account:Sequenced:3",
            "account:AfterCommit:3",
            "account:ChannelResets:3",
            "account:Op:3",
            "account:Running:3",
            "account:EntryStateStepped:3",
            "channels:StepAll:3",
        ],
    );
    assert_eq!(
        actual,
        [
            "true,false | true,false | { updates := #[], merges := #[3], updatesDate := some 3, state := { pts := 3, qts := 4, date := 5, seq := 6 }, advanced := true, missingUpdates := false, hadReset := false } | true",
            "true,false | false | SyncCore.Account.AfterCommit.difference false #[3] { pts := 3, qts := 4, date := 5, seq := 6 } | true",
            "true,false | false | SyncCore.Account.ChannelResets.endedEarly (some 3) | true",
            "true,false | false | SyncCore.Account.Op.fetchDifference #[3] | true",
            "true,false | false | SyncCore.Account.Running.readInputs { n := 3 } | true | 3",
            "true,false | true,false | true,false | true,true,true",
            "true,false | true,false | true,false | true,false | true,true,true,true | 3",
        ]
    );
}

#[test]
fn step_and_sched_generic_boxed_red_arg_instances_match_definitions() {
    let actual = common::run(
        "ClassFAllBoxedA",
        &[
            "stepped:Small:3",
            "history:StepAll:3",
            "topicList:StepAll:3",
            "sched:StepAll:3",
            "misc:PublicBoxed:3",
        ],
    );
    assert_eq!(
        actual,
        [
            "true,false | true,false | true,false | true,false | true,false | true,true",
            "true,false | SyncCore.History.Stage.reading (some 3) (3, 8) 1 | true,false | true,false | true,false",
            "true,false | SyncCore.TopicList.Stage.confirming 3 | SyncCore.TopicList.Stage.request | true,false | true,false | true,false",
            "true,false | true,false | SyncCore.Sched.Outcome.again (some 3) true | true,false | SyncCore.Sched.Input.want 3 4 | true,false | SyncCore.Sched.Effect.send { n := 3 } 3 4 [{ key := 3, want := 4 }] | true,false | true,false | true,false | true,false",
            "true,false | apply | 0,false,false,true,0,16 | (some 3),0,true,true",
        ]
    );
}

#[test]
fn step_and_sched_helper_functions_work_via_eta_contracted_red_arg_closures() {
    let actual = common::run(
        "ClassFAllBoxedB",
        &[
            "chatList:3",
            "history:3",
            "readState:3",
            "refs:3",
            "schedA:3",
            "schedB:3",
            "topicList:3",
        ],
    );
    assert_eq!(
        actual,
        [
            "1,0,1",
            "true",
            "1,1,1",
            "1,1,1,1,1,0,true",
            "1,1,0,false,true,false,0,true,1,true",
            "1,1,true,true,1,true,1,true",
            "2,false,1,0,true,1",
        ]
    );
}
