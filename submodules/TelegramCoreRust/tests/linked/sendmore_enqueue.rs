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
const SECRET: i64 = (3 << 32) | 40;
const CLOUD: i32 = 0;
const LOCAL: i32 = 1;
const SCHEDULED: i32 = 4;
const QUICK: i32 = 6;
const EPHEMERAL: i32 = 7;
const WELCOME: i32 = 10;
const UNSENT: u32 = 1;
const INCOMING: u32 = 4;
const SENDING: u32 = 32;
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

fn run(input: Value) -> Value {
    super::require_linked_backend();
    let mut actual = batch("linked-sendmore_enqueue", &[input]).pop().unwrap();
    normalize(&mut actual, &mut Vec::new());
    actual
}

fn check(input: Value, expected: Vec<Value>) {
    let actual = run(input);
    let actual = actual.as_array().unwrap();
    assert_eq!(actual.len(), expected.len(), "{actual:?}");
    for (index, (actual, expected)) in actual.iter().zip(&expected).enumerate() {
        assert_eq!(actual, expected, "action {index}");
    }
}

fn user(id: i64) -> Value {
    json!({"kind":"user","id":id})
}

fn peers(extra: &[Value]) -> Vec<Value> {
    let mut result = vec![user(SELF), user(USER)];
    result.extend_from_slice(extra);
    result
}

fn secret_row(id: i32, text: &str, attributes: Value) -> Value {
    with(row(LOCAL, id, text, attributes), json!({"flags":null}))
}

fn row(namespace: i32, id: i32, text: &str, attributes: Value) -> Value {
    json!({"id":[namespace,id],"ts":"now","flags":UNSENT,"text":text,"thread":null,"author":SELF,
        "group":null,"tags":0,"global":0,"local":0,"forward":null,"unique":true,
        "attributes":attributes,"media":[]})
}

fn with(mut base: Value, changes: Value) -> Value {
    for (key, value) in changes.as_object().unwrap() {
        assert!(base.get(key).is_some(), "unknown row field {key}");
        base[key] = value.clone();
    }
    base
}

fn info() -> Value {
    json!(["info", 0, null, [], null, true])
}

fn partial_info(partial: &str) -> Value {
    json!(["info", 0, null, [], partial, true])
}

fn enqueue(peer: i64, items: Value) -> Value {
    json!({"op":"enqueue","peer":peer,"items":items})
}

fn message(text: &str) -> Value {
    json!({"kind":"message","text":text})
}

fn item(text: &str, changes: Value) -> Value {
    let mut value = message(text);
    for (key, change) in changes.as_object().unwrap() {
        value[key] = change.clone();
    }
    value
}

fn forward(peer: i64, id: i32, changes: Value) -> Value {
    let mut value = json!({"kind":"forward","source":{"peer":peer,"ns":CLOUD,"id":id}});
    for (key, change) in changes.as_object().unwrap() {
        value[key] = change.clone();
    }
    value
}

fn seed(peer: i64, namespace: i32, id: i32, changes: Value) -> Value {
    let mut value = json!({"peer":peer,"ns":namespace,"id":id,"ts":7000,"author":USER,"text":"source",
        "flags":INCOMING});
    for (key, change) in changes.as_object().unwrap() {
        value[key] = change.clone();
    }
    value
}

fn bold() -> Value {
    json!({"type":"entities","entities":[{"from":0,"to":2}]})
}

