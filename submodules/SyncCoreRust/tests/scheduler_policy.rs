mod common;

fn assert_constructor_matrix(domain: &str, cases: &[&str]) {
    let inputs: Vec<_> = cases
        .iter()
        .flat_map(|left| {
            cases
                .iter()
                .map(move |right| format!("{domain}:{left}:{right}"))
        })
        .collect();
    let actual = common::run(
        "SchedulerPolicy",
        &inputs.iter().map(String::as_str).collect::<Vec<_>>(),
    );

    for (index, input) in inputs.iter().enumerate() {
        let expected = if index / cases.len() == index % cases.len() {
            "true"
        } else {
            "false"
        };
        assert_eq!(actual[index], expected, "{input}");
    }
}

#[test]
fn classes_orderings_and_requeue_modes_preserve_each_constructor() {
    assert_constructor_matrix(
        "class",
        &["catchUp", "visible", "edit", "refs", "background", "pull"],
    );
    assert_constructor_matrix("order", &["newestFirst", "oldestFirst", "ranked", "table"]);
    assert_constructor_matrix("requeue", &["keep", "front", "back", "backIfShown"]);
}

#[test]
fn cancellation_and_definite_error_decisions_include_their_milliseconds() {
    assert_constructor_matrix(
        "cancel",
        &[
            "never",
            "onUnwant/0",
            "onUnwant/1",
            "onUnwant/18446744073709551616",
            "onSupersede",
            "preemptBelow",
        ],
    );
    assert_constructor_matrix(
        "definite",
        &[
            "reject",
            "pause/0",
            "pause/1",
            "pause/18446744073709551616",
            "retry",
            "rejectAndEnd",
        ],
    );
}

#[test]
fn ladder_identity_includes_order_multiplicity_and_settling_time() {
    assert_constructor_matrix(
        "ladder",
        &[
            "-/0",
            "0/0",
            "5,10,20/40",
            "5,20,10/40",
            "5,10/40",
            "5,10,20,20/40",
            "5,10,20/41",
        ],
    );
}

#[test]
fn policy_equality_checks_each_field_and_nested_option_in_both_directions() {
    let timed_variants = [
        "class",
        "group",
        "limit",
        "perKey",
        "order",
        "requeue",
        "definite",
        "cancel",
        "delay",
        "settleQuiet",
        "settleCap",
        "settleNone",
        "lease",
        "leaseNone",
        "ladderOrder",
        "ladderSettle",
        "ladderNone",
        "period",
        "periodNone",
        "idleOnly",
        "cooldown",
        "cooldownNone",
    ];
    let basic_variants = [
        "settleZero",
        "leaseZero",
        "ladderEmpty",
        "periodZero",
        "cooldownZero",
    ];
    let pairs = timed_variants
        .iter()
        .map(|variant| ("timed", variant))
        .chain(basic_variants.iter().map(|variant| ("basic", variant)));
    let mut inputs = vec!["policy:basic:explicitDefaults".to_owned()];
    for (base, variant) in pairs {
        inputs.extend([
            format!("policy:{base}:{variant}"),
            format!("policy:{variant}:{base}"),
            format!("policy:{variant}:{variant}"),
        ]);
    }
    let actual = common::run(
        "SchedulerPolicy",
        &inputs.iter().map(String::as_str).collect::<Vec<_>>(),
    );

    assert_eq!(actual[0], "true");
    for (inputs, results) in inputs[1..]
        .as_chunks::<3>()
        .0
        .iter()
        .zip(actual[1..].as_chunks::<3>().0)
    {
        assert_eq!(
            results.each_ref().map(String::as_str),
            ["false", "false", "true"],
            "{inputs:?}"
        );
    }
}

#[test]
fn inhabited_defaults_choose_first_constructors_with_no_optional_timers() {
    let actual = common::run(
        "SchedulerPolicy",
        &[
            "class:default:catchUp",
            "order:default:newestFirst",
            "requeue:default:keep",
            "definite:default:reject",
            "cancel:default:never",
            "ladder:default:-/0",
            "policy:default",
        ],
    );

    assert_eq!(
        actual,
        [
            "true",
            "true",
            "true",
            "true",
            "true",
            "true",
            concat!(
                "{cls:=SyncCore.Sched.Class.catchUp,group:=0,limit:=0,perKey:=false,",
                "order:=SyncCore.Sched.Order.newestFirst,requeue:=SyncCore.Sched.Requeue.keep,",
                "onDefinite:=SyncCore.Sched.OnDefinite.reject,cancel:=SyncCore.Sched.CancelRule.never,",
                "delay:=0,settle:=none,lease:=none,reask:=none,period:=none,idleOnly:=false,cooldown:=none}",
            ),
        ]
    );
}

#[test]
fn policy_diagnostics_preserve_timer_values_and_nested_options() {
    let actual = common::run(
        "SchedulerPolicy",
        &[
            "policy:timed",
            "ladder:5,10,20/40",
            "definite:pause/18446744073709551616",
            "cancel:onUnwant/0",
        ],
    );

    assert_eq!(
        actual,
        [
            concat!(
                "{cls:=SyncCore.Sched.Class.catchUp,group:=7,limit:=3,perKey:=true,",
                "order:=SyncCore.Sched.Order.oldestFirst,requeue:=SyncCore.Sched.Requeue.back,",
                "onDefinite:=SyncCore.Sched.OnDefinite.pause110,cancel:=SyncCore.Sched.CancelRule.onUnwant1000,",
                "delay:=20,settle:=some(45,90),lease:=some200,reask:=some{steps:=[25,50,100],settleMillis:=500},",
                "period:=some300,idleOnly:=true,cooldown:=some700}",
            ),
            "{steps:=[5,10,20],settleMillis:=40}",
            "SyncCore.Sched.OnDefinite.pause18446744073709551616",
            "SyncCore.Sched.CancelRule.onUnwant0",
        ]
    );
}
