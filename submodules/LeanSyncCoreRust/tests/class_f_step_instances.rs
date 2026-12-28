mod common;

fn check(cases: &[(&str, &str)]) {
    let inputs: Vec<_> = cases.iter().map(|case| case.0).collect();
    let actual = common::run("ClassFStepInstances", &inputs);
    for ((input, expected), observed) in cases.iter().zip(actual) {
        assert_eq!(observed, *expected, "{input}");
    }
}

#[test]
fn chat_list_read_state_and_refs_stepped_instances() {
    check(&[
        (
            "chatlist:stepped",
            "1010|{ state := { wanted := [], running := none, waiting := [], nextToken := 0 }, effects := #[SyncCore.ChatList.Effect.send { n := 1 } { folder := 0, index := { timestamp := 10, messageId := 20, peer := 30 } }] }|{ state := { wanted := [], running := none, waiting := [], nextToken := 0 }, effects := #[] }",
        ),
        (
            "readstate:stepped",
            "1010|{ state := { wanted := [], running := [], waiting := [], nextToken := 0 }, effects := #[SyncCore.ReadState.Effect.send { n := 0 } { peer := 5, thread := some 2 } (SyncCore.ReadState.Request.push 9)] }|{ state := { wanted := [], running := [], waiting := [], nextToken := 0 }, effects := #[] }",
        ),
        (
            "refs:stepped",
            "1010|{ state := { wanted := [], running := [], waiting := [], nextToken := 0 }, effects := #[SyncCore.Refs.Effect.send { n := 0 } { peer := 8, kind := SyncCore.Refs.Kind.reply } { gen := 3 }] }|{ state := { wanted := [], running := [], waiting := [], nextToken := 0 }, effects := #[] }",
        ),
    ]);
}

#[test]
fn topic_list_stage_fill_state_stepped_instances_and_token() {
    check(&[
        (
            "topiclist:stage",
            "1010|SyncCore.TopicList.Stage.confirming 11|SyncCore.TopicList.Stage.request",
        ),
        (
            "topiclist:fill",
            "1010|{ token := { n := 0 }, hole := { peer := 4, index := some { timestamp := 1, messageId := 2, thread := 3 } }, failures := 0, stage := SyncCore.TopicList.Stage.request }|{ token := { n := 0 }, hole := { peer := 0, index := none }, failures := 0, stage := SyncCore.TopicList.Stage.request }",
        ),
        (
            "topiclist:state",
            "1010|{ wanted := [{ peer := 4, index := none }], running := [{ token := { n := 0 }, hole := { peer := 4, index := none }, failures := 0, stage := SyncCore.TopicList.Stage.confirming 5 }], waiting := [], nextToken := 3 }|{ wanted := [], running := [], waiting := [], nextToken := 0 }|tok=3",
        ),
        (
            "topiclist:stepped",
            "1010|{ state := { wanted := [{ peer := 4, index := none }], running := [{ token := { n := 0 }, hole := { peer := 4, index := none }, failures := 0, stage := SyncCore.TopicList.Stage.confirming 5 }], waiting := [], nextToken := 3 }, effects := #[SyncCore.TopicList.Effect.send { n := 0 } { peer := 4, index := none }] }|{ state := { wanted := [], running := [], waiting := [], nextToken := 0 }, effects := #[] }",
        ),
    ]);
}

