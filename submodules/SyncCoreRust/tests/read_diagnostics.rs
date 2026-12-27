mod common;

const KEY: &str = "{ peer := 13, thread := some 0 }";
const HOLE: &str =
    "{ peer := 13, index := some { timestamp := 1800, messageId := 42, thread := 0 } }";
const TOP: &str = "{ peer := 13, index := none }";
const DENIED: &str = r#"SyncCore.RequestError.definite 403 "PRIVATE""#;

fn check(cases: &[(&str, &str)]) {
    let args: Vec<_> = cases.iter().map(|case| case.0).collect();
    for ((script, expected), actual) in cases.iter().zip(common::run("ReadDiagnostics", &args)) {
        assert_eq!(actual, *expected, "{script}");
    }
}

fn stepped(wanted: &str, running: &str, waiting: &str, next: u32, effects: &[&str]) -> String {
    let effects = effects.join(", ");
    format!("{{ state := {{ wanted := [{wanted}], running := [{running}], waiting := [{waiting}], nextToken := {next} }}, effects := #[{effects}] }}")
}

#[test]
fn read_answers_and_guarded_plans_keep_distinct_local_and_server_marks() {
    check(&[
        ("ra:push", "SyncCore.ReadState.Answer.pushed 70"),
        ("ra:state", "SyncCore.ReadState.Answer.state 32 81"),
        (
            "ra:fail",
            "SyncCore.ReadState.Answer.failed (SyncCore.RequestError.transient)",
        ),
        (
            "ra:wait",
            "SyncCore.ReadState.Answer.failed (SyncCore.RequestError.floodWait 9)",
        ),
        (
            "ra:deny",
            &format!("SyncCore.ReadState.Answer.failed ({DENIED})"),
        ),
        (
            "rp:read/30,read/34,push/0",
            &format!("SyncCore.ReadState.Plan.pushed {KEY} 30 70"),
        ),
        (
            "rp:check/30,state/0",
            &format!("SyncCore.ReadState.Plan.validated {KEY} 32 81"),
        ),
        (
            "rp:check/30,read/34,deny/0",
            &format!("SyncCore.ReadState.Plan.rejected {KEY} 30 ({DENIED})"),
        ),
        (
            "rp:check/30,behind/0,push/1",
            &format!("SyncCore.ReadState.Plan.pushed {KEY} 30 70"),
        ),
    ]);
}

#[test]
fn page_answers_preserve_omissions_while_commits_expose_only_confirmed_deletions() {
    check(&[
        ("ta:page", "SyncCore.TopicList.Answer.page 71 [6, 2, 6]"),
        ("ta:complete", "SyncCore.TopicList.Answer.page 71 []"),
        ("ta:stale", "SyncCore.TopicList.Answer.stale"),
        (
            "ta:deny",
            &format!("SyncCore.TopicList.Answer.failed ({DENIED})"),
        ),
        (
            "tp:want,page/0,wrong/1,gone/1",
            &format!("{{ hole := {HOLE}, content := 71, removed := [2, 6] }}"),
        ),
        (
            "tp:want,page/0,none/1",
            &format!("{{ hole := {HOLE}, content := 71, removed := [] }}"),
        ),
        (
            "tp:top,complete/0",
            &format!("{{ hole := {TOP}, content := 71, removed := [] }}"),
        ),
        (
            "tp:want,page/0,reject/1,timer/2,changed/3,gone/4",
            &format!("{{ hole := {HOLE}, content := 72, removed := [2, 6] }}"),
        ),
    ]);
}

