use crate::common::batch;
use serde_json::{json, Value};

const SELF: i64 = 1000;
const USER: i64 = 1301;
const BOT: i64 = 1302;
const OTHER: i64 = 1303;
const GROUP: i64 = (1 << 32) | 500;
const BROADCAST: i64 = (2 << 32) | 600;
const SUPER: i64 = (2 << 32) | 601;
const FORUM: i64 = (2 << 32) | 602;
const ANONYMOUS: i64 = (2 << 32) | 603;
const FOURTH: i64 = 1304;
const SECRET: i64 = (3 << 32) | 40;
const CLOUD: i32 = 0;
const LOCAL: i32 = 1;
const SECRET_INCOMING: i32 = 2;
const SCHEDULED: i32 = 4;
const QUICK: i32 = 6;
const EPHEMERAL: i32 = 7;
const ANCHORED: i32 = 8;
const UNSENT: u32 = 1;
const INCOMING: u32 = 4;
const ONLINE: i32 = 0x7ffffffe;

fn normalize(value: &mut Value, groups: &mut Vec<i64>) {
    match value {
        Value::Array(items) => {
            let fresh_media = items.len() == 4
                && matches!(items[0].as_str(), Some("image" | "file"))
                && matches!(items[1].as_i64(), Some(7 | 8))
                && items[2]
                    .as_i64()
                    .is_some_and(|id| id.unsigned_abs() > 1_000_000);
            if fresh_media {
                items[2] = json!("fresh");
            }
            for item in items {
                normalize(item, groups);
            }
        }
        Value::Object(fields) => {
            for (key, item) in fields.iter_mut() {
                let number = item.as_i64();
                if key == "ts"
                    && number.is_some_and(|ts| (1_700_000_000..2_000_000_000).contains(&ts))
                {
                    *item = json!("now");
                } else if key == "group" && number.is_some_and(|id| id.unsigned_abs() > 1_000_000) {
                    let id = number.unwrap();
                    let index = groups
                        .iter()
                        .position(|seen| *seen == id)
                        .unwrap_or_else(|| {
                            groups.push(id);
                            groups.len() - 1
                        });
                    *item = json!(format!("g{index}"));
                } else {
                    normalize(item, groups);
                }
            }
        }
        _ => {}
    }
}

fn run(input: Value) -> Vec<Value> {
    super::require_linked_backend();
    let mut actual = batch("linked-sendmore_forward", &[input]).pop().unwrap();
    normalize(&mut actual, &mut Vec::new());
    actual.as_array().unwrap().clone()
}

fn check(input: Value, expected: Vec<Value>) {
    compare(&run(input), &expected);
}

fn compare(actual: &[Value], expected: &[Value]) {
    assert_eq!(actual.len(), expected.len(), "{actual:?}");
    for (index, (actual, expected)) in actual.iter().zip(expected).enumerate() {
        assert_eq!(actual, expected, "action {index}");
    }
}

fn user(id: i64) -> Value {
    json!({"kind":"user","id":id})
}

fn peer(kind: &str, id: i64, changes: Value) -> Value {
    merged(json!({"kind":kind,"id":id}), changes)
}

fn peers(extra: &[Value]) -> Vec<Value> {
    let mut result = vec![user(SELF), user(USER), user(OTHER)];
    result.extend_from_slice(extra);
    result
}

fn merged(mut base: Value, changes: Value) -> Value {
    for (key, value) in changes.as_object().unwrap() {
        base[key] = value.clone();
    }
    base
}

fn with(mut base: Value, changes: Value) -> Value {
    for (key, value) in changes.as_object().unwrap() {
        assert!(base.get(key).is_some(), "unknown row field {key}");
        base[key] = value.clone();
    }
    base
}

fn row(namespace: i32, id: i32, text: &str, attributes: Value) -> Value {
    json!({"id":[namespace,id],"ts":"now","flags":UNSENT,"text":text,"thread":null,"author":SELF,
        "group":null,"tags":0,"global":0,"local":0,"forward":null,"unique":true,
        "attributes":attributes,"media":[]})
}

