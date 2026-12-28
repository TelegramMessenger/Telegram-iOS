use crate::common::batch;
use serde_json::{json, Value};

type Bytes = Vec<u8>;

const TARGET: i64 = 1301;
const SOURCE: i64 = 1302;
const CHANNEL: i64 = (2 << 32) + 401;
const CLOUD: i32 = 0;
const SEND: &str = "messages.sendMessage";
const MEDIA: &str = "messages.sendMedia";
const FORWARD: &str = "messages.forwardMessages";
const PART: &str = "upload.saveFilePart";

fn w(values: &[u32]) -> Bytes {
    values
        .iter()
        .flat_map(|value| value.to_le_bytes())
        .collect()
}

fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}

fn data(value: &[u8]) -> Bytes {
    assert!(value.len() < 254);
    let mut result = vec![value.len() as u8];
    result.extend_from_slice(value);
    result.resize(result.len().next_multiple_of(4), 0);
    result
}

fn text(value: &str) -> Bytes {
    data(value.as_bytes())
}

fn join(parts: &[Bytes]) -> Bytes {
    parts.concat()
}

fn vector(records: &[Bytes]) -> Bytes {
    join(&[w(&[0x1cb5c415, records.len() as u32]), records.concat()])
}

fn user_peer(id: i64) -> Bytes {
    join(&[w(&[0xdde8a54c]), long(id), long(id + 1000)])
}

fn empty_updates() -> Bytes {
    join(&[
        w(&[0x74ae4240]),
        vector(&[]),
        vector(&[]),
        vector(&[]),
        w(&[7200, 0]),
    ])
}

fn accepted() -> Bytes {
    w(&[0x997275b5])
}

fn input_photo(id: i64) -> Bytes {
    join(&[
        w(&[0xe3af4434, 0, 0x3bb3b94a]),
        long(id),
        long(id + 500),
        data(&[1, 2, 3]),
    ])
}

fn reply(flags: u32, id: u32, tail: &[Bytes]) -> Bytes {
    join(&[w(&[0x75c1ad70, flags, id]), tail.concat()])
}

fn input_file() -> Bytes {
    join(&[
        w(&[0xf52ff27f]),
        long(0),
        w(&[1]),
        text("file.jpg"),
        text(""),
    ])
}

fn file_part(bytes: &[u8]) -> Bytes {
    join(&[w(&[0xb304a621]), long(0), w(&[0]), data(bytes)])
}

struct Hole {
    method: &'static str,
    index: usize,
    offset: usize,
}

fn hole(method: &'static str, index: usize, offset: usize) -> Hole {
    Hole {
        method,
        index,
        offset,
    }
}

fn at(request: &[u8], tail: usize) -> usize {
    request.len() - tail - 8
}

fn run(input: Value, holes: &[Hole]) -> Value {
    super::require_linked_backend();
    let mut actual = batch("linked-sendmore_single", &[input]).pop().unwrap();
    for hole in holes {
        let request = actual["payloads"][hole.method][hole.index]
            .as_array_mut()
            .unwrap_or_else(|| panic!("no request {} {}", hole.method, hole.index));
        request[hole.offset..hole.offset + 8].fill(json!(0));
    }
    actual
}

fn scene(actions: Value, replies: Value, methods: &[&str]) -> Value {
    json!({"users":[1000,TARGET,SOURCE],"replies":replies,"actions":actions,"methods":methods})
}

fn done() -> Value {
    json!({"completed":true,"values":[["done"]],"error":null})
}

fn batch_to(peer: i64, thread: Option<i64>, messages: Value) -> Value {
    json!({"op":"batch","peer":peer,"thread":thread,"messages":messages})
}

fn message_id(peer: i64, namespace: i32, id: i32) -> Value {
    json!({"peer":peer,"namespace":namespace,"id":id})
}

fn photo(id: i64, group: Option<i64>, caption: &str) -> Value {
    json!({"kind":"media","text":caption,"group":group,"media":{"type":"photo","id":id}})
}

fn plain(value: &str) -> Value {
    json!({"kind":"text","text":value})
}

