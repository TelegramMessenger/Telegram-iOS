use serde_json::{json, Value};

const VIEW: &str = "stories.readStories";
const POLL: &str = "stories.getPeerStories";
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

fn viewed(user: i64, story: u32) -> String {
    hex(&[words(&[0xa556_dac8]), input_user(user), words(&[story])].concat())
}

fn polled(user: i64) -> String {
    hex(&[words(&[0x2c4a_da50]), input_user(user)].concat())
}

fn ids() -> Vec<u8> {
    words(&[0x1cb5_c415, 0])
}

fn difference_empty() -> Vec<u8> {
    words(&[0x5d75_a138, 7200, 1])
}

fn run(replies: Value, actions: Vec<Value>) -> Value {
    super::require_linked_backend();
    let input = json!({"replies": replies, "methods": [VIEW, POLL], "actions": actions});
    crate::common::batch("linked-synch_stories", &[input])
        .pop()
        .unwrap()
}

#[test]
fn only_a_higher_story_replaces_the_queued_view_and_it_is_the_one_sent() {
    let user = json!(["user", 11]);
    let out = run(
        json!({VIEW: [ids()]}),
        vec![
            json!(["peer", user]),
            json!(["view", user, 3]),
            json!(["view", user, 2]),
            json!(["view", user, 3]),
            json!(["log", "view"]),
            json!(["view", user, 5]),
            json!(["log", "view"]),
            json!(["start", "loop", "view", false]),
            json!(["waitLog", "view", 0]),
        ],
    );
    assert_eq!(
        out,
        json!({
            "trace": [
                [[["user", 11], 0, ["view", 3]]],
                [[["user", 11], 1, ["view", 5]]],
                ["log", true]
            ],
            "requests": {VIEW: [viewed(11, 5)], POLL: []}
        })
    );
}

#[test]
fn a_newer_entry_replaces_the_running_one_and_a_removed_or_stopped_one_is_abandoned() {
    for (tag, loop_name, method) in [("view", "view", VIEW), ("peer", "peer", POLL)] {
        let user = json!(["user", 11]);
        let other = json!(["user", 12]);
        let queue = |name: &Value, story: u32| match tag {
            "view" => json!(["view", name, story]),
            _ => json!(["poll", name]),
        };
        let replace = match tag {
            "view" => json!(["replaceView", user, 5]),
            _ => json!(["replacePoll", user]),
        };
        let out = run(
            json!({}),
            vec![
                json!(["peer", user]),
                json!(["peer", other]),
                queue(&user, 3),
                json!(["start", "loop", loop_name, false]),
                json!(["waitRequests", method, 1]),
                replace,
                json!(["waitRequests", method, 2]),
                queue(&other, 1),
                json!(["waitRequests", method, 3]),
                json!(["remove", tag, 0]),
                json!(["sleep", 200]),
                json!(["stop", "loop"]),
                json!(["sleep", 100]),
                json!(["count", method]),
                json!(["log", tag]),
            ],
        );
        let (first, second, third, left) = if tag == "view" {
            (
                viewed(11, 3),
                viewed(11, 5),
                viewed(12, 1),
                json!(["view", 1]),
            )
        } else {
            (polled(11), polled(11), polled(12), json!("poll"))
        };
        assert_eq!(
            out["trace"],
            json!([
                ["requests", method, true],
                ["requests", method, true],
                ["requests", method, true],
                3,
                [[["user", 12], 0, left]]
            ]),
            "{tag}"
        );
        assert_eq!(out["requests"][method], json!([first, second, third]));
    }
}

#[test]
fn an_unknown_or_unaddressable_peer_ends_the_entry_and_a_foreign_one_is_never_started() {
    for (tag, queue) in [("view", "view"), ("peer", "poll")] {
        let entry = |peer: Value| match queue {
            "view" => json!(["view", peer, 4]),
            _ => json!(["poll", peer]),
        };
        let out = run(
            json!({}),
            vec![
                json!(["peer", ["bare", 13]]),
                json!(["foreign", tag, ["user", 14]]),
                entry(json!(["user", 404])),
                entry(json!(["bare", 13])),
                json!(["start", "loop", tag, false]),
                json!(["waitLog", tag, 1]),
                json!(["sleep", 100]),
                json!(["log", tag]),
            ],
        );
        assert_eq!(
            out,
            json!({
                "trace": [["log", true], [[["user", 14], 0, "other"]]],
                "requests": {VIEW: [], POLL: []}
            }),
            "{tag}"
        );
    }
}

#[test]
fn a_server_failure_is_asked_again_and_a_definite_one_still_ends_the_entry() {
    let user = json!(["user", 11]);
    let out = run(
        json!({
            VIEW: [[500, "INTERNAL"], "PEER_ID_INVALID"],
            POLL: [[500, "INTERNAL"], "PEER_ID_INVALID"]
        }),
        vec![
            json!(["peer", user]),
            json!(["view", user, 3]),
            json!(["poll", user]),
            json!(["start", "views", "view", false]),
            json!(["start", "polls", "peer", false]),
            json!(["waitLog", "view", 0]),
            json!(["waitLog", "peer", 0]),
        ],
    );
    assert_eq!(
        out,
        json!({
            "trace": [["log", true], ["log", true]],
            "requests": {
                VIEW: [viewed(11, 3), viewed(11, 3)],
                POLL: [polled(11), polled(11)]
            }
        })
    );
}

#[test]
fn the_core_outbox_sends_views_and_polls_and_ends_those_without_a_peer() {
    let user = json!(["user", 11]);
    let out = run(
        json!({
            DIFFERENCE: [difference_empty()],
            VIEW: [ids()],
            POLL: ["PEER_ID_INVALID"]
        }),
        vec![
            json!(["peer", user]),
            json!(["view", user, 3]),
            json!(["view", ["user", 404], 2]),
            json!(["poll", user]),
            json!(["poll", ["user", 405]]),
            json!(["start", "views", "view", true]),
            json!(["start", "polls", "peer", true]),
            json!(["waitLog", "view", 0]),
            json!(["waitLog", "peer", 0]),
            json!(["stop", "views"]),
            json!(["stop", "polls"]),
        ],
    );
    assert_eq!(
        out,
        json!({
            "trace": [["log", true], ["log", true]],
            "requests": {VIEW: [viewed(11, 3)], POLL: [polled(11)]}
        })
    );
}

#[test]
fn an_extension_keeps_its_own_loop_even_on_the_core_path() {
    let user = json!(["user", 11]);
    let out = run(
        json!({VIEW: [ids()], POLL: ["PEER_ID_INVALID"]}),
        vec![
            json!(["peer", user]),
            json!(["view", user, 3]),
            json!(["poll", user]),
            json!(["start", "views", "viewShare", true]),
            json!(["start", "polls", "peerShare", true]),
            json!(["waitLog", "view", 0]),
            json!(["waitLog", "peer", 0]),
        ],
    );
    assert_eq!(
        out,
        json!({
            "trace": [["log", true], ["log", true]],
            "requests": {VIEW: [viewed(11, 3)], POLL: [polled(11)]}
        })
    );
}
