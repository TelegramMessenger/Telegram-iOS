use crate::common::batch;
use serde_json::{json, Value};

const SELF: i64 = 1000;
const CLOUD: i32 = 0;
const LOCAL: i32 = 1;
const SCHEDULED: i32 = 4;
const QUICK: i32 = 6;
const EPHEMERAL: i32 = 7;
const WELCOME: i32 = 10;
const WHEN_ONLINE: i32 = 0x7fff_fffe;
const FAILED: u32 = 2;
const INCOMING: u32 = 4;
const SEND: &str = "ephemeral.sendMessage";
const SEND_TEXT: &str = "messages.sendMessage";
const SEND_MEDIA: &str = "messages.sendMedia";
const FORWARD: &str = "messages.forwardMessages";

fn case(users: &[i64], peers: &[Value], actions: Vec<Value>, replies: Value) -> Value {
    let users: Vec<_> = std::iter::once(SELF).chain(users.iter().copied()).collect();
    json!({"users": users, "peers": peers, "actions": actions, "replies": replies,
           "methods": [SEND, SEND_MEDIA]})
}

fn observe(input: Value) -> Value {
    super::require_linked_backend();
    let inputs = [input];
    batch("linked-enqueue", &inputs).pop().unwrap()
}

fn expected(trace: Value, sends: &[Vec<u8>]) -> Value {
    json!({"trace": trace, "requests": {(SEND): sends, (SEND_MEDIA): []}})
}

fn message_id(peer: i64, namespace: i32, number: i32) -> Value {
    json!({"peer": peer, "namespace": namespace, "id": number})
}

fn story_id(peer: i64, id: i32) -> Value {
    json!({"peer": peer, "id": id})
}

fn image(id: i64) -> Value {
    json!({"namespace": 0, "id": id})
}

fn store_row(id: &Value, author: i64, text: &str, flags: u32, attributes: &[Value]) -> Value {
    json!({"message": id, "author": author, "text": text, "flags": flags, "attributes": attributes, "timestamp": 7000})
}

fn store(rows: &[Value]) -> Value {
    json!({"op": "store", "rows": rows})
}

fn cache(peer: i64, flags: Option<i32>, timer: i32) -> Value {
    json!({"op": "cache", "peer": peer, "flags": flags, "timer": timer})
}

fn outgoing(text: &str, attrs: &[Value]) -> Value {
    json!({"text": text, "attributes": attrs})
}

fn forward(source: &Value, auto_group: bool, attrs: &[Value], correlation: Option<i64>) -> Value {
    json!({"source": source, "autoGroup": auto_group, "attributes": attrs, "correlation": correlation})
}

fn enqueue(peer: i64, messages: &[Value], fields: &[&str]) -> Value {
    json!({"op": "enqueue", "peer": peer, "items": messages, "fields": fields})
}

fn row(namespace: i32, values: Value) -> Value {
    json!({"namespace": namespace, "row": values})
}

fn entity(start: i32, end: i32, kind: i32) -> Value {
    json!({"start": start, "end": end, "_rawValue": kind})
}

fn schedule(time: i32, repeat: Option<i32>) -> Value {
    json!({"kind": "schedule", "time": time, "repeat": repeat})
}

fn timer(kind: &str, timeout: i32, begin: Option<i32>) -> Value {
    json!({"kind": kind, "timeout": timeout, "begin": begin})
}

fn paid(value: i64, postpone: bool) -> Value {
    json!({"kind": "paid", "value": value, "nanos": 0, "postpone": postpone})
}

fn channel(id: i64, kind: &str, flags: i32, info_flags: i32) -> Value {
    json!({"peer": channel_id(id), "kind": kind, "title": format!("Channel {id}"),
           "accessHash": id + 1000, "flags": flags, "infoFlags": info_flags})
}

fn channel_id(id: i64) -> i64 {
    (2 << 32) | id
}

