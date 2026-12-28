use serde_json::{json, Value};

const FINGERPRINT_A: u64 = 0xaf9c40c59d7b9043;

fn run(steps: Vec<(Vec<Value>, Value)>) {
    super::require_linked_backend();
    let mut actions = Vec::new();
    let mut expected = Vec::new();
    for (step, row) in steps {
        let count = row.as_array().unwrap().len();
        actions.extend(step);
        actions.push(json!(["take", count]));
        expected.push((actions.last().cloned().unwrap(), actions.len(), row));
    }
    let out = crate::common::batch("linked-net_network", &[json!({"actions": actions})]);
    let trace = out[0].as_array().unwrap();
    assert_eq!(trace.len(), expected.len());
    for (index, (row, (_, position, expected))) in trace.iter().zip(&expected).enumerate() {
        assert_eq!(
            &sorted_when_threaded(row),
            &sorted_when_threaded(expected),
            "step {index}: {}",
            actions[position.saturating_sub(2)]
        );
    }
}

fn sorted_when_threaded(row: &Value) -> Value {
    let mut entries = row.as_array().unwrap().clone();
    let threaded =
        |entry: &Value| matches!(entry[0].as_str(), Some("paused" | "online" | "workerReady"));
    let mut slots: Vec<Value> = entries.iter().filter(|e| threaded(e)).cloned().collect();
    slots.sort_by_key(|entry| entry.to_string());
    let mut next = slots.into_iter();
    for entry in entries.iter_mut() {
        if threaded(entry) {
            *entry = next.next().unwrap();
        }
    }
    Value::Array(entries)
}

fn words(values: &[u32]) -> Vec<u8> {
    values
        .iter()
        .flat_map(|value| value.to_le_bytes())
        .collect()
}

fn get_state() -> Vec<u8> {
    words(&[0xedd4882a])
}

fn state(pts: u32) -> Vec<u8> {
    words(&[0xa56c2a3e, pts, 2, 3, 4, 5])
}

fn get_dialogs(folder: u32, limit: u32) -> Vec<u8> {
    words(&[0xa0f4cb4f, 2, folder, 0, 0, 0x7f3b18ea, limit, 0, 0])
}

fn get_filters() -> Vec<u8> {
    words(&[0xefd48c89])
}

fn not_modified(count: u32) -> Vec<u8> {
    words(&[0xf0e3e596, count])
}

fn filters() -> Vec<u8> {
    words(&[0x2ad93719, 0, 0x1cb5c415, 0])
}

fn session(number: u32, dc: u32, role: Value, usage: Value) -> Value {
    json!(["session", number, dc, role, usage, false])
}

fn main_session(dc: u32, usage: Value) -> Value {
    json!(["session", 1, dc, "main", usage, true])
}

fn started(dc: u32) -> Value {
    json!([
        ["activate"],
        main_session(dc, json!(null)),
        ["paused", 1, true],
        ["online", 1, false]
    ])
}

fn testing() -> (Vec<Value>, Value) {
    (vec![json!(["testing", {}])], started(2))
}

fn sent(index: usize, name: &str, payload: Vec<u8>, lead: bool) -> Value {
    json!(["request", index, 1, name, payload, lead, 0, false])
}

fn state_sent(index: usize) -> Value {
    sent(index, "updates.getState", get_state(), false)
}

fn ask(name: &str, options: Value) -> Value {
    json!(["request", name, "getState", options])
}

fn one(action: Value, event: Value) -> (Vec<Value>, Value) {
    (vec![action], json!([event]))
}

fn quiet(action: Value) -> (Vec<Value>, Value) {
    (vec![action], json!([]))
}

fn row(action: Value, row: Value) -> (Vec<Value>, Value) {
    (vec![action], row)
}

#[test]
fn the_main_session_is_paused_and_online_as_the_account_asks() {
    run(vec![
        testing(),
        one(json!(["keep", true]), json!(["paused", 1, false])),
        quiet(json!(["keep", true])),
        one(json!(["keep", false]), json!(["paused", 1, true])),
        one(json!(["online", true]), json!(["online", 1, true])),
        quiet(json!(["online", true])),
        one(json!(["addSink"]), json!(["sink", 1])),
        one(json!(["description"]), json!(["description", true])),
        row(json!(["release"]), json!([])),
    ]);
}

