use serde_json::{json, Map, Value};

type Bytes = Vec<u8>;
const READ: &str = "messages.readMessageContents";
const CHANNEL_READ: &str = "channels.readMessageContents";
const SEARCH: &str = "messages.search";
const REPLIES: &str = "messages.getReplies";
const TAGS: &str = "messages.getSavedReactionTags";
const DIFFERENCE: &str = "updates.getDifference";
const THUMB: u64 = 0x215ac4dab1ecaf7;
const STAR: u64 = 0x8ff953dd97c44052;
const WORK: u64 = 0xf9263536b9fc61a;
const FIRE: u64 = 0xcbe676ae0a8ad11e;

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}
fn text(value: &str) -> Bytes {
    assert!(value.len() < 254);
    let mut data = vec![value.len() as u8];
    data.extend_from_slice(value.as_bytes());
    data.resize(data.len().next_multiple_of(4), 0);
    data
}
fn vector(items: &[Bytes]) -> Bytes {
    [words(&[0x1cb5c415, items.len() as u32]), items.concat()].concat()
}
fn hash(values: &[u64]) -> i64 {
    let mut acc: u64 = 0;
    for value in values {
        acc ^= acc >> 21;
        acc ^= acc << 35;
        acc ^= acc >> 4;
        acc = acc.wrapping_add(*value);
    }
    acc as i64
}
fn user(id: i64) -> Value {
    json!(["user", id])
}
fn group(id: i64) -> Value {
    json!(["group", id])
}
fn channel(id: i64) -> Value {
    json!(["channel", id])
}
fn secret(id: i64) -> Value {
    json!(["secret", id])
}
fn mid(peer: Value, id: i32) -> Value {
    json!([peer, id])
}
fn affected(pts: u32) -> Bytes {
    words(&[0x84d19185, pts, 1])
}
fn yes() -> Bytes {
    words(&[0x997275b5])
}
fn read(id: u32) -> Bytes {
    words(&[0x36a73f77, 0x1cb5c415, 1, id])
}
fn channel_read(id: i64, access: i64, message: u32) -> Bytes {
    [
        words(&[0xeab5dc38, 0xf35aec28]),
        long(id),
        long(access),
        words(&[0x1cb5c415, 1, message]),
    ]
    .concat()
}
fn route(offset: usize, entries: &[(i32, Value)]) -> Value {
    let table: Map<String, Value> = entries
        .iter()
        .map(|(id, value)| (id.to_string(), value.clone()))
        .collect();
    json!({"offset":offset,"table":table})
}
fn mention(peer: Value, id: i32, state: &[(bool, bool)]) -> Value {
    let state: Vec<_> = state.iter().map(|(a, b)| json!([a, b])).collect();
    json!({"id":mid(peer, id),"mentions":state})
}
fn message_state(id: i32, fields: Value) -> Value {
    let mut base = json!({
        "mentions":[],"reactions":[],"polls":[],"forward":null,
        "pending":[false,false],"text":format!("m{id}")
    });
    for (key, value) in fields.as_object().unwrap() {
        base[key] = value.clone();
    }
    base
}
fn forwarded(author: i64) -> Value {
    json!([author, 33, "sig", "psa", 1])
}
fn check(mut input: Value, trace: Value, requests: Value) {
    super::require_linked_backend();
    for key in ["users", "groups", "channels", "messages"] {
        if input.get(key).is_none() {
            input[key] = json!([]);
        }
    }
    if input.get("routes").is_none() {
        input["routes"] = json!({});
    }
    if input.get("replies").is_none() {
        input["replies"] = json!({});
    }
    input["replies"][DIFFERENCE] = json!([words(&[0x5d75a138, 1, 1])]);
    let methods: Vec<_> = requests.as_object().unwrap().keys().cloned().collect();
    input["methods"] = json!(methods);
    let actual = crate::common::batch("linked-managed_consume_actions", &[input]);
    assert_eq!(actual[0], json!({"trace":trace,"requests":requests}));
}