#[test]
fn reply_subjects_keep_their_stored_keys_and_flatten_rich_quotes() {
    let photo = json!({"type":"image","id":5});
    let quote = json!({"text":"cited","offset":3,"entities":[{"from":0,"to":2}],"media":photo,
        "rich":["ci","ted"]});
    let bold_row = json!([[0, 2, "bold"]]);
    let full = json!({"text":"cited","offset":3,"entities":bold_row,"media":["image",0,5,null],
        "rich":["ci","ted"]});
    let plain = json!({"text":"cited","offset":null,"entities":[],"media":null,"rich":null});
    let variants = json!([
        {"text":"a"},
        {"text":"b"},
        {"text":"a","offset":1},
        {"text":"a","entities":[{"from":0,"to":1}]},
        {"text":"a","rich":["a"]},
        {"text":"a","media":{"type":"image","id":5}},
        {"text":"a","media":{"type":"image","id":6}}
    ]);
    let matrix = (0..7)
        .map(|left| (0..7).map(|right| left == right).collect::<Vec<_>>())
        .collect::<Vec<_>>();
    let codec = |fields: Value| {
        let mut value = fields;
        value["op"] = json!("codec");
        value
    };
    let stored = json!({"t":"","e":[]});
    let resent = |is_quote: bool| {
        codec(json!({"kind":"resent","attribute":{"type":"reply",
            "message":{"peer":USER,"ns":CLOUD,"id":9},"quote":{"text":"cited"},"isQuote":is_quote,"todo":4}}))
    };
    check(
        json!({"actions":[
            codec(json!({"kind":"inner","json":{"t":0,"v":4}})),
            codec(json!({"kind":"inner","json":{"t":1,"v":"AQID"}})),
            codec(json!({"kind":"inner","json":{"t":7,"v":8}})),
            codec(json!({"kind":"quote","quote":quote})),
            codec(json!({"kind":"quote","quote":{"text":"cited"}})),
            codec(json!({"kind":"quote","quote":{"text":"","rich":["ci","ted"]}})),
            codec(json!({"kind":"quote","quote":{"text":"","entities":[{"from":1,"to":3}],"rich":["ci"]}})),
            codec(json!({"kind":"stored","json":stored,"fragments":["ol","d"],"key":"f"})),
            codec(json!({"kind":"stored","json":stored,"fragments":["ol","d"],"key":"r"})),
            codec(json!({"kind":"equal","quotes":variants})),
            resent(true),
            resent(false),
        ]}),
        vec![
            json!({"t":0,"v":4}),
            json!({"t":1,"v":"AQID"}),
            json!({"t":0,"v":8}),
            json!([full, ["e", "m", "o", "r", "t"], full, true]),
            json!([plain, ["e", "t"], plain, true]),
            json!([
                {"text":"ci\nted","offset":null,"entities":[[3,6,"bold"]],"media":null,"rich":["ci","ted"]},
                ["e","r","t"],
                {"text":"ci\nted","offset":null,"entities":[[3,6,"bold"]],"media":null,"rich":["ci","ted"]},
                true
            ]),
            json!([
                {"text":"ci","offset":null,"entities":[[1,3,"bold"]],"media":null,"rich":["ci"]},
                ["e","r","t"],
                {"text":"ci","offset":null,"entities":[[1,3,"bold"]],"media":null,"rich":["ci"]},
                true
            ]),
            json!({"text":"ol\nd","offset":null,"entities":[],"media":null,"rich":["ol","d"]}),
            json!({"text":"","offset":null,"entities":[],"media":null,"rich":null}),
            json!(matrix),
            json!([
                [USER, CLOUD, 9],
                {"text":"cited","offset":null,"entities":[],"media":null,"rich":null},
                true,
                true
            ]),
            json!([[USER, CLOUD, 9], null, true, true]),
        ],
    );
}