fn copied(id: i32, attributes: Value, forward: Value) -> Value {
    with(
        row(LOCAL, id, "source", attributes),
        json!({"forward":forward}),
    )
}

fn info() -> Value {
    json!(["info", 0, null, [], null, true])
}

fn source(peer: i64, namespace: i32, id: i32) -> Value {
    json!(["source", [peer, namespace, id]])
}

fn message_id(peer: i64, namespace: i32, id: i32) -> Value {
    json!({"peer":peer,"ns":namespace,"id":id})
}

fn enqueue(peer: i64, items: Value) -> Value {
    json!({"op":"enqueue","peer":peer,"items":items})
}

fn message(text: &str, changes: Value) -> Value {
    merged(json!({"kind":"message","text":text}), changes)
}

fn forward_from(peer: i64, namespace: i32, id: i32, changes: Value) -> Value {
    merged(
        json!({"kind":"forward","source":message_id(peer, namespace, id)}),
        changes,
    )
}

fn forward(peer: i64, id: i32, changes: Value) -> Value {
    forward_from(peer, CLOUD, id, changes)
}

fn seed(peer: i64, namespace: i32, id: i32, changes: Value) -> Value {
    merged(
        json!({"peer":peer,"ns":namespace,"id":id,"ts":7000,"author":USER,"text":"source",
            "flags":INCOMING}),
        changes,
    )
}

fn options(names: bool, captions: bool) -> Value {
    json!({"type":"options","names":names,"captions":captions})
}

fn button(title: &str, action: &str) -> Value {
    json!({"title":title,"action":action})
}

#[test]
fn a_forward_header_comes_from_the_original_header_channel_post_or_author() {
    let input = json!({
        "peers":peers(&[
            user(BOT),
            user(FOURTH),
            peer("broadcast", BROADCAST, json!({})),
            peer("group_channel", SUPER, json!({})),
        ]),
        "rows":[
            seed(USER, CLOUD, 5, json!({"forward":{"author":OTHER,"source":BROADCAST,
                "message":message_id(BROADCAST, CLOUD, 9),"date":6000,"signature":"sig"}})),
            seed(BROADCAST, CLOUD, 6, json!({"author":BROADCAST,
                "attributes":[{"type":"signature","text":"writer"}]})),
            seed(SELF, CLOUD, 7, json!({"author":SELF,"flags":0})),
            seed(USER, CLOUD, 8, json!({})),
            seed(SUPER, CLOUD, 9, json!({"author":OTHER})),
        ],
        "actions":[
            enqueue(USER, json!([
                forward(USER, 5, json!({})),
                forward(USER, 8, json!({"correlation":3}))
            ])),
            enqueue(OTHER, json!([forward(BROADCAST, 6, json!({}))])),
            enqueue(BOT, json!([forward(SELF, 7, json!({}))])),
            enqueue(FOURTH, json!([forward(SUPER, 9, json!({}))])),
            enqueue(SELF, json!([forward(USER, 8, json!({}))])),
        ]
    });
    check(
        input,
        vec![
            json!([
                copied(
                    1,
                    json!([info(), source(USER, CLOUD, 5)]),
                    json!([OTHER, BROADCAST, [BROADCAST, CLOUD, 9], 6000, "sig"])
                ),
                copied(
                    2,
                    json!([["info", 0, 3, [], null, true], source(USER, CLOUD, 8)]),
                    json!([USER, null, null, 7000, null])
                ),
            ]),
            json!([copied(
                1,
                json!([info(), source(BROADCAST, CLOUD, 6)]),
                json!([BROADCAST, BROADCAST, [BROADCAST, CLOUD, 6], 7000, "writer"])
            )]),
            json!([copied(
                1,
                json!([info(), source(SELF, CLOUD, 7)]),
                Value::Null
            )]),
            json!([copied(
                1,
                json!([info(), source(SUPER, CLOUD, 9)]),
                json!([OTHER, null, null, 7000, null])
            )]),
            json!([copied(
                1,
                json!([
                    info(),
                    source(USER, CLOUD, 8),
                    ["sourceReference", [USER, CLOUD, 8]]
                ]),
                json!([USER, null, null, 7000, null])
            )]),
        ],
    );
}