#[test]
fn scheduled_and_online_delivery_preserve_report_flags_until_an_unscheduled_send() {
    let peer = 11;
    let time = 2_100_000_000;
    let status = json!({"op": "status", "peer": peer});
    let schedule_fields = &["text", "timestamp", "schedule", "autoremove"];
    let mut hashtag = outgoing(
        "Hi #garden",
        &[
            json!({"kind": "entities", "entities": [entity(3, 10, 2)]}),
            timer("autoremove", 5, Some(10)),
        ],
    );
    hashtag["correlation"] = json!(41);
    let actual = observe(case(
        &[peer],
        &[],
        vec![
            cache(peer, Some(26), 60),
            enqueue(
                peer,
                &[outgoing("Scheduled", &[schedule(time, Some(1800))])],
                schedule_fields,
            ),
            status.clone(),
            enqueue(
                peer,
                &[outgoing(
                    "Wait for presence",
                    &[schedule(WHEN_ONLINE, None)],
                )],
                schedule_fields,
            ),
            status.clone(),
            json!({"op": "presence", "peer": peer, "until": i32::MAX, "last": 7200}),
            enqueue(
                peer,
                &[
                    outgoing("Send while online", &[schedule(WHEN_ONLINE, None)]),
                    hashtag,
                    outgoing(
                        "Saved answer",
                        &[json!({"kind": "quick", "shortcut": "hello"})],
                    ),
                ],
                &[
                    "text",
                    "schedule",
                    "autoclear",
                    "autoremove",
                    "quick",
                    "correlation",
                ],
            ),
            status,
            json!({"op": "top", "peer": peer, "namespace": QUICK, "fields": ["timestamp", "quick"]}),
            json!({"op": "hashtags"}),
        ],
        json!({}),
    ));
    assert_eq!(
        actual,
        expected(
            json!([
                true,
                [row(SCHEDULED, json!({"text": "Scheduled", "timestamp": time, "schedule": {"time": time, "repeat": 1800}, "autoremove": null}))],
                26,
                [row(SCHEDULED, json!({"text": "Wait for presence", "timestamp": WHEN_ONLINE, "schedule": {"time": WHEN_ONLINE, "repeat": null}, "autoremove": null}))],
                26, true,
                [
                    row(LOCAL, json!({"text": "Send while online", "schedule": null, "autoclear": null, "autoremove": null, "quick": null, "correlation": null})),
                    row(LOCAL, json!({"text": "Hi #garden", "schedule": null, "autoclear": {"timeout": 5, "begin": null},
                                      "autoremove": {"timeout": 60, "begin": null}, "quick": null, "correlation": 41})),
                    row(QUICK, json!({"text": "Saved answer", "schedule": null, "autoclear": null, "autoremove": {"timeout": 60, "begin": null},
                                      "quick": "hello", "correlation": null})),
                ],
                16, {"timestamp": 0, "quick": "hello"}, ["garden"],
            ]),
            &[]
        )
    );
}

#[test]
fn cross_peer_replies_store_display_quotes_and_keep_explicit_quotes_and_story_ids() {
    let flat = message_id(21, CLOUD, 81);
    let rich = message_id(21, CLOUD, 82);
    let bold = entity(0, 2, 6);
    let mut flat_row = store_row(
        &flat,
        21,
        "Hi link",
        INCOMING,
        &[json!({"kind": "entities", "entities": [bold, entity(3, 7, 4)]})],
    );
    flat_row["images"] = json!([image(300)]);
    let rich_row = store_row(
        &rich,
        21,
        "",
        INCOMING,
        &[json!({"kind": "rich", "italic": true, "text": "Quoted title"})],
    );
    let todo = json!({"kind": "todo", "id": 7});
    let poll = json!({"kind": "poll", "bytes": [3]});
    let explicit = json!({"text": "Hi", "offset": 0, "entities": [bold]});
    let story = story_id(21, 60);
    let actual = observe(case(
        &[21, 22],
        &[],
        vec![
            store(&[flat_row, rich_row]),
            enqueue(
                22,
                &[
                    json!({"text": "Flat", "reply": {"message": flat, "inner": todo}}),
                    json!({"text": "Rich", "reply": {"message": rich}}),
                    json!({"text": "Selected", "reply": {"message": flat, "quote": explicit, "inner": poll}, "story": story}),
                ],
                &["reply", "story"],
            ),
        ],
        json!({}),
    ));
    assert_eq!(
        actual,
        expected(
            json!([
                true,
                [
                    row(
                        LOCAL,
                        json!({"story": null, "reply": {"message": flat, "thread": null, "inner": todo, "isQuote": false,
                "quote": {"text": "Hi link", "entities": [bold], "offset": null, "media": image(300), "rich": null}}})
                    ),
                    row(
                        LOCAL,
                        json!({"story": null, "reply": {"message": rich, "thread": null, "inner": null, "isQuote": false,
                "quote": {"text": "Quoted title", "entities": [entity(0, 12, 7)], "offset": 0, "media": null, "rich": ["Quoted title"]}}})
                    ),
                    row(
                        LOCAL,
                        json!({"story": story, "reply": {"message": flat, "thread": null, "inner": poll, "isQuote": true,
                "quote": {"text": "Hi", "entities": [bold], "offset": 0, "media": null, "rich": null}}})
                    ),
                ],
            ]),
            &[]
        )
    );
}

