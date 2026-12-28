use serde_json::{json, Value};

type Bytes = Vec<u8>;

const EDIT: &str = "messages.editMessage";
const WELCOME: &str = "ephemeral.editMessage";
const PART: &str = "upload.saveFilePart";
const UPLOAD: &str = "messages.uploadMedia";
const PEER: i64 = 1301;

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|v| v.to_le_bytes()).collect()
}
fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}
fn double(value: f64) -> Bytes {
    value.to_le_bytes().to_vec()
}
fn tl(bytes: &[u8]) -> Bytes {
    assert!(bytes.len() < 254);
    let mut data = vec![bytes.len() as u8];
    data.extend_from_slice(bytes);
    data.resize((data.len() + 3) & !3, 0);
    data
}
fn string(value: &str) -> Bytes {
    tl(value.as_bytes())
}
fn vector(items: &[Bytes]) -> Bytes {
    [words(&[0x1cb5c415, items.len() as u32]), items.concat()].concat()
}
fn unhex(text: &str) -> Bytes {
    (0..text.len())
        .step_by(2)
        .map(|at| u8::from_str_radix(&text[at..at + 2], 16).unwrap())
        .collect()
}
fn payloads(result: &Value, method: &str) -> Vec<Bytes> {
    result["rpc"][method]
        .as_array()
        .unwrap()
        .iter()
        .map(|value| unhex(value.as_str().unwrap()))
        .collect()
}
fn batch(inputs: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    let results = crate::common::batch("linked-pending_send_edit", &inputs);
    assert_eq!(results.len(), inputs.len());
    results
}
fn account(actions: Vec<Value>, replies: Value) -> Value {
    json!({"users":[1000,1301,1302],"actions":actions,"replies":replies})
}
fn ok() -> Value {
    json!(words(&[0xe317af7e]))
}
fn id(namespace: i32, id: i32) -> Value {
    json!([PEER, namespace, id])
}
fn store(namespace: i32, number: i32, media: Vec<Value>) -> Value {
    json!({"op":"store","message":id(namespace, number),"media":media})
}
fn edit(namespace: i32, number: i32, text: &str) -> Value {
    json!({"op":"edit","message":id(namespace, number),"text":text})
}
fn read(number: i32) -> Value {
    json!({"op":"message","message":id(0, number)})
}
fn with(mut action: Value, key: &str, value: Value) -> Value {
    action[key] = value;
    action
}
fn local(number: i64) -> Value {
    json!({"local":number})
}
fn file(number: i64) -> Value {
    json!({"kind":"file","namespace":2,"id":number,"resource":local(number),"mime":"application/octet-stream","size":3})
}
fn progress(value: i64) -> Value {
    json!(["progress", value])
}
fn done(applied: bool) -> Value {
    json!(["done", applied])
}
fn sent() -> Value {
    json!([true, [progress(0), done(true)]])
}
fn skipped() -> Value {
    json!([true, [progress(0), done(false)]])
}
fn failed(error: &str) -> Value {
    json!([false, [progress(0), ["error", error]]])
}
fn peer() -> Bytes {
    [words(&[0xdde8a54c]), long(PEER), long(PEER + 1000)].concat()
}
fn request(flags: u32, number: i32, text: &str, tail: &[Bytes]) -> Bytes {
    [
        words(&[0x56a3cbbd, flags]),
        peer(),
        words(&[number as u32]),
        string(text),
        tail.concat(),
    ]
    .concat()
}
fn bold() -> Bytes {
    words(&[0xbd610bc9, 0, 1])
}
fn text_with_entities(value: &str) -> Bytes {
    [words(&[0x751f3146]), string(value), vector(&[])].concat()
}
fn server_message(number: i32, media: &[Bytes]) -> Bytes {
    let flags = (1 << 8) | if media.is_empty() { 0 } else { 1 << 9 };
    [
        words(&[0xf901a47e, flags, 0, number as u32]),
        words(&[0x59511722]),
        long(1000),
        words(&[0x59511722]),
        long(PEER),
        words(&[7100]),
        string("edited"),
        media.concat(),
    ]
    .concat()
}
fn updates(constructor: u32, message: Bytes) -> Value {
    json!([
        words(&[0x74ae4240]),
        vector(&[[words(&[constructor]), message, words(&[1, 1])].concat()]),
        vector(&[]),
        vector(&[]),
        words(&[7100, 0])
    ]
    .concat())
}

