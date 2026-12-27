mod common;

#[test]
fn counter_host_starts_empty_and_ignores_foreign_tokens() {
    let actual = common::run(
        "CounterHost",
        &["-", "fire:9 done:8 more:7 fail:6 stats:1:0"],
    );
    assert_eq!(
        actual,
        [
            "#next:0,running:0,queued:0,ended:-",
            "-|-|-|-|-#next:0,running:0,queued:0,ended:-",
        ]
    );
}

#[test]
fn counter_host_confirmation_uses_current_arrivals_and_ignores_stale_timers() {
    let actual = common::run(
        "CounterHost",
        &[
            "v:1 v:1,2 fire:0 v:2 fire:1 fire:2 done:3",
            "v:1 v:- fire:0 fire:1 v:2 fire:2",
        ],
    );
    assert_eq!(actual, [
        "timer0:300+timer1:1000|timer2:300|-|-|send3:confirm:2|-|-#next:4,running:1,queued:0,ended:-",
        "timer0:300+timer1:1000|-|-|-|timer2:300+timer3:1000|send4:confirm:2#next:5,running:1,queued:0,ended:-",
    ]);
}

#[test]
fn counter_host_groups_forum_topics_before_chat_confirmation() {
    let actual = common::run("CounterHost", &["v:5,8.2,8.3,9.4 fire:0"]);
    assert_eq!(actual, [
        "timer0:300+timer1:1000|send2:confirm:8.2,8.3+send3:confirm:9.4+send4:confirm:5#next:5,running:3,queued:0,ended:-",
    ]);
}

#[test]
fn counter_host_rejection_advances_the_token_and_ends_visible_keys() {
    let actual = common::run(
        "CounterHost",
        &[
            "v:9 fire:0 reject:2:403:denied fail:3 done:2 done:3 stats:9:0",
            "v:9 fire:0 reject:2:403:denied fail:3 done:2 done:3 stats:9:0 v:- v:9 fire:4",
        ],
    );
    assert_eq!(actual, [
        "timer0:300+timer1:1000|send2:confirm:9|commit3:rejected:confirm:9:403:denied|-|-|-|-#next:4,running:0,queued:0,ended:9",
        concat!("timer0:300+timer1:1000|send2:confirm:9|commit3:rejected:confirm:9:403:denied|-|-|-|-|-|",
            "timer4:300+timer5:1000|send6:confirm:9#next:7,running:1,queued:0,ended:-"),
    ]);
}

#[test]
fn counter_host_backoff_releases_a_slot_and_timer_readiness_survives_capacity() {
    let actual = common::run("CounterHost", &[
        "jump:1:1:10 jump:2:1:10 jump:3:1:10 jump:4:1:10 fail:0 fire:3 fire:4 reject:1:400:invalid done:5",
    ]);
    assert_eq!(actual, [concat!(
        "send0:fill:1:1:10|send1:fill:2:1:10|send2:fill:3:1:10|-|timer3:200+send4:fill:4:1:10|-|-|",
        "commit5:rejected:fill:2:1:10:400:invalid|send6:fill:1:1:10#next:7,running:3,queued:0,ended:-",
    )]);
}

#[test]
fn counter_host_starts_newer_read_all_after_rejected_commit() {
    let actual = common::run(
        "CounterHost",
        &["read:6:7 read:6:8 read:6:8 reject:0:404:bad done:1"],
    );
    assert_eq!(actual, [
        "send0:read:6:7|-|-|commit1:rejected:read:6:7:404:bad|send2:read:6:8#next:3,running:1,queued:0,ended:-",
    ]);
}
