use serde_json::{json, Value};

type Bytes = Vec<u8>;

const HISTORY: &str = "messages.getHistory";
const SELF: i64 = 1000;
const FRIEND: i64 = 41;
const GROUP: i64 = (1 << 32) | 72;
const NEWS: i64 = (2 << 32) | 63;
const FORUM: i64 = (2 << 32) | 64;
const DIRECT: i64 = (2 << 32) | 65;
const COMMUNITY: i64 = (2 << 32) | 66;
const HIDDEN: i64 = 55;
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

fn vector(entries: &[Bytes]) -> Bytes {
    let mut bytes = words(&[0x1cb5c415, u32::try_from(entries.len()).unwrap()]);
    bytes.extend(entries.iter().flatten().copied());
    bytes
}

fn input(peer: i64) -> Bytes {
    let raw = peer & 0xffff_ffff;
    match peer >> 32 {
        0 => [words(&[0xdde8a54c]), long(raw), long(raw + 1000)].concat(),
        1 => [words(&[0x35a95cb9]), long(raw)].concat(),
        _ => [words(&[0x27bcbbfc]), long(raw), long(raw + 2000)].concat(),
    }
}

fn run(input: Value) -> Value {
    super::require_linked_backend();
    crate::common::batch("linked-history_fill_refs", &[input])
        .pop()
        .unwrap()
}

fn peers() -> Value {
    json!([
        {"id": SELF, "kind": "user"},
        {"id": FRIEND, "kind": "user"},
        {"id": 42, "kind": "user"},
        {"id": HIDDEN, "kind": "user", "hash": false},
        {"id": GROUP, "kind": "group"},
        {"id": NEWS, "kind": "channel"},
        {"id": FORUM, "kind": "forum"},
        {"id": DIRECT, "kind": "monoforum"},
        {"id": COMMUNITY, "kind": "community"},

    ])
}

fn up(from: i32, to: i32) -> Value {
    json!(["range", from, to])
}

fn fill(peer: i64, direction: Value) -> Value {
    json!({"peer": peer, "direction": direction, "count": 20})
}

fn with(mut fill: Value, key: &str, value: Value) -> Value {
    fill[key] = value;
    fill
}

impl Message {
    fn bytes(&self, chat: i64) -> Bytes {
        let mut flags = 0;
        let mut entities = vec![];
        if self.link {
            entities.push([words(&[0x6ed02538]), ints(&[0, 1])].concat());
        }
        if let Some(file) = self.emoji {
            entities.push([words(&[0xc8cf05f8]), ints(&[0, 1]), long(file)].concat());
        }
        flags |= u32::from(self.reply.is_some()) << 3;
        flags |= u32::from(self.media.is_some()) << 9;
        flags |= u32::from(!entities.is_empty()) << 7;
        flags |= u32::from(self.tagged) << 20;
        let flags2 = u32::from(self.rich.is_some()) << 13;
        let mut bytes = [
            words(&[0xf901a47e, flags, flags2]),
            ints(&[self.id]),
            peer(chat),
        ]
        .concat();
        if let Some(reply) = &self.reply {
            bytes.extend(reply);
        }
        bytes.extend(ints(&[100 + self.id]));
        bytes.extend(text(&format!("m{}", self.id)));
        if let Some(media) = &self.media {
            bytes.extend(media);
        }
        if !entities.is_empty() {
            bytes.extend(vector(&entities));
        }
        if self.tagged {
            let count = [
                words(&[0xa3d1cb80, 1, 0, 0x1b2286b8]),
                text("👍"),
                words(&[1]),
            ]
            .concat();
            bytes.extend(words(&[0x0a339f0b, 1 << 3]));
            bytes.extend(vector(&[count]));
        }
        if let Some(file) = self.rich {
            let paragraph = [words(&[0x467a0766, 0xa26156c0]), long(file), text("x")].concat();
            bytes.extend(words(&[0xbaf39d8b, 0]));
            bytes.extend(vector(&[paragraph]));
            bytes.extend(vector(&[]));
            bytes.extend(vector(&[]));
        }
        bytes
    }
}

const MESSAGES: &str = "messages.getMessages";
const TOPICS: &str = "messages.getForumTopicsByID";