#[test]
fn only_the_first_request_that_asks_becomes_the_awaited_launch_lead() {
    run(vec![
        (
            vec![json!(["testing", {"lead": true, "dc": 4}])],
            json!([
                ["activate"],
                main_session(4, json!(null)),
                ["awaitLead", 1],
                ["paused", 1, true],
                ["online", 1, false]
            ]),
        ),
        one(ask("a", json!({})), state_sent(0)),
        one(
            ask("b", json!({"lead": true})),
            sent(1, "updates.getState", get_state(), true),
        ),
        one(ask("c", json!({"lead": true})), state_sent(2)),
    ]);
}

#[test]
fn a_request_delivers_its_answer_or_the_engine_error_and_cancels_when_disposed() {
    run(vec![
        testing(),
        one(ask("r", json!({})), state_sent(0)),
        one(json!(["startedId", "r", 0]), json!(["startedId", true])),
        row(
            json!(["reply", 0, state(1)]),
            json!([["value", "r", state(1)], ["completed", "r"]]),
        ),
        one(ask("s", json!({})), state_sent(1)),
        one(
            json!(["fail", 1, 420, "FLOOD"]),
            json!(["error", "s", 420, "FLOOD"]),
        ),
        one(ask("m", json!({})), state_sent(2)),
        one(
            json!(["mismatch", 2]),
            json!(["error", "m", 500, "TL_VERIFICATION_ERROR"]),
        ),
        one(ask("u", json!({})), state_sent(3)),
        one(json!(["reply", 3, [1, 2, 3, 4]]), json!(["unparsed", 3])),
        one(json!(["dispose", "u"]), json!(["cancelled", 3])),
        one(
            json!(["increasing", [0, 1, 2, 3]]),
            json!(["increasing", true]),
        ),
        one(
            json!(["metadata", 0]),
            json!(["metadata", "updates.getState", "updates.getState", false]),
        ),
    ]);
}

#[test]
fn acknowledgements_and_progress_are_delivered_only_when_asked_for() {
    let big = 3_000_000_000u64;
    run(vec![
        testing(),
        one(ask("i", json!({"info": 3})), state_sent(0)),
        row(
            json!(["ack", 0]),
            json!([["value", "i", ["acknowledged"]], ["acked", true]]),
        ),
        row(
            json!(["progress", 0, 0.5, big]),
            json!([
                ["value", "i", ["progress", 0.5, 2147483647]],
                ["progressed", true]
            ]),
        ),
        row(
            json!(["reply", 0, state(7)]),
            json!([["value", "i", ["result", state(7)]], ["completed", "i"]]),
        ),
        one(ask("j", json!({"info": 0})), state_sent(1)),
        one(json!(["ack", 1]), json!(["acked", true])),
        one(json!(["progress", 1, 0.5, 10]), json!(["progressed", true])),
        one(
            json!(["fail", 1, 400, "BAD"]),
            json!(["error", "j", 400, "BAD"]),
        ),
        one(ask("k", json!({"info": 1})), state_sent(2)),
        one(json!(["progress", 2, 0.5, 10]), json!(["progressed", true])),
        one(
            json!(["mismatch", 2]),
            json!(["error", "k", 500, "TL_VERIFICATION_ERROR"]),
        ),
        one(ask("p", json!({})), state_sent(3)),
        one(json!(["ack", 3]), json!(["acked", false])),
        one(
            json!(["progress", 3, 0.5, 10]),
            json!(["progressed", false]),
        ),
        one(ask("z", json!({"info": 3})), state_sent(4)),
        one(json!(["reply", 4, [1, 2, 3, 4]]), json!(["unparsed", 4])),
    ]);
}

fn asked(index: usize, context: Value, result: bool) -> (Vec<Value>, Value) {
    one(
        json!(["continue", index, context]),
        json!(["continue", result]),
    )
}

