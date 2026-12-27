mod common;

const RETRIES: &str = "show/r.m,tick/0,read/r/9,fill/r/1/5,fail/2,fail/3,fail/4";
const REACTION: &str = "{ peer := 7, thread := some 8, kind := SyncCore.Counters.Kind.reaction }";
const MENTION: &str = "{ peer := 7, thread := some 8, kind := SyncCore.Counters.Kind.mention }";

#[test]
fn hiding_one_counter_prunes_only_its_confirmation_and_preserves_read_and_fill_retries() {
    let actual = common::run(
        "CounterDispatch",
        &[
            &format!("queues:{RETRIES}"),
            &format!("queues:{RETRIES},show/m,read/r/11,tick/5"),
            &format!("queues:{RETRIES},show/m,read/r/11,tick/5,tick/6,tick/7,ok/9/42"),
            &format!("queues:{RETRIES},show/-,tick/5,tick/6,tick/7"),
        ],
    );
    assert_eq!(actual, [
        "C7.8.r/topic;C7.8.m/topic;R7.8.r/9;F7.8.r/1-5||F7.8.r/1/7;R7.8.r/1/6;C7.8.r/1/5;C7.8.m/1/5",
        "F7.8.r/1-5;R7.8.r/11|request/8/1/confirm[7.8.m]|F7.8.r/1/7;R7.8.r/1/6;C7.8.m/1/-",
        "|request/8/1/confirm[7.8.m];commit/11/1/read/7.8.r/11;request/10/1/fill/7.8.r/1-5|F7.8.r/1/-;R7.8.r/1/-;C7.8.m/1/-",
        "|request/8/1/read/7.8.r/9;request/9/1/fill/7.8.r/1-5|F7.8.r/1/-;R7.8.r/1/-",
    ]);
}

#[test]
fn a_continuation_takes_the_newest_read_version_while_a_raced_fill_retains_original_bounds() {
    let actual = common::run(
        "CounterDispatch",
        &["trace:read/p/1,fill/p/10/40,read/p/8,ok/0/0,ok/1/92,more/2,done/3/p/-,more/2,deny/4"],
    );
    assert_eq!(
        actual,
        [concat!(
            "read/7.8.p/1>send/0/read/7.8.p/1;jump/7.8.p/10-40>send/1/fill/7.8.p/10-40;",
            "read/7.8.p/8>;reply/0/ok/0>commit/2/read/7.8.p/1/0;",
            "reply/1/ok/92>commit/3/filled/7.8.p/10-40/92;",
            "done/2/more>send/4/read/7.8.p/8;",
            "done/3/again[7.8.p]/ended[]>send/5/fill/7.8.p/10-40;",
            "done/2/more>;reply/4/SyncCore.RequestError.definite 400 \"BAD\">",
            "commit/6/reject/read/7.8.p/8/SyncCore.RequestError.definite 400 \"BAD\"",
        )]
    );
}

#[test]
fn same_peer_chat_and_topic_confirmations_dispatch_independent_plans_and_repeat_timers() {
    let actual = common::run("CounterDispatch", &[
        "trace:show/c.p.r.m,tick/1,stats/r/0,stats/m/0,stats/m/1,ok/2/7,done/4/p/m,tick/6,tick/5,fail/3",
        "kind:r:c", "kind:m:p", "kind:m:r", "kind:p:p",
    ]);
    assert_eq!(
        actual,
        [
            concat!(
                "show[7.-.r,7.8.p,7.8.r,7.8.m]>timer/0/300+timer/1/1000;",
                "tick/1>send/2/confirm[7.8.p,7.8.r,7.8.m]+send/3/confirm[7.-.r];",
                "stats/7.8.r/false>;stats/7.8.m/false>;stats/7.8.m/true>;",
                "reply/2/ok/7>commit/4/confirmed[7.8.p,7.8.r,7.8.m]/7;",
                "done/4/again[7.8.p]/ended[7.8.m]>timer/5/1000+timer/6/1000;",
                "tick/6>send/7/confirm[7.8.r];tick/5>send/8/confirm[7.8.p];",
                "reply/3/SyncCore.RequestError.transient>timer/9/200"
            ),
            "true",
            "false",
            "false",
            "true",
        ]
    );
}

#[test]
fn diagnostic_preserves_all_waiters_and_their_shared_confirmation_token_in_retry_order() {
    let actual = common::run("CounterDispatch", &[&format!("state:{RETRIES}")]);
    let shown = format!("[{REACTION}, {MENTION}]");
    let wanted = format!("[SyncCore.Counters.Want.confirm {REACTION}, SyncCore.Counters.Want.confirm {MENTION}, SyncCore.Counters.Want.readAll {REACTION} 9, SyncCore.Counters.Want.fill {REACTION} 1 5]");
    let wait = |slot: &str, key: &str, timer: u32| {
        format!("{{ slot := SyncCore.Counters.Slot.{slot} {key}, timer := some {{ n := {timer} }}, failures := 1 }}")
    };
    let waiting = [
        wait("fill", REACTION, 7),
        wait("readAll", REACTION, 6),
        wait("confirm", REACTION, 5),
        wait("confirm", MENTION, 5),
    ]
    .join(", ");
    assert_eq!(actual, [format!("{{ visible := {shown}, arriving := [], asked := {shown}, ended := [], unsettled := [], wanted := {wanted}, running := [], waiting := [{waiting}], reAsk := [], reAskTimers := [], settleTimers := [], quietTimer := none, capTimer := none, nextToken := 8 }}")]);
}

#[test]
fn dispatch_snapshot_keeps_a_committing_read_between_a_running_confirmation_and_a_fill() {
    let actual = common::run(
        "CounterDispatch",
        &["state:show/r.m,tick/0,read/r/9,fill/r/1/5,ok/3/99,stats/r/0,stats/m/0"],
    );
    let shown = format!("[{REACTION}, {MENTION}]");
    let op = |token: u32, request: &str, stage: &str| {
        format!("{{ token := {{ n := {token} }}, request := SyncCore.Counters.Request.{request}, failures := 0, stage := SyncCore.Counters.Stage.{stage} }}")
    };
    let running = [
        op(2, &format!("confirm {shown}"), "request"),
        op(5, &format!("readAll {REACTION} 9"), "committing"),
        op(4, &format!("fill {REACTION} 1 5"), "request"),
    ]
    .join(", ");
    assert_eq!(actual, [format!("{{ visible := {shown}, arriving := [], asked := {shown}, ended := [], unsettled := {shown}, wanted := [], running := [{running}], waiting := [], reAsk := [], reAskTimers := [], settleTimers := [], quietTimer := none, capTimer := none, nextToken := 6 }}")]);
}
