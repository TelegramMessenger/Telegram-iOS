use serde_json::{json, Value};

const DIALOGS: &str = "messages.getDialogs";
const PINNED: &str = "messages.getPinnedDialogs";
const STATE: &str = "updates.getState";
const DIFFERENCE: &str = "updates.getDifference";
const FILTERS: &str = "messages.getDialogFilters";
const HOLE_PEER_ID: i64 = (i32::MAX as i64) << 32;

fn words(values: &[u32]) -> Vec<u8> {
    values
        .iter()
        .flat_map(|value| value.to_le_bytes())
        .collect()
}

fn text(value: &str) -> Vec<u8> {
    let mut result = vec![u8::try_from(value.len()).unwrap()];
    result.extend(value.bytes());
    result.resize(result.len().next_multiple_of(4), 0);
    result
}

fn vector(values: Vec<Vec<u8>>) -> Vec<u8> {
    let mut result = words(&[0x1cb5c415, values.len() as u32]);
    result.extend(values.into_iter().flatten());
    result
}

fn peer(id: i64) -> Vec<u8> {
    [words(&[0x59511722]), id.to_le_bytes().to_vec()].concat()
}

fn page_body(chat: Option<(i64, u32, u32, &str)>, folder: Option<u32>) -> Vec<u8> {
    let mut dialogs = Vec::new();
    let mut messages = Vec::new();
    let mut users = Vec::new();
    if let Some(folder) = folder {
        dialogs.push(
            [
                words(&[0x71bd134c, 0, 0xff544e65, 0, folder]),
                text("Folder"),
                peer(200),
                words(&[0, 0, 0, 0, 0]),
            ]
            .concat(),
        );
    }
    if let Some((id, top, date, body)) = chat {
        dialogs.push(
            [
                words(&[0xfc89f7f3, 0]),
                peer(id),
                words(&[top, top, 0, 0, 0, 0, 0, 0x99622c0c, 0]),
            ]
            .concat(),
        );
        messages.push(
            [
                words(&[0xf901a47e, 0, 0, top]),
                peer(id),
                words(&[date]),
                text(body),
            ]
            .concat(),
        );
        users.push(
            [
                words(&[0xb1b8cc83, 3, 0]),
                id.to_le_bytes().to_vec(),
                (id + 1000).to_le_bytes().to_vec(),
                text("Peer"),
            ]
            .concat(),
        );
    }
    [
        vector(dialogs),
        vector(messages),
        vector(vec![]),
        vector(users),
    ]
    .concat()
}

fn dialogs(chat: Option<(i64, u32, u32, &str)>, folder: Option<u32>) -> Vec<u8> {
    [words(&[0x2dfdd993, 0]), page_body(chat, folder)].concat()
}

fn root(folder: Option<u32>) -> Value {
    json!(dialogs(Some((200, 10, 7200, "root")), folder))
}

fn archive() -> Value {
    json!(dialogs(Some((201, 7, 7199, "archive")), None))
}

fn empty() -> Value {
    json!(dialogs(None, None))
}

fn pinned() -> Value {
    json!([
        words(&[0xa749f3e5, 0]),
        page_body(None, None),
        words(&[0xa56c2a3e, 100, 5, 7200, 10, 0]),
    ]
    .concat())
}

fn error(code: i32) -> Value {
    json!({"code": code, "text": "SCRIPTED_RPC_ERROR"})
}

fn reply(method: &str, values: Vec<Value>) -> Value {
    json!({"op": "reply", "method": method, "values": values})
}

fn fill(group: i32) -> Value {
    json!({"op": "fill", "group": group})
}

fn manage(pause: f64) -> Value {
    json!({"op": "manage", "pause": pause})
}

fn authorize() -> Value {
    json!({"op": "authorize", "state": [100, 5, 7200, 10]})
}

fn snapshot() -> Value {
    json!({"op": "snapshot", "messages": [[200, 10], [201, 7]]})
}

fn wait_for_archive() -> Value {
    json!({"op": "wait", "message": [201, 7]})
}

fn stop() -> Value {
    json!({"op": "stop"})
}

fn run(methods: &[&str], steps: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    let result = crate::common::batch(
        "linked-archive_recovery",
        &[json!({"methods": methods, "steps": steps})],
    )
    .pop()
    .unwrap();
    let trace = result.as_array().expect("archive observation steps");
    assert_eq!(trace.len(), steps.len());
    trace.clone()
}

