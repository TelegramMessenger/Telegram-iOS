mod common;

const SPACE: &str = "{ thread := 3, tag := 7, custom := 12 }";
const MAIN: &str = "{ thread := 0, tag := 0, custom := 0 }";

#[test]
fn commit_view_equality_checks_each_guard_and_ignores_unread_candidate_storage() {
    let fields = [
        "race",
        "invalid",
        "bad",
        "wide",
        "channel",
        "unread",
        "empty",
        "batch",
        "unconfirmed",
        "answer",
        "next",
        "thread",
        "page",
        "gone",
        "newest",
        "reopen",
    ];
    let mut cases = Vec::new();
    for field in fields {
        cases.push(format!("viewEq:base:{field}"));
        cases.push(format!("viewEq:{field}:base"));
        cases.push(format!("viewEq:{field}:{field}"));
    }
    let args: Vec<_> = cases.iter().map(String::as_str).collect();
    let actual = common::run("WritePayload", &args);
    for (name, observations) in fields.iter().zip(actual.as_chunks::<3>().0) {
        assert_eq!(
            observations.as_slice(),
            ["false", "false", "true"],
            "{name}"
        );
    }
    let actual = common::run(
        "WritePayload",
        &[
            "viewEq:unread:hidden",
            "viewEq:empty:unread",
            "viewEq:base:base",
            "outcomeEq:unread:empty",
            "outcomeEq:base:empty",
            "outcomeEq:base:invalid",
        ],
    );
    assert_eq!(actual, ["true", "false", "true", "false", "true", "true"]);
}

#[test]
fn nested_outcomes_compare_the_write_plan_including_step_arguments_and_order() {
    let actual = common::run(
        "WritePayload",
        &[
            "outcomeEq:base:answer",
            "outcomeEq:base:newest",
            "outcomeEq:base:gone",
            "outcomeEq:base:thread",
            "outcomeEq:base:reopen",
            "outcomeEq:base:wide",
            "outcomeEq:base:page",
            "outcomeEq:base:channel",
            "outcomeEq:race:bad",
            "outcomeEq:bad:unconfirmed",
            "outcomeEq:stale:staleShort",
            "outcomeEq:stale:stale",
            "outcomeEq:base:next",
            "outcomeEq:race:race",
            "outcomeEq:base:base",
            "write:bad",
            "write:race",
        ],
    );
    assert_eq!(
        actual,
        [
            "false",
            "false",
            "false",
            "false",
            "false",
            "false",
            "false",
            "false",
            "false",
            "true",
            "false",
            "true",
            "true",
            "true",
            "true",
            "SyncCore.Writes.FillOutcome.guarded|SyncCore.Writes.Outcome.guarded",
            "SyncCore.Writes.FillOutcome.raced|SyncCore.Writes.Outcome.raced",
        ]
    );
}

#[test]
fn diagnostics_preserve_all_call_kinds_and_convert_pair_ranges_to_host_fields() {
    let calls = [
        ("upper", "storeUpper [17, 9]"),
        (
            "hole",
            "addHole { thread := 3, tag := 7, custom := 12 } 3 8",
        ),
        ("all", "addHoleEverywhere 3 8"),
        ("anchor", "setAnchor 17"),
        (
            "fill",
            "storeFill { thread := 3, tag := 7, custom := 12 } [17, 9] (8, 21)",
        ),
        ("delete", "deleteIds [17, 9]"),
        ("unverified", "markUnverified [17, 9]"),
        (
            "close",
            "closeRange { thread := 3, tag := 7, custom := 12 } 3 8",
        ),
        ("mark", "raiseMark 3 [(3, 8), (12, 17)] 17"),
        ("random", "storeRandom [17, 9]"),
        ("received", "deleteAsReceived [17, 9]"),
        ("drop", "dropAnchor"),
        ("invalidate", "markUnverifiedAll"),
    ];
    let inputs: Vec<_> = calls
        .iter()
        .map(|(name, _)| format!("call:{name}"))
        .collect();
    let args: Vec<_> = inputs.iter().map(String::as_str).collect();
    let actual = common::run("WritePayload", &args);
    for ((name, model), observed) in calls.iter().zip(actual) {
        let host = match *name {
            "fill" => {
                "storeFill { thread := 3, tag := 7, custom := 12 } [17, 9] { lo := 8, hi := 21 }"
            }
            "mark" => "raiseMark 3 [{ lo := 3, hi := 8 }, { lo := 12, hi := 17 }] 17",
            _ => model,
        };
        assert_eq!(
            observed,
            format!("SyncCore.Writes.L1Call.{model}|SyncCore.Writes.Call.{host}")
        );
    }
    let mut pairs = Vec::new();
    for (name, _) in calls {
        pairs.push(format!("callEq:{name}:{name}"));
    }
    let args: Vec<_> = pairs.iter().map(String::as_str).collect();
    assert_eq!(common::run("WritePayload", &args), ["true"; 13]);
    let actual = common::run(
        "WritePayload",
        &[
            "callEq:fill:cut",
            "callEq:fill:other",
            "callEq:fill:reverse",
            "callEq:mark:swapped",
            "callEq:close:hole",
            "callEq:random:upper",
            "callEq:delete:received",
            "callEq:drop:invalidate",
        ],
    );
    assert_eq!(actual, ["false"; 8]);
}

