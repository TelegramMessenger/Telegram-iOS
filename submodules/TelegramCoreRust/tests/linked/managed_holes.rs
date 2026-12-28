use serde_json::{json, Value};

type Bytes = Vec<u8>;

const DIALOGS: &str = "messages.getDialogs";
const PINNED: &str = "messages.getPinnedDialogs";
const HISTORY: &str = "messages.getHistory";
const TOPICS: &str = "messages.getForumTopics";
const STORIES: &str = "stories.getAllReadPeerStories";
const TOP: i64 = 2147483646;

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn check(input: Value, expected: Value) {
    super::require_linked_backend();
    let mut input = input;
    let methods: Vec<String> = expected["requests"]
        .as_object()
        .unwrap()
        .keys()
        .cloned()
        .collect();
    input["methods"] = json!(methods);
    let mut actual = crate::common::batch("linked-managed_holes", &[input]);
    for requests in actual[0]["requests"].as_object_mut().unwrap().values_mut() {
        requests
            .as_array_mut()
            .unwrap()
            .sort_by_key(|request| request.to_string());
    }
    if actual != vec![expected.clone()] {
        eprintln!("DIFF {}\t{}", actual[0], expected);
    }
    assert_eq!(actual, vec![expected]);
}

fn held(data: Bytes) -> Value {
    json!({ "held": data })
}

fn empty_dialogs() -> Bytes {
    words(&[
        0x2dfdd993, 0, 0x1cb5c415, 0, 0x1cb5c415, 0, 0x1cb5c415, 0, 0x1cb5c415, 0,
    ])
}

fn empty_pinned() -> Bytes {
    words(&[
        0xa749f3e5, 0, 0x1cb5c415, 0, 0x1cb5c415, 0, 0x1cb5c415, 0, 0x1cb5c415, 0, 0xa56c2a3e, 1,
        0, 1, 1, 0,
    ])
}

fn empty_history() -> Bytes {
    words(&[
        0x1d73e7ea, 0x1cb5c415, 0, 0x1cb5c415, 0, 0x1cb5c415, 0, 0x1cb5c415, 0,
    ])
}

fn empty_topics() -> Bytes {
    words(&[
        0xa9ce6e95, 0, 0, 0x1cb5c415, 0, 0x1cb5c415, 0, 0x1cb5c415, 0, 0x1cb5c415, 0, 0,
    ])
}

fn root_dialogs() -> Bytes {
    words(&[0xa0f4cb4f, 2, 0, 0, 0, 0x7f3b18ea, 50, 0, 0])
}

fn archive_dialogs() -> Bytes {
    words(&[0xa0f4cb4f, 3, 1, 0, 0, 0x7f3b18ea, 100, 0, 0])
}

fn pinned(folder: u32) -> Bytes {
    words(&[0xd6b94df2, folder])
}

fn history(user: u32) -> Bytes {
    words(&[
        0x4423e6c5,
        0xdde8a54c,
        user,
        0,
        user + 1000,
        0,
        0x7fffffff,
        0,
        0,
        100,
        0x7fffffff,
        0,
        0,
        0,
    ])
}

fn topics() -> Bytes {
    words(&[0xc68c219a, 0, 0x27bcbbfc, 7, 0, 2007, 0, 0, 0, 0, 100])
}

fn chats(entries: &[(i64, i64)], dialogs: usize, pins: usize) -> Value {
    let entries: Vec<Value> = entries
        .iter()
        .map(|(group, timestamp)| json!([group, timestamp, 1]))
        .collect();
    json!({
        "chat": entries, "history": [], "topics": [],
        "sent": {(DIALOGS): dialogs, (PINNED): pins}
    })
}

fn histories(peers: &[i64], sent: usize) -> Value {
    let entries: Vec<Value> = peers.iter().map(|peer| json!([peer, null])).collect();
    json!({ "chat": [], "history": entries, "topics": [], "sent": {(HISTORY): sent} })
}

fn forums(peers: &[i64], sent: usize) -> Value {
    json!({ "chat": [], "history": [], "topics": peers, "sent": {(TOPICS): sent} })
}

