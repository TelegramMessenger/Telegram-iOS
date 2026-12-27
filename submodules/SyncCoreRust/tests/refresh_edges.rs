mod common;

#[test]
fn every_trigger_selects_one_unique_entry_without_starting_a_request_before_launch() {
    let cases: Vec<_> = (0..50).map(|i| format!("identity:{i}")).collect();
    let args: Vec<_> = cases.iter().map(String::as_str).collect();
    let actual = common::run("RefreshEdges", &args);
    for (i, output) in actual.iter().enumerate() {
        assert_eq!(output, &format!("{i}/1/1/0"));
    }
}

#[test]
fn reset_backlog_resumes_with_retriggered_entries_before_later_catalog_entries() {
    let actual = common::run("RefreshEdges", &[
        "route:0:reset,tick/1,tick/3,hold,tick/2,fail/1,answer/3/0,tick/7,release,tick/6,tick/0,tick/4,tick/5",
    ]);
    assert_eq!(
        actual,
        [concat!(
            "reset>send/0/bots/false+timer/0/30000+send/1/reactions/true+timer/1/30000+",
            "send/2/statuses/true+timer/2/30000+send/3/sounds/true+timer/3/30000;",
            "tick/1>send/4/game/false+timer/4/30000;tick/3>send/5/styles/true+timer/5/30000;",
            "hold/true>;tick/2>;fail/1>timer/6/200;ok/3/0>timer/7/0;tick/7>;",
            "hold/false>send/8/sounds/true+timer/8/30000;tick/6>;",
            "tick/0>send/9/reactions/true+timer/9/30000;",
            "tick/4>send/10/browser/true+timer/10/30000;",
            "tick/5>send/11/theme/false+timer/11/30000|4/8/12",
        )]
    );
}

#[test]
fn expired_request_can_fail_while_held_then_succeed_ahead_of_an_obsolete_retry_timer() {
    let actual = common::run(
        "RefreshEdges",
        &[
            "route:40:due/12,hold,tick/40,due/12,fail/40,release,answer/42/17,tick/41,tick/43",
            "lookup:40:due/12,hold:40",
            "lookup:40:due/12,hold,tick/40:40",
            "lookup:40:due/12,hold,tick/40,due/12,fail/40,release:41",
            "lookup:40:due/12,hold,tick/40,due/12,fail/40,release:42",
            "lookup:40:due/12,hold,tick/40,due/12,fail/40,release,answer/42/17:41",
            "lookup:40:due/12,hold,tick/40,due/12,fail/40,release,answer/42/17:43",
        ],
    );
    assert_eq!(
        actual,
        [
            concat!("due/reactions>send/40/reactions/true+timer/40/30000;hold/true>;tick/40>;",
            "due/reactions>;fail/40>timer/41/200;hold/false>send/42/reactions/true+timer/42/30000;",
            "ok/42/17>timer/43/17;tick/41>;tick/43>send/44/reactions/true+timer/44/30000|1/1/45"),
            "reactions/reactions/-",
            "reactions/-/-",
            "-/-/reactions",
            "reactions/reactions/-",
            "-/-/-",
            "-/-/reactions",
        ]
    );
}

#[test]
fn relaunch_while_held_marks_in_flight_configuration_due_and_honors_an_explicit_override() {
    let actual = common::run(
        "RefreshEdges",
        &[
            "route:cold:launch,heldLaunch,answer/0/8,release,tick/4,tick/0",
            "lookup:cold:launch,heldLaunch,answer/0/8,release,tick/4,tick/0:5",
        ],
    );
    assert_eq!(
        actual,
        [
            concat!(
                "launch/false>send/0/0/true+timer/0/30000+send/1/1/false+timer/1/30000+",
                "send/2/2/false+timer/2/30000+send/3/3/false+timer/3/30000;",
                "launch/true>;ok/0/8>timer/4/8;hold/false>send/5/0/true+timer/5/30000;",
                "tick/4>;tick/0>|4/4/6"
            ),
            "0/0/-",
        ]
    );
}

#[test]
fn timer_delay_changes_the_effect_without_changing_persisted_token_identity() {
    let actual = common::run(
        "RefreshEdges",
        &[
            "state:due/10,answer/0/0:due/10,answer/0/1",
            "result:due/10,answer/0/0:due/10,answer/0/1",
            "result:due/10,answer/0:due/10,answer/0/7200000",
            "state:due/29,answer/0:due/29,answer/0/0",
            "state:due/29,answer/0:due/30,answer/0",
            "result:due/29:due/30",
            "state:hold,due/42,due/12,release:hold,due/12,due/42,release",
            "result:reset,hold,reset,release:reset,hold,reset,reset,release",
            "result:due/45,hold,tick/0,answer/0:due/45,hold,answer/0",
        ],
    );
    assert_eq!(
        actual,
        ["true", "false", "true", "false", "true", "false", "true", "true", "true"]
    );
}