#[test]
fn input_diagnostics_preserve_boundary_tokens_and_commit_outcomes() {
    let token = "{ n := 9 }";
    check(&[
        ("ri:read/30", &format!("SyncCore.ReadState.Input.changed {KEY} 30")),
        ("ri:check/30", &format!("SyncCore.ReadState.Input.validate {KEY} 30")),
        ("ri:drop", &format!("SyncCore.ReadState.Input.dropped {KEY}")),
        ("ri:state/9", &format!("SyncCore.ReadState.Input.answered {token} (SyncCore.ReadState.Answer.state 32 81)")),
        ("ri:done/9", &format!("SyncCore.ReadState.Input.committed {token} (SyncCore.ReadState.CommitResult.applied)")),
        ("ri:stale/9", &format!("SyncCore.ReadState.Input.committed {token} (SyncCore.ReadState.CommitResult.superseded)")),
        ("ri:timer/9", &format!("SyncCore.ReadState.Input.timerFired {token}")),
        ("ti:want", &format!("SyncCore.TopicList.Input.wanted {HOLE}")),
        ("ti:drop", &format!("SyncCore.TopicList.Input.unwanted {HOLE}")),
        ("ti:page/9", &format!("SyncCore.TopicList.Input.answered {token} (SyncCore.TopicList.Answer.page 71 [6, 2, 6])")),
        ("ti:gone/9", &format!("SyncCore.TopicList.Input.confirmed {token} {HOLE} [2, 6]")),
        ("ti:reject/9", &format!("SyncCore.TopicList.Input.confirmFailed {token} (SyncCore.RequestError.definite 401 \"NO_ACCESS\")")),
        ("ti:done/9", &format!("SyncCore.TopicList.Input.committed {token} (SyncCore.TopicList.CommitResult.applied)")),
        ("ti:moved/9", &format!("SyncCore.TopicList.Input.committed {token} (SyncCore.TopicList.CommitResult.boundaryMoved)")),
        ("ti:timer/9", &format!("SyncCore.TopicList.Input.timerFired {token}")),
    ]);
}

#[test]
fn read_retry_preserves_failure_history_until_the_superseded_commit_finishes() {
    let want = format!("{{ key := {KEY}, mark := 34, push := true }}");
    let waiting = format!("{{ key := {KEY}, timer := some {{ n := 1 }}, failures := 1 }}");
    let ready = format!("{{ key := {KEY}, timer := none, failures := 1 }}");
    let operation = format!("{{ token := {{ n := 2 }}, want := {want}, failures := 1, stage := SyncCore.ReadState.Stage.request }}");
    let commit = format!("{{ token := {{ n := 3 }}, want := {want}, failures := 1, stage := SyncCore.ReadState.Stage.committing }}");
    let send = format!(
        "SyncCore.ReadState.Effect.send {{ n := 0 }} {KEY} (SyncCore.ReadState.Request.validate)"
    );
    let delay = "SyncCore.ReadState.Effect.startTimer { n := 1 } 200";
    let retry = format!(
        "SyncCore.ReadState.Effect.send {{ n := 2 }} {KEY} (SyncCore.ReadState.Request.push 34)"
    );
    let write = format!("SyncCore.ReadState.Effect.commit {{ n := 3 }} (SyncCore.ReadState.Plan.pushed {KEY} 34 70)");
    let effects = [send.as_str(), delay, &retry, &write];
    check(&[
        (
            "read:check/30,read/34,fail/0",
            &stepped(&want, "", &waiting, 2, &effects[..2]),
        ),
        (
            "read:check/30,read/34,fail/0,timer/1",
            &stepped("", &operation, &ready, 3, &effects[..3]),
        ),
        (
            "read:check/30,read/34,fail/0,timer/1,push/2",
            &stepped("", &commit, &ready, 4, &effects),
        ),
        (
            "read:check/30,read/34,fail/0,timer/1,push/2,stale/3",
            &stepped("", "", "", 4, &effects),
        ),
    ]);
}