#[test]
fn private_and_group_mentions_are_read_one_message_per_chat_and_the_pts_is_applied() {
    let mut forward = mention(user(2001), 5, &[(false, true)]);
    forward["forward"] = user(2001);
    check(
        json!({
            "users":[2001],"groups":[3001],
            "messages":[
                forward,
                mention(user(2001), 6, &[(true,false),(false,true),(false,false)]),
                mention(group(3001), 7, &[(false,false)])
            ],
            "routes":{READ:route(12, &[
                (5, json!(affected(2))),
                (6, json!("MSG_ID_INVALID")),
                (7, json!(affected(3)))
            ])},
            "actions":[
                ["pending","consume",[mid(user(2001),5), mid(user(2001),6), mid(group(3001),7)]],
                ["start","consume"],
                ["settle","consume"],
                ["pts",3],
                ["message",mid(user(2001),5)],
                ["message",mid(user(2001),6)],
                ["message",mid(group(3001),7)],
                ["stop","consume"]
            ]
        }),
        json!([
            3,
            message_state(
                5,
                json!({"mentions":[[true,false]],"forward":forwarded(2001)})
            ),
            message_state(
                6,
                json!({"mentions":[[true,false],[true,false],[false,false]]})
            ),
            message_state(7, json!({"mentions":[[true,false]]}))
        ]),
        json!({READ:[read(5), read(7), read(6)]}),
    );
}

#[test]
fn channel_mentions_use_the_channel_method_and_unreachable_chats_only_drop_the_action() {
    let mut forward = mention(channel(4001), 8, &[(false, true)]);
    forward["forward"] = channel(4001);
    check(
        json!({
            "channels":[[4001,999,"group"],[4002,null,"group"]],
            "messages":[
                forward,
                mention(channel(4001), 9, &[(true,true),(false,true)]),
                mention(channel(4002), 10, &[(false,true)]),
                mention(channel(4003), 11, &[(false,true)]),
                mention(secret(5), 12, &[(false,true)])
            ],
            "routes":{CHANNEL_READ:route(32, &[
                (8, json!(yes())),
                (9, json!("CHANNEL_PRIVATE"))
            ])},
            "actions":[
                ["pending","consume",[
                    mid(channel(4001),8), mid(channel(4001),9), mid(channel(4002),10),
                    mid(channel(4003),11), mid(secret(5),12)
                ]],
                ["start","consume"],
                ["settle","consume"],
                ["message",mid(channel(4001),8)],
                ["message",mid(channel(4001),9)],
                ["message",mid(channel(4002),10)],
                ["message",mid(channel(4003),11)],
                ["message",mid(secret(5),12)],
                ["count",READ],
                ["stop","consume"]
            ]
        }),
        json!([
            message_state(
                8,
                json!({"mentions":[[true,false]],"forward":[4001,33,"sig","psa",1]})
            ),
            message_state(9, json!({"mentions":[[true,true],[true,false]]})),
            message_state(10, json!({"mentions":[[false,true]]})),
            message_state(11, json!({"mentions":[[false,true]]})),
            message_state(12, json!({"mentions":[[false,true]]})),
            0
        ]),
        json!({CHANNEL_READ:[channel_read(4001,999,8), channel_read(4001,999,9)]}),
    );
}

#[test]
fn reading_reactions_and_poll_votes_clears_the_first_unseen_reaction_and_every_poll() {
    let first = json!({"id":mid(user(2001),5),"reactions":[[true,false],[true]],"polls":[true,false],"forward":user(2001)});
    let failed = json!({"id":mid(user(2001),6),"reactions":[[true]]});
    let grouped = json!({"id":mid(group(3001),7),"reactions":[[true]]});
    let in_channel = json!({"id":mid(channel(4001),8),"reactions":[[false],[true]],"polls":[true],"forward":channel(4001)});
    let refused = json!({"id":mid(channel(4001),9),"reactions":[[true],[true]]});
    check(
        json!({
            "users":[2001],"groups":[3001],
            "channels":[[4001,999,"group"],[4002,null,"group"]],
            "messages":[
                first, failed, grouped, in_channel, refused,
                json!({"id":mid(channel(4002),10),"reactions":[[true]]}),
                json!({"id":mid(secret(5),12),"reactions":[[true]]})
            ],
            "routes":{
                READ:route(12, &[
                    (5, json!(affected(2))),
                    (6, json!("MSG_ID_INVALID")),
                    (7, json!(affected(3)))
                ]),
                CHANNEL_READ:route(32, &[(8, json!(yes())), (9, json!("CHANNEL_PRIVATE"))])
            },
            "actions":[
                ["pending","read",[
                    mid(user(2001),5), mid(user(2001),6), mid(group(3001),7), mid(channel(4001),8),
                    mid(channel(4001),9), mid(channel(4002),10), mid(secret(5),12)
                ]],
                ["start","read"],
                ["settle","read"],
                ["pts",3],
                ["message",mid(user(2001),5)],
                ["message",mid(user(2001),6)],
                ["message",mid(group(3001),7)],
                ["message",mid(channel(4001),8)],
                ["message",mid(channel(4001),9)],
                ["message",mid(channel(4002),10)],
                ["message",mid(secret(5),12)],
                ["stop","read"]
            ]
        }),
        json!([
            3,
            message_state(
                5,
                json!({"reactions":[[false,false],[true]],"polls":[false,false],"forward":forwarded(2001)})
            ),
            message_state(6, json!({"reactions":[[false]]})),
            message_state(7, json!({"reactions":[[false]]})),
            message_state(
                8,
                json!({"reactions":[[false],[false]],"polls":[false],"forward":[4001,33,"sig","psa",1]})
            ),
            message_state(9, json!({"reactions":[[false],[true]]})),
            message_state(10, json!({"reactions":[[true]]})),
            message_state(12, json!({"reactions":[[true]]}))
        ]),
        json!({
            READ:[read(5), read(7), read(6)],
            CHANNEL_READ:[channel_read(4001,999,8), channel_read(4001,999,9)]
        }),
    );
}

