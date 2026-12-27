mod common;

const TOKEN: &str = "{ n := 17 }";
const STORED: &str = "{ pts := 51, qts := 7, date := 1700000000, seq := 12 }";
const ADVANCED: &str = "{ pts := 53, qts := 8, date := 1700000002, seq := 15 }";
const GROUPS: &str = "#[SyncCore.UpdateGroup.updatePts { last := 53, count := 2 } 91, SyncCore.UpdateGroup.coveredReset]";
const MESSAGE: &str = concat!(
    "{ key := { peer := SyncCore.PeerId.chat { id := 19 }, id := 42 }, ",
    "date := 1700000001, editDate := none, content := 101 }"
);
const UPDATE: &str = concat!(
    "{ span := some { last := 53, count := 2 }, ",
    "kind := SyncCore.UpdateKind.delete #[6, 4], content := 103 }"
);

fn check_diagnostics(kind: &str, cases: &[(&str, &str)]) {
    let inputs: Vec<_> = cases
        .iter()
        .map(|(name, _)| format!("{}:{name}", kind.to_ascii_lowercase()))
        .collect();
    let arguments: Vec<_> = inputs.iter().map(String::as_str).collect();
    let actual = common::run("AccountDiagnostics", &arguments);
    for ((name, expected), result) in cases.iter().zip(actual) {
        assert_eq!(
            result,
            format!("SyncCore.Account.{kind}.{expected}"),
            "{kind}:{name}"
        );
    }
}

#[test]
fn account_input_diagnostics_preserve_push_sources_poll_limits_and_queue_callbacks() {
    check_diagnostics(
        "Input",
        &[
            ("launched", "launched"),
            ("storeChanged", &format!("storeChanged (some {STORED})")),
            ("pushed", &format!("pushed {GROUPS} 89")),
            (
                "pollInputs",
                &format!(
                    "pollInputs {TOKEN} {{ stored := some {STORED}, ptsTotalLimit := some 400 }}"
                ),
            ),
            ("timerFired", &format!("timerFired {TOKEN}")),
            ("resetDone", &format!("resetDone {TOKEN} (some {ADVANCED})")),
            ("dispatched", &format!("dispatched {TOKEN} none")),
            ("chainEnded", &format!("chainEnded {TOKEN} false")),
            ("channelResetsEnded", "channelResetsEnded (some 43)"),
            ("customAdded", "customAdded 19"),
            ("customDone", &format!("customDone {TOKEN}")),
            ("barrierAdded", "barrierAdded 30"),
            ("barrierRemoved", "barrierRemoved 30"),
            ("probed", &format!("probed {TOKEN}")),
            ("prebuiltAdded", "prebuiltAdded 93"),
        ],
    );
}