#[test]
fn a_request_keeps_retrying_unless_its_options_say_otherwise() {
    let reported = |context: Value, text: &str| {
        row(
            json!(["continue", 3, context]),
            json!([["floodWait", "d", text], ["continue", true]]),
        )
    };
    run(vec![
        testing(),
        one(ask("a", json!({})), state_sent(0)),
        asked(0, json!({"seconds": 5, "text": "FLOOD_WAIT_5"}), true),
        asked(0, json!({"server": 1}), true),
        one(ask("b", json!({"floodWait": false})), state_sent(1)),
        asked(1, json!({"seconds": 5, "text": "FLOOD_WAIT_5"}), false),
        asked(1, json!({"seconds": 0}), true),
        one(ask("c", json!({"failOnServer": true})), state_sent(2)),
        asked(2, json!({"server": 1}), false),
        asked(2, json!({"server": 0}), true),
        one(ask("d", json!({"floodCallback": true})), state_sent(3)),
        reported(
            json!({"seconds": 3, "text": "FLOOD_WAIT_3"}),
            "FLOOD_WAIT_3",
        ),
        reported(
            json!({"seconds": 0, "text": "FLOOD_PREMIUM_WAIT_0"}),
            "FLOOD_PREMIUM_WAIT_0",
        ),
        asked(3, json!({"seconds": 0, "text": "FLOOD_WAIT_0"}), true),
        asked(3, json!({"seconds": 9}), true),
    ]);
}

#[test]
fn a_request_depends_on_others_only_as_its_tag_says() {
    let depends = |first: usize, second: usize, result: Value| {
        one(
            json!(["depends", first, second]),
            json!(["depends", result]),
        )
    };
    run(vec![
        testing(),
        one(ask("p", json!({"tag": ["p", "none"]})), state_sent(0)),
        one(ask("q", json!({"tag": ["q", "p"]})), state_sent(1)),
        one(ask("n", json!({})), state_sent(2)),
        depends(1, 0, json!(true)),
        depends(0, 1, json!(false)),
        depends(1, 2, json!(false)),
        depends(2, 0, json!(null)),
        one(
            json!(["metadata", 1]),
            json!(["metadata", "updates.getState", "updates.getState", true]),
        ),
    ]);
}

fn batch_sent(first: usize, lead: bool) -> Value {
    json!([
        sent(first, "updates.getState", get_state(), lead),
        sent(first + 1, "messages.getDialogs", get_dialogs(0, 100), lead),
        sent(first + 2, "messages.getDialogs", get_dialogs(1, 20), lead),
        sent(first + 3, "messages.getDialogFilters", get_filters(), lead)
    ])
}

fn batch(name: &str, first: usize, lead: bool) -> (Vec<Value>, Value) {
    row(json!(["batch", name, 100, 20]), batch_sent(first, lead))
}

fn answer(index: usize, bytes: Vec<u8>, info: Value) -> (Vec<Value>, Value) {
    quiet(json!(["reply", index, bytes, info]))
}

fn finished(action: Value, name: &str, result: Value) -> (Vec<Value>, Value) {
    row(
        action,
        json!([["value", name, result], ["completed", name]]),
    )
}

#[test]
fn the_first_launch_batch_is_answered_only_when_both_pages_followed_its_state() {
    let depends = |first: usize, second: usize, result: bool| {
        one(
            json!(["depends", first, second]),
            json!(["depends", result]),
        )
    };
    run(vec![
        (
            vec![json!(["testing", {"lead": true}])],
            json!([
                ["activate"],
                main_session(2, json!(null)),
                ["awaitLead", 1],
                ["paused", 1, true],
                ["online", 1, false]
            ]),
        ),
        batch("b", 0, true),
        depends(1, 0, true),
        depends(2, 0, true),
        depends(2, 1, false),
        depends(3, 0, false),
        depends(0, 1, false),
        answer(3, filters(), json!({})),
        answer(1, not_modified(5), json!({"id": 11, "chained": 10})),
        answer(2, not_modified(6), json!({"id": 12, "chained": 10})),
        finished(
            json!(["reply", 0, state(9), {"id": 10}]),
            "b",
            json!([
                "answered",
                state(9),
                ["dialogs", not_modified(5)],
                ["dialogs", not_modified(6)],
                filters()
            ]),
        ),
        batch("c", 4, false),
        depends(5, 0, false),
        answer(4, state(9), json!({"id": 20})),
        answer(5, not_modified(5), json!({"id": 21})),
        answer(6, not_modified(6), json!({"id": 22, "chained": 19, "sends": 3})),
        finished(
            json!(["fail", 7, 400, "NO"]),
            "c",
            json!([
                "repeat",
                "the state answered under 20 (1 send); the root's page under 21 (1 send) unchained; the archive's page under 22 (3 sends) chained to 19"
            ]),
        ),
        batch("d", 8, false),
        answer(8, state(9), json!({"id": 30, "sends": 2})),
        quiet(json!(["fail", 9, 400, "X"])),
        answer(10, not_modified(6), json!({"id": 32, "chained": 30})),
        finished(
            json!(["fail", 11, 400, "NO"]),
            "d",
            json!([
                "answered",
                state(9),
                ["error", 400, "X"],
                ["dialogs", not_modified(6)],
                null
            ]),
        ),
        batch("e", 12, false),
        quiet(json!(["fail", 13, 400, "X"])),
        answer(14, not_modified(6), json!({"id": 42})),
        answer(15, filters(), json!({})),
        finished(
            json!(["reply", 12, state(9)]),
            "e",
            json!([
                "repeat",
                "the state answered under 0 (1 send); the root's page an error (400 X); the archive's page under 42 (1 send) unchained"
            ]),
        ),
    ]);
}

