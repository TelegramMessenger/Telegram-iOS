mod common;

const MAIN: &str = "step:main:125:41:9000:750:800:60:30";
const EXT: &str = "step:ext:125:41:9000:750:800:60:30";
const HOST: &str = "host:main:125:41:9000:750:800:60:30";
const HOST_EXT: &str = "host:ext:125:41:9000:750:800:60:30";

fn check(cases: &[(&str, &str, &str)]) {
    let inputs: Vec<_> = cases
        .iter()
        .map(|(config, steps, _)| format!("{config};{steps}"))
        .collect();
    let args: Vec<_> = inputs.iter().map(String::as_str).collect();
    for ((_, steps, expected), actual) in cases.iter().zip(common::run("OneBoundaryCalls", &args)) {
        assert_eq!(&actual, expected, "{steps}");
    }
}

#[test]
fn host_separates_owed_and_named_reset_contexts_across_startup() {
    check(&[
        (HOST,
         "probe;owed:2.2.4;named:1:8.6.8;stored:0;head;stored:1;probe;head;run;probe;run;probe;reset:0:2;reset:2:8;reset:3:8;reset:3:6;owed:4.2;head",
         concat!("false:true:false:|[store?]|[]|[]|-|[more]|true:false:false:8.6|SyncCore.One.Domain.channels|",
            "[read:0:2,read:1:4,more]|true:false:false:8.6|[read:2:8,read:3:6]|true:true:true:8.6|true|true|false|true|[]|-")),
        (HOST_EXT,
         "probe;owed:2.4.2;run;owed:4.2.5;run;named:0:7.7;run;probe;reset:2:5;reset:3:7;owed:-;named:1:-;head",
         "true:true:false:|[more]|[read:0:2,read:1:4]|[more]|[read:2:5]|[more]|[read:3:7]|true:true:false:|true|true|[]|[]|-"),
    ]);
}

#[test]
fn start_filters_removed_holes_drops_channel_pushes_and_keeps_the_commit_tag() {
    check(&[
        (
            MAIN,
            concat!(
                "chat:8:0.100.5.3;chat:9:1.100.5.4;page:chat:0:7:gone:22.1.-.1.99.5;",
                "queue;head;holes:0;queue;holes:1:1.100.5.4;head;queue;run;head;run;queue"
            ),
            "[store?]|[]|[]|0:3:0|-|[]|0:3:0|[more]|tag:9|0:2:0|[chat:0:1:4,more]|tag:0|[]|0:0:0",
        ),
        (
            MAIN,
            "chat:3:0.7.2.1;holes:1;head;run;queue",
            "[store?]|[]|-|[]|0:0:0",
        ),
        (
            MAIN,
            "chat:3:0.7.2.1;stored:1;head;run;queue",
            "[store?]|[more]|tag:3|[chat:0:0:1]|0:0:0",
        ),
    ]);
}

#[test]
fn topic_confirmation_ignores_wrong_boundaries_and_stale_commits() {
    check(&[
        (EXT,
         concat!("topic:7:9.23.4.0;run;topics:8:0:72:4.4.6;run;confirmed:9:1:9.23.4.1:4;run;",
                 "confirmed:10:1:9.23.4.0:4.6;run;page:topic:11:1:moved;head;run;topic:12:9.23.4.0;run;",
                 "page:topic:13:2:moved:9.4.0.1.5.20;head;run;head;run;topic:14:9.23.4.0;run"),
         concat!("[more]|[topic:0:9]|[more]|[check:1:9:4.4.6]|[more]|[]|[more]|[save:2:9:72:4.6]|",
                 "[more]|tag:11|[]|[more]|[]|[more]|SyncCore.One.Domain.channels|[read:0:9,more]|tag:13|[]|[more]|[topic:3:9]")),
        (EXT,"topic:0:88;run;topics:1:0:0:-;run;page:topic:2:1:applied;run;topic:3:88;run",
         "[more]|[topic:0:88]|[more]|[save:1:88:0:]|[more]|[]|[more]|[topic:2:88]"),
    ]);
}

#[test]
fn channel_callbacks_overtake_paced_positions_but_not_their_predecessors() {
    check(&[
        (EXT,
         concat!("chat:1:0.60.3.9;run;answer:2:0:55;run;chat:3:1.70.4.10;run;",
                 "page:chat:4:1:applied:9.4.0.1.5.20:10.-.-.1.-.21;queue;run;read:5:0:40:0;queue;head;",
                 "run;queue;run;head;read:6:2:-:-;run;head;run;queue"),
         concat!("[more]|[chat:0:0:9]|[more]|[write:1:9:55]|[more]|[]|[more]|0:0:3|[read:0:9,more]|",
                 "[more]|1:0:2|tag:5|[diff:1:9:40:41,more]|0:0:2|[read:2:10,more]|tag:4|",
                 "[more]|[diff:3:10:1:41,more]|tag:4|[chat:2:1:10]|0:0:0")),
        (EXT,"chat:0:1.8.9.10;run;answer:1:0:-;run;page:chat:2:1:gone;run;chat:3:1.8.9.10;run",
         "[more]|[chat:0:1:10]|[more]|[write:1:10:-]|[more]|[]|[more]|[chat:2:1:10]"),
    ]);
}

