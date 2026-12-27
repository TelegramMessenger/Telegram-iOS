mod common;

const SCHEDULE: &str = concat!(
    "want/0.80.7.4,want/1.80.7.4,want/0.79.500.12,fail/0/flood.30,",
    "want/2.80.7.4,want/0.80.7.5,stale/2",
);
const WAITING_COMMIT: &str = concat!(
    "want/0.80.7.4,want/1.80.7.4,want/0.79.500.12,fail/0/flood.30,",
    "want/2.80.7.4,want/0.80.7.5,stale/2,drop/1.80.7.4,fire/3,fire/1,",
    "unchanged/4,drop/0.80.7.5",
);
const ZERO_INDEX_ARCHIVE: &str =
    "{ folder := 1, index := { timestamp := 0, messageId := 0, peer := 0 } }";

fn check(cases: &[(&str, &str)]) {
    let inputs: Vec<_> = cases.iter().map(|case| case.0).collect();
    let actual = common::run("ListDispatch", &inputs);
    for ((input, expected), observed) in cases.iter().zip(actual) {
        assert_eq!(observed, *expected, "{input}");
    }
}

#[test]
fn input_dispatch_extracts_every_constructor_and_full_answer_payload() {
    check(&[
        ("input:want/7.23.13.8", "0|want/7.23.13.8"),
        ("input:drop/0.0.0.0", "1|drop/0.0.0.0"),
        ("input:page/0/0", "2|answer/0/page/0"),
        (
            "input:page/1/18446744073709551616",
            "2|answer/1/page/18446744073709551616",
        ),
        ("input:unchanged/2", "2|answer/2/unchanged"),
        ("input:stale/3", "2|answer/3/stale"),
        ("input:fail/4/transient", "2|answer/4/failed/transient"),
        ("input:fail/4/flood.99", "2|answer/4/failed/flood/99"),
        (
            "input:fail/4/definite.403.CHAT_RESTRICTED",
            "2|answer/4/failed/definite/403/CHAT_RESTRICTED",
        ),
        ("input:done/5/applied", "3|committed/5/applied"),
        ("input:done/5/gone", "3|committed/5/gone"),
        (
            "input:fire/18446744073709551616",
            "4|fire/18446744073709551616",
        ),
    ]);
}

#[test]
fn running_projection_agrees_with_accessors_for_retried_requests_and_guarded_commits() {
    check(&[
        (
            "running:want/0.80.7.4,fail/0/transient,fire/1",
            "0|request/2/0.80.7.4/1|2/0.80.7.4",
        ),
        (
            "running:want/0.80.7.4,fail/0/transient,fire/1,done/2/gone",
            "0|request/2/0.80.7.4/1|2/0.80.7.4",
        ),
        (
            "running:want/0.80.7.4,fail/0/transient,fire/1,page/2/0",
            "1|commit/3/0.80.7.4|3/0.80.7.4",
        ),
        (
            "running:want/1.3.2.1,unchanged/0,drop/1.3.2.1,fail/1/transient",
            "1|commit/1/1.3.2.1|1/1.3.2.1",
        ),
        (
            "flow:want/1.3.2.1,page/0/0,drop/1.3.2.1,fail/1/transient",
            "send/0/1.3.2.1;commit/1/1.3.2.1/0|2/[]/commit/1/1.3.2.1/[]",
        ),
        (
            "flow:want/1.3.2.1,unchanged/0,drop/1.3.2.1,fail/1/transient",
            "send/0/1.3.2.1;commit/1/1.3.2.1/-|2/[]/commit/1/1.3.2.1/[]",
        ),
    ]);
}

#[test]
fn selection_keeps_retry_metadata_on_one_folder_and_drops_it_for_the_other() {
    check(&[
        (
            &format!("selection:{SCHEDULE}:0.80.7.4"),
            "true/1/0.80.7.5/5",
        ),
        (
            &format!("selection:{SCHEDULE}:1.80.7.4"),
            "true/1/0.80.7.5/5",
        ),
        (
            &format!("selection:{WAITING_COMMIT}:0.80.7.4"),
            "false/1/2.80.7.4/6",
        ),
        (
            &format!("selection:{WAITING_COMMIT}:1.80.7.4"),
            "false/0/2.80.7.4/6",
        ),
        (
            &format!("selection:{WAITING_COMMIT}:2.80.7.4"),
            "false/0/2.80.7.4/6",
        ),
        (
            &format!(
                "selection:{WAITING_COMMIT},done/5/gone,drop/2.80.7.4,fail/7/transient:0.80.7.4"
            ),
            "true/2/0.79.500.12/10",
        ),
    ]);
}