#[test]
fn a_failed_state_fails_the_batch_and_cancels_the_rest() {
    run(vec![
        testing(),
        batch("g", 0, false),
        row(
            json!(["fail", 0, 401, "AUTH"]),
            json!([
                ["error", "g", 401, "AUTH"],
                ["cancelled", 1],
                ["cancelled", 2],
                ["cancelled", 3]
            ]),
        ),
        quiet(json!(["reply", 1, not_modified(1)])),
        batch("h", 4, false),
        row(
            json!(["dispose", "h"]),
            json!([
                ["cancelled", 4],
                ["cancelled", 5],
                ["cancelled", 6],
                ["cancelled", 7]
            ]),
        ),
        batch("i", 8, false),
        one(json!(["reply", 8, [1, 2, 3, 4]]), json!(["unparsed", 8])),
        row(
            json!(["mismatch", 8]),
            json!([
                ["error", "i", 500, "TL_VERIFICATION_ERROR"],
                ["cancelled", 9],
                ["cancelled", 10],
                ["cancelled", 11]
            ]),
        ),
    ]);
}

#[test]
fn cdn_public_keys_of_the_datacenter_are_fetched_with_their_fingerprints() {
    let mut config = words(&[0x5725e40a, 0x1cb5c415, 2]);
    for (dc, key) in [(203u32, b"key-a"), (204, b"key-b")] {
        config.extend(words(&[0xc982eaba, dc]));
        config.push(5);
        config.extend_from_slice(key);
        config.extend([0, 0]);
    }
    let get_config = || words(&[0x52029342]);
    run(vec![
        testing(),
        one(
            json!(["publicKeys", 203]),
            sent(0, "help.getCdnConfig", get_config(), false),
        ),
        row(
            json!(["reply", 0, config]),
            json!([
                ["publicKeys", 203, [["key-a", FINGERPRINT_A]]],
                ["completed", "publicKeys"]
            ]),
        ),
        one(
            json!(["publicKeys", 5]),
            sent(1, "help.getCdnConfig", get_config(), false),
        ),
        row(
            json!(["fail", 1, 400, "X"]),
            json!([["publicKeys", 5, []], ["completed", "publicKeys"]]),
        ),
        quiet(json!(["keysAfterRelease", 203])),
    ]);
}

#[test]
fn proxy_changes_update_the_environment_and_drop_the_connection_status() {
    let mtp = json!({"host": "10.0.0.1", "port": 443, "secret": [1, 2, 3]});
    let socks = json!({"host": "10.0.0.2", "port": 1080, "user": "u", "password": "p"});
    let environment = |socks: Value| {
        (
            vec![json!(["environment"])],
            json!([[
                "environment",
                0,
                super::reference_platform(),
                0,
                false,
                "",
                null,
                null,
                socks
            ]]),
        )
    };
    let online = || one(json!(["state", {}]), json!(["status", "online", null]));
    run(vec![
        testing(),
        one(json!(["watchProxyId"]), json!(["proxyId", null])),
        one(json!(["status"]), json!(["status", "waiting"])),
        online(),
        row(
            json!(["proxy", mtp]),
            json!([
                ["status", "waiting"],
                [
                    "proxyId",
                    "NetworkContextProxyId(ip: \"10.0.0.1\", port: 443, secret: 3 bytes)"
                ]
            ]),
        ),
        environment(json!(["10.0.0.1", 443, null, null, [1, 2, 3]])),
        quiet(json!(["proxy", mtp])),
        online(),
        row(
            json!(["proxy", socks]),
            json!([["status", "waiting"], ["proxyId", null]]),
        ),
        environment(json!(["10.0.0.2", 1080, "u", "p", null])),
        online(),
        one(json!(["proxy", null]), json!(["status", "waiting"])),
        environment(json!(null)),
        online(),
        quiet(json!(["proxy", null])),
        quiet(json!(["proxy", {"host": "10.0.0.1", "port": 443, "secret": [1], "enabled": false}])),
    ]);
}

