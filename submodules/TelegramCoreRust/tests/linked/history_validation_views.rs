use serde_json::{json, Value};

type Bytes = Vec<u8>;

const HISTORY: &str = "messages.getHistory";
const SEARCH: &str = "messages.search";
const CONFIRM: &str = "channels.getMessages";
const METHODS: [&str; 3] = [HISTORY, SEARCH, CONFIRM];
const NEWS: i64 = (2 << 32) | 63;
const QUIET: i64 = (2 << 32) | 67;
const HIDDEN: i64 = (2 << 32) | 68;
const URL: u32 = 1 << 3;
const PHOTO_FILTER: u32 = 0x7ef0dd87;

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
    let mut bytes = words(&[0x1cb5c415, u32::try_from(entries.len()).unwrap()]);
    bytes.extend(entries.iter().flatten().copied());
    bytes
}

fn combine(acc: &mut u64, value: u64) {
    *acc ^= *acc >> 21;
    *acc ^= *acc << 35;
    *acc ^= *acc >> 4;
    *acc = acc.wrapping_add(value);
}

fn hash(newest_first: &[(i32, i32, bool)]) -> u64 {
    let mut acc = 0;
    for (id, date, pinned) in newest_first {
        combine(&mut acc, u64::try_from(*id).unwrap());
        if *pinned {
            combine(&mut acc, 1);
        }
        combine(&mut acc, u64::try_from(*date).unwrap());
    }
    acc
}

fn plain_hash(ids: &[i32]) -> u64 {
    let entries: Vec<_> = ids.iter().rev().map(|id| (*id, 100 + id, false)).collect();
    hash(&entries)
}

fn input(peer: i64) -> Bytes {
    let raw = peer & 0xffff_ffff;
    [words(&[0x27bcbbfc]), long(raw), long(raw + 2000)].concat()
}

fn history(peer: i64, ids: &[i32], hash: u64) -> Bytes {
    let (first, last) = (ids[0], ids[ids.len() - 1]);
    let count = i32::try_from(ids.len()).unwrap();
    [
        words(&[0x4423e6c5]),
        input(peer),
        ints(&[last + 1, 0, 0, count, last + 1, first - 1]),
        hash.to_le_bytes().to_vec(),
    ]
    .concat()
}

fn confirm(peer: i64, ids: &[i32]) -> Bytes {
    let raw = peer & 0xffff_ffff;
    let ids: Vec<_> = ids
        .iter()
        .map(|id| [words(&[0xa676a322]), ints(&[*id])].concat())
        .collect();
    [
        words(&[0xad8c9a23, 0xf35aec28]),
        long(raw),
        long(raw + 2000),
        vector(&ids),
    ]
    .concat()
}

fn peer_bytes(id: i64) -> Bytes {
    [words(&[0xa2a5371e]), long(id & 0xffff_ffff)].concat()
}

#[derive(Default, Clone, Copy)]
struct Message {
    id: i32,
    edited: Option<i32>,
    link: bool,
}

impl Message {
    fn bytes(&self, chat: i64) -> Bytes {
        let flags = u32::from(self.link) << 7 | u32::from(self.edited.is_some()) << 15;
        let mut bytes = [
            words(&[0xf901a47e, flags, 0]),
            ints(&[self.id]),
            peer_bytes(chat),
            ints(&[100 + self.id]),
            text(&format!("m{}", self.id)),
        ]
        .concat();
        if self.link {
            bytes.extend(vector(&[[words(&[0x6ed02538]), ints(&[0, 1])].concat()]));
        }
        if let Some(edited) = self.edited {
            bytes.extend(ints(&[edited]));
        }
        bytes
    }
}

fn message(id: i32) -> Message {
    Message {
        id,
        ..Message::default()
    }
}

fn gone(chat: i64, id: i32) -> Bytes {
    [words(&[0x90a6ca84, 1]), ints(&[id]), peer_bytes(chat)].concat()
}

fn answer(messages: &[Bytes]) -> Bytes {
    [
        words(&[0x1d73e7ea]),
        vector(messages),
        vector(&[]),
        vector(&[]),
        vector(&[]),
    ]
    .concat()
}

fn channel_answer(pts: i32, chat: i64, messages: &[Message]) -> Bytes {
    let messages: Vec<_> = messages.iter().map(|m| m.bytes(chat)).collect();
    [
        words(&[0xc776ba4e, 0]),
        ints(&[pts, 50]),
        vector(&messages),
        vector(&[]),
        vector(&[]),
        vector(&[]),
    ]
    .concat()
}

