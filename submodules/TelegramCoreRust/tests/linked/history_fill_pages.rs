use serde_json::{json, Value};

type Bytes = Vec<u8>;

const HISTORY: &str = "messages.getHistory";
const REPLIES: &str = "messages.getReplies";
const SEARCH: &str = "messages.search";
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

fn run(input: Value) -> Value {
    super::require_linked_backend();
    crate::common::batch("linked-history_fill_pages", &[input])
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
        {"id": QUIET, "kind": "channel"},

    ])
}

fn up(from: i32, to: i32) -> Value {
    json!(["range", from, to])
}

fn around(id: i32) -> Value {
    json!(["around", id])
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

const QUIET: i64 = (2 << 32) | 67;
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

fn linked(id: i32) -> Message {
    Message {
        link: true,
        ..message(id)
    }
}

fn reacted(id: i32, link: bool) -> Message {
    Message {
        tagged: true,
        link,
        ..message(id)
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

#[test]
fn pages_close_the_fetched_span_stamp_the_channel_pts_and_raise_the_anchor_at_the_top() {
    for writes in ["swift", "lean"] {
        let actual = run(json!({
            "writes": writes,
            "peers": peers(),
            "replies": {(HISTORY): [
                channel_page(NEWS, 77, &[], &[message(14), message(12)]),
                channel_page(NEWS, 78, &[], &[message(40)]),
                slice(FRIEND, 9, None, false, &[message(12), message(20)]),
                words(&[0x74535f21, 3]),
            ]},
            "fills": [
                fill(NEWS, up(10, 30)),
                fill(NEWS, up(MAX - 1, 1)),
                fill(FRIEND, up(30, 10)),
                fill(GROUP, up(10, 30)),
            ],
            "watch": [NEWS, FRIEND, GROUP],
        }));
        let stamped = |id: i32, pts: i32| json!({"id": id, "text": format!("m{id}"), "thread": 1, "pts": pts});
        assert_eq!(
            actual,
            json!({
                "fills": [
                    {"result": result(json!([[10, 14]]), json!([[10, 14]]), json!(NEWS), json!(1),
                        json!([[NEWS, 14], [NEWS, 12]])), "requests": {}},
                    {"result": result(json!([[40, MAX - 1]]), json!([[40, 40]]), json!(NEWS), json!(1),
                        json!([[NEWS, 40]])), "requests": {}},
                    {"result": result(json!([[12, 30]]), json!([[12, 20]]), json!(FRIEND), json!(null),
                        json!([[FRIEND, 12], [FRIEND, 20]])), "requests": {}},
                    {"result": result(json!([[10, 30]]), json!([]), json!(null), json!(null),
                        json!([])), "requests": {}},
                ],
                "peers": [
                    {"rows": [stamped(12, 77), stamped(14, 77), stamped(40, 78)],
                        "holes": [[1, 9], [15, 39]], "anchor": 40},
                    {"rows": [row(12), row(20)], "holes": [[1, 11], [31, MAX - 1]], "anchor": null},
                    {"rows": [], "holes": [[1, 9], [31, MAX - 1]], "anchor": null},
                ],
            }),
            "{writes}"
        );
    }
}

#[test]
fn around_fills_infer_the_ends_only_from_the_servers_position_facts() {
    let around_20 = |chat| fill(chat, around(20));
    let three = || [message(25), message(20), message(18)];
    let narrow = |chat: i64, thread: Option<i64>| {
        let mut value = json!({"peer": chat, "direction": around(20), "count": 4});
        if let Some(thread) = thread {
            value["thread"] = json!(thread);
        }
        value
    };
    let reaction = |value: Value| with(value, "space", json!(["reaction", "👍", null]));
    let topics = [topic(FORUM, 5, "Five")];
    let inside = |id| Message {
        reply: Some(in_topic(5)),
        ..message(id)
    };
    let actual = run(json!({
        "peers": peers(),
        "replies": {
            (HISTORY): [
                slice(FRIEND, 50, Some(2), false, &three()),
                slice(42, 50, Some(2), true, &three()),
                slice(GROUP, 3, None, false, &three()),
                channel_page(NEWS, 7, &[], &three()),
            ],
            (REPLIES): [
                channel_page(FORUM, 8, &topics, &[inside(20)]),
                channel_page(FORUM, 9, &topics, &[inside(22), inside(21)]),
            ],
            (SEARCH): [
                page(SELF, &[reacted(20, false)]),
                page(SELF, &[reacted(31, false), reacted(30, false)]),
            ],
        },
        "fills": [
            around_20(FRIEND),
            around_20(42),
            around_20(GROUP),
            around_20(NEWS),
            narrow(FORUM, Some(5)),
            narrow(FORUM, Some(5)),
            reaction(narrow(SELF, None)),
            reaction(narrow(SELF, None)),
        ],
    }));
    let span = |removed: [i32; 2], strict: [i32; 2], chat: i64, thread: Value, ids: &[i32]| {
        let ids: Vec<_> = ids.iter().map(|id| json!([chat, id])).collect();
        json!({"result": result(json!([removed]), json!([strict]), json!(chat), thread, json!(ids)),
            "requests": {}})
    };
    let none = json!(null);
    assert_eq!(
        actual["fills"],
        json!([
            span([18, MAX - 1], [18, 25], FRIEND, none.clone(), &[25, 20, 18]),
            span([18, 25], [18, 25], 42, none.clone(), &[25, 20, 18]),
            span([1, MAX - 1], [18, 25], GROUP, none.clone(), &[25, 20, 18]),
            span([18, 25], [18, 25], NEWS, json!(1), &[25, 20, 18]),
            span([1, MAX - 1], [20, 20], FORUM, json!(5), &[20]),
            span([20, 22], [20, 22], FORUM, json!(5), &[22, 21]),
            span([1, MAX - 1], [20, 20], SELF, none.clone(), &[20]),
            span([20, 31], [20, 31], SELF, none, &[31, 30]),
        ])
    );
}

#[test]
fn tag_and_reaction_fills_close_only_over_the_messages_of_their_space() {
    let webpage = |value: Value| with(value, "space", json!(["tag", 1 << 3]));
    let reaction =
        |value: Value, regular: Value| with(value, "space", json!(["reaction", "👍", regular]));
    let actual = run(json!({
        "peers": peers(),
        "replies": {(SEARCH): [
            page(NEWS, &[message(16), linked(12)]),
            page(SELF, &[message(8), linked(20), reacted(16, false), reacted(12, true)]),
            page(SELF, &[linked(60), reacted(56, false), reacted(52, true)]),
        ]},
        "fills": [
            webpage(fill(NEWS, up(10, 30))),
            reaction(fill(SELF, up(10, 30)), json!(1 << 3)),
            reaction(fill(SELF, up(50, 70)), json!(null)),
        ],
        "watch": [NEWS],
    }));
    assert_eq!(
        actual,
        json!({
            "fills": [
                {"result": result(json!([[10, 12]]), json!([[10, 12]]), json!(NEWS), json!(1),
                    json!([[NEWS, 12]])), "requests": {}},
                {"result": result(json!([[10, 12]]), json!([[10, 12]]), json!(SELF), json!(null),
                    json!([[SELF, 12]])), "requests": {}},
                {"result": result(json!([[50, 56]]), json!([[50, 56]]), json!(SELF), json!(null),
                    json!([[SELF, 56], [SELF, 52]])), "requests": {}},
            ],
            "peers": [{
                "rows": [{"id": 12, "text": "m12", "thread": 1, "tags": 1 << 3},
                    {"id": 16, "text": "m16", "thread": 1}],
                "holes": [[1, MAX - 1]], "anchor": null,
            }],
        })
    );
}

fn during(method: &str, reply: Bytes, operations: Value) -> Value {
    json!({"method": method, "reply": reply, "during": operations})
}

fn stored(record: Value) -> Value {
    json!({"store": record})
}

fn closed(removed: Value, strict: Value, chat: i64, thread: Value, ids: &[i32]) -> Value {
    let ids: Vec<_> = ids.iter().map(|id| json!([chat, id])).collect();
    result(removed, strict, json!(chat), thread, json!(ids))
}

#[test]
fn messages_stored_while_a_fill_is_in_flight_keep_a_hole_above_its_page() {
    let tail = MAX - 1;
    let newer = |chat, extra: Value| {
        let mut record = local(chat, 50);
        record
            .as_object_mut()
            .unwrap()
            .extend(extra.as_object().unwrap().clone());
        json!([stored(record)])
    };
    let thread_page =
        |messages: &[Message]| channel_page(FORUM, 9, &[topic(FORUM, 5, "Five")], messages);
    let inside = |id| Message {
        reply: Some(in_topic(5)),
        ..message(id)
    };
    for writes in ["swift", "lean"] {
        let held = |mut value: Value, hold: Value| {
            value["hold"] = hold;
            value
        };
        let actual = run(json!({
            "writes": writes,
            "peers": peers(),
            "replies": {},
            "fills": [
                held(fill(NEWS, up(tail, 1)), during(HISTORY,
                    channel_page(NEWS, 4, &[], &[message(14), message(12)]), newer(NEWS, json!({})))),
                held(fill(FORUM, up(tail, 1)), during(HISTORY, page(FORUM, &[]), newer(FORUM, json!({})))),
                held(fill(42, up(10, 40)), during(HISTORY,
                    page(42, &[message(14), message(10)]), newer(42, json!({})))),
                held(with(fill(QUIET, up(tail, 1)), "space", json!(["tag", 1 << 3])), during(SEARCH,
                    page(QUIET, &[linked(12)]), newer(QUIET, json!({"tags": 1 << 3})))),
                held(with(fill(SELF, up(tail, 1)), "space", json!(["reaction", "👍", null])), during(SEARCH,
                    page(SELF, &[reacted(12, false)]), newer(SELF, json!({"reaction": "👍"})))),
                held(with(fill(FORUM, up(tail, 1)), "thread", json!(5)), during(REPLIES,
                    thread_page(&[inside(20)]), newer(FORUM, json!({"thread": 5})))),
                held(with(fill(FORUM, up(10, 30)), "thread", json!(5)), during(REPLIES,
                    thread_page(&[inside(20)]), json!([]))),
            ],
            "methods": [TOPICS],
            "watch": [NEWS, 42],
        }));
        let results: Vec<_> = actual["fills"]
            .as_array()
            .unwrap()
            .iter()
            .map(|entry| entry["result"].clone())
            .collect();
        assert_eq!(
            results,
            vec![
                closed(
                    json!([[12, 14], [50, tail]]),
                    json!([[12, 14]]),
                    NEWS,
                    json!(1),
                    &[14, 12]
                ),
                result(
                    json!([[50, tail]]),
                    json!([]),
                    json!(null),
                    json!(null),
                    json!([])
                ),
                closed(
                    json!([[10, 14]]),
                    json!([[10, 14]]),
                    42,
                    json!(null),
                    &[14, 10]
                ),
                closed(
                    json!([[12, 12], [50, tail]]),
                    json!([[12, 12]]),
                    QUIET,
                    json!(1),
                    &[12]
                ),
                closed(
                    json!([[12, 12], [50, tail]]),
                    json!([[12, 12]]),
                    SELF,
                    json!(null),
                    &[12]
                ),
                closed(
                    json!([[20, 20], [50, tail]]),
                    json!([[20, 20]]),
                    FORUM,
                    json!(5),
                    &[20]
                ),
                closed(json!([[10, 20]]), json!([[10, 20]]), FORUM, json!(5), &[20]),
            ],
            "{writes}"
        );
        assert_eq!(
            actual["peers"],
            json!([
                {"rows": [{"id": 12, "text": "m12", "thread": 1, "pts": 4},
                    {"id": 14, "text": "m14", "thread": 1, "pts": 4},
                    {"id": 50, "text": "local 50"}], "holes": [[1, 11], [15, 49]], "anchor": 14},
                {"rows": [row(10), row(14), {"id": 50, "text": "local 50"}],
                    "holes": [[1, 9], [15, tail]], "anchor": null},
            ]),
            "{writes}"
        );
    }
}

fn empty_slot(id: i32, chat: i64) -> Bytes {
    [words(&[0x90a6ca84, 1]), ints(&[id]), peer(chat)].concat()
}

fn mixed_page(messages: &[Bytes]) -> Bytes {
    [
        words(&[0x1d73e7ea]),
        vector(messages),
        vector(&[]),
        vector(&[]),
        vector(&[]),
    ]
    .concat()
}

fn by_ids(ids: impl IntoIterator<Item = i32>) -> Bytes {
    let ids: Vec<_> = ids
        .into_iter()
        .map(|id| [words(&[0xa676a322]), ints(&[id])].concat())
        .collect();
    [words(&[0x63c66506]), vector(&ids)].concat()
}

#[test]
fn private_fills_confirm_the_stored_messages_the_answer_left_out_before_closing() {
    for writes in ["swift", "lean"] {
        let mut rewritten = fill(42, up(10, 30));
        rewritten["hold"] = during(MESSAGES, mixed_page(&[]), json!([{"edit": [42, 11]}]));
        let actual = run(json!({
            "writes": writes,
            "peers": peers(),
            "replies": {
                (HISTORY): [page(FRIEND, &[message(14), message(10)]), page(42, &[message(14), message(10)])],
                (MESSAGES): [mixed_page(&[empty_slot(11, FRIEND), message(12).bytes(FRIEND)])],
            },
            "messages": [local(FRIEND, 11), local(FRIEND, 12), local(FRIEND, 13), local(42, 11)],
            "fills": [fill(FRIEND, up(10, 30)), rewritten],
            "methods": [MESSAGES],
            "watch": [FRIEND, 42],
        }));
        assert_eq!(
            actual,
            json!({
                "fills": [
                    {"result": closed(json!([[10, 14]]), json!([[10, 14]]), FRIEND, json!(null), &[14, 10]),
                        "requests": {(MESSAGES): [by_ids([11, 12, 13])]}},
                    {"result": closed(json!([[10, 10], [12, 14]]), json!([[10, 10], [12, 14]]), 42,
                        json!(null), &[14, 10]),
                        "requests": {(MESSAGES): [by_ids([11])]}, "heldResult": false, "heldLoading": []},
                ],
                "peers": [
                    {"rows": [row(10), {"id": 12, "text": "m12", "version": 1}, row(14)],
                        "holes": [[1, 9], [15, MAX - 1]], "anchor": null},
                    {"rows": [row(10), {"id": 11, "text": "edited 11", "version": 1}, row(14)],
                        "holes": [[1, 9], [11, 11], [15, MAX - 1]], "anchor": null},
                ],
            }),
            "{writes}"
        );
    }
}

#[test]
fn a_confirmation_of_more_than_one_round_closes_only_down_to_the_last_confirmed_message() {
    for writes in ["swift", "lean"] {
        let records: Vec<_> = (101..=301)
            .map(|id| local(FRIEND, id))
            .chain((401..=601).map(|id| local(42, id)))
            .collect();
        let actual = run(json!({
            "writes": writes,
            "peers": peers(),
            "replies": {
                (HISTORY): [page(FRIEND, &[]), page(42, &[])],
                (MESSAGES): [mixed_page(&[]), mixed_page(&[])],
            },
            "messages": records,
            "fills": [fill(FRIEND, up(1000, 1)), fill(42, up(1, MAX - 1))],
            "methods": [MESSAGES],
            "watch": [FRIEND, 42],
        }));
        assert_eq!(
            actual,
            json!({
                "fills": [{"result": result(json!([[102, 1000]]), json!([]), json!(null), json!(null), json!([])),
                    "requests": {(MESSAGES): [by_ids(102..=301)]}},
                    {"result": result(json!([[1, 600]]), json!([]), json!(null), json!(null), json!([])),
                    "requests": {(MESSAGES): [by_ids(401..=600)]}}],
                "peers": [{"rows": [{"id": 101, "text": "local 101"}],
                    "holes": [[1, 101], [1001, MAX - 1]], "anchor": null},
                    {"rows": [{"id": 601, "text": "local 601"}], "holes": [[601, MAX - 1]],
                        "anchor": null}],
            }),
            "{writes}"
        );
    }
}

#[test]
fn an_answer_older_than_the_deletion_record_closes_nothing_but_applies_its_confirmation() {
    for writes in ["swift", "lean"] {
        let stale = |chat| with(fill(chat, up(10, 30)), "stale", json!(true));
        let actual = run(json!({
            "writes": writes,
            "peers": peers(),
            "replies": {
                (HISTORY): [
                    page(NEWS, &[message(14)]),
                    page(FRIEND, &[message(14), message(10)]),
                ],
                (MESSAGES): [mixed_page(&[empty_slot(11, FRIEND)])],
            },
            "messages": [local(FRIEND, 11)],
            "fills": [stale(NEWS), stale(FRIEND)],
            "methods": [MESSAGES],
            "watch": [NEWS, FRIEND],
        }));
        let untouched = json!({"rows": [], "holes": [[1, MAX - 1]], "anchor": null});
        assert_eq!(
            actual,
            json!({
                "fills": [
                    {"result": null, "requests": {}},
                    {"result": null, "requests": {(MESSAGES): [by_ids([11])]}},
                ],
                "peers": [untouched, untouched],
            }),
            "{writes}"
        );
    }
}