#[test]
fn the_connection_status_follows_the_main_session() {
    let becomes = |state: Value, status: Value| one(json!(["state", state]), status);
    run(vec![
        testing(),
        one(json!(["status"]), json!(["status", "waiting"])),
        quiet(json!(["state", {"connected": false, "available": false}])),
        becomes(json!({}), json!(["status", "online", null])),
        becomes(
            json!({"updating": true, "proxy": "p:1"}),
            json!(["status", "updating", "p:1"]),
        ),
        quiet(json!(["state", {"service": true, "proxy": "p:1"}])),
        becomes(
            json!({"service": true}),
            json!(["status", "updating", null]),
        ),
        becomes(
            json!({"connected": false, "issues": true, "proxy": "p:1"}),
            json!(["status", "connecting", "p:1", true]),
        ),
        becomes(
            json!({"connected": false, "available": false}),
            json!(["status", "waiting"]),
        ),
        one(
            json!(["mockStatus", "m"]),
            json!(["status", "updating", "m"]),
        ),
        quiet(json!(["mockStatus", null])),
        one(json!(["dropStatus"]), json!(["status", "waiting"])),
    ]);
}

#[test]
fn session_and_context_events_reach_the_account_callbacks() {
    run(vec![
        testing(),
        one(json!(["authorizationRequired"]), json!(["loggedOut"])),
        one(json!(["softReset"]), json!(["softAuthReset"])),
        row(
            json!(["unknownKey", 3, 77]),
            json!([["permanentKeyUnknown", 3, 77], ["loggedOut"]]),
        ),
    ]);
}

fn worker(
    name: &str,
    spec: Value,
    number: u32,
    dc: u32,
    role: Value,
    usage: Value,
    online: bool,
) -> (Vec<Value>, Value) {
    row(
        json!(["worker", name, spec]),
        json!([
            session(number, dc, role, usage),
            ["paused", number, true],
            ["online", number, online],
            ["workerReady", name]
        ]),
    )
}

#[test]
fn workers_keep_their_connection_while_any_keep_flag_applies_and_stop_when_released() {
    run(vec![
        testing(),
        worker(
            "w",
            json!({"kind": "download", "dc": 4, "media": true, "category": 2}),
            2,
            4,
            json!([2, true, false]),
            json!([8, 9, 10, 11]),
            false,
        ),
        one(json!(["explicit", true]), json!(["paused", 2, false])),
        one(json!(["explicit", false]), json!(["paused", 2, true])),
        row(
            json!(["keep", true]),
            json!([["paused", 1, false], ["paused", 2, false]]),
        ),
        row(
            json!(["keep", false]),
            json!([["paused", 1, true], ["paused", 2, true]]),
        ),
        quiet(json!(["background", true])),
        row(
            json!(["online", true]),
            json!([["online", 1, true], ["online", 2, true]]),
        ),
        one(json!(["workerInfo", "w"]), json!(["worker", 4, false])),
        one(json!(["releaseWorker", "w"]), json!(["stop", 2])),
        worker(
            "u",
            json!({"kind": "upload"}),
            3,
            2,
            json!([2, false, false]),
            json!([0, 1, 2, 3]),
            true,
        ),
        worker(
            "b",
            json!({"kind": "background"}),
            4,
            2,
            json!([2, false, false]),
            json!([0, 1, 2, 3]),
            true,
        ),
        worker(
            "c",
            json!({"kind": "download", "dc": 203, "media": true, "cdn": true, "category": 3}),
            5,
            203,
            json!([2, true, true]),
            json!([12, 13, 14, 15]),
            true,
        ),
        one(json!(["workerInfo", "c"]), json!(["worker", 203, true])),
    ]);
}

