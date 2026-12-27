mod common;

const EXT: &str = "ext:50:20:900:250:800:10:5";
const MAIN: &str = "main:50:20:900:250:800:10:5";

fn check(cases: &[(&str, &str, &str)]) {
    let scripts: Vec<_> = cases
        .iter()
        .map(|(config, input, _)| format!("{config};{input}"))
        .collect();
    let args: Vec<_> = scripts.iter().map(String::as_str).collect();
    let observed = common::run("ListCalls", &args);
    for ((_, script, expected), actual) in cases.iter().zip(observed) {
        assert_eq!(actual, *expected, "{script}");
    }
}

#[test]
fn startup_filters_each_folder_and_index_but_retains_withdrawals_and_late_answers() {
    let posted = "a:want:0.7.9.5;b:want:1.7.9.5;c:want:1.7.9.6;d:drop:0.7.9.5;e:page:8:old;queue";
    check(&[
        (MAIN, &format!("{posted};holes:0;queue;holes:1:1.7.9.5;queue;run;run;run;list"),
         "[store]|[]|[]|[]|[]|0/5/0/0|[]|0/5/0/0|[more]|0/3/0/0|[send:0:1.7.9.5,more]|[more]|[]|1[1.7.9.5][r0:1.7.9.5:0][]"),
        (MAIN, &format!("{posted};holes:1;queue;run;run;list"),
         "[store]|[]|[]|[]|[]|0/5/0/0|[more]|0/2/0/0|[more]|[]|0[][-][]"),
        (MAIN, &format!("{posted};stored:1;run;run;run;run;run;list"),
         "[store]|[]|[]|[]|[]|0/5/0/0|[more]|[send:0:0.7.9.5,more]|[more]|[more]|[cancel:0,send:1:1.7.9.6,more]|[]|2[1.7.9.6,1.7.9.5][r1:1.7.9.6:0][]"),
    ]);
}

#[test]
fn live_folder_updates_overtake_kept_wants_without_changing_an_active_request() {
    check(&[(MAIN,
        "a:want:0.50.1.3;b:want:1.70.2.5;stored:1;c:want:0.10.3.4;queue;run;run;run;list;d:drop:0.10.3.4;run;list",
        concat!("[store]|[]|[more]|[more]|1/2/0/0|[send:0:0.10.3.4,more]|[more]|[]|",
          "1[1.70.2.5,0.50.1.3,0.10.3.4][r0:0.10.3.4:0][]|[more]|[cancel:0,send:1:1.70.2.5]|",
          "2[1.70.2.5,0.50.1.3][r1:1.70.2.5:0][]"))]);
}

const RETRY: &str = "a:want:0.8.2.3;run;b:fail:0;run";
const BACKOFF: &str = "[more]|[send:0:0.8.2.3]|[more]|[wake:210:-]";

#[test]
fn raw_retry_and_cancel_effects_keep_their_tokens_when_a_wake_is_consumed() {
    let hole = "{ folder := 0, index := { timestamp := 8, messageId := 2, peer := 3 } }";
    let expected = format!(concat!(
        "[more]|[send:0:0.8.2.3]|[more]|SyncCore.Sync.Input.chatList (SyncCore.ChatList.Input.answered {{ n := 0 }} (SyncCore.ChatList.Answer.stale))|",
        "#[SyncCore.Sync.Effect.chatList (SyncCore.ChatList.Effect.startTimer {{ n := 1 }} 200)]|[wake:210:-]|[more,wake:-:-]|",
        "some (SyncCore.One.Head.fired (SyncCore.One.Domain.chatList) {{ n := 1 }})|SyncCore.Sync.Input.chatList (SyncCore.ChatList.Input.timerFired {{ n := 1 }})|",
        "[send:2:0.8.2.3]|[more]|SyncCore.ChatList.Input.unwanted {0}|SyncCore.Sync.Input.chatList (SyncCore.ChatList.Input.unwanted {0})|",
        "#[SyncCore.Sync.Effect.chatList (SyncCore.ChatList.Effect.cancel {{ n := 2 }})]|[cancel:2]|none|3[][-][]"),hole);
    check(&[(EXT,concat!("a:want:0.8.2.3;run;b:stale:0;envelope;preview;run;clock:900:210:5;wake;head;envelope;run;",
        "c:drop:0.8.2.3;next;envelope;preview;run;head;list"),&expected)]);
}

