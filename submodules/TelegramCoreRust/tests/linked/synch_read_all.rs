use serde_json::{json, Value};

const MENTIONS: &str = "messages.readMentions";
const REACTIONS: &str = "messages.readReactions";
const POLL_VOTES: &str = "messages.readPollVotes";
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

fn input_user(id: i64) -> Vec<u8> {
    [words(&[0xdde8_a54c]), long(id), long(id + 1000)].concat()
}

fn input_channel(id: i64) -> Vec<u8> {
    [words(&[0x27bc_bbfc]), long(id), long(id + 2000)].concat()
}

fn input_chat(id: i64) -> Vec<u8> {
    [words(&[0x35a9_5cb9]), long(id)].concat()
}

fn request(method: &str, peer: Vec<u8>, top: Option<u32>, saved: Option<Vec<u8>>) -> String {
    let constructor = match method {
        MENTIONS => 0x36e5_bf4d,
        REACTIONS => 0x9ec4_4f93,
        _ => 0x1720_b4d8,
    };
    let flags = u32::from(top.is_some()) | (u32::from(saved.is_some()) << 1);
    let mut out = [words(&[constructor, flags]), peer].concat();
    if let Some(top) = top {
        out.extend(words(&[top]));
    }
    if let Some(saved) = saved {
        out.extend(saved);
    }
    hex(&out)
}

fn affected(pts: u32, count: u32, offset: u32) -> Vec<u8> {
    words(&[0xb45c_69d1, pts, count, offset])
}

fn difference_empty() -> Vec<u8> {
    words(&[0x5d75_a138, 7200, 1])
}

fn run(replies: Value, actions: Vec<Value>) -> Value {
    super::require_linked_backend();
    let input = json!({
        "replies": replies,
        "methods": [MENTIONS, REACTIONS, POLL_VOTES],
        "actions": actions
    });
    crate::common::batch("linked-synch_read_all", &[input])
        .pop()
        .unwrap()
}

fn requests(mentions: &[String], reactions: &[String], votes: &[String]) -> Value {
    json!({MENTIONS: mentions, REACTIONS: reactions, POLL_VOTES: votes})
}

#[test]
fn a_queued_read_all_is_replaced_only_by_a_further_one_or_a_moved_counter_version() {
    let peer = json!(["user", 11]);
    let mut actions = Vec::new();
    for kind in ["mention", "reaction", "poll"] {
        for (max_id, thread, version) in [
            (10, json!(null), json!(null)),
            (5, json!(null), json!(null)),
            (10, json!(null), json!(null)),
        ] {
            actions.push(json!(["add", kind, peer, max_id, thread, version]));
        }
        actions.push(json!(["log", kind]));
        for (max_id, version) in [(10, 3), (8, 3), (8, 4)] {
            actions.push(json!(["add", kind, peer, max_id, null, version]));
            actions.push(json!(["log", kind]));
        }
        actions.push(json!(["add", kind, peer, 12, null, null]));
        actions.push(json!(["add", kind, peer, 2, 6, null]));
        actions.push(json!(["log", kind]));
    }
    let out = run(json!({}), actions);
    let mut expected = Vec::new();
    for label in ["mentions", "thread", "thread"] {
        let entry = |index: i32, thread: Value, max_id: i32, version: Value| {
            json!([["user", 11], index, [label, thread, max_id, version]])
        };
        expected.push(json!([entry(0, json!(null), 10, json!(null))]));
        expected.push(json!([entry(1, json!(null), 10, json!(3))]));
        expected.push(json!([entry(1, json!(null), 10, json!(3))]));
        expected.push(json!([entry(2, json!(null), 10, json!(4))]));
        expected.push(json!([
            entry(3, json!(null), 12, json!(null)),
            entry(4, json!(6), 2, json!(null))
        ]));
    }
    assert_eq!(out["trace"], Value::Array(expected));
}

#[test]
fn a_read_all_repeats_while_the_server_reports_more_then_confirms_its_counter() {
    let out = run(
        json!({MENTIONS: [affected(3, 2, 40), affected(4, 1, 0)]}),
        vec![
            json!(["peer", ["user", 11]]),
            json!(["counter", "mention", ["user", 11], 5]),
            json!(["addZeroed", "mention", ["user", 11], 10]),
            json!(["stats", "mention", ["user", 11]]),
            json!(["start", "loop", "mention", false]),
            json!(["waitLog", "mention", 0]),
            json!(["pts", 4]),
            json!(["stats", "mention", ["user", 11]]),
        ],
    );
    let sent = request(MENTIONS, input_user(11), None, None);
    assert_eq!(
        out,
        json!({
            "trace": [[0, false], ["log", true], 4, [0, true]],
            "requests": requests(&[sent.clone(), sent], &[], &[])
        })
    );
}

