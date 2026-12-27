mod common;

const ENTRY: &str = concat!(
    "{ key := { peer := 19, thread := some 7, space := 2 }, ",
    "direction := SyncCore.History.Direction.around 50, count := 11, ",
    "shape := { aroundInfers := false, sparseAround := false, implicit := false, ",
    "reconciles := true, validates := false, occupied := false } }"
);
const BOUNDS: &str = "{ offsetId := 50, addOffset := -5, limit := 11, maxId := 2147483647, minId := 0, lo := 1, hi := 2147483646 }";

fn running(token: u32, stage: &str, next: u32) -> String {
    format!("{{ wanted := [(SyncCore.History.Source.view, {ENTRY})], running := [{{ token := {{ n := {token} }}, source := SyncCore.History.Source.view, entry := {ENTRY}, stage := SyncCore.History.Stage.{stage} }}], waiting := [], paused := [], nextToken := {next} }}")
}

#[test]
fn sources_and_withdrawals_retain_the_entry_and_opener_direction() {
    let actual = common::run(
        "HistoryDiagnostics",
        &[
            "input:want",
            "input:drop",
            "input:open",
            "input:sparse",
            "input:thread",
            "input:preload",
            "input:validate",
        ],
    );
    let opener = ENTRY.replace("around 50", "range 30 60");
    let validation = ENTRY.replace(
        "reconciles := true, validates := false",
        "reconciles := false, validates := true",
    );
    assert_eq!(
        actual,
        [
            format!("SyncCore.History.Input.wanted (SyncCore.History.Source.view) {ENTRY}"),
            format!("SyncCore.History.Input.unwanted (SyncCore.History.Source.view) {ENTRY}"),
            format!("SyncCore.History.Input.wanted (SyncCore.History.Source.opener) {opener}"),
            format!("SyncCore.History.Input.wanted (SyncCore.History.Source.sparse) {ENTRY}"),
            format!("SyncCore.History.Input.wanted (SyncCore.History.Source.thread) {ENTRY}"),
            format!("SyncCore.History.Input.wanted (SyncCore.History.Source.preload) {ENTRY}"),
            format!(
                "SyncCore.History.Input.wanted (SyncCore.History.Source.validation) {validation}"
            ),
        ]
    );
}

#[test]
fn callback_diagnostics_preserve_server_position_hints_tokens_and_commit_status() {
    let actual = common::run(
        "HistoryDiagnostics",
        &[
            "input:page/8",
            "input:narrow/8",
            "input:same/9",
            "input:missing/10",
            "input:fail/11",
            "input:read/12",
            "input:gone/13",
            "input:retry/14",
            "input:denied/14",
            "input:apply/15",
            "input:stale/15",
            "input:guard/15",
            "input:race/15",
            "input:timer/16",
            "input:reset/19",
        ],
    );
    assert_eq!(actual, [
        "SyncCore.History.Input.answered { n := 8 } (SyncCore.History.Answer.page 71 [58, 50, 42] (some 18) (some 2) true)",
        "SyncCore.History.Input.answered { n := 8 } (SyncCore.History.Answer.page 71 [52, 50, 42] none none false)",
        "SyncCore.History.Input.answered { n := 9 } (SyncCore.History.Answer.notModified)",
        "SyncCore.History.Input.answered { n := 10 } (SyncCore.History.Answer.unavailable)",
        "SyncCore.History.Input.answered { n := 11 } (SyncCore.History.Answer.failed (SyncCore.RequestError.transient))",
        "SyncCore.History.Input.candidates { n := 12 } [54, 46, 44]",
        "SyncCore.History.Input.confirmed { n := 13 } [46, 54]",
        "SyncCore.History.Input.confirmFailed { n := 14 } (SyncCore.RequestError.floodWait 13)",
        "SyncCore.History.Input.confirmFailed { n := 14 } (SyncCore.RequestError.definite 403 \"FORBIDDEN\")",
        "SyncCore.History.Input.committed { n := 15 } (SyncCore.History.CommitResult.applied)",
        "SyncCore.History.Input.committed { n := 15 } (SyncCore.History.CommitResult.stale)",
        "SyncCore.History.Input.committed { n := 15 } (SyncCore.History.CommitResult.guarded)",
        "SyncCore.History.Input.committed { n := 15 } (SyncCore.History.CommitResult.raced)",
        "SyncCore.History.Input.timerFired { n := 16 }",
        "SyncCore.History.Input.resetPeer 19",
    ]);
}

#[test]
fn stale_and_wrong_phase_callbacks_cannot_replace_the_active_content_or_advance_the_token() {
    let actual = common::run(
        "HistoryDiagnostics",
        &[
            "result:want",
            "result:want,read/0,gone/0,apply/0,page/0",
            "result:want,page/0,other/0,page/1,gone/1,read/1",
            "result:want,page/0,read/1,read/2,retry/1,guard/2,gone/2",
            "result:want,page/0,read/1,gone/2,gone/3,race/2,other/3",
        ],
    );
    let request = running(0, "request 0", 1);
    let reading = running(1, "reading (some 71) (42, 58) 0", 2);
    let confirmation = running(2, "confirming (some 71) (42, 58) 0", 3);
    let writing = running(3, "committing", 4);
    assert_eq!(actual, [
        format!("{{ state := {request}, effects := #[SyncCore.History.Effect.send {{ n := 0 }} {ENTRY} {BOUNDS}] }}"),
        format!("{{ state := {reading}, effects := #[SyncCore.History.Effect.readCandidates {{ n := 1 }} {ENTRY} (42, 58) [58, 50, 42] (some 71)] }}"),
        format!("{{ state := {confirmation}, effects := #[SyncCore.History.Effect.confirm {{ n := 2 }} {ENTRY} [46, 54, 44] (some 71)] }}"),
        format!("{{ state := {writing}, effects := #[SyncCore.History.Effect.commit {{ n := 3 }} {{ entry := {ENTRY}, content := some 71, closed := (42, 58), gone := [46, 54] }}] }}"),
        format!("{{ state := {writing}, effects := #[] }}"),
    ]);
}