fn not_modified() -> Bytes {
    words(&[0x74535f21, 3])
}

fn peers() -> Value {
    json!([
        {"id": NEWS, "kind": "channel"},
        {"id": QUIET, "kind": "channel"},
        {"id": HIDDEN, "kind": "channel", "hash": false},
    ])
}

fn post(chat: i64, id: i32, pts: Option<i32>) -> Value {
    let mut value = json!({"peer": chat, "id": id, "date": 100 + id});
    if let Some(pts) = pts {
        value["pts"] = json!(pts);
    }
    value
}

fn view(id: i32, chat: i64) -> Value {
    json!({"view": {"view": id, "peer": chat}})
}

fn awaiting(mut step: Value, key: &str, value: Value) -> Value {
    step[key] = value;
    step
}

fn run(input: Value) -> Value {
    super::require_linked_backend();
    crate::common::batch("linked-history_validation_views", &[input])
        .pop()
        .unwrap()
}

fn stored(id: i32, pts: i32) -> Value {
    json!({"id": id, "text": format!("local {id}"), "pts": pts})
}

fn with(mut value: Value, extra: Value) -> Value {
    value
        .as_object_mut()
        .unwrap()
        .extend(extra.as_object().unwrap().clone());
    value
}

const REPLIES: &str = "messages.getReplies";
const SCHEDULED: &str = "messages.getScheduledHistory";
const QUICK: &str = "messages.getQuickReplyMessages";
const SELF: i64 = 1000;

fn slice_answer(messages: &[Bytes]) -> Bytes {
    [
        words(&[0x5f206716, 0]),
        ints(&[9]),
        vector(messages),
        vector(&[]),
        vector(&[]),
        vector(&[]),
    ]
    .concat()
}

fn own_message(id: i32, date: i32, edited: Option<i32>, shortcut: Option<i32>) -> Bytes {
    let flags = u32::from(edited.is_some()) << 15 | u32::from(shortcut.is_some()) << 30;
    let mut bytes = [
        words(&[0xf901a47e, flags, 0]),
        ints(&[id]),
        words(&[0x59511722]),
        long(SELF),
        ints(&[date]),
        text(&format!("m{id}")),
    ]
    .concat();
    if let Some(edited) = edited {
        bytes.extend(ints(&[edited]));
    }
    if let Some(shortcut) = shortcut {
        bytes.extend(ints(&[shortcut]));
    }
    bytes
}

fn own_input() -> Bytes {
    [words(&[0xdde8a54c]), long(SELF), long(SELF + 1000)].concat()
}

fn scheduled_hash(newest_first: &[(i32, i32, i32)]) -> Bytes {
    let mut acc = 0;
    for (id, edited, date) in newest_first {
        for value in [id, edited, date] {
            combine(&mut acc, u64::try_from(*value).unwrap());
        }
    }
    acc.to_le_bytes().to_vec()
}

fn scheduled_request(hash: Bytes) -> Bytes {
    [words(&[0xf516760b]), own_input(), hash].concat()
}

fn quick_request(shortcut: i32, hash: Bytes) -> Bytes {
    [words(&[0x94a495c3, 0]), ints(&[shortcut]), hash].concat()
}

#[test]
fn every_answer_shape_updates_adds_and_confirms_posts() {
    let actual = run(json!({
        "peers": peers(),
        "states": [[NEWS, 30, 10], [QUIET, 30, 10]],
        "messages": [
            post(NEWS, 6, Some(1)),
            post(NEWS, 7, Some(1)),
            post(QUIET, 6, Some(1)),
            post(QUIET, 7, Some(1)),
        ],
        "replies": {
            (HISTORY): [
                slice_answer(&[message(6).bytes(NEWS), message(8).bytes(NEWS)]),
                answer(&[message(7).bytes(QUIET)]),
            ],
            (CONFIRM): [
                not_modified(),
                slice_answer(&[gone(QUIET, 6)]),
            ],
        },
        "methods": METHODS,
        "steps": [
            awaiting(
                awaiting(
                    awaiting(view(1, NEWS), "await", json!({(CONFIRM): 1})),
                    "awaitRows", json!([[NEWS, 6, 1], [NEWS, 8, 0]]),
                ),
                "quiet", json!(0.3),
            ),
            awaiting(view(2, QUIET), "awaitGone", json!([[QUIET, 6]])),
        ],
        "watch": [NEWS, QUIET],
    }));
    assert_eq!(
        actual["peers"],
        json!([
            [{"id": 6, "text": "local 6", "pts": 1, "version": 1},
                stored(7, 1),
                {"id": 8, "text": "m8", "thread": 1}],
            [{"id": 7, "text": "local 7", "pts": 1, "version": 1}],
        ])
    );
}

