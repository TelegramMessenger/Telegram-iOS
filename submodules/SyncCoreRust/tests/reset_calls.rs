mod common;

fn check(cases: &[(&str, &str)]) {
    let inputs: Vec<_> = cases.iter().map(|case| case.0).collect();
    for ((input, expected), actual) in cases.iter().zip(common::run("ResetCalls", &inputs)) {
        assert_eq!(&actual, expected, "{input}");
    }
}

#[test]
fn deleted_channel_tops_leave_no_close_and_preserve_the_pts_jump_policy() {
    check(&[
        ("write|35:22:-:past:29:-", "holes/1/2147483646||||"),
        ("write|35:22:-:at:29:-", "holes/1/2147483646||||"),
        (
            "write|35:22:-:move:29:-:0:0",
            "holes/1/2147483646|||anchor/29|unverified",
        ),
        (
            "write|-:-:-:move:29:-:1:0",
            "holes/1/2147483646|||anchor/29|",
        ),
        (
            "write|-:22:-:move:29:-:1:1",
            "holes/1/2147483646|||anchor/29|unverified",
        ),
        (
            "write|35:22:22:none",
            "holes/1/2147483646+drop|||unverified|",
        ),
    ]);
}

#[test]
fn channel_retry_closes_only_after_the_newer_row_disappears_and_stops_lowering_at_equality() {
    check(&[
        (
            "write|31:30:30:at:29:29,24,29",
            "holes/1/2147483646|upper/[29, 24, 29]|||",
        ),
        (
            "write|31:29:-:at:29:29,24,29",
            "holes/1/2147483646|upper/[29, 24, 29]|||close/0.0.0/29/2147483646+anchor/29",
        ),
        (
            "write|29:29:-:at:29:29,24,29",
            "holes/1/2147483646|upper/[29, 24, 29]|||close/0.0.0/29/2147483646",
        ),
        (
            "write|28:29:-:at:29:29,24,29",
            "holes/1/2147483646|upper/[29, 24, 29]|||",
        ),
        (
            "write|28:27:-:move:29:29,24:0:1",
            "holes/1/2147483646|upper/[29, 24]||anchor/29|unverified",
        ),
    ]);
}

#[test]
fn clean_chat_needs_no_tail_pass_and_a_racing_writer_changes_the_anchor_source() {
    check(&[
        ("write|15:17:-:chat:25:19,24,18:0", "holes/1/2147483646+drop|upper/[19, 24, 18]||anchor/24|"),
        ("write|15:17:-:chat:25:19,24,18:1", "holes/1/2147483646+drop|random/[19, 24, 18]||anchor/25|"),
        ("write|-:-:-:chat:25:-:0", "holes/1/2147483646+drop|||anchor/25|"),
        ("write|-:-:-:chat:0:-:0", "holes/1/2147483646+drop||||"),
        ("write|15:40:40,31:chat:25:19,24,18:0", "holes/1/2147483646+drop|upper/[19, 24, 18]|delete/[40, 31]+close/0.0.0/24/2147483646|anchor/24|"),
        ("write|15:40:40,31:chat:25:19,24,18:1", "holes/1/2147483646+drop|random/[19, 24, 18]||anchor/40|"),
    ]);
}

#[test]
fn reset_retry_distinguishes_changed_views_arguments_and_effective_passes() {
    check(&[
        (
            "compare|23:20:-:at:20:20|23:20:-:at:20:20",
            "true/true/true",
        ),
        (
            "compare|23:20:-:at:20:20|20:20:-:at:20:20",
            "false/true/false",
        ),
        (
            "compare|23:20:-:at:20:20|23:19:-:at:20:20",
            "false/true/true",
        ),
        (
            "compare|23:25:25:chat:20:20:0|23:25:24,25:chat:20:20:0",
            "false/true/false",
        ),
        (
            "compare|23:25:25:chat:20:20:1|23:25:24,25:chat:20:20:1",
            "false/true/true",
        ),
        (
            "compare|23:20:-:chat:20:20:0|23:20:-:chat:21:20:0",
            "true/false/true",
        ),
        (
            "compare|23:20:-:at:20:20|23:20:-:at:21:20",
            "true/false/true",
        ),
        (
            "compare|23:20:-:past:20:20|23:20:-:past:20:19",
            "true/false/false",
        ),
        (
            "compare|23:20:-:move:20:20:0:0|23:20:-:move:20:20:0:1",
            "true/false/true",
        ),
        (
            "compare|23:20:-:move:20:20:1:0|23:20:-:move:20:20:1:1",
            "true/false/false",
        ),
        (
            "compare|23:20:-:move:20:20:1:1|23:20:-:move:21:20:1:1",
            "true/false/false",
        ),
        (
            "compare|23:20:-:unlisted:0|23:20:-:unlisted:1",
            "true/false/false",
        ),
    ]);
}

