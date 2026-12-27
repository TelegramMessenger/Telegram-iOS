mod common;

#[test]
fn sched_class_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary3Sched",
        &[
            "eq:Sched.Class:5:5",
            "repr:Sched.Class:5:5",
            "argument:Sched.Class:5:5",
            "match:Sched.Class:5:5",
            "default:Sched.Class:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5",
        concat!(
            "SyncCore.Sched.Class.catchUp | SyncCore.Sched.Class.visible | ",
            "SyncCore.Sched.Class.edit | SyncCore.Sched.Class.refs | ",
            "SyncCore.Sched.Class.background | SyncCore.Sched.Class.pull"
        ),
        concat!(
            "(SyncCore.Sched.Class.catchUp) | (SyncCore.Sched.Class.visible) | ",
            "(SyncCore.Sched.Class.edit) | (SyncCore.Sched.Class.refs) | ",
            "(SyncCore.Sched.Class.background) | (SyncCore.Sched.Class.pull)"
        ),
        "catchUp,visible,edit,refs,background,pull",
        "SyncCore.Sched.Class.catchUp | SyncCore.Sched.Class.catchUp",
    ];
    assert_eq!(actual, expected);
}

#[test]
fn sched_order_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary3Sched",
        &[
            "eq:Sched.Order:5:5",
            "repr:Sched.Order:5:5",
            "argument:Sched.Order:5:5",
            "match:Sched.Order:5:5",
            "default:Sched.Order:5:5",
        ],
    );
    let expected = [
        "0/1/2/3",
        concat!(
            "SyncCore.Sched.Order.newestFirst | SyncCore.Sched.Order.oldestFirst | ",
            "SyncCore.Sched.Order.ranked | SyncCore.Sched.Order.table"
        ),
        concat!(
            "(SyncCore.Sched.Order.newestFirst) | (SyncCore.Sched.Order.oldestFirst) | ",
            "(SyncCore.Sched.Order.ranked) | (SyncCore.Sched.Order.table)"
        ),
        "newestFirst,oldestFirst,ranked,table",
        "SyncCore.Sched.Order.newestFirst | SyncCore.Sched.Order.newestFirst",
    ];
    assert_eq!(actual, expected);
}

#[test]
fn sched_requeue_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary3Sched",
        &[
            "eq:Sched.Requeue:5:5",
            "repr:Sched.Requeue:5:5",
            "argument:Sched.Requeue:5:5",
            "match:Sched.Requeue:5:5",
            "default:Sched.Requeue:5:5",
        ],
    );
    let expected = [
        "0/1/2/3",
        concat!(
            "SyncCore.Sched.Requeue.keep | SyncCore.Sched.Requeue.front | ",
            "SyncCore.Sched.Requeue.back | SyncCore.Sched.Requeue.backIfShown"
        ),
        concat!(
            "(SyncCore.Sched.Requeue.keep) | (SyncCore.Sched.Requeue.front) | ",
            "(SyncCore.Sched.Requeue.back) | (SyncCore.Sched.Requeue.backIfShown)"
        ),
        "keep,front,back,backIfShown",
        "SyncCore.Sched.Requeue.keep | SyncCore.Sched.Requeue.keep",
    ];
    assert_eq!(actual, expected);
}

#[test]
fn sched_on_definite_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary3Sched",
        &[
            "eq:Sched.OnDefinite:5:5",
            "repr:Sched.OnDefinite:5:5",
            "argument:Sched.OnDefinite:5:5",
            "match:Sched.OnDefinite:5:5",
            "default:Sched.OnDefinite:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4",
        concat!(
            "SyncCore.Sched.OnDefinite.reject | SyncCore.Sched.OnDefinite.pause 5 | ",
            "SyncCore.Sched.OnDefinite.retry | SyncCore.Sched.OnDefinite.rejectAndEnd"
        ),
        concat!(
            "(SyncCore.Sched.OnDefinite.reject) | (SyncCore.Sched.OnDefinite.pause 5) | ",
            "(SyncCore.Sched.OnDefinite.retry) | (SyncCore.Sched.OnDefinite.rejectAndEnd)"
        ),
        "reject,pause,retry,rejectAndEnd",
        "SyncCore.Sched.OnDefinite.reject | SyncCore.Sched.OnDefinite.reject",
    ];
    assert_eq!(actual, expected);
}

#[test]
fn sched_cancel_rule_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary3Sched",
        &[
            "eq:Sched.CancelRule:5:5",
            "repr:Sched.CancelRule:5:5",
            "argument:Sched.CancelRule:5:5",
            "match:Sched.CancelRule:5:5",
            "default:Sched.CancelRule:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4",
        concat!(
            "SyncCore.Sched.CancelRule.never | SyncCore.Sched.CancelRule.onUnwant 5 | ",
            "SyncCore.Sched.CancelRule.onSupersede | SyncCore.Sched.CancelRule.preemptBelow"
        ),
        concat!(
            "(SyncCore.Sched.CancelRule.never) | (SyncCore.Sched.CancelRule.onUnwant 5) | ",
            "(SyncCore.Sched.CancelRule.onSupersede) | ",
            "(SyncCore.Sched.CancelRule.preemptBelow)"
        ),
        "never,onUnwant,onSupersede,preemptBelow",
        "SyncCore.Sched.CancelRule.never | SyncCore.Sched.CancelRule.never",
    ];
    assert_eq!(actual, expected);
}