#[test]
fn a_dropped_view_forgets_its_batches_and_asks_again() {
    let actual = run(json!({
        "peers": peers(),
        "states": [[NEWS, 30, 10]],
        "messages": [post(NEWS, 6, Some(1))],
        "replies": {(HISTORY): ["CHANNEL_PRIVATE", "CHANNEL_PRIVATE", "CHANNEL_PRIVATE", not_modified()]},
        "methods": METHODS,
        "steps": [
            awaiting(awaiting(view(1, NEWS), "await", json!({(HISTORY): 1})), "quiet", json!(0.2)),
            {"drop": 1},
            awaiting(awaiting(view(1, NEWS), "await", json!({(HISTORY): 2})), "quiet", json!(0.2)),
            {"view": {"view": 1, "peer": NEWS, "custom": true}},
            awaiting(awaiting(view(1, NEWS), "await", json!({(HISTORY): 3})), "quiet", json!(0.2)),
            {"view": {"view": 1, "peer": NEWS, "tag": 1 << 6}},
            awaiting(view(1, NEWS), "awaitPts", json!([[NEWS, 6, 30]])),
        ],
    }));
    let sent: Vec<_> = actual["steps"]
        .as_array()
        .unwrap()
        .iter()
        .map(|step| step["requests"].clone())
        .collect();
    let request = json!({(HISTORY): [history(NEWS, &[6], plain_hash(&[6]))]});
    assert_eq!(
        sent,
        vec![
            request.clone(),
            json!({}),
            request.clone(),
            json!({}),
            request.clone(),
            json!({}),
            request,
        ]
    );
}

#[test]
fn a_thread_view_validates_with_replies_and_never_asks_the_same_posts_again() {
    let inside = |id| with(post(NEWS, id, Some(1)), json!({"thread": 5}));
    let tagged = |id| with(post(QUIET, id, Some(1)), json!({"thread": 5, "tags": URL}));
    let thread = |id: i32, chat: i64| json!({"view": {"view": id, "peer": chat, "thread": 5}});
    let tag_thread = json!({"view": {"view": 2, "peer": QUIET, "thread": 5, "tag": URL}});
    let actual = run(json!({
        "peers": peers(),
        "states": [[NEWS, 30, 10], [QUIET, 30, 10]],
        "messages": [inside(6), inside(7), post(NEWS, 8, Some(1)), tagged(9)],
        "replies": {
            (REPLIES): [channel_answer(20, NEWS, &[message(7)])],
            (CONFIRM): [answer(&[gone(NEWS, 6)])],
            (SEARCH): [not_modified()],
        },
        "methods": [REPLIES, SEARCH, CONFIRM],
        "steps": [
            awaiting(thread(1, NEWS), "awaitGone", json!([[NEWS, 6]])),
            awaiting(thread(1, NEWS), "quiet", json!(1.2)),
            awaiting(
                awaiting(tag_thread, "await", json!({(SEARCH): 1})),
                "quiet", json!(0.3),
            ),
        ],
        "watch": [NEWS, QUIET],
    }));
    let replies = [
        words(&[0x22ddd30c]),
        input(NEWS),
        ints(&[5, 7, 0, -1, 2, 8, 5]),
        plain_hash(&[6, 7]).to_le_bytes().to_vec(),
    ]
    .concat();
    let searched = [
        words(&[0x29ee847a, 2]),
        input(QUIET),
        words(&[0, 5, PHOTO_FILTER, 0, 0]),
        ints(&[10, 0, 1, 10, 8]),
        plain_hash(&[9]).to_le_bytes().to_vec(),
    ]
    .concat();
    let sent: Vec<_> = actual["steps"]
        .as_array()
        .unwrap()
        .iter()
        .map(|step| step["requests"].clone())
        .collect();
    assert_eq!(
        sent,
        vec![
            json!({(REPLIES): [replies], (CONFIRM): [confirm(NEWS, &[6])]}),
            json!({}),
            json!({(SEARCH): [searched]}),
        ]
    );
    assert_eq!(
        actual["peers"][0],
        json!([
            {"id": 7, "text": "local 7", "pts": 20, "thread": 5, "version": 1},
            stored(8, 1),
        ])
    );
}