#[test]
fn builder_copies_change_one_field_and_leave_forwards_without_reply_or_grouping() {
    let other = json!({"peer":USER,"ns":EPHEMERAL,"id":3});
    let original = json!({"kind":"message","text":"t","thread":2,"reply":{"peer":USER,"ns":CLOUD,"id":1},
        "story":{"peer":USER,"id":7},"group":10,"correlation":11,"attributes":[{"type":"spoiler"}]});
    let codec = |value: Value| json!({"op":"codec","kind":"with","item":value,"reply":other});
    let spoiler = json!(["MediaSpoilerMessageAttribute"]);
    let inverted = json!([
        "MediaSpoilerMessageAttribute",
        "InvertMediaMessageAttribute"
    ]);
    let summary =
        |thread: i64, reply: Value, story: i32, group: i64, correlation: i64, attributes: Value| {
            let unroutable = if reply[1] == json!(EPHEMERAL) {
                reply.clone()
            } else {
                Value::Null
            };
            let attributes = attributes
                .as_array()
                .unwrap()
                .iter()
                .map(|name| json!([name]))
                .collect::<Vec<_>>();
            json!([
                "message",
                "t",
                null,
                thread,
                reply,
                story,
                group,
                correlation,
                attributes,
                unroutable
            ])
        };
    let first = json!([USER, CLOUD, 1]);
    let replaced = json!([USER, EPHEMERAL, 3]);
    let source = json!([USER, CLOUD, 5]);
    let forwarded = |thread: Value, correlation: Value, attributes: Value| {
        json!([
            "forward",
            source,
            thread,
            true,
            null,
            correlation,
            attributes,
            null
        ])
    };
    let none = json!([]);
    let invert = json!([["InvertMediaMessageAttribute"]]);
    check(
        json!({"actions":[codec(original), codec(forward(USER, 5, json!({"thread":2,"correlation":11})))]}),
        vec![
            json!([
                summary(2, first.clone(), 7, 10, 11, spoiler.clone()),
                summary(2, replaced, 7, 10, 11, spoiler.clone()),
                summary(2, first.clone(), 44, 10, 11, spoiler.clone()),
                summary(2, first.clone(), 7, 10, 11, inverted),
                summary(2, first.clone(), 7, 11, 11, spoiler.clone()),
                summary(2, first.clone(), 7, 10, 55, spoiler.clone()),
                summary(66, first, 7, 10, 11, spoiler),
            ]),
            json!([
                forwarded(json!(2), json!(11), none.clone()),
                forwarded(json!(2), json!(11), none.clone()),
                forwarded(json!(2), json!(11), none.clone()),
                forwarded(json!(2), json!(11), invert),
                forwarded(json!(2), json!(11), none.clone()),
                forwarded(json!(2), json!(55), none.clone()),
                forwarded(json!(66), json!(11), none),
            ]),
        ],
    );
}

fn every_requested_attribute() -> Value {
    json!([
        bold(),
        {"type":"rich","text":"r"},
        {"type":"inlineBot","peer":BOT},
        {"type":"info"},
        {"type":"content"},
        {"type":"context"},
        {"type":"autoremove","timeout":15},
        {"type":"notify"},
        {"type":"stickers"},
        {"type":"emojiQuery"},
        {"type":"options","names":true,"captions":false},
        {"type":"spoiler"},
        {"type":"webpage"},
        {"type":"invert"},
        {"type":"effect"},
        {"type":"videoTime","time":4},
        {"type":"stars","value":6},
        {"type":"suggested"},
        {"type":"derived","keys":["summary","dualRoundVideo"]},
        {"type":"signature","text":"sig"},
        {"type":"views"},
        {"type":"consumable"},
        {"type":"source","message":{"peer":OTHER,"ns":CLOUD,"id":1}},
        {"type":"derived","keys":["summary"]},
        {"type":"markup","rows":[[{"title":"go","action":"url"}]]}
    ])
}