#[test]
fn forwards_share_album_groups_and_use_the_deferred_cloud_identity() {
    let first = message_id(31, CLOUD, 101);
    let second = message_id(31, CLOUD, 102);
    let deferred = message_id(31, LOCAL, 70);
    let copy = message_id(31, LOCAL, 71);
    let derived =
        json!({"kind": "derived", "entries": {"dualRoundVideo": [1, 2], "transcript": [1, 2]}});
    let mut first_row = store_row(
        &first,
        31,
        "Photo caption",
        INCOMING,
        &[paid(4, true), derived.clone()],
    );
    let mut second_row = store_row(&second, 31, "Second title", INCOMING, &[]);
    first_row["grouping"] = json!(988);
    first_row["images"] = json!([image(301)]);
    second_row["grouping"] = json!(988);
    let actual = observe(case(
        &[31, 32],
        &[],
        vec![
            store(&[
                first_row,
                second_row,
                store_row(
                    &deferred,
                    31,
                    "Already sent",
                    INCOMING,
                    &[json!({"kind": "deferred", "id": 777})],
                ),
                store_row(
                    &copy,
                    31,
                    "Send as copy",
                    INCOMING,
                    &[paid(4, true), derived],
                ),
            ]),
            enqueue(
                32,
                &[
                    forward(
                        &first,
                        true,
                        &[
                            paid(15, false),
                            json!({"kind": "forwardOptions", "hideNames": true, "hideCaptions": true}),
                            json!({"kind": "videoTimestamp", "timestamp": 7}),
                        ],
                        Some(33),
                    ),
                    forward(&second, true, &[], None),
                    forward(&second, false, &[], None),
                    forward(&deferred, false, &[], None),
                    forward(&copy, false, &[], None),
                ],
                &[
                    "text",
                    "grouping",
                    "forwardAuthor",
                    "forwardSource",
                    "media",
                    "paid",
                    "derived",
                    "videoTimestamp",
                    "correlation",
                ],
            ),
            enqueue(
                SELF,
                &[forward(&second, false, &[], None)],
                &["sourceReference"],
            ),
        ],
        json!({}),
    ));
    let group = actual["trace"][1][0]["row"]["grouping"].as_i64().unwrap();
    let kept_data = json!({"dualRoundVideo": [1, 2]});
    assert_eq!(
        actual,
        expected(
            json!([
                true,
                [
                    row(
                        LOCAL,
                        json!({"text": "", "grouping": group, "forwardAuthor": null, "forwardSource": first, "media": [image(301)],
                "paid": [{"value": 15, "nanos": 0, "postpone": false}], "derived": kept_data, "videoTimestamp": 7, "correlation": 33})
                    ),
                    row(
                        LOCAL,
                        json!({"text": "Second title", "grouping": group, "forwardAuthor": 31, "forwardSource": second, "media": [],
                "paid": [], "derived": null, "videoTimestamp": null, "correlation": null})
                    ),
                    row(
                        LOCAL,
                        json!({"text": "Second title", "grouping": null, "forwardAuthor": 31, "forwardSource": second, "media": [],
                "paid": [], "derived": null, "videoTimestamp": null, "correlation": null})
                    ),
                    row(
                        LOCAL,
                        json!({"text": "Already sent", "grouping": null, "forwardAuthor": 31, "forwardSource": message_id(31, CLOUD, 777), "media": [],
                "paid": [], "derived": null, "videoTimestamp": null, "correlation": null})
                    ),
                    row(
                        LOCAL,
                        json!({"text": "Send as copy", "grouping": null, "forwardAuthor": null, "forwardSource": null, "media": [],
                "paid": [], "derived": kept_data, "videoTimestamp": null, "correlation": null})
                    ),
                ],
                [row(LOCAL, json!({"sourceReference": second}))],
            ]),
            &[]
        )
    );
}