#[test]
fn scheduled_messages_are_hashed_replaced_and_checked_at_most_once_a_minute() {
    let entry = |id: i32, date: i32, extra: Value| {
        with(
            json!({"peer": SELF, "id": id, "date": date, "space": "scheduled"}),
            extra,
        )
    };
    let scheduled = |id: i32| json!({"view": {"view": id, "peer": SELF, "space": "scheduled"}});
    let actual = run(json!({
        "peers": [{"id": SELF, "kind": "user"}],
        "messages": [
            entry(1, 900, json!({"edited": 950})),
            entry(2, 800, json!({})),
            entry(3, 700, json!({})),
        ],
        "replies": {(SCHEDULED): [answer(&[
            own_message(1, 900, Some(950), None),
            own_message(2, 800, Some(999), None),
            own_message(4, 600, None, None),
        ])]},
        "methods": [SCHEDULED],
        "steps": [
            awaiting(scheduled(1), "awaitGone", json!([[SELF, 3, "scheduled"]])),
            scheduled(1),
            scheduled(2),
        ],
        "watch": [SELF],
    }));
    let request = scheduled_request(scheduled_hash(&[(1, 950, 900), (2, 0, 800), (3, 0, 700)]));
    assert_eq!(
        actual["steps"]
            .as_array()
            .unwrap()
            .iter()
            .map(|step| step["requests"].clone())
            .collect::<Vec<_>>(),
        vec![json!({(SCHEDULED): [request]}), json!({}), json!({})]
    );
    assert_eq!(
        actual["peers"],
        json!([[
            {"id": 1, "text": "local 1", "edited": 950, "space": "scheduled", "version": 1},
            {"id": 2, "text": "m2", "edited": 999, "space": "scheduled", "version": 1},
            {"id": 4, "text": "m4", "space": "scheduled"},
        ]])
    );
}

#[test]
fn quick_reply_messages_are_checked_per_shortcut_and_left_alone_when_unmodified() {
    let entry = |id: i32, shortcut: i64| json!({"peer": SELF, "id": id, "date": 500 + id, "space": "quick", "thread": shortcut});
    let quick = |id: i32, thread: Value| json!({"view": {"view": id, "peer": SELF, "space": "quick", "thread": thread}});
    let actual = run(json!({
        "peers": [{"id": SELF, "kind": "user"}],
        "messages": [entry(1, 7), entry(2, 7)],
        "replies": {(QUICK): [not_modified()]},
        "methods": [QUICK],
        "steps": [
            quick(3, json!(null)),
            awaiting(
                awaiting(
                    awaiting(quick(1, json!(7)), "await", json!({(QUICK): 1})),
                    "awaitRows", json!([[SELF, 1, 1, "quick"], [SELF, 2, 1, "quick"]]),
                ),
                "quiet", json!(0.3),
            ),
            quick(1, json!(7)),
            quick(2, json!(7)),
        ],
        "watch": [SELF],
    }));
    let request = quick_request(7, scheduled_hash(&[(2, 0, 502), (1, 0, 501)]));
    assert_eq!(
        actual["steps"]
            .as_array()
            .unwrap()
            .iter()
            .map(|step| step["requests"].clone())
            .collect::<Vec<_>>(),
        vec![json!({}), json!({(QUICK): [request]}), json!({}), json!({})]
    );
    let kept = |id: i32| json!({"id": id, "text": format!("local {id}"), "thread": 7, "space": "quick", "version": 1});
    assert_eq!(actual["peers"], json!([[kept(1), kept(2)]]));
}

#[test]
fn a_view_that_only_holds_its_anchor_while_loading_is_not_validated() {
    let actual = run(json!({
        "peers": peers(),
        "states": [[NEWS, 30, 10]],
        "messages": [post(NEWS, 6, Some(1))],
        "methods": METHODS,
        "steps": [{"view": {"view": 1, "peer": NEWS, "loading": 6}, "quiet": 0.3}],
    }));
    assert_eq!(actual["steps"][0], json!({"entries": [6], "requests": {}}));
}
