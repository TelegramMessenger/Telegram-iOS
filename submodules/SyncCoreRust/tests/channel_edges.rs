mod common;

fn check(cases: &[(&str, &str)]) {
    let args: Vec<_> = cases.iter().map(|case| case.0).collect();
    for ((input, expected), actual) in cases.iter().zip(common::run("ChannelEdges", &args)) {
        assert_eq!(actual, *expected, "{input}");
    }
}

#[test]
fn newer_read_supersedes_push_snapshot_before_partial_or_hole_commit() {
    check(&[
        ("partial", "31/true/91/false|1/diff/31/92/8/97/false/7/42|read/0/31|send/1/diff/31/92/8|write/2/difference/31/97/0|commit/2/97/71/true|7"),
        ("hole", "31/true/91/false|1/diff/31/92/8/99/48/0/43|read/0/31|send/1/diff/31/92/8|write/2/hole/31/99/48|commit/2/99/99/false|30"),
    ]);
}

#[test]
fn extension_retries_rejected_reset_before_queued_poll_preserving_replacement_basis() {
    check(&[
        ("rejected", "extension|reject/82|true|true|read/13/11|send/14/dialog/11|delay/15/200|82/true/false/true|retry/15/dialog/11/82/1"),
        ("missing", "extension|reject/0|true|true|read/13/11|send/14/dialog/11|delay/15/200|0/true/false/true|retry/15/dialog/11/0/1"),
    ]);
}

#[test]
fn extension_settles_applied_reset_before_poll_and_ignores_wrong_dialog_reply() {
    check(&[("applied", "extension|apply|true|false|settled|read/13/11|send/14/diff/11/75/23|75/false/true/false|busy/14")]);
}

#[test]
fn empty_machine_and_sequence_distinguish_nonzero_pts_and_changed_policy() {
    check(&[
        ("0", "100/0/0/0|true/false/true/true/true/true"),
        ("100", "100/0/0/0|true/true/false/false/false/false"),
    ]);
}
