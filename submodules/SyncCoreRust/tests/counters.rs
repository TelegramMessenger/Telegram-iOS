mod common;

#[test]
fn counter_confirmation_batches_limit_peers_instead_of_keys() {
    let actual = common::run(
        "Counters",
        &["batch 99", "batch 100", "batch 101", "batch 301"],
    );
    assert_eq!(
        actual,
        [
            "send0:198:1-99|queued:0",
            "send0:200:1-100|queued:0",
            "send0:200:1-100|send1:2:101-101|queued:0",
            "send0:200:1-100|send1:200:101-200|send2:200:201-300|queued:2",
        ]
    );
}

#[test]
fn counter_work_uses_fill_read_all_topic_then_chat_priority() {
    let actual = common::run(
        "Counters",
        &[concat!(
            "flow jump:1:1:10 jump:2:2:20 jump:3:3:30 read:4:5 v:5,6/7/r,6/8/p fire:3 jump:8:8:88 ",
            "ans:0:90 done:0 ans:5:91 done:5 ans:1:91 done:7 ans:2:92 done:9 ans:6:93 done:11"
        )],
    );
    assert_eq!(actual, [concat!(
        "send0:fill:1m:1:10|send1:fill:2m:2:20|send2:fill:3m:3:30|-|timer3:300+timer4:1000|-|-|",
        "commit5:filled:1m:1:10:90|-|-|send6:fill:8m:8:88|commit7:filled:2m:2:20:91|send8:readAll:4m:5|",
        "commit9:filled:3m:3:30:92|send10:confirm:6/7r,6/8p|commit11:filled:8m:8:88:93|send12:confirm:5m"
    )]);
}

#[test]
fn counter_backoff_retries_only_keys_still_visible() {
    let actual = common::run(
        "Counters",
        &[
            "flow v:1,1/r fire:0 fail:2 v:1/r fire:3",
            "flow v:1 fire:0 fail:2 v:- v:1 fire:3 fire:4",
        ],
    );
    assert_eq!(actual, [
        "timer0:300+timer1:1000|send2:confirm:1m,1r|timer3:200|-|send4:confirm:1r",
        "timer0:300+timer1:1000|send2:confirm:1m|timer3:200|-|timer4:300+timer5:1000|-|send6:confirm:1m",
    ]);
}

#[test]
fn counter_duplicate_jumps_preserve_bounds_until_the_fill_finishes() {
    let actual = common::run("Counters", &[
        "flow jump:4/r:10:15 jump:4/r:4:40 ans:0:99 again:1:4/r jump:4/r:2:99 ans:2:100 done:3 jump:4/r:2:99",
    ]);
    assert_eq!(
        actual,
        [concat!(
            "send0:fill:4r:10:15|-|commit1:filled:4r:10:15:99|send2:fill:4r:10:15|",
            "-|commit3:filled:4r:10:15:100|-|send4:fill:4r:2:99"
        )]
    );
}

#[test]
fn counter_read_more_uses_the_newest_queued_version() {
    let actual = common::run("Counters", &[
        "flow read:7/p:5 read:7/p:5 read:7/p:6 read:7/p:8 ans:0:18 more:1 ans:2:19 more:3 ans:4:20 done:5",
    ]);
    assert_eq!(
        actual,
        [concat!(
            "send0:readAll:7p:5|-|-|-|commit1:read:7p:5:18|send2:readAll:7p:8|",
            "commit3:read:7p:8:19|send4:readAll:7p:8|commit5:read:7p:8:20|-"
        )]
    );
}

#[test]
fn counter_definite_rejection_ends_keys_until_each_leaves_the_screen() {
    let actual = common::run(
        "Counters",
        &["flow v:1,2 fire:0 reject:2:403:denied done:3 stats:1:0 v:2 stats:1:0 v:1,2 fire:4"],
    );
    assert_eq!(
        actual,
        [concat!(
            "timer0:300+timer1:1000|send2:confirm:1m,2m|commit3:rejected:confirm:1m,2m:403:denied|",
            "-|-|-|-|timer4:300+timer5:1000|send6:confirm:1m"
        )]
    );
}

#[test]
fn counter_confirmed_stats_clear_an_in_flight_unconfirmed_report() {
    let actual = common::run(
        "Counters",
        &[
            "flow v:1 fire:0 stats:1:0 stats:1:1 ans:2:90 done:3",
            "flow v:1 fire:0 stats:1:0 ans:2:90 done:3",
        ],
    );
    assert_eq!(
        actual,
        [
            "timer0:300+timer1:1000|send2:confirm:1m|-|-|commit3:confirmed:1m:90|-",
            "timer0:300+timer1:1000|send2:confirm:1m|-|commit3:confirmed:1m:90|timer4:1000",
        ]
    );
}

#[test]
fn counter_new_unconfirmed_report_invalidates_the_old_settle_timer() {
    let actual = common::run(
        "Counters",
        &[concat!(
            "flow v:1 fire:0 ans:2:90 done:3 stats:1:0 fire:4 ans:5:91 done:6 stats:1:1 ",
            "stats:1:0 fire:7 fire:8 ans:9:92 done:10 stats:1:1 fire:11 stats:1:0"
        )],
    );
    assert_eq!(actual, [concat!(
        "timer0:300+timer1:1000|send2:confirm:1m|commit3:confirmed:1m:90|-|timer4:1000|send5:confirm:1m|",
        "commit6:confirmed:1m:91|-|timer7:30000|timer8:2000|-|send9:confirm:1m|commit10:confirmed:1m:92|",
        "-|timer11:30000|-|timer12:1000"
    )]);
}

