use serde_json::{json, Value};

const SAVE: &str = "messages.saveDraft";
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

fn input_user(id: i64) -> Vec<u8> {
    [words(&[0xdde8_a54c]), long(id), long(id + 1000)].concat()
}

fn input_channel(id: i64) -> Vec<u8> {
    [words(&[0x27bc_bbfc]), long(id), long(id + 2000)].concat()
}

fn save(flags: u32, peer: Vec<u8>, message: &str, tail: &[u8]) -> String {
    hex(&[
        words(&[0xad0f_a15c, flags]),
        peer,
        text(message),
        tail.to_vec(),
    ]
    .concat())
}

fn yes() -> Vec<u8> {
    words(&[0x9972_75b5])
}

fn difference_empty() -> Vec<u8> {
    words(&[0x5d75_a138, 7200, 1])
}

fn sorted(value: &Value) -> Vec<String> {
    let mut out: Vec<String> = value
        .as_array()
        .unwrap()
        .iter()
        .map(|x| x.as_str().unwrap().to_owned())
        .collect();
    out.sort();
    out
}

fn run(replies: Value, actions: Vec<Value>) -> Value {
    super::require_linked_backend();
    let input = json!({"replies": replies, "methods": [SAVE], "actions": actions});
    crate::common::batch("linked-synch_drafts", &[input])
        .pop()
        .unwrap()
}

#[test]
fn a_requeued_draft_keeps_the_previous_state_recorded_by_the_first_entry_of_its_thread() {
    let peer = json!(["user", 11]);
    let out = run(
        json!({}),
        vec![
            json!(["draft", peer, null, {"text": "one"}]),
            json!(["add", peer, null]),
            json!(["log", "drafts"]),
            json!(["draft", peer, null, {"text": "two"}]),
            json!(["add", peer, null]),
            json!(["log", "drafts"]),
            json!(["draft", peer, 5, {"text": "thread"}]),
            json!(["add", peer, 5]),
            json!(["add", peer, null]),
            json!(["log", "drafts"]),
            json!(["foreign", "drafts", peer]),
            json!(["add", peer, 9]),
            json!(["log", "drafts"]),
        ],
    );
    let entry = |index: i32, thread: Value, previous: Value| {
        json!([["user", 11], index, ["draft", thread, previous]])
    };
    assert_eq!(
        out["trace"],
        json!([
            [entry(0, json!(null), json!("one"))],
            [entry(1, json!(null), json!("one"))],
            [
                entry(2, json!(5), json!("thread")),
                entry(3, json!(null), json!("one"))
            ],
            [
                entry(2, json!(5), json!("thread")),
                entry(3, json!(null), json!("one")),
                entry(5, json!(9), json!(null))
            ]
        ])
    );
}

#[test]
fn a_draft_is_saved_with_its_entities_and_the_loop_reports_running_then_idle() {
    let out = run(
        json!({SAVE: [yes()]}),
        vec![
            json!(["peer", ["user", 11]]),
            json!(["draft", ["user", 11], null, {"text": "ab", "bold": true}]),
            json!(["add", ["user", 11], null]),
            json!(["start", "loop", "drafts", false]),
            json!(["waitLog", "drafts", 0]),
            json!(["waitIdle"]),
        ],
    );
    let entities = words(&[0x1cb5_c415, 1, 0xbd61_0bc9, 0, 1]);
    assert_eq!(
        out,
        json!({
            "trace": [["log", true], ["idle", true]],
            "requests": {SAVE: [save(1 << 3, input_user(11), "ab", &entities)]}
        })
    );
}