#[test]
fn removing_an_action_or_stopping_the_manager_cancels_the_request_in_flight() {
    for (kind, fields) in [
        ("consume", json!({"mentions":[[false,true]]})),
        ("read", json!({"reactions":[[true]]})),
    ] {
        let mut message = json!({"id":mid(user(2001),5)});
        for (key, value) in fields.as_object().unwrap() {
            message[key] = value.clone();
        }
        let pending = if kind == "consume" {
            json!([true, false])
        } else {
            json!([false, true])
        };
        let mut waiting = fields.clone();
        waiting["pending"] = pending;
        check(
            json!({
                "users":[2001],
                "messages":[message],
                "actions":[
                    ["pending",kind,[mid(user(2001),5)]],
                    ["start",kind],
                    ["requests",READ,1],
                    ["clear",kind,[mid(user(2001),5)]],
                    ["sleep",100],
                    ["pending",kind,[mid(user(2001),5)]],
                    ["requests",READ,2],
                    ["count",READ],
                    ["stop",kind],
                    ["clear",kind,[mid(user(2001),5)]],
                    ["pending",kind,[mid(user(2001),5)]],
                    ["sleep",200],
                    ["count",READ],
                    ["message",mid(user(2001),5)]
                ]
            }),
            json!([2, 2, message_state(5, waiting)]),
            json!({READ:[read(5), read(5)]}),
        );
    }
}

fn user_peer() -> Bytes {
    [words(&[0x59511722]), long(1000)].concat()
}
fn channel_peer(id: i64) -> Bytes {
    [words(&[0xa2a5371e]), long(id)].concat()
}
fn empties(ids: &[u32], peer: &[u8]) -> Bytes {
    let messages: Vec<_> = ids
        .iter()
        .map(|id| [words(&[0x90a6ca84, 1, *id]), peer.to_vec()].concat())
        .collect();
    vector(&messages)
}
fn channel_messages(count: u32, ids: &[u32], peer: &[u8]) -> Bytes {
    [
        words(&[0xc776ba4e, 0, 1, count]),
        empties(ids, peer),
        vector(&[]),
        vector(&[]),
        vector(&[]),
    ]
    .concat()
}
fn messages(ids: &[u32], peer: &[u8]) -> Bytes {
    [
        words(&[0x1d73e7ea]),
        empties(ids, peer),
        vector(&[]),
        vector(&[]),
        vector(&[]),
    ]
    .concat()
}
fn slice(count: u32, ids: &[u32], peer: &[u8]) -> Bytes {
    [
        words(&[0x5f206716, 0, count]),
        empties(ids, peer),
        vector(&[]),
        vector(&[]),
        vector(&[]),
    ]
    .concat()
}
fn not_modified(count: u32) -> Bytes {
    words(&[0x74535f21, count])
}
fn input_user(id: i64, access: i64) -> Bytes {
    [words(&[0xdde8a54c]), long(id), long(access)].concat()
}
fn search() -> Bytes {
    [
        words(&[0x29ee847a, 0]),
        input_user(1000, 2000),
        text(""),
        words(&[0x57e2f66c, 0, 0, 0, 0, 1, 0, 0]),
        long(0),
    ]
    .concat()
}
fn replies(channel: i64, thread: u32) -> Bytes {
    [
        words(&[0x22ddd30c, 0x27bcbbfc]),
        long(channel),
        long(999),
        words(&[thread, 0, 0, 0, 1, 0, 0]),
        long(0),
    ]
    .concat()
}
fn invalidate(peer: Value, thread: Value, tag: Value) -> Value {
    json!(["invalidate", peer, thread, tag])
}
fn validated(peer: Value, thread: Value) -> Value {
    json!(["validated", peer, thread])
}
fn summaries(peer: Value, thread: Value) -> Value {
    json!(["summaries", peer, thread])
}
fn summary(plain: Value) -> Value {
    json!({"plain":plain,"custom":[],"saved":null,"cached":false})
}