#[test]
fn counter_confirmation_commit_filters_ended_hidden_and_duplicate_reasks() {
    let actual = common::run(
        "Counters",
        &[concat!(
            "flow v:4,2,3 fire:0 stats:2:0 stats:4:0 v:4,2 ans:2:21 ",
            "done:3:4,2,3,2:4 fire:5 fire:4 stats:4:0"
        )],
    );
    assert_eq!(
        actual,
        [concat!(
            "timer0:300+timer1:1000|send2:confirm:4m,2m,3m|-|-|-|commit3:confirmed:4m,2m,3m:21|",
            "timer4:1000|-|send5:confirm:2m|-"
        )]
    );
}

#[test]
fn counter_confirmation_still_commits_after_the_key_leaves_visibility() {
    let actual = common::run(
        "Counters",
        &["flow v:8 fire:0 v:- ans:2:73 done:3:8:- fire:4 v:8 fire:4"],
    );
    assert_eq!(
        actual,
        [concat!(
            "timer0:300+timer1:1000|send2:confirm:8m|-|commit3:confirmed:8m:73|-|-|",
            "timer4:300+timer5:1000|send6:confirm:8m"
        )]
    );
}

#[test]
fn counter_reask_delay_saturates_at_thirty_seconds() {
    let actual = common::run("Counters", &[concat!(
        "flow v:1 fire:0 ans:2:90 done:3 stats:1:0 fire:4 ans:5:91 done:6 stats:1:0 fire:7 ans:8:92 done:9 ",
        "stats:1:0 fire:10 ans:11:93 done:12 stats:1:0 fire:13 ans:14:94 done:15 stats:1:0 fire:16 ans:17:95 done:18 ",
        "stats:1:0 fire:19 ans:20:96 done:21 stats:1:0 fire:22 ans:23:97 done:24 stats:1:0"
    )]);
    assert_eq!(actual, [concat!(
        "timer0:300+timer1:1000|send2:confirm:1m|commit3:confirmed:1m:90|-|timer4:1000|send5:confirm:1m|commit6:confirmed:1m:91|-|",
        "timer7:2000|send8:confirm:1m|commit9:confirmed:1m:92|-|timer10:4000|send11:confirm:1m|commit12:confirmed:1m:93|-|",
        "timer13:8000|send14:confirm:1m|commit15:confirmed:1m:94|-|timer16:16000|send17:confirm:1m|commit18:confirmed:1m:95|-|",
        "timer19:30000|send20:confirm:1m|commit21:confirmed:1m:96|-|timer22:30000|send23:confirm:1m|commit24:confirmed:1m:97|-|timer25:30000"
    )]);
}

#[test]
fn counter_fill_backoff_resets_after_a_successful_commit() {
    let actual = common::run("Counters", &[
        "flow jump:9/p:8:8 flood:0:600 fire:1 fail:2 fire:3 ans:4:88 done:5 jump:9/p:11:12 fail:6 fire:7",
    ]);
    assert_eq!(
        actual,
        [concat!(
            "send0:fill:9p:8:8|timer1:200|send2:fill:9p:8:8|timer3:400|send4:fill:9p:8:8|",
            "commit5:filled:9p:8:8:88|-|send6:fill:9p:11:12|timer7:200|send8:fill:9p:11:12"
        )]
    );
}

#[test]
fn counter_backoff_delay_is_capped_at_five_seconds() {
    let actual = common::run("Counters", &["backoff 23", "backoff 24", "backoff 25"]);
    assert_eq!(
        actual,
        [
            "timer1:4800|send2:fill:9p:8:8|timer3:5000|send4:fill:9p:8:8",
            "timer1:5000|send2:fill:9p:8:8|timer3:5000|send4:fill:9p:8:8",
            "timer1:5000|send2:fill:9p:8:8|timer3:5000|send4:fill:9p:8:8",
        ]
    );
}

#[test]
fn counter_read_all_backoff_keeps_the_newer_version() {
    let actual = common::run(
        "Counters",
        &["flow read:7/p:6 read:7/p:8 fail:0 read:7/p:8 fire:1 fail:2 fire:3 ans:4:72 done:5"],
    );
    assert_eq!(
        actual,
        [concat!(
            "send0:readAll:7p:6|-|timer1:200|-|send2:readAll:7p:8|timer3:400|",
            "send4:readAll:7p:8|commit5:read:7p:8:72|-"
        )]
    );
}

#[test]
fn counter_queued_fills_keep_first_bounds_and_separate_counter_kinds() {
    let actual = common::run(
        "Counters",
        &[concat!(
            "flow jump:1:1:10 jump:2:1:10 jump:3:1:10 jump:11/5/r:3:8 jump:11/5/r:99:999 ",
            "jump:11/5/p:2:4 ans:0:10 done:3 ans:1:11 done:5"
        )],
    );
    assert_eq!(actual, [concat!(
        "send0:fill:1m:1:10|send1:fill:2m:1:10|send2:fill:3m:1:10|-|-|-|",
        "commit3:filled:1m:1:10:10|send4:fill:11/5r:3:8|commit5:filled:2m:1:10:11|send6:fill:11/5p:2:4"
    )]);
}