#[test]
fn edit_without_media_builds_flags_and_maps_errors() {
    let dice = json!({"kind":"dice","emoji":"d"});
    let mut actions = vec![
        store(0, 5, vec![dice]),
        store(0, 6, vec![]),
        edit(0, 4, "x"),
        edit(0, 5, ""),
        with(
            with(
                with(edit(0, 6, "new"), "entities", json!([[0, 1], [1, 2, 1302]])),
                "disableUrlPreview",
                json!(true),
            ),
            "leading",
            json!(true),
        ),
        with(edit(0, 6, "t"), "invert", json!(true)),
        with(edit(0, 6, "t"), "leading", json!(false)),
    ];
    actions.extend((0..7).map(|_| edit(0, 6, "t")));
    let replies = vec![
        ok(),
        ok(),
        ok(),
        json!("MESSAGE_NOT_MODIFIED"),
        json!("MESSAGE_TOO_LONG"),
        json!("MEDIA_GROUPED_INVALID"),
        json!("CHAT_SEND_MEDIA_FORBIDDEN"),
        json!("CHAT_SEND_FORBIDDEN_TODAY"),
        json!("FILE_REFERENCE_0_EXPIRED"),
        json!("FILEREF_INVALID"),
        json!("FILEREF_INVALID"),
        ok(),
    ];
    let results = batch(vec![account(actions, json!({ (EDIT): replies }))]);

    assert_eq!(
        results[0]["trace"],
        json!([
            skipped(),
            skipped(),
            sent(),
            sent(),
            sent(),
            skipped(),
            failed("textTooLong"),
            failed("invalidGrouping"),
            failed("restricted"),
            failed("generic"),
            [false, [progress(0), progress(0), ["error", "generic"]]],
            [true, [progress(0), progress(0), done(true)]],
        ])
    );
    let mention = [
        words(&[0x208e68c9, 1, 1, 0xf21158c6]),
        long(1302),
        long(2302),
    ]
    .concat();
    let plain = request(2048, 6, "t", &[]);
    let mut expected = vec![
        request(67594, 6, "new", &[vector(&[bold(), mention])]),
        request(2048 | 65536, 6, "t", &[]),
    ];
    expected.extend((0..10).map(|_| plain.clone()));
    assert_eq!(payloads(&results[0], EDIT), expected);
}

#[test]
fn scheduled_quick_reply_and_welcome_messages_use_their_own_fields() {
    let actions = vec![
        store(3, 7, vec![]),
        with(store(5, 8, vec![]), "thread", json!(44)),
        store(9, 9, vec![]),
        edit(3, 7, ""),
        with(edit(3, 7, "s"), "scheduleTime", json!(8000)),
        with(
            with(edit(3, 7, "s"), "scheduleTime", json!(8000)),
            "repeat",
            json!(86400),
        ),
        edit(5, 8, "q"),
        edit(9, 9, "w"),
        with(
            with(edit(9, 9, "w"), "entities", json!([[0, 1]])),
            "invert",
            json!(true),
        ),
        with(
            with(edit(9, 9, "w"), "leading", json!(true)),
            "rich",
            json!({"text":"r"}),
        ),
    ];
    let results = batch(vec![account(
        actions,
        json!({ (EDIT): [ok(), ok(), ok(), ok()], (WELCOME): [ok(), ok(), ok()] }),
    )]);

    assert_eq!(
        results[0]["trace"],
        json!([sent(), sent(), sent(), sent(), sent(), sent(), sent()])
    );
    assert_eq!(
        payloads(&results[0], EDIT),
        vec![
            request(34816, 7, "", &[words(&[7000])]),
            request(296960, 7, "s", &[words(&[8000, 0])]),
            request(296960, 7, "s", &[words(&[8000, 86400])]),
            request(133120, 8, "q", &[words(&[44])]),
        ]
    );
    let welcome = |flags: u32, tail: &[Bytes]| {
        [
            words(&[0x22bae135, flags]),
            peer(),
            words(&[0xb98886cf, 9]),
            string("w"),
            tail.concat(),
        ]
        .concat()
    };
    let rich = [
        words(&[0xe4c449fc, 0]),
        vector(&[[words(&[0x467a0766, 0x744694e0]), string("r")].concat()]),
    ]
    .concat();
    assert_eq!(
        payloads(&results[0], WELCOME),
        vec![
            welcome(193, &[]),
            welcome(227, &[vector(&[bold()])]),
            welcome(193 | 16 | 32, &[rich]),
        ]
    );
}

