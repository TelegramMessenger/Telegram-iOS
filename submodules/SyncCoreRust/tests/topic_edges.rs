mod common;

const OLD: &str = "{ peer := 17, index := some { timestamp := 1, messageId := 2, thread := 3 } }";
const NEW: &str = "{ peer := 17, index := some { timestamp := 1, messageId := 2, thread := 4 } }";
const SOLO: &str = "{ peer := 31, index := none }";
const HOST_SEQUENCE: &str = concat!(
    "want/17@1.2.3,want/17@1.2.4,want/31,want/32,fail/1/flood.12,",
    "want/33,fail/0/definite.403.DENIED,fire/4",
);

fn check(cases: &[(&str, &str)]) {
    let inputs: Vec<_> = cases.iter().map(|case| case.0).collect();
    let actual = common::run("TopicEdges", &inputs);
    for ((input, expected), observed) in cases.iter().zip(actual) {
        assert_eq!(observed, *expected, "{input}");
    }
}

#[test]
fn input_routing_projects_every_payload_and_result_constructor() {
    check(&[
        ("input:want/17", "0|want/17"),
        ("input:drop/17@0.0.0", "1|drop/17@0.0.0"),
        ("input:page/0/0/8.4.8", "2|answer/0/page/0/8.4.8"),
        (
            "input:page/1/18446744073709551616/-",
            "2|answer/1/page/18446744073709551616/-",
        ),
        ("input:stale/2", "2|answer/2/stale"),
        ("input:fail/3/transient", "2|answer/3/failed/transient"),
        ("input:fail/3/flood.19", "2|answer/3/failed/flood/19"),
        (
            "input:fail/3/definite.400.TOPIC_GONE",
            "2|answer/3/failed/definite/400/TOPIC_GONE",
        ),
        (
            "input:gone/4/17@0.0.0/8.4.8",
            "3|confirmed/4/17@0.0.0/8.4.8",
        ),
        (
            "input:retry/5/definite.403.DENIED",
            "4|confirmation-failed/5/definite/403/DENIED",
        ),
        ("input:done/6/applied", "5|committed/6/applied"),
        ("input:done/6/moved", "5|committed/6/moved"),
        ("input:fire/7", "6|fire/7"),
        ("commit-result:applied:applied", "true"),
        ("commit-result:moved:moved", "true"),
        ("commit-result:applied:moved", "false"),
    ]);
}

#[test]
fn stage_diagnostics_and_equality_retain_confirmation_content_until_commit() {
    check(&[
        (
            "stage:request",
            "0|request|SyncCore.TopicList.Stage.request",
        ),
        (
            "stage:confirming/0",
            "1|confirming/0|SyncCore.TopicList.Stage.confirming 0",
        ),
        (
            "stage:committing",
            "2|committing|SyncCore.TopicList.Stage.committing",
        ),
        ("stage-eq:request:request", "true"),
        ("stage-eq:request:confirming/0", "false"),
        ("stage-eq:committing:committing", "true"),
        ("stage-eq:committing:confirming/0", "false"),
        ("stage-eq:confirming/0:confirming/0", "true"),
        ("stage-eq:confirming/0:confirming/1", "false"),
        ("state-eq:want/17,page/0/0/9:want/17,page/0/1/9", "false"),
        (
            "state-eq:want/17,page/0/0/9,gone/1/17/9:want/17,page/0/1/9,gone/1/17/9",
            "true",
        ),
        (
            "step-eq:want/17,page/0/0/9,gone/1/17/9:want/17,page/0/1/9,gone/1/17/9",
            "false",
        ),
        (
            "step-eq:want/17,page/0/0/-,done/1/applied:want/17,page/0/0/-,done/1/moved",
            "true",
        ),
    ]);
}