#[test]
fn read_diagnostics_preserve_optional_candidates_and_space_identifiers() {
    let actual = common::run(
        "WritePayload",
        &["read:base", "read:unread", "read:empty", "views:23"],
    );
    let start = "{ gapMoved := false, invalidated := false, shapeOk := true, filled := ";
    let tail = format!(", batch := [11], confirmed := true, answer := [17, 9], next := 22, sp := {SPACE}, page := [17, 9], gone := [11], newestAtSend := 10, reopened := [] }}");
    for (i, (flag, stored, model)) in [
        ("true", "[11]", "some [11]"),
        ("false", "[11]", "none"),
        ("true", "[]", "some []"),
    ]
    .iter()
    .enumerate()
    {
        let read = format!("{start}{{ lo := 8, hi := 21 }}, reconciles := true, candsRead := {flag}, cands := {stored}{tail}");
        let view = format!("{start}(8, 21), reconciles := true, cands := {model}{tail}");
        assert_eq!(actual[i], format!("{read}|{view}"));
    }
    assert_eq!(actual[3], concat!(
        "{ proven := 23, keptHoles := [{ lo := 3, hi := 8 }] }|{ proven := 23, keptHoles := [(3, 8)] }|",
        "{ anchor := some 23, passed := [{ lo := 12, hi := 17 }] }|{ anchor := some 23, passed := [(12, 17)] }|",
        "{ start := 23, anchor := some 11 }|{ anchor := some 23, lowestAbove := none }|",
        "{ top := 23, confirms := true, newState := false }|{ anchor := some 21, newest := some 21, above := [21] }"
    ));
}

#[test]
fn stale_and_applied_diagnostics_identify_the_closed_range_and_final_raise() {
    let actual = common::run("WritePayload", &["write:base", "write:stale"]);
    for (i, (outcome, step, call, range)) in [
        ("FillOutcome", "WriteStep", "L1Call", "(8, 21)"),
        ("Outcome", "Step", "Call", "{ lo := 8, hi := 21 }"),
    ]
    .iter()
    .enumerate()
    {
        let s = format!("SyncCore.Writes.{step}");
        let c = format!("SyncCore.Writes.{call}");
        let applied = format!("SyncCore.Writes.{outcome}.applied [{s}.call ({c}.storeFill {SPACE} [17, 9] {range}), {s}.call ({c}.deleteIds [11]), {s}.closeFill {SPACE} [17, 9] {range} 10 false]");
        let stale = format!("SyncCore.Writes.{outcome}.stale [{s}.call ({c}.storeFill {MAIN} [17, 9] {range}), {s}.call ({c}.markUnverified [17, 9]), {s}.closeFill {MAIN} [17, 9] {range} 10 true, {s}.raiseOverMainHoles 17]");
        assert_eq!(actual[0].split('|').nth(i), Some(applied.as_str()));
        assert_eq!(actual[1].split('|').nth(i), Some(stale.as_str()));
    }
}

#[test]
fn reset_argument_identity_and_effective_writes_diverge_for_already_stored_channels() {
    let actual = common::run(
        "WritePayload",
        &[
            "argsEq:moved:stored",
            "resetEq:moved:stored",
            "argsEq:fresh:stored",
            "resetEq:fresh:stored",
            "argsEq:chat:past",
            "resetEq:chat:past",
            "argsEq:at:behind",
            "resetEq:at:behind",
            "argsEq:unlisted:unlistedChat",
            "resetEq:unlisted:unlistedChat",
            "argsEq:none:none",
            "argsEq:moved:moved",
            "argsEq:chat:chat",
            "argsEq:at:at",
            "argsEq:behind:behind",
            "argsEq:unlisted:unlisted",
        ],
    );
    assert_eq!(
        actual,
        [
            "false", "true", "false", "false", "false", "false", "false", "true", "false", "false",
            "true", "true", "true", "true", "true", "true",
        ]
    );
    let actual = common::run("WritePayload", &["reset:chat"]);
    let expected = [("L1Call", ""), ("Call", "#")].map(|(kind, array)| {
        let c = format!("SyncCore.Writes.{kind}");
        format!("{{ holes := {array}[{c}.addHoleEverywhere 1 2147483646, {c}.dropAnchor], tops := {array}[{c}.storeUpper [17, 9]], tail := {array}[{c}.deleteAsReceived [21], {c}.closeRange {MAIN} 17 2147483646], anchor := {array}[{c}.setAnchor 17], close := {array}[] }}")
    });
    assert_eq!(
        actual,
        [format!(
            "SyncCore.Writes.ResetArgs.chat 17 [17, 9] false|{}|{}",
            expected[0], expected[1]
        )]
    );
}
