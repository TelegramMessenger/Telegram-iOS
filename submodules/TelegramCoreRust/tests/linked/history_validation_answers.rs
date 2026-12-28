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

fn history(ids: &[i32]) -> Bytes {
    let (first, last) = (ids[0], ids[ids.len() - 1]);
    let count = i32::try_from(ids.len()).unwrap();
    [
        words(&[0x4423_e6c5]),
        input(NEWS),
        ints(&[last + 1, 0, 0, count, last + 1, first - 1]),
        plain_hash(ids).to_le_bytes().to_vec(),
    ]
    .concat()
}

fn replies(ids: &[i32]) -> Bytes {
    let (first, last) = (ids[0], ids[ids.len() - 1]);
    let count = i32::try_from(ids.len()).unwrap();
    [
        words(&[0x22dd_d30c]),
        input(FORUM),
        ints(&[5, last, 0, -1, count, last + 1, first - 1]),
        plain_hash(ids).to_le_bytes().to_vec(),
    ]
    .concat()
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
    crate::common::batch("linked-history_validation_answers", &[input])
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

fn thread_view() -> Value {
    json!({"view": 1, "peer": FORUM, "thread": 5})
}

fn kept(id: i32) -> Value {
    json!({"id": id, "text": format!("local {id}"), "pts": 1})
}

fn topic(id: i32) -> Value {
    with(kept(id), json!({"thread": 5}))
}

#[test]
fn a_thread_answer_replaces_edited_messages_keeps_the_rest_and_adds_new_ones() {
    let edited = Post {
        chat: FORUM,
        id: 6,
        edited: Some(500),
        link: false,
    };
    let actual = run(json!({
        "peers": [channel(FORUM, true)],
        "states": [[FORUM, 30, 10]],
        "messages": [
            with(post(FORUM, 4), json!({"thread": 6})),
            with(post(FORUM, 6), json!({"live": true})),
            with(post(FORUM, 7), json!({"forwarded": true})),
        ],
        "replies": {(REPLIES): [answer(&[
            at(FORUM, 4),
            edited.bytes(),
            at(FORUM, 7),
            at(FORUM, 9),
        ])]},
        "methods": METHODS,
        "steps": [{
            "view": thread_view(),
            "await": {(REPLIES): 1},
            "awaitRows": [[FORUM, 6, 1], [FORUM, 9, 0]],
            "quiet": 0.5,
        }],
        "watch": [FORUM],
    }));
    assert_eq!(
        requests(&actual),
        vec![json!({(REPLIES): [replies(&[6, 7])]})]
    );
    assert_eq!(
        actual["peers"],
        json!([[
            {"id": 4, "text": "local 4", "pts": 1, "thread": 6, "version": 1},
            {"id": 6, "text": "m6", "edited": 500, "live": true, "thread": 5, "version": 1},
            {"id": 7, "text": "local 7", "pts": 1, "thread": 5, "forwarded": [9, "s"], "version": 1},
            {"id": 9, "text": "m9", "thread": 5},
        ]])
    );
}

fn thread_confirmation(reply: Value, gone: Value) -> (Vec<Value>, Value) {
    let history = slice_answer(&[at(FORUM, 7)]);
    let step = json!({
        "view": thread_view(),
        "await": {(CONFIRM): 1},
        "awaitGone": gone,
        "awaitRows": [[FORUM, 7, 1]],
        "quiet": 0.6,
    });
    let actual = run(json!({
        "peers": [channel(FORUM, true)],
        "states": [[FORUM, 30, 10]],
        "messages": [post(FORUM, 6), post(FORUM, 7)],
        "replies": {(REPLIES): [history], (CONFIRM): [reply]},
        "methods": METHODS,
        "steps": [step],
        "watch": [FORUM],
    }));
    (requests(&actual), actual["peers"][0].clone())
}

#[test]
fn a_thread_message_the_answer_leaves_out_goes_only_when_the_channel_confirms_it() {
    let asked = json!({(REPLIES): [replies(&[6, 7])], (CONFIRM): [confirm(FORUM, 6)]});
    let seventh = with(topic(7), json!({"version": 1}));
    let both = json!([topic(6), seventh]);
    for reply in [
        json!(channel_answer(30, &[at(FORUM, 6)])),
        json!(not_modified()),
        json!("CHANNEL_PRIVATE"),
    ] {
        let (sent, rows) = thread_confirmation(reply, json!([]));
        assert_eq!(sent, vec![asked.clone()]);
        assert_eq!(rows, both);
    }
    let reply = json!(slice_answer(&[gone(FORUM, 6)]));
    let (sent, rows) = thread_confirmation(reply, json!([[FORUM, 6]]));
    assert_eq!(sent, vec![asked]);
    assert_eq!(rows, json!([seventh]));
}

fn channel_confirmation(reply: Value) -> (Vec<Value>, Value) {
    let history = channel_answer(40, &[at(NEWS, 7)]);
    let step = json!({
        "view": json!({"view": 1, "peer": NEWS}),
        "await": {(CONFIRM): 1},
        "awaitRows": [[NEWS, 7, 1]],
        "quiet": 0.6,
    });
    let actual = run(json!({
        "peers": [channel(NEWS, true)],
        "states": [[NEWS, 30, 10]],
        "messages": [post(NEWS, 6), post(NEWS, 7)],
        "replies": {(HISTORY): [history], (CONFIRM): [reply]},
        "methods": METHODS,
        "steps": [step],
        "watch": [NEWS],
    }));
    (requests(&actual), actual["peers"][0].clone())
}

#[test]
fn a_channel_post_the_answer_leaves_out_stays_unless_the_channel_says_it_is_gone() {
    let asked = json!({(HISTORY): [history(&[6, 7])], (CONFIRM): [confirm(NEWS, 6)]});
    let rows = json!([kept(6), with(kept(7), json!({"pts": 40, "version": 1}))]);
    for reply in [
        json!(slice_answer(&[at(NEWS, 6)])),
        json!("CHANNEL_PRIVATE"),
    ] {
        let (sent, stored) = channel_confirmation(reply);
        assert_eq!(sent, vec![asked.clone()]);
        assert_eq!(stored, rows);
    }
}

#[test]
fn a_tagged_post_keeps_its_tag_only_while_the_confirmation_still_carries_it() {
    let tagged = || with(post(NEWS, 6), json!({"tags": URL, "forwarded": true}));
    let searched = [
        words(&[0x29ee_847a, 0]),
        input(NEWS),
        words(&[0, URL_FILTER, 0, 0]),
        ints(&[7, 0, 1, 7, 5]),
        plain_hash(&[6]).to_le_bytes().to_vec(),
    ]
    .concat();
    let linked = Post {
        chat: NEWS,
        id: 6,
        edited: None,
        link: true,
    };
    let untagged = json!([
        {"id": 6, "text": "local 6", "pts": 30, "forwarded": [9, "s"], "version": 1},
    ]);
    let still = json!([with(kept(6), json!({"tags": URL, "forwarded": [9, "s"]}))]);
    for (reply, rows, written) in [
        (at(NEWS, 6), untagged, json!([[NEWS, 6, 1]])),
        (linked.bytes(), still, json!([])),
    ] {
        let actual = run(json!({
            "peers": [channel(NEWS, true)],
            "states": [[NEWS, 30, 10]],
            "messages": [tagged()],
            "replies": {
                (SEARCH): [channel_answer(40, &[])],
                (CONFIRM): [answer(&[reply])],
            },
            "methods": METHODS,
            "steps": [{
                "view": {"view": 1, "peer": NEWS, "tag": URL},
                "await": {(CONFIRM): 1},
                "awaitRows": written,
                "quiet": 0.6,
            }],
            "watch": [NEWS],
        }));
        assert_eq!(
            requests(&actual),
            vec![json!({(SEARCH): [searched], (CONFIRM): [confirm(NEWS, 6)]})]
        );
        assert_eq!(actual["peers"][0], rows);
    }
}

#[test]
fn an_unmodified_batch_restamps_forwarded_posts_at_the_channels_pts() {
    let actual = run(json!({
        "peers": [channel(NEWS, true)],
        "states": [[NEWS, 30, 10]],
        "messages": [with(post(NEWS, 6), json!({"forwarded": true}))],
        "replies": {(HISTORY): [not_modified()]},
        "methods": METHODS,
        "steps": [{"view": {"view": 1, "peer": NEWS}, "awaitPts": [[NEWS, 6, 30]]}],
        "watch": [NEWS],
    }));
    assert_eq!(requests(&actual), vec![json!({(HISTORY): [history(&[6])]})]);
    assert_eq!(
        actual["peers"],
        json!([[{"id": 6, "text": "local 6", "pts": 30, "forwarded": [9, "s"], "version": 1}]])
    );
}

fn own_message(id: i32, edited: Option<i32>) -> Bytes {
    let flags = u32::from(edited.is_some()) << 15 | 1 << 30;
    let mut bytes = [
        words(&[0xf901_a47e, flags, 0]),
        ints(&[id]),
        words(&[0x5951_1722]),
        long(SELF),
        ints(&[500 + id]),
        text(&format!("m{id}")),
    ]
    .concat();
    if let Some(edited) = edited {
        bytes.extend(ints(&[edited]));
    }
    bytes.extend(ints(&[7]));
    bytes
}

fn quick_entry(id: i32) -> Value {
    json!({"peer": SELF, "id": id, "date": 500 + id, "space": "quick", "thread": 7})
}

fn quick_view() -> Value {
    json!({"view": 1, "peer": SELF, "space": "quick", "thread": 7})
}

#[test]
fn a_quick_reply_answer_of_any_shape_replaces_adds_and_deletes_without_confirming() {
    let messages = [own_message(1, Some(999)), own_message(3, None)];
    for reply in [
        answer(&messages),
        slice_answer(&messages),
        channel_answer(5, &messages),
    ] {
        let actual = run(json!({
            "peers": [{"id": SELF, "kind": "user"}],
            "messages": [quick_entry(1), quick_entry(2)],
            "replies": {(QUICK): [reply]},
            "methods": METHODS,
            "steps": [{"view": quick_view(), "awaitGone": [[SELF, 2, "quick"]]}],
            "watch": [SELF],
        }));
        assert_eq!(requests(&actual)[0].as_object().unwrap().len(), 1);
        assert_eq!(
            actual["peers"],
            json!([[
                {"id": 1, "text": "m1", "edited": 999, "thread": 7, "space": "quick", "version": 1},
                {"id": 3, "text": "m3", "thread": 7, "space": "quick"},
            ]])
        );
    }
}

#[test]
fn an_unmodified_quick_reply_answer_keeps_edited_messages_as_they_are() {
    let actual = run(json!({
        "peers": [{"id": SELF, "kind": "user"}],
        "messages": [with(quick_entry(1), json!({"edited": 950}))],
        "replies": {(QUICK): [not_modified()]},
        "methods": METHODS,
        "steps": [{
            "view": quick_view(),
            "await": {(QUICK): 1},
            "awaitRows": [[SELF, 1, 1, "quick"]],
            "quiet": 0.5,
        }],
        "watch": [SELF],
    }));
    assert_eq!(
        actual["peers"],
        json!([[
            {"id": 1, "text": "local 1", "edited": 950, "thread": 7, "space": "quick", "version": 1},
        ]])
    );
}

#[test]
fn views_of_a_chat_that_is_not_stored_send_nothing() {
    let actual = run(json!({
        "states": [[FORUM, 30, 10]],
        "messages": [
            post(FORUM, 6),
            quick_entry(1),
            {"peer": SELF + 1, "id": 1, "date": 900, "space": "scheduled"},
        ],
        "methods": METHODS,
        "steps": [
            {"view": thread_view(), "quiet": 0.3},
            {"view": quick_view(), "quiet": 0.3},
            {"view": {"view": 3, "peer": SELF + 1, "space": "scheduled"}, "quiet": 0.3},
        ],
    }));
    assert_eq!(requests(&actual), vec![json!({}), json!({}), json!({})]);
}
