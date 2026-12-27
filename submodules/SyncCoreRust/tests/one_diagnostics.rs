mod common;

const SLOT: &str =
    "{ tag := SyncCore.Outbox.Tag.drafts, key := SyncCore.Outbox.EntryKey.thread 7 (some 31) }";
const TOP: &str = "{ channel := { id := 7 }, rank := [3, 9], stored := true }";
const ENTRIES: &str =
    "[{ channel := some { id := 7 }, rank := [3, 9] }, { channel := none, rank := [1] }]";
const COMMIT: &str = "SyncCore.Sync.Input.chatList (SyncCore.ChatList.Input.committed { n := 5 } (SyncCore.ChatList.CommitResult.applied))";
const HISTORY: &str = concat!(
    "{ key := { peer := 7, thread := some 31, space := 2 }, direction := SyncCore.History.Direction.around 42, count := 60, ",
    "shape := { aroundInfers := false, sparseAround := true, implicit := false, reconciles := false, validates := false, occupied := false } }"
);
const READ: &str = "{ peer := 7, thread := some 31 }";
const REFERENCE: &str = "{ peer := 7, kind := SyncCore.Refs.Kind.topic }";

fn row() -> String {
    format!("{{ slot := {SLOT}, first := 12, last := 16 }}")
}

#[test]
fn host_inputs_name_the_source_of_resets_and_separate_local_and_reported_positions() {
    let cases = [
        ("launch", "launched"),
        ("read", "storedStateRead true (some #[{ folder := 1, index := { timestamp := 101, messageId := 42, peer := 7 } }])"),
        ("named", &format!("namedResets [{{ id := 7 }}, {{ id := 8 }}] [{TOP}] true")),
        ("owed", "owedResets [{ id := 8 }, { id := 7 }]"),
        ("commit", &format!("pageCommitted ({COMMIT}) 29 [{{ channel := {{ id := 7 }}, stored := some {{ pts := 13, invalidated := some 11 }}, reachable := true, pts := some 17, source := 23 }}]")),
        ("first", &format!("firstPage {ENTRIES} true")),
        ("end", "firstPageChainEnd 6"),
        ("enabled", "refreshEnabled"),
        ("foreground", "foreground"),
        ("wake", "wake"),
        ("online", "connected true"),
        ("flush", &format!("outboxFlush [{SLOT}]")),
    ];
    let args = cases.map(|(key, _)| format!("host:{key}"));
    let actual = common::run("OneDiagnostics", &args.each_ref().map(String::as_str));
    for ((key, expected), result) in cases.iter().zip(actual) {
        assert_eq!(
            result,
            format!("SyncCore.One.HostInput.{expected}"),
            "{key}"
        );
    }
}

#[test]
fn empty_glue_starts_catching_up_without_holds_timers_or_pending_work() {
    assert_eq!(common::run("OneDiagnostics", &["empty"]), [concat!(
        "{ pending := [], launched := false, launchHold := false, accountCatchingUp := true, ",
        "resumeHold := false, refreshEnabled := false, refreshLaunched := false, ",
        "kept := { history := [], readStates := [], refs := [], outbox := [], waitingForIdle := [], channelEffects := [] }, ",
        "started := false, beforeStart := [], startReadAsked := false, askedOwed := [], paced := [], ",
        "page := { known := false, store := [], named := [], tops := [], channels := [], lastPending := [], ",
        "inChain := false, generation := 0, holeAbove := false }, timers := [], timerSeq := 0, connectedNow := false, ",
        "resumeUntil := none, holdStart := 0, delayOf := [], lastWake := (none, none) }"
    )]);
}