#[test]
fn host_dispatch_skips_a_withdrawn_backoff_and_resumes_the_correct_equal_index_folder() {
    let script = format!(
        "{WAITING_COMMIT},want/0.80.7.5,done/5/gone,drop/2.80.7.4,stale/6,fail/7/definite.403.DENIED,fire/8,unchanged/9,done/10/applied"
    );
    let expected = concat!(
        "send/0/0.80.7.4;timer/1/200;send/2/1.80.7.4;timer/3/200;send/4/0.80.7.5;",
        "commit/5/0.80.7.5/-;send/6/2.80.7.4;cancel/6;send/7/0.80.7.4;timer/8/400;",
        "send/9/0.79.500.12;commit/10/0.79.500.12/-;send/11/0.80.7.4",
        "|12/[0.80.7.4]/request/11/0.80.7.4/2/[0.80.7.4/-/2]",
    );
    check(&[
        ("host:fire/0,done/0/gone,fail/0/transient", "|0/[]/-/[]"),
        (&format!("host:{script}"), expected),
        (&format!("flow:{script}"), expected),
    ]);
}

#[test]
fn ranking_uses_the_complete_index_and_preserves_first_input_on_equal_indices() {
    check(&[
        (
            "rank:8.1.0.0:0.0.18446744073709551616.18446744073709551616",
            "8.1.0.0/0.0.18446744073709551616.18446744073709551616|true/false/false/false",
        ),
        (
            "rank:8.1.2.0:0.1.1.18446744073709551616",
            "8.1.2.0/0.1.1.18446744073709551616|true/false/false/false",
        ),
        (
            "rank:8.1.2.0:0.1.2.18446744073709551616",
            "8.1.2.0/0.1.2.18446744073709551616|false/true/false/false",
        ),
        (
            "rank:8.1.2.0:0.1.2.0",
            "8.1.2.0/0.1.2.0|false/false/true/false",
        ),
        (
            "rank:8.1.2.0:8.1.2.0",
            "8.1.2.0/8.1.2.0|false/false/true/true",
        ),
        ("highest:-", "-"),
        (
            "highest:8.1.2.0,0.1.2.0,1.1.1.18446744073709551616",
            "8.1.2.0",
        ),
        (
            "highest:0.1.2.0,8.1.2.0,1.1.1.18446744073709551616",
            "0.1.2.0",
        ),
    ]);
}

#[test]
fn stepping_diagnostics_keep_absent_plan_content_and_effects_out_of_state_equality() {
    let expected = format!(
        "{{ state := {{ wanted := [{ZERO_INDEX_ARCHIVE}], running := some (SyncCore.ChatList.Running.commit {{ n := 1 }} {ZERO_INDEX_ARCHIVE}), waiting := [], nextToken := 2 }}, effects := #[SyncCore.ChatList.Effect.send {{ n := 0 }} {ZERO_INDEX_ARCHIVE}, SyncCore.ChatList.Effect.commit {{ n := 1 }} {{ hole := {ZERO_INDEX_ARCHIVE}, content := none }}] }}"
    );
    check(&[
        ("step:want/1.0.0.0,unchanged/0", &expected),
        (
            "state-eq:want/1.0.0.0,unchanged/0:want/1.0.0.0,page/0/0",
            "true",
        ),
        (
            "step-eq:want/1.0.0.0,unchanged/0:want/1.0.0.0,page/0/0",
            "false",
        ),
        (
            "step-eq:want/1.0.0.0,unchanged/0,done/1/gone:want/1.0.0.0,unchanged/0,done/1/applied",
            "true",
        ),
        (
            "step-eq:want/1.0.0.0,unchanged/0,done/1/gone:want/1.0.0.0,unchanged/0,done/0/gone",
            "false",
        ),
    ]);
}