#[test]
fn resend_replaces_the_failed_local_row_and_recomputes_its_timer_and_price() {
    let failed = message_id(41, LOCAL, 90);
    let incoming = message_id(41, CLOUD, 91);
    let story = story_id(41, 17);
    let countdown = i32::MAX - 8;
    let mut failed_row = store_row(
        &failed,
        SELF,
        "Retry me",
        FAILED,
        &[
            timer("autoclear", 8, Some(countdown)),
            timer("autoremove", 60, None),
            paid(9, true),
            json!({"kind": "replyStory", "peer": 41, "id": 17}),
        ],
    );
    failed_row["grouping"] = json!(42);
    let actual = observe(case(
        &[41],
        &[],
        vec![
            store(&[
                failed_row,
                store_row(&incoming, 41, "Leave incoming alone", INCOMING, &[]),
            ]),
            cache(41, None, 90),
            json!({"op": "read", "ids": [failed], "fields": ["autoclear", "autoremove"]}),
            json!({"op": "resend", "ids": [failed, incoming]}),
            json!({"op": "read", "ids": [failed, incoming], "fields": ["text", "incoming"]}),
            json!({"op": "top", "peer": 41, "namespace": LOCAL, "fields": ["id", "text", "grouping", "story", "autoclear", "autoremove", "paid"]}),
        ],
        json!({}),
    ));
    let replacement = actual["trace"][5]["id"]["id"].as_i64().unwrap();
    let replacement = i32::try_from(replacement).unwrap();
    assert_ne!(replacement, 90);
    assert_eq!(
        actual,
        expected(
            json!([
                true, true, [{"autoclear": {"timeout": 8, "begin": countdown}, "autoremove": {"timeout": 60, "begin": null}}],
                true, [null, {"text": "Leave incoming alone", "incoming": true}],
                {"id": message_id(41, LOCAL, replacement), "text": "Retry me", "grouping": 42, "story": story,
                 "autoclear": {"timeout": 8, "begin": null}, "autoremove": {"timeout": 90, "begin": null}, "paid": []},
            ]),
            &[]
        )
    );
}

fn words(values: &[u32]) -> Vec<u8> {
    values
        .iter()
        .flat_map(|value| value.to_le_bytes())
        .collect()
}

fn tl_string(text: &str) -> Vec<u8> {
    assert!(text.len() < 254);
    let mut bytes = vec![u8::try_from(text.len()).unwrap()];
    bytes.extend_from_slice(text.as_bytes());
    bytes.resize(bytes.len().next_multiple_of(4), 0);
    bytes
}

fn ephemeral_state(index: usize, fields: &[&str]) -> Value {
    json!({"op": "waitEphemeral", "batch": "sent", "index": index, "state": 1, "fields": fields})
}

fn ephemeral_request(
    flags: u32,
    peer: &[u32],
    receiver: &[u32],
    text: &str,
    random: i64,
) -> Vec<u8> {
    [
        words(&[0xf3d2c453, flags]),
        words(peer),
        words(receiver),
        tl_string(text),
        random.to_le_bytes().to_vec(),
    ]
    .concat()
}

#[test]
fn ephemeral_enqueue_preserves_batch_slots_and_uses_the_stored_random_id_on_the_wire() {
    let peer = 51;
    let bot = 52;
    let absent = message_id(peer, EPHEMERAL, 99);
    let mut bot_only = outgoing(
        "Only the bot",
        &[
            json!({"kind": "ephemeral", "peer": bot, "state": 0, "random": 0, "welcome": false}),
            json!({"kind": "quick", "shortcut": "removed"}),
            json!({"kind": "spoiler"}),
        ],
    );
    bot_only["thread"] = json!(23);
    bot_only["correlation"] = json!(77);
    let mut send = enqueue(
        peer,
        &[
            json!({"text": "Unroutable reply", "reply": {"message": absent}}),
            outgoing("Ordinary message", &[]),
            bot_only,
        ],
        &["text"],
    );
    send["save"] = json!("sent");
    let actual = observe(case(
        &[peer, bot],
        &[],
        vec![
            send,
            ephemeral_state(
                2,
                &[
                    "text",
                    "thread",
                    "quick",
                    "spoiler",
                    "ephemeral",
                    "unique",
                    "correlation",
                ],
            ),
        ],
        json!({(SEND): ["BOT_RESPONSE_TIMEOUT"]}),
    ));
    let random = actual["trace"][1]["ephemeral"]["random"].as_i64().unwrap();
    assert_ne!(random, 0);
    let request = ephemeral_request(
        256,
        &[0xdde8a54c, 51, 0, 1051, 0],
        &[0xf21158c6, 52, 0, 1052, 0],
        "Only the bot",
        random,
    );
    assert_eq!(
        actual,
        expected(
            json!([
                [null, row(LOCAL, json!({"text": "Ordinary message"})), row(EPHEMERAL, json!({"text": "Only the bot"}))],
                {"text": "Only the bot", "thread": 23, "quick": null, "spoiler": true, "unique": random, "correlation": 77,
                 "ephemeral": {"peer": bot, "random": random, "state": 1, "welcome": false}},
            ]),
            &[request]
        )
    );
}