fn stored_requested(timer: Value, tail: Value) -> Value {
    let mut attributes = vec![
        info(),
        json!(["entities", [[0, 2, "bold"]]]),
        json!(["RichTextMessageAttribute"]),
        json!(["inlineBot", BOT]),
        json!(["OutgoingContentInfoMessageAttribute"]),
        json!(["OutgoingChatContextResultMessageAttribute"]),
        timer,
        json!(["notify", 1]),
        json!(["EmbeddedMediaStickersMessageAttribute"]),
        json!(["EmojiSearchQueryMessageAttribute"]),
        json!(["options", true, false]),
        json!(["MediaSpoilerMessageAttribute"]),
        json!(["WebpagePreviewMessageAttribute"]),
        json!(["InvertMediaMessageAttribute"]),
        json!(["EffectMessageAttribute"]),
        json!(["videoTime", 4]),
        json!(["stars", 6]),
        json!(["SuggestedPostMessageAttribute"]),
        json!(["derived", ["dualRoundVideo"]]),
        json!(["markup", [[["go", "url"]]], "p"]),
    ];
    attributes.extend(tail.as_array().unwrap().iter().cloned());
    Value::Array(attributes)
}

#[test]
fn outgoing_attributes_are_filtered_in_order_and_timers_depend_on_the_chat_kind() {
    let input = json!({
        "peers":peers(&[json!({"kind":"secret","id":SECRET,"user":USER,"timeout":30})]),
        "cached":[{"peer":USER,"kind":"user","autoremove":86400}],
        "actions":[
            enqueue(USER, json!([item("ab", json!({"attributes":every_requested_attribute()}))])),
            enqueue(SECRET, json!([
                item("ab", json!({"attributes":every_requested_attribute()})),
                item("plain", json!({})),
                item("shot", json!({"media":{"type":"action"}}))
            ])),
        ]
    });
    check(
        input,
        vec![
            json!([with(
                row(
                    LOCAL,
                    1,
                    "ab",
                    stored_requested(json!(["autoclear", 15]), json!([["autoremove", 86400]]))
                ),
                json!({})
            )]),
            json!([
                secret_row(
                    1,
                    "ab",
                    stored_requested(json!(["autoremove", 15]), json!([]))
                ),
                secret_row(2, "plain", json!([info(), ["autoremove", 30]])),
                with(
                    secret_row(3, "shot", json!([info()])),
                    json!({"media":[["action"]]})
                ),
            ]),
        ],
    );
}

#[test]
fn media_references_decide_partial_references_consumption_tags_and_live_location() {
    let media = |value: Value| item("", json!({"media":value}));
    let input = json!({
        "peers":peers(&[]),
        "actions":[
            enqueue(USER, json!([
                media(json!({"type":"file","id":11,"kind":"voice","reference":"gif"})),
                media(json!({"type":"file","id":12,"kind":"instant"})),
                media(json!({"type":"file","id":13,"reference":"sticker"})),
                media(json!({"type":"file","id":14,"partial":true,"reference":"gif"})),
                media(json!({"type":"image","id":15,"reference":"gif"})),
                media(json!({"type":"image","id":16,"partial":true,"reference":"gif"})),
                media(json!({"type":"map","live":60})),
                media(json!({"type":"map"})),
                media(json!({"type":"contact","reference":"gif"}))
            ])),
        ]
    });
    let consumable = json!(["consumable", false]);
    let stored = |id: i32, info: Value, extra: Option<&Value>, tags: u32, media: Value| {
        let mut attributes = vec![info];
        attributes.extend(extra.cloned());
        with(
            row(LOCAL, id, "", Value::Array(attributes)),
            json!({"tags":tags,"media":[media]}),
        )
    };
    let mut live = stored(7, info(), None, 64, json!(["map", 60]));
    live["local"] = json!(1);
    check(
        input,
        vec![json!([
            stored(
                1,
                partial_info("savedGif"),
                Some(&consumable),
                16,
                json!(["file", 5, 11, "savedGif"])
            ),
            stored(
                2,
                info(),
                Some(&consumable),
                16,
                json!(["file", 5, 12, null])
            ),
            stored(
                3,
                partial_info("savedSticker"),
                None,
                2,
                json!(["file", 5, 13, "savedSticker"])
            ),
            stored(
                4,
                partial_info("savedGif"),
                None,
                2,
                json!(["file", 5, 14, "savedSticker"])
            ),
            stored(
                5,
                partial_info("savedGif"),
                None,
                257,
                json!(["image", 0, 15, "savedGif"])
            ),
            stored(
                6,
                partial_info("savedGif"),
                None,
                257,
                json!(["image", 0, 16, "recentSticker"])
            ),
            live,
            stored(8, info(), None, 0, json!(["map", null])),
            stored(9, partial_info("savedGif"), None, 0, json!(["contact"])),
        ])],
    );
}