#[test]
fn sched_ladder_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary3Sched",
        &[
            "eq:Sched.Ladder:5:5",
            "repr:Sched.Ladder:5:5",
            "argument:Sched.Ladder:5:5",
            "default:Sched.Ladder:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4",
        concat!(
            "{ steps := [5], settleMillis := 6 } | { steps := [], settleMillis := 6 } | ",
            "{ steps := [5, 6, 5], settleMillis := 6 }"
        ),
        concat!(
            "{ steps := [5], settleMillis := 6 } | { steps := [], settleMillis := 6 } | ",
            "{ steps := [5, 6, 5], settleMillis := 6 }"
        ),
        "{ steps := [], settleMillis := 0 } | { steps := [], settleMillis := 0 }",
    ];
    assert_eq!(actual, expected);
}

#[test]
fn sched_policy_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary3Sched",
        &[
            "eq:Sched.Policy:5:5",
            "repr:Sched.Policy:5:5",
            "argument:Sched.Policy:5:5",
            "default:Sched.Policy:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6/7/8/9/10/11/12/13/14/15/16/17/18/19/20/21/22",
        concat!(
            "{ cls := SyncCore.Sched.Class.catchUp, group := 6, limit := 7, perKey := true, ",
            "order := SyncCore.Sched.Order.newestFirst, ",
            "requeue := SyncCore.Sched.Requeue.keep, ",
            "onDefinite := SyncCore.Sched.OnDefinite.pause 11, ",
            "cancel := SyncCore.Sched.CancelRule.onUnwant 12, delay := 13, ",
            "settle := some (14, 15), lease := some 15, reask := some { steps := [16], ",
            "settleMillis := 17 }, period := some 17, idleOnly := true, ",
            "cooldown := some 19 } | { cls := SyncCore.Sched.Class.catchUp, group := 6, ",
            "limit := 7, perKey := false, order := SyncCore.Sched.Order.newestFirst, ",
            "requeue := SyncCore.Sched.Requeue.keep, ",
            "onDefinite := SyncCore.Sched.OnDefinite.pause 11, ",
            "cancel := SyncCore.Sched.CancelRule.onUnwant 12, delay := 13, settle := none, ",
            "lease := none, reask := none, period := none, idleOnly := false, ",
            "cooldown := none }"
        ),
        concat!(
            "{ cls := SyncCore.Sched.Class.catchUp, group := 6, limit := 7, perKey := true, ",
            "order := SyncCore.Sched.Order.newestFirst, ",
            "requeue := SyncCore.Sched.Requeue.keep, ",
            "onDefinite := SyncCore.Sched.OnDefinite.pause 11, ",
            "cancel := SyncCore.Sched.CancelRule.onUnwant 12, delay := 13, ",
            "settle := some (14, 15), lease := some 15, reask := some { steps := [16], ",
            "settleMillis := 17 }, period := some 17, idleOnly := true, ",
            "cooldown := some 19 } | { cls := SyncCore.Sched.Class.catchUp, group := 6, ",
            "limit := 7, perKey := false, order := SyncCore.Sched.Order.newestFirst, ",
            "requeue := SyncCore.Sched.Requeue.keep, ",
            "onDefinite := SyncCore.Sched.OnDefinite.pause 11, ",
            "cancel := SyncCore.Sched.CancelRule.onUnwant 12, delay := 13, settle := none, ",
            "lease := none, reask := none, period := none, idleOnly := false, ",
            "cooldown := none }"
        ),
        concat!(
            "{ cls := SyncCore.Sched.Class.catchUp, group := 0, limit := 0, perKey := false, ",
            "order := SyncCore.Sched.Order.newestFirst, ",
            "requeue := SyncCore.Sched.Requeue.keep, ",
            "onDefinite := SyncCore.Sched.OnDefinite.reject, ",
            "cancel := SyncCore.Sched.CancelRule.never, delay := 0, settle := none, ",
            "lease := none, reask := none, period := none, idleOnly := false, ",
            "cooldown := none } | { cls := SyncCore.Sched.Class.catchUp, group := 0, ",
            "limit := 0, perKey := false, order := SyncCore.Sched.Order.newestFirst, ",
            "requeue := SyncCore.Sched.Requeue.keep, ",
            "onDefinite := SyncCore.Sched.OnDefinite.reject, ",
            "cancel := SyncCore.Sched.CancelRule.never, delay := 0, settle := none, ",
            "lease := none, reask := none, period := none, idleOnly := false, ",
            "cooldown := none }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn sched_queued_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary3Sched",
        &[
            "eq:Sched.Queued:5:5",
            "repr:Sched.Queued:5:5",
            "argument:Sched.Queued:5:5",
        ],
    );
    let expected = [
        "0/1/2",
        "{ key := 12, want := 13 }",
        "{ key := 12, want := 13 }",
    ];
    assert_eq!(actual, expected);
}

