mod common;

fn check(cases: &[(&str, &str)]) {
    let inputs: Vec<_> = cases.iter().map(|case| case.0).collect();
    let actual = common::run("WriteEdges", &inputs);
    for ((input, expected), observed) in cases.iter().zip(actual) {
        assert_eq!(observed, *expected, "{input}");
    }
}

#[test]
fn every_index_call_projects_its_actual_payload_across_the_host_boundary() {
    check(&[
        ("call:upper/17.4.17", "0/0/true|upper/17.4.17"),
        ("call:hole/7.3.8/17/4", "1/1/true|hole/7.3.8/17/4"),
        ("call:all/8/7", "2/2/true|all/8/7"),
        ("call:anchor/0", "3/3/true|anchor/0"),
        (
            "call:fill/7.3.8/17.4.17/7-9",
            "4/4/true|fill/7.3.8/17.4.17/7-9",
        ),
        ("call:delete/-", "5/5/true|delete/-"),
        ("call:unverified/9.8.9", "6/6/true|unverified/9.8.9"),
        (
            "call:close/3.5.7/0/2147483647",
            "7/7/true|close/3.5.7/0/2147483647",
        ),
        (
            "call:mark/5/8-2.1-12.8-2/9",
            "8/8/true|mark/5/8-2.1-12.8-2/9",
        ),
        (
            "call:random/18446744073709551616.0",
            "9/9/true|random/18446744073709551616.0",
        ),
        ("call:received/5.3.5", "10/10/true|received/5.3.5"),
        ("call:drop", "11/11/true|drop"),
        ("call:invalidate", "12/12/true|invalidate"),
    ]);
}

#[test]
fn calls_compare_constructor_and_each_nested_field_in_both_representations() {
    check(&[
        ("identity:upper/17.4.17:upper/17.4.17", "true/true"),
        ("identity:upper/17.4.17:random/17.4.17", "false/false"),
        ("identity:delete/17.4.17:received/17.4.17", "false/false"),
        ("identity:unverified/-:invalidate", "false/false"),
        ("identity:anchor/0:drop", "false/false"),
        ("identity:close/3.5.7/1/8:hole/3.5.7/1/8", "false/false"),
        ("identity:close/3.5.7/1/8:close/3.5.7/2/8", "false/false"),
        ("identity:close/3.5.7/1/8:close/3.5.7/1/9", "false/false"),
        (
            "identity:fill/7.3.8/17.4.17/7-9:fill/8.3.8/17.4.17/7-9",
            "false/false",
        ),
        (
            "identity:fill/7.3.8/17.4.17/7-9:fill/7.4.8/17.4.17/7-9",
            "false/false",
        ),
        (
            "identity:fill/7.3.8/17.4.17/7-9:fill/7.3.9/17.4.17/7-9",
            "false/false",
        ),
        (
            "identity:fill/7.3.8/17.4.17/7-9:fill/7.3.8/17.17.4/7-9",
            "false/false",
        ),
        (
            "identity:fill/7.3.8/17.4.17/7-9:fill/7.3.8/17.4/7-9",
            "false/false",
        ),
        (
            "identity:fill/7.3.8/17.4.17/7-9:fill/7.3.8/17.4.17/8-9",
            "false/false",
        ),
        (
            "identity:fill/7.3.8/17.4.17/7-9:fill/7.3.8/17.4.17/7-10",
            "false/false",
        ),
        (
            "identity:mark/5/8-2.1-12/9:mark/6/8-2.1-12/9",
            "false/false",
        ),
        (
            "identity:mark/5/8-2.1-12/9:mark/5/1-12.8-2/9",
            "false/false",
        ),
        (
            "identity:mark/5/8-2.1-12/9:mark/5/8-2.1-12/8",
            "false/false",
        ),
        ("identity:mark/5/8-2.1-12/9:mark/5/8-2.1-12/9", "true/true"),
    ]);
}

#[test]
fn delayed_write_steps_keep_answer_order_ranges_freshness_and_channel_flags() {
    check(&[
        ("step:call|received/8.3.8", "0/0/true|call/received/8.3.8"),
        (
            "step:close|7.3.8|13.9.13|8-12|21|1",
            "1/1/true|close/7.3.8/13.9.13/8-12/21/true",
        ),
        (
            "step:close|7.3.8|-|12-8|0|0",
            "1/1/true|close/7.3.8/-/12-8/0/false",
        ),
        (
            "step:raise|18446744073709551616",
            "2/2/true|raise/18446744073709551616",
        ),
        ("step-identity:call|anchor/8:raise|8", "false/false"),
        ("step-identity:raise|0:raise|0", "true/true"),
        ("step-identity:raise|0:raise|1", "false/false"),
        (
            "step-identity:close|7.3.8|13.9|8-12|21|1:close|7.3.8|13.9|8-12|21|1",
            "true/true",
        ),
        (
            "step-identity:close|7.3.8|13.9|8-12|21|1:close|7.3.9|13.9|8-12|21|1",
            "false/false",
        ),
        (
            "step-identity:close|7.3.8|13.9|8-12|21|1:close|7.3.8|9.13|8-12|21|1",
            "false/false",
        ),
        (
            "step-identity:close|7.3.8|13.9|8-12|21|1:close|7.3.8|13.9|8-13|21|1",
            "false/false",
        ),
        (
            "step-identity:close|7.3.8|13.9|8-12|21|1:close|7.3.8|13.9|8-12|22|1",
            "false/false",
        ),
        (
            "step-identity:close|7.3.8|13.9|8-12|21|1:close|7.3.8|13.9|8-12|21|0",
            "false/false",
        ),
    ]);
}