#[test]
fn withdrawal_at_deadline_runs_before_the_timer_but_a_later_one_cancels_the_retry() {
    let at = format!("{RETRY};clock:900:210:5;c:drop:0.8.2.3;queue;run;list;run;list");
    let after = format!("{RETRY};clock:900:210:5;wake;c:drop:0.8.2.3;queue;run;list;run;list");
    check(&[
        (EXT,&at,&format!("{BACKOFF}|[more,more,wake:-:-]|2/0/0/0|[more]|2[][-][0.8.2.3:1:1]|[]|2[][-][]")),
        (EXT,&after,&format!("{BACKOFF}|[more,wake:-:-]|[more]|2/0/0/0|[send:2:0.8.2.3,more]|3[0.8.2.3][r2:0.8.2.3:1][0.8.2.3:-:1]|[cancel:2]|3[][-][]")),
    ]);
}

#[test]
fn retry_uses_uptime_despite_foreground_wall_clock_jumps_and_connected_time() {
    let input = format!("{RETRY};clock:90000:209:9999;foreground;clock:0:0:0;wake;queue;clock:1:210:1;wake;queue;run;c:wait:2:500;run;queue;list");
    check(&[(EXT,&input,&format!("{BACKOFF}|[]|[]|0/0/0/1|[more,wake:-:-]|1/0/0/0|[send:2:0.8.2.3]|[more]|[wake:610:-]|0/0/0/1|4[0.8.2.3][-][0.8.2.3:3:2]"))]);
}

#[test]
fn simultaneous_expirations_follow_timer_creation_order_before_folder_rank() {
    let script = format!("{RETRY};c:want:1.99.8.1;run;d:deny:2:403:DENIED;run;queue;clock:1000:210:10;wake;queue;next;run;next;run;list;e:drop:0.8.2.3;run;list");
    check(&[(EXT,&script,&format!(concat!(
        "{}|[more]|[send:2:1.99.8.1]|[more]|[]|0/0/0/2|[more,more,wake:-:-]|2/0/0/0|",
        "SyncCore.ChatList.Input.timerFired {{ n := 1 }}|[send:4:0.8.2.3,more]|SyncCore.ChatList.Input.timerFired {{ n := 3 }}|[]|",
        "5[1.99.8.1,0.8.2.3][r4:0.8.2.3:1][1.99.8.1:-:1,0.8.2.3:-:1]|",
        "[more]|[cancel:4,send:5:1.99.8.1]|6[1.99.8.1][r5:1.99.8.1:1][1.99.8.1:-:1]"),BACKOFF))]);
}

#[test]
fn due_retry_at_run_joins_behind_the_taken_answer_and_waits_for_its_guard() {
    let script = format!("{RETRY};c:want:1.5.2.3;run;d:page:2:new;clock:1:210:1;run;run;list;write:e:gone:3;run;list");
    check(&[(EXT,&script,&format!(concat!(
        "{}|[more]|[send:2:1.5.2.3]|[more]|[more,commit:3:1.5.2.3:some \"new\",more,wake:-:-]|[]|",
        "4[1.5.2.3,0.8.2.3][c3:1.5.2.3][0.8.2.3:-:1]|[more]|[send:4:0.8.2.3]|5[0.8.2.3][r4:0.8.2.3:1][0.8.2.3:-:1]"),BACKOFF))]);
}