#[test]
fn replacement_media_is_uploaded_before_the_edit() {
    let todo = json!({"kind":"todo","flags":3});
    let map = json!({"kind":"map","accuracy":5.0});
    let actions = vec![
        store(0, 5, vec![]),
        with(edit(0, 5, "a"), "media", todo),
        with(edit(0, 5, "b"), "media", json!({"kind":"action"})),
        with(edit(0, 5, "c"), "media", map),
        with(
            with(edit(0, 5, "d"), "stickers", json!([file(81)])),
            "media",
            json!({"kind":"dice","emoji":"d"}),
        ),
        json!({"op":"sticker","file":file(81)}),
    ];
    let failing = vec![
        store(0, 5, vec![]),
        json!({"op":"resource","resource":local(31),"bytes":[97,98,99]}),
        with(edit(0, 5, "e"), "media", file(31)),
    ];
    let results = batch(vec![
        account(actions, json!({ (EDIT): [ok(), ok(), ok(), ok()] })),
        account(failing, json!({ (PART): ["BAD_PART"], (EDIT): [ok()] })),
    ]);

    let uploaded = json!([true, [progress(270), done(true)]]);
    assert_eq!(
        results[0]["trace"],
        json!([
            [true, [done(true)]],
            [true, [done(true)]],
            uploaded,
            uploaded,
            true
        ])
    );
    let todo = [
        words(&[0x9fc55fde, 0x49b92a26, 3]),
        text_with_entities("list"),
        vector(&[[words(&[0xcba9a52f, 1]), text_with_entities("item")].concat()]),
    ]
    .concat();
    let point = [
        words(&[0xf9c44144, 0x48222faf, 1]),
        double(1.5),
        double(2.5),
        words(&[5]),
    ]
    .concat();
    assert_eq!(
        payloads(&results[0], EDIT),
        vec![
            request(18432, 5, "a", &[todo]),
            request(2048, 5, "b", &[]),
            request(18432, 5, "c", &[point]),
            request(
                18432,
                5,
                "d",
                &[[words(&[0xe66fbf7b]), string("d")].concat()]
            ),
        ]
    );
    assert_eq!(
        results[1]["trace"],
        json!([[true, [progress(270), done(true)]]])
    );
    assert_eq!(payloads(&results[1], PART).len(), 1);
    assert_eq!(
        payloads(&results[1], EDIT),
        vec![request(2048, 5, "e", &[])]
    );
}