#[test]
fn a_counter_that_moved_after_the_read_stays_unconfirmed() {
    for (kind, method) in [("reaction", REACTIONS), ("poll", POLL_VOTES)] {
        let out = run(
            json!({method: [affected(3, 2, 7), affected(4, 1, 0)]}),
            vec![
                json!(["peer", ["user", 11]]),
                json!(["counter", kind, ["user", 11], 5]),
                json!(["addZeroed", kind, ["user", 11], 10]),
                json!(["touch", kind, ["user", 11]]),
                json!(["start", "loop", kind, false]),
                json!(["waitLog", kind, 0]),
                json!(["pts", 4]),
                json!(["stats", kind, ["user", 11]]),
            ],
        );
        assert_eq!(
            out["trace"],
            json!([["log", true], 4, [0, false]]),
            "{kind}"
        );
        let sent = request(method, input_user(11), None, None);
        assert_eq!(out["requests"][method], json!([sent, sent]), "{kind}");
    }
}

#[test]
fn a_server_failure_is_asked_again_and_a_definite_one_ends_the_read_unconfirmed() {
    for (kind, method) in [
        ("mention", MENTIONS),
        ("reaction", REACTIONS),
        ("poll", POLL_VOTES),
    ] {
        let out = run(
            json!({method: [[500, "INTERNAL"], "MSG_ID_INVALID"]}),
            vec![
                json!(["peer", ["user", 11]]),
                json!(["counter", kind, ["user", 11], 5]),
                json!(["addZeroed", kind, ["user", 11], 10]),
                json!(["start", "loop", kind, false]),
                json!(["waitLog", kind, 0]),
                json!(["stats", kind, ["user", 11]]),
            ],
        );
        assert_eq!(out["trace"], json!([["log", true], [0, false]]), "{kind}");
        let sent = request(method, input_user(11), None, None);
        assert_eq!(out["requests"][method], json!([sent, sent]), "{kind}");
    }
}

#[test]
fn a_thread_is_named_by_its_top_message_or_in_a_monoforum_by_a_known_saved_peer() {
    for (kind, method) in [("reaction", REACTIONS), ("poll", POLL_VOTES)] {
        let out = run(
            json!({method: [affected(1, 0, 0), affected(1, 0, 0), affected(1, 0, 0)]}),
            vec![
                json!(["peer", ["user", 5]]),
                json!(["peer", ["monoforum", 9]]),
                json!(["peer", ["group", 3]]),
                json!(["add", kind, ["monoforum", 9], 3, 5, null]),
                json!(["add", kind, ["monoforum", 9], 4, 888, null]),
                json!(["start", "loop", kind, false]),
                json!(["waitLog", kind, 0]),
                json!(["add", kind, ["group", 3], 3, 7, null]),
                json!(["waitLog", kind, 0]),
                json!(["add", kind, ["user", 404], 3, null, null]),
                json!(["waitLog", kind, 0]),
            ],
        );
        let first = if method == REACTIONS {
            request(method, input_channel(9), None, Some(input_user(5)))
        } else {
            hex(&[words(&[0x1720_b4d8, 2]), input_channel(9)].concat())
        };
        assert_eq!(
            out["requests"][method],
            json!([
                first,
                request(method, input_channel(9), None, None),
                request(method, input_chat(3), Some(7), None),
            ]),
            "{kind}"
        );
        assert_eq!(
            out["trace"],
            json!([["log", true], ["log", true], ["log", true]])
        );
    }
}

#[test]
fn mentions_of_a_monoforum_thread_are_never_requested() {
    let out = run(
        json!({MENTIONS: [affected(1, 0, 0)]}),
        vec![
            json!(["peer", ["monoforum", 9]]),
            json!(["peer", ["group", 3]]),
            json!(["add", "mention", ["monoforum", 9], 3, 5, null]),
            json!(["start", "loop", "mention", false]),
            json!(["waitLog", "mention", 0]),
            json!(["add", "mention", ["group", 3], 3, null, null]),
            json!(["waitLog", "mention", 0]),
        ],
    );
    assert_eq!(
        out,
        json!({
            "trace": [["log", true], ["log", true]],
            "requests": requests(&[request(MENTIONS, input_chat(3), None, None)], &[], &[])
        })
    );
}

