mod common;

fn check(cases: &[(&str, &str)]) {
    let inputs: Vec<_> = cases.iter().map(|case| case.0).collect();
    let actual = common::run("PriorityDiagnostics", &inputs);
    for ((input, expected), observed) in cases.iter().zip(actual) {
        assert_eq!(observed, *expected, "{input}");
    }
}

#[test]
fn priority_diagnostics_preserve_policy_and_ordered_first_page_fields() {
    check(&[
        ("policy:extension/18446744073709551616", "{ kind := SyncCore.Priority.PolicyKind.notificationExtension, capMillis := 18446744073709551616 }"),
        ("pinput:page/4.2/1/2.9", "SyncCore.Priority.Input.firstPage [{ id := 4 }, { id := 2 }] true [{ id := 2 }, { id := 9 }]"),
        ("pinput:pending/0.18446744073709551616", "SyncCore.Priority.Input.pending [{ id := 0 }, { id := 18446744073709551616 }]"),
        ("pinput:fire/0", "SyncCore.Priority.Input.timerFired { n := 0 }"),
        ("pstate:main/19;begin,page/4.2.4/1/2.9,end", concat!(
            "{ policy := { kind := SyncCore.Priority.PolicyKind.mainApp, capMillis := 19 }, ",
            "phase := SyncCore.Priority.Status.catchingUp, committed := true, known := true, ",
            "firstPage := [{ id := 4 }, { id := 2 }, { id := 4 }], holeAbove := true, ",
            "pending := [{ id := 2 }, { id := 9 }], held := true, timer := some { n := 0 }, nextToken := 1 }",
        )),
        ("pstate:extension/2;begin,page/0/1/0,pending/0,idle,fire/0", concat!(
            "{ policy := { kind := SyncCore.Priority.PolicyKind.notificationExtension, capMillis := 2 }, ",
            "phase := SyncCore.Priority.Status.catchingUp, committed := false, known := false, ",
            "firstPage := [], holeAbove := false, pending := [], held := false, timer := none, nextToken := 0 }",
        )),
    ]);
}

#[test]
fn priority_identity_keeps_page_order_and_distinguishes_release_causes() {
    check(&[
        ("policy:main/5:main/5", "true"),
        ("policy:main/5:main/6", "false"),
        ("policy:main/5:extension/5", "false"),
        ("pinput:page/4.2/1/2.9:page/4.2/1/2.9", "true"),
        ("pinput:page/4.2/1/2.9:page/2.4/1/2.9", "false"),
        ("pinput:page/4.2/1/2.9:page/4.2/0/2.9", "false"),
        ("pinput:page/4.2/1/2.9:page/4.2/1/9.2", "false"),
        ("pinput:fire/0:fire/1", "false"),
        ("pinput:end:idle", "false"),
        ("pstate:main/9;-:main/9;page/-/0/-", "false"),
        ("pstate:main/9;page/2.7/0/-:main/9;page/7.2/0/-", "false"),
        ("pstate:main/9;pending/2.7:main/9;pending/7.2", "false"),
        ("pstate:main/9;begin,end:main/9;begin,end,begin", "false"),
        ("pstate:main/9;begin:main/9;begin,fire/0,begin", "false"),
        (
            "pstate:main/9;begin,page/-/0/-,end,fire/0:main/9;begin,page/-/0/-,fire/0,end",
            "true",
        ),
        (
            "pstep:main/9;begin,page/-/0/-,end,fire/0:main/9;begin,page/-/0/-,fire/0,end",
            "false",
        ),
        (
            "pstep:main/9;begin,page/-/0/-,end:main/9;begin,page/-/0/-,end,fire/0",
            "true",
        ),
    ]);
}

