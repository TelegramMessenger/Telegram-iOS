mod common;

const CHAT: &str = "{ peer := 13, thread := none, kind := SyncCore.Counters.Kind.mention }";
const TOPIC: &str = "{ peer := 13, thread := some 0, kind := SyncCore.Counters.Kind.reaction }";
const POLL: &str = "{ peer := 13, thread := some 8, kind := SyncCore.Counters.Kind.pollVote }";
const T: &str = "{ n := 5 }";
const DENIAL: &str = r#"SyncCore.RequestError.definite 403 "DENIED""#;

fn check(cases: &[(&str, &str)]) {
    let args: Vec<_> = cases.iter().map(|case| case.0).collect();
    let actual = common::run("CounterDiagnostics", &args);
    for ((input, expected), observed) in cases.iter().zip(actual) {
        assert_eq!(observed, *expected, "{input}");
    }
}

#[test]
fn input_diagnostics_distinguish_threads_kinds_ranges_and_remote_content() {
    check(&[
        ("input:show", &format!("SyncCore.Counters.Input.visible [{CHAT}, {TOPIC}, {POLL}]")),
        ("input:no", &format!("SyncCore.Counters.Input.stats {CHAT} false")),
        ("input:jump/2/45", &format!("SyncCore.Counters.Input.jump {TOPIC} 2 45")),
        ("input:read/29", &format!("SyncCore.Counters.Input.readAll {POLL} 29")),
        ("input:ack/5/71", &format!("SyncCore.Counters.Input.answered {T} (SyncCore.Counters.Answer.answered 71)")),
        ("input:fail/5", &format!("SyncCore.Counters.Input.answered {T} (SyncCore.Counters.Answer.failed (SyncCore.RequestError.transient))")),
        ("input:wait/5", &format!("SyncCore.Counters.Input.answered {T} (SyncCore.Counters.Answer.failed (SyncCore.RequestError.floodWait 9))")),
        ("input:deny/5", &format!("SyncCore.Counters.Input.answered {T} (SyncCore.Counters.Answer.failed ({DENIAL}))")),
        ("input:split/5", &format!("SyncCore.Counters.Input.committed {T} (SyncCore.Counters.CommitResult.done [{TOPIC}] [{POLL}])")),
        ("input:more/5", &format!("SyncCore.Counters.Input.committed {T} (SyncCore.Counters.CommitResult.more)")),
        ("input:timer/5", &format!("SyncCore.Counters.Input.timerFired {T}")),
    ]);
}

#[test]
fn effect_diagnostics_keep_request_shapes_and_rejection_context() {
    check(&[
        ("effect:confirm", &format!("SyncCore.Counters.Effect.send {T} (SyncCore.Counters.Request.confirm [{TOPIC}, {POLL}])")),
        ("effect:fill", &format!("SyncCore.Counters.Effect.send {T} (SyncCore.Counters.Request.fill {TOPIC} 2 45)")),
        ("effect:read", &format!("SyncCore.Counters.Effect.send {T} (SyncCore.Counters.Request.readAll {POLL} 29)")),
        ("effect:confirmed", &format!("SyncCore.Counters.Effect.commit {T} (SyncCore.Counters.Plan.confirmed [{TOPIC}, {POLL}] 71)")),
        ("effect:filled", &format!("SyncCore.Counters.Effect.commit {T} (SyncCore.Counters.Plan.filled {TOPIC} 2 45 71)")),
        ("effect:settled", &format!("SyncCore.Counters.Effect.commit {T} (SyncCore.Counters.Plan.read {POLL} 29 71)")),
        ("effect:rejected", &format!("SyncCore.Counters.Effect.commit {T} (SyncCore.Counters.Plan.rejected (SyncCore.Counters.Request.readAll {POLL} 29) ({DENIAL}))")),
        ("effect:timer", &format!("SyncCore.Counters.Effect.startTimer {T} 300")),
        ("effect:cancel", &format!("SyncCore.Counters.Effect.cancel {T}")),
    ]);
}

#[test]
fn input_and_effect_identity_include_order_tokens_bounds_and_host_payloads() {
    check(&[
        ("input:show:show", "true"),
        ("input:show:reverse", "false"),
        ("input:yes:no", "false"),
        ("input:jump/2/45:jump/3/45", "false"),
        ("input:jump/2/45:jump/2/46", "false"),
        ("input:read/0:read/1", "false"),
        ("input:ack/5/71:ack/5/71", "true"),
        ("input:ack/5/71:ack/5/72", "false"),
        ("input:ack/5/71:ack/6/71", "false"),
        ("input:fail/5:wait/5", "false"),
        ("input:split/5:swap/5", "false"),
        ("input:split/5:more/5", "false"),
        ("input:timer/5:timer/6", "false"),
        ("effect:confirm:reverse", "false"),
        ("effect:read:fill", "false"),
        ("effect:confirmed:confirmed", "true"),
        ("effect:filled:higher", "false"),
        ("effect:filled:content", "false"),
        ("effect:rejected:rejected", "true"),
        ("effect:rejected:version", "false"),
        ("effect:rejected:reason", "false"),
        ("effect:timer:cancel", "false"),
    ]);
}

