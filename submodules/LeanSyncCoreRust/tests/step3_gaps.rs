mod common;

use std::sync::OnceLock;

type Rows = &'static [(&'static str, &'static str)];

const CASES: &[(&str, Rows)] = &[
    ("step3_account_delay_heads_resume_only_their_timer_retry_or_reset", &[
        ("ontimer|2000.main;-;batchu - 7~retry 4 fp:1:2 3;catching;5;0;none", "[(Account.Op.batchUpdates #[] #[7], some (Account.Running.request { n := 5 } (Account.Request.firstPage 1 2) 3))] Account.ChannelResets.none #[Account.Effect.send { n := 5 } (Account.Request.firstPage 1 2)]"),
        ("ontimer|2000.main;-;batchu - 7~resetWait 4 9;catching;5;0;none", "[(Account.Op.batchUpdates #[] #[7], some (Account.Running.reset { n := 5 } 9))] Account.ChannelResets.none #[Account.Effect.resetAccount { n := 5 } 9]"),
        ("ontimer|2000.main;-;batchu - 7~request 4 fp:1:2 0;catching;5;0;none", "[(Account.Op.batchUpdates #[] #[7], some (Account.Running.request { n := 4 } (Account.Request.firstPage 1 2) 0))] Account.ChannelResets.none #[]"),
        ("ontimer|2000.main;-;batchu - 7~-;catching;5;0;none", "[(Account.Op.batchUpdates #[] #[7], none)] Account.ChannelResets.none #[]"),
        ("ontimer|2000.main;-;gap~retry 4 fp:1:2 3;catching;5;0;none", "[(Account.Op.gapWait, some (Account.Running.request { n := 5 } (Account.Request.firstPage 1 2) 3))] Account.ChannelResets.none #[Account.Effect.send { n := 5 } (Account.Request.firstPage 1 2)]"),
        ("ontimer|2000.main;-;gap~resetWait 4 9;catching;5;0;none", "[(Account.Op.gapWait, some (Account.Running.reset { n := 5 } 9))] Account.ChannelResets.none #[Account.Effect.resetAccount { n := 5 } 9]"),
        ("ontimer|2000.main;-;gap~request 4 fp:1:2 0;catching;5;0;none", "[(Account.Op.gapWait, some (Account.Running.request { n := 4 } (Account.Request.firstPage 1 2) 0))] Account.ChannelResets.none #[]"),
        ("ontimer|2000.main;-;gap~-;catching;5;0;none", "[(Account.Op.gapWait, none)] Account.ChannelResets.none #[]"),
        ("ontimer|2000.main;-;custom 7~timer 4;catching;5;0;none", "[(Account.Op.custom 7, some (Account.Running.timer { n := 4 }))] Account.ChannelResets.none #[]"),
        ("ontimer|2000.main;-;-;catching;5;0;none", "[] Account.ChannelResets.none #[]"),
    ]),
    ("step3_account_barrier_probe_and_reset_wait_ignore_other_heads", &[
        ("onprobed|2000.main;-;barrier - -~-;catching;5;0;none", "[(Account.Op.stateBarrier [] #[], none)] Account.ChannelResets.none #[]"),
        ("onprobed|2000.main;-;barrier - -~custom 4;catching;5;0;none", "[(Account.Op.stateBarrier [] #[], some (Account.Running.custom { n := 4 }))] Account.ChannelResets.none #[]"),
        ("onprobed|2000.main;-;barrier 2 8~probe 4;catching;5;0;none", "[] Account.ChannelResets.none #[Account.Effect.barrierPassed #[2] #[8]]"),
        ("resetsended|2000.main;-;custom 7~-;catching;5;0;none|3", "[(Account.Op.custom 7, none)] Account.ChannelResets.none #[]"),
        ("resetsended|2000.main;-;custom 7~custom 4;catching;5;0;none|3", "[(Account.Op.custom 7, some (Account.Running.custom { n := 4 }))] Account.ChannelResets.none #[]"),
        ("resetsended|2000.main;-;custom 7~custom 4;catching;5;0;early -|-", "[(Account.Op.custom 7, some (Account.Running.custom { n := 4 }))] Account.ChannelResets.endedEarly none #[]"),
    ]),
    ("step3_channel_idle_work_respects_watchers_and_exclusion", &[
        ("pollorwait|100.main@1=10/-;-;-;-;0;0;1;0;1;0;30;-;0@-@0|1", "{ stored := some { pts := 10, invalidated := none }, running := none, held := #[], sources := #[], wantPoll := false, wantReset := false, reachable := true, watchers := 0, viewWant := false, viewOnly := false, timeout := 30, viewTimer := none, excluded := false } #[]"),
        ("pollorwait|100.main@1=10/-;-;-;-;0;0;1;1;1;0;30;-;0@-@0|1", "{ stored := some { pts := 10, invalidated := none }, running := some (Channels.Running.read { n := 0 } false), held := #[], sources := #[], wantPoll := false, wantReset := false, reachable := true, watchers := 1, viewWant := false, viewOnly := true, timeout := 30, viewTimer := none, excluded := false } #[Channels.Effect.readState { n := 0 } { id := 1 }]"),
        ("pollorwait|100.main@1=10/-;-;-;-;1;0;1;1;0;0;30;-;1@-@0|1", "{ stored := some { pts := 10, invalidated := none }, running := none, held := #[], sources := #[], wantPoll := false, wantReset := false, reachable := true, watchers := 1, viewWant := false, viewOnly := false, timeout := 30, viewTimer := none, excluded := true } #[]"),
        ("sequenceheld|100.main@1=-;-;x.13.1;-;0;0;1;0;0;0;30;-;1@-@0|1", "{ stored := none, running := none, held := #[], sources := #[], wantPoll := false, wantReset := false, reachable := true, watchers := 0, viewWant := false, viewOnly := false, timeout := 30, viewTimer := none, excluded := true } #[]"),
        ("sequenceheld|100.main@1=10/-;-;x.13.1;-;0;0;1;0;0;0;30;-;1@-@0|1", "{ stored := some { pts := 10, invalidated := none }, running := none, held := #[], sources := #[], wantPoll := false, wantReset := false, reachable := true, watchers := 0, viewWant := false, viewOnly := false, timeout := 30, viewTimer := none, excluded := true } #[]"),
        ("sequenceheld|100.main@1=10/-;-;x.13.1;-;0;0;1;0;0;0;30;-;0@-@0|1", "{ stored := some { pts := 10, invalidated := none }, running := some (Channels.Running.read { n := 0 } false), held := #[], sources := #[], wantPoll := false, wantReset := false, reachable := true, watchers := 0, viewWant := false, viewOnly := false, timeout := 30, viewTimer := none, excluded := false } #[Channels.Effect.readState { n := 0 } { id := 1 }]"),
    ]),
    ("step3_channel_awaits_its_view_timer_and_reports_held_work", &[
        ("awaits|-;-;-;-;0;0;0;0;0;0;0;-;0|3", "0"),
        ("awaits|-;-;-;-;0;0;0;0;0;0;0;3;0|3", "1"),
        ("awaits|-;read 2 0;-;-;0;0;0;0;0;0;0;3;0|3", "1"),
        ("awaits|-;read 2 0;-;-;0;0;0;0;0;0;0;-;0|3", "0"),
        ("haswork|10/-;-;x.3;-;0;0;1;0;0;0;30;-;0", "1"),
        ("haswork|10/-;-;x.3;-;0;0;1;0;0;0;30;-;1", "0"),
        ("haswork|10/-;-;-;-;0;0;1;0;0;0;30;-;0", "0"),
        ("startsreset|100.main@1=10/-;-;-;-;0;0;1;0;0;0;30;-;0@-@0|0|1", "none"),
        ("startsreset|100.main@1=10/-;read 0 1;-;-;0;0;1;0;0;0;30;-;0@-@0|0|1", "some { id := 1 }"),
        ("startsreset|100.main@1=10/-;read 0 0;-;-;0;0;1;0;0;0;30;-;0@-@0|0|1", "none"),
    ]),
    ("step3_counter_re_ask_skips_an_ended_key_and_confirm_selection_needs_a_confirm", &[
        ("reasklater|m.1.-@-@-@m.1.-@-@-@-@-@-@-@-@-@-@0|m.1.-", "[] [] #[]"),
        ("reasklater|m.1.-@-@-@-@-@-@-@-@-@-@-@-@-@0|m.1.-", "[] [({ peer := 1, thread := none, kind := Counters.Kind.mention }, { n := 0 })] #[Counters.Effect.startTimer { n := 0 } 1000]"),
        ("reasklater|m.1.-@-@-@-@-@-@1;confirm m.1.-;0;request@-@-@-@-@-@-@0|m.1.-", "[{ peer := 1, thread := none, kind := Counters.Kind.mention }] [] #[]"),
        ("reasklater|m.1.-@-@-@-@m.1.-@-@1;confirm m.1.-;0;request@-@-@-@-@-@-@0|m.1.-", "[{ peer := 1, thread := none, kind := Counters.Kind.mention }] [] #[]"),
        ("confirmany|m.1.-@-@-@-@-@fill r.2.5 3 9&confirm m.1.-@-@-@-@-@-@-@-@0", "none"),
        ("confirmany|m.1.-@-@-@-@-@confirm m.1.-&fill r.2.5 3 9@-@-@-@-@-@-@-@0", "some (Counters.Request.confirm [{ peer := 1, thread := none, kind := Counters.Kind.mention }])"),
    ]),
    ("step3_outbox_merges_only_the_matching_want_and_backoff_keeps_its_timer", &[
        ("insertwant|0|featured@g/4/5&pinned@g/1/2|featured@g/6/9", "[{ slot := { tag := Outbox.Tag.featuredSeen, key := Outbox.EntryKey.global }, first := 4, last := 9 }, { slot := { tag := Outbox.Tag.pinnedChats, key := Outbox.EntryKey.global }, first := 1, last := 2 }]"),
        ("insertwant|1|pinned@g/1/2&featured@g/4/5|featured@g/1/3", "[{ slot := { tag := Outbox.Tag.pinnedChats, key := Outbox.EntryKey.global }, first := 1, last := 2 }, { slot := { tag := Outbox.Tag.featuredSeen, key := Outbox.EntryKey.global }, first := 1, last := 5 }]"),
        ("insertwant|0|cloud@p.7/1/2&cloud@p.7/3/4|cloud@p.7/3/9", "[{ slot := { tag := Outbox.Tag.cloudRemove, key := Outbox.EntryKey.peer 7 }, first := 1, last := 2 }, { slot := { tag := Outbox.Tag.cloudRemove, key := Outbox.EntryKey.peer 7 }, first := 3, last := 9 }]"),
        ("enqueue|-^-^log@g;3;2^7|log@g/1/2", "[{ slot := { tag := Outbox.Tag.appLog, key := Outbox.EntryKey.global }, first := 1, last := 2 }] [{ slot := { tag := Outbox.Tag.appLog, key := Outbox.EntryKey.global }, timer := some { n := 3 }, failures := 2 }] #[]"),
        ("enqueue|-^-^log@g;-;2^7|log@g/1/2", "[{ slot := { tag := Outbox.Tag.appLog, key := Outbox.EntryKey.global }, first := 1, last := 2 }] [{ slot := { tag := Outbox.Tag.appLog, key := Outbox.EntryKey.global }, timer := some { n := 7 }, failures := 2 }] #[Outbox.Effect.startTimer { n := 7 } 30000]"),
    ]),
    ("step3_first_page_names_skip_entries_without_a_channel", &[
        ("firstpage|-=5&9=3|1|1=7|20", "[{ id := 1 }, { id := 9 }]"),
        ("firstpage|-=5&1=3|1|1=7|20", "[{ id := 1 }]"),
        ("name|1/-|1/1=4", "[{ id := 1 }] [] | [{ id := 1 }] [{ channel := { id := 1 }, rank := [4], stored := false }]"),
        ("name|1/1=4|1/1=4", "[{ id := 1 }] [{ channel := { id := 1 }, rank := [4], stored := false }] | [{ id := 1 }] [{ channel := { id := 1 }, rank := [4], stored := false }]"),
        ("name|1,2/1=4&2=5|-/1=6", "[{ id := 1 }, { id := 2 }] [{ channel := { id := 1 }, rank := [4], stored := false }, { channel := { id := 2 }, rank := [5], stored := false }] | [{ id := 1 }, { id := 2 }] [{ channel := { id := 2 }, rank := [5], stored := false }, { channel := { id := 1 }, rank := [6], stored := false }]"),
    ]),
    ("step3_held_references_and_history_drop_only_what_they_hold", &[
        ("holdpost|reply.1,message.2,story.3|view~5.-.a.3.1.-&preload~6.-.a.3.1.-|drop|story.3", "pass [{ peer := 1, kind := Refs.Kind.reply }, { peer := 2, kind := Refs.Kind.message }] [(History.Source.view, 5), (History.Source.preload, 6)]"),
        ("holdpost|reply.1,message.2,story.3|view~5.-.a.3.1.-&preload~6.-.a.3.1.-|drop|emoji.9", "pass [{ peer := 1, kind := Refs.Kind.reply }, { peer := 2, kind := Refs.Kind.message }, { peer := 3, kind := Refs.Kind.story }] [(History.Source.view, 5), (History.Source.preload, 6)]"),
        ("holdpost|reply.1|view~5.-.a.3.1.-&preload~6.-.a.3.1.-|unwant|preload~6.-.a.3.1.-", "consumed [{ peer := 1, kind := Refs.Kind.reply }] [(History.Source.view, 5)]"),
        ("holdpost|reply.1|view~5.-.a.3.1.-&preload~6.-.a.3.1.-|unwant|view~9.-.a.3.1.-", "pass [{ peer := 1, kind := Refs.Kind.reply }] [(History.Source.view, 5), (History.Source.preload, 6)]"),
    ]),
    ("step3_priority_step_results_compare_and_print_their_effects", &[
        ("priorityeq|main.10000;catching;0;0;-;0;-;1;0;1|release|release", "1"),
        ("priorityeq|main.10000;catching;0;0;-;0;-;1;0;1|release|capped", "0"),
        ("priorityeq|main.10000;catching;0;0;-;0;-;1;0;1|release,hold|release,timer", "0"),
        ("priorityeq|main.10000;catching;0;0;-;0;-;1;0;1|release|release,hold", "0"),
        ("priorityrepr|main.10000;catching;0;0;-;0;-;1;0;1|release", "{ state := { policy := { kind := Priority.PolicyKind.mainApp, capMillis := 10000 }, phase := Priority.Status.catchingUp, committed := false, known := false, firstPage := [], holeAbove := false, pending := [], held := true, timer := some { n := 0 }, nextToken := 1 }, effects := #[Priority.Effect.release (Priority.Class.background) false] }"),
        ("priorityrepr|main.10000;catching;0;0;-;0;-;1;0;1|-", "{ state := { policy := { kind := Priority.PolicyKind.mainApp, capMillis := 10000 }, phase := Priority.Status.catchingUp, committed := false, known := false, firstPage := [], holeAbove := false, pending := [], held := true, timer := some { n := 0 }, nextToken := 1 }, effects := #[] }"),
        ("priorityrepr|main.10000;catching;0;0;-;0;-;1;0;1|release,hold", "{ state := { policy := { kind := Priority.PolicyKind.mainApp, capMillis := 10000 }, phase := Priority.Status.catchingUp, committed := false, known := false, firstPage := [], holeAbove := false, pending := [], held := true, timer := some { n := 0 }, nextToken := 1 }, effects := #[Priority.Effect.release (Priority.Class.background) false, Priority.Effect.hold (Priority.Class.background)] }"),
    ]),
    ("step3_source_definitions_the_host_and_callers_reach_directly", &[
        ("tokens|retry 4 fp:1:2 3|read 7 0", "4 7"),
        ("tokens|probe 9|commit 8 10/- reset", "9 8"),
        ("runbatch|2000.main;-;batchu - 7~-;catching;5;0;none|pts/x.3|7", "[(Account.Op.fetchDifference #[], some (Account.Running.readInputs { n := 5 }))] Account.ChannelResets.none #[Account.Effect.readPollInputs { n := 5 }]"),
        ("runbatch|2000.main;1.2.3.4;batchu - 7~-;catching;5;0;none|-|7", "[(Account.Op.batchUpdates #[] #[7], some (Account.Running.commit { n := 5 } (Account.AfterCommit.batch (Account.FollowUp.apply) none)))] Account.ChannelResets.none #[Account.Effect.commit { n := 5 } { origin := Account.PlanOrigin.batch, guard := StateGuard.unguarded, sources := #[7], merges := #[], messages := #[], updates := #[], updatesDate := none, state := none }]"),
        ("putbackall|m.1.-@-@-@-@-@-@-@-@-@-@-@-@-@0|confirm m.1.-&fill r.2.5 3 9&confirm m.1.-", "[Counters.Want.confirm { peer := 1, thread := none, kind := Counters.Kind.mention }, Counters.Want.fill { peer := 2, thread := some 5, kind := Counters.Kind.reaction } 3 9]"),
        ("putbackall|-@-@-@-@-@-@-@-@-@-@-@-@-@0|confirm m.1.-&readAll v.3.- 4", "[Counters.Want.readAll { peer := 3, thread := none, kind := Counters.Kind.pollVote } 4]"),
        ("fresh", "0"),
        ("hostheld|drafts|0", "0"),
        ("hostheld|drafts|1", "1"),
        ("hostheld|featured|0", "0"),
        ("hostheld|featured|1", "1"),
        ("hostheld|stickers|0", "1"),
        ("hostheld|keywords|0", "1"),
        ("hostheld|log|0", "1"),
    ]),
];