#[test]
fn a_removed_account_fails_pending_requests_and_refuses_later_ones() {
    run(vec![
        testing(),
        one(ask("a", json!({})), state_sent(0)),
        row(
            json!(["close"]),
            json!([
                ["cancelled", 0],
                ["error", "a", 400, "ACCOUNT_REMOVED"],
                ["closed", true]
            ]),
        ),
        quiet(ask("b", json!({}))),
        one(json!(["close"]), json!(["closed", true])),
    ]);
}

#[test]
fn the_network_closes_once_its_account_record_is_removed() {
    run(vec![
        testing(),
        (
            vec![json!(["watchRecord"]), json!(["closed"])],
            json!([["closed", false]]),
        ),
        (
            vec![json!(["removeRecord"]), json!(["closed"])],
            json!([["closed", true]]),
        ),
    ]);
}

#[test]
fn keychain_entries_are_archived_under_group_and_key() {
    let get = |key: &str| json!(["keychainGet", key]);
    let prefix = b"bplist00".to_vec();
    run(vec![
        one(
            json!(["keychain", "setNumber", "k", "g", 5]),
            json!(["keychainSet", "g:k", prefix]),
        ),
        row(
            json!(["keychain", "number", "k", "g"]),
            json!([get("g:k"), ["number", 5]]),
        ),
        one(json!(["keychain", "legacy", "g:k"]), json!(["legacy", 5])),
        one(
            json!(["keychain", "setDictionary", "d", "g", {"a": 1}]),
            json!(["keychainSet", "g:d", prefix]),
        ),
        row(
            json!(["keychain", "dictionary", "d", "g"]),
            json!([get("g:d"), ["dictionary", {"a": 1}]]),
        ),
        row(
            json!(["keychain", "number", "z", "g"]),
            json!([get("g:z"), ["number", null]]),
        ),
        row(
            json!(["keychain", "dictionary", "z", "g"]),
            json!([get("g:z"), ["dictionary", null]]),
        ),
        quiet(json!(["keychain", "setNil", "n", "g"])),
        row(
            json!(["keychain", "nilNumber"]),
            json!([["number", null], ["dictionary", null]]),
        ),
        one(
            json!(["keychain", "remove", "k", "g"]),
            json!(["keychainRemove", "g:k"]),
        ),
        row(
            json!(["keychain", "number", "k", "g"]),
            json!([get("g:k"), ["number", null]]),
        ),
    ]);
}

#[test]
fn backup_addresses_are_added_in_front_and_the_auth_key_and_clock_are_read_from_the_context() {
    run(vec![
        testing(),
        one(
            json!(["address", 2, "1.2.3.4", 443, null]),
            json!(["addresses", [["1.2.3.4", 443, null]]]),
        ),
        one(
            json!(["address", 2, "5.6.7.8", 80, [9]]),
            json!(["addresses", [["5.6.7.8", 80, [9]], ["1.2.3.4", 443, null]]]),
        ),
        one(json!(["authKey", null]), json!(["authKey", 0])),
        one(json!(["authKey", 42]), json!(["authKey", 42])),
        one(
            json!(["time", 1000.0]),
            json!(["time", 1000, true, true, true]),
        ),
    ]);
}

#[test]
fn a_speed_limit_toast_is_claimed_once_per_direction_and_period() {
    let claim = |direction: &str, granted: bool| {
        one(json!(["claim", direction]), json!(["claim", granted]))
    };
    let shown = |direction: &str| {
        one(
            json!(["speed", direction]),
            json!(["speedLimited", direction]),
        )
    };
    run(vec![
        testing(),
        quiet(json!(["watchSpeed"])),
        shown("upload"),
        shown("upload"),
        claim("upload", true),
        quiet(json!(["speed", "upload"])),
        claim("upload", false),
        shown("download"),
        claim("download", true),
        claim("download", false),
        quiet(json!(["resetSpeed"])),
        shown("upload"),
        claim("upload", true),
        quiet(json!(["speedInterval", 0.0])),
        shown("upload"),
        claim("upload", true),
        claim("upload", true),
    ]);
}

