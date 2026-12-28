use serde_json::{json, Value};

type Bytes = Vec<u8>;

const HISTORY: &str = "messages.getHistory";
const REPLIES: &str = "messages.getReplies";
const SAVED: &str = "messages.getSavedHistory";
const DIALOGS: &str = "messages.getSavedDialogsByID";
const SELF: i64 = 1000;
const FRIEND: i64 = 41;
const BOT: i64 = 45;
const NEWS: i64 = (2 << 32) | 63;
const DIRECT: i64 = (2 << 32) | 65;
const BARE: i64 = (2 << 32) | 67;
const MAX: i32 = i32::MAX;

fn words(values: &[u32]) -> Bytes {
    values.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn ints(values: &[i32]) -> Bytes {
    values.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}

fn text(value: &str) -> Bytes {
    assert!(value.len() < 254);
    let mut bytes = vec![u8::try_from(value.len()).unwrap()];
    bytes.extend_from_slice(value.as_bytes());
    bytes.resize(bytes.len().next_multiple_of(4), 0);
    bytes
}

fn vector(entries: &[Bytes]) -> Bytes {
    let mut bytes = words(&[0x1cb5c415, u32::try_from(entries.len()).unwrap()]);
    bytes.extend(entries.iter().flatten().copied());
    bytes
}

fn peer(id: i64) -> Bytes {
    let constructor = match id >> 32 {
        0 => 0x59511722,
        1 => 0x36c6019a,
        _ => 0xa2a5371e,
    };
    [words(&[constructor]), long(id & 0xffff_ffff)].concat()
}

fn message(chat: i64, id: u32, body: &str) -> Bytes {
    [
        words(&[0xf901a47e, 0, 0, id]),
        peer(chat),
        words(&[500]),
        text(body),
    ]
    .concat()
}

fn page(messages: &[Bytes]) -> Bytes {
    [
        words(&[0x1d73e7ea]),
        vector(messages),
        vector(&[]),
        vector(&[]),
        vector(&[]),
    ]
    .concat()
}

fn history(peer_input: Bytes, offset: i32, add: i32, max: i32, min: i32) -> Bytes {
    [
        words(&[0x4423e6c5]),
        peer_input,
        ints(&[offset, 0, add, 20, max, min, 0, 0]),
    ]
    .concat()
}

fn channel_input(id: i64) -> Bytes {
    let raw = id & 0xffff_ffff;
    [words(&[0x27bcbbfc]), long(raw), long(raw + 2000)].concat()
}

fn friend_input() -> Bytes {
    [words(&[0xdde8a54c]), long(41), long(1041)].concat()
}

fn run(input: Value) -> Value {
    super::require_linked_backend();
    crate::common::batch("linked-history_more_fill", &[input])
        .pop()
        .unwrap()
}

fn peers() -> Value {
    json!([
        {"id": SELF, "kind": "user"},
        {"id": FRIEND, "kind": "user"},
        {"id": BOT, "kind": "botforum"},
        {"id": NEWS, "kind": "channel"},
        {"id": DIRECT, "kind": "monoforum"},
        {"id": BARE, "kind": "channel", "hash": false},
    ])
}

fn fill(peer: i64, from: i32, to: i32) -> Value {
    json!({"peer": peer, "direction": ["range", from, to], "count": 20})
}

fn closed(from: i32, to: i32) -> Value {
    json!({"removed": [[from, to]], "strict": [], "peer": null, "thread": null, "ids": []})
}

#[test]
fn a_saved_chat_with_an_unstored_sub_peer_never_fills() {
    let saved = |parent: i64| json!({"peer": parent, "thread": 43, "direction": ["range", 1, MAX], "count": 20, "never": true});
    let actual = run(json!({
        "peers": peers(),
        "methods": [SAVED, HISTORY, REPLIES],
        "logged": "subPeer not available",
        "fills": [saved(SELF), saved(DIRECT)],
    }));
    let waiting = json!({"result": "waiting", "requests": {}});
    assert_eq!(actual["fills"], json!([waiting, waiting]));
    assert_eq!(
        actual["logged"],
        json!(["subPeer not available", "subPeer not available"])
    );
}

#[test]
fn a_channel_without_an_access_hash_reports_an_empty_fill_without_asking() {
    let actual = run(json!({
        "peers": peers(),
        "methods": [HISTORY],
        "watch": [BARE],
        "fills": [fill(BARE, 1, MAX)],
    }));
    assert_eq!(
        actual["fills"],
        json!([{"result": {"removed": [], "strict": [], "peer": null, "thread": null, "ids": []}, "requests": {}}])
    );
    assert_eq!(actual["peers"][0]["holes"], json!([[1, MAX - 1]]));
}

#[test]
fn a_fill_waits_for_the_authorized_state_before_it_asks() {
    let mut waiting = fill(FRIEND, 10, 30);
    waiting["authorizeLater"] = json!(true);
    let actual = run(json!({
        "peers": peers(),
        "authorized": false,
        "replies": {(HISTORY): [page(&[])]},
        "methods": [HISTORY],
        "fills": [waiting],
    }));
    assert_eq!(
        actual["fills"],
        json!([{
            "before": {"result": "waiting", "requests": 0},
            "result": closed(10, 30),
            "requests": {(HISTORY): [history(friend_input(), 9, -20, 31, 9)]},
        }])
    );
}

#[test]
fn a_flood_wait_is_logged_once_and_the_fill_is_asked_again() {
    let request = history(friend_input(), 9, -20, 31, 9);
    let actual = run(json!({
        "peers": peers(),
        "replies": {(HISTORY): ["FLOOD_WAIT_1", page(&[])]},
        "methods": [HISTORY],
        "logged": "retrying",
        "fills": [fill(FRIEND, 10, 30)],
    }));
    assert_eq!(
        actual["fills"],
        json!([{"result": closed(10, 30), "requests": {(HISTORY): [request, request]}}])
    );
    assert_eq!(
        actual["logged"],
        json!([
            "fetch for direct(0:Id(rawValue: 41), nil direction range(0:Id(rawValue: 41):0_10, 0:Id(rawValue: 41):0_30) space .everywhere: 400 FLOOD_WAIT_1, failure 1; retrying"
        ])
    );
}

#[test]
fn a_newer_store_below_the_proven_anchor_is_not_kept_under_a_hole() {
    for writes in ["swift", "lean"] {
        for (anchors, holes) in [
            (json!([[NEWS, 40]]), json!([[1, 11]])),
            (json!([]), json!([[1, 11], [13, 29]])),
        ] {
            let mut held = fill(NEWS, MAX - 1, 1);
            held["hold"] = json!({"method": HISTORY, "reply": page(&[message(NEWS, 12, "answered")]),
                "during": [{"store": {"peer": NEWS, "id": 30, "date": 600}}]});
            let actual = run(json!({
                "writes": writes,
                "peers": peers(),
                "anchors": anchors,
                "methods": [HISTORY],
                "watch": [NEWS],
                "fills": [held],
            }));
            assert_eq!(
                actual["fills"][0]["requests"],
                json!({(HISTORY): [history(channel_input(NEWS), MAX, 0, MAX, 0)]}),
                "{writes} {anchors}"
            );
            assert_eq!(actual["peers"][0]["holes"], holes, "{writes} {anchors}");
            assert_eq!(
                actual["peers"][0]["rows"],
                json!([{"id": 12, "text": "answered", "thread": 1}, {"id": 30, "text": "local 30"}]),
                "{writes} {anchors}"
            );
        }
    }
}

#[test]
fn a_feed_moved_by_another_process_discards_the_answer_and_asks_again() {
    let request = history(channel_input(NEWS), MAX, 0, MAX, 0);
    for writes in ["swift", "lean"] {
        let mut held = fill(NEWS, MAX - 1, 1);
        held["hold"] = json!({"method": HISTORY, "reply": page(&[message(NEWS, 12, "stale")]),
            "during": [{"external": [{"state": [NEWS, 101]}]}]});
        held["route"] = json!({"method": HISTORY, "reply": page(&[message(NEWS, 14, "fresh")])});
        let actual = run(json!({
            "writes": writes,
            "peers": peers(),
            "states": [[NEWS, 100]],
            "methods": [HISTORY],
            "watch": [NEWS],
            "logged": "another process moved",
            "fills": [held],
        }));
        assert_eq!(
            actual["fills"][0]["requests"],
            json!({(HISTORY): [request, request]}),
            "{writes}"
        );
        assert_eq!(
            actual["peers"][0]["rows"],
            json!([{"id": 14, "text": "fresh", "thread": 1}]),
            "{writes}"
        );
        assert_eq!(
            actual["logged"],
            json!([
                "fetchMessageHistoryHole: fetch for direct(2:Id(rawValue: 63), nil space .everywhere: another process moved the chat's feed since it was sent; storing nothing, asking again (1)"
            ]),
            "{writes}"
        );
    }
}

#[test]
fn a_channel_answer_with_another_chats_message_raises_the_anchor_to_its_own_newest() {
    for writes in ["swift", "lean"] {
        let actual = run(json!({
            "writes": writes,
            "peers": peers(),
            "replies": {(HISTORY): [page(&[message(FRIEND, 500, "elsewhere"), message(NEWS, 12, "own")])]},
            "methods": [HISTORY],
            "watch": [NEWS, FRIEND],
            "fills": [fill(NEWS, MAX - 1, 1)],
        }));
        assert_eq!(
            actual["peers"][0]["rows"],
            json!([{"id": 12, "text": "own", "thread": 1}]),
            "{writes}"
        );
        assert_eq!(actual["peers"][0]["anchor"], json!(12), "{writes}");
        assert_eq!(
            actual["peers"][1]["rows"],
            json!([{"id": 500, "text": "elsewhere"}]),
            "{writes}"
        );
    }
}

#[test]
fn a_monoforum_message_without_a_saved_peer_takes_the_general_thread_and_asks_for_no_dialogs() {
    let no_dialogs = [
        words(&[0xf83ae221]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
    ]
    .concat();
    let dialogs_request = [words(&[0x6f6f9c96, 2]), channel_input(DIRECT), vector(&[])].concat();
    let actual = run(json!({
        "peers": peers(),
        "replies": {(HISTORY): [page(&[message(DIRECT, 12, "announcement")])], (DIALOGS): [no_dialogs]},
        "methods": [HISTORY, DIALOGS],
        "watch": [DIRECT],
        "fills": [fill(DIRECT, MAX - 1, 1)],
    }));
    assert_eq!(
        actual["fills"][0]["requests"],
        json!({
            (HISTORY): [history(channel_input(DIRECT), MAX, 0, MAX, 0)],
            (DIALOGS): [dialogs_request],
        })
    );
    assert_eq!(
        actual["peers"][0]["rows"],
        json!([{"id": 12, "text": "announcement", "thread": 1}])
    );
    assert_eq!(actual["peers"][0]["holes"], json!([[1, 11]]));
}

#[test]
fn a_bot_forum_fill_stores_a_message_outside_any_topic_at_once() {
    let actual = run(json!({
        "peers": peers(),
        "replies": {(HISTORY): [page(&[message(BOT, 12, "plain")])]},
        "methods": [HISTORY, "messages.getForumTopicsByID"],
        "watch": [BOT],
        "fills": [fill(BOT, MAX - 1, 1)],
    }));
    let bot_input = [words(&[0xdde8a54c]), long(BOT), long(BOT + 1000)].concat();
    assert_eq!(
        actual["fills"][0]["requests"],
        json!({(HISTORY): [history(bot_input, MAX, 0, MAX, 0)]})
    );
    assert_eq!(
        actual["peers"][0]["rows"],
        json!([{"id": 12, "text": "plain"}])
    );
}