#[test]
fn chat_list_holes_are_filled_one_at_a_time_root_before_archive() {
    check(
        json!({
            "filters": true,
            "replies": {
                (DIALOGS): [held(empty_dialogs()), held(empty_dialogs())],
                (PINNED): [empty_pinned(), empty_pinned()]
            },
            "steps": [
                {"chatView": 0},
                {"chatView": 1},
                {"dropViews": true},
                {"start": "chat", "requests": {(DIALOGS): 1, (PINNED): 1}, "sleep": 0.5, "observe": true},
                {"release": true, "requests": {(DIALOGS): 2, (PINNED): 2}, "sleep": 0.5, "observe": true},
                {"release": true, "sleep": 0.5, "observe": true}
            ]
        }),
        json!({
            "steps": [chats(&[], 1, 1), chats(&[], 2, 2), chats(&[], 2, 2)],
            "requests": {
                (DIALOGS): [root_dialogs(), archive_dialogs()],
                (PINNED): [pinned(0), pinned(1)]
            }
        }),
    );
}

#[test]
fn without_folders_only_the_shown_chat_list_hole_is_filled() {
    check(
        json!({
            "replies": {
                (DIALOGS): [held(empty_dialogs())],
                (PINNED): [empty_pinned()]
            },
            "steps": [
                {"chatView": 1},
                {"dropViews": true},
                {"chatView": 0},
                {"start": "chat", "requests": {(DIALOGS): 1, (PINNED): 1}, "sleep": 0.5, "observe": true},
                {"release": true, "sleep": 0.7, "observe": true}
            ]
        }),
        json!({
            "steps": [chats(&[(0, TOP)], 1, 1), chats(&[], 1, 1)],
            "requests": {
                (DIALOGS): [root_dialogs()],
                (PINNED): [pinned(0)]
            }
        }),
    );
}

#[test]
fn a_shown_archive_hole_goes_before_the_root_hole_added_for_folders() {
    check(
        json!({
            "filters": true,
            "replies": {
                (DIALOGS): [held(empty_dialogs()), held(empty_dialogs())],
                (PINNED): [empty_pinned(), empty_pinned()]
            },
            "steps": [
                {"chatView": 0},
                {"dropViews": true},
                {"chatView": 1},
                {"start": "chat", "requests": {(DIALOGS): 1, (PINNED): 1}, "sleep": 0.5, "observe": true}
            ]
        }),
        json!({
            "steps": [chats(&[(1, TOP)], 1, 1)],
            "requests": {
                (DIALOGS): [archive_dialogs()],
                (PINNED): [pinned(1)]
            }
        }),
    );
}

#[test]
fn stopping_the_chat_list_fill_drops_the_answer_that_arrives_later() {
    check(
        json!({
            "replies": {
                (DIALOGS): [held(empty_dialogs())],
                (PINNED): [empty_pinned()]
            },
            "steps": [
                {"chatView": 0},
                {"start": "chat", "requests": {(DIALOGS): 1, (PINNED): 1}, "sleep": 0.3},
                {"stop": true, "release": true, "sleep": 0.7, "observe": true}
            ]
        }),
        json!({
            "steps": [chats(&[(0, TOP)], 1, 1)],
            "requests": {
                (DIALOGS): [root_dialogs()],
                (PINNED): [pinned(0)]
            }
        }),
    );
}

#[test]
fn the_core_path_leaves_chat_list_holes_to_an_unlaunched_sync_core() {
    check(
        json!({
            "replies": {},
            "steps": [
                {"chatView": 0},
                {"start": "chat", "core": true, "sleep": 0.7, "observe": true},
                {"stop": true, "sleep": 0.3, "observe": true}
            ]
        }),
        json!({
            "steps": [chats(&[(0, TOP)], 0, 0), chats(&[(0, TOP)], 0, 0)],
            "requests": {(DIALOGS): [], (PINNED): []}
        }),
    );
}

#[test]
fn a_history_fill_that_closed_nothing_starts_again_after_the_pause() {
    check(
        json!({
            "peers": [["user", 5]],
            "pause": 1.5,
            "replies": {(HISTORY): ["PEER_ID_INVALID", empty_history()]},
            "steps": [
                {"historyView": ["user", 5], "observe": true},
                {"start": "history", "requests": {(HISTORY): 1}, "sleep": 0.3, "observe": true},
                {"requests": {(HISTORY): 2}, "sleep": 0.7, "observe": true}
            ]
        }),
        json!({
            "steps": [histories(&[5], 0), histories(&[5], 1), histories(&[], 2)],
            "requests": {(HISTORY): [history(5), history(5)]}
        }),
    );
}

