mod common;

fn check(cases: &[(&str, &str)]) {
    let inputs: Vec<_> = cases.iter().map(|(script, _)| *script).collect();
    let outputs = common::run("ReadCalls", &inputs);
    for ((script, expected), actual) in cases.iter().zip(outputs) {
        assert_eq!(actual, *expected, "{script}");
    }
}

fn trace(actions: &[(&str, &str)], final_state: &str) {
    let script = actions
        .iter()
        .map(|row| row.0)
        .collect::<Vec<_>>()
        .join(",");
    let effects = actions
        .iter()
        .map(|row| row.1)
        .collect::<Vec<_>>()
        .join(";");
    check(&[(
        &format!("trace|{script}"),
        &format!("{effects}|{final_state}"),
    )]);
}

const FULL: &str = "p:7:8,v:7/0:9,p:7/1:10,p:8:11,v:9:12,fail:0,wait:1:99,timer:3";

#[test]
fn expired_waiter_is_ready_at_capacity_but_does_not_unlock_its_sibling() {
    let queries = "v:7:8,p:7:9,v:7/0:9,p:7/0:9,v:7/1:10,p:7/2:0";
    check(&[
        (&format!("same|{FULL}|{FULL},timer:5"), "true/true/false/false/true"),
        (&format!("same|{FULL},timer:5|{FULL},timer:5,timer:5"), "true/true/true/true/true"),
        (&format!("query|{FULL}|{queries}"),
         "p7:8|false/1/false/true/true,false/1/false/true/false,true/1/false/false/true,true/1/false/false/false,false/0/true/false/true,false/0/false/true/false"),
        (&format!("query|{FULL},p:7/0:15,timer:3|p:7/0:15,v:7/0:16,p:7:8"),
         "p7:8|true/1/false/false/true,true/1/false/false/false,false/1/false/true/true"),
        (&format!("query|{FULL},p:7/0:15,timer:5|p:7/0:15,p:7:8"),
         "p7/0:15|false/1/false/true/true,false/1/false/true/true"),
        (&format!("query|{FULL},drop:7/0,timer:5,drop:7/1|p:7:8,v:7/0:9"),
         "-|false/1/true/false/true,false/0/false/true/false"),
    ]);
}

#[test]
fn adjacent_marks_above_machine_width_remain_distinct_across_sibling_threads() {
    trace(
        &[
            ("v:2/0:18446744073709551616", "0:check:2/0"),
            ("v:2/1:18446744073709551617", "1:check:2/1"),
            (
                "state:1:18446744073709551616:behind",
                "2:push:2/1:18446744073709551617",
            ),
            (
                "state:0:18446744073709551616:equal",
                "3:validated:2/0:18446744073709551616:equal",
            ),
            ("ack:1:retired", ""),
            ("p:2/0:18446744073709551617", ""),
            ("p:2/1:18446744073709551616", ""),
            ("stale:3", "4:push:2/0:18446744073709551617"),
            ("ack:2:thread", "5:pushed:2/1:18446744073709551617:thread"),
            ("done:5", ""),
        ],
        "6[][4:r:p2/0:18446744073709551617:0][]",
    );
}

#[test]
fn retry_failure_replaces_one_timer_and_dispatches_the_other_ready_waiter() {
    trace(
        &[
            ("p:7:8", "0:push:7:8"),
            ("v:7/0:9", "1:check:7/0"),
            ("p:7/1:10", "2:push:7/1:10"),
            ("p:8:11", ""),
            ("v:9:12", ""),
            ("fail:0", "3:timer:200+4:check:9"),
            ("wait:1:99", "5:timer:200+6:push:8:11"),
            ("timer:3", ""),
            ("p:7/0:15", ""),
            ("timer:5", ""),
            ("ack:2:ok", "7:pushed:7/1:10:ok"),
            ("done:2", ""),
            ("stale:7", "8:push:7/0:15"),
            ("fail:8", "9:timer:400+10:push:7:8"),
            ("timer:5", ""),
            ("timer:3", ""),
            ("ack:8:late", ""),
            ("done:9", ""),
        ],
        "11[p7/0:15][4:r:v9:12:0,6:r:p8:11:0,10:r:p7:8:1][7/0:9:2,7:-:1]",
    );
}

#[test]
fn held_validation_never_supersedes_a_push_or_blocks_its_retry_and_commit() {
    trace(
        &[
            ("held:v:5/0:100", ""),
            ("held:p:5/0:12", "0:push:5/0:12"),
            ("held:fail:0", "1:timer:200"),
            ("held:v:5/0:200", ""),
            ("held:p:5/0:13", ""),
            ("held:timer:1", "2:push:5/0:13"),
            ("held:ack:2:body", "3:pushed:5/0:13:body"),
            ("held:p:5/0:15", ""),
            ("held:v:5/0:250", ""),
            ("held:stale:3", "4:push:5/0:15"),
            ("v:5/0:250", ""),
            ("ack:4:new", "5:pushed:5/0:15:new"),
            ("held:done:5", "6:check:5/0"),
            ("held:state:6:249:behind", "7:push:5/0:250"),
        ],
        "8[][7:r:p5/0:250:0][]",
    );
}

