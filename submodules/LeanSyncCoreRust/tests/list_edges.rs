mod common;

const ROOT: &str = "{ folder := 0, index := { timestamp := 50, messageId := 9, peer := 3 } }";
const ARCHIVE: &str = "{ folder := 1, index := { timestamp := 50, messageId := 9, peer := 3 } }";

#[test]
fn chat_list_answer_and_plan_diagnostics_preserve_empty_pages_and_server_failure_details() {
    let actual = common::run(
        "ListEdges",
        &[
            "answer:page/0",
            "answer:page/18446744073709551616",
            "answer:unchanged",
            "answer:stale",
            "answer:offline",
            "answer:flood/180",
            "answer:denied/409/DIALOGS_GONE",
            "plan:0/50/9/3@0",
            "plan:1/50/9/3@-",
            "result:applied",
            "result:holeGone",
        ],
    );
    assert_eq!(
        actual,
        [
            "SyncCore.ChatList.Answer.page 0",
            "SyncCore.ChatList.Answer.page 18446744073709551616",
            "SyncCore.ChatList.Answer.notModified",
            "SyncCore.ChatList.Answer.stale",
            "SyncCore.ChatList.Answer.failed (SyncCore.RequestError.transient)",
            "SyncCore.ChatList.Answer.failed (SyncCore.RequestError.floodWait 180)",
            "SyncCore.ChatList.Answer.failed (SyncCore.RequestError.definite 409 \"DIALOGS_GONE\")",
            &format!("{{ hole := {ROOT}, content := some 0 }}"),
            &format!("{{ hole := {ARCHIVE}, content := none }}"),
            "SyncCore.ChatList.CommitResult.applied",
            "SyncCore.ChatList.CommitResult.holeGone",
        ]
    );
}

#[test]
fn running_and_waiting_identity_keep_retry_metadata_separate_from_commit_tokens() {
    let actual = common::run(
        "ListEdges",
        &[
            "running:request@17@0/50/9/3@2:request@17@0/50/9/3@2",
            "running:request@17@0/50/9/3@2:request@18@0/50/9/3@2",
            "running:request@17@0/50/9/3@2:request@17@1/50/9/3@2",
            "running:request@17@0/50/9/3@2:request@17@0/50/9/4@2",
            "running:request@17@0/50/9/3@2:request@17@0/50/9/3@3",
            "running:request@17@0/50/9/3@2:commit@17@0/50/9/3",
            "running:commit@17@1/50/9/3:commit@17@1/50/9/3",
            "running:commit@17@1/50/9/3:commit@18@1/50/9/3",
            "running:commit@17@1/50/9/3:commit@17@0/50/9/3",
            "waiting:0/50/9/3@20@1:0/50/9/3@20@1",
            "waiting:0/50/9/3@20@1:1/50/9/3@20@1",
            "waiting:0/50/9/3@20@1:0/50/9/3@21@1",
            "waiting:0/50/9/3@-@1:0/50/9/3@0@1",
            "waiting:0/50/9/3@-@1:0/50/9/3@-@2",
            "result:applied:applied",
            "result:applied:holeGone",
            "result:holeGone:applied",
            "result:holeGone:holeGone",
        ],
    );
    assert_eq!(
        actual,
        [
            "true", "false", "false", "false", "false", "false", "true", "false", "false", "true",
            "false", "false", "false", "false", "true", "false", "false", "true",
        ]
    );
}

#[test]
fn list_state_identity_preserves_queue_order_and_each_retry_record() {
    let changes = [
        "base",
        "queueOrder",
        "queueMissing",
        "runningStage",
        "runningToken",
        "runningHole",
        "runningNone",
        "waitingOrder",
        "waitingToken",
        "waitingReady",
        "waitingFailures",
        "nextToken",
    ];
    let arguments: Vec<_> = changes
        .iter()
        .map(|change| format!("state:base:{change}"))
        .collect();
    let refs: Vec<_> = arguments.iter().map(String::as_str).collect();
    let actual = common::run("ListEdges", &refs);
    assert_eq!(actual[0], "true");
    for (change, result) in changes.iter().zip(actual).skip(1) {
        assert_eq!(result, "false", "{change}");
    }
}

#[test]
fn list_snapshot_diagnostics_show_retry_timer_options_and_active_commit_state() {
    let actual = common::run(
        "ListEdges",
        &[
            "running:request@17@0/50/9/3@2",
            "running:commit@17@1/50/9/3",
            "waiting:0/50/9/3@0@1",
            "waiting:1/50/9/3@-@2",
            "state:base",
        ],
    );
    let archive_commit = format!("SyncCore.ChatList.Running.commit {{ n := 17 }} {ARCHIVE}");
    let archive_wait = format!("{{ hole := {ARCHIVE}, timer := none, failures := 2 }}");
    let state = format!(
        "{{ wanted := [{ARCHIVE}, {ROOT}], running := some ({archive_commit}), \
         waiting := [{{ hole := {ROOT}, timer := some {{ n := 20 }}, failures := 1 }}, {archive_wait}], nextToken := 21 }}"
    );
    assert_eq!(
        actual,
        [
            format!("SyncCore.ChatList.Running.request {{ n := 17 }} {ROOT} 2"),
            archive_commit,
            format!("{{ hole := {ROOT}, timer := some {{ n := 0 }}, failures := 1 }}"),
            archive_wait,
            state,
        ]
    );
}