fn text(value: &str) -> Bytes {
    let mut bytes = vec![u8::try_from(value.len()).unwrap()];
    bytes.extend_from_slice(value.as_bytes());
    bytes.resize(bytes.len().next_multiple_of(4), 0);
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

#[derive(Default)]
struct Message {
    id: i32,
    reply: Option<Bytes>,
    media: Option<Bytes>,
    link: bool,
    emoji: Option<i64>,
    tagged: bool,
    rich: Option<i64>,
}

fn message(id: i32) -> Message {
    Message {
        id,
        ..Message::default()
    }
}

fn in_topic(topic: i32) -> Bytes {
    [words(&[0xddb5ab75, 1 << 3 | 1 << 4]), ints(&[topic])].concat()
}

fn texts(chat: i64, messages: &[Message]) -> Vec<Bytes> {
    messages.iter().map(|m| m.bytes(chat)).collect()
}

fn page(chat: i64, messages: &[Message]) -> Bytes {
    [
        words(&[0x1d73e7ea]),
        vector(&texts(chat, messages)),
        vector(&[]),
        vector(&[]),
        vector(&[]),
    ]
    .concat()
}

fn slice(chat: i64, count: i32, offset: Option<i32>, inexact: bool, messages: &[Message]) -> Bytes {
    let flags = u32::from(inexact) << 1 | u32::from(offset.is_some()) << 2;
    let mut bytes = [words(&[0x5f206716, flags]), ints(&[count])].concat();
    if let Some(offset) = offset {
        bytes.extend(ints(&[offset]));
    }
    bytes.extend(vector(&texts(chat, messages)));
    bytes.extend([vector(&[]), vector(&[]), vector(&[])].concat());
    bytes
}

fn channel_page(chat: i64, pts: i32, topics: &[Bytes], messages: &[Message]) -> Bytes {
    [
        words(&[0xc776ba4e, 0]),
        ints(&[pts, 50]),
        vector(&texts(chat, messages)),
        vector(topics),
        vector(&[]),
        vector(&[]),
    ]
    .concat()
}

fn topic(chat: i64, id: i32, title: &str) -> Bytes {
    [
        words(&[0xfcdad815, 0]),
        ints(&[id, 100]),
        peer(chat),
        text(title),
        words(&[5]),
        ints(&[id, 0, 0, 0, 0, 0, 0]),
        peer(FRIEND),
        words(&[0x99622c0c, 0]),
    ]
    .concat()
}

fn result(removed: Value, strict: Value, chat: Value, thread: Value, ids: Value) -> Value {
    json!({"removed": removed, "strict": strict, "peer": chat, "thread": thread, "ids": ids})
}

fn local(chat: i64, id: i32) -> Value {
    json!({"peer": chat, "id": id, "date": 100 + id})
}

fn row(id: i32) -> Value {
    json!({"id": id, "text": format!("m{id}")})
}

fn during(method: &str, reply: Bytes, operations: Value) -> Value {
    json!({"method": method, "reply": reply, "during": operations})
}

fn closed(removed: Value, strict: Value, chat: i64, thread: Value, ids: &[i32]) -> Value {
    let ids: Vec<_> = ids.iter().map(|id| json!([chat, id])).collect();
    result(removed, strict, json!(chat), thread, json!(ids))
}

const CHANNEL_MESSAGES: &str = "channels.getMessages";
const STORIES: &str = "stories.getStoriesByID";
const EMOJI: &str = "messages.getCustomEmojiDocuments";

fn reply_to(id: i32) -> Bytes {
    [words(&[0xddb5ab75, 1 << 4]), ints(&[id])].concat()
}

const FILE: i64 = 9001;

fn no_stories() -> Bytes {
    [
        words(&[0x63c3dd0a, 0, 0]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
    ]
    .concat()
}

fn emoji_files() -> Bytes {
    let attribute = [words(&[0xfd149899, 0]), text("x"), words(&[0xffb62b95])].concat();
    let document = [
        words(&[0x8fd4c4d8, 0]),
        long(FILE),
        long(1),
        words(&[0, 100]),
        text("image/webp"),
        long(10),
        words(&[2]),
        vector(&[attribute]),
    ]
    .concat();
    vector(&[document])
}

fn emoji_request() -> Bytes {
    [words(&[0xd9ab0f54]), vector(&[long(FILE)])].concat()
}

fn story_request(chat: i64, ids: &[i32]) -> Bytes {
    let ids: Vec<_> = ids.iter().map(|id| ints(&[*id])).collect();
    [words(&[0x5774ca74]), input(chat), vector(&ids)].concat()
}

fn channel_by_reply(chat: i64, id: i32) -> Bytes {
    let raw = chat & 0xffff_ffff;
    [
        words(&[0xad8c9a23, 0xf35aec28]),
        long(raw),
        long(raw + 2000),
        vector(&[[words(&[0xbad88395]), ints(&[id])].concat()]),
    ]
    .concat()
}

fn by_reply(id: i32) -> Bytes {
    [
        words(&[0x63c66506]),
        vector(&[[words(&[0xbad88395]), ints(&[id])].concat()]),
    ]
    .concat()
}

fn following(method: &str, reply: Bytes, operations: Value) -> Value {
    let mut hold = during(method, reply, operations);
    hold["followUp"] = json!(true);
    hold
}

#[test]
fn a_fill_stores_at_once_and_then_fetches_replies_stories_and_emoji_it_references() {
    let posts = || {
        vec![
            Message {
                reply: Some(reply_to(5)),
                emoji: Some(FILE),
                ..message(12)
            },
            Message {
                reply: Some([words(&[0x0e5af939]), peer(NEWS), ints(&[3])].concat()),
                ..message(13)
            },
            Message {
                media: Some([words(&[0x68cb6283, 0]), peer(NEWS), ints(&[4])].concat()),
                ..message(14)
            },
            Message {
                rich: Some(FILE),
                ..message(15)
            },
        ]
    };
    let again = Message {
        emoji: Some(FILE),
        ..message(40)
    };
    for writes in ["swift", "lean"] {
        let mut first = fill(NEWS, up(10, 30));
        first["hold"] = following(
            CHANNEL_MESSAGES,
            slice(NEWS, 1, None, false, &[message(5)]),
            json!([]),
        );
        first["loading"] = json!([[NEWS, 12], [NEWS, 13], [NEWS, 14], [NEWS, 15]]);
        first["await"] = json!({(STORIES): 2, (EMOJI): 1});
        first["awaitStored"] = json!([[NEWS, 5]]);
        let actual = run(json!({
            "writes": writes,
            "peers": peers(),
            "replies": {
                (HISTORY): [channel_page(NEWS, 3, &[], &posts()), channel_page(NEWS, 4, &[], std::slice::from_ref(&again))],
                (STORIES): [no_stories(), no_stories()],
                (EMOJI): [emoji_files()],
            },
            "fills": [first, fill(NEWS, up(35, 45))],
            "methods": [CHANNEL_MESSAGES, STORIES, EMOJI],
            "watch": [NEWS],
            "watchFiles": [FILE],
        }));
        let entry = &actual["fills"][0];
        assert_eq!(entry["heldResult"], json!(true), "{writes}");
        assert_eq!(entry["heldLoading"], json!([true, true, true, false]));
        assert_eq!(entry["loading"], json!([false, false, false, false]));
        assert_eq!(
            entry["result"],
            closed(
                json!([[10, 15]]),
                json!([[10, 15]]),
                NEWS,
                json!(5),
                &[12, 13, 14, 15]
            )
        );
        assert_eq!(
            entry["requests"],
            json!({
                (CHANNEL_MESSAGES): [channel_by_reply(NEWS, 12)],
                (STORIES): [story_request(NEWS, &[3]), story_request(NEWS, &[3, 4])],
                (EMOJI): [emoji_request()],
            }),
            "{writes}"
        );
        assert_eq!(actual["fills"][1]["requests"], json!({}), "{writes}");
        let redrawn = |id: i32, pts: i32| json!({"id": id, "text": format!("m{id}"), "thread": 1, "pts": pts, "version": 1});
        assert_eq!(
            actual["peers"],
            json!([{
                "rows": [{"id": 5, "text": "m5", "thread": 1},
                    {"id": 12, "text": "m12", "thread": 5, "pts": 3, "version": 1}, redrawn(13, 3), redrawn(14, 3), redrawn(15, 3),
                    {"id": 40, "text": "m40", "thread": 1, "pts": 4}],
                "holes": [[1, 9], [16, 34], [41, MAX - 1]], "anchor": null, "files": [true],
            }]),
            "{writes}"
        );
    }
}

#[test]
fn reply_targets_of_private_chats_are_fetched_by_reply_and_deleted_ones_stay_deleted() {
    let answer = |id| Message {
        reply: Some(reply_to(5)),
        ..message(id)
    };
    for writes in ["swift", "lean"] {
        let follow = |chat: i64, reply: Bytes, operations: Value| {
            let mut value = fill(chat, up(10, 30));
            value["hold"] = following(MESSAGES, reply, operations);
            value["loading"] = json!([[chat, 12]]);
            value
        };
        let mut kept = follow(
            FRIEND,
            channel_page(FRIEND, 1, &[], &[message(5)]),
            json!([]),
        );
        kept["awaitStored"] = json!([[FRIEND, 5]]);
        let deleted = follow(
            GROUP,
            page(GROUP, &[message(5)]),
            json!([{"delete": [GROUP, 5]}]),
        );
        let gone = follow(42, words(&[0x74535f21, 0]), json!([]));
        let mut refused = fill(NEWS, up(10, 30));
        refused["loading"] = json!([[NEWS, 12]]);
        refused["await"] = json!({(CHANNEL_MESSAGES): 1});
        let actual = run(json!({
            "writes": writes,
            "peers": peers(),
            "replies": {(HISTORY): [
                page(FRIEND, &[answer(12)]),
                page(GROUP, &[answer(12)]),
                page(42, &[answer(12)]),
                page(NEWS, &[answer(12)]),
            ], (CHANNEL_MESSAGES): ["CHANNEL_PRIVATE"]},
            "fills": [kept, deleted, gone, refused],
            "methods": [MESSAGES, CHANNEL_MESSAGES],
            "watch": [FRIEND, GROUP, 42, NEWS],
        }));
        let fills = actual["fills"].as_array().unwrap();
        let loading: Vec<_> = fills
            .iter()
            .map(|entry| (entry["heldLoading"].clone(), entry["loading"].clone()))
            .collect();
        assert_eq!(
            loading[..3],
            vec![(json!([true]), json!([false])); 3],
            "{writes}"
        );
        assert_eq!(fills[3]["loading"], json!([false]), "{writes}");
        let requests: Vec<_> = fills
            .iter()
            .map(|entry| entry["requests"].clone())
            .collect();
        assert_eq!(
            requests,
            vec![
                json!({(MESSAGES): [by_reply(12)]}),
                json!({(MESSAGES): [by_reply(12)]}),
                json!({(MESSAGES): [by_reply(12)]}),
                json!({(CHANNEL_MESSAGES): [channel_by_reply(NEWS, 12)]}),
            ],
            "{writes}"
        );
        let rows: Vec<_> = actual["peers"]
            .as_array()
            .unwrap()
            .iter()
            .map(|entry| entry["rows"].clone())
            .collect();
        assert_eq!(
            rows,
            vec![
                json!([row(5), {"id": 12, "text": "m12", "version": 1}]),
                json!([{"id": 12, "text": "m12", "version": 1}]),
                json!([{"id": 12, "text": "m12", "version": 1}]),
                json!([{"id": 12, "text": "m12", "thread": 5, "version": 1}]),
            ],
            "{writes}"
        );
    }
}

#[test]
fn follow_up_answers_older_than_the_deletion_record_are_fetched_again() {
    let mut value = fill(NEWS, up(10, 30));
    value["hold"] = following(
        CHANNEL_MESSAGES,
        page(NEWS, &[]),
        json!([{"maximum": -1.0}]),
    );
    value["route"] = json!({"method": CHANNEL_MESSAGES, "reply": page(NEWS, &[message(5)])});
    value["loading"] = json!([[NEWS, 12]]);
    value["await"] = json!({(CHANNEL_MESSAGES): 2});
    value["awaitStored"] = json!([[NEWS, 5]]);
    let post = Message {
        reply: Some(reply_to(5)),
        ..message(12)
    };
    let actual = run(json!({
        "peers": peers(),
        "replies": {(HISTORY): [channel_page(NEWS, 3, &[], &[post])]},
        "fills": [value],
        "methods": [CHANNEL_MESSAGES],
        "watch": [NEWS],
    }));
    let entry = &actual["fills"][0];
    assert_eq!(entry["heldLoading"], json!([true]));
    assert_eq!(entry["loading"], json!([false]));
    assert_eq!(
        entry["requests"],
        json!({(CHANNEL_MESSAGES): [channel_by_reply(NEWS, 12), channel_by_reply(NEWS, 12)]})
    );
    assert_eq!(
        actual["peers"][0]["rows"],
        json!([{"id": 5, "text": "m5", "thread": 1},
            {"id": 12, "text": "m12", "thread": 5, "pts": 3, "version": 1}])
    );
}

fn topics_answer(chat: i64, id: i32, title: &str) -> Bytes {
    let top = Message {
        reply: Some(in_topic(id)),
        ..message(id)
    };
    [
        words(&[0xa9ce6e95, 0, 1]),
        vector(&[topic(chat, id, title)]),
        vector(&[top.bytes(chat)]),
        vector(&[]),
        vector(&[]),
        words(&[1]),
    ]
    .concat()
}

#[test]
fn a_forum_fill_stores_at_once_only_when_every_topic_is_known() {
    let inside = |id, topic| Message {
        reply: Some(in_topic(topic)),
        ..message(id)
    };
    let resolved = fill(FORUM, up(10, 25));
    let stale = with(fill(FORUM, up(70, 80)), "stale", json!(true));
    let general = fill(FORUM, up(40, 45));
    let mut carried = fill(FORUM, up(26, 35));
    carried["await"] = json!({(CHANNEL_MESSAGES): 3});
    let actual = run(json!({
        "peers": peers(),
        "replies": {
            (HISTORY): [
                channel_page(FORUM, 2, &[], &[inside(20, 7)]),
                channel_page(FORUM, 3, &[], &[inside(75, 8)]),
                channel_page(FORUM, 4, &[topic(FORUM, 9, "Nine")], &[inside(30, 9)]),
                channel_page(FORUM, 5, &[], &[message(42)]),
            ],
            (TOPICS): [topics_answer(FORUM, 7, "Seven"), topics_answer(FORUM, 8, "Eight"), topics_answer(FORUM, 1, "General")],
            (CHANNEL_MESSAGES): [page(FORUM, &[]), page(FORUM, &[]), page(FORUM, &[])],
        },
        "fills": [resolved, stale, carried, general],
        "methods": [TOPICS, CHANNEL_MESSAGES],
        "watch": [FORUM],
        "watchThreads": [7, 8, 9, 1],
    }));
    let topic_request =
        |id: i32| [words(&[0xaf0a4a08]), input(FORUM), vector(&[ints(&[id])])].concat();
    assert_eq!(
        actual,
        json!({
            "fills": [
                {"result": closed(json!([[10, 20]]), json!([[10, 20]]), FORUM, json!(7), &[20]),
                    "requests": {(TOPICS): [topic_request(7)],
                        (CHANNEL_MESSAGES): [channel_by_reply(FORUM, 20)]}},
                {"result": null, "requests": {(TOPICS): [topic_request(8)],
                    (CHANNEL_MESSAGES): [channel_by_reply(FORUM, 75)]}},
                {"result": closed(json!([[26, 30]]), json!([[26, 30]]), FORUM, json!(9), &[30]),
                    "requests": {(CHANNEL_MESSAGES): [channel_by_reply(FORUM, 30)]}},
                {"result": closed(json!([[40, 42]]), json!([[40, 42]]), FORUM, json!(1), &[42]),
                    "requests": {(TOPICS): [topic_request(1)]}},
            ],
            "peers": [{
                "rows": [{"id": 1, "text": "m1", "thread": 1},
                    {"id": 7, "text": "m7", "thread": 7},
                    {"id": 8, "text": "m8", "thread": 8},
                    {"id": 20, "text": "m20", "thread": 7, "pts": 2},
                    {"id": 30, "text": "m30", "thread": 9, "pts": 4},
                    {"id": 42, "text": "m42", "thread": 1, "pts": 5}],
                "holes": [[1, 9], [21, 25], [31, 39], [43, MAX - 1]], "anchor": null,
                "threads": ["Seven", "Eight", "Nine", "General"],
            }],
        })
    );
}