#[test]
fn uploaded_bytes_move_to_the_cloud_document_from_the_reply() {
    let actions = vec![
        store(0, 5, vec![]),
        json!({"op":"resource","resource":local(31),"bytes":[97,98,99]}),
        with(edit(0, 5, "new"), "media", file(31)),
        read(5),
        json!({"op":"data","resource":{"cloud":61}}),
    ];
    let document = [
        words(&[0x52d8ccd9, 1, 0x8fd4c4d8, 0]),
        long(61),
        long(561),
        tl(&[6, 7]),
        words(&[100]),
        string("application/octet-stream"),
        long(3),
        words(&[2]),
        vector(&[]),
    ]
    .concat();
    let results = batch(vec![account(
        actions,
        json!({ (PART): [words(&[0x997275b5])], (EDIT): [updates(0xe40370a3, server_message(5, &[document]))] }),
    )]);

    assert_eq!(
        results[0]["trace"],
        json!([
            [true, [progress(270), progress(10000), done(true)]],
            ["edited", [["file", 5, 61]], false, false, 0, null],
            "616263",
        ])
    );
    let part = payloads(&results[0], PART).remove(0);
    let uploaded = [
        words(&[0x037c9330, 8, 0xf52ff27f]),
        part[4..12].to_vec(),
        words(&[1]),
        string("file.jpg"),
        string(""),
        string("application/octet-stream"),
        vector(&[]),
    ]
    .concat();
    assert_eq!(
        payloads(&results[0], EDIT),
        vec![request(18432, 5, "new", &[uploaded])]
    );
}

#[test]
fn server_reply_keeps_local_flags_tags_and_paid_media() {
    let paid = json!({"kind":"paid","amount":5,"children":[file(41)]});
    let preview = json!({"kind":"paid","amount":5,"children":[{"kind":"preview"}]});
    let kept = |number: i32, media: &Value| {
        with(
            with(
                store(0, number, vec![media.clone()]),
                "incoming",
                json!(true),
            ),
            "live",
            json!(true),
        )
    };
    let constructors = [0xe40370a3_u32, 0x1f2b0afd, 0x1b3f4df7, 0x62ba04d9];
    let mut actions = Vec::new();
    let mut replies = Vec::new();
    for (index, constructor) in constructors.iter().enumerate() {
        let number = 12 + index as i32;
        actions.extend([kept(number, &paid), edit(0, number, "new"), read(number)]);
        replies.push(updates(*constructor, server_message(number, &[])));
        let number = 22 + index as i32;
        actions.extend([
            store(0, number, vec![preview.clone()]),
            edit(0, number, "new"),
            read(number),
        ]);
        replies.push(updates(*constructor, server_message(number, &[])));
    }
    let results = batch(vec![account(actions, json!({ (EDIT): replies }))]);

    let preserved = json!([
        "edited",
        [["paid", 5, [["file", 2, 41]]]],
        true,
        true,
        0,
        null
    ]);
    let replaced = json!(["edited", [], false, false, 0, null]);
    let expected: Vec<Value> = (0..4)
        .flat_map(|_| [sent(), preserved.clone(), sent(), replaced.clone()])
        .collect();
    assert_eq!(results[0]["trace"], Value::Array(expected));
}

