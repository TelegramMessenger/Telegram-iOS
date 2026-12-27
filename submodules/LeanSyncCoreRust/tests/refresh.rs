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

#[test]
fn refresh_success_replaces_an_earlier_period_timer() {
    let actual = common::run("Refresh", &[
        "quiet,inspect:appConfiguration,due:appConfiguration,answer:91:70,inspect:appConfiguration,tick:4,state,tick:92,inspect:appConfiguration,answer:93:default,inspect:appConfiguration",
    ]);
    assert_eq!(actual, [concat!(
        "quiet|entry:appConfiguration:0:-:0:4:0|send:91:appConfiguration:1+timer:91:30000|timer:92:70|",
        "entry:appConfiguration:0:-:0:92:0|-|state:1:0:93:0:0:0|send:93:appConfiguration:1+timer:93:30000|",
        "entry:appConfiguration:0:93:0:-:0|timer:94:3600000|entry:appConfiguration:0:-:0:94:0",
    )]);
}

#[test]
fn refresh_distinguishes_a_period_timer_from_the_lease_of_the_same_entry() {
    let actual = common::run("Refresh", &[
        "quiet,due:appConfiguration,tick:4,tick:4,inspect:appConfiguration,tick:91,inspect:appConfiguration,answer:91:default,inspect:appConfiguration,answer:91:default,state",
    ]);
    assert_eq!(actual, [concat!(
        "quiet|send:91:appConfiguration:1+timer:91:30000|-|-|entry:appConfiguration:1:91:0:-:0|-|",
        "entry:appConfiguration:1:91:0:-:1|timer:92:3600000+send:93:appConfiguration:1+timer:93:30000|",
        "entry:appConfiguration:0:93:0:92:0|-|state:1:0:94:1:1:0",
    )]);
}

#[test]
fn refresh_trigger_only_entry_can_take_an_explicit_zero_schedule() {
    let actual = common::run("Refresh", &[
        "quiet,due:transcriptionModels,due:transcriptionModels,inspect:transcriptionModels,answer:91:default,inspect:transcriptionModels,answer:92:0,inspect:transcriptionModels,tick:92,tick:93,answer:94:default,state",
    ]);
    assert_eq!(actual, [concat!(
        "quiet|send:91:transcriptionModels:0+timer:91:30000|-|entry:transcriptionModels:1:91:0:-:0|",
        "send:92:transcriptionModels:0+timer:92:30000|entry:transcriptionModels:0:92:0:-:0|timer:93:0|",
        "entry:transcriptionModels:0:-:0:93:0|-|send:94:transcriptionModels:0+timer:94:30000|-|state:1:0:95:0:0:0",
    )]);
}

#[test]
fn refresh_all_leases_can_expire_without_losing_requests_or_duplicate_sends() {
    let actual = common::run("Refresh", &[
        "launch:open,expire:50,state,inspect:recentInlineBots,due:recentInlineBots,inspect:recentInlineBots,answer:49:default,inspect:recentInlineBots,answer:0:default,state,tick:49,answer:50:default,state",
    ]);
    assert_eq!(actual, [concat!(
        "send:0:appConfiguration:1+timer:0:30000+send:1:termsOfService:0+timer:1:30000+send:2:appUpdate:0+timer:2:30000+send:3:promoData:0+timer:3:30000|",
        "leases:50:0:50|state:1:0:50:50:0:0|entry:recentInlineBots:0:49:0:-:1|-|entry:recentInlineBots:1:49:0:-:1|",
        "send:50:recentInlineBots:0+timer:50:30000|entry:recentInlineBots:0:50:0:-:0|timer:51:3600000|state:1:0:52:49:1:0|-|-|",
        "state:1:0:52:48:0:0",
    )]);
}

#[test]
fn refresh_backoff_saturates_and_an_answer_clears_the_failure_history() {
    let actual = common::run("Refresh", &[
        "quiet,due:transcriptionModels,backoff:transcriptionModels:26,inspect:transcriptionModels,tick:142,answer:143:default,inspect:transcriptionModels,due:transcriptionModels,fail:144,inspect:transcriptionModels",
    ]);
    assert_eq!(actual, [concat!(
        "quiet|send:91:transcriptionModels:0+timer:91:30000|",
        "backoff:200:400:600:800:1000:1200:1400:1600:1800:2000:2200:2400:2600:2800:3000:3200:3400:3600:3800:4000:4200:4400:4600:4800:5000:5000|",
        "entry:transcriptionModels:0:-:26:142:0|send:143:transcriptionModels:0+timer:143:30000|-|entry:transcriptionModels:0:-:0:-:0|",
        "send:144:transcriptionModels:0+timer:144:30000|timer:145:200|entry:transcriptionModels:0:-:1:145:0",
    )]);
}