#[test]
fn channel_updates_precede_paced_commit_but_new_wants_and_drops_run_first() {
    check(&[(EXT,concat!(
        "a:want:1.6.1.9;run;b:page:0:archive;run;c:want:0.6.1.9;run;write:d:done:1:9.2.-.1.4.x:10.8.-.1.8.y;",
        "e:drop:0.6.1.9;f:want:0.6.1.10;queue;run;run;run;run;list;run;list"),
        concat!("[more]|[send:0:1.6.1.9]|[more]|[commit:1:1.6.1.9:some \"archive\"]|[more]|[]|[more]|[more]|[more]|",
        "2/0/3/0|[more]|[more]|[read:0:9,more]|[more]|2[0.6.1.10,1.6.1.9][c1:1.6.1.9][]|",
        "[send:2:0.6.1.10]|3[0.6.1.10][r2:0.6.1.10:0][]"))]);
}

#[test]
fn distinct_deadlines_change_the_wake_only_when_the_earliest_retry_moves() {
    let script = format!("{RETRY};clock:800:60:5;c:want:1.8.2.3;run;d:stale:2;run;clock:850:210:5;wake;run;e:fail:4;run;clock:851:260:5;wake;run;list");
    check(&[(EXT,&script,&format!(concat!(
        "{}|[more]|[send:2:1.8.2.3]|[more]|[]|[more,wake:260:-]|[send:4:0.8.2.3]|[more]|[]|",
        "[more,wake:610:-]|[send:6:1.8.2.3]|7[1.8.2.3,0.8.2.3][r6:1.8.2.3:1][0.8.2.3:5:2,1.8.2.3:-:1]"),BACKOFF))]);
}

#[test]
fn forked_commit_and_cancellation_keep_the_original_folder_snapshot_intact() {
    check(&[(EXT,
        concat!("a:want:0.8.2.3;run;b:want:1.8.2.3;run;save;c:drop:0.8.2.3;run;d:page:0:late;run;list;restore;",
                "e:same:0;run;f:drop:0.8.2.3;run;g:done:0;run;h:gone:1;run;list;restore;list"),
        concat!("[more]|[send:0:0.8.2.3]|[more]|[]|[more]|[cancel:0,send:1:1.8.2.3]|[more]|[]|2[1.8.2.3][r1:1.8.2.3:0][]|",
         "[more]|[commit:1:0.8.2.3:none]|[more]|[]|[more]|[]|[more]|[send:2:1.8.2.3]|3[1.8.2.3][r2:1.8.2.3:0][]|",
         "1[1.8.2.3,0.8.2.3][r0:0.8.2.3:0][]"))]);
}

#[test]
fn boundary_envelopes_and_machine_effects_retain_folder_and_opaque_payload() {
    let hole = "{ folder := 1, index := { timestamp := 18446744073709551616, messageId := 7, peer := 0 } }";
    let expected = format!(concat!(
        "[more]|SyncCore.ChatList.Input.wanted {0}|SyncCore.Sync.Input.chatList (SyncCore.ChatList.Input.wanted {0})|",
        "#[SyncCore.Sync.Effect.chatList (SyncCore.ChatList.Effect.send {{ n := 0 }} {0})]|[send:0:1.18446744073709551616.7.0]|",
        "[more]|SyncCore.ChatList.Input.answered {{ n := 0 }} (SyncCore.ChatList.Answer.page \"0042\")|",
        "#[SyncCore.Sync.Effect.chatList (SyncCore.ChatList.Effect.commit {{ n := 1 }} {{ hole := {0}, content := some \"0042\" }})]|",
        "[commit:1:1.18446744073709551616.7.0:some \"0042\"]|[more]|SyncCore.ChatList.Input.committed {{ n := 1 }} (SyncCore.ChatList.CommitResult.holeGone)|[]"),hole);
    check(&[(EXT,"a:want:1.18446744073709551616.7.0;next;envelope;preview;run;b:page:0:0042;next;preview;run;c:gone:1;next;run",&expected)]);
}