#[test]
fn a_direct_messages_channel_drops_the_thread_recipient_unless_the_message_replies() {
    let channel_peer = join(&[w(&[0x27bcbbfc]), long(401), long(2401)]);
    let alone = join(&[
        w(&[0xfef48f62, 128]),
        channel_peer.clone(),
        text("direct"),
        long(0),
    ]);
    let answering = join(&[
        w(&[0xfef48f62, 129]),
        channel_peer.clone(),
        reply(32, 71, &[user_peer(SOURCE)]),
        text("answer"),
        long(0),
    ]);
    let media = join(&[
        w(&[0x57af76ca, 129]),
        channel_peer.clone(),
        reply(32, 72, &[user_peer(SOURCE)]),
        input_photo(313),
        text("pic"),
        long(0),
    ]);
    let bare_media = join(&[
        w(&[0x57af76ca, 128]),
        channel_peer.clone(),
        input_photo(314),
        text("bare"),
        long(0),
    ]);
    let forward = join(&[
        w(&[0x13704a7c, 0]),
        user_peer(SOURCE),
        vector(&[w(&[65])]),
        w(&[0x1cb5c415, 1]),
        long(0),
        channel_peer.clone(),
    ]);
    let unknown = join(&[
        w(&[0xfef48f62, 128]),
        channel_peer.clone(),
        text("nobody"),
        long(0),
    ]);
    let answer = |value: &str, id: i32| json!({"kind":"text","text":value,"reply":message_id(CHANNEL,CLOUD,id)});
    let mut picture = photo(313, None, "pic");
    picture["reply"] = message_id(CHANNEL, CLOUD, 72);
    let mut input = scene(
        json!([
            batch_to(
                CHANNEL,
                Some(SOURCE),
                json!([
                    plain("direct"),
                    answer("answer", 71),
                    picture,
                    photo(314, None, "bare"),
                    {"kind":"forward","source":message_id(SOURCE,CLOUD,65)}
                ])
            ),
            batch_to(CHANNEL, Some(1399), json!([plain("nobody")])),
        ]),
        json!({
            (SEND):[empty_updates(), empty_updates(), empty_updates()],
            (MEDIA):[empty_updates(), empty_updates()],
            (FORWARD):[empty_updates()]
        }),
        &[SEND, MEDIA, FORWARD],
    );
    input["monoforum"] = json!(true);
    let holes = [
        hole(SEND, 0, at(&alone, 0)),
        hole(SEND, 1, at(&answering, 0)),
        hole(SEND, 2, at(&unknown, 0)),
        hole(MEDIA, 0, at(&media, 0)),
        hole(MEDIA, 1, at(&bare_media, 0)),
        hole(FORWARD, 0, at(&forward, 20)),
    ];
    assert_eq!(
        run(input, &holes),
        json!({
            "trace":[done(), done()],
            "payloads":{
                (SEND):[alone, answering, unknown],
                (MEDIA):[media, bare_media],
                (FORWARD):[forward]
            },
            "secret":{}
        })
    );
}

fn single(peer: i64, value: &str, attributes: Value) -> Value {
    json!({"op":"send","peer":peer,"text":value,"attributes":attributes})
}

fn unique(id: i64) -> Value {
    json!({"type":"unique","id":id})
}

fn story(peer: i64, id: i32) -> Value {
    json!({"type":"story","peer":peer,"id":id})
}

fn story_reply(peer: i64, id: u32) -> Bytes {
    join(&[w(&[0x5881323a]), user_peer(peer), w(&[id])])
}

fn sent(progress: &[u32]) -> Value {
    json!({"completed":true,"values":progress,"error":null})
}

fn failed(progress: &[u32]) -> Value {
    json!({"completed":false,"values":progress,"error":"generic"})
}

fn image_media() -> Value {
    json!({"type":"image","bytes":[1,3,5]})
}

fn file_media(mime: &str) -> Value {
    json!({"type":"file","bytes":[1,3,5],"mime":mime,"name":"fixture.bin"})
}

fn uploaded_photo() -> Bytes {
    join(&[w(&[0x7d8375da, 0]), input_file()])
}

fn uploaded_document(mime: &str) -> Bytes {
    join(&[
        w(&[0x037c9330, 0]),
        input_file(),
        text(mime),
        vector(&[join(&[w(&[0x15590068]), text("fixture.bin")])]),
    ])
}

