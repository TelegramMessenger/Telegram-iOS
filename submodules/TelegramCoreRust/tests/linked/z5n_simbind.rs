use serde_json::{json, Value};

const SUITE: &str = "linked-z5n_simbind";
const REPORT: &str = "account.reportSimStatus";
const OUTBOUND: &str = "account.requestSimBindOutbound";
const POLL: &str = "account.confirmSimBindOutbound";
const MAIN: u32 = 1 | 2;
const SEQ: u64 = 1_000_000_000;

fn run(actions: Value) -> Value {
    super::require_linked_backend();
    crate::common::invoke(SUITE, json!({"actions": actions}))
}

fn words(parts: &[u32]) -> Vec<u8> {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn text(s: &str) -> Vec<u8> {
    let mut data = vec![s.len() as u8];
    data.extend_from_slice(s.as_bytes());
    data.resize((data.len() + 3) & !3, 0);
    data
}

fn state(flags: u32, next: Option<u32>) -> Vec<u8> {
    let mut data = words(&[0x74ae4240, 0x1cb5c415, 1, 0xc5adbac5, 0x061636c5]);
    match next {
        Some(next) => data.extend(words(&[flags | 1 << 8, next])),
        None => data.extend(words(&[flags])),
    }
    data.extend(words(&[0x1cb5c415, 0, 0x1cb5c415, 0, 0, 0]));
    data
}

fn report_status(trigger: &str, seq: u64, check_date: u32) -> Vec<u8> {
    let mut data = words(&[0x22875ffe, 0xbecc02d8, 0xc0, 0x52a9fe38]);
    data.extend(text(trigger));
    data.extend(seq.to_le_bytes());
    data.extend(words(&[check_date]));
    data.extend(text("authorized"));
    data.extend(text("available_high"));
    data
}

fn challenge(token: &str, number: &str, lifetime: i32) -> Value {
    let mut data = words(&[0x7a0a14f5]);
    data.extend(text(token));
    let offset = data.len();
    data.extend(words(&[0, 0x1cb5c415, 1]));
    data.extend(text(number));
    json!({"bytes": data, "expiresAt": offset, "in": lifetime})
}

#[test]
fn a_prompt_is_recorded_only_while_the_diagnostics_switch_is_known() {
    let out = run(json!([
        ["config", {"sim_bind_diagnostics": true}],
        ["saveState", {"prompt": "bind"}],
        ["startCellular"],
        ["diagnosticsForeground", true],
        ["config", null],
        ["promptShown"],
        ["queue"],
        ["config", {"sim_bind_diagnostics": true}],
        ["queue"],
        ["promptShown"],
        ["queue"]
    ]));
    let network = if super::reference_platform() == "ios" {
        "cellular"
    } else {
        "wifi"
    };
    assert_eq!(
        out,
        json!([[], [], [["bind", network, "verify_shown", 1000000]]])
    );
}

#[test]
fn a_prompt_shown_as_the_context_goes_away_records_nothing() {
    let out = run(json!([
        ["config", {"sim_bind_diagnostics": true}],
        ["saveState", {"prompt": "bind"}],
        ["start", [1.0, 100.0, 5.0, 3600.0]],
        ["diagnosticsForeground", true],
        ["promptShownThenDrop"],
        ["queue"]
    ]));
    assert_eq!(out, json!([[]]));
}

#[test]
fn a_poll_that_runs_after_the_challenge_deadline_sends_no_confirmation() {
    let out = run(json!([
        ["start", [1.5, 100.0, 5.0, 3600.0]],
        [
            "reply",
            OUTBOUND,
            [challenge("tok-exp", "+919900000001", 3)]
        ],
        ["flow", "outbound"],
        ["awaitFlow", "sms"],
        ["progress"],
        ["flow", "composer", 1],
        ["blockQueue", 3500],
        ["awaitFlow", "failed"],
        ["progress"],
        ["count", POLL]
    ]));
    assert_eq!(out, json!([["sms", 1, false], ["failed", "smsExpired"], 0]));
}

#[test]
fn a_due_check_on_return_is_reported_once_as_daily() {
    let future = state(MAIN, Some(1_000_500));
    let out = run(json!([
        ["phone", "+919900000003"],
        ["saveState", {"bound": true, "primary": true, "nextCheck": 1000500}],
        ["check", [
            ["authorized", "authorized", false, 77],
            ["authorized", "authorized", false, 78]
        ]],
        ["reply", REPORT, [{"bytes": future}, {"bytes": state(MAIN, None)}]],
        ["start", [0.1, 100.0, 5.0, 3600.0]],
        ["push", future],
        ["foreground", true],
        ["foreground", false],
        ["clock", 1000600.0],
        ["foreground", true],
        ["requests", REPORT],
        ["lineage"]
    ]));
    assert_eq!(
        out,
        json!([
            [
                report_status("launch", SEQ, 77),
                report_status("daily", 1_000_600_000, 78)
            ],
            [1_000_600_000u64, 1000500, 1000600]
        ])
    );
}

#[test]
fn overlapping_probes_share_one_request_and_a_dropped_context_answers_nil() {
    let out = run(json!([
        ["start", [1.0, 100.0, 5.0, 3600.0]],
        ["probeDisposedBeforeStart"],
        ["probeAnswered", {"bytes": state(MAIN, None)}],
        ["probeAfterDrop"]
    ]));
    assert_eq!(
        out,
        json!([
            [0, 0],
            [1, ["a:[bound,primary]", "b:[bound,primary]"]],
            ["nil", "completed"]
        ])
    );
}
