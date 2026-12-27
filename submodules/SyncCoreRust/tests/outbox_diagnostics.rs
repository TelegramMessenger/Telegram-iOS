mod common;

const STICKERS: &str =
    "{ tag := SyncCore.Outbox.Tag.installedStickers, key := SyncCore.Outbox.EntryKey.global }";
const FILTERS: &str =
    "{ tag := SyncCore.Outbox.Tag.chatListFilters, key := SyncCore.Outbox.EntryKey.global }";

fn entry(slot: &str, first: u32, last: u32) -> String {
    format!("{{ slot := {slot}, first := {first}, last := {last} }}")
}

#[test]
fn diagnostics_distinguish_every_key_kind_and_separate_shared_rules_from_slot_identity() {
    let actual = common::run(
        "OutboxDiagnostics",
        &[
            "slot:stickers",
            "slot:read",
            "slot:draft",
            "slot:chat",
            "slot:pin",
            "slot:keywords",
            "rules:stickers:masks",
            "keys:stickers:masks",
            "slots:stickers:masks",
            "rules:draft:chat",
            "keys:draft:chat",
            "slots:draft:chat",
            "rules:story:read",
            "keys:story:read",
            "slots:story:read",
            "keys:pin:keywords",
            "rules:stickers:filters",
            "slots:pin:pin",
        ],
    );
    assert_eq!(actual, [
        STICKERS,
        "{ tag := SyncCore.Outbox.Tag.consumeContents, key := SyncCore.Outbox.EntryKey.peer 19 }",
        "{ tag := SyncCore.Outbox.Tag.drafts, key := SyncCore.Outbox.EntryKey.thread 19 (some 0) }",
        "{ tag := SyncCore.Outbox.Tag.drafts, key := SyncCore.Outbox.EntryKey.thread 19 none }",
        "{ tag := SyncCore.Outbox.Tag.pinnedChats, key := SyncCore.Outbox.EntryKey.folder 7 }",
        "{ tag := SyncCore.Outbox.Tag.emojiKeywords, key := SyncCore.Outbox.EntryKey.language 7 }",
        "true", "true", "false", "true", "false", "false",
        "false", "true", "false", "false", "false", "true",
    ]);
}

#[test]
fn rule_diagnostics_capture_merge_method_cancellation_and_background_delay() {
    let rules = [
        (
            "stickers",
            "global",
            "replaceKeepBase",
            false,
            0,
            "threeWay",
            false,
        ),
        (
            "filters",
            "global",
            "replaceKeepBase",
            true,
            0,
            "threeWay",
            false,
        ),
        (
            "draft",
            "thread",
            "replace",
            true,
            2000,
            "lastWriter",
            false,
        ),
        (
            "pin",
            "folder",
            "replaceKeepBase",
            true,
            2000,
            "threeWay",
            false,
        ),
        (
            "story",
            "peer",
            "keepHighest",
            true,
            0,
            "fireAndForget",
            false,
        ),
        ("read", "peer", "union", false, 0, "fireAndForget", false),
        ("remove", "peer", "append", false, 0, "apply", false),
        (
            "keywords",
            "language",
            "keepExisting",
            false,
            0,
            "serverWins",
            true,
        ),
        (
            "gifs",
            "global",
            "onePendingSync",
            false,
            0,
            "serverWins",
            false,
        ),
        (
            "log",
            "global",
            "append",
            false,
            30000,
            "fireAndForget",
            true,
        ),
    ];
    let inputs: Vec<_> = rules.iter().map(|row| format!("rule:{}", row.0)).collect();
    let args: Vec<_> = inputs.iter().map(String::as_str).collect();
    let actual = common::run("OutboxDiagnostics", &args);
    for (observed, (tag, key, mode, cancel, delay, merge, background)) in actual.iter().zip(rules) {
        assert_eq!(observed, &format!("{{ key := SyncCore.Outbox.KeyKind.{key}, coalescing := SyncCore.Outbox.Coalescing.{mode}, cancelRunning := {cancel}, delay := {delay}, merge := SyncCore.Outbox.Merge.{merge}, background := {background} }}"), "{tag}");
    }
}

#[test]
fn callback_diagnostics_preserve_answer_order_and_rejection_reason() {
    let actual = common::run(
        "OutboxDiagnostics",
        &[
            "input:ok/7",
            "input:fail/7",
            "input:flood/7",
            "input:denied/7",
            "input:fire/8",
            "input:done/9",
            "input:pull/gifs/10",
            "input:drop/chat",
        ],
    );
    assert_eq!(actual, [
        "SyncCore.Outbox.Input.answered { n := 7 } (SyncCore.Outbox.Answer.ok [17, 8, 17])",
        "SyncCore.Outbox.Input.answered { n := 7 } (SyncCore.Outbox.Answer.failed (SyncCore.RequestError.transient))",
        "SyncCore.Outbox.Input.answered { n := 7 } (SyncCore.Outbox.Answer.failed (SyncCore.RequestError.floodWait 9))",
        "SyncCore.Outbox.Input.answered { n := 7 } (SyncCore.Outbox.Answer.failed (SyncCore.RequestError.definite 403 \"FORBIDDEN\"))",
        "SyncCore.Outbox.Input.timerFired { n := 8 }",
        "SyncCore.Outbox.Input.committed { n := 9 }",
        "SyncCore.Outbox.Input.added { slot := { tag := SyncCore.Outbox.Tag.savedGifs, key := SyncCore.Outbox.EntryKey.global }, first := 10, last := 10 } true",
        "SyncCore.Outbox.Input.removed { tag := SyncCore.Outbox.Tag.drafts, key := SyncCore.Outbox.EntryKey.thread 19 none }",
    ]);
}