#[test]
fn sent_text_records_recent_emoji_custom_emoji_and_hashtags() {
    let entities = json!([
        {"from":0,"to":4,"type":"hashtag"},
        {"from":5,"to":6,"type":"hashtag"},
        {"from":7,"to":40,"type":"hashtag"},
        {"from":0,"to":1,"type":"emoji","file":21},
        {"from":1,"to":2,"type":"emoji","file":22},
        {"from":2,"to":3,"type":"emoji","file":23}
    ]);
    let input = json!({
        "peers":peers(&[]),
        "media":[{"type":"file","id":22,"kind":"sticker"}],
        "actions":[
            enqueue(USER, json!([
                item("#tag # #end 😀 😀 🎉", json!({"entities":entities,"inline":[{"id":21,"kind":"sticker"}],
                    "correlation":5,"bubble":[9]}))
            ])),
            {"op":"recent"},
        ]
    });
    check(
        input,
        vec![
            json!([with(
                row(
                    LOCAL,
                    1,
                    "#tag # #end 😀 😀 🎉",
                    json!([
                        ["info", 0, 5, [[1, 9]], null, true],
                        [
                            "entities",
                            [
                                [0, 4, "hashtag"],
                                [5, 6, "hashtag"],
                                [7, 40, "hashtag"],
                                [0, 1, "emoji:21"],
                                [1, 2, "emoji:22"],
                                [2, 3, "emoji:23"]
                            ]
                        ]
                    ])
                ),
                json!({})
            )]),
            json!([[22, 21, "🎉", "😀"], ["tag # #end 😀 😀 🎉", "tag"]]),
        ],
    );
}

fn source_rows() -> Vec<Value> {
    vec![
        seed(
            OTHER,
            CLOUD,
            5,
            json!({"author":OTHER,"text":"cross","attributes":[bold()],
            "media":[{"type":"image","id":31}]}),
        ),
        seed(
            OTHER,
            CLOUD,
            6,
            json!({"author":OTHER,"text":"act","media":[{"type":"action"}]}),
        ),
        seed(
            OTHER,
            LOCAL,
            7,
            json!({"author":SELF,"text":"unsent","flags":UNSENT}),
        ),
    ]
}

#[test]
fn a_secret_chat_reply_to_another_chat_first_copies_the_replied_message_and_shifts_the_returned_ids(
) {
    let reply = |namespace: i32, id: i32| {
        item(
            "reply",
            json!({"reply":{"peer":OTHER,"ns":namespace,"id":id},"attributes":[{"type":"spoiler"}]}),
        )
    };
    let mut users = peers(&[json!({"kind":"secret","id":SECRET,"user":USER,"timeout":30})]);
    users.push(user(OTHER));
    let input = json!({
        "peers":users,
        "rows":source_rows(),
        "actions":[
            enqueue(SECRET, json!([reply(CLOUD, 5), reply(CLOUD, 6), reply(LOCAL, 7)])),
            {"op":"dump","peer":SECRET,"namespaces":[LOCAL]},
        ]
    });
    let copy = with(
        secret_row(
            1,
            "cross",
            json!([
                ["info", 1, null, [], null, true],
                ["autoremove", 30],
                ["entities", [[0, 2, "bold"]]]
            ]),
        ),
        json!({"media":[["image",7,"fresh","message"]]}),
    );
    let answer = |id: i32, source: i32, namespace: i32, quote: Value| {
        secret_row(
            id,
            "reply",
            json!([
                info(),
                ["MediaSpoilerMessageAttribute"],
                ["autoremove", 30],
                [
                    "reply",
                    [OTHER, namespace, source],
                    null,
                    quote,
                    false,
                    null
                ]
            ]),
        )
    };
    let quote = |text: &str, entities: Value, media: Value| json!({"text":text,"offset":null,"entities":entities,"media":media,"rich":null});
    let first = answer(
        2,
        5,
        CLOUD,
        quote(
            "cross",
            json!([[0, 2, "bold"]]),
            json!(["image", 0, 31, null]),
        ),
    );
    let second = answer(3, 6, CLOUD, quote("act", json!([]), Value::Null));
    let third = answer(4, 7, LOCAL, quote("unsent", json!([]), Value::Null));
    check(
        input,
        vec![
            json!([copy.clone(), first.clone(), second.clone()]),
            json!([copy, first, second, third]),
        ],
    );
}