fn top_holes() -> Value {
    json!([[], [[HOLE_PEER_ID, 1, i32::MAX - 1]]])
}

fn assert_pending(snapshot: &Value) {
    assert_eq!(snapshot["key"], 61);
    assert_eq!(snapshot["note"], true);
    assert_eq!(snapshot["holes"], top_holes());
    assert_eq!(snapshot["chats"], json!([[200], [HOLE_PEER_ID]]));
    assert_eq!(snapshot["messages"], json!(["root", null]));
}

fn assert_recovered(snapshot: &Value) {
    assert_eq!(snapshot["note"], false);
    assert_eq!(snapshot["holes"], json!([[], []]));
    assert_eq!(snapshot["chats"], json!([[200], [201]]));
    assert_eq!(snapshot["messages"], json!(["root", "archive"]));
}

fn requests(snapshot: &Value, method: &str) -> Vec<Value> {
    snapshot["requests"]
        .as_array()
        .unwrap()
        .iter()
        .filter(|row| row[0] == method)
        .map(|row| json!([row[1], row[2]]))
        .collect()
}

fn get_dialogs(folder: u32, limit: u32, flags: u32, retry_in_transport: bool) -> Value {
    json!([
        words(&[0xa0f4cb4f, flags, folder, 0, 0, 0x7f3b18ea, limit, 0, 0]),
        retry_in_transport
    ])
}

fn main_page(legacy: bool) -> Value {
    get_dialogs(0, 50, 2, legacy)
}

fn referenced_folder(group: u32) -> Value {
    get_dialogs(group, 32, 2, false)
}

fn archive_probe() -> Value {
    get_dialogs(1, 100, 2, false)
}

fn archive_fill(legacy: bool) -> Value {
    get_dialogs(1, 100, 3, legacy)
}

#[test]
fn legacy_root_fill_leaves_out_the_archive_then_recovers_it_after_reopening_postbox() {
    let trace = run(
        &[DIALOGS, PINNED],
        vec![
            authorize(),
            json!({"op": "hole", "group": 1, "remove": true}),
            reply(DIALOGS, vec![root(Some(1)), error(500), error(-500)]),
            reply(PINNED, vec![pinned()]),
            fill(0),
            snapshot(),
            json!({"op": "reopen"}),
            snapshot(),
            reply(DIALOGS, vec![error(503), error(599), archive(), archive()]),
            reply(PINNED, vec![pinned()]),
            manage(0.06),
            wait_for_archive(),
            stop(),
            snapshot(),
        ],
    );
    assert_eq!(trace[4], true);
    assert_pending(&trace[5]);
    assert_eq!(
        requests(&trace[5], DIALOGS),
        [main_page(true), referenced_folder(1), referenced_folder(1)]
    );
    assert_eq!(trace[6], true, "the previous Postbox was released");
    assert_pending(&trace[7]);
    assert_eq!(trace[11], true);
    assert_recovered(&trace[13]);
    assert_eq!(
        requests(&trace[13], DIALOGS),
        [
            main_page(true),
            referenced_folder(1),
            referenced_folder(1),
            archive_probe(),
            archive_probe(),
            archive_probe(),
            archive_fill(true)
        ]
    );
    assert_eq!(
        requests(&trace[13], PINNED),
        [
            json!([words(&[0xd6b94df2, 0]), true]),
            json!([words(&[0xd6b94df2, 1]), true])
        ]
    );
}

#[test]
fn legacy_root_fill_keeps_an_answered_archive_and_does_not_probe_it() {
    for folder in [None, Some(1)] {
        let mut pages = vec![root(folder)];
        let mut expected = vec![main_page(true)];
        if folder.is_some() {
            pages.extend([error(500), archive()]);
            expected.extend([referenced_folder(1), referenced_folder(1)]);
        }
        let trace = run(
            &[DIALOGS],
            vec![
                authorize(),
                reply(DIALOGS, pages),
                reply(PINNED, vec![pinned()]),
                fill(0),
                manage(0.05),
                json!({"op": "wait", "requests": expected.len() + 1, "timeout": 0.25}),
                stop(),
                snapshot(),
            ],
        );
        assert_eq!(trace[3], true);
        assert_eq!(trace[5], false);
        assert_eq!(trace[7]["note"], false);
        assert_eq!(trace[7]["messages"][0], "root");
        assert_eq!(
            trace[7]["chats"][1],
            if folder.is_some() {
                json!([201])
            } else {
                json!([])
            }
        );
        assert_eq!(requests(&trace[7], DIALOGS), expected);
    }
}