#[test]
fn glue_snapshot_preserves_tagged_and_internal_inputs_page_order_delays_and_both_clocks() {
    let posted = format!("{{ input := {COMMIT}, tag := some 29 }}");
    let row = row();
    let expected = [
        &format!("{{ pending := [{posted}], launched := true, launchHold := true, accountCatchingUp := false, "),
        "resumeHold := true, refreshEnabled := true, refreshLaunched := true, ",
        &format!("kept := {{ history := [(SyncCore.History.Source.thread, {HISTORY})], readStates := [{READ}], refs := [{REFERENCE}], "),
        &format!("outbox := [({row}, false)], waitingForIdle := [({row}, true)], "),
        "channelEffects := [SyncCore.Channels.Effect.readState { n := 4 } { id := 7 }] }, started := true, ",
        "beforeStart := [{ input := SyncCore.Sync.Input.account (SyncCore.Account.Input.launched), tag := none }], ",
        &format!("startReadAsked := true, askedOwed := [{{ id := 7 }}], paced := [{posted}], "),
        &format!("page := {{ known := true, store := {ENTRIES}, named := [{{ id := 7 }}, {{ id := 8 }}], tops := [{TOP}], "),
        "channels := [{ id := 8 }], lastPending := [{ id := 7 }], inChain := true, generation := 6, holeAbove := true }, ",
        "timers := [{ domain := SyncCore.One.Domain.refresh, token := { n := 8 }, kind := SyncCore.One.ClockKind.connected, ",
        "due := 500, wallAt := some 900, seq := 2 }], timerSeq := 3, connectedNow := true, resumeUntil := some 600, ",
        &format!("holdStart := 100, delayOf := [({SLOT}, {{ n := 8 }})], lastWake := (none, some 500) }}"),
    ].concat();
    assert_eq!(common::run("OneDiagnostics", &["glue"]), [expected]);
}

#[test]
fn reoffers_keep_read_threads_reference_kinds_and_the_outbox_pull_flag() {
    let row = row();
    assert_eq!(common::run("OneDiagnostics", &["reoffers"]), [format!(
        "[SyncCore.One.Reoffer.history (SyncCore.History.Source.thread) {HISTORY}, SyncCore.One.Reoffer.readState {READ}, SyncCore.One.Reoffer.refs {REFERENCE}, SyncCore.One.Reoffer.outbox {row} false]"
    )]);
}

#[test]
fn host_tags_and_machine_timer_tokens_remain_distinguishable_before_run() {
    let actual = common::run("OneDiagnostics", &["heads", "inputs", "probe"]);
    assert_eq!(actual[0], "[SyncCore.One.Head.posted 29, SyncCore.One.Head.launched, SyncCore.One.Head.made (SyncCore.One.Domain.chatList), SyncCore.One.Head.fired (SyncCore.One.Domain.refresh) { n := 8 }]");
    assert_eq!(actual[1], format!("[SyncCore.One.Input.post ({COMMIT}) 29, SyncCore.One.Input.host (SyncCore.One.HostInput.connected false), SyncCore.One.Input.run]"));
    assert_eq!(actual[2], "{ held := true, phase := SyncCore.Priority.Status.chatListCurrent, pendingEmpty := false, keptChannelEffects := 1, settleTimers := 2, started := true, pageChannels := #[{ id := 8 }, { id := 7 }] }");
}

fn compare_variants(kind: &str, pairs: &[(&str, &str)]) {
    let inputs: Vec<_> = pairs
        .iter()
        .flat_map(|(a, b)| {
            [
                format!("{kind}:{a}:{a}"),
                format!("{kind}:{a}:{b}"),
                format!("{kind}:{b}:{a}"),
                format!("{kind}:{b}:{b}"),
            ]
        })
        .collect();
    let actual = common::run(
        "OneDiagnostics",
        &inputs.iter().map(String::as_str).collect::<Vec<_>>(),
    );
    for (pair, values) in pairs.iter().zip(actual.as_chunks::<4>().0) {
        assert_eq!(
            values.as_slice(),
            ["true", "false", "false", "true"],
            "{pair:?}"
        );
    }
}

#[test]
fn host_identity_checks_hole_peers_commit_results_local_pts_invalidation_and_slot_threads() {
    compare_variants(
        "host",
        &[
            ("read", "peer"),
            ("commit", "stale"),
            ("commit", "pts"),
            ("commit", "invalidated"),
            ("flush", "thread"),
        ],
    );
}

#[test]
fn populated_glue_compares_nested_held_work_timers_and_page_order() {
    let fields = [
        "tag", "rank", "order", "clock", "deadline", "token", "wake", "shape", "read", "ref",
        "range", "pull", "channel",
    ];
    compare_variants("glue", &fields.map(|field| ("full", field)));
}
