mod common;

#[test]
fn input_identity_includes_command_kind_callback_token_stage_and_timing() {
    let actual = common::run(
        "SchedulerPayload",
        &[
            "input:want/4/40:want/4/40",
            "input:want/4/40:want/5/40",
            "input:want/4/40:want/4/41",
            "input:unwant/4:unwant/4",
            "input:unwant/4:unwant/5",
            "input:unwant/4:withdraw/4",
            "input:withdraw/4:withdraw/4",
            "input:withdraw/4:withdraw/5",
            "input:dropSlot/4:dropSlot/4",
            "input:dropSlot/4:dropSlot/5",
            "input:dropSlot/4:clearCooldown/4",
            "input:clearCooldown/4:clearCooldown/4",
            "input:clearCooldown/4:clearCooldown/5",
            "input:answered/17/3/again.0.true:answered/17/3/again.0.true",
            "input:answered/17/3/again.0.true:answered/18/3/again.0.true",
            "input:answered/17/3/again.0.true:answered/17/4/again.0.true",
            "input:answered/17/3/again.0.true:answered/17/commit/again.0.true",
            "input:answered/17/3/again.0.true:answered/17/3/again.0.false",
            "input:timerFired/17:timerFired/17",
            "input:timerFired/0:timerFired/18446744073709551616",
            "input:hold/visible/true:hold/visible/true",
            "input:hold/visible/true:hold/refs/true",
            "input:hold/visible/true:hold/visible/false",
            "input:timer/4/12:timer/4/12",
            "input:timer/4/12:timer/5/12",
            "input:timer/4/12:timer/4/13",
        ],
    );
    assert_eq!(
        actual,
        [
            "true", "false", "false", "true", "false", "false", "true", "false", "true", "false",
            "false", "true", "false", "true", "false", "false", "false", "false", "true", "false",
            "true", "false", "false", "true", "false", "false",
        ]
    );
}

#[test]
fn outcome_and_stage_identity_distinguish_zero_from_absence_and_keep_failure_history() {
    let actual = common::run(
        "SchedulerPayload",
        &[
            "stage:3:3",
            "stage:3:4",
            "stage:0:commit",
            "stage:commit:commit",
            "outcome:next.0:next.0",
            "outcome:next.0:next.1",
            "outcome:next.0:commit",
            "outcome:commit:commit",
            "outcome:commit:done",
            "outcome:done:done",
            "outcome:again.-.true:again.-.true",
            "outcome:again.-.true:again.0.true",
            "outcome:again.0.true:again.0.false",
            "outcome:again.0.true:again.1.true",
            "outcome:transient:transient",
            "outcome:transient:definite",
            "outcome:definite:definite",
        ],
    );
    assert_eq!(
        actual,
        [
            "true", "false", "false", "true", "true", "false", "false", "true", "false", "true",
            "true", "false", "false", "false", "true", "false", "true",
        ]
    );
}

#[test]
fn effect_identity_keeps_ordered_batch_members_and_distinct_timer_and_advance_tokens() {
    let actual = common::run(
        "SchedulerPayload",
        &[
            "effect:send/17/4/40/9.90,7.70:send/17/4/40/9.90,7.70",
            "effect:send/17/4/40/9.90,7.70:send/18/4/40/9.90,7.70",
            "effect:send/17/4/40/9.90,7.70:send/17/5/40/9.90,7.70",
            "effect:send/17/4/40/9.90,7.70:send/17/4/41/9.90,7.70",
            "effect:send/17/4/40/9.90,7.70:send/17/4/40/7.70,9.90",
            "effect:send/17/4/40/9.90,7.70:send/17/4/40/9.90,7.71",
            "effect:send/17/4/40/9.90,7.70:send/17/4/40/9.90",
            "effect:advanced/17/18/4:advanced/17/18/4",
            "effect:advanced/17/18/4:advanced/18/18/4",
            "effect:advanced/17/18/4:advanced/17/19/4",
            "effect:advanced/17/18/4:advanced/17/18/5",
            "effect:cancel/17:cancel/17",
            "effect:cancel/17:cancel/18",
            "effect:cancel/17:startTimer/17/0",
            "effect:startTimer/17/0:startTimer/17/0",
            "effect:startTimer/17/0:startTimer/17/18446744073709551616",
            "effect:startTimer/17/0:startTimer/18/0",
            "effect:ended/4/40/done:ended/4/40/done",
            "effect:ended/4/40/done:ended/5/40/done",
            "effect:ended/4/40/done:ended/4/41/done",
            "effect:ended/4/40/done:ended/4/40/definite",
            "effect:fired/17/4:fired/17/4",
            "effect:fired/17/4:fired/18/4",
            "effect:fired/17/4:fired/17/5",
        ],
    );
    assert_eq!(
        actual,
        [
            "true", "false", "false", "false", "false", "false", "false", "true", "false", "false",
            "false", "true", "false", "false", "true", "false", "false", "true", "false", "false",
            "false", "true", "false", "false",
        ]
    );
}

