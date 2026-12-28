mod common;

type Clock = (u32, u32, u32);
type Step = (Clock, &'static str, &'static str, Snapshot);

const LAUNCH: Clock = (1000, 100, 10);
const BEFORE_JUMP: Clock = (1100, 200, 110);
const FORWARD: Clock = (1300, 200, 110);
const BACKWARD: Clock = (900, 200, 110);

const BOOT: &[(Clock, &str, &str)] = &[
    (LAUNCH, "stored", ""),
    (LAUNCH, "enable", ""),
    (LAUNCH, "launch", "more,more,refresh-launch:true"),
    (LAUNCH, "run", "hold,refresh-hold:true,more,wake:-:110"),
    (LAUNCH, "run", "chain,page:-,poll:0"),
    (LAUNCH, "refresh-launch:1", "more"),
    (LAUNCH, "run", ""),
    (BEFORE_JUMP, "wake", "more,wake:-:-"),
    (
        BEFORE_JUMP,
        "run",
        "release:true,refresh-hold:false,released:true",
    ),
    (BEFORE_JUMP, "refresh-hold:2:false", "more"),
    (
        BEFORE_JUMP,
        "run",
        concat!(
            "send:0:appConfiguration:true,send:1:termsOfService:false,",
            "send:2:appUpdate:false,send:3:promoData:false,wake:-:30110",
        ),
    ),
    (BEFORE_JUMP, "poll-inputs:3:0:40:7:1000:12", "more"),
    (BEFORE_JUMP, "run", "account-send:1:1"),
    (BEFORE_JUMP, "account-answer:4:1:1001:13:71", "more"),
    (BEFORE_JUMP, "run", "commit:2:0"),
    (BEFORE_JUMP, "account-commit:5:2", "more"),
    (BEFORE_JUMP, "run", "end:3:0,chain-end:3:false,page:1"),
    (BEFORE_JUMP, "chain-ended:6:3", "more"),
    (BEFORE_JUMP, "run", "priority:idle,account:idle"),
    (BEFORE_JUMP, "account-launch:7", "more"),
    (
        BEFORE_JUMP,
        "run",
        concat!(
            "chain,priority:catchingUp,hold,refresh-hold:true,page:-,",
            "account:catchingUp,poll:4,wake:-:210",
        ),
    ),
    (BEFORE_JUMP, "refresh-hold:8:true", "more"),
    (BEFORE_JUMP, "run", ""),
];

const LEASES: &str = concat!(
    "refresh:0:conn:30110:-:1,refresh:1:conn:30110:-:2,",
    "refresh:2:conn:30110:-:3,refresh:3:conn:30110:-:4",
);
const CAP: &str = "priority:1:conn:210:-:5";
const RETRY: &str = "refresh:4:up:400:1300:6";
const PERIOD: &str = "refresh:5:up:500:1400:7";
const SHORTER_PERIOD: &str = "refresh:5:up:300:1400:7";
const REFRESH_HOLD: &str = "refresh:held:true:-";
const RETRY_DUE: &str = "true:-:false:1:-";
const PERIOD_DUE: &str = "true:-:false:0:-";

#[derive(Clone, Copy)]
struct Snapshot {
    holds: &'static str,
    refresh: &'static str,
    app_configuration: &'static str,
    terms_of_service: &'static str,
    extra_timers: &'static [&'static str],
    inbox: &'static str,
}

const ARMED: Snapshot = Snapshot {
    holds: "true:1:false:-",
    refresh: "true:true:6:2:2",
    app_configuration: "false:-:false:1:4",
    terms_of_service: "false:-:false:0:5",
    extra_timers: &[CAP, RETRY, PERIOD],
    inbox: "",
};

const RESUMING: Snapshot = Snapshot {
    holds: "true:1:true:210",
    ..ARMED
};

const AFTER_RETRY_ARMED: Snapshot = Snapshot {
    refresh: "true:true:5:3:3",
    terms_of_service: "false:1:false:0:-",
    extra_timers: &[CAP, RETRY],
    ..ARMED
};

const ARM: &[Step] = &[
    (
        BEFORE_JUMP,
        "fail:9:0",
        "more",
        Snapshot {
            refresh: "true:true:4:4:4",
            app_configuration: "false:0:false:0:-",
            terms_of_service: "false:1:false:0:-",
            extra_timers: &[CAP],
            inbox: "refresh:fail:0:9",
            ..ARMED
        },
    ),
    (BEFORE_JUMP, "run", "wake:400:210", AFTER_RETRY_ARMED),
    (
        BEFORE_JUMP,
        "answer:10:1:300",
        "more",
        Snapshot {
            inbox: "refresh:answer:1:300:10",
            ..AFTER_RETRY_ARMED
        },
    ),
    (BEFORE_JUMP, "run", "", ARMED),
];

fn clock_text((wall, up, connected): Clock) -> String {
    format!("{wall}:{up}:{connected}")
}