#[test]
fn sched_stage_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary3Sched",
        &[
            "eq:Sched.Stage:5:5",
            "repr:Sched.Stage:5:5",
            "argument:Sched.Stage:5:5",
            "match:Sched.Stage:5:5",
            "default:Sched.Stage:5:5",
        ],
    );
    let expected = [
        "0/1/2",
        "SyncCore.Sched.Stage.at 5 | SyncCore.Sched.Stage.committing",
        "(SyncCore.Sched.Stage.at 5) | (SyncCore.Sched.Stage.committing)",
        "at,committing",
        "SyncCore.Sched.Stage.at 0 | SyncCore.Sched.Stage.at 0",
    ];
    assert_eq!(actual, expected);
}

#[test]
fn sched_outcome_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary3Sched",
        &[
            "eq:Sched.Outcome:5:5",
            "repr:Sched.Outcome:5:5",
            "argument:Sched.Outcome:5:5",
            "match:Sched.Outcome:5:5",
            "default:Sched.Outcome:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6/7/8/9",
        concat!(
            "SyncCore.Sched.Outcome.next 5 | SyncCore.Sched.Outcome.commit | ",
            "SyncCore.Sched.Outcome.done | SyncCore.Sched.Outcome.again (some 12) true | ",
            "SyncCore.Sched.Outcome.again none false | SyncCore.Sched.Outcome.transient | ",
            "SyncCore.Sched.Outcome.definite"
        ),
        concat!(
            "(SyncCore.Sched.Outcome.next 5) | (SyncCore.Sched.Outcome.commit) | ",
            "(SyncCore.Sched.Outcome.done) | (SyncCore.Sched.Outcome.again (some 12) true) | ",
            "(SyncCore.Sched.Outcome.again none false) | ",
            "(SyncCore.Sched.Outcome.transient) | (SyncCore.Sched.Outcome.definite)"
        ),
        "next,commit,done,again,transient,definite",
        "SyncCore.Sched.Outcome.next 0 | SyncCore.Sched.Outcome.next 0",
    ];
    assert_eq!(actual, expected);
}

#[test]
fn sched_input_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary3Sched",
        &[
            "eq:Sched.Input:5:5",
            "repr:Sched.Input:5:5",
            "argument:Sched.Input:5:5",
            "match:Sched.Input:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6/7/8/9/10/11/12/13/14/15/16/17/18/19/20/21/22/23/24",
        concat!(
            "SyncCore.Sched.Input.want 12 13 | SyncCore.Sched.Input.unwant 12 | ",
            "SyncCore.Sched.Input.answered { n := 5 } (SyncCore.Sched.Stage.at 6) (SyncCore.Sched.Outcome.next 7) | ",
            "SyncCore.Sched.Input.timerFired { n := 5 } | ",
            "SyncCore.Sched.Input.hold (SyncCore.Sched.Class.catchUp) true | ",
            "SyncCore.Sched.Input.hold (SyncCore.Sched.Class.catchUp) false | ",
            "SyncCore.Sched.Input.timer 12 6 | SyncCore.Sched.Input.withdraw 12 | ",
            "SyncCore.Sched.Input.dropSlot 12 | SyncCore.Sched.Input.clearCooldown 12"
        ),
        concat!(
            "(SyncCore.Sched.Input.want 12 13) | (SyncCore.Sched.Input.unwant 12) | ",
            "(SyncCore.Sched.Input.answered { n := 5 } (SyncCore.Sched.Stage.at 6) (SyncCore.Sched.Outcome.next 7)) | ",
            "(SyncCore.Sched.Input.timerFired { n := 5 }) | ",
            "(SyncCore.Sched.Input.hold (SyncCore.Sched.Class.catchUp) true) | ",
            "(SyncCore.Sched.Input.hold (SyncCore.Sched.Class.catchUp) false) | ",
            "(SyncCore.Sched.Input.timer 12 6) | (SyncCore.Sched.Input.withdraw 12) | ",
            "(SyncCore.Sched.Input.dropSlot 12) | (SyncCore.Sched.Input.clearCooldown 12)"
        ),
        "want,unwant,answered,timerFired,hold,timer,withdraw,dropSlot,clearCooldown",
    ];
    assert_eq!(actual, expected);
}