#[test]
fn welcome_templates_reject_forwards_and_send_as_incoming_group_messages() {
    let group = (1_i64 << 32) | 61;
    let group_fixture =
        json!({"peer": group, "kind": "group", "title": "Welcome fixture", "participants": 2});
    let source = message_id(group, CLOUD, 21);
    let mut welcome = outgoing("Welcome", &[]);
    welcome["grouping"] = json!(13);
    welcome["correlation"] = json!(18);
    let empty_updates = words(&[
        0x74ae4240, 0x1cb5c415, 0, 0x1cb5c415, 0, 0x1cb5c415, 0, 100, 0,
    ]);
    let actual = observe(case(
        &[],
        &[group_fixture],
        vec![
            json!({"op": "welcome", "peer": group, "save": "sent", "fields": ["text", "author", "incoming", "grouping", "correlation"],
               "items": [forward(&source, false, &[], None), welcome]}),
            ephemeral_state(1, &["text", "author", "incoming", "ephemeral", "unique"]),
        ],
        json!({(SEND): [empty_updates]}),
    ));
    let random = actual["trace"][1]["ephemeral"]["random"].as_i64().unwrap();
    assert_ne!(random, 0);
    let request = ephemeral_request(384, &[0x35a95cb9, 61, 0], &[0xb98886cf], "Welcome", random);
    assert_eq!(
        actual,
        expected(
            json!([
                [null, row(WELCOME, json!({"text": "Welcome", "author": group, "incoming": true, "grouping": null, "correlation": 18}))],
                {"text": "Welcome", "author": group, "incoming": true, "unique": random,
                 "ephemeral": {"peer": group, "random": random, "state": 1, "welcome": true}},
            ]),
            &[request]
        )
    );
}

#[test]
fn broadcast_posts_use_profile_and_signature_flags_and_omit_scheduled_view_counts() {
    let plain = channel_id(73);
    let profiled = channel_id(74);
    let alias = json!({"kind": "sendAs", "peer": 72});
    let fields = &["author", "signature", "views", "schedule"];
    let actual = observe(case(
        &[72],
        &[
            channel(73, "broadcast", 0, 1),
            channel(74, "broadcast", 0, 5),
        ],
        vec![
            enqueue(
                plain,
                &[
                    outgoing("Default", &[]),
                    outgoing("Alias", std::slice::from_ref(&alias)),
                    outgoing("As channel", &[json!({"kind": "sendAs", "peer": plain})]),
                ],
                fields,
            ),
            enqueue(
                profiled,
                &[
                    outgoing("Default profile", &[]),
                    outgoing("Alias profile", std::slice::from_ref(&alias)),
                    outgoing("Scheduled alias", &[alias, schedule(2_100_000_200, None)]),
                ],
                fields,
            ),
        ],
        json!({}),
    ));
    let regular = |author, signature| {
        row(
            LOCAL,
            json!({"author": author, "signature": signature, "views": 1, "schedule": null}),
        )
    };
    assert_eq!(
        actual,
        expected(
            json!([
                [
                    regular(plain, Some("Fixture 1000")),
                    regular(plain, Some("Fixture 72")),
                    regular(plain, None)
                ],
                [
                    regular(SELF, Some("Fixture 1000")),
                    regular(72, Some("Fixture 72")),
                    row(
                        SCHEDULED,
                        json!({"author": 72, "signature": "Fixture 72", "views": null, "schedule": {"time": 2_100_000_200, "repeat": null}})
                    )
                ],
            ]),
            &[]
        )
    );
}