#[test]
fn invalidated_saved_messages_summaries_are_recounted_from_every_search_answer() {
    let me = user(1000);
    let round = |peer: &Value| {
        vec![
            invalidate(peer.clone(), json!(null), json!(null)),
            validated(peer.clone(), json!(null)),
            summaries(peer.clone(), json!(null)),
        ]
    };
    let mut actions = vec![json!(["start", "tags", [me]])];
    for _ in 0..5 {
        actions.extend(round(&me));
    }
    actions.push(json!(["stop", "tags"]));
    actions.push(invalidate(me.clone(), json!(null), json!(null)));
    actions.push(json!(["sleep", 100]));
    actions.push(json!(["invalidated", me, null]));
    check(
        json!({
            "users":[1000],
            "replies":{SEARCH:[
                channel_messages(42, &[77, 70], &user_peer()),
                messages(&[80, 79, 78], &user_peer()),
                not_modified(9),
                slice(15, &[90], &user_peer()),
                "SEARCH_QUERY_EMPTY"
            ]},
            "actions":actions
        }),
        json!([
            [],
            summary(json!([42, 77])),
            [],
            summary(json!([3, 80])),
            [],
            summary(json!([9, 1])),
            [],
            summary(json!([15, 90])),
            [],
            summary(json!([15, 90])),
            [[false, false]]
        ]),
        json!({SEARCH:[search(), search(), search(), search(), search()]}),
    );
}

#[test]
fn summaries_that_cannot_be_asked_for_are_dropped_without_a_request() {
    for (users, peer) in [
        (json!([1000, 2001]), user(2001)),
        (json!([]), user(1000)),
        (json!([]), channel(4001)),
    ] {
        check(
            json!({
                "users":users,
                "channels":[[4001,999,"group"]],
                "actions":[
                    ["start","tags",[peer]],
                    invalidate(peer.clone(), json!(null), json!(null)),
                    validated(peer.clone(), json!(null)),
                    summaries(peer.clone(), json!(null)),
                    ["stop","tags"]
                ]
            }),
            json!([[], summary(json!(null))]),
            json!({SEARCH:[]}),
        );
    }
}

#[test]
fn an_invalidation_during_the_recount_restarts_it_and_stopping_abandons_it() {
    let me = user(1000);
    check(
        json!({
            "users":[1000],
            "actions":[
                invalidate(me.clone(), json!(null), json!(null)),
                ["start","tags",[me]],
                ["requests",SEARCH,1],
                invalidate(me.clone(), json!(null), json!(null)),
                ["requests",SEARCH,2],
                ["stop","tags"],
                invalidate(me.clone(), json!(null), json!(null)),
                ["sleep",200],
                ["count",SEARCH],
                summaries(me.clone(), json!(null))
            ]
        }),
        json!([2, summary(json!(null))]),
        json!({SEARCH:[search(), search()]}),
    );
}

#[test]
fn forum_thread_summaries_are_recounted_from_the_thread_replies() {
    let forum = channel(4001);
    let mut actions = vec![json!(["start", "tags", [forum, 30]])];
    for _ in 0..4 {
        actions.push(invalidate(forum.clone(), json!(30), json!(null)));
        actions.push(validated(forum.clone(), json!(30)));
        actions.push(summaries(forum.clone(), json!(30)));
    }
    actions.push(json!(["stop", "tags"]));
    check(
        json!({
            "channels":[[4001,999,"forum"]],
            "replies":{REPLIES:[
                channel_messages(5, &[31], &channel_peer(4001)),
                messages(&[40], &channel_peer(4001)),
                "MSG_ID_INVALID",
                channel_messages(0, &[], &channel_peer(4001))
            ]},
            "actions":actions
        }),
        json!([
            [],
            summary(json!([5, 31])),
            [],
            summary(json!([5, 31])),
            [],
            summary(json!([5, 31])),
            [],
            summary(json!([0, 1]))
        ]),
        json!({REPLIES:[replies(4001,30), replies(4001,30), replies(4001,30), replies(4001,30)]}),
    );
}

