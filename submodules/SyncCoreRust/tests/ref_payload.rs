mod common;

fn assert_distinct(family: &str, count: usize) {
    let expected = (0..count)
        .map(|index| index.to_string())
        .collect::<Vec<_>>()
        .join("/");
    let inputs = ["13", "18446744073709551616"].map(|number| format!("{family}:{number}"));
    let actual = common::run("RefPayload", &inputs.each_ref().map(String::as_str));
    assert_eq!(actual, [expected.as_str(); 2], "{family}");
}

#[test]
fn keys_distinguish_peer_and_reference_kind_and_requests_distinguish_generation() {
    let actual = common::run(
        "RefPayload",
        &["kind:13", "key:13", "request:13", "result:13"],
    );
    assert_eq!(actual, ["0/1/2/3/4", "0/1/2/3/4/5/6", "0/1/2", "0/1"]);
    assert_distinct("key", 7);
    assert_distinct("request", 3);
}

#[test]
fn answer_identity_retains_reference_order_and_error_payloads() {
    assert_distinct("answer", 11);
}

#[test]
fn plans_distinguish_peer_kind_generation_and_both_settlement_payloads() {
    assert_distinct("plan", 14);
}

#[test]
fn input_identity_retains_visibility_and_each_callback_payload() {
    assert_distinct("input", 18);
}

#[test]
fn effect_identity_retains_request_generation_commit_token_timer_and_cancel() {
    assert_distinct("effect", 16);
}

#[test]
fn default_boundary_values_choose_generation_zero_and_transient_failure() {
    let actual = common::run("RefPayload", &["defaults:13"]);
    assert_eq!(
        actual,
        [concat!(
            "SyncCore.Refs.Kind.reply | { peer := 0, kind := SyncCore.Refs.Kind.reply } | { gen := 0 } | ",
            "SyncCore.Refs.Answer.failed (SyncCore.RequestError.transient) | ",
            "SyncCore.Refs.Plan.rejected { peer := 0, kind := SyncCore.Refs.Kind.reply } 0 (SyncCore.RequestError.transient) | ",
            "SyncCore.Refs.CommitResult.applied | ",
            "SyncCore.Refs.Input.wanted { peer := 0, kind := SyncCore.Refs.Kind.reply } 0 false | ",
            "SyncCore.Refs.Effect.send { n := 0 } { peer := 0, kind := SyncCore.Refs.Kind.reply } { gen := 0 }",
        )]
    );
}

#[test]
fn diagnostics_preserve_kinds_found_order_rejection_reason_and_operation_tokens() {
    let actual = common::run(
        "RefPayload",
        &[
            "key-repr:13",
            "answer-repr:13",
            "plan-repr:13",
            "input-repr:13",
            "effect-repr:13",
        ],
    );
    assert_eq!(
        actual,
        [
            concat!(
                "{ peer := 13, kind := SyncCore.Refs.Kind.reply } | ",
                "{ peer := 13, kind := SyncCore.Refs.Kind.message } | ",
                "{ peer := 13, kind := SyncCore.Refs.Kind.story } | ",
                "{ peer := 13, kind := SyncCore.Refs.Kind.topic } | ",
                "{ peer := 13, kind := SyncCore.Refs.Kind.emoji } | ",
                "{ peer := 14, kind := SyncCore.Refs.Kind.reply } | ",
                "{ peer := 14, kind := SyncCore.Refs.Kind.emoji }",
            ),
            "SyncCore.Refs.Answer.resolved [0, 13] | SyncCore.Refs.Answer.failed (SyncCore.RequestError.definite 403 \"DENIED\")",
            concat!(
                "SyncCore.Refs.Plan.resolved { peer := 13, kind := SyncCore.Refs.Kind.reply } 13 [0, 13] | ",
                "SyncCore.Refs.Plan.rejected { peer := 13, kind := SyncCore.Refs.Kind.reply } 13 (SyncCore.RequestError.definite 403 \"DENIED\")",
            ),
            concat!(
                "SyncCore.Refs.Input.wanted { peer := 13, kind := SyncCore.Refs.Kind.story } 7 true | ",
                "SyncCore.Refs.Input.dropped { peer := 13, kind := SyncCore.Refs.Kind.topic } | ",
                "SyncCore.Refs.Input.answered { n := 13 } (SyncCore.Refs.Answer.resolved [0, 13]) | ",
                "SyncCore.Refs.Input.committed { n := 13 } (SyncCore.Refs.CommitResult.tooOld) | ",
                "SyncCore.Refs.Input.timerFired { n := 13 }",
            ),
            concat!(
                "SyncCore.Refs.Effect.send { n := 13 } { peer := 0, kind := SyncCore.Refs.Kind.emoji } { gen := 7 } | ",
                "SyncCore.Refs.Effect.commit { n := 13 } (SyncCore.Refs.Plan.rejected { peer := 13, kind := SyncCore.Refs.Kind.reply } 13 (SyncCore.RequestError.definite 403 \"DENIED\")) | ",
                "SyncCore.Refs.Effect.startTimer { n := 13 } 200 | ",
                "SyncCore.Refs.Effect.cancel { n := 13 }",
            ),
        ]
    );
}
