use serde_json::{json, Value};

const LOCAL: i32 = 1;
const UNSENT: u32 = 1;
const FAILED: u32 = 2;
const SENDING: u32 = 32;

fn secret(id: i64) -> Value {
    json!({ "secret": id })
}
fn mid(chat: i64, id: i32) -> Value {
    json!([secret(chat), LOCAL, id])
}
fn row(id: Value, random: i64, text: &str) -> Value {
    json!({"id":id,"random":random,"text":text})
}
fn with(mut value: Value, key: &str, field: Value) -> Value {
    value[key] = field;
    value
}
fn forwarded(value: Value) -> Value {
    with(
        value,
        "forwardedFrom",
        json!({"author":1302,"date":100,"signature":"sig"}),
    )
}
fn media(value: Value, kind: &str, id: i64) -> Value {
    with(value, "media", json!([{"kind":kind,"id":id}]))
}
fn send(value: &Value, flags: u32) -> [Value; 2] {
    [
        json!({"op":"store","rows":[value]}),
        json!({"op":"waitRow","id":value["id"],"flags":flags}),
    ]
}
fn operations(chat: i64) -> Value {
    json!({"op":"operations","peer":secret(chat)})
}
fn rows(ids: &[Value]) -> Value {
    json!({"op":"rows","ids":ids})
}
fn run(actions: Vec<Value>) -> Value {
    super::require_linked_backend();
    let chats: Vec<Value> = [
        (7, "sequence"),
        (8, "basic"),
        (9, "terminated"),
        (10, "handshake"),
    ]
    .iter()
    .map(|(id, layer)| json!({"id":id,"regular":1301,"layer":layer}))
    .collect();
    let input = json!({"users":[1000,1301,1302],"secrets":chats,"actions":actions});
    crate::common::batch("linked-pendmore_secret", &[input]).remove(0)["trace"].take()
}
fn stored(
    id: Value,
    flags: u32,
    text: &str,
    date: i32,
    attributes: &[&str],
    media: &[&str],
) -> Value {
    let mut all = vec!["OutgoingMessageInfo"];
    all.extend_from_slice(attributes);
    json!({"id":id,"flags":flags,"text":text,"date":date,"attributes":all,"media":media,
        "error":null,"acknowledged":false})
}
fn file(id: i64) -> Value {
    json!([["remote", id, id + 1], id + 3, [1, 1], [2, 2]])
}

#[test]
fn sequence_layer_sends_queue_operations_and_keep_forward_headers() {
    let text = forwarded(row(mid(7, 11), 711, "hello"));
    let photo = media(row(mid(7, 12), 712, "look"), "secretPhoto", 400);
    let shot = forwarded(media(row(mid(7, 13), 713, ""), "screenshot", 0));
    let mut actions = Vec::new();
    for value in [&text, &photo, &shot] {
        actions.extend(send(value, UNSENT | SENDING));
    }
    actions.push(operations(7));
    actions.push(rows(&[mid(7, 11), mid(7, 12), mid(7, 13)]));

    let header = json!([1302, 100, "sig"]);
    assert_eq!(
        run(actions),
        json!([
            [
                ["sendMessage", 144, mid(7, 11), null],
                ["sendMessage", 144, mid(7, 12), file(400)],
                ["screenshot", 144, 713, [], mid(7, 13)]
            ],
            [
                with(
                    stored(mid(7, 11), UNSENT | SENDING, "hello", 7011, &[], &[]),
                    "forwarded",
                    header.clone()
                ),
                stored(mid(7, 12), UNSENT | SENDING, "look", 7012, &[], &["Image"]),
                with(
                    stored(mid(7, 13), UNSENT | SENDING, "", 7013, &[], &["Action"]),
                    "forwarded",
                    header
                )
            ]
        ])
    );
}

#[test]
fn a_basic_layer_chat_queues_its_sends_with_layer_eight() {
    let text = row(mid(8, 21), 821, "old");
    let photo = media(row(mid(8, 22), 822, ""), "secretPhoto", 500);
    let mut actions = Vec::new();
    for value in [&text, &photo] {
        actions.extend(send(value, UNSENT | SENDING));
    }
    actions.push(operations(8));

    assert_eq!(
        run(actions),
        json!([[
            ["sendMessage", 8, mid(8, 21), null],
            ["sendMessage", 8, mid(8, 22), file(500)]
        ]])
    );
}

#[test]
fn chats_without_an_active_layer_fail_the_message_without_queueing() {
    let terminated = forwarded(row(mid(9, 31), 931, "gone"));
    let handshake = row(mid(10, 32), 932, "early");
    let mut actions = Vec::new();
    for value in [&terminated, &handshake] {
        actions.extend(send(value, FAILED));
    }
    actions.push(operations(9));
    actions.push(operations(10));
    actions.push(rows(&[mid(9, 31), mid(10, 32)]));

    assert_eq!(
        run(actions),
        json!([
            [],
            [],
            [
                with(
                    stored(mid(9, 31), FAILED, "gone", 7031, &[], &[]),
                    "forwarded",
                    json!([1302, 100, "sig"])
                ),
                stored(mid(10, 32), FAILED, "early", 7032, &[], &[])
            ]
        ])
    );
}

#[test]
fn a_secret_album_queues_each_member_in_message_order() {
    let member = |id: i32, photo: i64| {
        with(
            media(row(mid(7, id), 700 + id as i64, ""), "secretPhoto", photo),
            "group",
            json!(88),
        )
    };
    let (first, second) = (member(41, 600), member(42, 610));
    let actions = vec![
        json!({"op":"store","rows":[second, first]}),
        json!({"op":"waitRow","id":mid(7, 41),"flags":UNSENT | SENDING}),
        json!({"op":"waitRow","id":mid(7, 42),"flags":UNSENT | SENDING}),
        operations(7),
    ];

    assert_eq!(
        run(actions),
        json!([[
            ["sendMessage", 144, mid(7, 41), file(600)],
            ["sendMessage", 144, mid(7, 42), file(610)]
        ]])
    );
}
