mod common;

#[test]
fn outbox_boundary_generic_instances_use_boxed_red_arg_entries() {
    let actual = common::run(
        "ClassFBoundaryC",
        &[
            "outbox:Answer:3",
            "outbox:Plan:3",
            "outbox:Input:3",
            "outbox:Effect:3",
        ],
    );
    assert_eq!(
        actual,
        [
            "true,false | SyncCore.Outbox.Answer.ok 3 | (SyncCore.Outbox.Answer.failed (SyncCore.RequestError.transient))",
            "true,false | SyncCore.Outbox.Plan.applied { slot := { tag := SyncCore.Outbox.Tag.viewedStories, key := SyncCore.Outbox.EntryKey.peer 3 }, first := 4, last := 5 } 8 | (SyncCore.Outbox.Plan.rejected { slot := { tag := SyncCore.Outbox.Tag.viewedStories, key := SyncCore.Outbox.EntryKey.peer 3 }, first := 4, last := 5 } (SyncCore.RequestError.floodWait 3))",
            "true,false | SyncCore.Outbox.Input.added { slot := { tag := SyncCore.Outbox.Tag.viewedStories, key := SyncCore.Outbox.EntryKey.peer 3 }, first := 4, last := 5 } false | SyncCore.Outbox.Input.committed { n := 3 }",
            "true,false | SyncCore.Outbox.Effect.commit { n := 3 } { n := 4 } (SyncCore.Outbox.Plan.applied { slot := { tag := SyncCore.Outbox.Tag.viewedStories, key := SyncCore.Outbox.EntryKey.peer 3 }, first := 4, last := 5 } 10) | SyncCore.Outbox.Effect.cancel { n := 3 }",
        ]
    );
}

#[test]
fn read_state_boundary_generic_instances_use_boxed_red_arg_entries() {
    let actual = common::run(
        "ClassFBoundaryC",
        &[
            "readState:Answer:3",
            "readState:Plan:3",
            "readState:Input:3",
            "readState:Effect:3",
        ],
    );
    assert_eq!(
        actual,
        [
            "true,false | SyncCore.ReadState.Answer.state 3 4 | (SyncCore.ReadState.Answer.pushed 3)",
            "true,false | SyncCore.ReadState.Plan.validated { peer := 3, thread := some 4 } 3 6 | (SyncCore.ReadState.Plan.pushed { peer := 3, thread := some 4 } 3 6)",
            "true,false | SyncCore.ReadState.Input.changed { peer := 3, thread := some 4 } 5 | SyncCore.ReadState.Input.dropped { peer := 3, thread := some 4 }",
            "true,false | SyncCore.ReadState.Effect.commit { n := 3 } (SyncCore.ReadState.Plan.pushed { peer := 3, thread := some 4 } 5 7) | SyncCore.ReadState.Effect.cancel { n := 3 }",
        ]
    );
}

#[test]
fn refs_boundary_generic_instances_use_boxed_red_arg_entries() {
    let actual = common::run(
        "ClassFBoundaryC",
        &[
            "refs:Answer:3",
            "refs:Plan:3",
            "refs:Input:3",
            "refs:Effect:3",
        ],
    );
    assert_eq!(
        actual,
        [
            "true,false | SyncCore.Refs.Answer.resolved 3 | (SyncCore.Refs.Answer.failed (SyncCore.RequestError.transient))",
            "true,false | SyncCore.Refs.Plan.resolved { peer := 3, kind := SyncCore.Refs.Kind.story } 3 4 | (SyncCore.Refs.Plan.rejected { peer := 3, kind := SyncCore.Refs.Kind.story } 3 (SyncCore.RequestError.transient))",
            "true,false | SyncCore.Refs.Input.wanted { peer := 3, kind := SyncCore.Refs.Kind.story } 3 true | SyncCore.Refs.Input.dropped { peer := 3, kind := SyncCore.Refs.Kind.story }",
            "true,false | SyncCore.Refs.Effect.commit { n := 3 } (SyncCore.Refs.Plan.resolved { peer := 3, kind := SyncCore.Refs.Kind.story } 3 5) | SyncCore.Refs.Effect.cancel { n := 3 }",
        ]
    );
}

#[test]
fn topic_list_boundary_generic_instances_use_boxed_red_arg_and_default_entries() {
    let actual = common::run(
        "ClassFBoundaryC",
        &[
            "topicList:Answer:3",
            "topicList:Plan:3",
            "topicList:Input:3",
            "topicList:Effect:3",
        ],
    );
    assert_eq!(
        actual,
        [
            "true,false | SyncCore.TopicList.Answer.page 3 [4, 5] | SyncCore.TopicList.Answer.stale",
            "true,false",
            "true,false | SyncCore.TopicList.Input.wanted { peer := 3, index := some { timestamp := 4, messageId := 5, thread := 6 } } | SyncCore.TopicList.Input.timerFired { n := 3 }",
            "true,false | SyncCore.TopicList.Effect.commit { n := 3 } { hole := { peer := 3, index := some { timestamp := 4, messageId := 5, thread := 6 } }, content := 3, removed := [4] } | SyncCore.TopicList.Effect.cancel { n := 3 }",
        ]
    );
}