#[test]
fn real_commit_outcomes_project_duplicates_and_order_without_reordering_writes() {
    check(&[
        ("outcome:guarded", "guarded"),
        ("outcome:raced", "raced"),
        ("outcome:stale", "stale|call/fill/0.0.0/8.8/8-25;call/unverified/8.8;close/0.0.0/8.17.8/8-25/5/true;raise/8"),
        ("outcome:applied", "applied|call/fill/0.0.0/8.8/8-25;call/delete/-;close/0.0.0/8.17.8/8-25/5/true;raise/8"),
        ("outcome:empty", "stale|call/fill/0.0.0/-/0-25;call/unverified/-;close/0.0.0/-/0-25/5/true"),
        ("outcome:chat", concat!(
            "applied|call/fill/0.0.0/17.8/8-25;call/delete/9.9;close/0.0.0/8.17.8/8-25/5/false;",
            "call/hole/0.0.0/1/7;call/hole/0.0.0/26/26;call/hole/0.0.0/8/8;call/hole/0.0.0/8/8",
        )),
        ("outcome-identity:guarded:raced", "false"),
        ("outcome-identity:stale:applied", "false"),
        ("outcome-identity:stale:empty", "false"),
        ("outcome-identity:stale:stale", "true"),
    ]);
}

#[test]
fn opener_and_guarded_close_use_different_eligibility_for_thread_marks() {
    check(&[
        ("thread:4.0.0:-:5.9.5:1", "mark/4/-/9"),
        (
            "thread:4.0.0:15-18.3-9.3-9:-:1",
            "close/4.0.0/15/18;close/4.0.0/3/9;close/4.0.0/3/9",
        ),
        ("thread:4.7.8:4-7:8.5:1", "close/4.7.8/4/7;mark/4/4-7/8"),
        ("thread:4.7.8:4-7:8.5:0", "close/4.7.8/4/7"),
        (
            "close:4.7.8:8-12.15-17:24:8.5:4-25:7:1",
            "close/4.7.8/4/7;close/4.7.8/13/14;close/4.7.8/18/25",
        ),
        (
            "close:4.0.0:8-12.15-17:24:8.5:4-25:7:1",
            "close/4.0.0/4/7;close/4.0.0/13/14;close/4.0.0/18/25;mark/4/4-7.13-14.18-25/8",
        ),
        (
            "close:4.0.0:8-12.15-17:24:8.5:4-25:24:1",
            "close/4.0.0/4/25;mark/4/4-25/8",
        ),
        ("close:4.0.0:4-8:24:-:4-8:7:1", ""),
    ]);
}

#[test]
fn reset_pass_identity_uses_actual_call_sequence_not_unused_dialog_metadata() {
    check(&[
        ("reset:chat", "all/1/2147483646;drop|upper/17.18.17|received/21.22.21;close/0.0.0/18/2147483646|anchor/18|"),
        ("reset:past", "all/1/2147483646;drop|random/17.18.17||anchor/18|"),
        ("reset:at", "all/1/2147483646|upper/17.18.17|||close/0.0.0/18/2147483646;anchor/18"),
        ("reset:move", "all/1/2147483646|upper/17.18.17||anchor/18|close/0.0.0/18/2147483646;invalidate"),
        ("reset:new", "all/1/2147483646|upper/17.18.17||anchor/18|close/0.0.0/18/2147483646"),
        ("reset:no-top", "all/1/2147483646;drop|||invalidate|"),
        ("reset-identity:at:at-other", "true"),
        ("reset-identity:at:at-reordered", "false"),
        ("reset-identity:move:new", "false"),
        ("reset-identity:at:new", "false"),
        ("reset-identity:no-top:no-top", "true"),
    ]);
}

#[test]
fn adjacent_dialog_tops_preserve_empty_hole_calls_and_only_raise_new_channel_state() {
    check(&[
        ("top:-:-:1:1:0", "upper/1;all/1/0;anchor/1"),
        ("top:5:-:6:0:1", "upper/6;all/6/5;anchor/6"),
        ("top:5:-:6:0:0", "upper/6"),
        ("top:5:-:5:0:1", "upper/5"),
        ("top:5:9:8:1:1", "upper/8;hole/0.0.0/9/2147483646"),
    ]);
}
