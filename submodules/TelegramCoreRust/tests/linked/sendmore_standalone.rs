use crate::common::batch;
use serde_json::{json, Value};

type Bytes = Vec<u8>;

const TARGET: i64 = 1301;
const SOURCE: i64 = 1302;
const SECRET: i64 = (3 << 32) + 40;
const CHANNEL: i64 = (2 << 32) + 401;
const CLOUD: i32 = 0;
const EPHEMERAL: i32 = 8;
const SEND: &str = "messages.sendMessage";
const MEDIA: &str = "messages.sendMedia";
const ALBUM: &str = "messages.sendMultiMedia";
const FORWARD: &str = "messages.forwardMessages";
const SCREEN: &str = "messages.sendScreenshotNotification";
const UPLOAD: &str = "messages.uploadMedia";
const PART: &str = "upload.saveFilePart";
const STATUS: &str = "payments.getStarsStatus";

fn w(values: &[u32]) -> Bytes {
    values.iter().flat_map(|value| value.to_le_bytes()).collect()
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

fn bold(from: u32, length: u32) -> Bytes {
    w(&[0xbd610bc9, from, length])
}

fn mention(from: u32, length: u32, user: i64) -> Bytes {
    join(&[w(&[0x208e68c9, from, length, 0xf21158c6]), long(user), long(user + 1000)])
}

fn input_photo(id: i64) -> Bytes {
    join(&[
        w(&[0xe3af4434, 0, 0x3bb3b94a]),
        long(id),
        long(id + 500),
        data(&[1, 2, 3]),
    ])
}

fn geo(latitude: f64, longitude: f64, accuracy: Option<u32>) -> Bytes {
    join(&[
        w(&[0x48222faf, u32::from(accuracy.is_some())]),
        long(latitude.to_bits() as i64),
        long(longitude.to_bits() as i64),
        accuracy.map_or_else(Vec::new, |value| w(&[value])),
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

fn photo_reply(id: i64) -> Bytes {
    let size = join(&[w(&[0x75c78e60]), text("m"), w(&[10, 20, 3])]);
    join(&[
        w(&[0xe216eb63, 1, 0xfb197a65, 0]),
        long(id),
        long(id + 500),
        data(&[1, 2, 3]),
        w(&[7200]),
        vector(&[size]),
        w(&[2]),
    ])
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
    let mut actual = batch("linked-sendmore_standalone", &[input]).pop().unwrap();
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

fn refused(peer: i64, reason: Value) -> Value {
    json!({"completed":false,"values":[],"error":{"peer":peer,"reason":reason}})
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
fn a_local_image_is_uploaded_and_registered_with_the_peer_before_the_batch_is_sent() {
    let upload = join(&[
        w(&[0x14967978, 0]),
        user_peer(TARGET),
        w(&[0x7d8375da, 0]),
        input_file(),
    ]);
    let media = join(&[
        w(&[0x57af76ca, 136]),
        user_peer(TARGET),
        input_photo(301),
        text("image"),
        long(0),
        vector(&[bold(0, 5)]),
    ]);
    let last = join(&[
        w(&[0xfef48f62, 128]),
        user_peer(TARGET),
        text("last"),
        long(0),
    ]);
    let mut input = scene(
        json!([batch_to(
            TARGET,
            None,
            json!([
                {"kind":"image","resource":301,"text":"image","entities":[{"from":0,"through":5}]},
                plain("last")
            ])
        )]),
        json!({
            (PART):[accepted()],
            (UPLOAD):[photo_reply(301)],
            (MEDIA):[empty_updates()],
            (SEND):[empty_updates()]
        }),
        &[PART, UPLOAD, MEDIA, SEND],
    );
    input["resources"] = json!([{"file":301,"bytes":[1,3,5]}]);
    let file_offset = upload.len() - input_file().len() + 4;
    let holes = [
        hole(PART, 0, 4),
        hole(UPLOAD, 0, file_offset),
        hole(MEDIA, 0, at(&media, 20)),
        hole(SEND, 0, at(&last, 0)),
    ];
    assert_eq!(
        run(input, &holes),
        json!({
            "trace":[{"completed":true,"values":[["progress",0.5],["done"]],"error":null}],
            "payloads":{(PART):[file_part(&[1,3,5])],(UPLOAD):[upload],(MEDIA):[media],(SEND):[last]},
            "secret":{}
        })
    );
}

#[test]
fn forwards_keep_the_source_namespace_thread_and_price_but_drop_the_requested_forward_options() {
    let prefix = |flags: u32, id: u32| {
        join(&[
            w(&[0x13704a7c, flags]),
            user_peer(SOURCE),
            vector(&[w(&[id])]),
            w(&[0x1cb5c415, 1]),
            long(0),
            user_peer(TARGET),
        ])
    };
    let ordinary = prefix(0, 65);
    let paid = join(&[prefix(0x02200220, 66), w(&[68]), long(8)]);
    let input = scene(
        json!([
            batch_to(
                TARGET,
                None,
                json!([{"kind":"forward","source":message_id(SOURCE,CLOUD,65),"options":[true,true]}])
            ),
            batch_to(
                TARGET,
                Some(68),
                json!([{"kind":"forward","source":message_id(SOURCE,EPHEMERAL,66),"silent":true,"stars":8}])
            ),
            batch_to(
                TARGET,
                None,
                json!([{"kind":"forward","source":message_id(1399,CLOUD,67)}])
            ),
        ]),
        json!({(FORWARD):[empty_updates(), empty_updates()]}),
        &[FORWARD, SEND, MEDIA],
    );
    let holes = [hole(FORWARD, 0, at(&ordinary, 20)), hole(FORWARD, 1, at(&paid, 32))];
    assert_eq!(
        run(input, &holes),
        json!({
            "trace":[done(), done(), refused(TARGET, Value::Null)],
            "payloads":{(FORWARD):[ordinary, paid],(SEND):[],(MEDIA):[]},
            "secret":{}
        })
    );
}

#[test]
fn a_screenshot_notice_replies_to_the_message_or_to_zero_and_keeps_the_restriction_reason() {
    let notice = |id: u32| {
        join(&[
            w(&[0xa1405817]),
            user_peer(TARGET),
            reply(0, id, &[]),
            long(0),
        ])
    };
    let screenshot = |reply: Value| json!({"kind":"media","media":{"type":"screenshot"},"reply":reply});
    let input = scene(
        json!([batch_to(
            TARGET,
            None,
            json!([
                screenshot(message_id(TARGET, CLOUD, 69)),
                screenshot(Value::Null)
            ])
        )]),
        json!({(SCREEN):[empty_updates(), "CHAT_SEND_PLAIN_FORBIDDEN"]}),
        &[SCREEN, MEDIA],
    );
    let holes = [
        hole(SCREEN, 0, at(&notice(69), 0)),
        hole(SCREEN, 1, at(&notice(0), 0)),
    ];
    assert_eq!(
        run(input, &holes),
        json!({
            "trace":[refused(TARGET, json!("mediaRestricted"))],
            "payloads":{(SCREEN):[notice(69), notice(0)],(MEDIA):[]},
            "secret":{}
        })
    );
}

#[test]
fn single_media_carries_the_thread_reply_entities_silence_and_price() {
    let map = join(&[
        w(&[0x57af76ca, 0x00200081]),
        user_peer(TARGET),
        reply(1, 30, &[w(&[30])]),
        w(&[0xf9c44144]),
        geo(1.25, 2.5, Some(15)),
        text(""),
        long(0),
        long(12),
    ]);
    let contact = join(&[
        w(&[0x57af76ca, 0x000000a9]),
        user_peer(TARGET),
        reply(1, 70, &[w(&[30])]),
        w(&[0xf8ab7dfb]),
        text("12025550123"),
        text("Ada"),
        text("Lovelace"),
        text(""),
        text("card"),
        long(0),
        vector(&[bold(0, 4)]),
    ]);
    let dice = join(&[
        w(&[0x57af76ca, 129]),
        user_peer(TARGET),
        reply(1, 30, &[w(&[30])]),
        w(&[0xe66fbf7b]),
        text("🎲"),
        text(""),
        long(0),
    ]);
    let input = scene(
        json!([batch_to(
            TARGET,
            Some(30),
            json!([
                {"kind":"map","map":{"latitude":1.25,"longitude":2.5,"radius":15},"stars":12},
                {"kind":"media","text":"card","entities":[{"from":0,"through":4}],
                    "reply":message_id(TARGET,CLOUD,70),"silent":true,
                    "media":{"type":"contact","first":"Ada","last":"Lovelace","phone":"12025550123"}},
                {"kind":"media","media":{"type":"dice","emoji":"🎲"}}
            ])
        )]),
        json!({(MEDIA):[empty_updates(), empty_updates(), empty_updates()]}),
        &[MEDIA, SEND, ALBUM],
    );
    let holes = [
        hole(MEDIA, 0, at(&map, 8)),
        hole(MEDIA, 1, at(&contact, 20)),
        hole(MEDIA, 2, at(&dice, 0)),
    ];
    assert_eq!(
        run(input, &holes),
        json!({
            "trace":[done()],
            "payloads":{(MEDIA):[map, contact, dice],(SEND):[],(ALBUM):[]},
            "secret":{}
        })
    );
}

#[test]
fn a_single_send_maps_server_refusals_to_reasons_and_hides_file_reference_errors() {
    let errors = [
        ("FILE_REFERENCE_EXPIRED", Value::Null),
        ("FILEREF_INVALID", Value::Null),
        ("BALANCE_TOO_LOW_7", json!("starsBalanceTooLow")),
        ("PEER_FLOOD", json!("flood")),
        ("SENDING_TOO_FAST", json!("sendingTooFast")),
        ("USER_BANNED_IN_CHANNEL", json!("publicBan")),
        ("SLOWMODE_WAIT_10", json!("slowmodeActive")),
        ("SCHEDULE_TOO_MUCH", json!("tooMuchScheduled")),
        ("VOICE_MESSAGES_FORBIDDEN", json!("voiceMessagesForbidden")),
        ("PRIVACY_PREMIUM_REQUIRED", json!("nonPremiumMessagesForbidden")),
        ("MESSAGE_EMPTY", Value::Null),
    ];
    let actions = errors
        .iter()
        .map(|_| batch_to(TARGET, None, json!([plain("no")])))
        .collect::<Vec<_>>();
    let request = join(&[
        w(&[0xfef48f62, 128]),
        user_peer(TARGET),
        text("no"),
        long(0),
    ]);
    let replies = errors.iter().map(|(error, _)| *error).collect::<Vec<_>>();
    let holes = (0..errors.len())
        .map(|index| hole(SEND, index, at(&request, 0)))
        .collect::<Vec<_>>();
    assert_eq!(
        run(
            scene(json!(actions), json!({(SEND):replies}), &[SEND]),
            &holes
        ),
        json!({
            "trace":errors.iter().map(|(_, reason)| refused(TARGET, reason.clone())).collect::<Vec<_>>(),
            "payloads":{(SEND):vec![request; errors.len()]},
            "secret":{}
        })
    );
}

#[test]
fn a_direct_messages_channel_addresses_the_recipient_and_debits_only_accepted_albums() {
    let channel_peer = join(&[w(&[0x27bcbbfc]), long(401), long(2401)]);
    let album = |flags: u32, to: Bytes, entities: bool, price: i64| {
        let caption = |value: &str| {
            join(&[
                long(0),
                text(value),
                if entities {
                    vector(&[mention(0, 3, SOURCE)])
                } else {
                    Vec::new()
                },
            ])
        };
        let single = u32::from(entities);
        join(&[
            w(&[0x1bf89d74, flags]),
            channel_peer.clone(),
            to,
            w(&[0x1cb5c415, 2, 0x1cc6e91f, single]),
            input_photo(311),
            caption("one"),
            w(&[0x1cc6e91f, single]),
            input_photo(312),
            caption("two"),
            long(price),
        ])
    };
    let with_reply = album(
        0x002000a1,
        reply(32, 70, &[user_peer(SOURCE)]),
        false,
        14,
    );
    let recipient = album(
        0x00200081,
        join(&[w(&[0x69d66c45]), user_peer(SOURCE)]),
        true,
        18,
    );
    let entry = |id: i64, caption: &str, stars: i64, reply: Value| {
        let mut value = photo(id, Some(900), caption);
        value["stars"] = json!(stars);
        value["reply"] = reply;
        value
    };
    let mut silent = entry(311, "one", 7, message_id(CHANNEL, CLOUD, 70));
    silent["silent"] = json!(true);
    let mentioned = |id: i64, caption: &str| {
        let mut value = entry(id, caption, 9, Value::Null);
        value["entities"] = json!([{"from":0,"through":3,"peer":SOURCE}]);
        value
    };
    let status = join(&[
        w(&[0x6c9ce8ed, 0, 0xbbb6b4a3]),
        long(100),
        w(&[0]),
        vector(&[]),
        vector(&[]),
    ]);
    let mut input = scene(
        json!([
            batch_to(
                CHANNEL,
                Some(SOURCE),
                json!([silent, entry(312, "two", 7, Value::Null)])
            ),
            batch_to(
                CHANNEL,
                Some(SOURCE),
                json!([mentioned(311, "one"), mentioned(312, "two")])
            ),
            batch_to(
                CHANNEL,
                Some(SOURCE),
                json!([mentioned(311, "one"), mentioned(312, "two")])
            ),
        ]),
        json!({
            (STATUS):[status],
            (ALBUM):[empty_updates(), "FILE_REFERENCE_EXPIRED", "PEER_FLOOD"]
        }),
        &[ALBUM],
    );
    input["monoforum"] = json!(true);
    input["stars"] = json!(true);
    let first_entry = 4 + 4 + channel_peer.len() + reply(32, 70, &[user_peer(SOURCE)]).len() + 16;
    let random = |start: usize, entities: usize| {
        let one = start + input_photo(311).len();
        let two = one + 8 + 4 + entities + 8 + input_photo(312).len();
        [one, two]
    };
    let [one, two] = random(first_entry, 0);
    let recipient_start = 4 + 4 + channel_peer.len() + 4 + user_peer(SOURCE).len() + 16;
    let [three, four] = random(recipient_start, vector(&[mention(0, 3, SOURCE)]).len());
    let holes = [
        hole(ALBUM, 0, one),
        hole(ALBUM, 0, two),
        hole(ALBUM, 1, three),
        hole(ALBUM, 1, four),
        hole(ALBUM, 2, three),
        hole(ALBUM, 2, four),
    ];
    let balance = json!([86, [-7, -7]]);
    let sent = |base: Value| {
        let mut value = base;
        value["stars"] = balance.clone();
        value
    };
    assert_eq!(
        run(input, &holes),
        json!({
            "trace":[
                sent(done()),
                sent(refused(CHANNEL, Value::Null)),
                sent(refused(CHANNEL, json!("flood")))
            ],
            "payloads":{(ALBUM):[with_reply, recipient.clone(), recipient]},
            "secret":{}
        })
    );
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
    let answer = |value: &str, id: i32| {
        json!({"kind":"text","text":value,"reply":message_id(CHANNEL,CLOUD,id)})
    };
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

#[test]
fn an_unknown_peer_completes_single_messages_silently_and_fails_albums_and_secret_chats() {
    let grouped = json!([photo(321, Some(7), "one"), photo(322, Some(7), "two")]);
    let mut input = scene(
        json!([
            batch_to(1399, None, json!([plain("unaddressed")])),
            batch_to(1399, None, grouped),
            batch_to(SECRET, None, json!([plain("secret")])),
            batch_to(SECRET + 1, None, json!([plain("secret")])),
            batch_to(SECRET + 2, None, json!([plain("secret")])),
        ]),
        json!({}),
        &[SEND, MEDIA, ALBUM, PART, "messages.sendEncrypted"],
    );
    input["secrets"] = json!([
        {"id":40,"user":SOURCE,"state":"none"},
        {"id":41,"user":SOURCE,"state":"terminated"},
        {"id":42,"user":SOURCE,"state":"handshake"}
    ]);
    assert_eq!(
        run(input, &[]),
        json!({
            "trace":[
                done(),
                refused(1399, Value::Null),
                refused(SECRET, Value::Null),
                refused(SECRET + 1, Value::Null),
                refused(SECRET + 2, Value::Null)
            ],
            "payloads":{(SEND):[],(MEDIA):[],(ALBUM):[],(PART):[],"messages.sendEncrypted":[]},
            "secret":{"messages.sendEncrypted":[],"messages.sendEncryptedFile":[]}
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
    let document_file = 8
        + user_peer(TARGET).len()
        + reply(0, 62, &[]).len()
        + 12;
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