#[test]
fn snapshot_identity_includes_job_and_wait_fields_and_preserves_all_list_ordering() {
    let domains: &[(&str, &[&str])] = &[
        ("queued", &["4.40", "5.40", "4.41"]),
        (
            "running",
            &[
                "base",
                "token",
                "key",
                "want",
                "batchOrder",
                "batchKey",
                "batchWant",
                "batchMissing",
                "failures",
                "stage",
                "commit",
                "expired",
            ],
        ),
        (
            "waiting",
            &["base", "key", "token", "elapsed", "failures", "cooldown"],
        ),
        (
            "state",
            &[
                "base",
                "initial",
                "queueOrder",
                "queueWant",
                "runningOrder",
                "runningLease",
                "waitingOrder",
                "waitingTimer",
                "timerOrder",
                "timerToken",
                "timerKey",
                "heldOrder",
                "heldClass",
                "next",
            ],
        ),
    ];

    for (domain, cases) in domains {
        let args: Vec<_> = cases
            .iter()
            .map(|case| format!("{domain}:{}:{case}", cases[0]))
            .collect();
        let refs: Vec<_> = args.iter().map(String::as_str).collect();
        let actual = common::run("SchedulerPayload", &refs);
        assert_eq!(actual[0], "true", "{}", args[0]);
        for (case, observed) in args.iter().zip(actual).skip(1) {
            assert_eq!(observed, "false", "{case}");
        }
    }

    let actual = common::run(
        "SchedulerPayload",
        &["waiting:elapsed:elapsedZero", "waiting:token:elapsed"],
    );
    assert_eq!(actual, ["false", "false"]);
}

#[test]
fn scheduler_boundary_diagnostics_preserve_each_constructor_and_its_payload() {
    let actual = common::run(
        "SchedulerPayload",
        &[
            "stage:3",
            "stage:commit",
            "outcome:next.4",
            "outcome:commit",
            "outcome:done",
            "outcome:again.-.false",
            "outcome:again.0.true",
            "outcome:transient",
            "outcome:definite",
            "input:want/4/40",
            "input:unwant/4",
            "input:answered/17/3/again.0.true",
            "input:timerFired/17",
            "input:hold/visible/true",
            "input:timer/4/12",
            "input:withdraw/4",
            "input:dropSlot/4",
            "input:clearCooldown/4",
            "effect:send/17/4/40/9.90,7.70",
            "effect:advanced/17/18/4",
            "effect:cancel/17",
            "effect:startTimer/17/18446744073709551616",
            "effect:ended/4/40/definite",
            "effect:fired/17/4",
        ],
    );
    assert_eq!(
        actual,
        [
            "SyncCore.Sched.Stage.at 3",
            "SyncCore.Sched.Stage.committing",
            "SyncCore.Sched.Outcome.next 4",
            "SyncCore.Sched.Outcome.commit",
            "SyncCore.Sched.Outcome.done",
            "SyncCore.Sched.Outcome.again none false",
            "SyncCore.Sched.Outcome.again (some 0) true",
            "SyncCore.Sched.Outcome.transient",
            "SyncCore.Sched.Outcome.definite",
            "SyncCore.Sched.Input.want 4 40",
            "SyncCore.Sched.Input.unwant 4",
            concat!(
                "SyncCore.Sched.Input.answered { n := 17 } (SyncCore.Sched.Stage.at 3) ",
                "(SyncCore.Sched.Outcome.again (some 0) true)"
            ),
            "SyncCore.Sched.Input.timerFired { n := 17 }",
            "SyncCore.Sched.Input.hold (SyncCore.Sched.Class.visible) true",
            "SyncCore.Sched.Input.timer 4 12",
            "SyncCore.Sched.Input.withdraw 4",
            "SyncCore.Sched.Input.dropSlot 4",
            "SyncCore.Sched.Input.clearCooldown 4",
            "SyncCore.Sched.Effect.send { n := 17 } 4 40 [{ key := 9, want := 90 }, { key := 7, want := 70 }]",
            "SyncCore.Sched.Effect.advanced { n := 17 } { n := 18 } 4",
            "SyncCore.Sched.Effect.cancel { n := 17 }",
            "SyncCore.Sched.Effect.startTimer { n := 17 } 18446744073709551616",
            "SyncCore.Sched.Effect.ended 4 40 (SyncCore.Sched.Outcome.definite)",
            "SyncCore.Sched.Effect.fired { n := 17 } 4",
        ]
    );
}

