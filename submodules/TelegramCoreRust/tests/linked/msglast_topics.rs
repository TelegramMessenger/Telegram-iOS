use serde_json::{json, Value};

type Bytes = Vec<u8>;

const SELF: i64 = 1000;
const ANN: i64 = 10;
const BOB: i64 = 20;
const FORUM_BOT: i64 = 30;
const UNKNOWN: i64 = 99;
const GROUP: i64 = 4_294_967_300;
const FORUM: i64 = 8_589_934_597;
const BROADCAST: i64 = 8_589_934_598;
const PLAIN: i64 = 8_589_934_599;
const MONOFORUM: i64 = 8_589_934_600;
const HASHLESS: i64 = 8_589_934_601;
const SECRET: i64 = 12_884_901_895;
const TOGGLE: &str = "messages.toggleTodoCompleted";
const APPEND: &str = "messages.appendTodoList";
const TOPICS: &str = "messages.getForumTopics";
const MENTIONS: &str = "messages.getUnreadMentions";
const REACTIONS: &str = "messages.getUnreadReactions";
const VOTES: &str = "messages.getUnreadPollVotes";

fn words(values: &[u32]) -> Bytes {
    values.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}

fn string(value: &str) -> Bytes {
    let mut out = vec![value.len() as u8];
    out.extend_from_slice(value.as_bytes());
    out.resize((out.len() + 3) & !3, 0);
    out
}

fn vector(items: &[Bytes]) -> Bytes {
    [words(&[0x1cb5c415, items.len() as u32]), items.concat()].concat()
}

fn ints(values: &[u32]) -> Bytes {
    vector(&values.iter().map(|x| words(&[*x])).collect::<Vec<_>>())
}

fn peer_user(id: i64) -> Bytes {
    [words(&[0xdde8a54c]), long(id), long(id + 1000)].concat()
}

fn peer_channel(id: i64) -> Bytes {
    [words(&[0x27bcbbfc]), long(id), long(id + 2000)].concat()
}

