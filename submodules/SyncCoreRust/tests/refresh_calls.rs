mod common;

const OPEN: &str = concat!(
    "[S0:appConfiguration:true,T0:30000,S1:termsOfService:false,T1:30000,",
    "S2:appUpdate:false,T2:30000,S3:promoData:false,T3:30000]"
);
const SENDS: &str =
    "S0:appConfiguration:true,S1:termsOfService:false,S2:appUpdate:false,S3:promoData:false";
const BOOT: &str = concat!(
    "[]|[]|[more,more,launch:true]|[hold:SyncCore.Priority.Class.background,held:true,more,wake:-:110]|",
    "[chain,page:-,poll:0]|[more]|[]"
);
const CURRENT: &str = "SyncCore.Priority.Status.chatListCurrent,release:SyncCore.Priority.Class.background:false,held:false,released:false";

fn check(cases: &[(String, String)]) {
    let inputs: Vec<_> = cases.iter().map(|(s, _)| s.as_str()).collect();
    for ((input, expected), actual) in cases.iter().zip(common::run("RefreshCalls", &inputs)) {
        assert_eq!(&actual, expected, "{input}");
    }
}

fn main_launch() -> String {
    let mut script = String::from("main:80:40:100:10");
    for action in [
        "stored:1",
        "enable",
        "start",
        "run",
        "run",
        "post:0:launch:1",
        "run",
    ] {
        script.push_str(&format!(";100:40:10:{action}"));
    }
    script
}

#[test]
fn only_a_current_page_releases_the_held_refresh_batch() {
    let start = main_launch();
    check(&[
        (format!("{start};100:40:10:page:1:11.9:12.15;100:40:10:run;100:40:10:end:0;pageState;100:40:10:end:1;100:40:10:run;pageState;state;100:40:10:page:0:12.12;100:40:10:run;pageState;100:40:10:post:3:hold:0;100:40:10:run;state;deadlines"),
        format!("{BOOT}|[more]|[]|[]|false/true/true/12.11/1|[more]|[]|true/true/true/12.11/1|true/true/0/0/0|[more]|[{CURRENT}]|true/false/false/12/1|[more]|[{SENDS}]|true/false/4/4/4|-/110")),
        (format!("{start};100:40:10:end:1;100:40:10:run;pageState;100:40:10:page:0;100:40:10:run;pageState;state"),
         format!("{BOOT}|[more]|[]|true/false/true//1|[more]|[{CURRENT}]|true/false/false//1|true/true/0/0/0")),
    ]);
}

#[test]
fn a_page_commit_already_at_the_head_wins_the_cap_deadline_race() {
    let start = format!("{};100:40:10:page:0:4.1;100:40:10:run", main_launch());
    let fired = "some (SyncCore.One.Head.fired (SyncCore.One.Domain.priority) { n := 0 })";
    check(&[
        (format!("{start};100:40:10:end:1;200:140:110:run;head;200:140:110:run;200:140:110:post:2:hold:0;200:140:110:run;head"),
         format!("{BOOT}|[more]|[]|[more]|[more,{CURRENT},more,wake:-:-]|{fired}|[]|[more]|[{SENDS},wake:-:410]|none")),
        (format!("{start};200:140:110:wake;head;200:140:110:end:1;200:140:110:run;200:140:110:run;pageState"),
         format!("{BOOT}|[more]|[]|[more,wake:-:-]|{fired}|[more]|[release:SyncCore.Priority.Class.background:true,held:false,released:true,more]|[SyncCore.Priority.Status.chatListCurrent]|true/false/false/4/1")),
    ]);
}

#[test]
fn simultaneous_period_and_retry_fire_in_creation_order_before_connected_leases() {
    let script = concat!(
        "ext:80:40:100:10;100:40:10:post:0:launch:0;100:40:10:run;",
        "100:40:10:post:2:answer:0:250;100:40:10:run;100:40:10:post:3:fail:1;100:40:10:run;",
        "102:42:10:wake;head;102:42:10:run;head;102:42:10:run;entry:appConfiguration;entry:termsOfService;",
        "103:43:310:wake;head;103:43:310:run;head;103:43:310:run;head;103:43:310:run;state;tokens:0:1:2:8"
    );
    let fired =
        |n| format!("some (SyncCore.One.Head.fired (SyncCore.One.Domain.refresh) {{ n := {n} }})");
    let expected = [
        format!("[more]|[{SENDS},wake:-:310]|[more]|[S5:contactBirthdays:false,wake:42:310]|[more]|[S7:globalNotificationSettings:false]"),
        format!("[more,more,wake:-:310]|{}|[more]|{}|[]|true/-/false/0/-|true/-/false/1/-",fired(4),fired(6)),
        format!("[more,more,more,more,more,more,wake:-:-]|{}|[more]|{}|[more]|{}",fired(0),fired(1),fired(2)),
        "[S8:appConfiguration:true,more,wake:-:610]|true/false/9/4/5|-/-/-,-/-/-,appUpdate/-/-,appConfiguration/appConfiguration/-".into(),
    ].join("|");
    check(&[(script.into(), expected)]);
}