#[test]
fn the_default_pause_keeps_a_failed_history_fill_from_restarting_at_once() {
    check(
        json!({
            "peers": [["user", 5]],
            "replies": {(HISTORY): ["PEER_ID_INVALID"]},
            "steps": [
                {"historyView": ["user", 5]},
                {"start": "history", "requests": {(HISTORY): 1}, "sleep": 1.5, "observe": true}
            ]
        }),
        json!({
            "steps": [histories(&[5], 1)],
            "requests": {(HISTORY): [history(5)]}
        }),
    );
}

#[test]
fn a_new_hole_does_not_restart_a_paused_fill_of_another_chat() {
    check(
        json!({
            "peers": [["user", 5], ["user", 6]],
            "replies": {(HISTORY): ["PEER_ID_INVALID", "PEER_ID_INVALID"]},
            "steps": [
                {"historyView": ["user", 5]},
                {"start": "history", "requests": {(HISTORY): 1}, "sleep": 0.3},
                {"historyView": ["user", 6], "requests": {(HISTORY): 2}, "sleep": 0.5, "observe": true}
            ]
        }),
        json!({
            "steps": [histories(&[5, 6], 2)],
            "requests": {(HISTORY): [history(5), history(6)]}
        }),
    );
}

#[test]
fn resetting_a_chat_lifts_its_pause_at_the_next_hole_change() {
    check(
        json!({
            "peers": [["user", 5], ["user", 6]],
            "replies": {(HISTORY): ["PEER_ID_INVALID", "PEER_ID_INVALID", "PEER_ID_INVALID"]},
            "steps": [
                {"historyView": ["user", 5]},
                {"start": "history", "requests": {(HISTORY): 1}, "sleep": 0.3},
                {"reset": ["user", 5], "sleep": 0.3, "observe": true},
                {"historyView": ["user", 6], "requests": {(HISTORY): 3}, "sleep": 0.5, "observe": true}
            ]
        }),
        json!({
            "steps": [histories(&[5], 1), histories(&[5, 6], 3)],
            "requests": {(HISTORY): [history(5), history(5), history(6)]}
        }),
    );
}

#[test]
fn stopping_history_fills_drops_the_pending_answer() {
    check(
        json!({
            "peers": [["user", 5]],
            "replies": {(HISTORY): [held(empty_history())]},
            "steps": [
                {"historyView": ["user", 5]},
                {"start": "history", "requests": {(HISTORY): 1}, "sleep": 0.3},
                {"stop": true, "sleep": 0.3},
                {"release": true, "sleep": 0.7, "observe": true}
            ]
        }),
        json!({
            "steps": [histories(&[5], 1)],
            "requests": {(HISTORY): [history(5)]}
        }),
    );
}

#[test]
fn the_core_path_leaves_history_holes_to_an_unlaunched_sync_core() {
    check(
        json!({
            "peers": [["user", 5]],
            "steps": [
                {"historyView": ["user", 5]},
                {"start": "history", "core": true, "sleep": 0.7, "observe": true},
                {"reset": ["user", 5], "stop": true, "sleep": 0.3, "observe": true}
            ]
        }),
        json!({
            "steps": [histories(&[5], 0), histories(&[5], 0)],
            "requests": {(HISTORY): []}
        }),
    );
}

#[test]
fn a_failed_forum_topic_page_is_asked_again_until_it_answers() {
    check(
        json!({
            "peers": [["channel", 7, "forum"]],
            "replies": {(TOPICS): ["CHANNEL_PRIVATE", "PEER_ID_INVALID", empty_topics()]},
            "steps": [
                {"topicView": ["channel", 7], "observe": true},
                {"start": "forum", "requests": {(TOPICS): 3}, "sleep": 0.7, "observe": true}
            ]
        }),
        json!({
            "steps": [forums(&[7], 0), forums(&[], 3)],
            "requests": {(TOPICS): [topics(), topics(), topics()]}
        }),
    );
}

