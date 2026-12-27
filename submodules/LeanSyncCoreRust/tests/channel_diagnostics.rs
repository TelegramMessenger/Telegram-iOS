mod common;

const CHANNEL: &str = "{ id := 31 }";
const OTHER_CHANNEL: &str = "{ id := 44 }";
const TOKEN: &str = "{ n := 17 }";
const OTHER_TOKEN: &str = "{ n := 18 }";
const STORED: &str = "{ pts := 50, invalidated := some 0 }";
const ADVANCED: &str = "{ pts := 54, invalidated := some 14 }";
const REQUEST: &str = "SyncCore.Channels.Request.difference { id := 31 } 50 73";
const MESSAGE: &str = concat!(
    "{ key := { peer := SyncCore.PeerId.channel { id := 31 }, id := 12 }, ",
    "date := 101, editDate := some 103, content := 71 }",
);
const EARLIER: &str = concat!(
    "{ key := { peer := SyncCore.PeerId.channel { id := 31 }, id := 9 }, ",
    "date := 99, editDate := none, content := 70 }",
);
const DELETION: &str = concat!(
    "{ span := some { last := 54, count := 2 }, ",
    "kind := SyncCore.UpdateKind.delete #[12, 9, 12], content := 81 }",
);

fn revision() -> String {
    format!("{{ span := none, kind := SyncCore.UpdateKind.edit {MESSAGE}, content := 82 }}")
}

fn difference() -> String {
    format!(
        "difference 54 false (some 0) #[{MESSAGE}, {EARLIER}] #[{DELETION}, {}] 91",
        revision()
    )
}

fn plan(origin: &str, hole: &str) -> String {
    format!(
        "{{ origin := SyncCore.Channels.PlanOrigin.{origin}, channel := {CHANNEL}, \
         guard := some {STORED}, sources := #[91, 92, 91], messages := #[{MESSAGE}, {EARLIER}], \
         updates := #[{DELETION}, {}], hole := {hole}, state := {ADVANCED} }}",
        revision()
    )
}

fn check_diagnostics(kind: &str, cases: &[(&str, &str)]) {
    let inputs: Vec<_> = cases
        .iter()
        .map(|(name, _)| format!("{}:{name}", kind.to_ascii_lowercase()))
        .collect();
    let arguments: Vec<_> = inputs.iter().map(String::as_str).collect();
    let actual = common::run("ChannelDiagnostics", &arguments);
    for ((name, expected), result) in cases.iter().zip(actual) {
        assert_eq!(
            result,
            format!("SyncCore.Channels.{kind}.{expected}"),
            "{kind}:{name}"
        );
    }
}

fn check_distinct(families: &[(&str, usize)]) {
    let inputs: Vec<_> = families
        .iter()
        .map(|(family, _)| format!("eq:{family}"))
        .collect();
    let arguments: Vec<_> = inputs.iter().map(String::as_str).collect();
    let actual = common::run("ChannelDiagnostics", &arguments);
    for (((name, count), result), input) in families.iter().zip(actual).zip(arguments) {
        let expected = (0..*count)
            .map(|index| index.to_string())
            .collect::<Vec<_>>()
            .join("/");
        assert_eq!(result, expected, "{name} ({input})");
    }
}

#[test]
fn pushed_groups_and_callbacks_retain_channel_identity_and_source_order() {
    check_diagnostics(
        "Input",
        &[
            (
                "push",
                &format!(
                    "pushed (SyncCore.Channels.ChannelGroup.updates {CHANNEL} (some {STORED}) \
                     true #[{DELETION}, {}]) 99",
                    revision()
                ),
            ),
            (
                "gap",
                &format!(
                    "pushed (SyncCore.Channels.ChannelGroup.tooLong {CHANNEL} none false (some 0)) 98"
                ),
            ),
            (
                "reset",
                &format!("resetAsked [{OTHER_CHANNEL}, {CHANNEL}, {OTHER_CHANNEL}] true"),
            ),
            ("sighted", &format!("sighted {CHANNEL}")),
            ("watched", &format!("watched {CHANNEL}")),
            ("unwatched", &format!("unwatched {CHANNEL}")),
            ("opened", &format!("opened {CHANNEL}")),
            ("change", &format!("storeChanged {CHANNEL} (some {STORED})")),
            ("read", &format!("stateRead {TOKEN} none")),
            (
                "answer",
                &format!(
                    "answered {TOKEN} ({REQUEST}) (SyncCore.Channels.Answer.{})",
                    difference()
                ),
            ),
            (
                "applied",
                &format!("committed {TOKEN} (SyncCore.Channels.CommitResult.applied)"),
            ),
            (
                "rejected",
                &format!("committed {TOKEN} (SyncCore.Channels.CommitResult.rejected (some {STORED}))"),
            ),
            ("timer", &format!("timerFired {OTHER_TOKEN}")),
        ],
    );
}

