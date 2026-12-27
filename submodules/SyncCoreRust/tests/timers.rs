mod common;

#[test]
fn wall_can_go_backward_but_uptime_and_connected_time_advance_independently() {
    let actual = common::run("Timers", &[
        "1000 at:900:60:13 at:30:59:16 clock at:29:62:12 clock",
        "1000 at:1000:80:5 cap:7:10 channel:3:2 meta timers at:999999:5000:14 due at:1:5001:15 due",
    ]);
    assert_eq!(actual, ["30:60:16|29:62:16", "5:2:1|7:c15:-,3:u82:-|3|7,3"]);
}

#[test]
fn refresh_scale_rounds_down_and_only_periods_have_wall_deadlines() {
    let actual = common::run(
        "Timers",
        &[
            "333 at:100:40:13 period:4:11 lease:5:11 cap:6:11 timers wake",
            "0 at:90:7:6 period:2:90 lease:8:60 due fire fired timers",
            "1500 at:500:17:10 period:1:101 lease:2:101 timers",
        ],
    );
    assert_eq!(
        actual,
        [
            "4:u43:103,5:c16:-,6:c24:-|1:43:16",
            "8,2|8,2|-",
            "1:u168:651,2:c161:-",
        ]
    );
}

#[test]
fn equal_deadlines_keep_insertion_order_after_cancellation_and_do_not_refire() {
    let actual = common::run("Timers", &[
        "1000 history:9:8 channel:4:3 read:1:8 history:2:8 meta cancel:2 meta at:0:8:0 due fire fire fired meta",
        "1000 history:5:20 history:5:20 cancel:0 cancel:0 cancel:2 at:0:19:0 due at:0:20:0 due fire fired",
    ]);
    assert_eq!(actual, ["0:4:2|0:4:1|4,9,2|4,9,2|0:4:0", "-|5|5"]);
}

#[test]
fn wake_changes_only_when_a_clock_minimum_moves() {
    let actual = common::run("Timers", &[
        "1000 wake resume:15 wake cap:1:20 wake history:2:7 wake resume:- wake cancel:0 wake cancel:1 wake wake",
        "1000 history:1:3 history:2:3 history:3:8 wake cancel:0 wake cancel:1 wake",
        "1000 resume:30 cap:1:8 wake at:0:0:8 fire wake at:0:0:30 fire wake",
    ]);
    assert_eq!(
        actual,
        [
            "0:-:-|1:-:15|0:-:15|1:7:15|1:7:20|1:7:-|1:-:-|0:-:-",
            "1:3:-|0:3:-|1:8:-",
            "1:-:8|1:-:30|1:-:-",
        ]
    );
}

#[test]
fn a_delay_belongs_to_the_latest_entry_and_ignores_other_domains_with_the_same_token() {
    let actual = common::run(
        "Timers",
        &[
            "1000 delay:7:200 delay:9:300 delays cancel:0 delays flush flush fired delays timers",
            "1000 delay:4:80 history:4:10 retry:6:3 cancel:1 delays flush fired timers",
            "1000 delay:2:9 cancel:0 delays flush fired timers",
        ],
    );
    assert_eq!(actual, ["9|9|9|-|-", "4|4|6:u3:-", "-|-|-"]);
}

#[test]
fn foreground_shortens_periods_without_extending_or_reordering_expired_tokens() {
    let actual = common::run("Timers", &[
        "1000 at:100:40:5 period:9:60 lease:4:80 at:130:44:7 foreground timers at:20:45:8 foreground timers",
        "1000 at:300:8:1 period:9:4 period:2:5 at:305:9:1 foreground fired timers",
    ]);
    assert_eq!(actual, ["9:u74:160,4:c85:-|9:u74:160,4:c85:-", "2,9|-"]);
}