#[test]
fn qts_gap_blocks_matching_suffix_until_retry_and_rejects_duplicate_web_pages() {
    check(&[
        (
            concat!(
                "sequence|7,10,50,3|q:A:o.late.13.1:w.old.10.1:o.first.11.1:o.bridge.14.3",
                "|q:B:o.late.13.1:o.missing.12.1:o.bridge.14.1|q:C:w.old.14.1:o.noSpan"
            ),
            concat!(
                "7,11,50,3/first/A/-/true/true/false/awaitGap|",
                "7,14,50,3/missing,late,bridge/B,B,B/-/true/false/false/apply|",
                "7,14,50,3///-/false/false/false/apply"
            ),
        ),
        (
            "sequence|7,10,50,3|q:A:o.overlap.11.2:o.exact.11.1|q:B:o.exact.11.1:o.overlap.11.2",
            "7,10,50,3///-/false/true/false/awaitGap|7,11,50,3/exact/B/-/true/false/false/apply",
        ),
    ]);
}

#[test]
fn seq_retry_sorts_containers_and_ignores_dates_of_rejected_or_duplicate_spans() {
    check(&[
        (concat!("sequence|1,2,30,4|s:C:7:1:70:o.c;s:old:4:1:90:o.old;s:A:5:1:50:o.a;s:D:8:3:80:o.d",
            "|s:C:7:1:70:o.c;s:B:6:1:60:o.b;s:dup:6:1:99:o.dup|s:old:7:1:101:o.c"),
         concat!("1,2,50,5/a/A/-/true/true/false/awaitGap|",
            "1,2,70,7/b,c/B,C/-/true/false/false/apply|1,2,70,7///-/false/false/false/apply")),
        ("sequence|1,2,30,4|s:X:5:0:99:o.bad;s:Y:5:1:55:o.good|s:Y:5:1:55:o.good;s:X:5:0:99:o.bad",
         "1,2,30,4///-/false/true/false/awaitGap|1,2,55,5/good/Y/-/true/false/false/apply"),
    ]);
}

#[test]
fn reset_overrides_gap_follow_up_while_covered_reset_allows_retry() {
    check(&[(
        concat!(
            "sequence|8,4,30,2|reset;p:P:o.late.10.1:w.cached.8.1;d:D:12:o.date;q:Q:o.secret.5.1",
            "|covered;advance:M:8:1;p:P:o.late.10.1|covered;p:P:o.late.10.1;advance:M:9:1",
            "|advance:M:9:1;p:P:o.late.10.1:w.cached.10.1"
        ),
        concat!(
            "8,5,30,2/cached,secret,date/Q,D/12/true/true/true/poll|",
            "8,5,30,2///-/false/true/false/awaitGap|10,5,30,2/late/M,P/-/true/false/false/apply|",
            "10,5,30,2/cached//-/false/false/false/apply"
        ),
    )]);
}

#[test]
fn signed_cursors_reject_only_present_lanes_after_crossing_the_sign_bit() {
    check(&[(
        concat!(
            "sequence|2,2147483647,17,2147483647|q:Q:o.q.2147483648.1;s:S:2147483648:1:24:o.s",
            "|q:Q:o.q.1.1;p:P:o.p.3.1|s:S:1:1:99:o.s|q:Q:o.unspanned;covered"
        ),
        concat!(
            "2,2147483648,24,2147483648/q,s/Q,S/-/true/false/false/apply|",
            "3,2147483648,24,2147483648/p/P/-/true/true/false/awaitGap|",
            "3,2147483648,24,2147483648///-/false/true/false/awaitGap|",
            "3,2147483648,24,2147483648///-/false/false/false/apply"
        ),
    )]);
}