#[test]
fn state_identity_forgets_content_that_remains_in_emitted_plans() {
    check(&[
        ("state:show:show,show", "true"),
        ("state:show:reverse", "false"),
        ("state:show:show,timer/9", "true"),
        ("state:show,timer/0:show,timer/1", "true"),
        ("state:chat,timer/0:chat,timer/0,no", "false"),
        ("state:chat,timer/0:chat,timer/0,no,yes", "true"),
        ("state:read/7:read/7,read/8", "false"),
        ("state:read/7,read/8:read/7,read/9,read/8", "true"),
        ("state:read/7,ack/0/1:read/7,ack/0/2", "true"),
        ("step:read/7,ack/0/1:read/7,ack/0/2", "false"),
        ("step:read/7,ack/0/1:read/7,ack/0/1,fail/0", "true"),
        ("step:jump/2/45,wait/0:jump/2/45,fail/0", "true"),
        ("state:jump/2/45,fail/0:jump/2/46,fail/0", "false"),
        (
            "state:show,timer/0,ack/2/8,split/4:show,timer/0,ack/2/8,swap/4",
            "false",
        ),
    ]);
}

#[test]
fn state_snapshots_expose_backoff_and_pending_versions_without_host_content() {
    let empty = "{ visible := [], arriving := [], asked := [], ended := [], unsettled := [], wanted := [], running := [], waiting := [], reAsk := [], reAskTimers := [], settleTimers := [], quietTimer := none, capTimer := none, nextToken := 0 }";
    let arriving = empty
        .replace("visible := []", &format!("visible := [{CHAT}]"))
        .replace("arriving := []", &format!("arriving := [{CHAT}]"))
        .replace("quietTimer := none", "quietTimer := some { n := 0 }")
        .replace("capTimer := none", "capTimer := some { n := 1 }")
        .replace("nextToken := 0", "nextToken := 2");
    let failed = empty
        .replace("wanted := []", &format!("wanted := [SyncCore.Counters.Want.fill {TOPIC} 2 45]"))
        .replace("waiting := []", &format!("waiting := [{{ slot := SyncCore.Counters.Slot.fill {TOPIC}, timer := some {{ n := 1 }}, failures := 1 }}]"))
        .replace("nextToken := 0", "nextToken := 2");
    let pending = empty
        .replace("wanted := []", &format!("wanted := [SyncCore.Counters.Want.readAll {POLL} 30]"))
        .replace("running := []", &format!("running := [{{ token := {{ n := 1 }}, request := SyncCore.Counters.Request.readAll {POLL} 29, failures := 0, stage := SyncCore.Counters.Stage.committing }}]"))
        .replace("nextToken := 0", "nextToken := 2");
    check(&[
        ("state:hide", empty),
        ("state:chat", &arriving),
        ("state:jump/2/45,fail/0", &failed),
        ("state:read/29,read/30,ack/0/71", &pending),
    ]);
}

#[test]
fn arrival_batches_topics_before_chat_and_reasks_only_raced_keys() {
    let expected = format!(
        "#[SyncCore.Counters.Effect.startTimer {{ n := 0 }} 300, SyncCore.Counters.Effect.startTimer {{ n := 1 }} 1000, SyncCore.Counters.Effect.send {{ n := 2 }} (SyncCore.Counters.Request.confirm [{TOPIC}, {POLL}]), SyncCore.Counters.Effect.send {{ n := 3 }} (SyncCore.Counters.Request.confirm [{CHAT}]), SyncCore.Counters.Effect.commit {{ n := 4 }} (SyncCore.Counters.Plan.confirmed [{TOPIC}, {POLL}] 71), SyncCore.Counters.Effect.startTimer {T} 1000, SyncCore.Counters.Effect.send {{ n := 6 }} (SyncCore.Counters.Request.confirm [{TOPIC}])]"
    );
    check(&[("flow:show,timer/1,ack/2/71,split/4,timer/5", &expected)]);
}

#[test]
fn fill_races_and_partial_reads_preserve_ranges_and_superseding_versions() {
    let fill = format!("SyncCore.Counters.Request.fill {TOPIC} 2 45");
    let raced = format!("#[SyncCore.Counters.Effect.send {{ n := 0 }} ({fill}), SyncCore.Counters.Effect.commit {{ n := 1 }} (SyncCore.Counters.Plan.filled {TOPIC} 2 45 71), SyncCore.Counters.Effect.send {{ n := 2 }} ({fill})]");
    let partial = format!("#[SyncCore.Counters.Effect.send {{ n := 0 }} (SyncCore.Counters.Request.readAll {POLL} 29), SyncCore.Counters.Effect.commit {{ n := 1 }} (SyncCore.Counters.Plan.read {POLL} 29 71), SyncCore.Counters.Effect.send {{ n := 2 }} (SyncCore.Counters.Request.readAll {POLL} 30)]");
    check(&[
        ("flow:jump/2/45,ack/0/71,split/1", &raced),
        ("flow:read/29,ack/0/71,read/30,more/1", &partial),
    ]);
}

#[test]
fn confirmed_stats_start_settlement_without_forgetting_pending_reask() {
    let base = format!(
        "{{ visible := [{CHAT}], arriving := [], asked := [{CHAT}], ended := [], unsettled := [], wanted := [], running := [], waiting := [], reAsk := [({CHAT}, 1)], reAskTimers := [({CHAT}, {{ n := 4 }})], settleTimers := [({CHAT}, {{ n := 5 }})], quietTimer := none, capTimer := none, nextToken := 6 }}"
    );
    let settled = format!(
        "{{ visible := [{CHAT}], arriving := [], asked := [{CHAT}], ended := [], unsettled := [], wanted := [], running := [], waiting := [], reAsk := [], reAskTimers := [({CHAT}, {{ n := 4 }})], settleTimers := [], quietTimer := none, capTimer := none, nextToken := 6 }}"
    );
    check(&[
        ("state:chat,timer/0,no,ack/2/71,done/3,yes", &base),
        (
            "state:chat,timer/0,no,ack/2/71,done/3,yes,timer/5",
            &settled,
        ),
    ]);
}