#[test]
fn hidden_names_drop_the_header_except_for_widgets_and_hidden_captions_keep_the_entities() {
    let bold = json!({"type":"entities","entities":[{"from":0,"to":2}]});
    let input = json!({
        "peers":peers(&[]),
        "rows":[
            seed(USER, CLOUD, 5, json!({"attributes":[bold],"media":[{"type":"image","id":31}]})),
            seed(USER, CLOUD, 6, json!({"media":[{"type":"widget"}]})),
            seed(USER, CLOUD, 7, json!({"media":[{"type":"contact"}]})),
        ],
        "actions":[enqueue(OTHER, json!([
            forward(USER, 5, json!({"attributes":[options(true, true)]})),
            forward(USER, 6, json!({"attributes":[options(true, true)]})),
            forward(USER, 7, json!({"attributes":[options(true, true)]})),
            forward(USER, 5, json!({"attributes":[options(false, false), options(true, true)]}))
        ]))]
    });
    let hide = json!(["options", true, true]);
    let entities = json!(["entities", [[0, 2, "bold"]]]);
    check(
        input,
        vec![json!([
            with(
                copied(
                    1,
                    json!([info(), source(USER, CLOUD, 5), hide, entities]),
                    Value::Null
                ),
                json!({"text":"","media":[["image",0,31,null]],"tags":257})
            ),
            with(
                copied(
                    2,
                    json!([info(), source(USER, CLOUD, 6), hide]),
                    json!([USER, null, null, 7000, null])
                ),
                json!({"media":[["widget",true]]})
            ),
            with(
                copied(
                    3,
                    json!([info(), source(USER, CLOUD, 7), hide]),
                    Value::Null
                ),
                json!({"media":[["contact"]]})
            ),
            with(
                copied(
                    4,
                    json!([
                        info(),
                        source(USER, CLOUD, 5),
                        ["options", false, false],
                        hide,
                        entities
                    ]),
                    json!([USER, null, null, 7000, null])
                ),
                json!({"media":[["image",0,31,null]],"tags":257})
            ),
        ])],
    );
}

#[test]
fn a_cloud_forward_is_stored_without_the_source_keyboard_even_for_link_buttons() {
    let markup = |rows: Value| json!({"type":"markup","rows":rows});
    let via = json!({"type":"inlineBot","peer":BOT});
    let switch = json!({"title":"ask","action":"switch","forwarded":"ask bot"});
    let input = json!({
        "peers":peers(&[peer("user", BOT, json!({"bot":true}))]),
        "rows":[
            seed(USER, CLOUD, 5, json!({"attributes":[markup(json!([
                [button("go", "url")], [button("login", "auth")]]))]})),
            seed(USER, CLOUD, 6, json!({"attributes":[via, markup(json!([[switch]]))]})),
        ],
        "actions":[enqueue(OTHER, json!([
            forward(USER, 5, json!({})),
            forward(USER, 6, json!({}))
        ]))]
    });
    let header = json!([USER, null, null, 7000, null]);
    check(
        input,
        vec![json!([
            copied(1, json!([info(), source(USER, CLOUD, 5)]), header.clone()),
            copied(
                2,
                json!([info(), source(USER, CLOUD, 6), ["inlineBot", BOT]]),
                header
            ),
        ])],
    );
}