#[test]
fn account_answer_diagnostics_preserve_callback_tokens_and_remote_payloads() {
    check_diagnostics(
        "Input",
        &[
            ("answeredFirst", &format!("answered {TOKEN} (SyncCore.Account.Answer.firstPage {STORED})")),
            ("answeredEmpty", &format!("answered {TOKEN} (SyncCore.Account.Answer.differenceEmpty 1700000001 13 99)")),
            (
                "answeredDifference",
                &format!("answered {TOKEN} (SyncCore.Account.Answer.difference #[{MESSAGE}] #[{UPDATE}] {ADVANCED} 107)"),
            ),
            (
                "answeredSlice",
                &format!("answered {TOKEN} (SyncCore.Account.Answer.differenceSlice #[] #[{UPDATE}] {ADVANCED} 109)"),
            ),
            ("answeredTooLong", &format!("answered {TOKEN} (SyncCore.Account.Answer.differenceTooLong 90)")),
            (
                "answeredFlood",
                &format!("answered {TOKEN} (SyncCore.Account.Answer.failed (SyncCore.RequestError.floodWait 16))"),
            ),
            (
                "answeredDefinite",
                &format!(r#"answered {TOKEN} (SyncCore.Account.Answer.failed (SyncCore.RequestError.definite 409 "STATE_REJECTED"))"#),
            ),
        ],
    );
}

#[test]
fn account_commit_result_diagnostics_preserve_written_events_and_conflicting_state() {
    check_diagnostics(
        "Input",
        &[
            (
                "committedApplied",
                &format!(
                    "committed {TOKEN} (SyncCore.Account.CommitResult.applied (some 44) true)"
                ),
            ),
            (
                "committedRejected",
                &format!(
                    "committed {TOKEN} (SyncCore.Account.CommitResult.rejected (some {STORED}))"
                ),
            ),
            (
                "committedDiscarded",
                &format!("committed {TOKEN} (SyncCore.Account.CommitResult.discarded)"),
            ),
        ],
    );
}

#[test]
fn account_effect_diagnostics_preserve_request_limits_write_guards_and_effect_tokens() {
    let plan = format!(
        "{{ origin := SyncCore.Account.PlanOrigin.difference, guard := SyncCore.StateGuard.state {STORED}, \
         sources := #[90, 91], merges := #[91, 90], messages := #[{MESSAGE}], updates := #[{UPDATE}], \
         updatesDate := some 1700000001, state := some {ADVANCED} }}"
    );
    check_diagnostics(
        "Effect",
        &[
            ("readPollInputs", &format!("readPollInputs {TOKEN}")),
            (
                "sendFirst",
                &format!("send {TOKEN} (SyncCore.Account.Request.firstPage 50 32)"),
            ),
            (
                "sendDifference",
                &format!(
                    "send {TOKEN} (SyncCore.Account.Request.getDifference {STORED} (some 400))"
                ),
            ),
            ("commit", &format!("commit {TOKEN} {plan}")),
            ("replayPrebuilt", &format!("replayPrebuilt {TOKEN} 93")),
            ("startTimer", &format!("startTimer {TOKEN} 250")),
            ("waitBeforeReset", &format!("waitBeforeReset {TOKEN} 4")),
            ("resetAccount", &format!("resetAccount {TOKEN} 901")),
            (
                "firstLaunchCommit",
                &format!("firstLaunchCommit {TOKEN} {{ n := 3 }} {STORED}"),
            ),
            ("dispatch", &format!("dispatch {TOKEN} #[41, 29, 41]")),
            ("endChain", &format!("endChain {TOKEN} #[41, 29, 41]")),
            ("runCustom", &format!("runCustom {TOKEN} 19")),
            ("probe", &format!("probe {TOKEN}")),
            ("barrierPassed", "barrierPassed #[30, 18] #[41, 29, 41]"),
            ("status", "status (SyncCore.SyncStatus.catchingUp)"),
        ],
    );
}

#[test]
fn account_running_diagnostics_distinguish_requests_retries_commits_and_reset_callbacks() {
    check_diagnostics(
        "Running",
        &[
            ("readInputs", &format!("readInputs {TOKEN}")),
            ("timer", &format!("timer {TOKEN}")),
            ("request", &format!("request {TOKEN} (SyncCore.Account.Request.getDifference {STORED} none) 2")),
            ("retry", &format!("retry {TOKEN} (SyncCore.Account.Request.firstPage 50 32) 3")),
            (
                "commitBatch",
                &format!("commit {TOKEN} (SyncCore.Account.AfterCommit.batch (SyncCore.Account.FollowUp.awaitGap) (some {ADVANCED}))"),
            ),
            (
                "commitDifference",
                &format!("commit {TOKEN} (SyncCore.Account.AfterCommit.difference true #[41, 29, 41] {ADVANCED})"),
            ),
            ("commitPrebuilt", &format!("commit {TOKEN} (SyncCore.Account.AfterCommit.prebuilt)")),
            ("resetWait", &format!("resetWait {TOKEN} 901")),
            ("reset", &format!("reset {TOKEN} 901")),
            ("firstLaunchCommit", &format!("firstLaunchCommit {TOKEN} {{ n := 3 }} {STORED} 2")),
            ("endChain", &format!("endChain {TOKEN} #[41, 29, 41]")),
            ("dispatch", &format!("dispatch {TOKEN}")),
            ("custom", &format!("custom {TOKEN}")),
            ("probe", &format!("probe {TOKEN}")),
        ],
    );
}

#[test]
fn account_operation_diagnostics_preserve_order_and_multiplicity_of_queued_payloads() {
    check_diagnostics(
        "Op",
        &[
            ("fetchDifference", "fetchDifference #[41, 29, 41]"),
            ("batchUpdates", &format!("batchUpdates {GROUPS} #[89, 87]")),
            ("gapWait", "gapWait"),
            ("processBatch", &format!("processBatch {GROUPS} #[89, 87]")),
            ("dispatchEvents", "dispatchEvents #[41, 29, 41]"),
            ("custom", "custom 19"),
            ("stateBarrier", "stateBarrier [30, 18] #[41, 29, 41]"),
            ("replayPrebuilt", "replayPrebuilt 93"),
        ],
    );
}