#[test]
fn forum_routes_general_inherited_and_explicit_threads_without_losing_the_reply_thread() {
    let forum = channel_id(81);
    let anchor = message_id(forum, CLOUD, 78);
    let mut stored = store_row(&anchor, 82, "Thread source", INCOMING, &[]);
    stored["thread"] = json!(33);
    let reply = json!({"message": anchor});
    let actual = observe(case(
        &[82],
        &[channel(81, "forum", 1 << 11, 0)],
        vec![
            store(&[stored]),
            enqueue(
                forum,
                &[
                    outgoing("General", &[]),
                    json!({"text": "Inherit source topic", "reply": reply}),
                    json!({"text": "Explicit topic", "thread": 45, "reply": reply}),
                ],
                &["text", "thread", "reply"],
            ),
        ],
        json!({}),
    ));
    let stored_reply = json!({"message": anchor, "thread": message_id(forum, CLOUD, 33), "quote": null, "inner": null, "isQuote": false});
    assert_eq!(
        actual,
        expected(
            json!([
                true,
                [
                    row(
                        LOCAL,
                        json!({"text": "General", "thread": 1, "reply": null})
                    ),
                    row(
                        LOCAL,
                        json!({"text": "Inherit source topic", "thread": 33, "reply": stored_reply})
                    ),
                    row(
                        LOCAL,
                        json!({"text": "Explicit topic", "thread": 45, "reply": stored_reply})
                    ),
                ],
            ]),
            &[]
        )
    );
}

fn dispatch_case(method: &str, mut actions: Vec<Value>) -> Value {
    actions.push(json!({"op":"waitDispatch","method":method}));
    let mut input = case(&[31, 32], &[], actions, json!({}));
    input["methods"] = json!([SEND, SEND_TEXT, SEND_MEDIA, FORWARD]);
    input["dispatchErrors"] = json!({(method):"MESSAGE_TOO_LONG"});
    observe(input)
}

#[test]
fn text_dispatch_uses_the_random_id_on_the_local_row() {
    let actual = dispatch_case(
        SEND_TEXT,
        vec![enqueue(
            32,
            &[outgoing("Send as copy", &[])],
            &["text", "unique"],
        )],
    );
    let unique = actual["trace"][0][0]["row"]["unique"].as_i64().unwrap();
    assert_ne!(unique, 0);
    let request = [
        words(&[0xfef48f62, 128, 0xdde8a54c, 32, 0, 1032, 0]),
        tl_string("Send as copy"),
        unique.to_le_bytes().to_vec(),
    ]
    .concat();
    assert_eq!(
        actual,
        json!({
            "trace":[[row(LOCAL,json!({"text":"Send as copy","unique":unique}))],true],
            "requests":{(SEND):[],(SEND_TEXT):[request],(SEND_MEDIA):[],(FORWARD):[]}
        })
    );
}

#[test]
fn forward_dispatch_links_the_cloud_id_to_the_random_id_saved_locally() {
    let source = message_id(31, CLOUD, 102);
    let actual = dispatch_case(
        FORWARD,
        vec![
            store(&[store_row(&source, 31, "Second title", INCOMING, &[])]),
            enqueue(
                SELF,
                &[forward(&source, false, &[], None)],
                &["text", "unique"],
            ),
        ],
    );
    let unique = actual["trace"][1][0]["row"]["unique"].as_i64().unwrap();
    assert_ne!(unique, 0);
    let request = [
        words(&[
            0x13704a7c, 0, 0xdde8a54c, 31, 0, 1031, 0, 0x1cb5c415, 1, 102, 0x1cb5c415, 1,
        ]),
        unique.to_le_bytes().to_vec(),
        words(&[0xdde8a54c, 1000, 0, 2000, 0]),
    ]
    .concat();
    assert_eq!(
        actual,
        json!({
            "trace":[true,[row(LOCAL,json!({"text":"Second title","unique":unique}))],true],
            "requests":{(SEND):[],(SEND_TEXT):[],(SEND_MEDIA):[],(FORWARD):[request]}
        })
    );
}
