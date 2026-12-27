mod common;

const A: &str = "{ peer := 11, thread := none, kind := SyncCore.Counters.Kind.mention }";
const B: &str = "{ peer := 12, thread := none, kind := SyncCore.Counters.Kind.reaction }";
const U: &str = "{ peer := 42, thread := some 0, kind := SyncCore.Counters.Kind.mention }";
const V: &str = "{ peer := 42, thread := some 7, kind := SyncCore.Counters.Kind.reaction }";
const W: &str = "{ peer := 42, thread := some 8, kind := SyncCore.Counters.Kind.pollVote }";
const REPORTS: &str = "show/u.v.w,fire/0,no/u,no/v,no/w,yes/v";
const SETTLE: &str = "show/u.v.w,fire/0,no/u,no/v,no/w,yes/v,ack/2/81,done/3,yes/u,yes/w";
const MIXED_RETRY: &str = concat!(
    "show/a,fire/0,fail/2,show/a.b,fire/4,fail/6,fire/3,fail/8,",
    "fill/a/1/5,fill/b/2/6,fill/c/3/7,fire/7,fire/9,ack/10/0,done/13",
);

fn check(cases: &[(&str, &str)]) {
    let inputs: Vec<_> = cases.iter().map(|case| case.0).collect();
    let actual = common::run("CounterEdges", &inputs);
    for ((input, expected), observed) in cases.iter().zip(actual) {
        assert_eq!(observed, *expected, "{input}");
    }
}

#[test]
fn want_slots_distinguish_counter_kinds_and_ignore_range_and_version() {
    check(&[
        ("project:confirm/a", &format!("SyncCore.Counters.Slot.confirm {A}|false/false/false/true")),
        ("project:confirm/u", &format!("SyncCore.Counters.Slot.confirm {U}|false/false/true/false")),
        ("project:fill/u/1/8", &format!("SyncCore.Counters.Slot.fill {U}|true/false/false/false")),
        ("project:read/u/0", &format!("SyncCore.Counters.Slot.readAll {U}|false/true/false/false")),
        ("want:fill/u/1/8:fill/u/2/8", "false"),
        ("slot:fill/u/1/8:fill/u/2/8", "true"),
        ("want:read/u/0:read/u/1", "false"),
        ("slot:read/u/0:read/u/1", "true"),
        ("slot:read/u/0:read/v/0", "false"),
        ("slot:fill/u/1/8:read/u/1", "false"),
        ("slot:confirm/a:confirm/u", "false"),
        ("slot:confirm/u:confirm/v", "false"),
        ("request:confirm/u.v.u", &format!(
            "[SyncCore.Counters.Want.confirm {U}, SyncCore.Counters.Want.confirm {V}, SyncCore.Counters.Want.confirm {U}]|\
             [SyncCore.Counters.Slot.confirm {U}, SyncCore.Counters.Slot.confirm {V}, SyncCore.Counters.Slot.confirm {U}]",
        )),
        ("request:fill/v/1/8", &format!("[SyncCore.Counters.Want.fill {V} 1 8]|[SyncCore.Counters.Slot.fill {V}]")),
        ("request:read/w/0", &format!("[SyncCore.Counters.Want.readAll {W} 0]|[SyncCore.Counters.Slot.readAll {W}]")),
    ]);
}

#[test]
fn committing_stage_has_a_fresh_token_and_ignores_request_callbacks() {
    check(&[
        ("stage:request", "SyncCore.Counters.Stage.request"),
        ("stage:committing", "SyncCore.Counters.Stage.committing"),
        ("stage:request:request", "true"),
        ("stage:committing:committing", "true"),
        ("stage:request:committing", "false"),
        (
            "ops:fill/u/1/8,read/v/0,ack/1/73,done/1,fail/2,ack/2/74",
            concat!(
                "0/0/fill/42/0/m/1/8/SyncCore.Counters.Stage.request;",
                "2/0/read/42/7/r/0/SyncCore.Counters.Stage.committing",
            ),
        ),
        (
            "same:fill/u/1/8,read/v/0,ack/1/73:fill/u/1/8,read/v/0,ack/1/73,done/1,fail/2,ack/2/74",
            "true",
        ),
    ]);
}

#[test]
fn confirming_the_middle_topic_preserves_other_unsettled_topics_and_their_order() {
    check(&[
        (
            &format!("keys:{REPORTS}"),
            "[42/0/m,42/7/r,42/8/p]|[42/0/m,42/8/p]|[]|[]|[]|3",
        ),
        (
            &format!("keys:{REPORTS},ack/2/81,done/3"),
            "[42/0/m,42/7/r,42/8/p]|[]|[42/8/p=1,42/0/m=1]|[42/0/m=4,42/8/p=5]|[]|6",
        ),
        (
            &format!("flow:{REPORTS},ack/2/81,done/3,fire/5,fire/4"),
            concat!(
                "timer/0/300;timer/1/1000;send/2/confirm[42/0/m,42/7/r,42/8/p];",
                "commit/3/confirm[42/0/m,42/7/r,42/8/p]/81;timer/4/1000;timer/5/1000;",
                "send/6/confirm[42/8/p];send/7/confirm[42/0/m]",
            ),
        ),
    ]);
}