#[test]
fn applying_or_rejecting_the_guard_finishes_the_same_commit_but_answer_content_changes_effects() {
    let actual = common::run(
        "ListEdges",
        &[
            "step:want@1/50/9/3,answer@0@page/0:want@1/50/9/3,answer@0@unchanged",
            "step:want@1/50/9/3,answer@0@page/0:want@1/50/9/3,answer@0@page/1",
            "step:want@1/50/9/3,answer@0@stale:want@1/50/9/3,answer@0@denied/409/DIALOGS_GONE",
            "step:want@1/50/9/3,answer@0@page/0,commit@1@applied:want@1/50/9/3,answer@0@page/0,commit@1@holeGone",
            "step:want@1/50/9/3,answer@0@page/0,commit@1@applied:want@1/50/9/3,answer@0@page/0,commit@0@applied",
            "step:want@1/50/9/3,answer@0@page/0,commit@1@applied:want@1/50/9/3,answer@0@page/0,commit@1@applied,commit@1@holeGone",
            "step:want@1/50/9/3,answer@0@page/0",
        ],
    );
    let state = format!(
        "{{ wanted := [{ARCHIVE}], running := some (SyncCore.ChatList.Running.commit {{ n := 1 }} {ARCHIVE}), \
         waiting := [], nextToken := 2 }}"
    );
    let effects = format!(
        "#[SyncCore.ChatList.Effect.send {{ n := 0 }} {ARCHIVE}, \
         SyncCore.ChatList.Effect.commit {{ n := 1 }} {{ hole := {ARCHIVE}, content := some 0 }}]"
    );
    assert_eq!(
        actual,
        [
            "false",
            "false",
            "true",
            "true",
            "false",
            "true",
            &format!("{{ state := {state}, effects := {effects} }}"),
        ]
    );
}

#[test]
fn readding_an_equal_rank_hole_after_its_timer_expires_resets_only_its_retry_history() {
    let prefix = concat!(
        "flow:want@0/40/6/9,want@1/50/9/7,want@0/50/9/7,answer@0@page/6,commit@1@holeGone,",
        "answer@2@flood/180,want@0/45/1/1,fire@3"
    );
    let resumed = format!(
        "{prefix},drop@0/50/9/7,want@0/50/9/7,answer@4@unchanged,drop@1/50/9/7,\
         want@1/50/9/7,answer@5@stale,commit@5@holeGone,answer@6@denied/409/DIALOGS_GONE"
    );
    let actual = common::run("ListEdges", &[prefix, &resumed]);
    let effects = "send:0:0/40/6/9;commit:1:0/40/6/9:6;send:2:0/50/9/7;timer:3:200;send:4:1/50/9/7";
    assert_eq!(
        actual,
        [
            format!(
                "{effects}|Q=0/45/1/1,0/50/9/7,1/50/9/7|R=request:4:1/50/9/7:0|W=0/50/9/7:-:1|N=5"
            ),
            format!(
                "{effects};commit:5:1/50/9/7:-;send:6:0/50/9/7;timer:7:200;send:8:0/45/1/1\
                 |Q=0/50/9/7,0/45/1/1|R=request:8:0/45/1/1:0|W=0/50/9/7:7:1|N=9"
            ),
        ]
    );
}

#[test]
fn a_neighbouring_hole_retains_its_own_retry_when_an_equal_index_in_another_folder_commits() {
    let actual = common::run(
        "ListEdges",
        &[concat!(
            "flow:want@0/50/9/3,want@0/50/9/4,want@1/50/9/4,answer@0@offline,",
            "answer@2@offline,fire@1,drop@1/50/9/4,want@1/50/9/4,fire@3,answer@4@stale,",
            "fire@5,answer@6@page/0,commit@7@holeGone,drop@0/50/9/3,answer@8@denied/409/DIALOGS_GONE"
        )],
    );
    assert_eq!(
        actual,
        [concat!(
            "send:0:0/50/9/3;timer:1:200;send:2:1/50/9/4;timer:3:200;send:4:0/50/9/4;",
            "timer:5:200;send:6:1/50/9/4;commit:7:1/50/9/4:0;send:8:0/50/9/4;timer:9:400",
            "|Q=0/50/9/4|R=-|W=0/50/9/4:9:2|N=10"
        )]
    );
}
