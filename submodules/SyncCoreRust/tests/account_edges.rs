mod common;

fn check(cases: &[(&str, &str)]) {
    let args: Vec<_> = cases.iter().map(|case| case.0).collect();
    for ((script, expected), actual) in cases.iter().zip(common::run("AccountEdges", &args)) {
        assert_eq!(actual, *expected, "{script}");
    }
}

fn queued(op: &str) -> String {
    format!("{{ op := SyncCore.Account.Op.{op}, running := none }}")
}

fn running(op: &str, action: &str, token: u32) -> String {
    format!("{{ op := SyncCore.Account.Op.{op}, running := some (SyncCore.Account.Running.{action} {{ n := {token} }}) }}")
}

fn queue(entries: &[String]) -> String {
    format!("[{}]", entries.join(", "))
}

fn state(entries: &[String], status: &str, token: u32) -> String {
    let entries = queue(entries);
    format!("{{ policy := {{ gapWaitMillis := 2000, kind := SyncCore.Account.PolicyKind.mainApp }}, stored := none, queue := {entries}, status := SyncCore.SyncStatus.{status}, nextToken := {token}, resets := 0, channelResets := SyncCore.Account.ChannelResets.none }}")
}

fn stepped(state: &str, effects: &str) -> String {
    format!("{{ state := {state}, effects := #[{effects}] }}")
}

#[test]
fn queued_roles_distinguish_retained_batches_event_precedence_and_running_heads() {
    let inactive = "[false, false, false, false, false, false]|#[]|[]|#[]|false";
    check(&[
        (
            "class:poll",
            "[false, false, false, false, false, false]|#[30]|[]|#[]|false",
        ),
        ("class:batch", inactive),
        ("class:gap", inactive),
        (
            "class:process",
            "[true, false, false, false, false, false]|#[]|[]|#[]|false",
        ),
        (
            "class:replay",
            "[false, true, false, false, false, false]|#[]|[]|#[]|false",
        ),
        (
            "class:dispatch",
            "[false, false, true, false, true, true]|#[]|[]|#[]|false",
        ),
        (
            "class:custom",
            "[false, false, false, true, false, false]|#[]|[]|#[]|false",
        ),
        (
            "class:barrier",
            "[false, false, false, false, false, false]|#[]|[9, 8, 9]|#[36, 36]|false",
        ),
        (
            "class:probe",
            "[false, false, false, false, true, false]|#[]|[]|#[]|true",
        ),
        (
            "class:working",
            "[false, false, false, false, true, false]|#[]|[]|#[]|true",
        ),
        (
            "class:sending",
            "[false, false, false, false, true, true]|#[]|[]|#[]|true",
        ),
    ]);
}

#[test]
fn replacement_preserves_running_work_groups_and_barrier_multiplicity() {
    let mixed = queue(&[
        running("custom 40", "custom", 5),
        queued("processBatch #[] #[32]"),
        queued("fetchDifference #[88]"),
        queued("stateBarrier [9, 8, 9] #[36, 36, 37]"),
        queued("replayPrebuilt 35"),
        queued("dispatchEvents #[33]"),
        queued("custom 34"),
    ]);
    let probing = queue(&[
        running("stateBarrier [7] #[38]", "probe", 5),
        queued("fetchDifference #[88]"),
        queued("stateBarrier [] #[37]"),
    ]);
    check(&[
        (
            "replace:working,custom,gap,dispatch,barrier,batch,poll,replay,process,incoming",
            &mixed,
        ),
        ("replace:probe,incoming", &probing),
        (
            "replace:empty,gap,batch",
            &queue(&[queued("fetchDifference #[88]")]),
        ),
    ]);
}

#[test]
fn insertion_passes_only_contiguous_running_and_dispatch_entries() {
    let work = queue(&[
        running("custom 40", "custom", 5),
        queued("dispatchEvents #[33]"),
        queued("dispatchEvents #[21, 22]"),
        queued("processBatch #[] #[32]"),
        queued("dispatchEvents #[33]"),
    ]);
    let priority = queue(&[
        queued("dispatchEvents #[21, 22]"),
        queued("replayPrebuilt 35"),
        queued("dispatchEvents #[33]"),
    ]);
    check(&[
        ("insert:working,dispatch,process,dispatch", &work),
        ("insert:replay,dispatch", &priority),
    ]);
}