#[test]
fn position_polling_respects_reachability_stored_pts_and_busy_channels() {
    check(&[
        (EXT,
         concat!("page:chat:97:1:gone:2.9.-.1.8.10:3.9.0.1.9.11:4.9.-.0.10.12:5.9.-.1.10.13:",
                 "5.99.-.1.100.14:6.0.-.1.-.15:7.-.-.1.0.16;queue;run;run;run;run;run;run;run;head;run;head"),
         "[more]|0:0:8|[more]|[more]|[more]|[read:0:5,more]|[more]|[read:1:6,more]|[read:2:7,more]|tag:97|[]|-"),
        (EXT,"page:chat:1:1:gone;page:topic:0:0:moved:1.0.-.1.0.0;queue;head;run;head;run;head;run;head",
         "[more]|[more]|0:0:3|tag:1|[more]|SyncCore.One.Domain.channels|[more]|tag:0|[]|-"),
    ]);
}

#[test]
fn nested_commit_diagnostics_keep_the_source_separate_from_the_host_tag() {
    let pos = "{ channel := { id := 9 }, stored := some { pts := 4, invalidated := some 0 }, reachable := true, pts := some 5, source := 20 }";
    let commit = "SyncCore.Sync.Input.topicList (SyncCore.TopicList.Input.committed { n := 2 } (SyncCore.TopicList.CommitResult.boundaryMoved))";
    let pushed = "SyncCore.Sync.Input.channels (SyncCore.Channels.Input.pushed (SyncCore.Channels.ChannelGroup.tooLong { id := 9 } (some { pts := 4, invalidated := some 0 }) true (some 5)) 20)";
    check(&[(EXT,
        "position:9.4.0.1.5.20;show:page:topic:7:2:moved:9.4.0.1.5.20;page:topic:7:2:moved:9.4.0.1.5.20;next;run;next;run;next",
        &format!("{pos}|SyncCore.One.Input.host (SyncCore.One.HostInput.pageCommitted ({commit}) 7 [{pos}])|[more]|some {{ input := {pushed}, tag := none }}|[read:0:9,more]|some {{ input := {commit}, tag := some 7 }}|[]|none"))]);
}

#[test]
fn nested_callback_identity_includes_each_position_and_commit_payload() {
    let original = "page/topic/0/2/moved/9.4.0.1.5.20/8.-.-.0.-.21";
    let variants = [
        original,
        "page/topic/0/2/applied/9.4.0.1.5.20/8.-.-.0.-.21",
        "page/topic/0/3/moved/9.4.0.1.5.20/8.-.-.0.-.21",
        "page/topic/1/2/moved/9.4.0.1.5.20/8.-.-.0.-.21",
        "page/topic/0/2/moved/9.4.0.1.5.20/8.-.-.0.-.22",
        "page/topic/0/2/moved/9.4.0.1.5.20/8.-.-.1.-.21",
        "page/topic/0/2/moved/9.4.0.1.5.20/8.-.-.0.0.21",
        "page/topic/0/2/moved/9.4.0.1.5.20/8.0.-.0.-.21",
        "page/topic/0/2/moved/9.4.-.1.5.20/8.-.-.0.-.21",
        "page/topic/0/2/moved/8.-.-.0.-.21/9.4.0.1.5.20",
        "page/topic/0/2/moved/9.4.0.1.5.20",
    ];
    let commands = variants.map(|v| format!("equal:{original}:{v}")).join(";");
    check(&[(
        MAIN,
        &commands,
        "true|false|false|false|false|false|false|false|false|false|false",
    )]);
}

#[test]
fn history_commit_identity_distinguishes_callback_token_from_the_nested_plan() {
    let plan = "7/91/0/3/51/40/12/0.0.0.1.0.0/0/41/40/49.45.49";
    let cases = [
        (plan, "true:true:true"),
        (
            "8/91/0/3/51/40/12/0.0.0.1.0.0/0/41/40/49.45.49",
            "false:false:true",
        ),
        (
            "7/91/-/3/51/40/12/0.0.0.1.0.0/0/41/40/49.45.49",
            "false:false:false",
        ),
        (
            "7/91/0/3/51/40/12/0.0.0.1.1.0/0/41/40/49.45.49",
            "false:false:false",
        ),
        (
            "7/91/0/3/51/40/12/0.0.0.1.0.0/-/41/40/49.45.49",
            "false:false:false",
        ),
        (
            "7/91/0/3/51/40/12/0.0.0.1.0.0/0/40/41/49.45.49",
            "false:false:false",
        ),
        (
            "7/91/0/3/51/40/12/0.0.0.1.0.0/0/41/41/49.45.49",
            "false:false:false",
        ),
        (
            "7/91/0/3/51/40/12/0.0.0.1.0.0/0/41/40/49.49.45",
            "false:false:false",
        ),
    ];
    let commands = cases
        .map(|(other, _)| format!("history:{plan}:{other}"))
        .join(";");
    let expected = cases
        .map(|(_, flags)| format!("{flags}:41:40:49.45.49"))
        .join("|");
    check(&[(MAIN, &commands, &expected)]);
}

#[test]
fn stored_state_callback_distinguishes_unknown_holes_from_an_empty_reset() {
    check(&[(MAIN,
        "callback:stored/1:holes/1;callback:holes/1:holes/1;callback:holes/1/1.2.3.4:holes/1/1.2.3.5",
        concat!("false:SyncCore.One.HostInput.storedStateRead true none|",
                "true:SyncCore.One.HostInput.storedStateRead true (some #[])|",
                "false:SyncCore.One.HostInput.storedStateRead true (some #[{ folder := 1, index := { timestamp := 2, messageId := 3, peer := 4 } }])"))]);
}