#[test]
fn unanswered_commit_survives_drop_while_recreated_thread_and_chat_advance_independently() {
    trace(
        &[
            ("v:12/0:31", "0:check:12/0"),
            ("v:12:32", "1:check:12"),
            ("v:12/1:33", "2:check:12/1"),
            ("state:0:35:thread", "3:validated:12/0:35:thread"),
            ("p:12/0:38", ""),
            ("held:drop:12/0", ""),
            ("p:12/0:36", ""),
            ("state:3:88:wrong", ""),
            ("done:0", ""),
            ("timer:3", ""),
            ("state:1:33:chat", "4:validated:12:33:chat"),
            ("drop:12/1", "2:cancel"),
            ("state:2:999:late", ""),
            ("done:4", ""),
            ("p:12/1:0", "5:push:12/1:0"),
            ("done:3", "6:push:12/0:36"),
            ("stale:3", ""),
            ("done:6", ""),
            ("ack:5:zero", "7:pushed:12/1:0:zero"),
        ],
        "8[][7:c:p12/1:0:0,6:r:p12/0:36:0][]",
    );
}

#[test]
fn retrying_validation_promotes_only_its_own_maximum_and_retains_failure_history() {
    trace(
        &[
            ("v:4/8:50", "0:check:4/8"),
            ("fail:0", "1:timer:200"),
            ("timer:1", "2:check:4/8"),
            ("v:4/9:900", "3:check:4/9"),
            ("v:4/8:60", ""),
            ("p:4/8:40", ""),
            ("state:2:49:old", "4:push:4/8:60"),
            ("state:3:900:peer", "5:validated:4/9:900:peer"),
            ("wait:4:3600", "6:timer:400"),
            ("done:5", ""),
            ("timer:6", "7:push:4/8:60"),
            (
                "deny:7:403:PRIVATE",
                "8:rejected:4/8:60:SyncCore.RequestError.definite 403 \"PRIVATE\"",
            ),
            ("p:4/8:61", ""),
            ("stale:8", "9:push:4/8:61"),
            ("fail:9", "10:timer:200"),
        ],
        "11[p4/8:61][][4/8:10:1]",
    );
}

#[test]
fn waiter_identity_includes_key_timer_and_failure_count_even_when_wants_match() {
    check(&[
        (
            "same|p:4:8,fail:0|p:4/0:8,fail:0",
            "false/true/false/false/true",
        ),
        (
            "same|p:4:8,fail:0|p:9:5,drop:9,p:4:8,fail:1",
            "true/true/false/false/false",
        ),
        (
            "same|p:4:8,fail:0,timer:1,fail:2|p:9:5,drop:9,p:8:2,drop:8,p:4:8,fail:2",
            "true/true/false/false/false",
        ),
        (
            "same|v:3/0:1,fail:0|v:3/0:1,wait:0:30",
            "true/true/true/true/true",
        ),
        (
            "same|v:3:1,fail:0|v:3:1,fail:0,timer:1",
            "false/false/false/false/false",
        ),
    ]);
}

#[test]
fn matching_requests_distinguish_retry_history_and_retired_tokens() {
    check(&[
        (
            "same|p:1:4|p:2:1,drop:2,p:1:4",
            "true/false/true/false/false",
        ),
        (
            "same|p:1:4,fail:0,timer:1|p:2:1,drop:2,p:3:1,drop:3,p:1:4",
            "true/false/false/false/true",
        ),
        (
            "same|p:1:4,drop:1|p:1:4,drop:1,timer:0",
            "true/true/true/true/false",
        ),
        (
            "same|v:3:1,drop:3,done:0|timer:0",
            "true/true/true/false/true",
        ),
        (
            "same|p:3:1,fail:0,timer:1,ack:2:x|p:3:1,fail:0,timer:1,ack:2:y",
            "true/true/true/true/false",
        ),
    ]);
}

#[test]
fn boundary_distinguishes_same_token_callbacks_and_cross_thread_validation_marks() {
    check(&[
        ("input|v:42:1|v:42/0:1", "false"),
        ("input|v:42/0:1|v:42/1:1", "false"),
        ("input|v:42/1:0|v:42/1:18446744073709551616", "false"),
        ("input|v:42/1:0|p:42/1:0", "false"),
        ("input|drop:42|v:42:0", "false"),
        ("input|ack:2:x|done:2", "false"),
        ("input|state:2:3:x|ack:2:x", "false"),
        ("input|fail:2|state:2:3:x", "false"),
        ("input|done:2|timer:2", "false"),
        ("input|stale:2|done:2", "false"),
        ("input|state:2:3:x|state:2:3:x", "true"),
        ("input|deny:2:403:BAD|deny:2:403:BAD", "true"),
    ]);
}

#[test]
fn last_effect_identity_separates_request_kinds_commit_plans_and_cancellations() {
    check(&[
        ("same|p:4:10|v:4:10", "true/false/true/false/false"),
        (
            "same|v:4:10,state:0:10:x|p:4:10,ack:0:x",
            "true/false/true/false/false",
        ),
        (
            "same|p:4:10,deny:0:403:NO|p:4:10,ack:0:x",
            "true/true/true/true/false",
        ),
        (
            "same|p:4:10,deny:0:403:NO|p:4/0:10,deny:0:403:NO",
            "true/false/true/false/false",
        ),
        (
            "same|v:4:10,state:0:10:x|v:4:10,fail:0",
            "false/false/false/false/false",
        ),
        (
            "same|p:4:10,drop:4|p:4:10,fail:0",
            "false/true/false/false/false",
        ),
        (
            "same|p:4:10,deny:0:403:NO|p:4:10,deny:0:403:NO",
            "true/true/true/true/true",
        ),
    ]);
}
