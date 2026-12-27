mod common;

#[test]
fn request_and_group_channel_identifiers_are_independent_of_payloads() {
    let actual = common::run(
        "ChannelBoundary",
        &[
            "request:diff/18446744073709551616/15/100",
            "request:dialog/7",
            "group:updates:18446744073709551616",
            "group:long:3",
            "group:noHint:0",
            "reqeq:diff/7/40/20:diff/7/40/20",
            "reqeq:diff/7/40/20:diff/8/40/20",
            "reqeq:diff/7/40/20:diff/7/41/20",
            "reqeq:diff/7/40/20:diff/7/40/21",
            "reqeq:diff/7/40/20:dialog/7",
            "reqeq:dialog/7:dialog/8",
        ],
    );

    assert_eq!(
        actual,
        [
            "18446744073709551616",
            "7",
            "18446744073709551616",
            "3",
            "0",
            "true",
            "false",
            "false",
            "false",
            "false",
            "false",
        ]
    );
}

#[test]
fn pushed_group_identity_includes_snapshot_reachability_and_nested_payload() {
    let actual = common::run(
        "ChannelBoundary",
        &[
            "groupeq:updates:7:updates:7",
            "groupeq:updates:7:updates:8",
            "groupeq:updates:7:changed:7",
            "groupeq:updates:7:noState:7",
            "groupeq:updates:7:unreachable:7",
            "groupeq:updates:7:long:7",
            "groupeq:long:7:long:7",
            "groupeq:long:7:noHint:7",
        ],
    );

    assert_eq!(
        actual,
        ["true", "false", "false", "false", "false", "false", "true", "false"]
    );
}

#[test]
fn acknowledgement_tokens_belong_to_effects_and_settlement_has_none() {
    let kinds = ["read", "send", "commit", "timer", "settled"];
    for token in ["0", "18446744073709551616"] {
        let inputs = kinds.map(|kind| format!("effect:{kind}:{token}"));
        let actual = common::run("ChannelBoundary", &inputs.each_ref().map(String::as_str));

        assert_eq!(actual, [token, token, token, token, "-"]);
    }
}

#[test]
fn callback_identity_preserves_tokens_nested_updates_and_rejection_snapshots() {
    let actual = common::run(
        "ChannelBoundary",
        &[
            "inputeq:answer~1~diff/7/40/20~diff:answer~1~diff/7/40/20~diff",
            "inputeq:answer~1~diff/7/40/20~diff:answer~2~diff/7/40/20~diff",
            "inputeq:answer~1~diff/7/40/20~diff:answer~1~diff/7/40/21~diff",
            "inputeq:answer~1~diff/7/40/20~diff:answer~1~diff/7/40/20~diffUpdates",
            "inputeq:done~2:reject~2~-",
            "inputeq:reject~2~-:reject~2~0.-",
            "inputeq:reject~2~40.12:reject~2~40.12",
            "inputeq:read~2~40.-:read~2~40.0",
            "inputeq:read~2~40.12:timer~2",
            "inputeq:timer~2:timer~3",
        ],
    );

    assert_eq!(
        actual,
        ["true", "false", "false", "false", "false", "false", "true", "false", "false", "false",]
    );
}

#[test]
fn write_plan_identity_includes_all_guards_and_nested_record_fields() {
    let variants = [
        "difference",
        "long",
        "reset",
        "channel",
        "unguarded",
        "guardPts",
        "guardInvalidated",
        "sourcesOrder",
        "messageOrder",
        "messagePeer",
        "messageId",
        "messageDate",
        "messageEdit",
        "messageValue",
        "updateOrder",
        "spanEnd",
        "spanCount",
        "updateNested",
        "updateKind",
        "updateValue",
        "deleteOrder",
        "wholeHole",
        "topHole",
        "zeroHole",
        "statePts",
        "stateInvalidated",
    ];
    let mut cases = vec!["plan:original:original".to_owned()];
    for variant in variants {
        cases.push(format!("plan:original:{variant}"));
        cases.push(format!("plan:{variant}:original"));
        cases.push(format!("plan:{variant}:{variant}"));
    }
    cases.push("plan:wholeHole:topHole".to_owned());
    cases.push("plan:wholeHole:zeroHole".to_owned());
    let inputs: Vec<_> = cases.iter().map(String::as_str).collect();

    let actual = common::run("ChannelBoundary", &inputs);

    assert_eq!(actual.len(), 81);
    assert_eq!(actual[0], "true");
    for (name, observations) in variants.iter().zip(actual[1..79].as_chunks::<3>().0) {
        assert_eq!(observations, &["false", "false", "true"], "variant {name}");
    }
    assert_eq!(&actual[79..], &["false", "false"]);
}

#[test]
fn reply_identity_covers_optionals_constructor_and_ordered_nested_data() {
    let variants = [
        ("diff", "diffPts"),
        ("diff", "diffPartial"),
        ("diff", "diffTimeout"),
        ("diff", "diffMessages"),
        ("diff", "diffUpdates"),
        ("diff", "diffContent"),
        ("long", "longNoPts"),
        ("long", "longNoTop"),
        ("long", "longNoTimeout"),
        ("long", "longMessages"),
        ("long", "longContent"),
        ("dialog", "dialogNoPts"),
        ("dialog", "dialogZeroTop"),
        ("dialog", "dialogMessage"),
        ("dialog", "dialogContent"),
        ("diff", "long"),
        ("long", "dialog"),
        ("unavailable", "transient"),
        ("transient", "flood"),
        ("flood", "floodLater"),
        ("error", "errorCode"),
        ("error", "errorText"),
    ];
    let mut cases = Vec::new();
    for (left, right) in variants {
        cases.push(format!("answer:{left}:{right}"));
        cases.push(format!("answer:{right}:{left}"));
        cases.push(format!("answer:{right}:{right}"));
    }
    let inputs: Vec<_> = cases.iter().map(String::as_str).collect();

    let actual = common::run("ChannelBoundary", &inputs);

    assert_eq!(actual.len(), variants.len() * 3);
    for ((left, right), observations) in variants.iter().zip(actual.as_chunks::<3>().0) {
        assert_eq!(
            observations,
            &["false", "false", "true"],
            "{left} versus {right}"
        );
    }
}