#[test]
fn stopping_topic_fills_drops_the_pending_page() {
    check(
        json!({
            "peers": [["channel", 7, "forum"]],
            "replies": {(TOPICS): [held(empty_topics())]},
            "steps": [
                {"topicView": ["channel", 7]},
                {"start": "forum", "requests": {(TOPICS): 1}, "sleep": 0.3},
                {"stop": true, "release": true, "sleep": 0.7, "observe": true}
            ]
        }),
        json!({
            "steps": [forums(&[7], 1)],
            "requests": {(TOPICS): [topics()]}
        }),
    );
}

#[test]
fn a_closed_forum_view_keeps_its_topic_fill_running() {
    check(
        json!({
            "peers": [["channel", 7, "forum"]],
            "replies": {(TOPICS): [held(empty_topics())]},
            "steps": [
                {"topicView": ["channel", 7]},
                {"start": "forum", "requests": {(TOPICS): 1}, "sleep": 0.3},
                {"dropViews": true, "sleep": 0.3, "observe": true},
                {"release": true, "sleep": 0.7, "observe": true}
            ]
        }),
        json!({
            "steps": [forums(&[7], 1), forums(&[], 1)],
            "requests": {(TOPICS): [topics()]}
        }),
    );
}

#[test]
fn the_core_path_leaves_topic_holes_to_an_unlaunched_sync_core() {
    check(
        json!({
            "peers": [["channel", 7, "forum"]],
            "steps": [
                {"topicView": ["channel", 7]},
                {"start": "forum", "core": true, "sleep": 0.7, "observe": true},
                {"stop": true, "sleep": 0.3, "observe": true}
            ]
        }),
        json!({
            "steps": [forums(&[7], 0), forums(&[7], 0)],
            "requests": {(TOPICS): []}
        }),
    );
}

#[test]
fn the_service_views_fill_holes_and_refresh_seen_stories() {
    let read_stories = words(&[
        0x74ae4240, 0x1cb5c415, 1, 0xf74e932b, 0x59511722, 5, 0, 9, 0x1cb5c415, 0, 0x1cb5c415, 0,
        0, 0,
    ]);
    let mut shown = histories(&[5], 1);
    shown["sent"][STORIES] = json!(1);
    shown["seen"] = json!([9, null]);
    check(
        json!({
            "peers": [["user", 5], ["user", 6]],
            "seen": [["user", 5], ["user", 6]],
            "replies": {(STORIES): [read_stories], (HISTORY): [held(empty_history())]},
            "steps": [
                {"historyView": ["user", 5]},
                {"start": "service", "requests": {(HISTORY): 1, (STORIES): 1}, "sleep": 0.7, "observe": true}
            ]
        }),
        json!({
            "steps": [shown],
            "requests": {
                (HISTORY): [history(5)],
                (STORIES): [words(&[0x9b5ae7f9])]
            }
        }),
    );
}

#[test]
fn shown_chat_list_holes_are_filled_from_the_highest_down() {
    let lower = words(&[
        0xa0f4cb4f, 3, 1, 5000, 3, 0xdde8a54c, 5, 0, 1005, 0, 100, 0, 0,
    ]);
    check(
        json!({
            "peers": [["user", 5]],
            "replies": {
                (DIALOGS): [held(empty_dialogs()), held(empty_dialogs())],
                (PINNED): [empty_pinned()]
            },
            "steps": [
                {"chatView": 1},
                {"moveHole": [1, 5000, 3, ["user", 5]]},
                {"chatView": 0},
                {"start": "chat", "requests": {(DIALOGS): 1, (PINNED): 1}, "sleep": 0.5, "observe": true},
                {"release": true, "requests": {(DIALOGS): 2}, "sleep": 0.5, "observe": true}
            ]
        }),
        json!({
            "steps": [
                {
                    "chat": [[0, TOP, 1], [1, 5000, 3]], "history": [], "topics": [],
                    "sent": {(DIALOGS): 1, (PINNED): 1}
                },
                {
                    "chat": [[1, 5000, 3]], "history": [], "topics": [],
                    "sent": {(DIALOGS): 2, (PINNED): 1}
                }
            ],
            "requests": {
                (DIALOGS): [root_dialogs(), lower],
                (PINNED): [pinned(0)]
            }
        }),
    );
}