#[test]
fn a_removed_or_stopped_read_all_is_abandoned_and_a_stopped_one_stays_queued() {
    for (kind, method, label) in [
        ("mention", MENTIONS, "mentions"),
        ("reaction", REACTIONS, "thread"),
        ("poll", POLL_VOTES, "thread"),
    ] {
        let out = run(
            json!({}),
            vec![
                json!(["peer", ["user", 11]]),
                json!(["peer", ["user", 12]]),
                json!(["start", "loop", kind, false]),
                json!(["add", kind, ["user", 11], 3, null, null]),
                json!(["waitRequests", method, 1]),
                json!(["remove", kind, 0]),
                json!(["waitLog", kind, 0]),
                json!(["add", kind, ["user", 12], 4, null, null]),
                json!(["waitRequests", method, 2]),
                json!(["stop", "loop"]),
                json!(["sleep", 100]),
                json!(["log", kind]),
            ],
        );
        assert_eq!(
            out["trace"],
            json!([
                ["requests", method, true],
                ["log", true],
                ["requests", method, true],
                [[["user", 12], 0, [label, null, 4, null]]]
            ]),
            "{kind}"
        );
        assert_eq!(
            out["requests"][method],
            json!([
                request(method, input_user(11), None, None),
                request(method, input_user(12), None, None)
            ])
        );
    }
}

#[test]
fn an_entry_of_another_type_is_dropped_without_a_request() {
    for kind in ["mention", "reaction", "poll"] {
        let out = run(
            json!({}),
            vec![
                json!(["peer", ["user", 11]]),
                json!(["foreign", kind, ["user", 11]]),
                json!(["start", "loop", kind, false]),
                json!(["waitLog", kind, 0]),
            ],
        );
        assert_eq!(
            out,
            json!({"trace": [["log", true]], "requests": requests(&[], &[], &[])}),
            "{kind}"
        );
    }
}

#[test]
fn the_core_path_sends_each_stored_read_all_and_leaves_other_entries() {
    let out = run(
        json!({
            DIFFERENCE: [difference_empty()],
            MENTIONS: [affected(1, 0, 0)],
            REACTIONS: [affected(1, 0, 0)],
            POLL_VOTES: [affected(1, 0, 0)],
        }),
        vec![
            json!(["peer", ["user", 11]]),
            json!(["foreign", "mention", ["user", 12]]),
            json!(["add", "mention", ["user", 11], 10, null, null]),
            json!(["add", "reaction", ["user", 11], 10, null, null]),
            json!(["add", "poll", ["user", 11], 10, null, null]),
            json!(["start", "mentions", "mention", true]),
            json!(["start", "reactions", "reaction", true]),
            json!(["start", "votes", "poll", true]),
            json!(["waitLog", "mention", 1]),
            json!(["waitLog", "reaction", 0]),
            json!(["waitLog", "poll", 0]),
            json!(["log", "mention"]),
        ],
    );
    assert_eq!(
        out,
        json!({
            "trace": [
                ["log", true],
                ["log", true],
                ["log", true],
                [[["user", 12], 0, "other"]]
            ],
            "requests": requests(
                &[request(MENTIONS, input_user(11), None, None)],
                &[request(REACTIONS, input_user(11), None, None)],
                &[request(POLL_VOTES, input_user(11), None, None)]
            )
        })
    );
}

#[test]
fn the_core_path_reads_a_key_with_two_entries_newest_log_index_first() {
    let out = run(
        json!({
            DIFFERENCE: [difference_empty()],
            MENTIONS: [affected(1, 0, 0), affected(1, 0, 0)],
        }),
        vec![
            json!(["peer", ["user", 11]]),
            json!(["raw", "mention", ["user", 11], 5, 20]),
            json!(["raw", "mention", ["user", 11], 2, 30]),
            json!(["start", "mentions", "mention", true]),
            json!(["waitLog", "mention", 0]),
        ],
    );
    let sent = request(MENTIONS, input_user(11), None, None);
    assert_eq!(
        out,
        json!({
            "trace": [["log", true]],
            "requests": requests(&[sent.clone(), sent], &[], &[])
        })
    );
}

#[test]
fn seeing_a_message_clears_its_unseen_reaction_and_votes_and_queues_the_read_once_asked() {
    let peer = json!(["user", 11]);
    let out = run(
        json!({}),
        vec![
            json!(["peer", peer]),
            json!(["message", peer, 1, true, true]),
            json!(["message", peer, 2, false, null]),
            json!(["message", peer, 3, false, true]),
            json!(["markSeen", peer, 1, true]),
            json!(["markSeen", peer, 3, false]),
            json!(["markSeen", peer, 2, true]),
            json!(["markSeen", peer, 9, true]),
        ],
    );
    assert_eq!(
        out["trace"],
        json!([
            [false, false, true],
            [false, false, false],
            [false, null, false],
            null
        ])
    );
}