#[test]
fn difference_preserves_invalidation_while_long_and_reset_replace_it() {
    let actual = common::run(
        "ChannelBoundary",
        &[
            "decision:diff:40.12:45:-",
            "decision:diff:-:3:-",
            "decision:long:40.12:44:-",
            "decision:reset:-:45:0",
        ],
    );

    assert_eq!(actual, [
        "diff/7/40.12>45.12:hole=-:sources=[901]:messages=[c7/21/100/-/101+c7/22/102/103/105]:updates=[41/1/new(c7/21/100/-/101)/201+42/1/delete(22.23)/202]",
        "diff/7/->3.-:hole=-:sources=[901]:messages=[c7/21/100/-/101+c7/22/102/103/105]:updates=[41/1/new(c7/21/100/-/101)/201+42/1/delete(22.23)/202]",
        "long/7/40.12>44.44:hole=*:sources=[902]:messages=[c7/21/100/-/101+c7/22/102/103/105]:updates=[]",
        "reset/7/->45.45:hole=0:sources=[903]:messages=[c7/21/100/-/101+c7/22/102/103/105]:updates=[]",
    ]);
}

#[test]
fn stale_and_mismatched_callbacks_leave_the_original_request_pending() {
    let actual = common::run("ChannelBoundary", &[
        "flow:20:open~7,read~0~40.12,answer~1~diff/8/40/20~diff,answer~1~diff/7/39/20~diff,answer~1~diff/7/40/19~diff,answer~1~dialog/7~dialog,answer~0~diff/7/40/20~diff,done~1,timer~1",
    ]);

    assert_eq!(actual, ["read:0:7;send:1:diff/7/40/20|stored=40.12;waiting=request:1:diff/7/40/20:40.12:0;excluded=false;next=2;asked=[]"]);
}

#[test]
fn rejected_write_rereads_the_guard_and_partial_reply_continues() {
    let actual = common::run("ChannelBoundary", &[
        "flow:17:open~7,read~0~40.12,answer~1~diff/7/40/17~diff,reject~2~41.9,done~2,answer~1~diff/7/40/17~diff,read~3~41.9,answer~4~diff/7/40/17~diff,answer~4~diff/7/41/17~diffPartial,done~5",
    ]);

    assert_eq!(actual, [concat!(
        "read:0:7;send:1:diff/7/40/17;",
        "commit:2:diff/7/40.12>42.12:hole=-:sources=[901]:messages=[c7/21/100/-/101+c7/22/102/103/105]:updates=[41/1/new(c7/21/100/-/101)/201+42/1/delete(22.23)/202];",
        "read:3:7;send:4:diff/7/41/17;",
        "commit:5:diff/7/41.9>42.9:hole=-:sources=[901]:messages=[c7/21/100/-/101+c7/22/102/103/105]:updates=[41/1/new(c7/21/100/-/101)/201+42/1/delete(22.23)/202];",
        "read:6:7|stored=42.9;waiting=read:6:false;excluded=false;next=7;asked=[]",
    )]);
}

#[test]
fn too_long_without_pts_retries_and_late_replies_cannot_change_hole_scope() {
    let actual = common::run("ChannelBoundary", &[
        "flow:20:open~7,read~0~-,answer~1~diff/7/1/20~longNoPts,answer~1~diff/7/1/20~long,timer~2,answer~1~diff/7/1/20~diff,answer~3~diff/7/1/20~longNoTop,done~4,answer~3~diff/7/1/20~long",
    ]);

    assert_eq!(actual, [concat!(
        "read:0:7;send:1:diff/7/1/20;timer:2:200;send:3:diff/7/1/20;",
        "commit:4:long/7/->42.42:hole=*:sources=[902]:messages=[c7/21/100/-/101+c7/22/102/103/105]:updates=[]",
        "|stored=42.42;waiting=-;excluded=false;next=5;asked=[]",
    )]);
}

#[test]
fn reset_rejection_keeps_context_pending_until_a_valid_dialog_settles_it() {
    let actual = common::run("ChannelBoundary", &[
        "flow:20:reset~7,done~0,read~0~40.12,answer~1~dialog/8~dialog,read~0~41.18,answer~1~dialog/7~dialogZeroTop,reject~2~-,done~2,read~3~41.18,answer~1~dialog/7~dialog,answer~4~dialog/7~dialogNoPts",
    ]);

    assert_eq!(actual, [concat!(
        "read:0:7;send:1:dialog/7;",
        "commit:2:reset/7/40.12>42.42:hole=0:sources=[903]:messages=[c7/21/100/-/101+c7/22/102/103/105]:updates=[];",
        "read:3:7;send:4:dialog/7;settled|stored=41.18;waiting=-;excluded=true;next=5;asked=[]",
    )]);
}
