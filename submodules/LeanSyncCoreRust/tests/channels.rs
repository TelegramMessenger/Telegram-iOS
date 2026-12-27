mod common;

#[test]
fn channel_push_keeps_spanless_updates_and_one_prefix_before_the_gap() {
    let actual = common::run("Channels", &["push:50:yes", "push:50:no"]);
    assert_eq!(
        actual,
        [
            "commit:0:push:7:50/4>52/4:hole=-:src=60:msg=-:upd=501.502;read:1:7|52/4|held:0|watch:0|excluded:false|token:1|reset:-",
            "commit:0:push:7:50/4>52/4:hole=-:src=60:msg=-:upd=501.502|52/4|held:0|watch:0|excluded:false|token:-|reset:-",
        ]
    );
}

#[test]
fn channel_ignores_mismatched_answers_and_continues_a_partial_difference() {
    let actual = common::run("Channels", &["guards:80"]);
    assert_eq!(
        actual,
        ["read:0:7;send:1:difference:7:80:100;commit:2:difference:7:80/5>83/5:hole=-:src=88:msg=20:upd=730;read:3:7;send:4:difference:7:83:100|83/5|held:0|watch:0|excluded:false|token:4|reset:-"]
    );
}

#[test]
fn busy_channel_holds_multiple_push_sources_while_another_channel_commits() {
    let actual = common::run("Channels", &["held:pending", "held:done"]);
    assert_eq!(
        actual,
        [
            "read:0:7;send:1:difference:7:50:100;commit:2:push:8:10/->11/-:hole=-:src=78:msg=-:upd=708|50/5|held:3|watch:0|excluded:false|token:1|reset:-",
            "read:0:7;send:1:difference:7:50:100;commit:2:push:8:10/->11/-:hole=-:src=78:msg=-:upd=708;commit:3:difference:7:50/5>52/5:hole=-:src=87:msg=-:upd=-;commit:4:push:7:52/5>54/5:hole=-:src=70.71:msg=-:upd=700.702.701|54/5|held:0|watch:0|excluded:false|token:-|reset:-",
        ]
    );
}

#[test]
fn account_reset_waits_for_remaining_channel_after_exclusion_and_rejection() {
    let actual = common::run("Channels", &["reset:applied", "reset:retry"]);
    assert_eq!(
        actual,
        [
            "read:0:7;read:1:8;send:2:dialog:7;send:3:dialog:8;commit:4:reset:8:->20/20:hole=11:src=99:msg=11:upd=-;settled;read:5:7|60/-|held:0|watch:0|excluded:false|token:5|reset:-",
            "read:0:7;read:1:8;send:2:dialog:7;send:3:dialog:8;commit:4:reset:8:->20/20:hole=11:src=99:msg=11:upd=-;read:5:8;read:6:7|60/-|held:0|watch:0|excluded:false|token:6|reset:8",
        ]
    );
}

#[test]
fn last_view_leaving_drops_view_retry_and_explicit_store_poll_survives() {
    let actual = common::run("Channels", &["views:main", "views:extension"]);
    assert_eq!(
        actual,
        [
            "timer:0:1000;read:1:7;send:2:difference:7:40:100;timer:3:200;read:4:7|42/-|held:0|watch:0|excluded:false|token:4|reset:-",
            "read:0:7|42/-|held:0|watch:0|excluded:false|token:0|reset:-",
        ]
    );
}

#[test]
fn channel_hints_respect_stored_pts_equality_and_reachability() {
    let actual = common::run(
        "Channels",
        &[
            "hint:60:60:yes",
            "hint:60:61:yes",
            "hint:60:61:no",
            "hint:60:none:yes",
        ],
    );
    assert_eq!(
        actual,
        [
            "-|60/-|held:0|watch:0|excluded:false|token:-|reset:-",
            "read:0:7|60/-|held:0|watch:0|excluded:false|token:0|reset:-",
            "-|60/-|held:0|watch:0|excluded:false|token:-|reset:-",
            "read:0:7|60/-|held:0|watch:0|excluded:false|token:0|reset:-",
        ]
    );
}

#[test]
fn too_long_difference_needs_dialog_pts_and_distinguishes_whole_history_holes() {
    let actual = common::run(
        "Channels",
        &[
            "tooLong:40:90:11",
            "tooLong:40:90:none",
            "tooLong:40:none:11",
        ],
    );
    assert_eq!(
        actual,
        [
            "read:0:7;send:1:difference:7:40:100;commit:2:tooLong:7:40/4>90/90:hole=11:src=89:msg=11:upd=-|90/90|held:0|watch:0|excluded:false|token:-|reset:-",
            "read:0:7;send:1:difference:7:40:100;commit:2:tooLong:7:40/4>90/90:hole=*:src=89:msg=-:upd=-|90/90|held:0|watch:0|excluded:false|token:-|reset:-",
            "read:0:7;send:1:difference:7:40:100;timer:2:200;send:3:difference:7:40:100|40/4|held:0|watch:0|excluded:false|token:3|reset:-",
        ]
    );
}