#[test]
fn host_routes_ready_peers_by_want_order_across_expiring_backoffs_and_cancelled_reads() {
    let prefix = concat!(
        "send/0/17@1.2.3;send/1/31;send/2/32;timer/3/200;send/4/33;",
        "timer/5/200;send/6/17@1.2.4",
    );
    let parked = format!(
        "{prefix}|7/[33,32,31,17@1.2.4,17@1.2.3]/[2/32/0/request,4/33/0/request,6/17@1.2.4/0/request]/[17@1.2.3/5/1,31/3/1]"
    );
    let resumed = format!(
        "{prefix};cancel/6;send/7/31;cancel/4;send/8/17@1.2.3;timer/9/400;send/10/17@1.2.3;cancel/7|11/[32,17@1.2.3]/[2/32/0/request,10/17@1.2.3/2/request]/[17@1.2.3/-/2]"
    );
    check(&[
        (
            "host:fire/0,done/0/applied,retry/0/transient",
            "|0/[]/[]/[]",
        ),
        (&format!("host:{HOST_SEQUENCE}"), &parked),
        (
            &format!(
                "host:{HOST_SEQUENCE},fire/3,fire/5,drop/17@1.2.4,drop/33,stale/8,fire/9,drop/31"
            ),
            &resumed,
        ),
        (
            &format!(
                "flow:{HOST_SEQUENCE},fire/3,fire/5,drop/17@1.2.4,drop/33,stale/8,fire/9,drop/31"
            ),
            &resumed,
        ),
    ]);
}

#[test]
fn interleaved_confirmation_and_commit_effects_route_to_their_own_holes() {
    let script = concat!(
        "want/17@1.2.3,want/31,want/32,page/0/0/6.9.6,page/1/19/-,retry/0/transient,",
        "gone/3/17@1.2.4/6,gone/3/17@1.2.3/9.6.9,drop/17@1.2.3,want/17@1.2.4,",
        "done/5/moved,done/4/applied",
    );
    check(&[
        (
            &format!("flow:{script}"),
            concat!(
                "send/0/17@1.2.3;send/1/31;send/2/32;confirm/3/17@1.2.3/6.9.6;",
                "commit/4/31/19/-;commit/5/17@1.2.3/0/9.6.9;send/6/17@1.2.4",
                "|7/[17@1.2.4,32]/[2/32/0/request,6/17@1.2.4/0/request]/[]",
            ),
        ),
        (
            &format!("state-eq:{script}:{script},gone/3/17@1.2.3/7,retry/5/transient,done/4/moved"),
            "true",
        ),
    ]);
}

#[test]
fn complete_state_diagnostics_preserve_queued_boundary_and_backoff_details() {
    let expected = format!(
        "{{ wanted := [{SOLO}, {NEW}, {OLD}], running := [{{ token := {{ n := 3 }}, hole := {OLD}, failures := 0, stage := SyncCore.TopicList.Stage.confirming 0 }}], waiting := [{{ hole := {SOLO}, timer := some {{ n := 2 }}, failures := 1 }}], nextToken := 4 }}"
    );
    let stepped = format!(
        "{{ state := {{ wanted := [{OLD}], running := [{{ token := {{ n := 1 }}, hole := {OLD}, failures := 0, stage := SyncCore.TopicList.Stage.committing }}], waiting := [], nextToken := 2 }}, effects := #[SyncCore.TopicList.Effect.send {{ n := 0 }} {OLD}, SyncCore.TopicList.Effect.commit {{ n := 1 }} {{ hole := {OLD}, content := 0, removed := [] }}] }}"
    );
    check(&[
        (
            "state:want/17@1.2.3,want/17@1.2.4,want/31,fail/1/transient,page/0/0/9.8.9",
            &expected,
        ),
        ("step:want/17@1.2.3,page/0/0/-", &stepped),
        (
            "state-eq:want/17@1.2.3,want/17@1.2.4,want/31:want/17@1.2.3,want/31,want/17@1.2.4",
            "false",
        ),
        (
            "state-eq:want/17,fail/0/transient:want/17,fail/0/transient,fire/1,fail/2/transient",
            "false",
        ),
    ]);
}
