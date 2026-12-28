mod common;

const SEND: &str = "quiet|send:91:transcriptionModels:0+timer:91:30000";
const RESEND: &str = "send:93:transcriptionModels:0+timer:93:30000";
const PENDING: &str = "entry:transcriptionModels:0:93:1:92:0";
const RETRIGGERED: &str = "entry:transcriptionModels:1:93:1:-:0";

#[test]
fn retry_and_due_order_controls_the_request_after_a_trigger_only_success() {
    let due = "due:transcriptionModels";
    let orders = [
        (
            [due, "fail:91", "tick:92"],
            format!("-|timer:92:200+{RESEND}|-"),
            RETRIGGERED,
        ),
        (
            ["fail:91", due, "tick:92"],
            format!("timer:92:200|{RESEND}|-"),
            RETRIGGERED,
        ),
        (
            ["fail:91", "tick:92", due],
            format!("timer:92:200|{RESEND}|-"),
            RETRIGGERED,
        ),
        (
            ["tick:92", due, "fail:91"],
            format!("-|-|timer:92:200+{RESEND}"),
            PENDING,
        ),
        (
            [due, "tick:92", "fail:91"],
            format!("-|-|timer:92:200+{RESEND}"),
            PENDING,
        ),
        (
            ["tick:92", "fail:91", due],
            format!("-|timer:92:200|{RESEND}"),
            PENDING,
        ),
    ];
    let mut inputs = Vec::new();
    let mut expected = Vec::new();
    for (events, effects, entry) in orders {
        for lease_at in 0..=3 {
            let mut commands = events.to_vec();
            commands.insert(lease_at, "tick:91");
            let mut trace: Vec<_> = effects.split('|').collect();
            trace.insert(lease_at, "-");
            inputs.push(format!("quiet,{due},{},inspect:transcriptionModels,answer:93:default,inspect:transcriptionModels,tick:92,fail:91,state", commands.join(",")));
            let next = "send:94:transcriptionModels:0+timer:94:30000";
            let after = if entry == RETRIGGERED {
                format!("{next}|entry:transcriptionModels:0:94:0:-:0|-")
            } else {
                format!("-|entry:transcriptionModels:0:-:0:92:0|{next}")
            };
            expected.push(format!(
                "{SEND}|{}|{entry}|{after}|-|state:1:0:95:1:1:0",
                trace.join("|")
            ));
        }
    }
    let args: Vec<_> = inputs.iter().map(String::as_str).collect();
    for ((input, want), actual) in inputs
        .iter()
        .zip(expected)
        .zip(common::run("Refresh", &args))
    {
        assert_eq!(actual, want, "{input}");
    }
}

#[test]
fn repeated_failure_replaces_a_pending_retry_and_hold_coalesces_firings() {
    let actual = common::run("Refresh", &[
        "quiet,due:transcriptionModels,fail:91,due:transcriptionModels,fail:93,tick:92,inspect:transcriptionModels,hold:on,tick:94,due:transcriptionModels,tick:94,state,hold:off,answer:95:0,tick:94,inspect:transcriptionModels,tick:96,state",
    ]);
    assert_eq!(actual, [format!("{SEND}|timer:92:200|{RESEND}|timer:94:400|-|entry:transcriptionModels:0:-:2:94:0|-|-|-|-|state:1:1:95:0:0:1|send:95:transcriptionModels:0+timer:95:30000|timer:96:0|-|entry:transcriptionModels:0:-:0:96:0|send:97:transcriptionModels:0+timer:97:30000|state:1:0:98:1:1:0")]);
}
