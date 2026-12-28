use serde_json::{json, Value};

type Bytes = Vec<u8>;

const HISTORY: &str = "messages.getHistory";
const REPLIES: &str = "messages.getReplies";
const SEARCH: &str = "messages.search";
const CONFIRM: &str = "channels.getMessages";
const SCHEDULED: &str = "messages.getScheduledHistory";
const QUICK: &str = "messages.getQuickReplyMessages";
const METHODS: [&str; 6] = [HISTORY, REPLIES, SEARCH, CONFIRM, SCHEDULED, QUICK];
const SELF: i64 = 1000;
const NEWS: i64 = (2 << 32) | 63;
const FORUM: i64 = (2 << 32) | 64;
const URL: u32 = 1 << 3;
const URL_FILTER: u32 = 0x7ef0_dd87;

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
    let mut bytes = vec![u8::try_from(value.len()).unwrap()];
    bytes.extend_from_slice(value.as_bytes());
    bytes.resize(bytes.len().next_multiple_of(4), 0);
    bytes
}

fn vector(entries: &[Bytes]) -> Bytes {
    let mut bytes = words(&[0x1cb5_c415, u32::try_from(entries.len()).unwrap()]);
    bytes.extend(entries.iter().flatten().copied());
    bytes
}

fn combine(acc: &mut u64, value: u64) {
    *acc ^= *acc >> 21;
    *acc ^= *acc << 35;
    *acc ^= *acc >> 4;
    *acc = acc.wrapping_add(value);
}

fn plain_hash(ids: &[i32]) -> u64 {
    let mut acc = 0;
    for id in ids.iter().rev() {
        combine(&mut acc, u64::try_from(*id).unwrap());
        combine(&mut acc, u64::try_from(100 + id).unwrap());
    }
    acc
}

fn input(peer: i64) -> Bytes {
    let raw = peer & 0xffff_ffff;
    [words(&[0x27bc_bbfc]), long(raw), long(raw + 2000)].concat()
}

fn confirm(peer: i64, id: i32) -> Bytes {
    let raw = peer & 0xffff_ffff;
    let wanted = [words(&[0xa676_a322]), ints(&[id])].concat();
    [
        words(&[0xad8c_9a23, 0xf35a_ec28]),
        long(raw),
        long(raw + 2000),
        vector(&[wanted]),
    ]
    .concat()
}

fn peer_bytes(chat: i64) -> Bytes {
    [words(&[0xa2a5_371e]), long(chat & 0xffff_ffff)].concat()
}

#[derive(Clone, Copy)]
struct Post {
    chat: i64,
    id: i32,
    edited: Option<i32>,
    link: bool,
}

impl Post {
    fn bytes(self) -> Bytes {
        let topic = self.chat == FORUM;
        let flags = u32::from(topic) << 3
            | u32::from(self.link) << 7
            | u32::from(self.edited.is_some()) << 15;
        let mut bytes = [
            words(&[0xf901_a47e, flags, 0]),
            ints(&[self.id]),
            peer_bytes(self.chat),
        ]
        .concat();
        if topic {
            bytes.extend(words(&[0xddb5_ab75, 24, 5]));
        }
        bytes.extend(ints(&[100 + self.id]));
        bytes.extend(text(&format!("m{}", self.id)));
        if self.link {
            let entity = [words(&[0x6ed0_2538]), ints(&[0, 1])].concat();
            bytes.extend(vector(&[entity]));
        }
        if let Some(edited) = self.edited {
            bytes.extend(ints(&[edited]));
        }
        bytes
    }
}

fn at(chat: i64, id: i32) -> Bytes {
    Post {
        chat,
        id,
        edited: None,
        link: false,
    }
    .bytes()
}

fn gone(chat: i64, id: i32) -> Bytes {
    [words(&[0x90a6_ca84, 1]), ints(&[id]), peer_bytes(chat)].concat()
}

fn answer(messages: &[Bytes]) -> Bytes {
    [
        words(&[0x1d73_e7ea]),
        vector(messages),
        vector(&[]),
        vector(&[]),
        vector(&[]),
    ]
    .concat()
}

fn slice_answer(messages: &[Bytes]) -> Bytes {
    [
        words(&[0x5f20_6716, 0]),
        ints(&[9]),
        vector(messages),
        vector(&[]),
        vector(&[]),
        vector(&[]),
    ]
    .concat()
}

