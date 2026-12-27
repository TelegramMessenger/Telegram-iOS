mod common;

#[test]
fn account_world_reaches_sync_from_existing_and_fresh_stores() {
    let actual = common::run("World", &["account:11:150:3", "account:2:150:3"]);
    assert_eq!(
        actual,
        [
            "account seed=11 transitions=150 agreement=true monotone=true synced=true bounded=true requests=true channelActivity=false",
            "account seed=2 transitions=150 agreement=true monotone=true synced=true bounded=true requests=true channelActivity=false",
        ]
    );
}

#[test]
fn channels_world_exercises_channel_transitions_and_quiesces() {
    let actual = common::run("World", &["channels:1:150:3", "channels:8:150:3"]);
    assert_eq!(
        actual,
        [
            "channels seed=1 transitions=150 agreement=true monotone=true synced=true bounded=true requests=true channelActivity=true",
            "channels seed=8 transitions=150 agreement=true monotone=true synced=true bounded=true requests=true channelActivity=true",
        ]
    );
}

#[test]
fn priority_world_checks_timer_ownership_while_holding_work() {
    let actual = common::run("World", &["priority:4:200:3", "priority:11:200:3"]);
    assert_eq!(
        actual,
        [
            "priority seed=4 agreement=true sound=true timers=true synced=true held=true kept=true",
            "priority seed=11 agreement=true sound=true timers=true synced=true held=true kept=false",
        ]
    );
}

#[test]
fn one_world_preserves_invariants_across_the_integrated_write_path() {
    let actual = common::run("World", &["one:46:300:3", "one:54:300:3"]);
    assert_eq!(
        actual,
        [
            "one seed=46 invariants=true,true,true,true,true,true,true,true synced=true broken=0 ordinaryWrite=true freshWrite=false pastResetWrite=false",
            "one seed=54 invariants=true,true,true,true,true,true,true,true synced=true broken=0 ordinaryWrite=true freshWrite=false pastResetWrite=false",
        ]
    );
}

#[test]
fn one_world_fresh_login_reaches_the_first_launch_write() {
    let actual = common::run("World", &["oneFresh:1:300:3", "oneFresh:2:300:3"]);
    assert_eq!(
        actual,
        [
            "oneFresh seed=1 invariants=true,true,true,true,true,true,true,true synced=true broken=0 ordinaryWrite=true freshWrite=true pastResetWrite=false",
            "oneFresh seed=2 invariants=true,true,true,true,true,true,true,true synced=true broken=0 ordinaryWrite=true freshWrite=true pastResetWrite=false",
        ]
    );
}

#[test]
fn one_world_extension_can_overtake_an_in_flight_account_reset() {
    let actual = common::run("World", &["oneOvertake:3:300:3", "oneOvertake:83:300:3"]);
    assert_eq!(
        actual,
        [
            "oneOvertake seed=3 invariants=true,true,true,true,true,true,true,true synced=true broken=0 ordinaryWrite=true freshWrite=false pastResetWrite=true",
            "oneOvertake seed=83 invariants=true,true,true,true,true,true,true,true synced=true broken=0 ordinaryWrite=true freshWrite=false pastResetWrite=true",
        ]
    );
}

#[test]
fn one_world_can_quiesce_live_history_and_the_attached_domains() {
    let actual = common::run("World", &["oneHistory:1:600:3"]);
    assert_eq!(
        actual,
        ["oneHistory seed=1 invariants=true,true,true,true,true,true,true,true synced=true broken=0 ordinaryWrite=true freshWrite=false pastResetWrite=false domains=true history=true brokenHistory=0"]
    );
}