fn stats_file(length: usize, entries: &[(usize, i64)]) -> Vec<u8> {
    let mut data = vec![0u8; length];
    for (key, value) in entries {
        data[key * 8..key * 8 + 8].copy_from_slice(&value.to_le_bytes());
    }
    data
}

#[test]
fn usage_is_accumulated_per_category_and_reset_per_connection() {
    let zero = || json!([0, 0, 0, 0]);
    let stats = |reset: u32, image: Value, call: Value, wifi: bool, cellular: bool| {
        one(
            json!(["stats", reset]),
            json!([
                "stats",
                [zero(), image, zero(), zero(), zero(), call, zero(), zero()],
                wifi,
                cellular
            ]),
        )
    };
    run(vec![
        quiet(json!(["usage", 1, [1, 2, 3, 4]])),
        quiet(json!(["usage", 5, [10, 0, 0, 20]])),
        stats(0, json!([1, 2, 3, 4]), json!([10, 0, 0, 20]), false, false),
        one(
            json!(["usageFile"]),
            json!([
                "file",
                stats_file(192, &[(4, 1), (5, 2), (6, 3), (7, 4), (20, 10), (23, 20)])
            ]),
        ),
        stats(1, json!([1, 2, 0, 0]), json!([10, 0, 0, 0]), true, false),
        stats(2, zero(), zero(), true, true),
        one(json!(["statsEqual"]), json!(["statsEqual", true, false])),
    ]);
}

#[test]
fn a_retried_request_is_sent_again_after_an_error() {
    run(vec![
        testing(),
        one(json!(["retry", "a", false]), state_sent(0)),
        one(json!(["fail", 0, 500, "X"]), state_sent(1)),
        row(
            json!(["reply", 1, state(3)]),
            json!([["value", "a", state(3)], ["completed", "a"]]),
        ),
        one(json!(["retry", "b", true]), state_sent(2)),
        one(json!(["fail", 2, 500, "X"]), state_sent(3)),
        row(
            json!(["reply", 3, state(4)]),
            json!([["value", "b", state(4)], ["completed", "b"]]),
        ),
        one(json!(["retry", "c", true]), state_sent(4)),
        row(
            json!(["fail", 4, 420, "FROZEN_METHOD_INVALID"]),
            json!([["value", "c", null], ["completed", "c"]]),
        ),
    ]);
}

fn loaded() -> Vec<Value> {
    [
        "temp:globalTimeDifference",
        "persistent:datacenterAddressSetById",
        "persistent:authTokenById",
        "ephemeral:datacenterPublicKeysById",
        "persistent:datacenterAuthInfoById",
    ]
    .iter()
    .map(|key| json!(["keychainGet", key]))
    .collect()
}

fn initialized(dc: u32) -> Value {
    let mut events = loaded();
    events.extend([
        json!(["activate"]),
        main_session(dc, json!([0, 1, 2, 3])),
        json!(["paused", 1, true]),
        json!(["online", 1, false]),
    ]);
    Value::Array(events)
}

fn seeds(rows: [Vec<&str>; 6]) -> Value {
    Value::Array(
        rows.iter()
            .enumerate()
            .map(|(index, ips)| {
                let ips: Vec<Value> = ips.iter().map(|ip| json!([ip, 443])).collect();
                json!(["seed", index + 1, ips])
            })
            .collect(),
    )
}

fn system_code(value: f64) -> Vec<u8> {
    let mut data = words(&[0x99c1d49d, 0x1cb5c415, 1, 0xc0de1bd9]);
    data.extend([1, b'a', 0, 0]);
    data.extend(words(&[0x2be0dfa4]));
    data.extend(value.to_le_bytes());
    data
}

