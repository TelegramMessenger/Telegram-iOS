mod common;

#[test]
fn chat_list_boundary_generic_instances_use_boxed_red_arg_and_default_entries() {
    let actual = common::run(
        "ClassFBoundaryB",
        &[
            "chatList:Answer:3",
            "chatList:Plan:3",
            "chatList:Input:3",
            "chatList:Effect:3",
        ],
    );
    assert_eq!(
        actual,
        [
            "true,false | SyncCore.ChatList.Answer.page 3 | SyncCore.ChatList.Answer.notModified",
            "true,false",
            "true,false | SyncCore.ChatList.Input.wanted { folder := 0, index := { timestamp := 3, messageId := 4, peer := 5 } } | (SyncCore.ChatList.Input.timerFired { n := 3 })",
            "true,false | SyncCore.ChatList.Effect.commit { n := 3 } { hole := { folder := 0, index := { timestamp := 3, messageId := 4, peer := 5 } }, content := some 4 } | SyncCore.ChatList.Effect.cancel { n := 3 }",
        ]
    );
}

#[test]
fn counters_boundary_generic_instances_use_boxed_red_arg_entries() {
    let actual = common::run(
        "ClassFBoundaryB",
        &[
            "counters:Answer:3",
            "counters:Plan:3",
            "counters:Input:3",
            "counters:Effect:3",
        ],
    );
    assert_eq!(
        actual,
        [
            "true,false | SyncCore.Counters.Answer.answered 3 | (SyncCore.Counters.Answer.failed (SyncCore.RequestError.transient))",
            "true,false | SyncCore.Counters.Plan.filled { peer := 3, thread := some 4, kind := SyncCore.Counters.Kind.mention } 3 8 12 | (SyncCore.Counters.Plan.read { peer := 3, thread := some 4, kind := SyncCore.Counters.Kind.mention } 3 12)",
            "true,false | SyncCore.Counters.Input.jump { peer := 3, thread := some 4, kind := SyncCore.Counters.Kind.mention } 3 7 | SyncCore.Counters.Input.timerFired { n := 3 }",
            "true,false | SyncCore.Counters.Effect.commit { n := 3 } (SyncCore.Counters.Plan.confirmed [{ peer := 3, thread := some 4, kind := SyncCore.Counters.Kind.mention }] 5) | SyncCore.Counters.Effect.cancel { n := 3 }",
        ]
    );
}

#[test]
fn history_boundary_instances_use_boxed_red_arg_and_default_entries() {
    let actual = common::run(
        "ClassFBoundaryB",
        &[
            "history:Shape:6",
            "history:Answer:3",
            "history:Plan:3",
            "history:Input:3",
            "history:Effect:3",
        ],
    );
    assert_eq!(
        actual,
        [
            "{ aroundInfers := true, sparseAround := true, implicit := false, reconciles := true, validates := false, occupied := false }",
            "true,false | SyncCore.History.Answer.page 3 [3, 4] (some 2) (some 1) false | SyncCore.History.Answer.notModified",
            "true,false",
            "true,false | SyncCore.History.Input.wanted (SyncCore.History.Source.thread) { key := { peer := 3, thread := some 4, space := 0 }, direction := SyncCore.History.Direction.range 13 33, count := 20, shape := { aroundInfers := false, sparseAround := false, implicit := false, reconciles := false, validates := false, occupied := false } } | SyncCore.History.Input.timerFired { n := 3 }",
            "true,false | SyncCore.History.Effect.commit { n := 3 } { entry := { key := { peer := 3, thread := some 4, space := 0 }, direction := SyncCore.History.Direction.range 13 33, count := 20, shape := { aroundInfers := false, sparseAround := false, implicit := false, reconciles := false, validates := false, occupied := false } }, content := some 3, closed := (3, 13), gone := [5] } | SyncCore.History.Effect.cancel { n := 3 }",
        ]
    );
}

#[test]
fn history_boundary_range_and_confirmation_helpers_preserve_shared_inputs() {
    let actual = common::run(
        "ClassFBoundaryB",
        &[
            "history:aroundShared:match:10",
            "history:aroundShared:nomatch:10",
            "history:aroundShared:zero:10",
            "history:aroundShared:absent:10",
            "history:closedShared:up:10",
            "history:closedShared:upBelow:10",
            "history:closedShared:down:10",
            "history:confirmShared:up:10",
            "history:confirmShared:down:10",
            "history:confirmShared:below:10",
            "history:confirmShared:firstBelow:10",
            "history:confirmShared:firstAbove:10",
        ],
    );
    assert_eq!(
        actual,
        [
            "(some (20, 2147483646)) # unchanged",
            "(some (20, 40)) # unchanged",
            "(some (20, 40)) # unchanged",
            "(some (20, 40)) # unchanged",
            "(20, 45) # unchanged",
            "(45, 50) # unchanged",
            "(25, 60) # unchanged",
            "[22] | 20,29 # unchanged",
            "[58] | 51,60 # unchanged",
            "[58] | 31,60 # unchanged",
            "[15] | 20,60 # unchanged",
            "[65] | 20,60 # unchanged",
        ]
    );
}