fn channel_answer(pts: i32, messages: &[Bytes]) -> Bytes {
    [
        words(&[0xc776_ba4e, 0]),
        ints(&[pts, 50]),
        vector(messages),
        vector(&[]),
        vector(&[]),
        vector(&[]),
    ]
    .concat()
}

fn not_modified() -> Bytes {
    words(&[0x7453_5f21, 3])
}

fn channel(id: i64, hash: bool) -> Value {
    let kind = if id == FORUM { "forum" } else { "channel" };
    json!({"id": id, "kind": kind, "hash": hash})
}

fn post(chat: i64, id: i32) -> Value {
    let mut value = json!({"peer": chat, "id": id, "date": 100 + id, "pts": 1});
    if chat == FORUM {
        value["thread"] = json!(5);
    }
    value
}

fn with(mut value: Value, extra: Value) -> Value {
    value
        .as_object_mut()
        .unwrap()
        .extend(extra.as_object().unwrap().clone());
    value
}

fn run(input: Value) -> Value {
    super::require_linked_backend();
    crate::common::batch("linked-history_more_validation", &[input])
        .pop()
        .unwrap()
}

fn requests(actual: &Value) -> Vec<Value> {
    actual["steps"]
        .as_array()
        .unwrap()
        .iter()
        .map(|step| step["requests"].clone())
        .collect()
}

fn hashed(ids: &[i32]) -> Bytes {
    plain_hash(ids).to_le_bytes().to_vec()
}

fn history(asked: &[i32], present: &[i32]) -> Bytes {
    let (first, last) = (asked[0], asked[asked.len() - 1]);
    let count = i32::try_from(asked.len()).unwrap();
    [
        words(&[0x4423_e6c5]),
        input(NEWS),
        ints(&[last + 1, 0, 0, count, last + 1, first - 1]),
        hashed(present),
    ]
    .concat()
}

fn replies(asked: &[i32], present: &[i32]) -> Bytes {
    let (first, last) = (asked[0], asked[asked.len() - 1]);
    let count = i32::try_from(asked.len()).unwrap();
    [
        words(&[0x22dd_d30c]),
        input(FORUM),
        ints(&[5, last, 0, -1, count, last + 1, first - 1]),
        hashed(present),
    ]
    .concat()
}

fn search(chat: i64, id: i32) -> Bytes {
    let topic = chat == FORUM;
    let mut bytes = [
        words(&[0x29ee_847a, u32::from(topic) << 1]),
        input(chat),
        words(&[0]),
    ]
    .concat();
    if topic {
        bytes.extend(ints(&[5]));
    }
    bytes.extend(words(&[URL_FILTER, 0, 0]));
    bytes.extend(ints(&[id + 1, 0, 1, id + 1, id - 1]));
    bytes.extend(hashed(&[id]));
    bytes
}

fn linked(chat: i64, id: i32) -> Bytes {
    Post {
        chat,
        id,
        edited: None,
        link: true,
    }
    .bytes()
}

fn edited(chat: i64, id: i32, date: i32) -> Bytes {
    Post {
        chat,
        id,
        edited: Some(date),
        link: false,
    }
    .bytes()
}

fn thread_view() -> Value {
    json!({"view": 1, "peer": FORUM, "thread": 5})
}

fn news_view() -> Value {
    json!({"view": 1, "peer": NEWS})
}

fn kept(id: i32, pts: i32, version: i32) -> Value {
    json!({"id": id, "text": format!("local {id}"), "pts": pts, "version": version})
}

fn topic(id: i32, pts: i32, version: i32) -> Value {
    with(kept(id, pts, version), json!({"thread": 5}))
}

fn news(input: Value) -> Value {
    run(with(
        json!({
            "peers": [channel(NEWS, true)],
            "states": [[NEWS, 30, 10]],
            "messages": [post(NEWS, 6), post(NEWS, 7)],
            "methods": METHODS,
            "watch": [NEWS],
        }),
        input,
    ))
}

fn forum(input: Value) -> Value {
    run(with(
        json!({
            "peers": [channel(FORUM, true)],
            "states": [[FORUM, 30, 10]],
            "messages": [post(FORUM, 6), post(FORUM, 7)],
            "methods": METHODS,
            "watch": [FORUM],
        }),
        input,
    ))
}