#[test]
fn only_an_archive_page_can_set_or_clear_the_note_during_a_hole_fill() {
    let trace = run(
        &[DIALOGS],
        vec![
            authorize(),
            reply(DIALOGS, vec![root(Some(2)), error(503), error(503)]),
            reply(PINNED, vec![pinned()]),
            fill(0),
            snapshot(),
            json!({"op": "note", "value": true}),
            json!({"op": "hole", "group": 0}),
            reply(DIALOGS, vec![root(None)]),
            reply(PINNED, vec![pinned()]),
            fill(0),
            snapshot(),
            json!({"op": "hole", "group": 0}),
            reply(DIALOGS, vec![root(Some(1)), archive()]),
            reply(PINNED, vec![pinned()]),
            fill(0),
            snapshot(),
            json!({"op": "note", "value": true}),
            reply(DIALOGS, vec![empty()]),
            reply(PINNED, vec![pinned()]),
            fill(1),
            snapshot(),
        ],
    );
    for index in [3, 9, 14, 19] {
        assert_eq!(trace[index], true, "fill {index}");
    }
    assert_eq!(trace[4]["note"], false);
    assert_eq!(trace[4]["holes"], json!([[], []]));
    assert_eq!(trace[4]["messages"], json!(["root", null]));
    assert_eq!(
        requests(&trace[4], DIALOGS),
        [main_page(true), referenced_folder(2), referenced_folder(2)]
    );
    assert_eq!(trace[10]["note"], true);
    assert_eq!(trace[10]["holes"], json!([[], []]));
    assert_eq!(trace[10]["chats"], json!([[200], []]));
    assert_eq!(trace[10]["messages"], json!(["root", null]));
    assert_eq!(trace[15]["note"], false);
    assert_eq!(trace[15]["messages"], json!(["root", "archive"]));
    assert_eq!(trace[20]["note"], false);
    assert_eq!(trace[20]["holes"], json!([[], []]));
}

#[test]
fn a_core_list_attempt_propagates_non_server_errors_and_leaves_out_exhausted_archive_5xx() {
    for (code, retries) in [
        (-501, false),
        (-500, true),
        (499, false),
        (500, true),
        (599, true),
        (600, false),
    ] {
        let trace = run(
            &[DIALOGS],
            vec![
                authorize(),
                reply(DIALOGS, vec![root(Some(1)), error(code), error(code)]),
                reply(PINNED, vec![pinned()]),
                json!({"op": "attempt", "group": 0}),
                snapshot(),
            ],
        );
        let mut expected = vec![main_page(false), referenced_folder(1)];
        if retries {
            expected.push(referenced_folder(1));
        }
        assert_eq!(
            trace[3],
            if retries {
                json!(["page", true, [200]])
            } else {
                json!(["error", code, "SCRIPTED_RPC_ERROR"])
            },
            "error {code}"
        );
        assert_eq!(requests(&trace[4], DIALOGS), expected, "error {code}");
        assert_eq!(trace[4]["note"], false, "fetch alone does not write");
    }

    let trace = run(
        &[DIALOGS],
        vec![
            authorize(),
            reply(DIALOGS, vec![error(500)]),
            reply(PINNED, vec![pinned()]),
            json!({"op": "attempt", "group": 1}),
            snapshot(),
        ],
    );
    assert_eq!(trace[3], json!(["error", 500, "SCRIPTED_RPC_ERROR"]));
    assert_eq!(requests(&trace[4], DIALOGS), [archive_fill(false)]);
}