#[test]
fn stepped_diagnostics_include_full_reask_and_settlement_history() {
    let topics = format!("{U}, {V}, {W}");
    let expected = format!(
        "{{ state := {{ visible := [{topics}], arriving := [], asked := [{topics}], ended := [], unsettled := [], \
         wanted := [], running := [], waiting := [], reAsk := [({W}, 1), ({U}, 1)], \
         reAskTimers := [({U}, {{ n := 4 }}), ({W}, {{ n := 5 }})], settleTimers := [({U}, {{ n := 6 }}), ({W}, {{ n := 7 }})], \
         quietTimer := none, capTimer := none, nextToken := 8 }}, effects := #[SyncCore.Counters.Effect.startTimer {{ n := 0 }} 300, \
         SyncCore.Counters.Effect.startTimer {{ n := 1 }} 1000, SyncCore.Counters.Effect.send {{ n := 2 }} \
         (SyncCore.Counters.Request.confirm [{topics}]), SyncCore.Counters.Effect.commit {{ n := 3 }} \
         (SyncCore.Counters.Plan.confirmed [{topics}] 81), SyncCore.Counters.Effect.startTimer {{ n := 4 }} 1000, \
         SyncCore.Counters.Effect.startTimer {{ n := 5 }} 1000, SyncCore.Counters.Effect.startTimer {{ n := 6 }} 30000, \
         SyncCore.Counters.Effect.startTimer {{ n := 7 }} 30000] }}"
    );
    check(&[
        (&format!("step:{SETTLE}"), &expected),
        (
            &format!("keys:{SETTLE},fire/6"),
            "[42/0/m,42/7/r,42/8/p]|[]|[42/8/p=1]|[42/0/m=4,42/8/p=5]|[42/8/p=7]|8",
        ),
        (
            &format!("keys:{SETTLE},show/v.w,fire/4,fire/6,fire/7,fire/5,no/w"),
            "[42/7/r,42/8/p]|[42/8/p]|[]|[]|[]|9",
        ),
    ]);
}

#[test]
fn diagnostics_distinguish_arriving_ended_and_unsettled_keys_during_rejection() {
    let topics = format!("{U}, {V}, {W}");
    let expected = format!(
        "{{ visible := [{topics}, {A}, {B}], arriving := [{A}, {B}], asked := [{topics}], ended := [{topics}], \
         unsettled := [{topics}], wanted := [], running := [{{ token := {{ n := 3 }}, \
         request := SyncCore.Counters.Request.confirm [{topics}], failures := 0, stage := SyncCore.Counters.Stage.committing }}], \
         waiting := [], reAsk := [], reAskTimers := [], settleTimers := [], quietTimer := some {{ n := 4 }}, \
         capTimer := some {{ n := 5 }}, nextToken := 6 }}"
    );
    check(&[
        ("state:show/u.v.w,fire/1,no/u,no/v,no/w,deny/2,show/u.v.w.a.b", &expected),
        ("flow:show/u.v.w,fire/1,no/u,no/v,no/w,deny/2,show/u.v.w.a.b,done/3,fire/0,fire/5", concat!(
            "timer/0/300;timer/1/1000;send/2/confirm[42/0/m,42/7/r,42/8/p];",
            "reject/3/confirm[42/0/m,42/7/r,42/8/p];timer/4/300;timer/5/1000;send/6/confirm[11/-/m,12/-/r]",
        )),
    ]);
}

#[test]
fn merged_retry_batch_waits_for_capacity_and_inherits_the_largest_failure_count() {
    check(&[
        (
            &format!("ops:{MIXED_RETRY}"),
            concat!(
                "11/0/fill/12/-/r/2/6/SyncCore.Counters.Stage.request;",
                "12/0/fill/13/-/p/3/7/SyncCore.Counters.Stage.request;",
                "14/2/confirm[12/-/r,11/-/m]/SyncCore.Counters.Stage.request",
            ),
        ),
        (
            &format!("flow:{MIXED_RETRY},fail/14,fire/9,fire/15,ack/16/77,done/17/b/a"),
            concat!(
            "timer/0/300;timer/1/1000;send/2/confirm[11/-/m];timer/3/200;timer/4/300;timer/5/1000;",
            "send/6/confirm[12/-/r];timer/7/200;send/8/confirm[11/-/m];timer/9/400;",
            "send/10/fill/11/-/m/1/5;send/11/fill/12/-/r/2/6;send/12/fill/13/-/p/3/7;",
            "commit/13/fill/11/-/m/1/5/0;send/14/confirm[12/-/r,11/-/m];timer/15/600;",
            "send/16/confirm[12/-/r,11/-/m];commit/17/confirm[12/-/r,11/-/m]/77;timer/18/1000",
        ),
        ),
        (
            &format!("keys:{MIXED_RETRY},fail/14,fire/9,fire/15,ack/16/77,done/17/b/a"),
            "[11/-/m,12/-/r]|[]|[12/-/r=1]|[12/-/r=18]|[]|19",
        ),
    ]);
}