#[test]
fn threads_outside_a_forum_are_dropped_without_a_request() {
    for (kind, id) in [("group", 4002), ("monoforum", 4003)] {
        let peer = channel(id);
        check(
            json!({
                "channels":[[id,999,kind]],
                "actions":[
                    ["start","tags",[peer, 30]],
                    invalidate(peer.clone(), json!(30), json!(null)),
                    validated(peer.clone(), json!(30)),
                    summaries(peer.clone(), json!(30)),
                    ["stop","tags"]
                ]
            }),
            json!([[], summary(json!(null))]),
            json!({REPLIES:[]}),
        );
    }
}

fn reaction(value: &str) -> Bytes {
    [words(&[0x1b2286b8]), text(value)].concat()
}
fn custom_reaction(id: i64) -> Bytes {
    [words(&[0x8935fc73]), long(id)].concat()
}
fn saved_tag(reaction: Bytes, title: Option<&str>, count: u32) -> Bytes {
    [
        words(&[0xcb6ff828, title.is_some() as u32]),
        reaction,
        title.map(text).unwrap_or_default(),
        words(&[count]),
    ]
    .concat()
}
fn saved_tags(tags: &[Bytes]) -> Bytes {
    [words(&[0x3259950a]), vector(tags), long(5)].concat()
}
fn tags_request(acc: i64) -> Bytes {
    [words(&[0x3637e05b, 0]), long(acc)].concat()
}
fn thread_tags_request(user: i64, access: i64, acc: i64) -> Bytes {
    [words(&[0x3637e05b, 1]), input_user(user, access), long(acc)].concat()
}
fn seed_summary(peer: Value, thread: Value, tag: Value, count: i32) -> Value {
    json!(["summary", peer, thread, tag, count])
}
fn sync(thread: Value, force: bool) -> Value {
    json!(["sync", user(1000), thread, force])
}

#[test]
fn an_invalidated_reaction_tag_refreshes_the_saved_tags_once_alongside_the_recount() {
    let me = user(1000);
    check(
        json!({
            "users":[1000],
            "messages":[{"id":mid(me.clone(), 55)}],
            "replies":{
                SEARCH:[channel_messages(1, &[55], &user_peer())],
                TAGS:[saved_tags(&[
                    saved_tag(reaction("👍"), Some("Work"), 3),
                    saved_tag(custom_reaction(777), None, 2),
                    saved_tag(words(&[0x79f5d419]), None, 1),
                    saved_tag(words(&[0x523da4eb]), None, 4)
                ])]
            },
            "actions":[
                invalidate(me.clone(), json!(null), json!("👍")),
                invalidate(me.clone(), json!(null), json!(777)),
                invalidate(me.clone(), json!(null), json!(null)),
                ["start","tags",[me]],
                validated(me.clone(), json!(null)),
                summaries(me.clone(), json!(null)),
                invalidate(me.clone(), json!(null), json!("stars")),
                validated(me.clone(), json!(null)),
                ["count",TAGS],
                ["stop","tags"]
            ]
        }),
        json!([
            [],
            {
                "plain":[1,55],
                "custom":[[777,[2,55]],["stars",[4,55]],["👍",[3,55]]],
                "saved":[["👍","Work",3],[777,null,2],["stars",null,4]],
                "cached":true
            },
            [],
            1
        ]),
        json!({SEARCH:[search()],TAGS:[tags_request(0)]}),
    );
}

