use crate::common::batch;
use serde_json::{json, Value};

const SELF: i64 = 1000;
const USER: i64 = 1301;
const BOT: i64 = 1302;
const OTHER: i64 = 1303;
const GROUP: i64 = (1 << 32) | 500;
const CLOUD: i32 = 0;
const LOCAL: i32 = 1;
const EPHEMERAL: i32 = 7;
const WELCOME: i32 = 10;
const UNSENT: u32 = 1;
const INCOMING: u32 = 4;
const SENDING: u32 = 32;

fn normalize(value: &mut Value) {
    match value {
        Value::Array(items) => {
            let random_local = items.len() == 2
                && matches!(items[0].as_i64(), Some(7 | 10))
                && items[1].as_i64().is_some_and(|id| id < 0);
            if random_local {
                items[1] = json!("local");
            }
            for item in items {
                normalize(item);
            }
        }
        Value::Object(fields) => {
            for (key, item) in fields.iter_mut() {
                let recent = item
                    .as_i64()
                    .is_some_and(|ts| (1_700_000_000..2_000_000_000).contains(&ts));
                if key == "ts" && recent {
                    *item = json!("now");
                } else {
                    normalize(item);
                }
            }
        }
        _ => {}
    }
}

fn check(input: Value, expected: Vec<Value>) {
    super::require_linked_backend();
    let mut actual = batch("linked-sendmore_ephemeral", &[input]).pop().unwrap();
    normalize(&mut actual);
    let actual = actual.as_array().unwrap();
    assert_eq!(actual.len(), expected.len(), "{actual:?}");
    for (index, (actual, expected)) in actual.iter().zip(&expected).enumerate() {
        assert_eq!(actual, expected, "action {index}");
    }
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

fn peer(kind: &str, id: i64, changes: Value) -> Value {
    merged(json!({"kind":kind,"id":id}), changes)
}

fn user(id: i64) -> Value {
    peer("user", id, json!({}))
}

fn peers(extra: &[Value]) -> Vec<Value> {
    let mut result = vec![user(SELF), user(USER), user(OTHER)];
    result.extend_from_slice(extra);
    result
}

fn row(namespace: i32, id: Value, text: &str, attributes: Value) -> Value {
    json!({"id":[namespace,id],"ts":"now","flags":UNSENT,"text":text,"thread":null,"author":SELF,
        "group":null,"tags":0,"global":0,"local":0,"forward":null,"unique":true,
        "attributes":attributes,"media":[]})
}

fn info() -> Value {
    json!(["info", 0, null, [], null, true])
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

fn seed(peer: i64, namespace: i32, id: i32, changes: Value) -> Value {
    merged(
        json!({"peer":peer,"ns":namespace,"id":id,"ts":7000,"author":USER,"text":"source",
            "flags":INCOMING}),
        changes,
    )
}

#[test]
fn a_reply_to_an_ephemeral_bot_message_is_stored_as_a_local_ephemeral_send() {
    let reply = |namespace: i32, id: i32| json!({"reply":message_id(GROUP, namespace, id)});
    let input = json!({
        "peers":peers(&[peer("group", GROUP, json!({})), peer("user", BOT, json!({"bot":true}))]),
        "rows":[
            seed(GROUP, EPHEMERAL, 1, json!({"author":BOT})),
            seed(GROUP, EPHEMERAL, 2, json!({"author":SELF,"flags":0,
                "attributes":[{"type":"received","receiver":BOT}]})),
            seed(GROUP, EPHEMERAL, 3, json!({"author":1999})),
        ],
        "actions":[enqueue(GROUP, json!([
            message("before", json!({})),
            message("to bot", merged(reply(EPHEMERAL, 1), json!({"correlation":4,"attributes":[
                {"type":"entities","entities":[{"from":0,"to":2}]},
                {"type":"notify"}, {"type":"spoiler"}
            ]}))),
            message("follow up", reply(EPHEMERAL, 2)),
            message("unknown", reply(EPHEMERAL, 3)),
            message("after", json!({}))
        ]))]
    });
    let send = |text: &str, target: i32, info: Value, extra: Value| {
        let mut attributes = extra.as_array().unwrap().clone();
        attributes.push(info);
        attributes.push(json!(["ephemeral", BOT, true, 0, false]));
        attributes.push(json!([
            "reply",
            [GROUP, EPHEMERAL, target],
            null,
            null,
            false,
            null
        ]));
        with(
            row(EPHEMERAL, json!("local"), text, Value::Array(attributes)),
            json!({"flags":SENDING}),
        )
    };
    check(
        input,
        vec![json!([
            row(LOCAL, json!(1), "before", json!([info()])),
            send(
                "to bot",
                1,
                json!(["info", 0, 4, [], null, true]),
                json!([
                    ["entities", [[0, 2, "bold"]]],
                    ["MediaSpoilerMessageAttribute"]
                ])
            ),
            send("follow up", 2, info(), json!([])),
            null,
            row(LOCAL, json!(2), "after", json!([info()])),
        ])],
    );
}

#[test]
fn an_explicit_ephemeral_request_keeps_quotes_voice_consumption_and_media() {
    let ephemeral = json!({"type":"ephemeral","bot":BOT});
    let asked = |text: &str, changes: Value| {
        message(text, merged(json!({"attributes":[ephemeral]}), changes))
    };
    let rich_media = json!({"media":[{"type":"image","id":31}]});
    let input = json!({
        "peers":peers(&[peer("group", GROUP, json!({})), peer("user", BOT, json!({"bot":true}))]),
        "rows":[
            seed(OTHER, CLOUD, 5, merged(rich_media, json!({"text":"cross","thread":3,
                "attributes":[{"type":"entities","entities":[{"from":0,"to":2}]}]}))),
            seed(OTHER, CLOUD, 6, json!({"text":"","attributes":[{"type":"rich","text":"page"}]})),
        ],
        "actions":[enqueue(GROUP, json!([
            asked("quoted", json!({"reply":message_id(OTHER, CLOUD, 5)})),
            asked("rich", json!({"reply":message_id(OTHER, CLOUD, 6)})),
            asked("local", json!({"reply":message_id(GROUP, LOCAL, 9)})),
            asked("voice", json!({"media":{"type":"file","id":41,"kind":"voice"},
                "inline":[{"type":"file","id":42,"kind":"sticker"}]}))
        ]))]
    });
    let send = |text: &str, extra: Value| {
        let mut attributes = vec![info(), json!(["ephemeral", BOT, true, 0, false])];
        attributes.extend(extra.as_array().unwrap().clone());
        with(
            row(EPHEMERAL, json!("local"), text, Value::Array(attributes)),
            json!({"flags":SENDING}),
        )
    };
    let quote = |text: &str, entities: Value, offset: Value, media: Value, rich: Value| json!({"text":text,"offset":offset,"entities":entities,"media":media,"rich":rich});
    check(
        input,
        vec![json!([
            send(
                "quoted",
                json!([[
                    "reply",
                    [OTHER, CLOUD, 5],
                    [OTHER, CLOUD, 3],
                    quote(
                        "cross",
                        json!([[0, 2, "bold"]]),
                        Value::Null,
                        json!(["image", 0, 31, null]),
                        Value::Null
                    ),
                    false,
                    null
                ]])
            ),
            send(
                "rich",
                json!([[
                    "reply",
                    [OTHER, CLOUD, 6],
                    null,
                    quote("page", json!([]), json!(0), Value::Null, json!(["page"])),
                    false,
                    null
                ]])
            ),
            send("local", json!([])),
            with(
                send("voice", json!([["consumable", false]])),
                json!({"media":[["file",5,41,null]]})
            ),
        ])],
    );
}

#[test]
fn welcome_templates_are_stored_as_incoming_ephemeral_sends_from_the_chat() {
    let input = json!({
        "peers":peers(&[peer("group", GROUP, json!({}))]),
        "actions":[
            {"op":"welcome","peer":GROUP,"items":[
                message("hello", json!({})),
                {"kind":"forward","source":message_id(USER, CLOUD, 1)}
            ]},
            {"op":"welcome","peer":USER + 500,"items":[message("nobody", json!({}))]},
        ]
    });
    check(
        input,
        vec![
            json!([
                with(
                    row(
                        WELCOME,
                        json!("local"),
                        "hello",
                        json!([info(), ["ephemeral", GROUP, true, 0, true]])
                    ),
                    json!({"flags":SENDING | INCOMING,"author":GROUP})
                ),
                null
            ]),
            json!([null]),
        ],
    );
}

fn content_attributes() -> Vec<Value> {
    vec![
        json!({"type":"entities","entities":[{"from":0,"to":2}]}),
        json!({"type":"rich","text":"page"}),
        json!({"type":"inlineBot","peer":BOT}),
        json!({"type":"content"}),
        json!({"type":"markup","rows":[[{"title":"go","action":"url"}]]}),
        json!({"type":"context"}),
        json!({"type":"stickers"}),
        json!({"type":"emojiQuery"}),
        json!({"type":"spoiler"}),
        json!({"type":"webpage"}),
        json!({"type":"invert"}),
        json!({"type":"videoTime","time":4}),
    ]
}

fn delivery_attributes() -> Vec<Value> {
    vec![
        json!({"type":"autoremove","timeout":15}),
        json!({"type":"notify"}),
        json!({"type":"options","names":true,"captions":false}),
        json!({"type":"sendAs","peer":OTHER}),
        json!({"type":"effect"}),
        json!({"type":"stars","value":6}),
        json!({"type":"suggested"}),
    ]
}

#[test]
fn an_ephemeral_send_keeps_only_what_the_bot_can_render() {
    let mut attributes = content_attributes();
    attributes.extend(delivery_attributes());
    attributes.push(json!({"type":"ephemeral","bot":BOT}));
    let input = json!({
        "peers":peers(&[peer("group", GROUP, json!({})), peer("user", BOT, json!({"bot":true}))]),
        "actions":[enqueue(GROUP, json!([message("all", json!({"attributes":attributes}))]))]
    });
    check(
        input,
        vec![json!([with(
            row(
                EPHEMERAL,
                json!("local"),
                "all",
                json!([
                    ["entities", [[0, 2, "bold"]]],
                    ["RichTextMessageAttribute"],
                    ["EmbeddedMediaStickersMessageAttribute"],
                    ["EmojiSearchQueryMessageAttribute"],
                    ["MediaSpoilerMessageAttribute"],
                    ["WebpagePreviewMessageAttribute"],
                    ["InvertMediaMessageAttribute"],
                    ["videoTime", 4],
                    info(),
                    ["ephemeral", BOT, true, 0, false]
                ])
            ),
            json!({"flags":SENDING})
        )])],
    );
}

#[test]
fn an_ephemeral_send_is_refused_for_an_unknown_bot_and_drops_unusable_reply_details() {
    let asked = |text: &str, bot: i64, reply: Value| {
        message(
            text,
            json!({"attributes":[{"type":"ephemeral","bot":bot}],"reply":reply}),
        )
    };
    let input = json!({
        "peers":peers(&[peer("group", GROUP, json!({})), peer("user", BOT, json!({"bot":true}))]),
        "rows":[seed(OTHER, CLOUD, 5, json!({"text":"card","media":[{"type":"contact"}]}))],
        "actions":[enqueue(GROUP, json!([
            asked("unknown bot", 1999, Value::Null),
            asked("negative", BOT, message_id(GROUP, EPHEMERAL, -4)),
            asked("contact", BOT, message_id(OTHER, CLOUD, 5))
        ]))]
    });
    let send = |text: &str, extra: Value| {
        let mut attributes = vec![info(), json!(["ephemeral", BOT, true, 0, false])];
        attributes.extend(extra.as_array().unwrap().clone());
        with(
            row(EPHEMERAL, json!("local"), text, Value::Array(attributes)),
            json!({"flags":SENDING}),
        )
    };
    let quote = json!({"text":"card","offset":null,"entities":[],"media":null,"rich":null});
    check(
        input,
        vec![json!([
            null,
            send("negative", json!([])),
            send(
                "contact",
                json!([["reply", [OTHER, CLOUD, 5], null, quote, false, null]])
            ),
        ])],
    );
}