fn observed() -> &'static [String] {
    static OBSERVED: OnceLock<Vec<String>> = OnceLock::new();
    OBSERVED.get_or_init(|| {
        let inputs: Vec<&str> = CASES
            .iter()
            .flat_map(|(_, rows)| rows.iter())
            .map(|(input, _)| *input)
            .collect();
        common::run("Step3Gaps", &inputs)
    })
}

fn check(name: &str) {
    let mut offset = 0;
    for (case, rows) in CASES {
        if *case == name {
            let actual = &observed()[offset..offset + rows.len()];
            for ((input, expected), actual) in rows.iter().zip(actual) {
                assert_eq!(actual, expected, "{input}");
            }
            return;
        }
        offset += rows.len();
    }
    panic!("unknown case {name}");
}

#[test]
fn step3_account_delay_heads_resume_only_their_timer_retry_or_reset() {
    check("step3_account_delay_heads_resume_only_their_timer_retry_or_reset");
}

#[test]
fn step3_account_barrier_probe_and_reset_wait_ignore_other_heads() {
    check("step3_account_barrier_probe_and_reset_wait_ignore_other_heads");
}

#[test]
fn step3_channel_idle_work_respects_watchers_and_exclusion() {
    check("step3_channel_idle_work_respects_watchers_and_exclusion");
}

#[test]
fn step3_channel_awaits_its_view_timer_and_reports_held_work() {
    check("step3_channel_awaits_its_view_timer_and_reports_held_work");
}

#[test]
fn step3_counter_re_ask_skips_an_ended_key_and_confirm_selection_needs_a_confirm() {
    check("step3_counter_re_ask_skips_an_ended_key_and_confirm_selection_needs_a_confirm");
}

#[test]
fn step3_outbox_merges_only_the_matching_want_and_backoff_keeps_its_timer() {
    check("step3_outbox_merges_only_the_matching_want_and_backoff_keeps_its_timer");
}

#[test]
fn step3_first_page_names_skip_entries_without_a_channel() {
    check("step3_first_page_names_skip_entries_without_a_channel");
}

#[test]
fn step3_held_references_and_history_drop_only_what_they_hold() {
    check("step3_held_references_and_history_drop_only_what_they_hold");
}

#[test]
fn step3_priority_step_results_compare_and_print_their_effects() {
    check("step3_priority_step_results_compare_and_print_their_effects");
}

#[test]
fn step3_source_definitions_the_host_and_callers_reach_directly() {
    check("step3_source_definitions_the_host_and_callers_reach_directly");
}