fn assert_trace(tail: &[Step]) {
    let mut script = String::from("100:1000");
    let transitions = ARM.iter().chain(tail);
    let commands = BOOT.iter().map(|&(clock, input, _)| (clock, input));
    for (clock, input) in commands.chain(
        transitions
            .clone()
            .map(|&(clock, input, _, _)| (clock, input)),
    ) {
        script.push_str(&format!(";{}:{input}", clock_text(clock)));
    }
    let result = common::run("Clockrefresh", &[&script]);
    let rows: Vec<_> = result[0].split('~').collect();
    assert_eq!(rows.len(), BOOT.len() + ARM.len() + tail.len());
    for (index, (&(_, input, effects), row)) in BOOT.iter().zip(&rows).enumerate() {
        assert_eq!(
            row.split('|').next(),
            Some(effects),
            "startup step {index} {input}"
        );
    }
    for (&(clock, input, effects, expected), row) in transitions.zip(&rows[BOOT.len()..]) {
        let timers = std::iter::once(LEASES)
            .chain(expected.extra_timers.iter().copied())
            .collect::<Vec<_>>()
            .join(",");
        let clock = clock_text(clock);
        let expected_row = [
            effects,
            &clock,
            expected.holds,
            "2:true:false:false:catchingUp",
            expected.refresh,
            expected.app_configuration,
            expected.terms_of_service,
            &timers,
            expected.inbox,
        ]
        .join("|");
        assert_eq!(*row, expected_row, "{clock}:{input}");
    }
}

#[test]
fn foreground_at_retry_wall_deadline_fires_retry_and_shortens_period_during_priority_hold() {
    let shortened = Snapshot {
        extra_timers: &[CAP, SHORTER_PERIOD],
        ..RESUMING
    };
    let retry_due = Snapshot {
        app_configuration: RETRY_DUE,
        ..shortened
    };
    let both_due = Snapshot {
        terms_of_service: PERIOD_DUE,
        extra_timers: &[CAP],
        ..retry_due
    };
    let cap_fired = Snapshot {
        holds: ARMED.holds,
        extra_timers: &[],
        ..both_due
    };
    let released = Snapshot {
        holds: "false:-:false:-",
        ..cap_fired
    };
    let resent = Snapshot {
        refresh: "true:false:8:4:4",
        app_configuration: "false:6:false:1:-",
        terms_of_service: "false:7:false:0:-",
        extra_timers: &["refresh:6:conn:30210:-:8", "refresh:7:conn:30210:-:9"],
        ..released
    };
    assert_trace(&[
        (FORWARD, "wake", "", ARMED),
        (
            FORWARD,
            "foreground",
            "more,more,wake:300:210",
            Snapshot {
                inbox: "refresh:held:true:-,refresh:4:-",
                ..shortened
            },
        ),
        (
            FORWARD,
            "run",
            "more",
            Snapshot {
                inbox: "refresh:4:-",
                ..shortened
            },
        ),
        (FORWARD, "run", "", retry_due),
        (
            BACKWARD,
            "foreground",
            "more",
            Snapshot {
                inbox: REFRESH_HOLD,
                ..retry_due
            },
        ),
        (BACKWARD, "run", "", retry_due),
        ((900, 299, 110), "wake", "", retry_due),
        (
            (900, 300, 110),
            "wake",
            "more,wake:-:210",
            Snapshot {
                extra_timers: &[CAP],
                inbox: "refresh:5:-",
                ..retry_due
            },
        ),
        ((900, 300, 110), "run", "", both_due),
        ((900, 300, 209), "wake", "", both_due),
        (
            (900, 300, 210),
            "wake",
            "more,more,wake:-:30110",
            Snapshot {
                inbox: "priority:1:-,refresh:held:true:-",
                ..cap_fired
            },
        ),
        (
            (900, 300, 210),
            "run",
            "release:true,refresh-hold:false,released:true,more",
            Snapshot {
                inbox: REFRESH_HOLD,
                ..released
            },
        ),
        ((900, 300, 210), "run", "", released),
        (
            (900, 300, 210),
            "refresh-hold:11:false",
            "more",
            Snapshot {
                inbox: "refresh:held:false:11",
                ..released
            },
        ),
        (
            (900, 300, 210),
            "run",
            "send:6:appConfiguration:true,send:7:termsOfService:false",
            resent,
        ),
        ((900, 301, 210), "wake", "", resent),
    ]);
}

#[test]
fn foreground_after_wall_rollback_keeps_retry_and_period_uptime_deadlines_while_page_is_pending() {
    let retry_fired = Snapshot {
        extra_timers: &[CAP, PERIOD],
        ..RESUMING
    };
    let retry_due = Snapshot {
        app_configuration: RETRY_DUE,
        ..retry_fired
    };
    let period_fired = Snapshot {
        extra_timers: &[CAP],
        ..retry_due
    };
    let both_due = Snapshot {
        terms_of_service: PERIOD_DUE,
        ..period_fired
    };
    assert_trace(&[
        (BACKWARD, "wake", "", ARMED),
        (
            BACKWARD,
            "foreground",
            "more",
            Snapshot {
                inbox: REFRESH_HOLD,
                ..RESUMING
            },
        ),
        (BACKWARD, "run", "", RESUMING),
        ((900, 399, 110), "wake", "", RESUMING),
        (
            (900, 400, 110),
            "wake",
            "more,wake:500:210",
            Snapshot {
                inbox: "refresh:4:-",
                ..retry_fired
            },
        ),
        ((900, 400, 110), "run", "", retry_due),
        ((900, 499, 110), "wake", "", retry_due),
        (
            (900, 500, 110),
            "wake",
            "more,wake:-:210",
            Snapshot {
                inbox: "refresh:5:-",
                ..period_fired
            },
        ),
        ((900, 500, 110), "run", "", both_due),
        ((900, 501, 110), "wake", "", both_due),
    ]);
}