#[test]
fn cross_chat_replies_store_a_display_quote_and_follow_the_replied_thread() {
    let reply = |peer: i64, id: i32| item("r", json!({"reply":{"peer":peer,"ns":CLOUD,"id":id}}));
    let reply_row = |peer: i64, id: i32, thread: Value, quote: Value| {
        json!(["reply", [peer, CLOUD, id], thread, quote, false, null])
    };
    let mut rows = source_rows();
    rows.push(seed(
        OTHER,
        CLOUD,
        8,
        json!({"author":OTHER,"text":"","attributes":[{"type":"rich","text":"page"}]}),
    ));
    rows.push(seed(
        OTHER,
        CLOUD,
        9,
        json!({"author":OTHER,"text":"doc","thread":40,"media":[{"type":"file","id":33}]}),
    ));
    rows.push(seed(USER, CLOUD, 10, json!({"thread":41,"text":"same"})));
    rows.push(seed(SUPER, CLOUD, 11, json!({"thread":1,"text":"general"})));
    rows.push(seed(SUPER, CLOUD, 12, json!({"text":"root"})));
    rows.push(seed(FORUM, CLOUD, 13, json!({"thread":1,"text":"forum"})));
    rows.push(seed(USER, CLOUD, 14, json!({"thread":1,"text":"one"})));
    let mut users = peers(&[
        json!({"kind":"group_channel","id":SUPER}),
        json!({"kind":"group_channel","id":FORUM,"forum":true}),
    ]);
    users.push(user(OTHER));
    let input = json!({
        "peers":users,
        "rows":rows,
        "actions":[
            enqueue(USER, json!([reply(OTHER, 5), reply(OTHER, 8), reply(OTHER, 9), reply(USER, 10),
                reply(OTHER, 99), reply(USER, 14),
                item("q", json!({"reply":{"peer":OTHER,"ns":CLOUD,"id":5,"quote":{"text":"cro"},"todo":2},
                    "story":{"peer":OTHER,"id":3}}))])),
            enqueue(SUPER, json!([reply(SUPER, 11), reply(SUPER, 12)])),
            enqueue(FORUM, json!([reply(FORUM, 13), message("top")])),
        ]
    });
    let quote = |text: &str, entities: Value, media: Value| json!({"text":text,"offset":null,"entities":entities,"media":media,"rich":null});
    let simple = |id: i32, attribute: Value| row(LOCAL, id, "r", json!([info(), attribute]));
    let threaded = |id: i32, attribute: Value, thread: i64| {
        with(simple(id, attribute), json!({"thread":thread}))
    };
    check(
        input,
        vec![
            json!([
                simple(
                    1,
                    reply_row(
                        OTHER,
                        5,
                        Value::Null,
                        quote(
                            "cross",
                            json!([[0, 2, "bold"]]),
                            json!(["image", 0, 31, null])
                        )
                    )
                ),
                simple(
                    2,
                    reply_row(
                        OTHER,
                        8,
                        Value::Null,
                        json!({"text":"page","offset":0,"entities":[],"media":null,"rich":["page"]})
                    )
                ),
                threaded(
                    3,
                    reply_row(
                        OTHER,
                        9,
                        json!([OTHER, CLOUD, 40]),
                        quote("doc", json!([]), json!(["file", 5, 33, null]))
                    ),
                    40
                ),
                threaded(
                    4,
                    reply_row(USER, 10, json!([USER, CLOUD, 41]), Value::Null),
                    41
                ),
                simple(5, reply_row(OTHER, 99, Value::Null, Value::Null)),
                simple(6, reply_row(USER, 14, json!([USER, CLOUD, 1]), Value::Null)),
                row(
                    LOCAL,
                    7,
                    "q",
                    json!([
                        info(),
                        [
                            "reply",
                            [OTHER, CLOUD, 5],
                            null,
                            quote("cro", json!([]), Value::Null),
                            true,
                            2
                        ],
                        ["story", OTHER, 3]
                    ])
                ),
            ]),
            json!([
                threaded(
                    1,
                    reply_row(SUPER, 11, json!([SUPER, CLOUD, 1]), Value::Null),
                    11
                ),
                threaded(2, reply_row(SUPER, 12, Value::Null, Value::Null), 12),
            ]),
            json!([
                threaded(
                    1,
                    reply_row(FORUM, 13, json!([FORUM, CLOUD, 1]), Value::Null),
                    1
                ),
                with(row(LOCAL, 2, "top", json!([info()])), json!({"thread":1})),
            ]),
        ],
    );
}