#[test]
fn forwarded_replies_survive_only_with_a_quote_or_inside_the_same_batch() {
    let reply = |id: i32, changes: Value| {
        json!({"attributes":[merged(
            json!({"type":"reply","message":message_id(USER, CLOUD, id)}), changes)]})
    };
    let quote = json!({"text":"q","entities":[]});
    let time = json!({"type":"videoTime","time":12});
    let input = json!({
        "peers":peers(&[]),
        "rows":[
            seed(USER, CLOUD, 5, json!({})),
            seed(USER, CLOUD, 6, reply(5, json!({}))),
            seed(USER, CLOUD, 7, reply(99, json!({}))),
            seed(USER, CLOUD, 8, reply(99, json!({"quote":quote,"isQuote":true,
                "threadMessage":message_id(USER, CLOUD, 44)}))),
        ],
        "actions":[enqueue(OTHER, json!([
            forward(USER, 5, json!({})),
            forward(USER, 6, json!({})),
            forward(USER, 7, json!({"attributes":[time]})),
            forward(USER, 8, json!({}))
        ]))]
    });
    let header = json!([USER, null, null, 7000, null]);
    let stored_quote = json!({"text":"q","offset":null,"entities":[],"media":null,"rich":null});
    check(
        input,
        vec![json!([
            copied(1, json!([info(), source(USER, CLOUD, 5)]), header.clone()),
            copied(
                2,
                json!([
                    info(),
                    source(USER, CLOUD, 6),
                    ["reply", [USER, CLOUD, 5], null, null, false, null]
                ]),
                header.clone()
            ),
            copied(
                3,
                json!([info(), source(USER, CLOUD, 7), ["videoTime", 12]]),
                header.clone()
            ),
            with(
                copied(
                    4,
                    json!([
                        info(),
                        source(USER, CLOUD, 8),
                        [
                            "reply",
                            [USER, CLOUD, 99],
                            [USER, CLOUD, 44],
                            stored_quote,
                            true,
                            null
                        ]
                    ]),
                    header
                ),
                json!({"thread":44})
            ),
        ])],
    );
}

#[test]
fn forwards_take_their_queue_author_and_default_topic_from_the_destination() {
    let scheduled = json!({"type":"schedule","time":2_100_000_000});
    let online = json!({"type":"schedule","time":ONLINE});
    let send_as = json!({"type":"sendAs","peer":OTHER});
    let input = json!({
        "peers":peers(&[
            peer("broadcast", BROADCAST, json!({})),
            peer("group_channel", ANONYMOUS, json!({"anonymous":true})),
            peer("group_channel", FORUM, json!({"forum":true})),
        ]),
        "presences":[{"peer":USER,"until":2_147_483_000}],
        "rows":[seed(USER, CLOUD, 5, json!({}))],
        "actions":[
            enqueue(BROADCAST, json!([
                forward(USER, 5, json!({})),
                forward(USER, 5, json!({"attributes":[scheduled]})),
                forward(USER, 5, json!({"attributes":[{"type":"quick"}]})),
                forward(USER, 5, json!({"attributes":[send_as]}))
            ])),
            enqueue(ANONYMOUS, json!([forward(USER, 5, json!({}))])),
            enqueue(FORUM, json!([
                forward(USER, 5, json!({})),
                forward(USER, 5, json!({"thread":8}))
            ])),
            enqueue(USER, json!([forward(USER, 5, json!({"attributes":[online]}))])),
        ]
    });
    let header = json!([USER, null, null, 7000, null]);
    let origin = source(USER, CLOUD, 5);
    let post = |id: i32, author: i64, attributes: Value| {
        with(
            copied(id, attributes, header.clone()),
            json!({"author":author}),
        )
    };
    check(
        input,
        vec![
            json!([
                post(1, BROADCAST, json!([info(), origin])),
                with(
                    post(
                        1,
                        BROADCAST,
                        json!([info(), origin, ["schedule", 2_100_000_000]])
                    ),
                    json!({"id":[SCHEDULED,1],"ts":2_100_000_000})
                ),
                with(
                    post(1, BROADCAST, json!([info(), origin, ["quick"]])),
                    json!({"id":[QUICK,1],"ts":0})
                ),
                post(2, OTHER, json!([info(), origin, ["sendAs", OTHER]])),
            ]),
            json!([post(1, ANONYMOUS, json!([info(), origin]))]),
            json!([
                with(post(1, SELF, json!([info(), origin])), json!({"thread":1})),
                with(post(2, SELF, json!([info(), origin])), json!({"thread":8})),
            ]),
            json!([post(1, SELF, json!([info(), origin]))]),
        ],
    );
}