#[test]
fn sched_effect_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary3Sched",
        &[
            "eq:Sched.Effect:5:5",
            "repr:Sched.Effect:5:5",
            "argument:Sched.Effect:5:5",
            "match:Sched.Effect:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6/7/8/9/10/11/12/13/14/15/16/17/18/19/20/21/22/23",
        concat!(
            "SyncCore.Sched.Effect.send { n := 5 } 13 14 [{ key := 15, want := 16 }] | ",
            "SyncCore.Sched.Effect.send { n := 5 } 13 14 [] | ",
            "SyncCore.Sched.Effect.send { n := 5 } 13 14 [{ key := 15, want := 16 }, ",
            "{ key := 16, want := 16 }, { key := 15, want := 16 }] | ",
            "SyncCore.Sched.Effect.advanced { n := 5 } { n := 6 } 14 | ",
            "SyncCore.Sched.Effect.cancel { n := 5 } | ",
            "SyncCore.Sched.Effect.startTimer { n := 5 } 6 | ",
            "SyncCore.Sched.Effect.ended 12 13 (SyncCore.Sched.Outcome.next 7) | ",
            "SyncCore.Sched.Effect.fired { n := 5 } 13"
        ),
        concat!(
            "(SyncCore.Sched.Effect.send { n := 5 } 13 14 [{ key := 15, want := 16 }]) | ",
            "(SyncCore.Sched.Effect.send { n := 5 } 13 14 []) | ",
            "(SyncCore.Sched.Effect.send { n := 5 } 13 14 [{ key := 15, want := 16 }, ",
            "{ key := 16, want := 16 }, { key := 15, want := 16 }]) | ",
            "(SyncCore.Sched.Effect.advanced { n := 5 } { n := 6 } 14) | ",
            "(SyncCore.Sched.Effect.cancel { n := 5 }) | ",
            "(SyncCore.Sched.Effect.startTimer { n := 5 } 6) | ",
            "(SyncCore.Sched.Effect.ended 12 13 (SyncCore.Sched.Outcome.next 7)) | ",
            "(SyncCore.Sched.Effect.fired { n := 5 } 13)"
        ),
        "send,advanced,cancel,startTimer,ended,fired",
    ];
    assert_eq!(actual, expected);
}