#[test]
fn standalone_images_and_files_are_uploaded_then_sent_with_their_reply_price_and_sender() {
    let photo = join(&[
        w(&[0x57af76ca, 129]),
        user_peer(TARGET),
        story_reply(SOURCE, 61),
        uploaded_photo(),
        text("photo"),
        long(701),
    ]);
    let document = join(&[
        w(&[0x57af76ca, 0x00602081]),
        user_peer(TARGET),
        reply(0, 62, &[]),
        uploaded_document("application/x-fixture"),
        text("file"),
        long(702),
        w(&[0x7da07ec9]),
        long(7),
        w(&[0x0e8e37e5, 10, 0xbbb6b4a3]),
        long(9),
        w(&[0]),
    ]);
    let mut first = single(TARGET, "photo", json!([unique(701), story(SOURCE, 61)]));
    first["media"] = image_media();
    let mut second = single(
        TARGET,
        "file",
        json!([
            unique(702),
            story(SOURCE, 61),
            {"type":"reply","peer":TARGET,"namespace":CLOUD,"id":62},
            {"type":"stars","value":7},
            {"type":"suggested","value":9},
            {"type":"sendAs"}
        ]),
    );
    second["media"] = file_media("application/x-fixture");
    let input = scene(
        json!([first, second]),
        json!({
            (PART):[accepted(), accepted()],
            (MEDIA):[empty_updates(), empty_updates()]
        }),
        &[PART, MEDIA],
    );
    let photo_file = photo.len() - 8 - text("photo").len() - uploaded_photo().len() + 12;
    let document_file = 8 + user_peer(TARGET).len() + reply(0, 62, &[]).len() + 12;
    let holes = [
        hole(PART, 0, 4),
        hole(PART, 1, 4),
        hole(MEDIA, 0, photo_file),
        hole(MEDIA, 1, document_file),
    ];
    assert_eq!(
        run(input, &holes),
        json!({
            "trace":[sent(&[1, 1]), sent(&[1, 1])],
            "payloads":{
                (PART):[file_part(&[1,3,5]), file_part(&[1,3,5])],
                (MEDIA):[photo, document]
            },
            "secret":{}
        })
    );
}

#[test]
fn a_failed_upload_reports_no_progress_while_a_refused_send_fails_after_it() {
    let document = join(&[
        w(&[0x57af76ca, 128]),
        user_peer(TARGET),
        uploaded_document("text/plain"),
        text("caption"),
        long(703),
    ]);
    let attempt = |media: Value| {
        let mut value = single(TARGET, "caption", json!([unique(703)]));
        value["media"] = media;
        value
    };
    let input = scene(
        json!([
            attempt(image_media()),
            attempt(file_media("text/plain")),
            attempt(file_media("text/plain"))
        ]),
        json!({
            (PART):["FILE_PART_INVALID", "FILE_PART_INVALID", accepted()],
            (MEDIA):["CHAT_SEND_MEDIA_FORBIDDEN"]
        }),
        &[PART, MEDIA],
    );
    let holes = [
        hole(PART, 0, 4),
        hole(PART, 1, 4),
        hole(PART, 2, 4),
        hole(MEDIA, 0, 8 + user_peer(TARGET).len() + 12),
    ];
    assert_eq!(
        run(input, &holes),
        json!({
            "trace":[failed(&[]), failed(&[]), failed(&[1, 1])],
            "payloads":{(PART):vec![file_part(&[1,3,5]); 3],(MEDIA):[document]},
            "secret":{}
        })
    );
}

#[test]
fn standalone_rich_text_carries_the_mentioned_user_and_omits_an_unresolved_story_reply() {
    let paragraph = join(&[
        w(&[0x467a0766, 0x01a9fbfc, 0x744694e0]),
        text("Name"),
        long(SOURCE),
    ]);
    let user = join(&[w(&[0xf21158c6]), long(SOURCE), long(SOURCE + 1000)]);
    let rich = join(&[w(&[0xe4c449fc, 16]), vector(&[paragraph]), vector(&[user])]);
    let request = |flags: u32, reply: Bytes, random: i64| {
        join(&[
            w(&[0xfef48f62, flags]),
            user_peer(TARGET),
            reply,
            text("rich"),
            long(random),
            long(3),
            rich.clone(),
        ])
    };
    let attributes = |peer: i64, id: i32, random: i64| {
        json!([
            unique(random),
            story(peer, id),
            {"type":"rich","peer":SOURCE,"text":"Name"},
            {"type":"stars","value":3},
            {"type":"forwardSource","peer":SOURCE,"namespace":CLOUD,"id":5},
            {"type":"silent"}
        ])
    };
    let input = scene(
        json!([
            single(TARGET, "rich", attributes(SOURCE, 63, 711)),
            single(TARGET, "rich", attributes(1399, 64, 712))
        ]),
        json!({(SEND):[empty_updates(), empty_updates()]}),
        &[SEND],
    );
    assert_eq!(
        run(input, &[]),
        json!({
            "trace":[sent(&[1]), sent(&[1])],
            "payloads":{(SEND):[
                request(0x00a00081, story_reply(SOURCE, 63), 711),
                request(0x00a00080, Vec::new(), 712)
            ]},
            "secret":{}
        })
    );
}