#[test]
fn live_location_updates_build_geo_live_media() {
    let live = json!({"kind":"map","live":900,"accuracy":5.0});
    let location = |number: i32| json!({"op":"location","message":id(0, number)});
    let forwarded = |number: i32| {
        with(
            with(store(0, number, vec![live.clone()]), "live", json!(true)),
            "forwarded",
            json!(true),
        )
    };
    let actions = vec![
        forwarded(10),
        forwarded(11),
        store(0, 12, vec![]),
        with(location(11), "extend", json!(600)),
        with(location(11), "extend", json!(2147483647)),
        with(
            with(
                with(location(11), "coordinate", json!([3.5, 4.5])),
                "heading",
                json!(90),
            ),
            "proximity",
            json!(50),
        ),
        with(location(11), "coordinate", json!([3.5, 4.5, 7])),
        read(11),
        with(location(10), "stop", json!(true)),
        read(10),
        location(12),
        location(13),
        json!({"op":"location","message":[1999,0,10]}),
    ];
    let results = batch(vec![account(
        actions,
        json!({ (EDIT): [ok(), ok(), ok(), "MESSAGE_ID_INVALID", "MESSAGE_ID_INVALID"] }),
    )]);

    let untouched = json!(["original", ["map"], false, true, -1, [3, "sig"]]);
    let stopped = json!(["original", ["map"], false, false, -1, [3, "sig"]]);
    assert_eq!(results[0]["trace"], json!([untouched, stopped]));
    let sent = |number: u32, media: Bytes| {
        [words(&[0x56a3cbbd, 16384]), peer(), words(&[number]), media].concat()
    };
    let point = |flags: u32, latitude: f64, longitude: f64, tail: &[u32]| {
        [
            words(&[0x48222faf, flags]),
            double(latitude),
            double(longitude),
            words(tail),
        ]
        .concat()
    };
    let moving = |flags: u32, geo: Bytes, tail: &[u32]| {
        [words(&[0x971fa843, flags]), geo, words(tail)].concat()
    };
    let stored = point(1, 1.5, 2.5, &[5]);
    assert_eq!(
        payloads(&results[0], EDIT),
        vec![
            sent(11, moving(2, stored.clone(), &[1500])),
            sent(11, moving(2, stored, &[2147483647])),
            sent(11, moving(14, point(0, 3.5, 4.5, &[]), &[90, 900, 50])),
            sent(11, moving(2, point(1, 3.5, 4.5, &[7]), &[900])),
            sent(10, moving(1, point(0, 1.5, 2.5, &[]), &[])),
        ]
    );
}

#[test]
fn rich_text_images_are_uploaded_once_per_content_and_fall_back_without_media() {
    let resource =
        |number: i64, data: &[u8]| json!({"op":"resource","resource":local(number),"bytes":data});
    let rich = |number: i64, text: &str| {
        let image = json!({"kind":"image","namespace":1,"id":number,"resource":local(number)});
        with(edit(0, 5, text), "rich", json!({"text":"r","image":image}))
    };
    let actions = vec![
        store(0, 5, vec![]),
        resource(31, b"abc"),
        resource(32, b"abc"),
        resource(33, b"xyz"),
        rich(31, "a"),
        rich(32, "b"),
        rich(33, "c"),
    ];
    let photo = json!([
        words(&[0xe216eb63, 1, 0xfb197a65, 0]),
        long(701),
        long(801),
        tl(&[4]),
        words(&[100]),
        vector(&[[words(&[0x75c78e60]), string("m"), words(&[10, 10, 3])].concat()]),
        words(&[2])
    ]
    .concat());
    let results = batch(vec![account(
        actions,
        json!({ (PART): [words(&[0x997275b5]), words(&[0x997275b5])], (UPLOAD): [photo, "MEDIA_INVALID"], (EDIT): [ok(), ok(), ok()] }),
    )]);

    assert_eq!(results[0]["trace"], json!([sent(), sent(), sent()]));
    assert_eq!(payloads(&results[0], PART).len(), 2);
    assert_eq!(payloads(&results[0], UPLOAD).len(), 2);
    let paragraph = [words(&[0x467a0766, 0x744694e0]), string("r")].concat();
    let block = |id: i64| {
        [
            words(&[0x1759c560, 0]),
            long(id),
            words(&[0x6f747657, 0x744694e0, 0, 0x744694e0, 0]),
        ]
        .concat()
    };
    let uploaded = [
        words(&[0xe4c449fc, 4]),
        vector(&[paragraph.clone(), block(701)]),
        vector(&[[words(&[0x3bb3b94a]), long(701), long(801), tl(&[4])].concat()]),
    ]
    .concat();
    let local_only = [words(&[0xe4c449fc, 0]), vector(&[paragraph, block(33)])].concat();
    assert_eq!(
        payloads(&results[0], EDIT),
        vec![
            request(8390656, 5, "a", &[uploaded.clone()]),
            request(8390656, 5, "b", &[uploaded]),
            request(8390656, 5, "c", &[local_only]),
        ]
    );
}