#[test]
fn sched_running_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary3Sched",
        &[
            "eq:Sched.Running:5:5",
            "repr:Sched.Running:5:5",
            "argument:Sched.Running:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6/7/8/9/10",
        concat!(
            "{ token := { n := 5 }, key := 13, want := 14, others := [{ key := 15, ",
            "want := 16 }], failures := 9, stage := SyncCore.Sched.Stage.at 10, ",
            "expired := true } | { token := { n := 5 }, key := 13, want := 14, others := [], ",
            "failures := 9, stage := SyncCore.Sched.Stage.at 10, expired := false } | ",
            "{ token := { n := 5 }, key := 13, want := 14, others := [{ key := 15, ",
            "want := 16 }, { key := 16, want := 16 }, { key := 15, want := 16 }], ",
            "failures := 9, stage := SyncCore.Sched.Stage.at 10, expired := true }"
        ),
        concat!(
            "{ token := { n := 5 }, key := 13, want := 14, others := [{ key := 15, ",
            "want := 16 }], failures := 9, stage := SyncCore.Sched.Stage.at 10, ",
            "expired := true } | { token := { n := 5 }, key := 13, want := 14, others := [], ",
            "failures := 9, stage := SyncCore.Sched.Stage.at 10, expired := false } | ",
            "{ token := { n := 5 }, key := 13, want := 14, others := [{ key := 15, ",
            "want := 16 }, { key := 16, want := 16 }, { key := 15, want := 16 }], ",
            "failures := 9, stage := SyncCore.Sched.Stage.at 10, expired := true }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn sched_waiting_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary3Sched",
        &[
            "eq:Sched.Waiting:5:5",
            "repr:Sched.Waiting:5:5",
            "argument:Sched.Waiting:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5",
        concat!(
            "{ key := 12, timer := some { n := 6 }, failures := 7, cooldown := true } | ",
            "{ key := 12, timer := none, failures := 7, cooldown := false }"
        ),
        concat!(
            "{ key := 12, timer := some { n := 6 }, failures := 7, cooldown := true } | ",
            "{ key := 12, timer := none, failures := 7, cooldown := false }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn sched_state_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary3Sched",
        &[
            "eq:Sched.State:5:5",
            "repr:Sched.State:5:5",
            "argument:Sched.State:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4/5/6/7/8/9/10/11/12/13/14/15/16",
        concat!(
            "{ queue := [{ key := 12, want := 13 }], running := [{ token := { n := 6 }, ",
            "key := 14, want := 15, others := [{ key := 16, want := 17 }], failures := 10, ",
            "stage := SyncCore.Sched.Stage.committing, expired := true }], ",
            "waiting := [{ key := 14, timer := some { n := 8 }, failures := 9, ",
            "cooldown := true }], timers := [({ n := 8 }, 16)], ",
            "held := [SyncCore.Sched.Class.catchUp], nextToken := 10 } | { queue := [], ",
            "running := [], waiting := [], timers := [], held := [], nextToken := 10 } | ",
            "{ queue := [{ key := 12, want := 13 }, { key := 13, want := 13 }, { key := 12, ",
            "want := 13 }], running := [{ token := { n := 6 }, key := 14, want := 15, ",
            "others := [{ key := 16, want := 17 }], failures := 10, ",
            "stage := SyncCore.Sched.Stage.committing, expired := true }, ",
            "{ token := { n := 7 }, key := 14, want := 15, others := [{ key := 16, ",
            "want := 17 }], failures := 10, stage := SyncCore.Sched.Stage.committing, ",
            "expired := true }, { token := { n := 6 }, key := 14, want := 15, ",
            "others := [{ key := 16, want := 17 }], failures := 10, ",
            "stage := SyncCore.Sched.Stage.committing, expired := true }], ",
            "waiting := [{ key := 14, timer := some { n := 8 }, failures := 9, ",
            "cooldown := true }, { key := 15, timer := some { n := 8 }, failures := 9, ",
            "cooldown := true }, { key := 14, timer := some { n := 8 }, failures := 9, ",
            "cooldown := true }], timers := [({ n := 8 }, 16), ({ n := 9 }, 16), ",
            "({ n := 8 }, 16)], held := [SyncCore.Sched.Class.catchUp, ",
            "SyncCore.Sched.Class.visible, SyncCore.Sched.Class.catchUp], nextToken := 10 }"
        ),
        concat!(
            "{ queue := [{ key := 12, want := 13 }], running := [{ token := { n := 6 }, ",
            "key := 14, want := 15, others := [{ key := 16, want := 17 }], failures := 10, ",
            "stage := SyncCore.Sched.Stage.committing, expired := true }], ",
            "waiting := [{ key := 14, timer := some { n := 8 }, failures := 9, ",
            "cooldown := true }], timers := [({ n := 8 }, 16)], ",
            "held := [SyncCore.Sched.Class.catchUp], nextToken := 10 } | { queue := [], ",
            "running := [], waiting := [], timers := [], held := [], nextToken := 10 } | ",
            "{ queue := [{ key := 12, want := 13 }, { key := 13, want := 13 }, { key := 12, ",
            "want := 13 }], running := [{ token := { n := 6 }, key := 14, want := 15, ",
            "others := [{ key := 16, want := 17 }], failures := 10, ",
            "stage := SyncCore.Sched.Stage.committing, expired := true }, ",
            "{ token := { n := 7 }, key := 14, want := 15, others := [{ key := 16, ",
            "want := 17 }], failures := 10, stage := SyncCore.Sched.Stage.committing, ",
            "expired := true }, { token := { n := 6 }, key := 14, want := 15, ",
            "others := [{ key := 16, want := 17 }], failures := 10, ",
            "stage := SyncCore.Sched.Stage.committing, expired := true }], ",
            "waiting := [{ key := 14, timer := some { n := 8 }, failures := 9, ",
            "cooldown := true }, { key := 15, timer := some { n := 8 }, failures := 9, ",
            "cooldown := true }, { key := 14, timer := some { n := 8 }, failures := 9, ",
            "cooldown := true }], timers := [({ n := 8 }, 16), ({ n := 9 }, 16), ",
            "({ n := 8 }, 16)], held := [SyncCore.Sched.Class.catchUp, ",
            "SyncCore.Sched.Class.visible, SyncCore.Sched.Class.catchUp], nextToken := 10 }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn sched_stepped_identity_printing_and_dispatch() {
    let actual = common::run(
        "Boundary3Sched",
        &[
            "eq:Sched.Stepped:5:5",
            "repr:Sched.Stepped:5:5",
            "argument:Sched.Stepped:5:5",
        ],
    );
    let expected = [
        "0/1/2/3/4",
        concat!(
            "{ state := { queue := [{ key := 12, want := 13 }], ",
            "running := [{ token := { n := 6 }, key := 14, want := 15, ",
            "others := [{ key := 16, want := 17 }], failures := 10, ",
            "stage := SyncCore.Sched.Stage.committing, expired := true }], ",
            "waiting := [{ key := 14, timer := some { n := 8 }, failures := 9, ",
            "cooldown := true }], timers := [({ n := 8 }, 16)], ",
            "held := [SyncCore.Sched.Class.catchUp], nextToken := 10 }, ",
            "effects := #[SyncCore.Sched.Effect.send { n := 6 } 14 15 [{ key := 16, ",
            "want := 17 }]] } | { state := { queue := [{ key := 12, want := 13 }], ",
            "running := [{ token := { n := 6 }, key := 14, want := 15, ",
            "others := [{ key := 16, want := 17 }], failures := 10, ",
            "stage := SyncCore.Sched.Stage.committing, expired := true }], ",
            "waiting := [{ key := 14, timer := some { n := 8 }, failures := 9, ",
            "cooldown := true }], timers := [({ n := 8 }, 16)], ",
            "held := [SyncCore.Sched.Class.catchUp], nextToken := 10 }, effects := #[] } | ",
            "{ state := { queue := [{ key := 12, want := 13 }], ",
            "running := [{ token := { n := 6 }, key := 14, want := 15, ",
            "others := [{ key := 16, want := 17 }], failures := 10, ",
            "stage := SyncCore.Sched.Stage.committing, expired := true }], ",
            "waiting := [{ key := 14, timer := some { n := 8 }, failures := 9, ",
            "cooldown := true }], timers := [({ n := 8 }, 16)], ",
            "held := [SyncCore.Sched.Class.catchUp], nextToken := 10 }, ",
            "effects := #[SyncCore.Sched.Effect.send { n := 6 } 14 15 [{ key := 16, ",
            "want := 17 }], SyncCore.Sched.Effect.send { n := 7 } 14 15 [{ key := 16, ",
            "want := 17 }], SyncCore.Sched.Effect.send { n := 6 } 14 15 [{ key := 16, ",
            "want := 17 }]] }"
        ),
        concat!(
            "{ state := { queue := [{ key := 12, want := 13 }], ",
            "running := [{ token := { n := 6 }, key := 14, want := 15, ",
            "others := [{ key := 16, want := 17 }], failures := 10, ",
            "stage := SyncCore.Sched.Stage.committing, expired := true }], ",
            "waiting := [{ key := 14, timer := some { n := 8 }, failures := 9, ",
            "cooldown := true }], timers := [({ n := 8 }, 16)], ",
            "held := [SyncCore.Sched.Class.catchUp], nextToken := 10 }, ",
            "effects := #[SyncCore.Sched.Effect.send { n := 6 } 14 15 [{ key := 16, ",
            "want := 17 }]] } | { state := { queue := [{ key := 12, want := 13 }], ",
            "running := [{ token := { n := 6 }, key := 14, want := 15, ",
            "others := [{ key := 16, want := 17 }], failures := 10, ",
            "stage := SyncCore.Sched.Stage.committing, expired := true }], ",
            "waiting := [{ key := 14, timer := some { n := 8 }, failures := 9, ",
            "cooldown := true }], timers := [({ n := 8 }, 16)], ",
            "held := [SyncCore.Sched.Class.catchUp], nextToken := 10 }, effects := #[] } | ",
            "{ state := { queue := [{ key := 12, want := 13 }], ",
            "running := [{ token := { n := 6 }, key := 14, want := 15, ",
            "others := [{ key := 16, want := 17 }], failures := 10, ",
            "stage := SyncCore.Sched.Stage.committing, expired := true }], ",
            "waiting := [{ key := 14, timer := some { n := 8 }, failures := 9, ",
            "cooldown := true }], timers := [({ n := 8 }, 16)], ",
            "held := [SyncCore.Sched.Class.catchUp], nextToken := 10 }, ",
            "effects := #[SyncCore.Sched.Effect.send { n := 6 } 14 15 [{ key := 16, ",
            "want := 17 }], SyncCore.Sched.Effect.send { n := 7 } 14 15 [{ key := 16, ",
            "want := 17 }], SyncCore.Sched.Effect.send { n := 6 } 14 15 [{ key := 16, ",
            "want := 17 }]] }"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn generic_queries_read_slots_backoffs_groups_and_classes() {
    let actual = common::run("Boundary3Sched", &["read:5"]);
    let expected = [concat!(
        "20 [true, false] [false, true] [0/0/0, 1/1/2, 0/1/3, 1/1/2] [true, ",
        "false] [true, true, false] [true, false, true] [3, 1, 0] [33:-f1,80:6f0c] [1, ",
        "1, 0] [52:9,60:8] [true, true, false, true, true]"
    )];
    assert_eq!(actual, expected);
}

#[test]
fn generic_choice_respects_readiness_and_each_group_order() {
    let actual = common::run("Boundary3Sched", &["choose:5"]);
    let expected = [concat!(
        "[false, false, false, false, true, false] [1:5, 4:2, 2:2, 4:2, none] [none, ",
        "10:3, 32:1]"
    )];
    assert_eq!(actual, expected);
}

#[test]
fn generic_starts_batch_wants_take_leases_and_fill_free_slots() {
    let actual = common::run("Boundary3Sched", &["start:5"]);
    let expected = [concat!(
        "q[] r[20:40:6+[21:4,10:3]f2a0] w[21:-f2,40:-f1] t[] h[] n21 > send(20,40,6,",
        "[21:4,10:3]) ; q[40:6,21:4,10:3] r[20:40:6+[21:4,10:3]f2a0] w[21:-f2,",
        "40:-f1] t[] h[] n21 > send(20,40,6,[21:4,",
        "10:3]) ; q[] r[20:21:4+[]f0a0] w[] t[] h[] n21 > send(20,21,4,[]) timer(20,",
        "70) ; q[21:4,",
        "32:1] r[] w[] t[] h[] n20 ; q[21:4] r[20:32:1+[]f0a0] w[] t[] h[] n21 > send(20,",
        "32,1,[]) ; q[] r[20:32:1+[]f0a0,21:21:4+[]f0a0] w[] t[] h[] n22 > send(20,32,1,",
        "[]) send(21,21,4,[]) timer(21,70)"
    )];
    assert_eq!(actual, expected);
}

#[test]
fn generic_requeue_places_wants_by_policy_and_drops_the_job_backoffs() {
    let actual = common::run("Boundary3Sched", &["requeue:5"]);
    let expected = [concat!(
        "[10:1,20:203] [10:1,20:2,30:3] [30:3,10:1,20:2] [90:1,10:5,80:6] [80:6,11:5,",
        "90:1] [90:1,12:5,80:6] [90:1] [90:1] [90:1,13:5,80:6] [25:3f2]"
    )];
    assert_eq!(actual, expected);
}

#[test]
fn generic_wants_merge_delay_supersede_and_preempt() {
    let actual = common::run("Boundary3Sched", &["want:5"]);
    let expected = [
        concat!(
            "[true, true, false] ; q[10:503,20:4] r[] w[] t[] h[] n20 ; q[10:3,20:4,",
            "30:5] r[] w[] t[] h[] n20 ; q[20:4,",
            "11:503] r[] w[] t[] h[] n20 ; q[41:5] r[] w[41:20f2,",
            "50:9f1] t[] h[] n21 > timer(20,50) ; q[51:5] r[] w[40:-f2,",
            "50:9f1] t[] h[] n20 ; [2, 2, -, -, ",
            "-] ; q[] r[3:14:4+[]f0a0] w[] t[] h[] n20 ; q[10:3] r[1:11:7+[]f0a0] w[] t[] h[] n20 ; q[11:509] r[] w[11:20f0] t[] h[] n21 > cancel(2) timer(20,",
            "50) ; q[12:6] r[] w[] t[] h[] n20 > cancel(2) ; q[10:5] r[] w[] t[] h[] n20"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn generic_departures_cancel_only_what_policy_and_stage_allow() {
    let actual = common::run("Boundary3Sched", &["leave:5"]);
    let expected = [
        concat!(
            "q[20:4] r[1:10:1+[]f0a0,2:11:2+[]f0a0,",
            "3:12:3+[]f0c] w[] t[] h[] n20 ; q[20:4] r[1:10:1+[]f0a0,2:11:2+[]f0a0,",
            "3:12:3+[]f0c] w[15:3f1] t[] h[] n20 ; q[10:3,20:4] r[1:10:1+[]f0a0,",
            "3:12:3+[]f0c] w[] t[] h[] n20 > cancel(2) ; q[10:3,20:4] r[1:10:1+[]f0a0,",
            "2:11:2+[]f0a0,3:12:3+[]f0c] w[] t[] h[] n20 ; q[10:3,20:4] r[1:10:1+[]f0a0,",
            "2:11:2+[]f0a0,3:12:3+[]f0c] w[15:3f1,16:-f2] t[] h[] n20 ; q[] r[] w[17:4f0c,",
            "25:-f1] t[] h[] n20 > cancel(2) ; q[] r[1:10:1+[]f0a0] w[] t[] h[] n20 ; q[] r[3:12:3+[]f0c] w[] t[] h[] n20 ; q[] r[2:11:2+[]f0a0] w[15:3f1,",
            "17:4f0c,25:-f1] t[] h[] n20 ; q[] r[] w[] t[] h[0,",
            "1] n20 ; q[] r[] w[] t[] h[0] n20 ; q[] r[] w[] t[] h[] n20 ; q[] r[] w[] t[20:10] h[] n21 > timer(20,",
            "40)"
        ),
    ];
    assert_eq!(actual, expected);
}

#[test]
fn generic_job_endings_advance_cool_back_off_and_ask_again() {
    let actual = common::run("Boundary3Sched", &["finish:5"]);
    let expected = [concat!(
        "q[10:9,80:1,30:2] r[2:10:5+[80:6]f0a0,20:11:5+[]f0c] w[15:3f1,16:-f2,85:-f1,",
        "25:-f1] t[] h[] n21 > advanced(4,20,11) ; q[10:9,80:1,",
        "30:2] r[4:11:5+[]f0a0] w[15:3f1,25:-f1] t[] h[] n20 > ended(10,5,",
        "done) ; q[30:2] r[4:11:5+[]f0a0] w[15:3f1,25:-f1] t[] h[] n20 > ended(10,5,",
        "done) ; q[10:9,80:1,30:2] r[4:11:5+[]f0a0] w[15:3f1,",
        "25:-f1] t[] h[] n20 > ended(10,5,done) ; q[10:9,80:1,",
        "30:2] r[2:10:5+[80:6]f0a0] w[11:20f0c,85:-f1,25:-f1] t[] h[] n21 > ended(11,5,",
        "done) timer(20,90) ; q[30:1,10:5,80:6] r[] w[10:20f3,80:20f3,",
        "25:-f1] t[] h[] n21 > timer(20,600) ; q[80:6,11:5,30:1] r[] w[11:20f3,80:20f3,",
        "25:-f1] t[] h[] n21 > timer(20,",
        "600) ; q[10:5] r[] w[10:20f31] t[] h[] n21 > timer(20,5000) ; q[30:1,10:7,",
        "80:6] r[] w[25:-f1] t[] h[] n20 ; q[30:1,10:5,80:6] r[] w[11:-f9,",
        "25:-f1] t[] h[] n20"
    )];
    assert_eq!(actual, expected);
}

#[test]
fn generic_answers_apply_each_outcome_to_the_named_stage_only() {
    let actual = common::run("Boundary3Sched", &["answer:5"]);
    let expected = [concat!(
        "q[30:1] r[] w[25:-f1] t[] h[] n20 > ended(10,5,",
        "definite) ; q[30:1] r[] w[11:20f0,25:-f1] t[] h[] n21 > ended(11,5,",
        "definite) timer(20,30) ; q[30:1,12:5,80:6] r[] w[12:20f3,80:20f3,",
        "25:-f1] t[] h[] n21 > timer(20,",
        "600) ; q[30:1] r[] w[25:-f1] t[] h[] n20 > ended(13,5,",
        "definite) ; q[30:1] r[20:10:5+[80:6]f2a3] w[11:-f9,",
        "25:-f1] t[] h[] n21 > advanced(2,20,10) ; q[30:1] r[20:10:5+[80:6]f2c] w[11:-f9,",
        "25:-f1] t[] h[] n21 > advanced(2,20,",
        "10) ; q[30:1] r[] w[25:-f1] t[] h[] n20 > ended(10,5,done) ; q[30:1,10:7,",
        "80:6] r[] w[25:-f1] t[] h[] n20 ; q[30:1,10:5,80:6] r[] w[10:20f3,80:20f3,",
        "25:-f1] t[] h[] n21 > timer(20,",
        "600) ; q[30:1] r[] w[25:-f1] t[] h[] n20 > ended(10,5,",
        "definite) ; q[30:1] r[] w[25:-f1] t[] h[] n20 > ended(10,5,",
        "done) ; q[30:1] r[2:10:5+[80:6]f2a0] w[11:-f9,",
        "25:-f1] t[] h[] n20 ; q[30:1] r[2:10:5+[80:6]f2a0] w[11:-f9,25:-f1] t[] h[] n20"
    )];
    assert_eq!(actual, expected);
}

#[test]
fn generic_timers_clear_backoffs_fire_domain_timers_and_expire_leases() {
    let actual = common::run("Boundary3Sched", &["timer:5"]);
    let expected = [concat!(
        "q[40:1] r[6:11:1+[]f0a0,7:10:2+[]f0a0] w[15:-f1,40:-f2,",
        "50:-f4] t[8:90] h[] n20 ; q[40:1] r[6:11:1+[]f0a0,",
        "7:10:2+[]f0a0] w[40:-f2] t[8:90] h[] n20 ; q[40:1] r[6:11:1+[]f0a0,",
        "7:10:2+[]f0a0] w[15:3f1,25:3f0c,40:3f2,50:-f4] t[] h[] n20 > fired(8,",
        "90) ; q[40:1] r[6:11:1+[]f0a0x,7:10:2+[]f0a0] w[15:3f1,25:3f0c,40:3f2,",
        "50:-f4] t[8:90] h[] n20 ; q[40:1] r[6:11:1+[]f0a0,7:10:2+[]f0a0] w[15:3f1,",
        "25:3f0c,40:3f2,50:-f4] t[8:90] h[] n20 ; q[40:1] r[6:11:1+[]f0a0,",
        "7:10:2+[]f0a0] w[15:3f1,25:3f0c,40:3f2,50:-f4] t[8:90] h[] n20"
    )];
    assert_eq!(actual, expected);
}

#[test]
fn generic_apply_never_starts_while_step_and_step_all_do() {
    let actual = common::run("Boundary3Sched", &["drive:5"]);
    let expected = [
        concat!(
            "q[] r[] w[] t[] h[] n0 ; q[] r[] w[] t[] h[] n20 ; q[] r[] w[] t[] h[] n21 > cancel(1) cancel(2) ; q[10:5] r[] w[] t[] h[] n20 ; q[] r[] w[] t[] h[] n20 ; q[] r[] w[] t[] h[] n20 ; q[] r[] w[] t[] h[] n20 ; q[] r[] w[] t[] h[1] n20 ; q[] r[] w[] t[20:10] h[] n21 > timer(20,",
            "40) ; q[20:6] r[] w[] t[] h[] n20 ; q[] r[] w[] t[] h[] n20 > cancel(2) ; q[] r[] w[16:-f1,",
            "25:-f0c] t[] h[] n20 ; q[] r[20:10:5+[]f0a0] w[] t[] h[] n21 > send(20,10,5,",
            "[]) ; q[30:7] r[20:10:5+[]f0a0,21:20:6+[]f0a0] w[] t[] h[] n22 > send(20,10,5,",
            "[]) send(21,20,6,[])"
        ),
    ];
    assert_eq!(actual, expected);
}
