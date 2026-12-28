use serde_json::{json, Value};

const SAVE: &str = "help.saveAppLog";
const DIFFERENCE: &str = "updates.getDifference";
const NOW: i64 = 1_000_000;

fn words(parts: &[u32]) -> Vec<u8> {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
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

fn saved(types: &[&str]) -> String {
    let events: Vec<u8> = types
        .iter()
        .flat_map(|name| {
            [
                words(&[0x1d1b_1245, 0, 0]),
                text(name),
                words(&[0, 0, 0x99c1_d49d, 0x1cb5_c415, 0]),
            ]
            .concat()
        })
        .collect();
    hex(&[
        words(&[0x6f02_f748, 0x1cb5_c415, types.len() as u32]),
        events,
    ]
    .concat())
}

fn without_times(request: &Value) -> String {
    let mut out = request.as_str().unwrap().to_owned();
    let marker = "45121b1d";
    let mut from = 0;
    while let Some(found) = out[from..].find(marker) {
        let start = from + found + marker.len();
        out.replace_range(start..start + 16, "0000000000000000");
        from = start + 16;
    }
    out
}

fn requests(out: &Value) -> Vec<String> {
    out["requests"][SAVE]
        .as_array()
        .unwrap()
        .iter()
        .map(without_times)
        .collect()
}

fn yes() -> Vec<u8> {
    words(&[0x9972_75b5])
}

fn difference_empty() -> Vec<u8> {
    words(&[0x5d75_a138, 7200, 1])
}

fn run(replies: Value, actions: Vec<Value>) -> Value {
    super::require_linked_backend();
    let input = json!({"replies": replies, "methods": [SAVE], "actions": actions});
    crate::common::batch("linked-synch_app_log", &[input])
        .pop()
        .unwrap()
}

#[test]
fn a_batch_waits_its_delay_unless_it_is_full_asks_for_a_flush_or_is_overdue() {
    let out = run(
        json!({}),
        vec![
            json!(["rawMany", null, 50, NOW, "empty"]),
            json!(["rawSync", null]),
            json!(["ready", [[1, false, 0]], 300]),
            json!(["ready", [[1, true, 0]], 30000]),
            json!(["ready", [[50, false, 0]], 30000]),
            json!(["ready", [[1, false, 0], [2, false, 100]], 30000]),
            json!([
                "ready",
                [[1, false, 0], [0, false, 50], [1, false, 100]],
                30000
            ]),
            json!(["ready", [[0, false, 0]], 30000]),
        ],
    );
    assert_eq!(
        out["trace"],
        json!([
            ["ready", 1, false],
            ["ready", 2, true],
            ["ready", 50, true],
            ["ready", 2, true],
            ["ready", null, false],
            ["ready", null, false]
        ])
    );
}

#[test]
fn a_batch_sends_valid_events_and_drops_every_entry_it_cannot_send() {
    let out = run(
        json!({}),
        vec![
            json!(["context", "c"]),
            json!(["alien"]),
            json!(["raw", "c", NOW, "first", "empty"]),
            json!(["raw", "stale", NOW, "stale", "empty"]),
            json!(["raw", "c", NOW - 86401, "expired", "empty"]),
            json!(["raw", "c", NOW + 301, "future", "empty"]),
            json!(["raw", "c", NOW + 300, "latest", "empty"]),
            json!(["raw", "c", NOW - 86400, "oldest", "empty"]),
            json!(["raw", "c", NOW, "string", "string"]),
            json!(["raw", "c", NOW, "huge", 16400]),
            json!(["raw", null, 5, "legacy", "empty"]),
            json!(["rawSync", "c"]),
            json!(["batch", NOW, NOW, 30000, true]),
            json!(["summary"]),
        ],
    );
    let mut sent = vec![
        json!([NOW, "first", 0]),
        json!([NOW + 300, "latest", 0]),
        json!([NOW - 86400, "oldest", 0]),
    ];
    if super::reference_platform() == "ios" {
        sent.push(json!([5, "legacy", 7]));
    }
    assert_eq!(
        out["trace"],
        json!([["batch", true, sent], [0, null, null]])
    );
}

#[test]
fn a_batch_stops_at_fifty_events_or_a_quarter_megabyte_and_keeps_the_rest() {
    let out = run(
        json!({}),
        vec![
            json!(["context", "c"]),
            json!(["rawMany", "c", 55, NOW, "empty"]),
            json!(["batch", NOW, NOW, 30000, true]),
            json!(["summary"]),
        ],
    );
    let sent: Vec<Value> = (0..50).map(|i| json!([NOW, format!("e{i}"), 0])).collect();
    assert_eq!(
        out["trace"],
        json!([["batch", true, sent], [5, "e50", "e54"]])
    );
    let out = run(
        json!({}),
        vec![
            json!(["context", "c"]),
            json!(["rawMany", "c", 20, NOW, 15000]),
            json!(["batch", NOW, NOW, 30000, true]),
            json!(["summary"]),
        ],
    );
    let sent: Vec<Value> = (0..17).map(|i| json!([NOW, format!("e{i}"), 0])).collect();
    assert_eq!(
        out["trace"],
        json!([["batch", true, sent], [3, "e17", "e19"]])
    );
}

#[test]
fn a_batch_is_dropped_unsent_when_expired_and_given_up_on_timeout_or_invalidation() {
    let out = run(
        json!({}),
        vec![
            json!(["context", "c"]),
            json!(["raw", "c", NOW, "late", "empty"]),
            json!(["batch", NOW, NOW + 90000, 30000, true]),
            json!(["summary"]),
            json!(["raw", "c", NOW, "slow", "empty"]),
            json!(["batch", NOW, NOW, 200, false]),
            json!(["summary"]),
            json!(["raw", "c", NOW, "abandoned", "empty"]),
            json!(["batchInvalidating", "c", NOW]),
            json!(["summary"]),
        ],
    );
    assert_eq!(
        out["trace"],
        json!([
            ["batch", true, null],
            [0, null, null],
            ["batch", true, [[NOW, "slow", 0]]],
            [0, null, null],
            ["batch", true, [[NOW, "abandoned", 0]]],
            [0, null, null]
        ])
    );
}

#[test]
fn the_queue_keeps_the_newest_five_hundred_twelve_events_within_a_megabyte() {
    let out = run(
        json!({}),
        vec![
            json!(["context", "c"]),
            json!(["recentMany", "c", 515, "empty"]),
            json!(["purge"]),
            json!(["summary"]),
        ],
    );
    assert_eq!(out["trace"], json!([[512, "e3", "e514"]]));
    let out = run(
        json!({}),
        vec![
            json!(["context", "c"]),
            json!(["alien"]),
            json!(["raw", "c", 5, "expired", "empty"]),
            json!(["raw", "stale", 5, "stale", "empty"]),
            json!(["recentMany", "c", 75, 15000]),
            json!(["purge"]),
            json!(["summary"]),
        ],
    );
    assert_eq!(out["trace"], json!([[69, "e6", "e74"]]));
}

#[test]
fn events_are_added_only_for_the_live_context_within_the_size_and_age_limits() {
    let out = run(
        json!({}),
        vec![
            json!(["context", "old"]),
            json!(["context", "new"]),
            json!(["event", "old", 0, "replaced", "empty"]),
            json!(["event", "new", -90000, "expired", "empty"]),
            json!(["event", "new", 600, "future", "empty"]),
            json!(["event", "new", 0, "huge", 16400]),
            json!(["event", "new", 0, "kept", "empty"]),
            json!(["summary"]),
            json!(["event", null, 0, "legacy", "empty"]),
            json!(["transactionEvent", "direct"]),
            json!(["summary"]),
            json!(["invalidate", "new"]),
            json!(["summary"]),
        ],
    );
    let legacy = super::reference_platform() == "ios";
    let after = if legacy {
        json!([3, "kept", "direct"])
    } else {
        json!([1, "kept", "kept"])
    };
    let invalidated = if legacy {
        json!([2, "legacy", "direct"])
    } else {
        json!([0, null, null])
    };
    assert_eq!(
        out["trace"],
        json!([[1, "kept", "kept"], after, invalidated])
    );
}

#[test]
fn a_flush_request_replaces_any_pending_one() {
    let out = run(
        json!({}),
        vec![
            json!(["context", "c"]),
            json!(["rawSync", "c"]),
            json!(["event", "c", 0, "kept", "empty"]),
            json!(["rawSync", "c"]),
            json!(["event", "c", 0, "later", "empty"]),
            json!(["invoke"]),
            json!(["log", "appLog"]),
        ],
    );
    assert_eq!(
        out["trace"],
        json!([[
            [["user", 0], 1, "kept"],
            [["user", 0], 3, "later"],
            [["user", 0], 4, "sync"]
        ]])
    );
}

#[test]
fn the_loop_holds_events_until_a_flush_then_retries_a_server_failure() {
    let out = run(
        json!({SAVE: [[500, "INTERNAL"], yes()]}),
        vec![
            json!(["context", "c"]),
            json!(["event", "c", 0, "one", "empty"]),
            json!(["start", "loop", "appLog", false]),
            json!(["event", "c", 0, "two", "empty"]),
            json!(["sleep", 300]),
            json!(["count", SAVE]),
            json!(["invoke"]),
            json!(["waitLog", "appLog", 0]),
        ],
    );
    assert_eq!(out["trace"], json!([0, ["log", true]]));
    let sent = saved(&["one", "two"]);
    assert_eq!(requests(&out), vec![sent.clone(), sent]);
}

#[test]
fn the_loop_drops_a_batch_the_server_refuses_and_takes_the_next_one() {
    let out = run(
        json!({SAVE: ["INPUT_EVENTS_INVALID", yes()]}),
        vec![
            json!(["context", "c"]),
            json!(["start", "loop", "appLog", false]),
            json!(["event", "c", 0, "refused", "empty"]),
            json!(["invoke"]),
            json!(["waitLog", "appLog", 0]),
            json!(["event", "c", 0, "next", "empty"]),
            json!(["invoke"]),
            json!(["waitLog", "appLog", 0]),
        ],
    );
    assert_eq!(out["trace"], json!([["log", true], ["log", true]]));
    assert_eq!(requests(&out), vec![saved(&["refused"]), saved(&["next"])]);
}

#[test]
fn the_core_outbox_holds_a_batch_until_a_sync_arrives_and_then_sends_it_once() {
    let out = run(
        json!({DIFFERENCE: [difference_empty()], SAVE: [yes()]}),
        vec![
            json!(["context", "c"]),
            json!(["start", "loop", "appLog", true]),
            json!(["alien", null]),
            json!(["event", "c", 0, "one", "empty"]),
            json!(["event", "c", 0, "two", "empty"]),
            json!(["sleep", 500]),
            json!(["count", SAVE]),
            json!(["invokeUntilRequested", SAVE]),
            json!(["waitLog", "appLog", 0]),
            json!(["stop", "loop"]),
        ],
    );
    assert_eq!(
        out["trace"],
        json!([0, ["requested", true], ["log", true]])
    );
    assert_eq!(requests(&out), vec![saved(&["one", "two"])]);
}

#[test]
fn autosave_items_keep_those_whose_message_is_stored() {
    let out = run(
        json!({}),
        vec![
            json!(["peer", ["user", 11]]),
            json!(["message", ["user", 11], 1]),
            json!(["autosave", ["user", 11], 1, 51]),
            json!(["autosave", ["user", 11], 2, 52]),
            json!(["autosaveNow", ["user", 11], 1, 53]),
            json!(["autosaved"]),
            json!(["autosaved"]),
            json!(["autosaveRemove", [0]]),
            json!(["autosaved"]),
        ],
    );
    assert_eq!(
        out["trace"],
        json!([
            [[0, 1, 51], [2, 1, 53]],
            [[0, 1, 51], [2, 1, 53]],
            [[2, 1, 53]]
        ])
    );
}

#[test]
fn a_transient_error_sends_the_same_batch_again() {
    let out = run(
        json!({SAVE: [[500, "INTERNAL"], yes()]}),
        vec![
            json!(["context", "c"]),
            json!(["event", "c", 0, "one", "empty"]),
            json!(["invoke"]),
            json!(["start", "loop", "appLog", false]),
            json!(["waitLog", "appLog", 0]),
        ],
    );
    assert_eq!(out["trace"], json!([["log", true]]));
    assert_eq!(requests(&out), vec![saved(&["one"]), saved(&["one"])]);
}

#[test]
fn only_the_path_without_legacy_events_purges_a_stale_entry_as_its_loop_starts() {
    let legacy = super::reference_platform() == "ios";
    let mut actions = vec![
        json!(["context", "c"]),
        json!(["raw", "stale", 5, "stale", "empty"]),
        json!(["start", "loop", "appLog", false]),
    ];
    if legacy {
        actions.extend([json!(["sleep", 500]), json!(["log", "appLog"])]);
    } else {
        actions.push(json!(["waitLog", "appLog", 0]));
    }
    let out = run(json!({}), actions);
    assert_eq!(requests(&out), Vec::<String>::new());
    if legacy {
        assert_eq!(
            out["trace"],
            json!([[[["user", 0], 0, "stale"]]]),
            "the entry waits for its batch"
        );
    } else {
        assert_eq!(out["trace"], json!([["log", true]]));
    }
}