#[test]
fn channel_retry_reuses_original_request_and_backoff_caps_at_five_seconds() {
    let actual = common::run("Channels", &["retry:0", "retry:23", "retry:24"]);
    assert_eq!(
        actual,
        [
            "timer:1:200;send:2:difference:7:40:100;timer:3:400|40/-|held:0|watch:0|excluded:false|token:3|reset:-",
            "timer:1:4800;send:2:difference:7:40:100;timer:3:5000|40/-|held:0|watch:0|excluded:false|token:3|reset:-",
            "timer:1:5000;send:2:difference:7:40:100;timer:3:5000|40/-|held:0|watch:0|excluded:false|token:3|reset:-",
        ]
    );
}

#[test]
fn unknown_channel_state_fetches_from_one_without_committing_the_push() {
    let actual = common::run("Channels", &["unknown:yes", "unknown:no"]);
    assert_eq!(
        actual,
        [
            "read:0:7;send:1:difference:7:1:100;commit:2:difference:7:->5/-:hole=-:src=90:msg=-:upd=406|5/-|held:0|watch:0|excluded:false|token:-|reset:-",
            "-|-|held:0|watch:0|excluded:false|token:-|reset:-",
        ]
    );
}

#[test]
fn stale_partial_difference_skips_writes_and_uses_the_returned_view_timeout() {
    let actual = common::run("Channels", &["stale:50:7", "stale:49:none", "stale:50:0"]);
    assert_eq!(
        actual,
        [
            "timer:0:1000;read:1:7;send:2:difference:7:50:100;timer:3:7000|50/4|held:0|watch:1|excluded:false|token:-|reset:-",
            "timer:0:1000;read:1:7;send:2:difference:7:50:100;timer:3:30000|50/4|held:0|watch:1|excluded:false|token:-|reset:-",
            "timer:0:1000;read:1:7;send:2:difference:7:50:100;timer:3:0|50/4|held:0|watch:1|excluded:false|token:-|reset:-",
        ]
    );
}

#[test]
fn rejected_channel_write_keeps_its_original_guard_and_polls_from_the_new_read() {
    let actual = common::run("Channels", &["conflict:56", "conflict:none"]);
    assert_eq!(
        actual,
        [
            "read:0:7;send:1:difference:7:40:100;commit:2:difference:7:40/3>48/3:hole=-:src=92:msg=-:upd=-;read:3:7;send:4:difference:7:57:100|57/11|held:0|watch:0|excluded:false|token:4|reset:-",
            "read:0:7;send:1:difference:7:40:100;commit:2:difference:7:40/3>48/3:hole=-:src=92:msg=-:upd=-;read:3:7;send:4:difference:7:1:100|-|held:0|watch:0|excluded:false|token:4|reset:-",
        ]
    );
}

#[test]
fn queued_reset_settles_before_replaying_held_pushes_or_drops_them_without_dialog() {
    let actual = common::run("Channels", &["queuedReset:present", "queuedReset:absent"]);
    assert_eq!(
        actual,
        [
            "read:0:7;send:1:difference:7:50:100;commit:2:difference:7:50/4>51/4:hole=-:src=93:msg=-:upd=-;read:3:7;send:4:dialog:7;commit:5:reset:7:51/4>52/52:hole=*:src=98:msg=-:upd=-;settled;commit:6:push:7:52/52>53/52:hole=-:src=75:msg=-:upd=753|53/52|held:0|watch:0|excluded:false|token:-|reset:-",
            "read:0:7;send:1:difference:7:50:100;commit:2:difference:7:50/4>51/4:hole=-:src=93:msg=-:upd=-;read:3:7;send:4:dialog:7;settled|51/4|held:0|watch:0|excluded:true|token:-|reset:-",
        ]
    );
}

#[test]
fn view_timer_firing_while_busy_defers_poll_until_commit_unless_view_leaves() {
    let actual = common::run("Channels", &["deferredView:stay", "deferredView:leave"]);
    assert_eq!(
        actual,
        [
            "timer:0:1000;read:1:7;send:2:difference:7:50:100;commit:3:difference:7:50/->52/-:hole=-:src=94:msg=-:upd=-;read:4:7|52/-|held:0|watch:1|excluded:false|token:4|reset:-",
            "timer:0:1000;read:1:7;send:2:difference:7:50:100;commit:3:difference:7:50/->52/-:hole=-:src=94:msg=-:upd=-|52/-|held:0|watch:0|excluded:false|token:-|reset:-",
        ]
    );
}

#[test]
fn exclusion_drops_view_timer_and_equal_hint_push_resumes_polling() {
    let actual = common::run("Channels", &["excluded:stay", "excluded:push"]);
    assert_eq!(
        actual,
        [
            "timer:0:1000;read:1:7;send:2:difference:7:53:100;settled|53/-|held:0|watch:2|excluded:true|token:-|reset:-",
            "timer:0:1000;read:1:7;send:2:difference:7:53:100;settled;read:3:7|53/-|held:0|watch:2|excluded:false|token:3|reset:-",
        ]
    );
}