#[test]
fn archive_probe_grows_and_caps_its_waits_then_stops_when_the_note_is_cleared() {
    let trace = run(
        &[DIALOGS],
        vec![
            authorize(),
            reply(
                DIALOGS,
                vec![error(500), error(400), error(-500), error(599), archive()],
            ),
            json!({"op": "probe", "pause": 0.12, "maxPause": 0.25}),
            json!({"op": "wait", "phases": 1}),
            json!({"op": "clock"}),
            json!({"op": "note", "value": true}),
            json!({"op": "wait", "phases": 2}),
            json!({"op": "note", "value": true}),
            json!({"op": "wait", "phases": 3}),
            snapshot(),
            json!({"op": "note", "value": false}),
            json!({"op": "wait", "phases": 4}),
            snapshot(),
        ],
    );
    for index in [3, 6, 8, 11] {
        assert_eq!(trace[index], true, "wait {index}");
    }
    let answered = &trace[9];
    assert_eq!(answered["phases"], json!(["no", "waiting", "answers"]));
    assert_pending_without_chats(answered);
    assert_eq!(requests(answered, DIALOGS), vec![archive_probe(); 5]);
    let mut times = vec![trace[4].as_f64().unwrap()];
    times.extend(
        answered["requests"]
            .as_array()
            .unwrap()
            .iter()
            .map(|row| row[3].as_f64().unwrap()),
    );
    for (interval, lower_bound) in times.windows(2).zip([0.12, 0.12, 0.24, 0.25, 0.25]) {
        assert!(
            interval[1] - interval[0] >= lower_bound - 0.035,
            "{times:?}"
        );
    }
    assert!(times[5] - times[4] < 0.46, "{times:?}");
    assert_eq!(
        trace[12]["phases"],
        json!(["no", "waiting", "answers", "no"])
    );
    assert_eq!(trace[12]["note"], false);
    assert_eq!(requests(&trace[12], DIALOGS), vec![archive_probe(); 5]);
}

fn assert_pending_without_chats(snapshot: &Value) {
    assert_eq!(snapshot["note"], true);
    assert_eq!(
        snapshot["holes"],
        json!([[[HOLE_PEER_ID, 1, i32::MAX - 1]], []])
    );
    assert_eq!(snapshot["chats"], json!([[HOLE_PEER_ID], []]));
    assert_eq!(snapshot["messages"], json!([null, null]));
}

#[test]
fn filters_do_not_trigger_a_fill_while_waiting_for_the_archive_probe() {
    let trace = run(
        &[DIALOGS],
        vec![
            authorize(),
            reply(DIALOGS, vec![root(Some(1)), error(500), error(500)]),
            reply(PINNED, vec![pinned()]),
            fill(0),
            json!({"op": "filters"}),
            manage(30.0),
            json!({"op": "wait", "requests": 4, "timeout": 0.3}),
            stop(),
            snapshot(),
        ],
    );
    assert_eq!(trace[3], true);
    assert_eq!(trace[6], false);
    assert_pending(&trace[8]);
    assert_eq!(
        requests(&trace[8], DIALOGS),
        [main_page(true), referenced_folder(1), referenced_folder(1)]
    );
}

#[test]
fn a_new_root_hole_preempts_an_archive_fill_that_started_after_the_probe() {
    let trace = run(
        &[DIALOGS],
        vec![
            authorize(),
            json!({"op": "note", "value": true}),
            json!({"op": "hole", "group": 0, "remove": true}),
            json!({"op": "filters"}),
            reply(
                DIALOGS,
                vec![archive(), json!({"hold": "obsolete", "data": empty()})],
            ),
            reply(PINNED, vec![pinned(), pinned(), pinned()]),
            manage(0.05),
            json!({"op": "wait", "requests": 2}),
            reply(DIALOGS, vec![root(None), archive()]),
            json!({"op": "hole", "group": 0}),
            json!({"op": "wait", "message": [200, 10]}),
            wait_for_archive(),
            json!({"op": "release", "name": "obsolete"}),
            stop(),
            snapshot(),
        ],
    );
    for index in [7, 10, 11] {
        assert_eq!(trace[index], true, "wait {index}");
    }
    assert_recovered(&trace[14]);
    assert_eq!(
        requests(&trace[14], DIALOGS),
        [
            archive_probe(),
            archive_fill(true),
            main_page(true),
            archive_fill(true)
        ]
    );
}

#[test]
fn a_reset_records_the_left_out_archive_and_a_later_reset_clears_it() {
    let trace = run(
        &[DIALOGS],
        vec![
            authorize(),
            reply(
                DIALOGS,
                vec![root(Some(1)), error(500), error(500), root(None)],
            ),
            reply(PINNED, vec![pinned(), pinned()]),
            json!({"op": "reset", "pts": 140}),
            snapshot(),
            json!({"op": "reset", "pts": 160}),
            snapshot(),
        ],
    );
    assert_eq!(trace[3], true);
    assert_pending(&trace[4]);
    assert_eq!(trace[4]["state"], json!([140, 5, 7200, 10]));
    assert_eq!(trace[5], true);
    assert_eq!(trace[6]["note"], false);
    assert_eq!(trace[6]["holes"], top_holes());
    assert_eq!(trace[6]["state"], json!([160, 5, 7200, 10]));
    assert_eq!(
        requests(&trace[6], DIALOGS),
        [
            main_page(true),
            referenced_folder(1),
            referenced_folder(1),
            main_page(true)
        ]
    );
}