#[test]
fn the_saved_tags_hash_orders_by_count_then_reaction_and_includes_titles() {
    let me = user(1000);
    let none = json!(null);
    let seeded = hash(&[THUMB, WORK, 7, 777, 5, FIRE, 5, STAR, 3]);
    let refreshed = hash(&[FIRE, 1]);
    let custom = |thumb: i32, fire: i32, star: i32, id: i32, raw: i32| {
        json!([
            [777, [id, 4]],
            ["raw", [raw, 4]],
            ["stars", [star, 4]],
            ["👍", [thumb, 4]],
            ["🔥", [fire, 4]]
        ])
    };
    let before = custom(7, 5, 3, 5, 2);
    let mut before = before.as_array().unwrap().clone();
    before.insert(3, json!(["❤", [0, 4]]));
    let after = json!([
        [777, [0, 1]],
        ["raw", [0, 1]],
        ["stars", [0, 1]],
        ["❤", [0, 1]],
        ["👍", [0, 1]],
        ["🔥", [1, 1]]
    ]);
    let work = json!([["👍", "Work", 7]]);
    let first = json!({"plain":null,"custom":before,"saved":work,"cached":true});
    let last = json!({"plain":null,"custom":after,"saved":[["🔥",null,1]],"cached":true});
    check(
        json!({
            "users":[1000],
            "replies":{TAGS:[
                words(&[0x889b59ef]),
                "REACTION_INVALID",
                saved_tags(&[saved_tag(reaction("🔥"), None, 1)]),
                words(&[0x889b59ef])
            ]},
            "actions":[
                seed_summary(me.clone(), none.clone(), json!("👍"), 7),
                seed_summary(me.clone(), none.clone(), json!("🔥"), 5),
                seed_summary(me.clone(), none.clone(), json!(777), 5),
                seed_summary(me.clone(), none.clone(), json!("stars"), 3),
                seed_summary(me.clone(), none.clone(), json!({"raw":[9,9]}), 2),
                seed_summary(me.clone(), none.clone(), json!("❤"), 0),
                ["savedTags",[["👍","Work",7]]],
                sync(none.clone(), false),
                summaries(me.clone(), none.clone()),
                sync(none.clone(), false),
                ["count",TAGS],
                sync(none.clone(), true),
                summaries(me.clone(), none.clone()),
                sync(none.clone(), true),
                sync(none.clone(), true),
                summaries(me.clone(), none.clone())
            ]
        }),
        json!([true, first, true, 1, true, first, true, true, last]),
        json!({TAGS:[
            tags_request(seeded),
            tags_request(seeded),
            tags_request(seeded),
            tags_request(refreshed)
        ]}),
    );
}

#[test]
fn sub_chat_tags_are_asked_with_the_sub_chat_and_leave_the_global_titles_alone() {
    let me = user(1000);
    check(
        json!({
            "users":[1000,2001],
            "replies":{TAGS:[saved_tags(&[saved_tag(reaction("👍"), Some("Mine"), 2)])]},
            "actions":[
                seed_summary(me.clone(), json!(2001), json!("👍"), 7),
                ["savedTags",[["👍","Work",7]]],
                sync(json!(2001), false),
                summaries(me.clone(), json!(2001)),
                sync(json!(2001), false),
                sync(json!(2003), false),
                summaries(me.clone(), json!(2003))
            ]
        }),
        json!([
            true,
            {"plain":null,"custom":[["👍",[2,1]]],"saved":[["👍","Work",7]],"cached":true},
            true,
            true,
            {"plain":null,"custom":[],"saved":[["👍","Work",7]],"cached":false}
        ]),
        json!({TAGS:[thread_tags_request(2001, 3001, hash(&[THUMB, 7]))]}),
    );
}

#[test]
fn a_tag_refresh_waits_for_the_pending_reactions_of_that_chat_only() {
    let me = user(1000);
    check(
        json!({
            "users":[1000,2001],
            "messages":[{"id":mid(me.clone(), 60)},{"id":mid(user(2001), 61)}],
            "actions":[
                ["pending","react",[mid(me.clone(),60), mid(user(2001),61)]],
                ["startSync",me],
                ["sleep",1500],
                ["count",TAGS],
                ["clear","react",[mid(me.clone(),60)]],
                ["requests",TAGS,1],
                ["count",TAGS],
                ["stop","sync"]
            ]
        }),
        json!([0, 1]),
        json!({TAGS:[tags_request(0)]}),
    );
}

#[test]
fn stopping_the_summary_manager_leaves_a_recount_in_flight_to_finish() {
    let me = user(1000);
    check(
        json!({
            "users":[1000],
            "replies":{SEARCH:[{"held":channel_messages(8, &[33], &user_peer())}]},
            "actions":[
                invalidate(me.clone(), json!(null), json!(null)),
                ["start","tags",[me]],
                ["requests",SEARCH,1],
                ["stop","tags"],
                ["release"],
                validated(me.clone(), json!(null)),
                summaries(me.clone(), json!(null))
            ]
        }),
        json!([[], summary(json!([8, 33]))]),
        json!({SEARCH:[search()]}),
    );
}