#[test]
fn albums_stay_grouped_under_a_new_key_unless_grouping_is_turned_off() {
    let input = json!({
        "peers":peers(&[]),
        "rows":[
            seed(USER, CLOUD, 5, json!({"group":500})),
            seed(USER, CLOUD, 6, json!({"group":500})),
            seed(USER, CLOUD, 7, json!({"group":600})),
            seed(USER, CLOUD, 8, json!({})),
        ],
        "actions":[
            enqueue(OTHER, json!([
                forward(USER, 5, json!({})),
                forward(USER, 6, json!({})),
                forward(USER, 7, json!({})),
                forward(USER, 8, json!({})),
                forward(USER, 5, json!({"grouping":"none"}))
            ])),
            {"op":"local","peer":OTHER,"rekey":true,"items":[
                message("a", json!({"group":5})),
                message("b", json!({}))
            ]},
        ]
    });
    let header = json!([USER, null, null, 7000, null]);
    let album = |id: i32, source_id: i32, group: Value| {
        with(
            copied(
                id,
                json!([info(), source(USER, CLOUD, source_id)]),
                header.clone(),
            ),
            json!({"group":group}),
        )
    };
    let mut actual = run(input);
    for row in actual[1].as_array_mut().unwrap() {
        row["flags"] = Value::Null;
    }
    compare(
        &actual,
        &[
            json!([
                album(1, 5, json!("g0")),
                album(2, 6, json!("g0")),
                album(3, 7, json!("g1")),
                album(4, 8, Value::Null),
                album(5, 5, Value::Null),
            ]),
            json!([
                with(
                    row(LOCAL, 6, "a", json!([info()])),
                    json!({"group":5 + OTHER,"flags":null})
                ),
                with(row(LOCAL, 7, "b", json!([info()])), json!({"flags":null})),
            ]),
        ],
    );
}

#[test]
fn a_forward_into_a_secret_chat_is_a_copy_with_fresh_media_and_the_chat_timer() {
    let bold = json!({"type":"entities","entities":[{"from":0,"to":2}]});
    let input = json!({
        "peers":peers(&[peer("secret", SECRET, json!({"user":USER,"timeout":30}))]),
        "rows":[
            seed(USER, CLOUD, 5, json!({"group":500,"attributes":[bold, {"type":"views"},
                {"type":"signature","text":"s"}, {"type":"spoiler"}],
                "media":[{"type":"file","id":41,"kind":"document"}]})),
            seed(USER, CLOUD, 6, json!({"media":[{"type":"map"}]})),
            seed(USER, CLOUD, 7, json!({"media":[{"type":"action"}]})),
        ],
        "actions":[
            {"op":"local","peer":SECRET,"keepTimers":true,"items":[
                forward(USER, 5, json!({"attributes":[options(true, true)]})),
                forward(USER, 6, json!({})),
                forward(USER, 7, json!({}))
            ]},
        ]
    });
    let copy = |id: i32, text: &str, attributes: Value, media: Value| {
        with(
            row(LOCAL, id, text, attributes),
            json!({"flags":null,"media":media}),
        )
    };
    let timer = json!(["autoremove", 30]);
    check(
        input,
        vec![json!([
            with(
                copy(
                    1,
                    "",
                    json!([info(), timer, ["MediaSpoilerMessageAttribute"]]),
                    json!([["file", 8, "fresh", "message"]])
                ),
                json!({"group":"g0","tags":2})
            ),
            copy(2, "source", json!([info(), timer]), json!([["map", null]])),
            copy(3, "source", json!([info()]), json!([["action"]])),
        ])],
    );
}