#[test]
fn priority_emits_status_before_holding_a_new_chain_and_ignores_the_old_timer() {
    check(&[
        ("pstep:main/2;begin,page/-/0/-,end,begin,fire/0,fire/1,idle", concat!(
            "{ state := { policy := { kind := SyncCore.Priority.PolicyKind.mainApp, capMillis := 2 }, ",
            "phase := SyncCore.Priority.Status.idle, committed := true, known := true, firstPage := [], ",
            "holeAbove := false, pending := [], held := false, timer := none, nextToken := 2 }, effects := #[",
            "SyncCore.Priority.Effect.hold (SyncCore.Priority.Class.background), SyncCore.Priority.Effect.startTimer { n := 0 } 2, ",
            "SyncCore.Priority.Effect.status (SyncCore.Priority.Status.chatListCurrent), ",
            "SyncCore.Priority.Effect.release (SyncCore.Priority.Class.background) false, ",
            "SyncCore.Priority.Effect.status (SyncCore.Priority.Status.catchingUp), ",
            "SyncCore.Priority.Effect.hold (SyncCore.Priority.Class.background), SyncCore.Priority.Effect.startTimer { n := 1 } 2, ",
            "SyncCore.Priority.Effect.release (SyncCore.Priority.Class.background) true, ",
            "SyncCore.Priority.Effect.status (SyncCore.Priority.Status.idle)] }",
        )),
        ("read-class:1", "SyncCore.Priority.Class.outbox"),
        ("read-class:0", "SyncCore.Priority.Class.background"),
        ("reset-class:4.2.4:2", "SyncCore.Priority.Class.catchUp"),
        ("reset-class:4.2.4:0", "SyncCore.Priority.Class.background"),
        ("reset-class:-:0", "SyncCore.Priority.Class.background"),
    ]);
}

#[test]
fn refresh_diagnostics_keep_absent_tokens_separate_from_zero_and_render_rule_fields() {
    check(&[
        ("rentry:appConfiguration/1/0/3/7/1",
         "{ entry := SyncCore.Refresh.Entry.appConfiguration, due := true, inFlight := some { n := 0 }, failures := 3, timer := some { n := 7 }, expired := true }"),
        ("rentry:emojiGame/0/-/0/0/0",
         "{ entry := SyncCore.Refresh.Entry.emojiGame, due := false, inFlight := none, failures := 0, timer := some { n := 0 }, expired := false }"),
        ("rentry:archiveStats/0/-/0/-/0",
         "{ entry := SyncCore.Refresh.Entry.archiveStats, due := false, inFlight := none, failures := 0, timer := none, expired := false }"),
        ("rrule:notificationSounds", "{ period := some 3600000, pushSignalled := true, sendsHash := true }"),
        ("rrule:transcriptionModels", "{ period := none, pushSignalled := false, sendsHash := false }"),
        ("rinput:answer/5/0", "SyncCore.Refresh.Input.answered { n := 5 } (some 0)"),
        ("rinput:answer/5/-", "SyncCore.Refresh.Input.answered { n := 5 } none"),
        ("rinput:due/promoData", "SyncCore.Refresh.Input.due (SyncCore.Refresh.Entry.promoData)"),
    ]);
}

#[test]
fn refresh_identity_retains_each_entry_and_rule_field() {
    check(&[
        (
            "rentry:appConfiguration/1/0/3/7/1:appConfiguration/1/0/3/7/1",
            "true",
        ),
        (
            "rentry:appConfiguration/1/0/3/7/1:emojiGame/1/0/3/7/1",
            "false",
        ),
        (
            "rentry:appConfiguration/1/0/3/7/1:appConfiguration/0/0/3/7/1",
            "false",
        ),
        (
            "rentry:appConfiguration/1/0/3/7/1:appConfiguration/1/-/3/7/1",
            "false",
        ),
        (
            "rentry:appConfiguration/1/0/3/7/1:appConfiguration/1/1/3/7/1",
            "false",
        ),
        (
            "rentry:appConfiguration/1/0/3/7/1:appConfiguration/1/0/4/7/1",
            "false",
        ),
        (
            "rentry:appConfiguration/1/0/3/7/1:appConfiguration/1/0/3/8/1",
            "false",
        ),
        (
            "rentry:appConfiguration/1/0/3/7/1:appConfiguration/1/0/3/-/1",
            "false",
        ),
        (
            "rentry:appConfiguration/1/0/3/7/1:appConfiguration/1/0/3/7/0",
            "false",
        ),
        ("rrule:appConfiguration:availableReactions", "true"),
        ("rrule:archiveStats:recentInlineBots", "true"),
        ("rrule:termsOfService:appConfiguration", "false"),
        ("rrule:appConfiguration:notificationSounds", "false"),
        ("rrule:termsOfService:appUpdate", "false"),
        ("rinput:answer/0/-:answer/0/0", "false"),
        ("rinput:answer/0/0:answer/1/0", "false"),
        ("rinput:due/archiveStats:due/promoData", "false"),
        ("rinput:fail/0:fire/0", "false"),
        ("rstate:one:launch/0,answer/0/0:launch/0,answer/0/-", "true"),
        ("rstep:one:launch/0,answer/0/0:launch/0,answer/0/-", "false"),
        (
            "rstep:one:launch/0,answer/0/0:launch/0,answer/0/0,fire/0",
            "true",
        ),
    ]);
}

