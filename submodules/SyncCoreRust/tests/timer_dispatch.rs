mod common;

#[test]
fn timer_dispatch_extracts_only_timer_callbacks_and_starts_for_each_domain() {
    let domains = [
        "account",
        "channels",
        "chatList",
        "history",
        "topicList",
        "readState",
        "outbox",
        "priority",
        "refs",
        "counters",
        "refresh",
    ];
    let args: Vec<_> = domains
        .iter()
        .map(|name| format!("route {name} 18446744073709551616 0"))
        .collect();
    let refs: Vec<_> = args.iter().map(String::as_str).collect();
    let actual = common::run("TimerDispatch", &refs);
    for (name, observed) in domains.iter().zip(actual) {
        assert_eq!(
            observed,
            format!("{name}:18446744073709551616|{name}:-|{name}:18446744073709551616:0|-")
        );
    }
}

#[test]
fn absorbing_effects_keeps_account_recorder_order_and_matches_refresh_leases_by_domain() {
    let actual = common::run("TimerDispatch", &["absorb added", "absorb fired"]);
    let clocks = concat!(
        "waitReset:6:2,accountTimer:17:6,more,outbox:20:8/9,refresh:17:true,wake:82:9|",
        "T=account:17:up:86:-:0,chatList:17:up:89:-:1,channels:18:up:92:-:2,history:19:up:84:-:3,",
        "topicList:17:up:84:-:4,readState:17:up:84:-:5,refs:17:up:84:-:6,counters:17:up:84:-:7,",
        "outbox:15:up:91:-:8,priority:14:conn:18:-:9,refresh:17:conn:9:-:10,refresh:20:up:82:1002:11",
        "|P=|B=|H=-"
    );
    assert_eq!(
        actual,
        [
            format!("{clocks}|D=15|W=82:9|S=6:7:12"),
            format!("{clocks}|D=|W=82:9|S=6:7:12"),
        ]
    );
}

#[test]
fn mixed_clock_wake_enqueues_shared_tokens_by_deadline_and_creation_order() {
    let actual = common::run("TimerDispatch", &["mixedWake"]);
    assert_eq!(
        actual,
        [concat!(
            "more,more,more,more,more,more,more,wake:86:18|",
            "T=account:17:up:86:-:0,chatList:17:up:89:-:1,channels:18:up:92:-:2,",
            "outbox:15:up:91:-:8,priority:14:conn:18:-:9|",
            "P=refresh:17@-,refresh:20@-,history:19@-,topicList:17@-,readState:17@-,refs:17@-,counters:17@-",
            "|B=|H=fire:refresh:17|D=15|W=86:18|S=2:7:12"
        )]
    );
}

#[test]
fn cold_start_keeps_non_account_timer_envelopes_in_their_original_order() {
    let actual = common::run("TimerDispatch", &["gate"]);
    assert_eq!(
        actual,
        [concat!(
            "readStore,more|T=|P=account:9@-|B=chatList:9@-,readState:9@-,counters:9@-",
            "|H=fire:account:9|D=|W=-:-|S=0:0:4;more;",
            "more|T=|P=|B=chatList:9@-,readState:9@-,counters:9@-|H=fire:chatList:9|D=|W=-:-|S=0:0:4"
        )]
    );
}

#[test]
fn real_retry_timers_with_identical_local_tokens_restart_only_their_own_requests() {
    let actual = common::run("TimerDispatch", &["real pending", "real drain"]);
    let starts = concat!(
        "chatList:0:1/51/9/23,readState:0:28/0/73,counters:0:52/-/8/13,refs:0:61/9,wake:250:-;",
        "more,more,more,more,more,wake:-:-"
    );
    assert_eq!(
        actual,
        [
            format!(
                "{starts}|T=|P=account:-@0,readState:1@-,counters:1@-,refs:1@-,chatList:1@-|B=|H=tag:0|D=|W=-:-|S=0:0:4"
            ),
            format!(
                "{starts},more,readState:2:28/0/73,more,counters:2:52/-/8/13,more,refs:2:61/9,more,chatList:2:1/51/9/23\
                 |T=|P=|B=|H=-|D=|W=-:-|S=0:0:4"
            ),
        ]
    );
}