#[test]
fn topic_retry_exposes_each_stage_and_retains_boundary_until_commit() {
    let waiting = format!("{{ hole := {HOLE}, timer := some {{ n := 1 }}, failures := 1 }}");
    let ready = format!("{{ hole := {HOLE}, timer := none, failures := 1 }}");
    let fill = |token, stage: &str| {
        format!("{{ token := {{ n := {token} }}, hole := {HOLE}, failures := 1, stage := SyncCore.TopicList.Stage.{stage} }}")
    };
    let send = format!("SyncCore.TopicList.Effect.send {{ n := 0 }} {HOLE}");
    let delay = "SyncCore.TopicList.Effect.startTimer { n := 1 } 200";
    let retry = format!("SyncCore.TopicList.Effect.send {{ n := 2 }} {HOLE}");
    let confirm = format!("SyncCore.TopicList.Effect.confirm {{ n := 3 }} {HOLE} [6, 2, 6]");
    let commit = format!("SyncCore.TopicList.Effect.commit {{ n := 4 }} {{ hole := {HOLE}, content := 71, removed := [2, 6] }}");
    let effects = [send.as_str(), delay, &retry, &confirm, &commit];
    check(&[
        (
            "topic:want,stale/0",
            &stepped(HOLE, "", &waiting, 2, &effects[..2]),
        ),
        (
            "topic:want,stale/0,timer/1",
            &stepped(HOLE, &fill(2, "request"), &ready, 3, &effects[..3]),
        ),
        (
            "topic:want,stale/0,timer/1,page/2",
            &stepped(HOLE, &fill(3, "confirming 71"), &ready, 4, &effects[..4]),
        ),
        (
            "topic:want,stale/0,timer/1,page/2,gone/3",
            &stepped(HOLE, &fill(4, "committing"), &ready, 5, &effects),
        ),
        (
            "topic:want,stale/0,timer/1,page/2,gone/3,moved/4",
            &stepped("", "", "", 5, &effects),
        ),
    ]);
}

#[test]
fn state_identity_distinguishes_queued_marks_confirmation_content_and_timers() {
    check(&[
        ("rs:chat:read/30", "false"),
        ("rs:read/30:check/30", "false"),
        ("rs:check/30:check/31", "false"),
        ("rs:read/30,read/32:read/30,read/32,read/31", "true"),
        ("rs:read/30,read/32:read/30,read/33", "false"),
        ("rs:read/30,read/32:read/30,check/32", "false"),
        ("read:read/30,fail/0:read/30,wait/0", "true"),
        ("read:check/30,state/0:check/30,changed/0", "false"),
        ("rs:check/30,state/0:check/30,changed/0", "true"),
        (
            "read:check/30,state/0,done/1:check/30,state/0,stale/1",
            "true",
        ),
        ("ts:want:top", "false"),
        ("topic:want,fail/0:want,stale/0", "true"),
        ("topic:want,page/0:want,page/0,wrong/1", "true"),
        ("ts:want,page/0:want,changed/0", "false"),
        ("ts:want,page/0:want,complete/0", "false"),
        ("ts:want,page/0:want,reverse/0", "true"),
        ("topic:want,page/0:want,reverse/0", "false"),
        ("ts:want,page/0,gone/1:want,page/0,none/1", "true"),
        ("topic:want,page/0,gone/1:want,page/0,none/1", "false"),
        (
            "topic:want,complete/0,done/1:want,complete/0,moved/1",
            "true",
        ),
    ]);
}

#[test]
fn cancelled_request_and_confirmation_keep_their_own_tokens() {
    let read_send = format!(
        "SyncCore.ReadState.Effect.send {{ n := 0 }} {KEY} (SyncCore.ReadState.Request.push 30)"
    );
    let send = format!("SyncCore.TopicList.Effect.send {{ n := 0 }} {HOLE}");
    let confirm = format!("SyncCore.TopicList.Effect.confirm {{ n := 1 }} {HOLE} [6, 2, 6]");
    let next = format!("SyncCore.TopicList.Effect.send {{ n := 2 }} {TOP}");
    let running = format!("{{ token := {{ n := 2 }}, hole := {TOP}, failures := 0, stage := SyncCore.TopicList.Stage.request }}");
    check(&[
        (
            "read:read/30,drop,push/0",
            &stepped(
                "",
                "",
                "",
                1,
                &[&read_send, "SyncCore.ReadState.Effect.cancel { n := 0 }"],
            ),
        ),
        (
            "topic:want,top,page/0,drop,gone/1",
            &stepped(
                TOP,
                &running,
                "",
                3,
                &[
                    &send,
                    &confirm,
                    "SyncCore.TopicList.Effect.cancel { n := 1 }",
                    &next,
                ],
            ),
        ),
    ]);
}
