mod common;

const MAIN: &str = "main:70:37:100:1000";
const EXT: &str = "ext:70:37:100:1000";
const LAUNCH: &str = "stored:1;launch;run;run";
const BOOT: &str = "[]|[+,+]|[hold,+,wake/-/100]|[chain,page/-,poll/0]";

fn check(config: &str, steps: &str, expected: &str) {
    let input = format!("{config};{steps}");
    let actual = common::run("HoldCalls", &[&input]);
    assert_eq!(actual[0], expected, "{steps}");
}

#[test]
fn before_launch_only_background_outbox_and_validation_bypass_start_queue() {
    check(MAIN,concat!("state;1:validate:4:-:2;2:add:locale:8:9:0;3:add:gifs:11:12:0;4:add:gifs:13:15:1;state;",
        "stored:1;run;launch;run;run;5:idle;run;state;6:validate:4:-:8;run"),
        concat!("false/true/true/-/true Q0.0 K0.0.0.0.0 Pfalse.0|[]|[]|[store]|[]|false/true/true/-/true Q0.1 K0.1.0.2.0 Pfalse.0|",
        "[+]|[out/0/11/12]|[+,+]|[hold,+,wake/-/100]|[chain,page/-,poll/0]|[+]|",
        "[idle,release/false,R/4.-,O/localization.8.9.false,O/savedGifs.13.15.true,done/false]|false/false/true/-/true Q0.0 K0.0.0.0.0 Pfalse.0|[+]|[validate/0/4.-]"));
}

#[test]
fn held_visible_refs_run_and_cancel_while_hidden_keys_release_by_kind_and_peer() {
    check(MAIN,&format!("{LAUNCH};{}",concat!(
        "1:ref:story:9:1:0;run;2:ref:message:5:2:0;run;3:ref:story:3:4:0;run;4:ref:story:9:7:1;run;",
        "5:ref:reply:8:3:0;run;6:ref:story:9:8:0;run;7:drop:story:9;run;8:ref:emoji:1:5:0;run;",
        "9:ref:topic:3:9:0;run;10:validate:2:-:8;11:validate:2:0:9;12:validate:2:7:10;state;13:timer:2;run;14:timer:0;run;state")),
        &format!("{BOOT}|{}",concat!(
        "[+]|[]|[+]|[]|[+]|[]|[+]|[ref/0/story.9/7]|[+]|[]|[+]|[]|[+]|[cancel/0]|[+]|[]|[+]|[]|[]|[]|[]|",
        "true/true/true/-/true Q0.0 K0.3.5.0.0 Pfalse.0|[+]|[]|[+]|",
        "[release/true,R/2.-,R/2.0,R/2.7,F/reply.8,F/message.5,F/story.3,F/topic.3,F/emoji.1,done/true]|false/false/true/-/true Q0.0 K0.0.0.0.0 Pfalse.0")));
}

#[test]
fn pending_reports_use_the_latest_page_and_return_only_its_channel_before_release() {
    check(MAIN,&format!("{LAUNCH};{}",concat!("1:pending:51;run;state;owed:20:31;run;2:pending:44;page:31:1:1;run;run;state;",
        "3:end;run;page:72:4:0;run;state")),
        &format!("{BOOT}|{}",concat!("[+]|[]|true/true/true/-/true Q0.0 K0.0.0.0.0 Pfalse.0|[+]|[]|[+]|[+]|[channel/1/31,+]|[]|",
        "true/true/true/-/true Q0.0 K1.0.0.0.0 Ptrue.1|[+]|[]|[+]|[chatListCurrent,release/false,channel/0/20,done/false]|false/false/true/-/true Q0.0 K0.0.0.0.0 Ptrue.0")));
}

#[test]
fn actual_account_idle_drains_waiting_installs_before_later_edits_pass_through() {
    check(MAIN,&format!("{LAUNCH};{}",concat!("at:400:200:100:wake;run;1:add:emoji:3:4:0;2:add:masks:5:6:1;3:add:stickers:8:8:0;4:remove:masks;run;state;",
        "5:inputs:0:40:7:1000:12;run;6:empty:1:1001:13:91;run;7:commit:2:0;run;8:ended:3:0;run;state;9:add:emoji:9:10:0;run")),
        &format!("{BOOT}|{}",concat!("[+,wake/-/-]|[release/true,done/true]|[]|[]|[]|[+]|[]|false/false/true/-/true Q0.0 K0.0.0.0.2 Pfalse.0|",
        "[+]|[send/1]|[+]|[commit/2]|[+]|[finish/3,end/3/false,page/1]|[+]|[idle,account/idle,O/installedEmoji.3.4.false,O/installedStickers.8.8.false]|",
        "false/false/false/-/true Q0.0 K0.0.0.0.0 Pfalse.0|[+]|[out/0/9/10]")));
}

#[test]
fn late_refresh_launch_and_foreground_deadline_follow_connected_time() {
    check(MAIN,&format!("{LAUNCH};{}",concat!("at:500:10:100:wake;run;enable;enable;foreground;run;at:800:40:199:wake;state;",
        "at:801:41:200:wake;state;run;state;1:start;run;at:830:50:210:foreground;run;2:idle;run;state;at:900:90:310:wake;run")),
        &format!("{BOOT}|{}",concat!("[+,wake/-/-]|[release/true,done/true]|[launch/false]|[]|[+,wake/-/200]|[]|[]|",
        "false/false/true/200/true Q0.0 K0.0.0.0.0 Pfalse.0|[+,wake/-/-]|false/false/true/-/true Q1.0 K0.0.0.0.0 Pfalse.0|[]|",
        "false/false/true/-/false Q0.0 K0.0.0.0.0 Pfalse.0|[+]|[hold,refresh/true,wake/-/300]|[+]|[]|[+]|",
        "[idle,release/false,refresh/false,done/false]|false/false/true/-/true Q0.0 K0.0.0.0.0 Pfalse.0|[+,wake/-/-]|[]")));
}

#[test]
fn extension_ignores_page_and_refresh_but_immediately_runs_background_validation() {
    check(EXT,"enable;launch;enable;foreground;page:55:4:0;state;run;1:validate:7:2:8;run;2:ref:message:5:9:0;run;3:add:locale:2:4:0;run;state",
        concat!("[]|[+]|[]|[]|[]|false/false/true/-/true Q1.0 K0.0.0.0.0 Pfalse.0|[poll/0]|[+]|[validate/0/7.2]|[+]|",
        "[ref/0/message.5/9]|[+]|[out/0/2/4]|false/false/true/-/true Q0.0 K0.0.0.0.0 Pfalse.0"));
}

#[test]
fn simultaneous_caps_queue_the_priority_timer_before_the_resume_snapshot() {
    check(MAIN,concat!("stored:1;enable;launch;run;run;foreground;run;1:validate:6:-:4;2:add:gifs:40:41:0;run;",
        "at:1000:100:100:wake;state;run;state;run;state"),
        concat!("[]|[]|[+,+,launch/true]|[hold,refresh/true,+,wake/-/100]|[chain,page/-,poll/0]|[+]|[]|[]|[+]|[out/0/40/41]|",
        "[+,+,wake/-/-]|true/true/true/-/true Q2.0 K0.1.0.0.0 Pfalse.0|",
        "[release/true,R/6.-,refresh/false,done/true,+]|false/false/true/-/true Q1.0 K0.0.0.0.0 Pfalse.0|",
        "[]|false/false/true/-/true Q0.0 K0.0.0.0.0 Pfalse.0"));
}
