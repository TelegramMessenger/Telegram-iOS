use crate::common::batch;
use serde_json::{json, Value};

const SELF: i64 = 1000;
const USER: i64 = 1301;
const BOT: i64 = 1302;
const OTHER: i64 = 1303;
const GROUP: i64 = (1 << 32) | 500;
const MEMBER: i64 = (2 << 32) | 601;
const CREATOR: i64 = (2 << 32) | 602;
const ADMIN: i64 = (2 << 32) | 603;
const CLOUD: i32 = 0;
const LOCAL: i32 = 1;
const SCHEDULED: i32 = 4;
const EPHEMERAL: i32 = 7;
const WELCOME: i32 = 10;
const UNSENT: u32 = 1;
const FAILED: u32 = 2;
const INCOMING: u32 = 4;
const SENDING: u32 = 32;
const ONLINE: i32 = 0x7ffffffe;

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
    let mut actual = batch("linked-sendmore_resend", &[input]).pop().unwrap();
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

fn transformed() -> Value {
    json!(["info", 1, null, [], null, true])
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

fn failed(peer: i64, id: i32, text: &str, attributes: Value) -> Value {
    seed(
        peer,
        LOCAL,
        id,
        json!({"author":SELF,"flags":FAILED,"text":text,"attributes":attributes}),
    )
}

#[test]
fn resending_rebuilds_the_request_from_the_failed_message_and_removes_it() {
    let failed_attributes = json!([
        {"type":"info"},
        {"type":"entities","entities":[{"from":0,"to":2}]},
        {"type":"reply","message":message_id(USER, CLOUD, 5),
            "quote":{"text":"q","entities":[]},"isQuote":true},
        {"type":"autoclear","timeout":9},
        {"type":"autoremove","timeout":77},
        {"type":"stars","value":3}
    ]);
    let story = json!([{"type":"story","peer":OTHER,"id":12}]);
    let forwarded = json!([{"type":"source","message":message_id(USER, CLOUD, 6)}]);
    let input = json!({
        "peers":peers(&[peer("user", BOT, json!({"requireStars":true}))]),
        "cached":[{"peer":BOT,"kind":"user","stars":25}],
        "rows":[
            seed(USER, CLOUD, 5, json!({})),
            seed(USER, CLOUD, 6, json!({"text":"original"})),
            merged(failed(BOT, 101, "again", failed_attributes), json!({"thread":8})),
            failed(BOT, 102, "answer", story),
            failed(BOT, 103, "relayed", forwarded),
            seed(BOT, CLOUD, 4, json!({"text":"incoming","flags":INCOMING | FAILED})),
        ],
        "actions":[
            {"op":"resend","ids":[
                message_id(BOT, LOCAL, 101), message_id(BOT, LOCAL, 102), message_id(BOT, LOCAL, 103),
                message_id(BOT, CLOUD, 4), message_id(BOT, LOCAL, 199)
            ]},
            {"op":"dump","peer":BOT,"namespaces":[CLOUD, LOCAL]},
        ]
    });
    let quote = json!({"text":"q","offset":null,"entities":[],"media":null,"rich":null});
    let stars = json!(["stars", 25]);
    check(
        input,
        vec![
            json!(true),
            json!([
                with(
                    row(CLOUD, json!(4), "incoming", json!([])),
                    json!({"ts":7000,"flags":INCOMING | FAILED,"author":USER,"unique":false})
                ),
                with(
                    row(
                        LOCAL,
                        json!(1),
                        "again",
                        json!([
                            ["info", 0, null, [[3, 4]], null, true],
                            ["entities", [[0, 2, "bold"]]],
                            ["autoclear", 9],
                            stars,
                            ["reply", [USER, CLOUD, 5], null, quote, true, null]
                        ])
                    ),
                    json!({"thread":8})
                ),
                row(
                    LOCAL,
                    json!(2),
                    "answer",
                    json!([info(), stars, ["story", OTHER, 12]])
                ),
                with(
                    row(
                        LOCAL,
                        json!(3),
                        "original",
                        json!([info(), ["source", [USER, CLOUD, 6]], stars])
                    ),
                    json!({"forward":[USER, null, null, 7000, null]})
                ),
            ]),
        ],
    );
}

#[test]
fn resending_in_a_paid_channel_charges_members_but_not_admins() {
    let channel =
        |id: i64, extra: Value| peer("group_channel", id, merged(json!({"stars":7}), extra));
    let input = json!({
        "peers":peers(&[
            channel(MEMBER, json!({})),
            channel(CREATOR, json!({"creator":true})),
            channel(ADMIN, json!({"admin":true})),
        ]),
        "rows":[
            failed(MEMBER, 101, "m", json!([])),
            failed(CREATOR, 101, "c", json!([])),
            failed(ADMIN, 101, "a", json!([])),
        ],
        "actions":[
            {"op":"resend","ids":[
                message_id(MEMBER, LOCAL, 101), message_id(CREATOR, LOCAL, 101),
                message_id(ADMIN, LOCAL, 101)
            ]},
            {"op":"dump","peer":MEMBER,"namespaces":[LOCAL]},
            {"op":"dump","peer":CREATOR,"namespaces":[LOCAL]},
            {"op":"dump","peer":ADMIN,"namespaces":[LOCAL]},
        ]
    });
    check(
        input,
        vec![
            json!(true),
            json!([row(LOCAL, json!(1), "m", json!([info(), ["stars", 7]]))]),
            json!([row(LOCAL, json!(1), "c", json!([info()]))]),
            json!([row(LOCAL, json!(1), "a", json!([info()]))]),
        ],
    );
}

fn transform_input(mode: &str, items: Value) -> Value {
    json!({"transform":mode,"peers":peers(&[]),"actions":[enqueue(USER, items)]})
}

fn picture() -> Value {
    json!({"media":{"type":"image","id":5}})
}

fn original(id: i32, attributes: Value) -> Value {
    with(
        row(LOCAL, json!(id), "pic", attributes),
        json!({"media":[["image",0,5,null]],"tags":257}),
    )
}

#[test]
fn a_media_transform_replaces_the_media_and_marks_only_replaced_messages() {
    check(
        transform_input(
            "replace",
            json!([message("pic", picture()), message("text", json!({}))]),
        ),
        vec![json!([
            with(
                row(
                    LOCAL,
                    json!(1),
                    "pic",
                    json!([["info", 1, null, [], "savedGif", true]])
                ),
                json!({"media":[["image",0,999,"savedGif"]],"tags":257})
            ),
            row(LOCAL, json!(2), "text", json!([info()])),
        ])],
    );
    check(
        transform_input("replace", json!([message("text", json!({}))])),
        vec![json!([row(
            LOCAL,
            json!(1),
            "text",
            json!([transformed()])
        )])],
    );
}

#[test]
fn a_declined_or_stalled_transform_keeps_the_original_media() {
    for mode in ["decline", "stall"] {
        check(
            transform_input(mode, json!([message("pic", picture())])),
            vec![json!([original(1, json!([info()]))])],
        );
    }
}

#[test]
fn only_a_batch_scheduled_for_a_fixed_time_skips_the_media_transform() {
    let timed = |time: i32| {
        message(
            "text",
            json!({"attributes":[{"type":"schedule","time":time}]}),
        )
    };
    check(
        transform_input("replace", json!([timed(2_100_000_000)])),
        vec![json!([with(
            row(
                SCHEDULED,
                json!(1),
                "text",
                json!([info(), ["schedule", 2_100_000_000]])
            ),
            json!({"ts":2_100_000_000})
        )])],
    );
    check(
        transform_input("replace", json!([timed(ONLINE)])),
        vec![json!([with(
            row(
                SCHEDULED,
                json!(1),
                "text",
                json!([transformed(), ["schedule", ONLINE]])
            ),
            json!({"ts":ONLINE})
        )])],
    );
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

#[test]
fn sending_to_a_suspicious_user_clears_the_report_panel_and_lists_the_chat() {
    let state = json!({"op":"peerState","peer":USER});
    let scheduled = message(
        "later",
        json!({"attributes":[{"type":"schedule","time":2_100_000_000}]}),
    );
    let input = json!({
        "peers":peers(&[]),
        "cached":[{"peer":USER,"kind":"user","settings":11}],
        "actions":[
            state,
            enqueue(USER, json!([scheduled])),
            state,
            enqueue(USER, json!([message("now", json!({}))])),
            state,
        ]
    });
    check(
        input,
        vec![
            json!([11, false]),
            json!([with(
                row(
                    SCHEDULED,
                    json!(1),
                    "later",
                    json!([info(), ["schedule", 2_100_000_000]])
                ),
                json!({"ts":2_100_000_000})
            )]),
            json!([11, true]),
            json!([row(LOCAL, json!(1), "now", json!([info()]))]),
            json!([1, true]),
        ],
    );
}