#[test]
fn history_step_and_host_instances_and_token() {
    check(&[
        (
            "history:stage",
            "1010|SyncCore.History.Stage.reading (some 3) (1, 10) 1|SyncCore.History.Stage.request 0",
        ),
        (
            "history:fill",
            "1010|{ token := { n := 0 }, source := SyncCore.History.Source.view, entry := { key := { peer := 7, thread := none, space := 0 }, direction := SyncCore.History.Direction.around 50, count := 20, shape := { aroundInfers := false, sparseAround := false, implicit := false, reconciles := false, validates := false, occupied := false } }, stage := SyncCore.History.Stage.request 0 }|{ token := { n := 0 }, source := SyncCore.History.Source.opener, entry := { key := { peer := 0, thread := none, space := 0 }, direction := SyncCore.History.Direction.range 0 0, count := 0, shape := { aroundInfers := false, sparseAround := false, implicit := false, reconciles := false, validates := false, occupied := false } }, stage := SyncCore.History.Stage.request 0 }",
        ),
        (
            "history:state",
            "1010|{ wanted := [(SyncCore.History.Source.opener, { key := { peer := 7, thread := some 2, space := 1 }, direction := SyncCore.History.Direction.range 10 20, count := 30, shape := { aroundInfers := false, sparseAround := false, implicit := false, reconciles := false, validates := false, occupied := false } })], running := [{ token := { n := 0 }, source := SyncCore.History.Source.opener, entry := { key := { peer := 7, thread := some 2, space := 1 }, direction := SyncCore.History.Direction.range 10 20, count := 30, shape := { aroundInfers := false, sparseAround := false, implicit := false, reconciles := false, validates := false, occupied := false } }, stage := SyncCore.History.Stage.committing }], waiting := [], paused := [({ key := { peer := 7, thread := some 2, space := 1 }, direction := SyncCore.History.Direction.range 10 20, count := 30, shape := { aroundInfers := false, sparseAround := false, implicit := false, reconciles := false, validates := false, occupied := false } }, { n := 5 })], nextToken := 6 }|{ wanted := [], running := [], waiting := [], paused := [], nextToken := 0 }|tok=6",
        ),
        (
            "history:stepped",
            "1010|{ state := { wanted := [(SyncCore.History.Source.opener, { key := { peer := 7, thread := some 2, space := 1 }, direction := SyncCore.History.Direction.range 10 20, count := 30, shape := { aroundInfers := false, sparseAround := false, implicit := false, reconciles := false, validates := false, occupied := false } })], running := [{ token := { n := 0 }, source := SyncCore.History.Source.opener, entry := { key := { peer := 7, thread := some 2, space := 1 }, direction := SyncCore.History.Direction.range 10 20, count := 30, shape := { aroundInfers := false, sparseAround := false, implicit := false, reconciles := false, validates := false, occupied := false } }, stage := SyncCore.History.Stage.committing }], waiting := [], paused := [({ key := { peer := 7, thread := some 2, space := 1 }, direction := SyncCore.History.Direction.range 10 20, count := 30, shape := { aroundInfers := false, sparseAround := false, implicit := false, reconciles := false, validates := false, occupied := false } }, { n := 5 })], nextToken := 6 }, effects := #[SyncCore.History.Effect.cancel { n := 0 }] }|{ state := { wanted := [], running := [], waiting := [], paused := [], nextToken := 0 }, effects := #[] }",
        ),
        ("history:host", "plan(0,0,0,0)|cancel(0)"),
    ]);
}

#[test]
fn sched_step_instances_and_token() {
    check(&[
        ("sched:queued", "1010|{ key := 1, want := 10 }"),
        (
            "sched:outcome",
            "1010|SyncCore.Sched.Outcome.again (some 5) true|SyncCore.Sched.Outcome.next 0",
        ),
        ("sched:input", "1010|SyncCore.Sched.Input.want 1 10"),
        (
            "sched:effect",
            "1010|SyncCore.Sched.Effect.send { n := 1 } 2 3 [{ key := 4, want := 5 }]",
        ),
        (
            "sched:running",
            "1010|{ token := { n := 1 }, key := 2, want := 3, others := [{ key := 4, want := 5 }], failures := 1, stage := SyncCore.Sched.Stage.at 0, expired := false }",
        ),
        (
            "sched:waiting",
            "1010|{ key := 1, timer := some { n := 2 }, failures := 3, cooldown := false }",
        ),
        (
            "sched:state",
            "1010|{ queue := [{ key := 1, want := 10 }], running := [{ token := { n := 0 }, key := 2, want := 20, others := [], failures := 0, stage := SyncCore.Sched.Stage.at 0, expired := false }], waiting := [{ key := 3, timer := some { n := 1 }, failures := 1, cooldown := false }], timers := [({ n := 2 }, 4)], held := [SyncCore.Sched.Class.visible], nextToken := 5 }|tok=5",
        ),
        (
            "sched:stepped",
            "1010|{ state := { queue := [{ key := 1, want := 10 }], running := [{ token := { n := 0 }, key := 2, want := 20, others := [], failures := 0, stage := SyncCore.Sched.Stage.at 0, expired := false }], waiting := [{ key := 3, timer := some { n := 1 }, failures := 1, cooldown := false }], timers := [({ n := 2 }, 4)], held := [SyncCore.Sched.Class.visible], nextToken := 5 }, effects := #[SyncCore.Sched.Effect.cancel { n := 0 }] }",
        ),
    ]);
}
