mod common;

const TAGGED_RESET: &str = concat!(
    "{ input := SyncCore.Sync.Input.channels ",
    "(SyncCore.Channels.Input.resetAsked [{ id := 9 }] false), tag := some 0 }",
);

fn config(kind: &str) -> String {
    format!(
        "{{ kind := SyncCore.Account.PolicyKind.{kind}, gapWaitMillis := 81, channelLimit := 37, \
         capMillis := 333, refreshScalePerMille := 625 }}"
    )
}

fn section<'a>(source: &'a str, left: &str, right: &str) -> &'a str {
    source
        .split_once(left)
        .unwrap_or_else(|| panic!("Missing {left}"))
        .1
        .split_once(right)
        .unwrap_or_else(|| panic!("Missing {right}"))
        .0
}

#[test]
fn non_timer_inputs_route_to_their_domain_with_exact_host_effect_payloads() {
    let cases = [
        ("account", "SyncCore.Account.Effect.barrierPassed #[2, 0, 2] #[6, 3]"),
        ("channels", "SyncCore.Channels.Effect.send { n := 21 } (SyncCore.Channels.Request.difference { id := 9 } 39 37)"),
        ("chatList", "SyncCore.ChatList.Effect.send { n := 21 } { folder := 1, index := { timestamp := 701, messageId := 63, peer := 9 } }"),
        ("history", concat!(
            "history/readCandidates { n := 21 } { peer := 9, thread := some 0, space := 2 } ",
            "SyncCore.History.Direction.range 50 41 12 true { lo := 41, hi := 40 } [8, 2, 8] some 0",
        )),
        ("topicList", "SyncCore.TopicList.Effect.confirm { n := 21 } { peer := 9, index := some { timestamp := 700, messageId := 64, thread := 0 } } [4, 2, 4]"),
        ("readState", "SyncCore.ReadState.Effect.send { n := 21 } { peer := 9, thread := some 0 } (SyncCore.ReadState.Request.push 31)"),
        ("outbox", concat!(
            "SyncCore.Outbox.Effect.send { n := 21 } { slot := { tag := SyncCore.Outbox.Tag.drafts, ",
            "key := SyncCore.Outbox.EntryKey.thread 9 (some 0) }, first := 0, last := 33 }",
        )),
        ("priority", "SyncCore.Priority.Effect.release (SyncCore.Priority.Class.background) true"),
        ("refs", concat!(
            "SyncCore.Refs.Effect.commit { n := 21 } (SyncCore.Refs.Plan.rejected { peer := 9, ",
            "kind := SyncCore.Refs.Kind.story } 0 (SyncCore.RequestError.definite 404 \"MISSING\"))",
        )),
        ("counters", concat!(
            "SyncCore.Counters.Effect.send { n := 21 } (SyncCore.Counters.Request.fill { peer := 9, ",
            "thread := some 0, kind := SyncCore.Counters.Kind.reaction } 4 17)",
        )),
        ("refresh", "SyncCore.Refresh.Effect.send { n := 21 } (SyncCore.Refresh.Entry.appConfiguration) false"),
    ];
    let arguments = cases.map(|(domain, _)| format!("route:{domain}"));
    let actual = common::run(
        "OneBoundaryEdges",
        &arguments.each_ref().map(String::as_str),
    );
    for ((domain, effect), observed) in cases.iter().zip(actual) {
        assert_eq!(observed, format!("SyncCore.One.Domain.{domain} | {effect}"));
    }
}

#[test]
fn policy_dispatch_preserves_explicit_limits_and_refresh_scale() {
    let actual = common::run("OneBoundaryEdges", &["policy:main", "policy:extension"]);
    for (kind, observed) in ["mainApp", "notificationExtension"].into_iter().zip(actual) {
        assert_eq!(
            observed,
            format!(
                "{} | SyncCore.Channels.PolicyKind.{kind} | SyncCore.Priority.PolicyKind.{kind}",
                config(kind)
            )
        );
    }
}

#[test]
fn clock_identity_preserves_wall_values_above_u64_and_distinguishes_timer_clocks() {
    let actual = common::run("OneBoundaryEdges", &["clock"]);
    assert_eq!(
        actual,
        ["{ wall := 18446744073709551616, up := 90, connected := 70 } | [true, false, false, false, false, true, true]"],
    );
}

#[test]
fn prestart_reset_keeps_a_zero_tag_and_runs_after_the_store_reports_state() {
    let actual = common::run(
        "OneBoundaryEdges",
        &["state:main:heads", "state:extension:heads"],
    );
    assert_eq!(
        actual,
        [
            concat!(
                "[none, none, some (SyncCore.One.Head.posted 0), none] | ",
                "[#[], #[\"readStoredStateForStart\"], #[\"more\"], ",
                "#[\"SyncCore.Channels.Effect.readState { n := 0 } { id := 9 }\"]]",
            ),
            concat!(
                "[none, some (SyncCore.One.Head.posted 0), some (SyncCore.One.Head.posted 0), none] | ",
                "[#[], #[\"more\"], #[], #[\"SyncCore.Channels.Effect.readState { n := 0 } { id := 9 }\"]]",
            ),
        ]
    );
}