#[test]
fn a_forward_out_of_a_secret_chat_is_resent_as_a_new_message() {
    let bold = json!({"type":"entities","entities":[{"from":0,"to":2}]});
    let photo = json!({"attributes":[bold, {"type":"spoiler"}, {"type":"autoremove","timeout":5}],
        "media":[{"type":"image","id":31}]});
    let secret_source = |id: i32, hide: bool| {
        forward_from(
            SECRET,
            SECRET_INCOMING,
            id,
            json!({"attributes":[options(false, hide)]}),
        )
    };
    let input = json!({
        "peers":peers(&[peer("secret", SECRET, json!({"user":USER}))]),
        "rows":[seed(SECRET, SECRET_INCOMING, 5, photo)],
        "actions":[enqueue(OTHER, json!([secret_source(5, false), secret_source(5, true)]))]
    });
    check(
        input,
        vec![json!([
            with(
                row(
                    LOCAL,
                    1,
                    "source",
                    json!([
                        info(),
                        ["entities", [[0, 2, "bold"]]],
                        ["MediaSpoilerMessageAttribute"],
                        ["options", false, false]
                    ])
                ),
                json!({"media":[["image",0,31,null]],"tags":257})
            ),
            with(
                row(
                    LOCAL,
                    2,
                    "",
                    json!([
                        info(),
                        ["MediaSpoilerMessageAttribute"],
                        ["options", false, true]
                    ])
                ),
                json!({"media":[["image",0,31,null]],"tags":257})
            ),
        ])],
    );
}

#[test]
fn forwarded_ephemeral_messages_name_the_bot_and_keep_it_as_the_inline_origin_when_anchored() {
    let via = json!({"type":"inlineBot","peer":OTHER});
    let received = json!({"type":"received","receiver":BOT});
    let input = json!({
        "peers":peers(&[
            peer("user", BOT, json!({"bot":true})),
            peer("group_channel", SUPER, json!({})),
            peer("broadcast", BROADCAST, json!({})),
        ]),
        "rows":[
            seed(SUPER, EPHEMERAL, 5, json!({"author":BOT,"attributes":[via]})),
            seed(SUPER, ANCHORED, 6, json!({"author":BOT})),
            seed(BROADCAST, ANCHORED, 7, json!({"author":SELF,"attributes":[received]})),
            seed(SUPER, ANCHORED, 8, json!({"author":OTHER})),
        ],
        "actions":[
            enqueue(USER, json!([
                forward_from(SUPER, EPHEMERAL, 5, json!({})),
                forward_from(SUPER, ANCHORED, 6, json!({})),
                forward_from(SUPER, ANCHORED, 8, json!({}))
            ])),
            enqueue(OTHER, json!([forward_from(BROADCAST, ANCHORED, 7, json!({}))])),
        ]
    });
    let named = json!(["inlineBot", BOT]);
    check(
        input,
        vec![
            json!([
                copied(
                    1,
                    json!([info(), source(SUPER, EPHEMERAL, 5)]),
                    json!([BOT, null, null, 7000, null])
                ),
                copied(
                    2,
                    json!([info(), source(SUPER, ANCHORED, 6), named]),
                    json!([BOT, null, null, 7000, null])
                ),
                copied(
                    3,
                    json!([info(), source(SUPER, ANCHORED, 8)]),
                    json!([OTHER, null, null, 7000, null])
                ),
            ]),
            json!([copied(
                1,
                json!([info(), source(BROADCAST, ANCHORED, 7), named]),
                json!([BROADCAST, BROADCAST, [BROADCAST, ANCHORED, 7], 7000, null])
            )]),
        ],
    );
}