#[test]
fn refresh_diagnostics_track_due_work_across_expired_lease_and_retry_timer() {
    check(&[
        ("rentryat:one:launch/0,fire/0,due/appConfiguration:appConfiguration",
         "{ entry := SyncCore.Refresh.Entry.appConfiguration, due := true, inFlight := some { n := 0 }, failures := 0, timer := none, expired := true }"),
        ("rentryat:one:launch/0,fire/0,due/appConfiguration,hold/1,fail/0:appConfiguration",
         "{ entry := SyncCore.Refresh.Entry.appConfiguration, due := true, inFlight := none, failures := 1, timer := some { n := 1 }, expired := false }"),
        ("rentryat:one:launch/0,fire/0,due/appConfiguration,hold/1,fail/0,hold/0,fire/1:appConfiguration",
         "{ entry := SyncCore.Refresh.Entry.appConfiguration, due := true, inFlight := some { n := 2 }, failures := 1, timer := none, expired := false }"),
        ("rflow:one:launch/0,fire/0,due/appConfiguration,hold/1,fail/0,answer/0/999,hold/0,fire/1,fire/2,answer/2/-", concat!(
            "send/0/appConfiguration/true;timer/0/30000;timer/1/200;",
            "send/2/appConfiguration/true;timer/2/30000;timer/3/3600000;send/4/appConfiguration/true;timer/4/30000|5/1/1",
        )),
        ("rstep:one:launch/0,fire/0,due/appConfiguration,answer/0/0", concat!(
            "{ state := { entries := [{ entry := SyncCore.Refresh.Entry.appConfiguration, due := false, ",
            "inFlight := some { n := 2 }, failures := 0, timer := some { n := 1 }, expired := false }], ",
            "held := false, launched := true, nextToken := 3 }, effects := #[",
            "SyncCore.Refresh.Effect.send { n := 0 } (SyncCore.Refresh.Entry.appConfiguration) true, ",
            "SyncCore.Refresh.Effect.startTimer { n := 0 } 30000, SyncCore.Refresh.Effect.startTimer { n := 1 } 0, ",
            "SyncCore.Refresh.Effect.send { n := 2 } (SyncCore.Refresh.Entry.appConfiguration) true, ",
            "SyncCore.Refresh.Effect.startTimer { n := 2 } 30000] }",
        )),
    ]);
}

#[test]
fn refresh_uses_catalog_order_over_storage_order_when_leases_and_timers_make_work_due() {
    check(&[
        ("rflow:order:launch/1,due/recentInlineBots,hold/0,fire/0,fire/0,hold/1,answer/0/0,answer/3/-,fire/5,hold/0", concat!(
            "send/0/appConfiguration/true;timer/0/30000;send/1/appUpdate/false;timer/1/30000;",
            "send/2/promoData/false;timer/2/30000;send/3/archiveStats/false;timer/3/30000;",
            "send/4/emojiGame/false;timer/4/30000;timer/5/0;send/6/appConfiguration/true;timer/6/30000|7/4/4",
        )),
        ("rentryat:order:launch/1,due/recentInlineBots,hold/0,fire/0,fire/0,hold/1,answer/0/0,answer/3/-,fire/5,hold/0:recentInlineBots",
         "{ entry := SyncCore.Refresh.Entry.recentInlineBots, due := true, inFlight := none, failures := 0, timer := none, expired := false }"),
    ]);
}
