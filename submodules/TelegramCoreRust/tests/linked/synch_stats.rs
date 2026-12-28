use serde_json::{json, Value};

const DIALOGS: &str = "messages.getPeerDialogs";
const DIFFERENCE: &str = "updates.getDifference";

fn words(parts: &[u32]) -> Vec<u8> {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn long(value: i64) -> Vec<u8> {
    value.to_le_bytes().to_vec()
}

fn hex(data: &[u8]) -> String {
    data.iter().map(|x| format!("{x:02x}")).collect()
}

fn text(value: &str) -> Vec<u8> {
    let mut out = vec![value.len() as u8];
    out.extend_from_slice(value.as_bytes());
    out.resize((out.len() + 3) & !3, 0);
    out
}

fn asked(folder: u32) -> String {
    hex(&words(&[0xe470_bcfd, 0x1cb5_c415, 1, 0x6460_0527, folder]))
}

fn folder_dialog(folder: u32, counts: [u32; 4]) -> Vec<u8> {
    [
        words(&[0x71bd_134c, 0, 0xff54_4e65, 0, folder]),
        text("A"),
        words(&[0x5951_1722]),
        long(11),
        words(&[0]),
        words(&counts),
    ]
    .concat()
}

fn community_dialog() -> Vec<u8> {
    [words(&[0xf78a_0973, 0]), long(77), words(&[0x9962_2c0c, 0])].concat()
}

fn peer_dialogs(dialogs: &[Vec<u8>]) -> Vec<u8> {
    [
        words(&[0xa749_f3e5, 0, 0x1cb5_c415, dialogs.len() as u32]),
        dialogs.concat(),
        words(&[0x1cb5_c415, 0, 0x1cb5_c415, 0, 0x1cb5_c415, 0]),
        words(&[0xa56c_2a3e, 1, 1, 1, 1, 0]),
    ]
    .concat()
}

fn difference_empty() -> Vec<u8> {
    words(&[0x5d75_a138, 7200, 1])
}

fn run(replies: Value, actions: Vec<Value>) -> Value {
    super::require_linked_backend();
    let input = json!({"replies": replies, "methods": [DIALOGS], "actions": actions});
    crate::common::batch("linked-synch_stats", &[input])
        .pop()
        .unwrap()
}

fn archive() -> Vec<Value> {
    vec![
        json!(["peer", ["user", 11], 1]),
        json!(["message", ["user", 11]]),
        json!(["fill", 1]),
        json!(["hole", 1]),
        json!(["setSummary", 1, 40, 4]),
    ]
}

#[test]
fn a_group_with_holes_takes_the_muted_counters_of_the_server_folder() {
    let mut actions = archive();
    actions.extend([
        json!(["summary", 1]),
        json!(["flag", 1, 0]),
        json!(["start", "loop", "stats", false]),
        json!(["waitFlags", 0]),
        json!(["summary", 1]),
        json!(["stop", "loop"]),
    ]);
    let out = run(
        json!({DIALOGS: [peer_dialogs(&[community_dialog(), folder_dialog(1, [2, 3, 5, 7])])]}),
        actions,
    );
    assert_eq!(
        out,
        json!({
            "trace": [[40, 4], ["flags", true], [5, 2]],
            "requests": {DIALOGS: [asked(1)]}
        })
    );
}

#[test]
fn the_old_path_confirms_a_group_after_any_error_and_keeps_its_stale_counters() {
    for error in [json!([500, "INTERNAL"]), json!("FOLDER_ID_INVALID")] {
        let mut actions = archive();
        actions.extend([
            json!(["flag", 1, 0]),
            json!(["start", "loop", "stats", false]),
            json!(["waitFlags", 0]),
            json!(["summary", 1]),
        ]);
        let out = run(json!({DIALOGS: [error]}), actions);
        assert_eq!(
            out,
            json!({
                "trace": [["flags", true], [40, 4]],
                "requests": {DIALOGS: [asked(1)]}
            })
        );
    }
}

#[test]
fn the_root_a_local_namespace_and_a_group_without_holes_need_no_request() {
    let mut actions = archive();
    actions.extend([
        json!(["fill", 1]),
        json!(["flag", 0, 0]),
        json!(["flag", 1, 1]),
        json!(["flag", 1, 0]),
        json!(["start", "loop", "stats", false]),
        json!(["waitSummary", 1, 0]),
        json!(["sleep", 200]),
        json!(["flags"]),
    ]);
    let out = run(json!({}), actions);
    assert_eq!(
        out,
        json!({
            "trace": [[0, 0], [[1, 0]]],
            "requests": {DIALOGS: []}
        })
    );
}

#[test]
fn a_confirmed_or_stopped_group_request_is_abandoned() {
    let mut actions = archive();
    actions.extend([
        json!(["start", "loop", "stats", false]),
        json!(["flag", 1, 0]),
        json!(["waitRequests", DIALOGS, 1]),
        json!(["confirm", 1, 0]),
        json!(["sleep", 100]),
        json!(["flag", 1, 0]),
        json!(["waitRequests", DIALOGS, 2]),
        json!(["stop", "loop"]),
        json!(["sleep", 100]),
        json!(["flags"]),
        json!(["summary", 1]),
    ]);
    let out = run(json!({}), actions);
    assert_eq!(
        out,
        json!({
            "trace": [
                ["requests", DIALOGS, true],
                ["requests", DIALOGS, true],
                [[1, 0]],
                [40, 4]
            ],
            "requests": {DIALOGS: [asked(1), asked(1)]}
        })
    );
}

#[test]
fn one_refresh_pass_keeps_a_flag_after_a_transient_failure_and_drops_it_after_a_refusal() {
    let mut actions = archive();
    actions.extend([
        json!(["once"]),
        json!(["flag", 1, 0]),
        json!(["once"]),
        json!(["flags"]),
        json!(["once"]),
        json!(["flags"]),
        json!(["flag", 1, 0]),
        json!(["flag", 0, 0]),
        json!(["once"]),
        json!(["flags"]),
        json!(["summary", 1]),
    ]);
    let out = run(
        json!({DIALOGS: [
            [500, "INTERNAL"],
            "FOLDER_ID_INVALID",
            peer_dialogs(&[folder_dialog(1, [1, 0, 9, 0])]),
        ]}),
        actions,
    );
    assert_eq!(
        out,
        json!({
            "trace": [
                "answered",
                "failed",
                [[1, 0]],
                "refused",
                [],
                "answered",
                [],
                [9, 1]
            ],
            "requests": {DIALOGS: [asked(1), asked(1), asked(1)]}
        })
    );
}

#[test]
fn a_refresh_pass_over_two_groups_reports_the_worst_outcome() {
    for (error, outcome, left) in [
        (json!([500, "INTERNAL"]), "failed", 1),
        (json!("FOLDER_ID_INVALID"), "refused", 0),
    ] {
        let mut actions = archive();
        actions.extend([
            json!(["peer", ["user", 12], 2]),
            json!(["message", ["user", 12]]),
            json!(["fill", 2]),
            json!(["hole", 2]),
            json!(["flag", 1, 0]),
            json!(["flag", 2, 0]),
            json!(["once"]),
            json!(["waitFlags", left]),
        ]);
        let out = run(json!({DIALOGS: [error, peer_dialogs(&[])]}), actions);
        assert_eq!(out["trace"], json!([outcome, ["flags", true]]));
        let mut requests: Vec<String> = out["requests"][DIALOGS]
            .as_array()
            .unwrap()
            .iter()
            .map(|x| x.as_str().unwrap().to_owned())
            .collect();
        requests.sort();
        assert_eq!(requests, vec![asked(1), asked(2)]);
    }
}

#[test]
fn on_the_core_path_a_flag_makes_the_refresh_machine_ask_and_a_local_one_is_settled_at_once() {
    let mut actions = vec![json!(["refreshEnvironment"])];
    actions.extend(archive());
    actions.extend([
        json!(["start", "loop", "stats", true]),
        json!(["waitRequests", DIFFERENCE, 1]),
        json!(["sleep", 500]),
        json!(["flag", 1, 0]),
        json!(["waitFlags", 0]),
        json!(["waitSummary", 1, 5]),
        json!(["fill", 1]),
        json!(["setSummary", 1, 33, 3]),
        json!(["flag", 1, 0]),
        json!(["waitSummary", 1, 0]),
        json!(["stop", "loop"]),
    ]);
    let out = run(
        json!({
            DIFFERENCE: [difference_empty()],
            DIALOGS: [peer_dialogs(&[folder_dialog(1, [2, 3, 5, 7])])]
        }),
        actions,
    );
    assert_eq!(
        out,
        json!({
            "trace": [["requests", DIFFERENCE, true], ["flags", true], [5, 2], [0, 0]],
            "requests": {DIALOGS: [asked(1)]}
        })
    );
}