#[test]
fn installed_pack_retry_merges_pending_edits_and_commits_under_the_retried_request() {
    let actual = common::run(
        "OutboxDiagnostics",
        &[
            "result:add/stickers/6/6,add/stickers/9/9",
            "result:add/stickers/6/6,add/stickers/9/9,fail/0",
            "result:add/stickers/6/6,add/stickers/9/9,fail/0,add/stickers/4/5,fire/1",
            "result:add/stickers/6/6,add/stickers/9/9,fail/0,add/stickers/4/5,fire/1,ok/0,ok/2",
            "result:add/stickers/6/6,add/stickers/9/9,fail/0,add/stickers/4/5,fire/1,ok/2,done/3",
        ],
    );
    let old = entry(STICKERS, 6, 6);
    let queued = entry(STICKERS, 9, 9);
    let failed = entry(STICKERS, 6, 9);
    let merged = entry(STICKERS, 4, 9);
    let retry = format!("{{ slot := {STICKERS}, timer := none, failures := 1 }}");
    assert_eq!(actual, [
        format!("{{ state := {{ wanted := [{queued}], running := [{{ token := {{ n := 0 }}, entry := {old}, failures := 0, stage := SyncCore.Outbox.Stage.request, request := {{ n := 0 }} }}], waiting := [], nextToken := 1 }}, effects := #[] }}"),
        format!("{{ state := {{ wanted := [{failed}], running := [], waiting := [{{ slot := {STICKERS}, timer := some {{ n := 1 }}, failures := 1 }}], nextToken := 2 }}, effects := #[SyncCore.Outbox.Effect.startTimer {{ n := 1 }} 200] }}"),
        format!("{{ state := {{ wanted := [], running := [{{ token := {{ n := 2 }}, entry := {merged}, failures := 1, stage := SyncCore.Outbox.Stage.request, request := {{ n := 2 }} }}], waiting := [{retry}], nextToken := 3 }}, effects := #[SyncCore.Outbox.Effect.send {{ n := 2 }} {merged}] }}"),
        format!("{{ state := {{ wanted := [], running := [{{ token := {{ n := 3 }}, entry := {merged}, failures := 1, stage := SyncCore.Outbox.Stage.committing, request := {{ n := 2 }} }}], waiting := [{retry}], nextToken := 4 }}, effects := #[SyncCore.Outbox.Effect.commit {{ n := 3 }} {{ n := 2 }} (SyncCore.Outbox.Plan.applied {merged} [17, 8, 17])] }}"),
        "{ state := { wanted := [], running := [], waiting := [], nextToken := 4 }, effects := #[] }".to_owned(),
    ]);
}

#[test]
fn supersession_cancels_before_resending_and_a_commit_blocks_further_cancellation() {
    let actual = common::run("OutboxDiagnostics", &[
        "effects:add/filters/8/9,add/filters/5/5",
        "effects:add/filters/8/9,add/filters/5/5,ok/0",
        "effects:add/filters/8/9,add/filters/5/5,denied/1",
        "effects:add/filters/8/9,add/filters/5/5,denied/1,add/filters/11/11",
        "effects:add/filters/8/9,add/filters/5/5,denied/1,add/filters/11/11,add/filters/12/13,done/2",
        "plan:add/filters/8/9,add/filters/5/5,ok/1",
    ]);
    let first = entry(FILTERS, 5, 9);
    let later = entry(FILTERS, 11, 13);
    assert_eq!(actual, [
        format!("#[SyncCore.Outbox.Effect.cancel {{ n := 0 }}, SyncCore.Outbox.Effect.send {{ n := 1 }} {first}]"),
        "#[]".to_owned(),
        format!("#[SyncCore.Outbox.Effect.commit {{ n := 2 }} {{ n := 1 }} (SyncCore.Outbox.Plan.rejected {first} (SyncCore.RequestError.definite 403 \"FORBIDDEN\"))]"),
        "#[]".to_owned(),
        format!("#[SyncCore.Outbox.Effect.send {{ n := 3 }} {later}]"),
        format!("SyncCore.Outbox.Plan.applied {first} [17, 8, 17]"),
    ]);
}

#[test]
fn plans_operations_and_waiting_slots_have_distinct_identity_rules() {
    let actual = common::run(
        "OutboxDiagnostics",
        &[
            "plans:add/stickers/6/9,ok/0:add/stickers/6/9,other/0",
            "plans:add/stickers/6/9,ok/0:add/stickers/6/9,denied/0",
            "plans:add/stickers/6/9,ok/0:add/stickers/6/9,fail/0,fire/1,ok/2",
            "plans:add/stickers/6/9,denied/0:add/stickers/6/10,denied/0",
            "ops:add/stickers/6/9:add/stickers/6/9,add/stickers/10/10",
            "ops:add/stickers/6/9:add/stickers/6/10",
            "ops:add/stickers/6/9:add/stickers/6/9,ok/0",
            "waits:add/draft/5/5:add/chat/5/5",
            "waits:add/draft/5/5:add/draft/6/6",
            "waits:add/draft/5/5:add/draft/5/5,fire/0",
            "states:add/stickers/6/9,ok/0:add/stickers/6/9,other/0",
            "results:add/stickers/6/9,ok/0:add/stickers/6/9,other/0",
            "results:add/stickers/6/9,fail/0:add/stickers/6/9,flood/0",
            "states:add/filters/8/9,add/filters/5/5:add/filters/5/5,add/filters/8/9",
        ],
    );
    assert_eq!(
        actual,
        [
            "false", "false", "true", "false", "true", "false", "false", "false", "true", "false",
            "true", "false", "true", "true",
        ]
    );
}