#[test]
fn state_diagnostics_show_clamped_clocks_and_the_reset_in_the_correct_queue() {
    let actual = common::run(
        "OneBoundaryEdges",
        &[
            "state:main:initial",
            "state:main:posted",
            "state:extension:posted",
            "state:main:ran",
            "state:extension:ran",
        ],
    );
    let expected = [
        (
            "mainApp",
            "{ wall := 0, up := 0, connected := 0 }",
            "[]",
            "false, beforeStart := [], startReadAsked := false",
            false,
        ),
        (
            "mainApp",
            "{ wall := 810, up := 70, connected := 55 }",
            "[]",
            &format!("false, beforeStart := [{TAGGED_RESET}], startReadAsked := true"),
            false,
        ),
        (
            "notificationExtension",
            "{ wall := 810, up := 70, connected := 55 }",
            &format!("[{TAGGED_RESET}]"),
            "true, beforeStart := [], startReadAsked := false",
            false,
        ),
        (
            "mainApp",
            "{ wall := 800, up := 75, connected := 58 }",
            "[]",
            "true, beforeStart := [], startReadAsked := true",
            true,
        ),
        (
            "notificationExtension",
            "{ wall := 800, up := 75, connected := 58 }",
            "[]",
            "true, beforeStart := [], startReadAsked := false",
            true,
        ),
    ];
    for ((kind, clock, pending, gate, ran), observed) in expected.iter().zip(actual) {
        assert_eq!(
            section(&observed, "{ config := ", ", clock := "),
            config(kind)
        );
        assert_eq!(section(&observed, ", clock := ", ", sync := "), *clock);
        assert_eq!(
            section(&observed, ", glue := { pending := ", ", launched := "),
            *pending
        );
        assert_eq!(
            section(&observed, "}, started := ", ", askedOwed := "),
            *gate
        );
        let channels = section(&observed, ", channels := { policy := ", ", chatList := ");
        let empty = "[], accountAsked := [], nextToken := 0 }";
        let running = concat!(
            "[({ id := 9 }, { stored := none, running := some (SyncCore.Channels.Running.read { n := 0 } true), ",
            "held := #[], sources := #[], wantPoll := false, wantReset := false, reachable := true, watchers := 0, ",
            "viewWant := false, viewOnly := false, timeout := 30, viewTimer := none, excluded := false })], ",
            "accountAsked := [], nextToken := 1 }",
        );
        let rows = if *ran { running } else { empty };
        assert_eq!(
            channels,
            format!("{{ limit := 37, kind := SyncCore.Channels.PolicyKind.{kind} }}, channels := {rows}")
        );
    }
}

#[test]
fn ranking_respects_prefixes_stable_ties_and_the_page_slots_of_excluded_entries() {
    let actual = common::run(
        "OneBoundaryEdges",
        &["rank:0", "rank:2", "rank:3", "rank:4", "rank:6", "rank:99"],
    );
    assert_eq!(
        actual,
        [
            "[6, 8]",
            "[4, 6, 8]",
            "[4, 6, 8]",
            "[4, 2, 6, 8]",
            "[4, 2, 1, 9, 6, 8]",
            "[4, 2, 1, 9, 3, 5, 6, 8]",
        ],
    );
}

#[test]
fn page_diagnostics_distinguish_empty_ranks_ordinary_entries_and_already_stored_tops() {
    let actual = common::run("OneBoundaryEdges", &["page"]);
    assert_eq!(
        actual,
        [concat!(
            "{ known := true, store := [{ channel := some { id := 1 }, rank := [5] }, ",
            "{ channel := some { id := 2 }, rank := [5, 0] }, { channel := none, rank := [5, 2] }, ",
            "{ channel := some { id := 3 }, rank := [4, 9] }, { channel := some { id := 4 }, rank := [5, 0] }, ",
            "{ channel := some { id := 5 }, rank := [] }], named := [{ id := 4 }, { id := 6 }, { id := 7 }, ",
            "{ id := 3 }, { id := 8 }, { id := 6 }, { id := 9 }], tops := ",
            "[{ channel := { id := 4 }, rank := [6], stored := false }, ",
            "{ channel := { id := 7 }, rank := [5, 1], stored := true }, ",
            "{ channel := { id := 3 }, rank := [2], stored := false }, ",
            "{ channel := { id := 9 }, rank := [5], stored := false }], ",
            "channels := [{ id := 4 }, { id := 2 }, { id := 1 }, { id := 9 }, { id := 6 }, { id := 8 }], ",
            "lastPending := [{ id := 2 }], inChain := true, generation := 11, holeAbove := true }",
        )]
    );
}
