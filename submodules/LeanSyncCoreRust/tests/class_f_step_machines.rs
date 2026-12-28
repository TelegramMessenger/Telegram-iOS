mod common;

fn check(cases: &[(&str, &str)]) {
    let inputs: Vec<_> = cases.iter().map(|case| case.0).collect();
    let actual = common::run("ClassFStepMachines", &inputs);
    for ((input, expected), observed) in cases.iter().zip(actual) {
        assert_eq!(observed, *expected, "{input}");
    }
}

#[test]
fn chat_list_repr_three_waiting_and_ownership_paths() {
    let repr = "{ wanted := [], running := none, waiting := [{ hole := { folder := 1, index := { timestamp := 105, messageId := 25, peer := 8 } }, timer := some { n := 5 }, failures := 1 }, { hole := { folder := 0, index := { timestamp := 106, messageId := 26, peer := 9 } }, timer := none, failures := 2 }, { hole := { folder := 1, index := { timestamp := 107, messageId := 27, peer := 10 } }, timer := some { n := 6 }, failures := 3 }], nextToken := 14 }";
    let shared_repr = format!("{repr}|w=3");
    check(&[
        ("chatlist:repr-excl:5", repr),
        ("chatlist:repr-shared:5", &shared_repr),
        (
            "chatlist:start-shared:5",
            "next=10,eff=1,run=true|orig=9,true",
        ),
        (
            "chatlist:unwanted-excl:5",
            "next=10,eff=2,wanted=1,run=true",
        ),
    ]);
}

#[test]
fn read_state_want_merge_repr_three_waiting_and_to_push() {
    let repr = "{ wanted := [], running := [], waiting := [{ key := { peer := 6, thread := none }, timer := some { n := 5 }, failures := 1 }, { key := { peer := 7, thread := some 10 }, timer := none, failures := 2 }, { key := { peer := 8, thread := none }, timer := some { n := 6 }, failures := 3 }], nextToken := 14 }";
    let shared_repr = format!("{repr}|w=3");
    check(&[
        ("readstate:merge-excl:5:0:0", "6.25.false|6.35.false"),
        ("readstate:merge-excl:5:1:0", "6.25.true|6.35.true"),
        ("readstate:merge-excl:5:0:1", "6.25.true|6.35.true"),
        ("readstate:merge-excl:5:1:1", "6.25.true|6.35.true"),
        ("readstate:repr-excl:5", repr),
        ("readstate:repr-shared:5", &shared_repr),
        ("readstate:topush-excl:5", "next=7,eff=1,push=true"),
    ]);
}

#[test]
fn refs_want_merge_repr_three_waiting_and_started() {
    let repr = "{ wanted := [], running := [], waiting := [{ key := { peer := 6, kind := SyncCore.Refs.Kind.reply }, timer := some { n := 5 }, failures := 1 }, { key := { peer := 7, kind := SyncCore.Refs.Kind.message }, timer := none, failures := 2 }, { key := { peer := 8, kind := SyncCore.Refs.Kind.story }, timer := some { n := 6 }, failures := 3 }], nextToken := 14 }";
    let shared_repr = format!("{repr}|w=3");
    check(&[
        ("refs:merge-excl:5:0:0", "6.25.false|6.35.false"),
        ("refs:merge-excl:5:1:0", "6.25.true|6.35.true"),
        ("refs:merge-excl:5:0:1", "6.25.true|6.35.true"),
        ("refs:merge-excl:5:1:1", "6.25.true|6.35.true"),
        ("refs:repr-excl:5", repr),
        ("refs:repr-shared:5", &shared_repr),
        ("refs:started-excl:5", "next=9,wanted=0,run=1"),
    ]);
}

#[test]
fn refresh_stepped_repr_three_effects() {
    let single = "{ state := { entries := [], held := false, launched := true, nextToken := 8 }, effects := #[SyncCore.Refresh.Effect.startTimer { n := 5 } 100, SyncCore.Refresh.Effect.startTimer { n := 6 } 200, SyncCore.Refresh.Effect.startTimer { n := 7 } 300] }";
    let expected = format!("{single}||{single}|eff=3");
    check(&[("refresh:repr:5", &expected)]);
}

#[test]
fn history_preloading_start_one_on_wanted_and_on_unwanted() {
    check(&[
        ("history:preloading-excl:5", "1"),
        ("history:startone-excl:5", "next=11,run=1,eff=1"),
        ("history:onwanted-excl:5", "next=9,paused=1,run=1,eff=1"),
        ("history:onunwanted-excl:5", "wanted=0,waiting=1,eff=0"),
    ]);
}

#[test]
fn sched_inflight_putback_enqueue_finish_definite_timer_and_hold() {
    check(&[
        ("sched:inflight-excl:5", "1"),
        ("sched:putback-excl:5", "6:17"),
        ("sched:enqueue-excl:newest:5", "6:19"),
        ("sched:enqueue-excl:oldest:5", "6:19"),
        ("sched:finish-excl:5", "next=9,wait=1,timer=8:1021"),
        ("sched:ondefinite-excl:5", "next=10,wait=1,timer=9:521"),
        ("sched:timer-waiting-excl:5", "wait=1,6:true:2"),
        ("sched:timer-domain-excl:5", "timers=0,fired=5:12"),
        ("sched:onhold-shared:5", "now=1|orig=2"),
    ]);
}
