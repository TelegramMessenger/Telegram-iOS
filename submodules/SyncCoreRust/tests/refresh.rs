mod common;

#[test]
fn refresh_defaults_hold_work_until_launch_and_define_distinct_rules() {
    let actual = common::run("Refresh", &[
        "defaults,state,due:archiveStats,hold:off,tick:0,inspect:archiveStats,state",
        "rule:appConfiguration,rule:attachMenuBots,rule:iconTopicEmoji,rule:transcriptionModels,rule:savedMusicIds",
    ]);
    assert_eq!(actual, [
        "defaults:50:4:30000|state:0:1:0:0:0:0|-|-|-|entry:archiveStats:1:-:0:-:0|state:0:0:0:0:0:1",
        "rule:appConfiguration:3600000:0:1|rule:attachMenuBots:7200000:1:0|rule:iconTopicEmoji:-:0:1|rule:transcriptionModels:-:0:0|rule:savedMusicIds:1800000:0:0",
    ]);
}

#[test]
fn refresh_expired_request_retains_its_identity_and_pending_trigger() {
    let actual = common::run("Refresh", &[
        "launch:open,tick:0,due:appConfiguration,tick:0,state,inspect:appConfiguration,answer:0:725,state,inspect:appConfiguration,tick:5,tick:1,state,inspect:appConfiguration",
    ]);
    assert_eq!(actual, [concat!(
        "send:0:appConfiguration:1+timer:0:30000+send:1:termsOfService:0+timer:1:30000+send:2:appUpdate:0+timer:2:30000+send:3:promoData:0+timer:3:30000|",
        "send:4:contactBirthdays:0+timer:4:30000|-|-|state:1:0:5:5:4:46|entry:appConfiguration:1:0:0:-:1|",
        "timer:5:725|state:1:0:6:4:4:46|entry:appConfiguration:1:-:0:5:0|-|",
        "send:6:appConfiguration:1+timer:6:30000|state:1:0:7:5:4:45|entry:appConfiguration:0:6:0:-:0",
    )]);
}

#[test]
fn refresh_hold_defers_releasing_slots_and_ignores_stale_callbacks() {
    let actual = common::run("Refresh", &[
        "launch:held,hold:off,hold:on,tick:2,answer:3:default,tick:3,fail:99,answer:99:default,state,hold:off,state,inspect:appUpdate",
    ]);
    assert_eq!(actual, [concat!(
        "-|send:0:appConfiguration:1+timer:0:30000+send:1:termsOfService:0+timer:1:30000+send:2:appUpdate:0+timer:2:30000+send:3:promoData:0+timer:3:30000|",
        "-|-|timer:4:600000|-|-|-|state:1:1:5:3:2:46|send:5:contactBirthdays:0+timer:5:30000+send:6:globalNotificationSettings:0+timer:6:30000|",
        "state:1:0:7:5:4:44|entry:appUpdate:0:2:0:-:1",
    )]);
}

#[test]
fn refresh_failures_back_off_and_success_resets_the_failure_count() {
    let actual = common::run("Refresh", &[
        "launch:open,tick:0,fail:0,tick:0,inspect:appConfiguration,tick:5,hold:on,tick:2,state,hold:off,fail:6,tick:7,answer:1:0,inspect:appConfiguration,answer:10:default,inspect:appConfiguration,state",
    ]);
    assert_eq!(actual, [concat!(
        "send:0:appConfiguration:1+timer:0:30000+send:1:termsOfService:0+timer:1:30000+send:2:appUpdate:0+timer:2:30000+send:3:promoData:0+timer:3:30000|",
        "send:4:contactBirthdays:0+timer:4:30000|timer:5:200|-|entry:appConfiguration:0:-:1:5:0|-|-|-|state:1:1:6:4:3:46|",
        "send:6:appConfiguration:1+timer:6:30000|timer:7:400+send:8:globalNotificationSettings:0+timer:8:30000|-|",
        "timer:9:0+send:10:appConfiguration:1+timer:10:30000|entry:appConfiguration:0:10:2:-:0|",
        "timer:11:3600000+send:12:archiveStats:0+timer:12:30000|entry:appConfiguration:0:-:0:11:0|state:1:0:13:5:4:43",
    )]);
}

#[test]
fn refresh_session_reset_marks_only_push_entries_and_preserves_other_timers() {
    let actual = common::run("Refresh", &[
        "quiet,state,hold:on,reset,state,inspect:appConfiguration,hold:off,state,answer:92:default,state,inspect:recentReactions",
    ]);
    assert_eq!(actual, [concat!(
        "quiet|state:1:0:91:0:0:0|-|-|state:1:1:91:0:0:8|entry:appConfiguration:0:-:0:4:0|",
        "send:91:attachMenuBots:0+timer:91:30000+send:92:recentReactions:1+timer:92:30000+send:93:recentStatusEmoji:1+timer:93:30000+send:94:notificationSounds:1+timer:94:30000|",
        "state:1:0:95:4:4:4|timer:95:10800000+send:96:emojiGame:0+timer:96:30000|state:1:0:97:4:4:3|entry:recentReactions:0:-:0:95:0",
    )]);
}