#[test]
fn barrier_mutations_keep_duplicate_incoming_events_and_remove_only_first_match() {
    let joined = queue(&[
        queued("custom 34"),
        running("stateBarrier [7, 19] #[38]", "probe", 5),
        queued("stateBarrier [9, 8, 9] #[36, 36]"),
    ]);
    let after = state(
        &[
            running("custom 34", "custom", 6),
            queued("stateBarrier [9, 8, 9] #[36, 36, 77]"),
            queued("stateBarrier [] #[37, 77]"),
        ],
        "idle",
        7,
    );
    check(&[
        ("join:custom,probe,barrier", &format!("some {joined}")),
        ("join:working,custom", "none"),
        ("erase:9", &queued("stateBarrier [8, 9] #[36, 36]")),
        ("erase:8", &queued("stateBarrier [9, 9] #[36, 36]")),
        ("erase:7", &queued("stateBarrier [9, 8, 9] #[36, 36]")),
        (
            "incoming:sending,custom,barrier,incoming",
            &stepped(&after, "SyncCore.Account.Effect.runCustom { n := 6 } 34"),
        ),
    ]);
}

#[test]
fn adjacent_barriers_rotate_once_and_only_a_solo_probe_completes() {
    let rotated = state(
        &[
            queued("stateBarrier [] #[37]"),
            queued("stateBarrier [9, 8, 9] #[36, 36]"),
        ],
        "idle",
        6,
    );
    let deferred = state(
        &[
            running("custom 34", "custom", 6),
            queued("stateBarrier [7] #[38]"),
        ],
        "idle",
        7,
    );
    check(&[
        ("start:barrier,incoming", &stepped(&rotated, "")),
        (
            "probe:probe",
            &stepped(
                &state(&[], "idle", 6),
                "SyncCore.Account.Effect.barrierPassed #[7] #[38]",
            ),
        ),
        (
            "probe:probe,custom",
            &stepped(&deferred, "SyncCore.Account.Effect.runCustom { n := 6 } 34"),
        ),
    ]);
}

#[test]
fn forced_poll_replaces_gap_and_announces_catchup_before_input_read() {
    let gap = state(&[running("gapWait", "timer", 6)], "idle", 7);
    let polling = state(
        &[running("fetchDifference #[]", "readInputs", 6)],
        "catchingUp",
        7,
    );
    let poll = stepped(&polling, "SyncCore.Account.Effect.status (SyncCore.SyncStatus.catchingUp), SyncCore.Account.Effect.readPollInputs { n := 6 }");
    check(&[
        ("follow:apply:false", &stepped(&state(&[], "idle", 6), "")),
        (
            "follow:gap:false",
            &stepped(&gap, "SyncCore.Account.Effect.startTimer { n := 6 } 2000"),
        ),
        ("follow:poll:false", &poll),
        ("follow:apply:true", &poll),
        ("follow:gap:true", &poll),
        ("follow:poll:true", &poll),
    ]);
}

#[test]
fn only_exact_duplicate_authorization_failures_end_the_chain() {
    check(&[
        ("answer:full", "(false, false)"),
        ("answer:slice", "(true, false)"),
        ("answer:duplicate", "(false, true)"),
        ("answer:suffix", "(false, false)"),
        ("answer:lower", "(false, false)"),
        ("answer:wrongCode", "(false, false)"),
    ]);
}

#[test]
fn default_queue_and_first_launch_allocate_only_one_poll_input_token() {
    let empty = state(&[], "catchingUp", 0);
    let launched = state(
        &[running("fetchDifference #[]", "readInputs", 0)],
        "catchingUp",
        1,
    );
    check(&[
        ("default:entry", &queued("fetchDifference #[]")),
        ("default:state", &empty),
        ("default:step", &stepped(&empty, "")),
        (
            "default:launch",
            &stepped(
                &launched,
                "SyncCore.Account.Effect.readPollInputs { n := 0 }",
            ),
        ),
    ]);
}