#[test]
fn a_topic_saved_peer_or_reply_sets_a_flag_the_schema_does_not_read_so_it_is_never_sent() {
    let reply = |peer: Value, extra: Value| {
        let mut spec = json!({"peer": peer, "id": 3});
        for (key, value) in extra.as_object().unwrap() {
            spec[key] = value.clone();
        }
        spec
    };
    let out = run(
        json!({SAVE: [yes(), yes(), yes(), yes(), yes(), yes(), yes(), yes()]}),
        vec![
            json!(["peer", ["channel", 20]]),
            json!(["peer", ["monoforum", 21]]),
            json!(["peer", ["monoforum", 22]]),
            json!(["peer", ["user", 5]]),
            json!(["peer", ["user", 11]]),
            json!(["peer", ["user", 12]]),
            json!(["peer", ["user", 13]]),
            json!(["draft", ["channel", 20], 7, {"text": "topic"}]),
            json!(["add", ["channel", 20], 7]),
            json!(["draft", ["monoforum", 21], 5, {"text": "saved", "reply": reply(json!(["monoforum", 21]), json!({}))}]),
            json!(["add", ["monoforum", 21], 5]),
            json!(["draft", ["monoforum", 21], 999, {"text": "unknown"}]),
            json!(["add", ["monoforum", 21], 999]),
            json!(["draft", ["user", 11], null, {"text": "quote", "reply": reply(json!(["user", 11]), json!({"quote": "q", "todo": 4}))}]),
            json!(["add", ["user", 11], null]),
            json!(["draft", ["user", 12], null, {"text": "gone", "reply": reply(json!(["user", 404]), json!({}))}]),
            json!(["add", ["user", 12], null]),
            json!(["draft", ["user", 13], null, {"text": "other", "reply": reply(json!(["user", 5]), json!({"poll": true}))}]),
            json!(["add", ["user", 13], null]),
            json!(["draft", ["channel", 20], 8, {"text": "answer", "reply": reply(json!(["channel", 20]), json!({}))}]),
            json!(["add", ["channel", 20], 8]),
            json!(["draft", ["monoforum", 22], 5, {"text": "direct"}]),
            json!(["add", ["monoforum", 22], 5]),
            json!(["start", "loop", "drafts", false]),
            json!(["waitLog", "drafts", 0]),
        ],
    );
    let mut expected = vec![
        save(1, input_channel(20), "topic", &[]),
        save(1, input_channel(20), "answer", &[]),
        save(1, input_channel(22), "direct", &[]),
        save(1, input_channel(21), "saved", &[]),
        save(0, input_channel(21), "unknown", &[]),
        save(1, input_user(11), "quote", &[]),
        save(1, input_user(12), "gone", &[]),
        save(1, input_user(13), "other", &[]),
    ];
    expected.sort();
    assert_eq!(out["trace"], json!([["log", true]]));
    assert_eq!(sorted(&out["requests"][SAVE]), expected);
}

#[test]
fn a_suggested_post_is_saved_with_its_date_but_without_its_price() {
    for (post, flags, body) in [
        (
            json!({"price": 100, "time": 500}),
            1 << 8,
            words(&[0x0e8e_37e5, 1, 500]),
        ),
        (json!({"price": 100}), 1 << 8, words(&[0x0e8e_37e5, 0])),
    ] {
        let out = run(
            json!({SAVE: [yes()]}),
            vec![
                json!(["peer", ["user", 11]]),
                json!(["draft", ["user", 11], null, {"text": "s", "suggested": post}]),
                json!(["add", ["user", 11], null]),
                json!(["start", "loop", "drafts", false]),
                json!(["waitLog", "drafts", 0]),
            ],
        );
        assert_eq!(
            out["requests"][SAVE],
            json!([save(flags, input_user(11), "s", &body)])
        );
    }
}

#[test]
fn a_rich_draft_is_saved_as_a_rich_message_with_an_empty_text() {
    let out = run(
        json!({SAVE: [yes()]}),
        vec![
            json!(["peer", ["user", 11]]),
            json!(["draft", ["user", 11], null, {"text": "rich", "page": true}]),
            json!(["add", ["user", 11], null]),
            json!(["start", "loop", "drafts", false]),
            json!(["waitLog", "drafts", 0]),
        ],
    );
    let prefix = save(1 << 9, input_user(11), "", &[]);
    let sent = out["requests"][SAVE][0].as_str().unwrap();
    assert!(sent.starts_with(&prefix), "{sent}");
    assert!(sent.len() > prefix.len(), "{sent}");
    assert_eq!(out["requests"][SAVE].as_array().unwrap().len(), 1);
}