#[test]
fn scheduler_snapshot_diagnostics_preserve_distinct_queues_jobs_and_clock_records() {
    let actual = common::run(
        "SchedulerPayload",
        &[
            "queued:8.80",
            "running:base",
            "waiting:base",
            "waiting:elapsed",
            "state:base",
        ],
    );
    let job = concat!(
        "{ token := { n := 17 }, key := 4, want := 40, others := [{ key := 9, want := 90 }, ",
        "{ key := 7, want := 70 }], failures := 2, stage := SyncCore.Sched.Stage.at 3, expired := true }"
    );
    let other_job = concat!(
        "{ token := { n := 18 }, key := 5, want := 50, others := [], failures := 0, ",
        "stage := SyncCore.Sched.Stage.committing, expired := false }"
    );
    let wait = "{ key := 8, timer := some { n := 21 }, failures := 3, cooldown := false }";
    let cooldown = "{ key := 6, timer := some { n := 22 }, failures := 0, cooldown := true }";
    let state = format!(
        "{{ queue := [{{ key := 8, want := 80 }}, {{ key := 6, want := 60 }}], \
         running := [{job}, {other_job}], waiting := [{wait}, {cooldown}], \
         timers := [({{ n := 23 }}, 8), ({{ n := 24 }}, 6)], \
         held := [SyncCore.Sched.Class.visible, SyncCore.Sched.Class.refs], nextToken := 25 }}"
    );
    assert_eq!(
        actual,
        [
            "{ key := 8, want := 80 }",
            job,
            wait,
            "{ key := 8, timer := none, failures := 3, cooldown := false }",
            &state,
        ]
    );
}

#[test]
fn transition_contract_ignores_stale_callbacks_and_preserves_timer_effect_identity() {
    let actual = common::run(
        "SchedulerPayload",
        &[
            "step:want/4/40:want/4/40,timerFired/99",
            "step:want/4/40:want/4/40,timerFired/0",
            "step:want/4/40,timerFired/0:want/4/40,timerFired/0,answered/1/commit/done",
            "step:want/4/40,timerFired/0,answered/1/0/done:want/4/40,timerFired/0,answered/1/0/done,answered/1/0/done",
            "step:timer/8/12:timer/8/13",
            "step:timer/8/12,timerFired/0:timer/8/12,timerFired/0,timerFired/0",
            "step:want/4/40,timerFired/0",
        ],
    );
    assert_eq!(
        actual,
        [
            "true",
            "false",
            "true",
            "true",
            "false",
            "true",
            concat!(
                "{ state := { queue := [], running := [{ token := { n := 1 }, key := 4, want := 40, ",
                "others := [], failures := 0, stage := SyncCore.Sched.Stage.at 0, expired := false }], ",
                "waiting := [{ key := 4, timer := none, failures := 0, cooldown := false }], ",
                "timers := [], held := [], nextToken := 2 }, effects := #[SyncCore.Sched.Effect.startTimer ",
                "{ n := 0 } 12, SyncCore.Sched.Effect.send { n := 1 } 4 40 []] }"
            ),
        ]
    );
}