#[test]
fn channel_posts_choose_their_author_signature_views_and_queue_namespace() {
    let channel = |id: i64, kind: &str, extra: Value| {
        let mut value = json!({"kind":kind,"id":id});
        for (key, change) in extra.as_object().unwrap() {
            value[key] = change.clone();
        }
        value
    };
    let plain = BROADCAST;
    let signed = BROADCAST + 10;
    let profiles = BROADCAST + 11;
    let anonymous = SUPER;
    let group = SUPER + 20;
    let send_as = |peer: i64| item("s", json!({"attributes":[{"type":"sendAs","peer":peer}]}));
    let input = json!({
        "peers":peers(&[
            channel(plain, "broadcast", json!({})),
            channel(signed, "broadcast", json!({"infoFlags":1})),
            channel(profiles, "broadcast", json!({"infoFlags":4})),
            channel(anonymous, "group_channel", json!({"anonymous":true})),
            channel(group, "group_channel", json!({})),
        ]),
        "presences":[{"peer":USER,"until":2_147_483_000}],
        "actions":[
            enqueue(plain, json!([
                message("p"),
                send_as(USER),
                item("later", json!({"attributes":[{"type":"schedule","time":2_100_000_000}]})),
                item("quick", json!({"attributes":[{"type":"quick"}]}))
            ])),
            enqueue(signed, json!([message("m"), send_as(USER), send_as(signed)])),
            enqueue(profiles, json!([message("m"), send_as(USER)])),
            enqueue(anonymous, json!([message("a"), send_as(USER), send_as(1399)])),
            enqueue(group, json!([message("g")])),
            enqueue(USER, json!([item("online", json!({"attributes":[{"type":"schedule","time":ONLINE}]}))])),
        ]
    });
    let views = json!(["views", 1]);
    let as_user = json!(["sendAs", USER]);
    let post = |id: i32, text: &str, author: i64, attributes: Value| {
        with(row(LOCAL, id, text, attributes), json!({"author":author}))
    };
    check(
        input,
        vec![
            json!([
                post(1, "p", plain, json!([info(), views])),
                post(2, "s", plain, json!([info(), as_user, views])),
                with(
                    row(
                        SCHEDULED,
                        1,
                        "later",
                        json!([info(), ["schedule", 2_100_000_000]])
                    ),
                    json!({"author":plain,"ts":2_100_000_000})
                ),
                with(
                    row(QUICK, 1, "quick", json!([info(), ["quick"]])),
                    json!({"author":plain,"ts":0})
                ),
            ]),
            json!([
                post(
                    1,
                    "m",
                    signed,
                    json!([info(), views, ["signature", "User"]])
                ),
                post(
                    2,
                    "s",
                    signed,
                    json!([info(), as_user, views, ["signature", "User"]])
                ),
                post(3, "s", signed, json!([info(), ["sendAs", signed], views])),
            ]),
            json!([
                post(1, "m", SELF, json!([info(), views])),
                post(2, "s", USER, json!([info(), as_user, views])),
            ]),
            json!([
                post(1, "a", anonymous, json!([info()])),
                post(2, "s", USER, json!([info(), as_user])),
                post(3, "s", anonymous, json!([info(), ["sendAs", 1399]])),
            ]),
            json!([post(1, "g", SELF, json!([info()]))]),
            json!([row(LOCAL, 1, "online", json!([info()]))]),
        ],
    );
}