#[test]
fn cancelled_confirmations_and_old_timers_cannot_finish_the_replacement_request() {
    let actual = common::run(
        "HistoryDiagnostics",
        &[
            "result:want,page/0,read/1,drop",
            "result:want,page/0,read/1,drop,want,gone/2",
            "result:want,fail/0",
            "result:want,fail/0,timer/1,timer/1",
            "state:want,page/0,read/1,gone/2,stale/3",
            "result:want,page/0,read/1,gone/2,stale/3,reset/19,timer/4",
        ],
    );
    let request = running(3, "request 0", 4);
    let restarted = running(5, "request 0", 6);
    assert_eq!(actual, [
        "{ state := { wanted := [], running := [], waiting := [], paused := [], nextToken := 3 }, effects := #[SyncCore.History.Effect.cancel { n := 2 }] }".to_owned(),
        format!("{{ state := {request}, effects := #[] }}"),
        format!("{{ state := {{ wanted := [(SyncCore.History.Source.view, {ENTRY})], running := [], waiting := [{{ entry := {ENTRY}, timer := some {{ n := 1 }}, failures := 1 }}], paused := [], nextToken := 2 }}, effects := #[SyncCore.History.Effect.startTimer {{ n := 1 }} 200] }}"),
        format!("{{ state := {{ wanted := [(SyncCore.History.Source.view, {ENTRY})], running := [{{ token := {{ n := 2 }}, source := SyncCore.History.Source.view, entry := {ENTRY}, stage := SyncCore.History.Stage.request 1 }}], waiting := [{{ entry := {ENTRY}, timer := none, failures := 1 }}], paused := [], nextToken := 3 }}, effects := #[] }}"),
        format!("{{ wanted := [(SyncCore.History.Source.view, {ENTRY})], running := [], waiting := [], paused := [({ENTRY}, {{ n := 4 }})], nextToken := 5 }}"),
        format!("{{ state := {restarted}, effects := #[] }}"),
    ]);
}

#[test]
fn nested_equality_distinguishes_pending_data_from_already_emitted_commit_plans() {
    let actual = common::run(
        "HistoryDiagnostics",
        &[
            "eq:want:want",
            "eq:want:want,apply/0",
            "stateEq:want:want,apply/0",
            "stageEq:want:want,fail/0,timer/1",
            "stageEq:want,page/0:want,other/0",
            "stageEq:want,page/0:want,narrow/0",
            "stageEq:want,page/0:want,page/0,read/1",
            "stageEq:want,page/0,read/1:want,other/0,read/1",
            "stageEq:want,page/0,read/1:want,narrow/0,inside/1",
            "fillEq:want:sparse",
            "fillEq:want:want,drop,want",
            "fillEq:want,page/0:want,page/0,other/0",
            "waitingEq:want,fail/0:want,fail/0,timer/1",
            "waitingEq:want,fail/0:want,fail/0,timer/99",
            "stateEq:want,page/0,read/1,gone/2:want,page/0,read/1,saved/2",
            "eq:want,page/0,read/1,gone/2:want,page/0,read/1,saved/2",
            "eq:want,page/0,read/1,gone/2,apply/3:want,page/0,read/1,gone/2,guard/3",
            "eq:want,page/0,read/1,gone/2,apply/3:want,page/0,read/1,gone/2,race/3",
        ],
    );
    assert_eq!(
        actual,
        [
            "true", "false", "true", "false", "false", "false", "false", "false", "false", "false",
            "false", "true", "false", "true", "true", "false", "true", "false",
        ]
    );
}

#[test]
fn host_range_is_shared_by_candidate_read_and_commit_even_when_confirmation_reports_nothing() {
    let actual = common::run(
        "HistoryDiagnostics",
        &[
            "range:want,page/0",
            "range:want,page/0,read/1,saved/2",
            "range:want,narrow/0",
            "range:want,narrow/0,inside/1,saved/2",
            "range:want,same/0",
            "range:want,same/0,read/1,saved/2",
            "effects:want,page/0,read/1,retry/2",
            "effects:want,page/0,read/1,denied/2",
        ],
    );
    assert_eq!(
        actual,
        [
            "{ lo := 42, hi := 58 }",
            "{ lo := 42, hi := 58 }",
            "{ lo := 42, hi := 52 }",
            "{ lo := 42, hi := 52 }",
            "{ lo := 1, hi := 2147483646 }",
            "{ lo := 1, hi := 2147483646 }",
            "#[SyncCore.History.Effect.startTimer { n := 3 } 200]",
            "#[SyncCore.History.Effect.startTimer { n := 3 } 20000]",
        ]
    );
}