fn no_updates() -> Bytes {
    [
        words(&[0x74ae4240]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
        words(&[1, 0]),
    ]
    .concat()
}

fn peer(id: i64, kind: &str) -> Value {
    json!({"id": id, "kind": kind})
}

fn run(input: Value) -> Value {
    super::require_linked_backend();
    let mut input = input;
    input["peers"] = json!([
        peer(SELF, "user"),
        peer(ANN, "user"),
        peer(BOB, "user"),
        peer(FORUM_BOT, "forumBot"),
        peer(GROUP, "group"),
        peer(FORUM, "forum"),
        peer(BROADCAST, "broadcast"),
        peer(PLAIN, "plain"),
        peer(MONOFORUM, "monoforum"),
        peer(HASHLESS, "hashless"),
        peer(SECRET, "secret"),
    ]);
    input["methods"] = json!([TOGGLE, APPEND, TOPICS, MENTIONS, REACTIONS, VOTES]);
    crate::common::batch("linked-msglast_topics", &[input]).remove(0)
}

fn todo_state(items: Value, completions: Value) -> Value {
    json!(["t", 100, [[2, "list", items, completions]]])
}

fn base_items() -> Value {
    json!([[1, "one", 0], [2, "two", 0]])
}

#[test]
fn completing_tasks_updates_the_message_at_once_on_behalf_of_the_chat_identity() {
    let todo = |peer_id: i64, message: i32, completed: &[i32], incompleted: &[i32]| json!({"do": "todo", "message": [peer_id, message], "completed": completed, "incompleted": incompleted});
    let observed = run(json!({
        "sendAs": [FORUM, BOB],
        "todos": [
            {"id": [ANN, 1]},
            {"id": [FORUM, 2]},
            {"id": [ANN, 3], "dice": true},
            {"id": [UNKNOWN, 4]},
            {"id": [ANN, 5]},
        ],
        "replies": {TOGGLE: [no_updates(), no_updates(), no_updates(), no_updates(), no_updates(), "TODO_NOT_MODIFIED", no_updates()]},
        "actions": [
            todo(ANN, 1, &[1], &[]),
            todo(ANN, 1, &[2], &[1]),
            todo(ANN, 1, &[], &[2]),
            todo(FORUM, 2, &[1], &[]),
            todo(ANN, 3, &[1], &[]),
            todo(UNKNOWN, 4, &[1], &[]),
            todo(ANN, 5, &[1], &[2]),
            todo(ANN, 77, &[9], &[]),
        ],
    }));
    let old = json!([2, 50, ANN]);
    let done = |events: Value, state: Value| json!([events, state]);
    assert_eq!(
        observed["trace"],
        json!([
            done(
                json!(["completed"]),
                todo_state(base_items(), json!([old, [1, "now", SELF]]))
            ),
            done(
                json!(["completed"]),
                todo_state(base_items(), json!([old, [2, "now", SELF]]))
            ),
            done(json!(["completed"]), todo_state(base_items(), json!([]))),
            done(
                json!(["completed"]),
                todo_state(base_items(), json!([old, [1, "now", BOB]]))
            ),
            done(json!(["completed"]), json!(["t", 100, []])),
            done(json!(["completed"]), todo_state(base_items(), json!([old]))),
            done(
                json!([["error", "generic"]]),
                todo_state(base_items(), json!([[1, "now", SELF]]))
            ),
            done(json!(["completed"]), json!(null)),
        ])
    );
    let call = |input_peer: Bytes, message: u32, completed: &[u32], incompleted: &[u32]| {
        [
            words(&[0xd3e03124]),
            input_peer,
            words(&[message]),
            ints(completed),
            ints(incompleted),
        ]
        .concat()
    };
    assert_eq!(
        observed["requests"][TOGGLE],
        json!([
            call(peer_user(ANN), 1, &[1], &[]),
            call(peer_user(ANN), 1, &[2], &[1]),
            call(peer_user(ANN), 1, &[], &[2]),
            call(peer_channel(5), 2, &[1], &[]),
            call(peer_user(ANN), 3, &[1], &[]),
            call(peer_user(ANN), 5, &[1], &[2]),
            call(peer_user(ANN), 77, &[9], &[]),
        ])
    );
}

#[test]
fn appended_tasks_are_stored_before_the_server_accepts_them() {
    let append = |peer_id: i64, message: i32, items: Value| json!({"do": "append", "message": [peer_id, message], "items": items});
    let observed = run(json!({
        "todos": [
            {"id": [ANN, 1]},
            {"id": [ANN, 3], "dice": true},
            {"id": [UNKNOWN, 4]},
        ],
        "replies": {APPEND: [no_updates(), "TODO_ITEMS_TOO_MUCH", no_updates()]},
        "actions": [
            append(ANN, 1, json!([[3, "three", true]])),
            append(ANN, 1, json!([[4, "four", false], [5, "five", false]])),
            append(ANN, 3, json!([[6, "six", false]])),
            append(UNKNOWN, 4, json!([[7, "seven", false]])),
        ],
    }));
    let old = json!([[2, 50, ANN]]);
    let three = json!([[1, "one", 0], [2, "two", 0], [3, "three", 1]]);
    let five = json!([
        [1, "one", 0],
        [2, "two", 0],
        [3, "three", 1],
        [4, "four", 0],
        [5, "five", 0]
    ]);
    assert_eq!(
        observed["trace"],
        json!([
            [["completed"], todo_state(three, old.clone())],
            [[["error", "generic"]], todo_state(five, old.clone())],
            [["completed"], ["t", 100, []]],
            [["completed"], todo_state(base_items(), old)],
        ])
    );
    let item = |id: u32, text: &str, entities: &[Bytes]| {
        [
            words(&[0xcba9a52f, id, 0x751f3146]),
            string(text),
            vector(entities),
        ]
        .concat()
    };
    let call = |message: u32, items: &[Bytes]| {
        [
            words(&[0x21a61057]),
            peer_user(ANN),
            words(&[message]),
            vector(items),
        ]
        .concat()
    };
    assert_eq!(
        observed["requests"][APPEND],
        json!([
            call(1, &[item(3, "three", &[words(&[0xbd610bc9, 0, 1])])]),
            call(1, &[item(4, "four", &[]), item(5, "five", &[])]),
            call(3, &[item(6, "six", &[])]),
        ])
    );
}

struct Topic {
    flags: u32,
    id: u32,
    date: u32,
    title: &'static str,
    color: u32,
    icon: Option<i64>,
    top: u32,
}

fn forum_topic(topic: Topic) -> Bytes {
    let flags = topic.flags | u32::from(topic.icon.is_some());
    [
        words(&[0xfcdad815, flags, topic.id, topic.date, 0xa2a5371e]),
        long(5),
        string(topic.title),
        words(&[topic.color]),
        topic.icon.map(long).unwrap_or_default(),
        words(&[topic.top, 0, 0, 0, 0, 0, 0, 0x59511722]),
        long(ANN),
        words(&[0x99622c0c, 0]),
    ]
    .concat()
}

fn channel_message(id: u32, date: u32) -> Bytes {
    [
        words(&[0xf901a47e, 0, 0, id, 0xa2a5371e]),
        long(5),
        words(&[date]),
        string("m"),
    ]
    .concat()
}

fn forum_page(
    flags: u32,
    icons: Option<&[i64]>,
    count: u32,
    topics: &[Bytes],
    messages: &[Bytes],
) -> Bytes {
    let icons = icons
        .map(|x| vector(&x.iter().map(|v| long(*v)).collect::<Vec<_>>()))
        .unwrap_or_default();
    [
        words(&[0xa9ce6e95, flags]),
        icons,
        words(&[count]),
        vector(topics),
        vector(messages),
        vector(&[]),
        vector(&[]),
        words(&[3]),
    ]
    .concat()
}

fn pages_topics() -> Vec<Bytes> {
    vec![
        forum_topic(Topic {
            flags: 1 << 2,
            id: 3,
            date: 100,
            title: "Alpha",
            color: 7,
            icon: Some(555),
            top: 30,
        }),
        words(&[0x023f109b, 4]),
        forum_topic(Topic {
            flags: 0,
            id: 9,
            date: 200,
            title: "Beta",
            color: 8,
            icon: None,
            top: 40,
        }),
    ]
}

#[test]
fn forum_pages_request_the_filters_and_derive_the_next_offset() {
    let forum = |query: Value, icon: Value, closed: Value, offset: Value, limit: i32| json!({"do": "forum", "peer": FORUM, "query": query, "icon": icon, "closed": closed, "offset": offset, "limit": limit});
    let messages = || {
        vec![
            channel_message(40, 500),
            channel_message(30, 900),
            words(&[0x90a6ca84, 0, 40]),
        ]
    };
    let observed = run(json!({
        "replies": {TOPICS: [
            forum_page(1 << 1, Some(&[11, 12]), 17, &pages_topics(), &messages()),
            forum_page(0, None, 2, &pages_topics(), &messages()),
            forum_page(1, None, 2, &pages_topics(), &messages()),
            forum_page(0, None, 2, &pages_topics(), &[channel_message(40, 100)]),
            forum_page(0, None, 0, &[], &[]),
            "BOT_FORUM_FILTER_NOT_SUPPORTED",
            "CHANNEL_PRIVATE",
        ]},
        "actions": [
            forum(json!(null), json!(null), json!(null), json!(null), 20),
            forum(json!("be"), json!(555), json!(true), json!([500, 40, 9]), 2),
            forum(json!(null), json!(null), json!(false), json!([500, 40, 9]), 3),
            forum(json!(null), json!(null), json!(null), json!(null), 4),
            forum(json!(null), json!(null), json!(null), json!(null), 5),
            forum(json!(null), json!(null), json!(null), json!(null), 6),
            forum(json!(null), json!(null), json!(null), json!(null), 7),
        ],
    }));
    let topics = json!([
        [3, "Alpha", 555, 7, 100, FORUM, 30, true],
        [9, "Beta", null, 8, 200, FORUM, 40, false],
    ]);
    let page = |total: i32, icons: Value, by_creation: bool, next: Value| {
        json!([[topics, total, icons, by_creation, next, true], "completed"])
    };
    assert_eq!(
        observed["trace"],
        json!([
            page(17, json!([11, 12]), false, json!([500, 40, 9])),
            page(2, json!(null), false, json!(null)),
            page(2, json!(null), true, json!([200, 40, 9])),
            page(2, json!(null), false, json!([200, 40, 9])),
            [[[], 0, null, false, null, true], "completed"],
            [["error", "botForumFilterNotSupported"]],
            [["error", "generic"]],
        ])
    );
    let call = |flags: u32, filters: Bytes, offset: [u32; 3], limit: u32| {
        [
            words(&[0xc68c219a, flags]),
            peer_channel(5),
            filters,
            words(&offset),
            words(&[limit]),
        ]
        .concat()
    };
    let all = [string("be"), long(555), words(&[0x997275b5])].concat();
    let plain = |limit: u32| call(0, vec![], [0, 0, 0], limit);
    assert_eq!(
        observed["requests"][TOPICS],
        json!([
            plain(20),
            call(7, all, [500, 40, 9], 2),
            call(4, words(&[0xbc799737]), [500, 40, 9], 3),
            plain(4),
            plain(5),
            plain(6),
            plain(7),
        ])
    );
}

#[test]
fn forum_pages_are_refused_for_chats_that_cannot_have_topics() {
    let forum = |peer_id: i64| json!({"do": "forum", "peer": peer_id, "query": null, "icon": null, "closed": null, "offset": null, "limit": 1});
    let observed = run(json!({
        "replies": {},
        "actions": [
            forum(UNKNOWN),
            forum(ANN),
            forum(FORUM_BOT),
            forum(GROUP),
            forum(BROADCAST),
            forum(PLAIN),
            forum(MONOFORUM),
            forum(HASHLESS),
        ],
    }));
    let invalid = || json!([["error", "invalidPeer"]]);
    assert_eq!(
        observed["trace"],
        json!([
            invalid(),
            invalid(),
            [["error", "botForumFilterNotSupported"]],
            invalid(),
            invalid(),
            invalid(),
            invalid(),
            invalid(),
        ])
    );
    assert_eq!(observed["requests"][TOPICS], json!([]));
}

fn unread(peer_id: i64, message: u32) -> Bytes {
    let flags = (1 << 4) | (1 << 5) | (1 << 8);
    let message = [
        words(&[0xf901a47e, flags, 0, message, 0x59511722]),
        long(peer_id),
        words(&[0x59511722]),
        long(peer_id),
        words(&[50]),
        string("hey"),
    ]
    .concat();
    page_of(&[message])
}

fn page_of(messages: &[Bytes]) -> Bytes {
    [
        words(&[0x1d73e7ea]),
        vector(messages),
        vector(&[]),
        vector(&[]),
        vector(&[]),
    ]
    .concat()
}

fn key(peer_id: i64, thread: Option<i64>, kind: &str) -> Value {
    json!([peer_id, thread, kind])
}

#[test]
fn the_next_unseen_message_is_taken_from_the_counter_or_found_by_one_fill() {
    let next = |key: Value| json!({"do": "next", "key": key});
    let counts =
        |peer_id: i64, thread: Value| json!({"do": "counts", "peer": peer_id, "thread": thread});
    let reset = |key: Value, upper: i32, count: i32| json!({"key": key, "reset": [upper, count]});
    let filled = |key: Value, count: i32, range: [i32; 2], members: &[i32]| json!({"key": key, "reset": [10, count], "fill": [range, members, count]});
    let observed = run(json!({
        "counters": [
            reset(key(ANN, None, "mention"), 10, 2),
            reset(key(ANN, None, "reaction"), 10, 1),
            reset(key(ANN, None, "pollVote"), 10, 3),
            reset(key(BOB, None, "reaction"), 10, 0),
            reset(key(BOB, None, "pollVote"), 0, 3),
            filled(key(GROUP, None, "mention"), 4, [1, 5], &[3]),
            filled(key(FORUM, Some(77), "reaction"), 1, [1, 10], &[8]),
            reset(key(PLAIN, Some(77), "mention"), 10, 2),
            reset(key(SECRET, None, "mention"), 10, 2),
        ],
        "replies": {
            MENTIONS: [unread(ANN, 5)],
            REACTIONS: [page_of(&[])],
            VOTES: ["PEER_ID_INVALID"],
        },
        "actions": [
            next(key(ANN, None, "mention")),
            next(key(ANN, None, "mention")),
            next(key(ANN, None, "pollVote")),
            counts(ANN, json!(null)),
            next(key(ANN, None, "reaction")),
            next(key(BOB, None, "mention")),
            next(key(BOB, None, "reaction")),
            next(key(BOB, None, "pollVote")),
            next(key(GROUP, None, "mention")),
            next(key(FORUM, Some(77), "reaction")),
            next(key(PLAIN, Some(77), "mention")),
            next(key(SECRET, None, "mention")),
            counts(ANN, json!(null)),
            counts(GROUP, json!(null)),
            counts(FORUM, json!(77)),
            counts(PLAIN, json!(77)),
            counts(SECRET, json!(null)),
        ],
    }));
    let nothing = || json!([null, "completed"]);
    assert_eq!(
        observed["trace"],
        json!([
            ["loading", [ANN, 5], "completed"],
            [[ANN, 5], "completed"],
            ["loading", "loading", "completed"],
            [1, 1, 3],
            ["loading", null, "completed"],
            nothing(),
            nothing(),
            nothing(),
            [[GROUP, 3], "completed"],
            [[FORUM, 8], "completed"],
            nothing(),
            nothing(),
            [1, 0, 0],
            [4, 0, 0],
            [0, 1, 0],
            [0, 0, 0],
            [0, 0, 0],
        ])
    );
    let page = |head: &[u32]| {
        [
            words(head),
            peer_user(ANN),
            words(&[1, -100_i32 as u32, 100, 11, 0]),
        ]
        .concat()
    };
    assert_eq!(
        observed["requests"][MENTIONS],
        json!([page(&[0xf107e790, 0])])
    );
    assert_eq!(
        observed["requests"][REACTIONS],
        json!([page(&[0xbd7f90ac, 0])])
    );
    assert_eq!(observed["requests"][VOTES], json!([page(&[0x43286cf2, 0])]));
}

#[test]
fn the_lean_core_fills_the_lowest_hole_through_its_counter_machine() {
    let observed = run(json!({
        "counters": [{"key": key(ANN, None, "mention"), "reset": [10, 1]}],
        "replies": {MENTIONS: [unread(ANN, 6)]},
        "actions": [{"do": "nextCore", "key": key(ANN, None, "mention")}],
    }));
    assert_eq!(
        observed["trace"],
        json!([["loading", [ANN, 6], "completed"]])
    );
    assert_eq!(observed["requests"][MENTIONS].as_array().unwrap().len(), 1);
}

#[test]
fn unseen_counts_are_published_only_when_one_of_them_changes() {
    let mention = |count: i32| json!([key(ANN, None, "mention"), 10, count]);
    let observed = run(json!({
        "replies": {},
        "actions": [{"do": "watch", "peer": ANN, "resets": [
            mention(2),
            mention(2),
            [key(ANN, None, "reaction"), 20, 5],
            [key(ANN, None, "pollVote"), 10, 1],
            mention(0),
        ]}],
    }));
    assert_eq!(
        observed["trace"],
        json!([[[0, 0, 0], [2, 0, 0], [2, 5, 0], [2, 5, 1], [0, 5, 1]]])
    );
}