#[test]
fn cached_auto_delete_periods_apply_per_chat_kind_but_also_reach_scheduled_forwards() {
    let scheduled = json!({"type":"schedule","time":2_100_000_000});
    let input = json!({
        "peers":peers(&[
            json!({"kind":"group","id":GROUP}),
            json!({"kind":"group_channel","id":SUPER}),
        ]),
        "cached":[
            {"peer":USER,"kind":"user","autoremove":60},
            {"peer":GROUP,"kind":"group","autoremove":70},
            {"peer":SUPER,"kind":"channel","autoremove":80}
        ],
        "rows":[seed(USER, CLOUD, 5, json!({}))],
        "actions":[
            enqueue(GROUP, json!([message("g"), forward(USER, 5, json!({}))])),
            enqueue(SUPER, json!([message("s"), forward(USER, 5, json!({}))])),
            enqueue(USER, json!([
                forward(USER, 5, json!({})),
                item("m", json!({"attributes":[scheduled]})),
                forward(USER, 5, json!({"attributes":[scheduled]}))
            ])),
            {"op":"local","peer":USER,"items":[message("no timers"), forward(USER, 5, json!({}))]},
        ]
    });
    let source = json!(["source", [USER, CLOUD, 5]]);
    let header = json!([USER, null, null, 7000, null]);
    let forwarded = |namespace: i32, id: i32, attributes: Value| {
        with(
            row(namespace, id, "source", attributes),
            json!({"forward":header}),
        )
    };
    check(
        input,
        vec![
            json!([
                row(LOCAL, 1, "g", json!([info(), ["autoremove", 70]])),
                forwarded(LOCAL, 2, json!([info(), ["autoremove", 70], source])),
            ]),
            json!([
                row(LOCAL, 1, "s", json!([info(), ["autoremove", 80]])),
                forwarded(LOCAL, 2, json!([info(), ["autoremove", 80], source])),
            ]),
            json!([
                forwarded(LOCAL, 1, json!([info(), ["autoremove", 60], source])),
                with(
                    row(
                        SCHEDULED,
                        1,
                        "m",
                        json!([info(), ["schedule", 2_100_000_000]])
                    ),
                    json!({"ts":2_100_000_000})
                ),
                with(
                    forwarded(
                        SCHEDULED,
                        2,
                        json!([
                            info(),
                            ["autoremove", 60],
                            source,
                            ["schedule", 2_100_000_000]
                        ])
                    ),
                    json!({"ts":2_100_000_000})
                ),
            ]),
            json!([
                row(LOCAL, 2, "no timers", json!([info()])),
                forwarded(LOCAL, 3, json!([info(), source])),
            ]),
        ],
    );
}