#[test]
fn identical_host_timers_can_belong_to_different_entries_after_replay() {
    let script = concat!(
        "host;launch:0;save;answer:0:500;tokens:4:5;restore:0;answer:1:500;tokens:4:5;",
        "compare:8:11;compare:9:12;compare:10:13;restore:0;fail:1;compare:8:14;compare:9:15;compare:14:15"
    );
    let branch = "[T4:500,S5:contactBirthdays:false,T5:30000]";
    let expected = format!("{OPEN}|0|{branch}|-/-/appConfiguration,contactBirthdays/contactBirthdays/-|4|{branch}|-/-/termsOfService,contactBirthdays/contactBirthdays/-|true|true|true|4|[T4:200,S5:contactBirthdays:false,T5:30000]|false|true|false");
    check(&[(script.into(), expected)]);
}

#[test]
fn a_lease_and_an_executor_schedule_can_emit_the_same_timer_but_match_different_callbacks() {
    let script = concat!(
        "host;launch:0;save;answer:0:30000;tokens:4;tick:4;entry:appConfiguration;",
        "restore:0;tick:0;tokens:4;compare:8:12;tick:4;tokens:4;entry:contactBirthdays;state"
    );
    check(&[(script.into(),format!("{OPEN}|0|[T4:30000,S5:contactBirthdays:false,T5:30000]|-/-/appConfiguration|[]|true/-/false/0/-|4|[S4:contactBirthdays:false,T4:30000]|contactBirthdays/contactBirthdays/-|true|[S5:globalNotificationSettings:false,T5:30000]|contactBirthdays/-/-|false/4/true/0/-|true/false/6/4/6"))]);
}

#[test]
fn held_callbacks_reject_timer_tokens_as_answers_and_request_tokens_as_retries() {
    let script = concat!(
        "host;launch:0;hold:1;answer:2:0;fail:1;tokens:0:1:2:3:4:5;",
        "answer:4:50;fail:5;tick:2;answer:1:-;tick:4;tick:4;tick:5;tick:5;",
        "entry:appUpdate;entry:termsOfService;tokens:4:5;hold:0;tokens:6:7;state"
    );
    check(&[(script.into(), format!("{OPEN}|[]|[T4:0]|[T5:200]|appConfiguration/appConfiguration/-,-/-/-,-/-/-,promoData/promoData/-,-/-/appUpdate,-/-/termsOfService|[]|[]|[]|[]|[]|[]|[]|[]|true/-/false/0/-|true/-/false/1/-|-/-/-,-/-/-|[S6:termsOfService:false,T6:30000,S7:appUpdate:false,T7:30000]|termsOfService/termsOfService/-,appUpdate/appUpdate/-|true/false/8/4/4"))]);
}

#[test]
fn page_release_clears_the_resume_hold_without_expiring_a_same_numbered_refresh_lease() {
    let script = [
        main_launch(),
        "120:60:30:foreground;120:60:30:run;120:60:30:page:0:55.3;120:60:30:run".into(),
        "120:60:30:end:1;120:60:30:run;120:60:30:post:8:hold:0;120:60:30:run".into(),
        "220:160:130:wake;head;220:160:130:run;head;state;tokens:0;deadlines".into(),
    ]
    .join(";");
    let expected = format!(
        "{BOOT}|[more]|[]|[more]|[]|[more]|[{CURRENT}]|[more]|[{SENDS}]|[more,wake:-:330]|\
         some (SyncCore.One.Head.fired (SyncCore.One.Domain.priority) {{ n := 0 }})|[]|none|\
         true/false/4/4/4|appConfiguration/appConfiguration/-|-/330"
    );
    check(&[(script, expected)]);
}

#[test]
fn reset_and_explicit_trigger_during_a_hold_do_not_reassign_expired_requests() {
    let script = concat!(
        "host;launch:0;hold:1;tick:0;tick:1;reset;due:termsOfService;due:appConfiguration;",
        "tokens:0:1;entry:appConfiguration;entry:termsOfService;hold:0;state;",
        "answer:1:77;fail:0;tokens:0:1:6:7;entry:appConfiguration;entry:termsOfService;",
        "tick:3;tick:2;tokens:8:9;state"
    );
    let expected = format!(
        "{OPEN}|[]|[]|[]|[]|[]|[]|appConfiguration/-/-,termsOfService/-/-|true/0/true/0/-|true/1/true/0/-|\
         [S4:contactBirthdays:false,T4:30000,S5:globalNotificationSettings:false,T5:30000]|true/false/6/4/6|\
         [T6:77]|[T7:200]|-/-/-,-/-/-,-/-/termsOfService,-/-/appConfiguration|true/-/false/1/7|true/-/false/0/6|\
         [S8:appConfiguration:true,T8:30000]|[S9:termsOfService:false,T9:30000]|\
         appConfiguration/appConfiguration/-,termsOfService/termsOfService/-|true/false/10/4/6"
    );
    check(&[(script.into(), expected)]);
}