fn own_message(id: i32, edited: Option<i32>) -> Bytes {
    let flags = u32::from(edited.is_some()) << 15;
    let mut bytes = [
        words(&[0xf901_a47e, flags, 0]),
        ints(&[id]),
        words(&[0x5951_1722]),
        long(SELF),
        ints(&[900 - id]),
        text(&format!("m{id}")),
    ]
    .concat();
    if let Some(edited) = edited {
        bytes.extend(ints(&[edited]));
    }
    bytes
}

#[test]
fn a_scheduled_answer_of_a_slice_or_channel_shape_is_applied_like_a_full_one() {
    let entry = |id: i32| json!({"peer": SELF, "id": id, "date": 900 - id, "space": "scheduled"});
    let messages = [own_message(1, Some(999)), own_message(3, None)];
    for reply in [slice_answer(&messages), channel_answer(5, &messages)] {
        let actual = run(json!({
            "peers": [{"id": SELF, "kind": "user"}],
            "messages": [entry(1), entry(2)],
            "replies": {(SCHEDULED): [reply]},
            "methods": METHODS,
            "steps": [{
                "view": {"view": 1, "peer": SELF, "space": "scheduled"},
                "awaitGone": [[SELF, 2, "scheduled"]],
            }],
            "watch": [SELF],
        }));
        assert_eq!(
            actual["peers"],
            json!([[
                {"id": 1, "text": "m1", "edited": 999, "space": "scheduled", "version": 1},
                {"id": 3, "text": "m3", "space": "scheduled"},
            ]])
        );
    }
}

#[test]
fn a_quick_reply_view_of_a_chat_that_is_not_stored_asks_nothing() {
    let other = SELF + 2;
    let entry =
        |peer: i64| json!({"peer": peer, "id": 1, "date": 501, "space": "quick", "thread": 7});
    let view =
        |id: i32, peer: i64| json!({"view": id, "peer": peer, "space": "quick", "thread": 7});
    let actual = run(json!({
        "peers": [{"id": SELF, "kind": "user"}],
        "messages": [entry(SELF), entry(other)],
        "replies": {(QUICK): [not_modified()]},
        "methods": METHODS,
        "steps": [
            {"view": view(1, other)},
            {"view": view(2, SELF), "awaitRows": [[SELF, 1, 1, "quick"]]},
        ],
    }));
    let sent = requests(&actual);
    assert_eq!(sent[0], json!({}));
    assert_eq!(sent[1][QUICK].as_array().unwrap().len(), 1);
}

#[test]
fn a_thread_view_shown_again_asks_only_for_posts_no_batch_holds() {
    let added = json!({"peer": FORUM, "id": 8, "date": 108, "thread": 5});
    let actual = forum(json!({
        "replies": {(REPLIES): [
            answer(&[at(FORUM, 6), at(FORUM, 7)]),
            answer(&[at(FORUM, 8)]),
        ]},
        "steps": [
            {"view": thread_view(), "awaitRows": [[FORUM, 6, 1], [FORUM, 7, 1]]},
            {"ops": [{"store": added}], "view": thread_view(), "awaitRows": [[FORUM, 8, 1]]},
        ],
    }));
    assert_eq!(
        requests(&actual),
        vec![
            json!({(REPLIES): [replies(&[6, 7], &[6, 7])]}),
            json!({(REPLIES): [replies(&[8], &[8])]}),
        ]
    );
    assert_eq!(
        actual["peers"],
        json!([[
            topic(6, 1, 1),
            topic(7, 1, 1),
            {"id": 8, "text": "local 8", "thread": 5, "version": 1},
        ]])
    );
}

#[test]
fn an_untagged_album_member_in_a_tagged_view_is_not_asked_about() {
    for chat in [NEWS, FORUM] {
        let member = |id: i32, tags: u32| with(post(chat, id), json!({"tags": tags, "group": 77}));
        let mut view = json!({"view": 1, "peer": chat, "tag": URL, "grouped": true});
        if chat == FORUM {
            view["thread"] = json!(5);
        }
        let actual = run(json!({
            "peers": [channel(chat, true)],
            "states": [[chat, 30, 10]],
            "messages": [member(6, URL), member(7, 0)],
            "replies": {(SEARCH): [answer(&[linked(chat, 6)])]},
            "methods": METHODS,
            "steps": [{"view": view, "awaitRows": [[chat, 6, 1]]}],
            "watch": [chat],
        }));
        assert_eq!(actual["steps"][0]["entries"], json!([6, 7]));
        assert_eq!(
            requests(&actual),
            vec![json!({(SEARCH): [search(chat, 6)]})]
        );
        let rows = actual["peers"][0].as_array().unwrap();
        assert_eq!(rows[1]["text"], json!("local 7"));
        assert_eq!(rows[1]["version"], Value::Null);
    }
}