#[test]
fn the_first_launch_batch_commits_the_root_on_an_archive_error_and_recovers_on_core() {
    for variant in ["core", "oneMachine"] {
        check_first_launch(variant);
    }
}

fn check_first_launch(variant: &str) {
    for code in [400, 500, -500] {
        let retry = code != 400;
        let trace = run(
            &[STATE, DIALOGS, FILTERS, DIFFERENCE, PINNED],
            vec![
                json!({"op": "authorize", "state": null}),
                reply(
                    STATE,
                    vec![json!({"data": words(&[0xa56c2a3e, 300, 5, 7200, 20, 0]), "id": 1000})],
                ),
                reply(
                    DIALOGS,
                    vec![
                        json!({"data": root(None), "id": 1004, "after": 1000}),
                        error(code),
                    ],
                ),
                reply(FILTERS, vec![json!(words(&[0x2ad93719, 0, 0x1cb5c415, 0]))]),
                reply(DIFFERENCE, vec![json!(words(&[0x5d75a138, 7205, 20]))]),
                json!({"op": "launch", "variant": variant}),
                json!({"op": "wait", "updating": false, "message": [200, 10]}),
                snapshot(),
                reply(DIALOGS, vec![error(500), archive(), archive()]),
                reply(PINNED, vec![pinned()]),
                manage(0.05),
                if retry {
                    wait_for_archive()
                } else {
                    json!({"op": "wait", "requests": 6, "timeout": 0.25})
                },
                stop(),
                snapshot(),
            ],
        );
        assert_eq!(trace[5], true, "enabled Lean core");
        assert_eq!(trace[6], true, "first launch, archive error {code}");
        let launched = &trace[7];
        assert_eq!(launched["state"], json!([300, 5, 7205, 20]), "{variant}");
        assert_eq!(launched["key"], 61);
        assert_eq!(launched["chats"], json!([[200], [HOLE_PEER_ID]]));
        assert_eq!(requests(launched, PINNED), Vec::<Value>::new());
        assert_eq!(
            requests(launched, DIFFERENCE),
            [json!([words(&[0x19c2f763, 1, 300, 10000, 7200, 5]), true])]
        );
        assert_eq!(launched["messages"], json!(["root", null]));
        assert_eq!(launched["holes"], top_holes());
        assert_eq!(launched["note"], retry, "archive error {code}");
        assert_eq!(
            requests(launched, STATE),
            [json!([words(&[0xedd4882a]), true])]
        );
        assert_eq!(
            requests(launched, FILTERS),
            [json!([words(&[0xefd48c89]), true])]
        );
        let batch_pages = [main_page(true), referenced_folder(1)];
        assert_eq!(requests(launched, DIALOGS), batch_pages);
        assert_eq!(trace[11], retry, "recovery, archive error {code}");
        let after = &trace[13];
        assert_eq!(after["state"], launched["state"]);
        for method in [STATE, FILTERS, DIFFERENCE] {
            assert_eq!(requests(after, method), requests(launched, method));
        }
        if retry {
            assert_eq!(
                requests(after, PINNED),
                [json!([words(&[0xd6b94df2, 1]), true])]
            );
            assert_recovered(&trace[13]);
            let mut expected = batch_pages.to_vec();
            expected.extend([archive_probe(), archive_probe(), archive_fill(false)]);
            assert_eq!(requests(&trace[13], DIALOGS), expected);
        } else {
            assert_eq!(requests(after, PINNED), Vec::<Value>::new());
            assert_eq!(after["chats"], launched["chats"]);
            assert_eq!(after["holes"], launched["holes"]);
            assert_eq!(trace[13]["note"], false);
            assert_eq!(trace[13]["messages"], json!(["root", null]));
            assert_eq!(requests(&trace[13], DIALOGS), batch_pages);
        }
    }
}
