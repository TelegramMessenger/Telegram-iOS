use serde_json::{json, Value};

const READ: &str = "messages.readMessageContents";
const CHANNEL_READ: &str = "channels.readMessageContents";
const FOLDERS: &str = "folders.editPeerFolders";
const SEEN: &str = "messages.readFeaturedStickers";
const RECENT: &str = "messages.saveRecentSticker";
const RECENT_PULL: &str = "messages.getRecentStickers";

fn words(parts: &[u32]) -> Vec<u8> {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn long(value: i64) -> Vec<u8> {
    value.to_le_bytes().to_vec()
}

fn hex(data: &[u8]) -> String {
    data.iter().map(|x| format!("{x:02x}")).collect()
}

fn ints(values: &[u32]) -> Vec<u8> {
    [words(&[0x1cb5_c415, values.len() as u32]), words(values)].concat()
}

fn read(ids: &[u32]) -> String {
    hex(&[words(&[0x36a7_3f77]), ints(ids)].concat())
}

fn channel_read(channel: i64, ids: &[u32]) -> String {
    hex(&[
        words(&[0xeab5_dc38, 0xf35a_ec28]),
        long(channel),
        long(channel + 2000),
        ints(ids),
    ]
    .concat())
}

fn affected(pts: u32, count: u32) -> Vec<u8> {
    words(&[0x84d1_9185, pts, count])
}

fn yes() -> Vec<u8> {
    words(&[0x9972_75b5])
}

fn user_folder(user: i64, folder: u32) -> Vec<u8> {
    [
        words(&[0xfbd2_c296, 0xdde8_a54c]),
        long(user),
        long(user + 1000),
        words(&[folder]),
    ]
    .concat()
}

fn channel_folder(channel: i64, folder: u32) -> Vec<u8> {
    [
        words(&[0xfbd2_c296, 0x27bc_bbfc]),
        long(channel),
        long(channel + 2000),
        words(&[folder]),
    ]
    .concat()
}

fn folders(records: &[Vec<u8>]) -> String {
    hex(&[
        words(&[0x6847_d0ab, 0x1cb5_c415, records.len() as u32]),
        records.concat(),
    ]
    .concat())
}

fn difference_empty() -> Vec<u8> {
    words(&[0x5d75_a138, 7200, 1])
}

fn no_updates() -> Vec<u8> {
    words(&[
        0x74ae_4240,
        0x1cb5_c415,
        0,
        0x1cb5_c415,
        0,
        0x1cb5_c415,
        0,
        7200,
        0,
    ])
}

fn run(replies: Value, methods: &[&str], actions: Vec<Value>) -> Value {
    super::require_linked_backend();
    let input = json!({"replies": replies, "methods": methods, "actions": actions});
    crate::common::batch("linked-synch_outbox", &[input])
        .pop()
        .unwrap()
}

#[test]
fn consumed_contents_are_reported_to_the_method_of_the_peer_namespace_and_advance_pts() {
    let out = run(
        json!({
            READ: [affected(3, 2), affected(4, 1)],
            CHANNEL_READ: [yes()],
        }),
        &[READ, CHANNEL_READ],
        vec![
            json!(["peer", ["channel", 13]]),
            json!(["start", "loop", "consume", false]),
            json!(["consumeRaw", ["user", 11], [101, 102]]),
            json!(["waitLog", "consume", 0]),
            json!(["pts", 3]),
            json!(["consume", [[["group", 12], 201]]]),
            json!(["waitLog", "consume", 0]),
            json!(["pts", 4]),
            json!(["consume", [[["channel", 13], 301]]]),
            json!(["waitLog", "consume", 0]),
            json!(["consume", [[["channel", 14], 401]]]),
            json!(["waitLog", "consume", 0]),
            json!(["consume", [[["secret", 5], 501]]]),
            json!(["waitLog", "consume", 0]),
            json!(["pts", 4]),
        ],
    );
    assert_eq!(
        out,
        json!({
            "trace": [["log", true], 3, ["log", true], 4, ["log", true], ["log", true], ["log", true], 4],
            "requests": {
                READ: [read(&[101, 102]), read(&[201])],
                CHANNEL_READ: [channel_read(13, &[301])],
            }
        })
    );
}

#[test]
fn a_refused_read_drops_the_operation_and_a_server_failure_is_asked_again() {
    let out = run(
        json!({
            READ: ["MESSAGE_ID_INVALID", [500, "INTERNAL"], affected(9, 8)],
            CHANNEL_READ: ["CHANNEL_PRIVATE"],
        }),
        &[READ, CHANNEL_READ],
        vec![
            json!(["peer", ["channel", 13]]),
            json!(["start", "loop", "consume", false]),
            json!(["consume", [[["user", 11], 1]]]),
            json!(["waitLog", "consume", 0]),
            json!(["pts", 1]),
            json!(["consume", [[["channel", 13], 2]]]),
            json!(["waitLog", "consume", 0]),
            json!(["consume", [[["user", 11], 3]]]),
            json!(["waitLog", "consume", 0]),
            json!(["pts", 9]),
        ],
    );
    assert_eq!(
        out,
        json!({
            "trace": [["log", true], 1, ["log", true], ["log", true], 9],
            "requests": {
                READ: [read(&[1]), read(&[3]), read(&[3])],
                CHANNEL_READ: [channel_read(13, &[2])],
            }
        })
    );
}

#[test]
fn only_the_oldest_read_of_a_peer_runs_and_a_removed_operation_is_abandoned() {
    let out = run(
        json!({}),
        &[READ],
        vec![
            json!(["consumeRaw", ["user", 11], [1]]),
            json!(["consumeRaw", ["user", 11], [2]]),
            json!(["consumeRaw", ["user", 12], [3]]),
            json!(["start", "loop", "consume", false]),
            json!(["waitRequests", READ, 2]),
            json!(["sleep", 100]),
            json!(["count", READ]),
            json!(["remove", "consume", 0]),
            json!(["waitRequests", READ, 3]),
            json!(["stop", "loop"]),
            json!(["log", "consume"]),
        ],
    );
    assert_eq!(
        out,
        json!({
            "trace": [
                ["requests", READ, true],
                2,
                ["requests", READ, true],
                [
                    [["user", 11], 1, ["consume", [[["user", 11], 2]]]],
                    [["user", 12], 0, ["consume", [[["user", 12], 3]]]]
                ]
            ],
            "requests": {READ: [read(&[1]), read(&[3]), read(&[2])]}
        })
    );
}

#[test]
fn the_core_outbox_sends_the_oldest_queued_read_first_and_retries_with_the_union() {
    let separate = run(
        json!({READ: [affected(2, 1), affected(3, 1)]}),
        &[READ],
        vec![
            json!(["consumeRaw", ["user", 11], [7, 8]]),
            json!(["consumeRaw", ["user", 11], [8, 9]]),
            json!(["start", "loop", "consume", true]),
            json!(["waitLog", "consume", 0]),
        ],
    );
    assert_eq!(
        separate,
        json!({
            "trace": [["log", true]],
            "requests": {READ: [read(&[7, 8]), read(&[8, 9])]}
        })
    );
    let retried = run(
        json!({READ: [[500, "INTERNAL"], affected(2, 1)]}),
        &[READ],
        vec![
            json!(["consumeRaw", ["user", 11], [7, 8]]),
            json!(["consumeRaw", ["user", 11], [8, 9]]),
            json!(["start", "loop", "consume", true]),
            json!(["waitLog", "consume", 0]),
        ],
    );
    assert_eq!(
        retried,
        json!({
            "trace": [["log", true]],
            "requests": {READ: [read(&[7, 8]), read(&[7, 8, 9])]}
        })
    );
}

#[test]
fn folder_moves_are_batched_in_log_order_and_the_answer_goes_to_the_state_manager() {
    let out = run(
        json!({
            "updates.getDifference": [difference_empty()],
            FOLDERS: [words(&[0xe317_af7e])],
        }),
        &[FOLDERS],
        vec![
            json!(["peer", ["user", 11], 0]),
            json!(["peer", ["channel", 13], 0]),
            json!(["peer", ["secret", 5], 0]),
            json!(["peer", ["user", 12]]),
            json!(["move", ["user", 11], 1]),
            json!(["move", ["user", 11], 1]),
            json!(["move", ["user", 12], 1]),
            json!(["move", ["secret", 5], 1]),
            json!(["move", ["channel", 13], 1]),
            json!(["log", "grouped"]),
            json!(["inclusion", ["user", 11]]),
            json!(["inclusion", ["user", 12]]),
            json!(["inclusion", ["secret", 5]]),
            json!(["reset"]),
            json!(["waitRequests", "updates.getDifference", 1]),
            json!(["sleep", 200]),
            json!(["count", "updates.getDifference"]),
            json!(["start", "loop", "grouped", false]),
            json!(["waitLog", "grouped", 0]),
            json!(["waitRequests", "updates.getDifference", 2]),
        ],
    );
    assert_eq!(
        out,
        json!({
            "trace": [
                [
                    [["user", 0], 0, ["move", ["user", 11], 1]],
                    [["user", 0], 1, ["move", ["channel", 13], 1]]
                ],
                [1, null, 5],
                "notIncluded",
                [1, null, 5],
                ["requests", "updates.getDifference", true],
                1,
                ["log", true],
                ["requests", "updates.getDifference", true]
            ],
            "requests": {FOLDERS: [folders(&[user_folder(11, 1), channel_folder(13, 1)])]}
        })
    );
}

#[test]
fn a_later_folder_move_waits_for_the_running_batch() {
    let out = run(
        json!({}),
        &[FOLDERS],
        vec![
            json!(["peer", ["user", 11], 0]),
            json!(["peer", ["user", 12], 0]),
            json!(["move", ["user", 11], 1]),
            json!(["start", "loop", "grouped", false]),
            json!(["waitRequests", FOLDERS, 1]),
            json!(["move", ["user", 12], 1]),
            json!(["sleep", 100]),
            json!(["count", FOLDERS]),
            json!(["remove", "grouped", 0]),
            json!(["waitRequests", FOLDERS, 2]),
            json!(["stop", "loop"]),
            json!(["log", "grouped"]),
        ],
    );
    assert_eq!(
        out,
        json!({
            "trace": [
                ["requests", FOLDERS, true],
                1,
                ["requests", FOLDERS, true],
                [[["user", 0], 1, ["move", ["user", 12], 1]]]
            ],
            "requests": {FOLDERS: [folders(&[user_folder(11, 1)]), folders(&[user_folder(12, 1)])]}
        })
    );
}

#[test]
fn a_refused_folder_batch_is_dropped_and_the_core_outbox_sends_the_queue_at_once() {
    let refused = run(
        json!({FOLDERS: ["FOLDER_ID_INVALID"]}),
        &[FOLDERS],
        vec![
            json!(["peer", ["user", 11], 0]),
            json!(["move", ["user", 11], 1]),
            json!(["start", "loop", "grouped", false]),
            json!(["waitLog", "grouped", 0]),
        ],
    );
    assert_eq!(
        refused,
        json!({
            "trace": [["log", true]],
            "requests": {FOLDERS: [folders(&[user_folder(11, 1)])]}
        })
    );
    let core = run(
        json!({FOLDERS: [no_updates()]}),
        &[FOLDERS],
        vec![
            json!(["peer", ["user", 11], 0]),
            json!(["peer", ["user", 12], 0]),
            json!(["move", ["user", 11], 1]),
            json!(["move", ["user", 12], 1]),
            json!(["start", "loop", "grouped", true]),
            json!(["waitRequests", FOLDERS, 1]),
            json!(["waitLog", "grouped", 0]),
        ],
    );
    assert_eq!(
        core,
        json!({
            "trace": [["requests", FOLDERS, true], ["log", true]],
            "requests": {FOLDERS: [folders(&[user_folder(11, 1), user_folder(12, 1)])]}
        })
    );
}

#[test]
fn entries_that_name_nothing_to_send_are_removed_without_a_request() {
    for core in [false, true] {
        let out = run(
            json!({}),
            &[FOLDERS, READ, RECENT],
            vec![
                json!(["peer", ["user", 11]]),
                json!(["groupedRaw", ["user", 99], 1]),
                json!(["start", "grouped", "grouped", core]),
                json!(["waitLog", "grouped", 0]),
                json!(["foreign", "grouped"]),
                json!(["waitLog", "grouped", 0]),
                json!(["foreign", "consume", ["user", 11]]),
                json!(["consumeRaw", ["user", 12], []]),
                json!(["log", "consume"]),
                json!(["foreign", "recent"]),
                json!(["start", "recent", "recent", core]),
                json!(["waitLog", "recent", 0]),
            ],
        );
        assert_eq!(
            out,
            json!({
                "trace": [
                    ["log", true],
                    ["log", true],
                    [
                        [["user", 11], 0, "other"],
                        [["user", 12], 0, ["consume", []]]
                    ],
                    ["log", true]
                ],
                "requests": {FOLDERS: [], READ: [], RECENT: []}
            }),
            "core {core}"
        );
    }
}

#[test]
fn the_core_outbox_acknowledges_a_read_without_message_ids() {
    let out = run(
        json!({}),
        &[READ],
        vec![
            json!(["consumeRaw", ["user", 11], []]),
            json!(["start", "loop", "consume", true]),
            json!(["waitLog", "consume", 0]),
        ],
    );
    assert_eq!(
        out,
        json!({"trace": [["log", true]], "requests": {READ: []}})
    );
}

#[test]
fn an_empty_featured_seen_operation_is_acknowledged_without_a_request() {
    let out = run(
        json!({}),
        &[SEEN],
        vec![
            json!(["seen", []]),
            json!(["log", "featured"]),
            json!(["start", "loop", "featured", true]),
            json!(["waitLog", "featured", 0]),
        ],
    );
    assert_eq!(
        out,
        json!({
            "trace": [[[["user", 0], 0, ["seen", []]]], ["log", true]],
            "requests": {SEEN: []}
        })
    );
}

#[test]
fn a_stopped_featured_loop_abandons_its_request_and_keeps_the_operation() {
    let out = run(
        json!({}),
        &[SEEN],
        vec![
            json!(["seen", [44]]),
            json!(["start", "loop", "featured", false]),
            json!(["waitRequests", SEEN, 1]),
            json!(["stop", "loop"]),
            json!(["log", "featured"]),
        ],
    );
    assert_eq!(
        out,
        json!({
            "trace": [["requests", SEEN, true], [[["user", 0], 0, ["seen", [44]]]]],
            "requests": {SEEN: [hex(&[words(&[0x5b11_8126, 0x1cb5_c415, 1]), long(44)].concat())]}
        })
    );
}

#[test]
fn a_recent_sticker_without_a_usable_file_reference_is_dropped_after_revalidation_fails() {
    let out = run(
        json!({}),
        &[RECENT, RECENT_PULL],
        vec![
            json!(["recentForeign"]),
            json!(["recentAdd", 50, null]),
            json!(["log", "recent"]),
            json!(["start", "loop", "recent", false]),
            json!(["waitRequests", RECENT_PULL, 1]),
            json!(["log", "recent"]),
        ],
    );
    assert_eq!(
        out,
        json!({
            "trace": [
                [
                    [["user", 0], 0, ["move", ["user", 5], 0]],
                    [["user", 0], 1, ["add", 50]],
                    [["user", 0], 2, ["sync"]]
                ],
                ["requests", RECENT_PULL, true],
                [[["user", 0], 2, ["sync"]]]
            ],
            "requests": {
                RECENT: [],
                RECENT_PULL: [hex(&[words(&[0x9da9_403b, 0]), long(0)].concat())],
            }
        })
    );
}