#[test]
fn a_failed_thread_request_writes_nothing_and_confirms_nothing() {
    let actual = forum(json!({
        "replies": {(REPLIES): ["CHANNEL_PRIVATE"]},
        "steps": [{"view": thread_view(), "await": {(REPLIES): 1}, "quiet": 0.5}],
    }));
    assert_eq!(
        requests(&actual),
        vec![json!({(REPLIES): [replies(&[6, 7], &[6, 7])]})]
    );
    let untouched =
        |id: i32| json!({"id": id, "text": format!("local {id}"), "pts": 1, "thread": 5});
    assert_eq!(actual["peers"], json!([[untouched(6), untouched(7)]]));
}

#[test]
fn a_thread_answer_older_than_the_deletion_record_writes_nothing() {
    let actual = forum(json!({
        "replies": {
            (REPLIES): [answer(&[edited(FORUM, 7, 500)])],
            (CONFIRM): [answer(&[gone(FORUM, 6)])],
        },
        "steps": [{
            "view": thread_view(),
            "stale": true,
            "await": {(CONFIRM): 1},
            "quiet": 0.5,
        }],
    }));
    assert_eq!(
        requests(&actual),
        vec![json!({
            (REPLIES): [replies(&[6, 7], &[6, 7])],
            (CONFIRM): [confirm(FORUM, 6)],
        })]
    );
    let untouched =
        |id: i32| json!({"id": id, "text": format!("local {id}"), "pts": 1, "thread": 5});
    assert_eq!(actual["peers"], json!([[untouched(6), untouched(7)]]));
}

#[test]
fn a_thread_answer_replaces_a_stored_edit_only_with_another_edit_date() {
    let stored = |id: i32| with(post(FORUM, id), json!({"edited": 400}));
    let actual = forum(json!({
        "messages": [stored(6), stored(7)],
        "replies": {(REPLIES): [answer(&[edited(FORUM, 6, 400), edited(FORUM, 7, 500)])]},
        "steps": [{"view": thread_view(), "awaitRows": [[FORUM, 6, 1], [FORUM, 7, 1]]}],
    }));
    assert_eq!(
        actual["peers"],
        json!([[
            with(topic(6, 1, 1), json!({"edited": 400})),
            {"id": 7, "text": "m7", "edited": 500, "thread": 5, "version": 1},
        ]])
    );
}

#[test]
fn a_channel_that_loses_its_input_while_asked_has_nothing_deleted() {
    let community = |chat: i64| json!({"peer": {"id": chat, "kind": "community", "hash": false}});
    let actual = news(json!({
        "steps": [{
            "view": news_view(),
            "hold": {
                "method": HISTORY,
                "reply": channel_answer(40, &[at(NEWS, 7)]),
                "during": [community(NEWS)],
            },
            "awaitRows": [[NEWS, 7, 1]],
        }],
    }));
    assert_eq!(
        requests(&actual),
        vec![json!({(HISTORY): [history(&[6, 7], &[6, 7])]})]
    );
    let untouched = json!({"id": 6, "text": "local 6", "pts": 1});
    assert_eq!(actual["peers"], json!([[untouched, kept(7, 40, 1)]]));

    let actual = forum(json!({
        "steps": [{
            "view": thread_view(),
            "hold": {
                "method": REPLIES,
                "reply": answer(&[at(FORUM, 7)]),
                "during": [community(FORUM)],
            },
            "awaitRows": [[FORUM, 7, 1]],
        }],
    }));
    assert_eq!(
        requests(&actual),
        vec![json!({(REPLIES): [replies(&[6, 7], &[6, 7])]})]
    );
    let untouched = json!({"id": 6, "text": "local 6", "pts": 1, "thread": 5});
    assert_eq!(actual["peers"], json!([[untouched, topic(7, 1, 1)]]));
}

fn moved(chat: i64) -> Value {
    json!({"external": [{"delete": [chat, 6]}, {"state": [chat, 31, 10]}]})
}