#[test]
fn a_draft_changed_while_the_save_is_failing_is_not_sent_again() {
    let out = run(
        json!({SAVE: [[500, "A"], [500, "B"], [500, "C"]]}),
        vec![
            json!(["peer", ["user", 11]]),
            json!(["draft", ["user", 11], null, {"text": "old"}]),
            json!(["add", ["user", 11], null]),
            json!(["start", "loop", "drafts", false]),
            json!(["waitRequests", SAVE, 3]),
            json!(["draft", ["user", 11], null, {"text": "new"}]),
            json!(["waitLog", "drafts", 0]),
        ],
    );
    let sent = save(0, input_user(11), "old", &[]);
    assert_eq!(
        out,
        json!({
            "trace": [["requests", SAVE, true], ["log", true]],
            "requests": {SAVE: [sent, sent, sent]}
        })
    );
}

#[test]
fn a_definite_error_an_unknown_chat_and_a_foreign_entry_all_end_the_entry() {
    let out = run(
        json!({SAVE: ["PEER_ID_INVALID"]}),
        vec![
            json!(["peer", ["user", 11]]),
            json!(["draft", ["user", 11], null, {"text": "a"}]),
            json!(["add", ["user", 11], null]),
            json!(["add", ["user", 404], null]),
            json!(["foreign", "drafts", ["user", 405]]),
            json!(["start", "loop", "drafts", false]),
            json!(["waitLog", "drafts", 0]),
        ],
    );
    assert_eq!(
        out,
        json!({
            "trace": [["log", true]],
            "requests": {SAVE: [save(0, input_user(11), "a", &[])]}
        })
    );
}

#[test]
fn a_removed_or_stopped_save_is_abandoned_and_a_stopped_one_stays_queued() {
    let out = run(
        json!({}),
        vec![
            json!(["peer", ["user", 11]]),
            json!(["peer", ["user", 12]]),
            json!(["start", "loop", "drafts", false]),
            json!(["add", ["user", 11], null]),
            json!(["waitRequests", SAVE, 1]),
            json!(["remove", "drafts", 0]),
            json!(["waitIdle"]),
            json!(["add", ["user", 12], null]),
            json!(["waitRequests", SAVE, 2]),
            json!(["stop", "loop"]),
            json!(["sleep", 100]),
            json!(["log", "drafts"]),
        ],
    );
    assert_eq!(
        out,
        json!({
            "trace": [
                ["requests", SAVE, true],
                ["idle", true],
                ["requests", SAVE, true],
                [[["user", 12], 0, ["draft", null, null]]]
            ],
            "requests": {SAVE: [
                save(0, input_user(11), "", &[]),
                save(0, input_user(12), "", &[])
            ]}
        })
    );
}

#[test]
fn a_draft_whose_media_still_uploads_is_held_until_a_plain_draft_replaces_it() {
    let out = run(
        json!({SAVE: [yes()]}),
        vec![
            json!(["peer", ["user", 11]]),
            json!(["draft", ["user", 11], null, {"photo": true}]),
            json!(["add", ["user", 11], null]),
            json!(["start", "loop", "drafts", false]),
            json!(["sleep", 500]),
            json!(["count", SAVE]),
            json!(["add", ["user", 11], null]),
            json!(["sleep", 300]),
            json!(["count", SAVE]),
            json!(["draft", ["user", 11], null, {"text": "plain"}]),
            json!(["add", ["user", 11], null]),
            json!(["waitLog", "drafts", 0]),
        ],
    );
    assert_eq!(
        out,
        json!({
            "trace": [0, 0, ["log", true]],
            "requests": {SAVE: [save(0, input_user(11), "plain", &[])]}
        })
    );
}

#[test]
fn the_core_outbox_saves_only_the_newest_draft_of_a_chat_and_drops_foreign_entries() {
    let out = run(
        json!({DIFFERENCE: [difference_empty()], SAVE: [yes()]}),
        vec![
            json!(["peer", ["user", 11]]),
            json!(["draft", ["user", 11], null, {"text": "first"}]),
            json!(["add", ["user", 11], null]),
            json!(["foreign", "drafts", ["user", 12]]),
            json!(["start", "loop", "drafts", true]),
            json!(["draft", ["user", 11], null, {"text": "second"}]),
            json!(["add", ["user", 11], null]),
            json!(["waitLog", "drafts", 0]),
            json!(["waitIdle"]),
            json!(["stop", "loop"]),
        ],
    );
    assert_eq!(
        out,
        json!({
            "trace": [["log", true], ["idle", true]],
            "requests": {SAVE: [save(0, input_user(11), "second", &[])]}
        })
    );
}