#[test]
fn a_new_network_takes_its_environment_and_seed_addresses_from_its_arguments() {
    let environment = |code: f64| {
        (
            vec![
                json!(["awaitSystemCode", system_code(code)]),
                json!(["sleep", 0.2]),
                json!(["environment"]),
            ],
            json!([[
                "environment",
                7,
                "cat",
                240,
                true,
                "de",
                "h.example",
                system_code(code),
                ["10.0.0.1", 443, null, null, [1, 2, 3]]
            ]]),
        )
    };
    run(vec![
        (
            vec![json!(["initialize", {
                "language": "de",
                "appData": "{\"a\":1}",
                "proxy": {"host": "10.0.0.1", "port": 443, "secret": [1, 2, 3]},
                "settings": {"backupHost": "h.example", "experimental": false}
            }])],
            initialized(2),
        ),
        environment(1.0),
        one(
            json!(["features"]),
            json!(["features", false, false, false, 2, false, true, false, false, false]),
        ),
        row(
            json!(["seeds"]),
            seeds([
                vec!["149.154.175.50", "2001:b28:f23d:f001::a"],
                vec!["149.154.167.50", "95.161.76.100", "2001:67c:4e8:f002::a"],
                vec!["149.154.175.100", "2001:b28:f23d:f003::a"],
                vec!["149.154.167.91", "2001:67c:4e8:f004::a"],
                vec!["149.154.171.5", "2001:b28:f23f:f005::a"],
                vec![],
            ]),
        ),
        quiet(json!(["appData", "{\"a\":2}"])),
        environment(2.0),
        quiet(json!(["appData", "{\"a\":2}"])),
        quiet(json!(["appData", "x"])),
        quiet(json!(["appData", "5"])),
        quiet(json!(["appData", null])),
        environment(2.0),
    ]);
}

#[test]
fn a_main_network_verifies_requests_and_applies_the_server_configuration() {
    let records = super::reference_platform() == "ios";
    let claim = || one(json!(["claim", "upload"]), json!(["claim", true]));
    run(vec![
        quiet(json!(["telemetryDirectory", "make"])),
        (
            vec![json!(["initialize", {
                "supplementary": false,
                "testing": true,
                "dc": 1,
                "beta": true,
                "timers": true,
                "countRequests": true,
                "lead": true,
                "verification": {"n": "tok"},
                "appConfig": "{\"ios_killswitch_disable_downloadv2\":1,\"upload_premium_speedup_notify_period\":0}"
            }])],
            leading(initialized(1)),
        ),
        one(
            json!(["telemetryDirectory", "check", records]),
            json!(["telemetryDirectory", records]),
        ),
        one(
            json!(["environment"]),
            json!(["environment", 7, "cat", 240, false, "en", null, null, null]),
        ),
        one(
            json!(["features"]),
            json!(["features", false, true, records, 1, true, true, true, true, true]),
        ),
        row(
            json!(["seeds"]),
            seeds([
                vec!["149.154.175.10"],
                vec!["149.154.167.40"],
                vec!["149.154.175.117"],
                vec![],
                vec![],
                vec![],
            ]),
        ),
        one(json!(["verify", "n"]), json!(["verified", "tok"])),
        one(
            json!(["recaptcha", "m", "k"]),
            json!(["verified", "solved:m:k"]),
        ),
        claim(),
        claim(),
        one(ask("r", json!({})), state_sent(0)),
        row(
            json!(["reply", 0, state(1)]),
            json!([["value", "r", state(1)], ["completed", "r"]]),
        ),
        quiet(json!(["appData", null])),
        (
            vec![
                json!(["appData", "{\"a\":3}"]),
                json!(["awaitSystemCode", system_code(3.0)]),
                json!(["environment"]),
            ],
            json!([[
                "environment",
                7,
                "cat",
                240,
                false,
                "en",
                null,
                system_code(3.0),
                null
            ]]),
        ),
        one(json!(["online", true]), json!(["online", 1, true])),
        one(json!(["keep", true]), json!(["paused", 1, false])),
        one(json!(["addSink"]), json!(["sink", 1])),
        row(
            json!(["worker", "w", {"kind": "upload"}]),
            json!([
                ["session", 2, 1, [1, false, false], [0, 1, 2, 3], false],
                ["paused", 2, false],
                ["online", 2, true],
                ["workerReady", "w"]
            ]),
        ),
        one(json!(["releaseWorker", "w"]), json!(["stop", 2])),
    ]);
}

fn leading(events: Value) -> Value {
    let mut events = events.as_array().unwrap().clone();
    let position = events
        .iter()
        .position(|event| event[0] == "session")
        .unwrap();
    events.insert(position + 1, json!(["awaitLead", 1]));
    Value::Array(events)
}