#[test]
fn answer_diagnostics_preserve_partial_results_zero_hints_and_failure_details() {
    check_diagnostics(
        "Answer",
        &[
            ("difference", &difference()),
            (
                "long",
                &format!("tooLong none (some 0) (some 7) #[{EARLIER}] 92"),
            ),
            ("dialog", &format!("dialog (some 0) none #[{MESSAGE}] 93")),
            ("unavailable", "unavailable"),
            ("transient", "failed (SyncCore.RequestError.transient)"),
            ("flood", "failed (SyncCore.RequestError.floodWait 7)"),
            (
                "definite",
                r#"failed (SyncCore.RequestError.definite 403 "CHANNEL_PRIVATE")"#,
            ),
        ],
    );
}

#[test]
fn effects_report_write_guards_and_each_kind_of_hole() {
    check_diagnostics(
        "Effect",
        &[
            ("read", &format!("readState {TOKEN} {CHANNEL}")),
            ("send", &format!("send {TOKEN} ({REQUEST})")),
            (
                "dialog",
                &format!("send {TOKEN} (SyncCore.Channels.Request.dialog {OTHER_CHANNEL})"),
            ),
            (
                "commit",
                &format!("commit {OTHER_TOKEN} {}", plan("tooLong", "some none")),
            ),
            ("timer", &format!("startTimer {TOKEN} 600")),
            ("settled", "resetsSettled"),
        ],
    );

    let actual = common::run(
        "ChannelDiagnostics",
        &["hole:none", "hole:whole", "hole:zero", "hole:top"],
    );
    assert_eq!(
        actual,
        [
            plan("push", "none"),
            plan("tooLong", "some none"),
            plan("reset", "some (some 0)"),
            plan("difference", "some (some 12)"),
        ]
    );
}

#[test]
fn running_diagnostics_keep_guards_retry_counts_and_commit_continuations() {
    check_diagnostics(
        "Running",
        &[
            ("read", &format!("read {TOKEN} true")),
            (
                "request",
                &format!("request {TOKEN} ({REQUEST}) (some {STORED}) 2"),
            ),
            (
                "retry",
                &format!("retry {TOKEN} (SyncCore.Channels.Request.dialog {OTHER_CHANNEL}) none 3"),
            ),
            (
                "push",
                &format!("commit {TOKEN} {ADVANCED} (SyncCore.Channels.After.push true)"),
            ),
            (
                "difference",
                &format!("commit {TOKEN} {ADVANCED} (SyncCore.Channels.After.difference false)"),
            ),
            (
                "long",
                &format!("commit {TOKEN} {ADVANCED} (SyncCore.Channels.After.tooLong)"),
            ),
            (
                "reset",
                &format!("commit {TOKEN} {ADVANCED} (SyncCore.Channels.After.reset)"),
            ),
        ],
    );
}

#[test]
fn state_diagnostics_keep_pending_work_and_the_sequence_in_order() {
    let row = format!(
        "{{ stored := some {STORED}, running := some (SyncCore.Channels.Running.retry {TOKEN} \
         ({REQUEST}) (some {STORED}) 3), held := #[{DELETION}], sources := #[91, 90], wantPoll := true, \
         wantReset := false, reachable := true, watchers := 2, viewWant := true, viewOnly := false, \
         timeout := 7, viewTimer := some {OTHER_TOKEN}, excluded := false }}"
    );
    let state = format!(
        "{{ policy := {{ limit := 73, kind := SyncCore.Channels.PolicyKind.notificationExtension }}, \
         channels := [({CHANNEL}, {row})], accountAsked := [{OTHER_CHANNEL}, {CHANNEL}], nextToken := 19 }}"
    );
    let stepped = format!(
        "{{ state := {state}, effects := #[SyncCore.Channels.Effect.startTimer {TOKEN} 600, \
         SyncCore.Channels.Effect.resetsSettled] }}"
    );
    let sequence = format!(
        "{{ pts := 54, afterHole := true, kept := #[{}, {DELETION}] }}",
        revision()
    );
    let actual = common::run(
        "ChannelDiagnostics",
        &["row", "state", "stepped", "sequence"],
    );
    assert_eq!(actual, [row, state, stepped, sequence]);
}

#[test]
fn input_effect_and_answer_equality_compares_each_transport_and_nested_field() {
    check_distinct(&[("input", 32), ("effect", 17), ("answer", 26)]);
}

#[test]
fn state_equality_distinguishes_queue_order_policy_and_each_active_channel_field() {
    check_distinct(&[
        ("running", 21),
        ("row", 14),
        ("state", 9),
        ("stepped", 4),
        ("sequence", 5),
    ]);
}