#[test]
fn an_answer_overtaken_by_another_process_is_dropped_and_asked_again() {
    let actual = news(json!({
        "logged": "another process moved",
        "steps": [{
            "view": news_view(),
            "hold": {
                "method": HISTORY,
                "reply": channel_answer(30, &[at(NEWS, 6), at(NEWS, 7)]),
                "then": [channel_answer(31, &[at(NEWS, 7)])],
                "during": [moved(NEWS)],
            },
            "awaitRows": [[NEWS, 7, 1]],
        }],
    }));
    assert_eq!(
        requests(&actual),
        vec![json!({(HISTORY): [history(&[6, 7], &[6, 7]), history(&[6, 7], &[7])]})]
    );
    assert_eq!(actual["peers"], json!([[kept(7, 31, 1)]]));
    assert_eq!(actual["logged"], json!(1));

    let actual = forum(json!({
        "logged": "another process moved",
        "steps": [{
            "view": thread_view(),
            "hold": {
                "method": REPLIES,
                "reply": answer(&[at(FORUM, 6), at(FORUM, 7)]),
                "then": [answer(&[at(FORUM, 7)])],
                "during": [moved(FORUM)],
            },
            "awaitRows": [[FORUM, 7, 1]],
        }],
    }));
    assert_eq!(
        requests(&actual),
        vec![json!({(REPLIES): [replies(&[6, 7], &[6, 7]), replies(&[6, 7], &[7])]})]
    );
    assert_eq!(actual["peers"], json!([[topic(7, 1, 1)]]));
    assert_eq!(actual["logged"], json!(1));
}

#[test]
fn a_stored_post_outside_the_batch_that_the_answer_carries_is_restamped() {
    let current = with(post(NEWS, 6), json!({"pts": 20}));
    let actual = news(json!({
        "messages": [current, post(NEWS, 7)],
        "replies": {(HISTORY): [channel_answer(30, &[at(NEWS, 6), at(NEWS, 7)])]},
        "steps": [{"view": news_view(), "awaitRows": [[NEWS, 6, 1], [NEWS, 7, 1]]}],
    }));
    assert_eq!(
        requests(&actual),
        vec![json!({(HISTORY): [history(&[7], &[7])]})]
    );
    assert_eq!(actual["peers"], json!([[kept(6, 30, 1), kept(7, 30, 1)]]));
}

#[test]
fn a_view_that_turns_into_a_loading_anchor_abandons_its_batch() {
    let loading = json!({"view": 1, "peer": NEWS, "loading": 6});
    let actual = news(json!({
        "messages": [post(NEWS, 6)],
        "steps": [{
            "view": news_view(),
            "hold": {
                "method": HISTORY,
                "reply": channel_answer(30, &[edited(NEWS, 6, 500)]),
                "then": [not_modified()],
                "during": [{"view": loading}, {"view": news_view()}],
            },
            "awaitRows": [[NEWS, 6, 1]],
        }],
    }));
    let asked = history(&[6], &[6]);
    assert_eq!(requests(&actual), vec![json!({(HISTORY): [asked, asked]})]);
    assert_eq!(actual["peers"], json!([[kept(6, 30, 1)]]));
}

#[test]
fn a_post_that_leaves_a_batch_in_flight_is_asked_about_again_when_it_returns() {
    let actual = news(json!({
        "steps": [{
            "view": news_view(),
            "hold": {
                "method": HISTORY,
                "reply": not_modified(),
                "then": [not_modified()],
                "during": [
                    {"delete": [NEWS, 6]},
                    {"view": news_view()},
                    {"store": post(NEWS, 6)},
                    {"view": news_view()},
                ],
            },
            "awaitRows": [[NEWS, 6, 1], [NEWS, 7, 1]],
            "await": {(HISTORY): 2},
        }],
    }));
    assert_eq!(
        requests(&actual),
        vec![json!({(HISTORY): [history(&[6, 7], &[6, 7]), history(&[6], &[6])]})]
    );
    let rows = actual["peers"][0].as_array().unwrap();
    assert_eq!(rows[0]["pts"], json!(30));
    assert_eq!(rows[1], kept(7, 30, 1));
}

#[test]
fn a_peer_id_is_folded_into_a_hash_by_its_raw_id() {
    let seed = 0x0123_4567_89ab_cdef_i64;
    let actual = run(json!({"combine": [[seed, NEWS], [0, SELF]]}));
    let mut first = u64::try_from(seed).unwrap();
    combine(&mut first, 63);
    assert_eq!(
        actual["combined"],
        json!([i64::from_le_bytes(first.to_le_bytes()), SELF])
    );
}
