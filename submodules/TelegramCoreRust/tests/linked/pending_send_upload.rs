use serde_json::{json, Value};

type Bytes = Vec<u8>;
const PART: &str = "upload.saveFilePart";
const UPLOAD: &str = "messages.uploadMedia";
const GIFS: &str = "messages.getSavedGifs";
const RECENT: &str = "messages.getRecentStickers";
const FAVED: &str = "messages.getFavedStickers";
const SET: &str = "messages.getStickerSet";
const PEER: i64 = 1301;
const SECRET: i64 = (3_i64 << 32) | 20;
const OCTET: &str = "application/octet-stream";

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
fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|byte| format!("{byte:02x}")).collect()
}
fn truth() -> Value {
    json!(words(&[0x997275b5]))
}
fn batch(inputs: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    let results = crate::common::batch("linked-pending_send_upload", &inputs);
    assert_eq!(results.len(), inputs.len());
    results
}
fn account(actions: Vec<Value>, replies: Value) -> Value {
    json!({"users":[1000,1301],"actions":actions,"replies":replies})
}
fn local(id: i64) -> Value {
    json!({"local":id})
}
fn cloud(id: i64) -> Value {
    json!({"cloud":id,"reference":[1,2,3]})
}
fn stored(id: i64, data: &[u8]) -> Value {
    json!({"op":"resource","resource":local(id),"bytes":data})
}
fn image(id: i64, resource: Value) -> Value {
    json!({"kind":"image","namespace":1,"id":id,"resource":resource})
}
fn file(id: i64, resource: Value, mime: &str, attributes: Vec<Value>) -> Value {
    json!({"kind":"file","namespace":2,"id":id,"resource":resource,"mime":mime,"size":3,"attributes":attributes})
}
fn named(name: &str) -> Value {
    json!({"kind":"name","name":name})
}
fn sticker(pack: Value) -> Value {
    json!({"kind":"sticker","alt":"s","pack":pack})
}
fn autoclear(seconds: i32) -> Value {
    json!({"kind":"autoclear","seconds":seconds})
}
fn spoiler() -> Value {
    json!({"kind":"spoiler"})
}
fn timestamp(seconds: i32) -> Value {
    json!({"kind":"videoTimestamp","seconds":seconds})
}
fn embedded() -> Value {
    json!({"kind":"stickers","files":[file(81, cloud(81), OCTET, vec![]), file(82, local(82), OCTET, vec![])]})
}
fn prepare(peer: i64, media: Value, attributes: Vec<Value>) -> Value {
    json!({"op":"prepare","peer":peer,"media":[media],"attributes":attributes})
}
fn with(mut action: Value, key: &str, value: Value) -> Value {
    action[key] = value;
    action
}
fn progress(value: i64) -> Value {
    json!(["progress", value, [], "uploading"])
}
fn done(body: Value, key: Value) -> Value {
    json!(["content", body, key, false])
}
fn media_body(bytes: &[u8]) -> Value {
    json!(["media", hex(bytes), "caption"])
}
fn media(bytes: &[u8]) -> Value {
    done(media_body(bytes), Value::Null)
}
fn text() -> Value {
    done(json!(["text", "caption"]), Value::Null)
}
fn uploaded(bytes: &[u8]) -> Value {
    json!(["media", true, [progress(10000), media(bytes)]])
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
fn part_file(part: &[u8], data: &[u8]) -> Bytes {
    let id = part[4..12].to_vec();
    assert_eq!(
        part,
        [words(&[0xb304a621]), id.clone(), words(&[0]), tl(data)].concat()
    );
    [
        words(&[0xf52ff27f]),
        id,
        words(&[1]),
        string("file.jpg"),
        string(""),
    ]
    .concat()
}
fn peer() -> Bytes {
    [words(&[0xdde8a54c]), long(PEER), long(PEER + 1000)].concat()
}
fn upload_request(media: Bytes) -> Bytes {
    [words(&[0x14967978, 0]), peer(), media].concat()
}
fn input_photo(id: i64, reference: &[u8]) -> Bytes {
    [
        words(&[0x3bb3b94a]),
        long(id),
        long(id + 100),
        tl(reference),
    ]
    .concat()
}
fn input_document(id: i64, access: i64, reference: &[u8]) -> Bytes {
    [words(&[0x1abfb575]), long(id), long(access), tl(reference)].concat()
}
fn photo_media(flags: u32, tail: &[Bytes]) -> Bytes {
    [words(&[0xe3af4434, flags]), tail.concat()].concat()
}
fn document_media(flags: u32, tail: &[Bytes]) -> Bytes {
    [words(&[0xa8763ab5, flags]), tail.concat()].concat()
}
fn uploaded_photo(flags: u32, tail: &[Bytes]) -> Bytes {
    [words(&[0x7d8375da, flags]), tail.concat()].concat()
}
fn filename(name: &str) -> Bytes {
    [words(&[0x15590068]), string(name)].concat()
}
fn photo_reply(id: i64, reference: &[u8]) -> Value {
    json!([
        words(&[0xe216eb63, 1, 0xfb197a65, 0]),
        long(id),
        long(id + 100),
        tl(reference),
        words(&[100]),
        vector(&[[words(&[0x75c78e60]), string("m"), words(&[10, 10, 3])].concat()]),
        words(&[2])
    ]
    .concat())
}
fn document(id: i64, reference: &[u8], mime: &str) -> Bytes {
    [
        words(&[0x8fd4c4d8, 0]),
        long(id),
        long(id + 100),
        tl(reference),
        words(&[100]),
        string(mime),
        long(3),
        words(&[2]),
        vector(&[]),
    ]
    .concat()
}
fn empty_reply() -> Value {
    json!(words(&[0x3ded6320]))
}

#[test]
fn file_attributes_map_to_wire_bytes_and_stats_categories() {
    let video = json!({"kind":"video","duration":1.5,"width":4,"height":6,"flags":0});
    let round = json!({"kind":"video","duration":2.5,"width":4,"height":6,"flags":11,"preload":100,"cover":0.5,
        "codec":"av1","layouts":[[10,1,1,0],[20,0,0,1]]});
    let bare = json!({"kind":"video","duration":1.5,"width":4,"height":6,"flags":0,"cover":0.0,"layouts":[]});
    let voice = json!({"kind":"audio","voice":true,"duration":3,"waveform":[1,2,3]});
    let music = json!({"kind":"audio","voice":false,"duration":4,"title":"T","performer":"P"});
    let lists = json!([
        [],
        [{"kind":"animated"}, named("a.bin"), {"kind":"size","width":10,"height":20}, {"kind":"linkedStickers"},
         {"kind":"large"}, {"kind":"validated"}, {"kind":"noPremium"}, {"kind":"customEmoji","alt":"e","pack":null}],
        [sticker(Value::Null), sticker(json!("animatedEmoji")), sticker(json!("premiumGifts")), sticker(json!("cats")),
         sticker(json!([7, 8])), {"kind":"sticker","alt":"m","pack":null,"mask":[1, 0.5, -0.25, 2.0]}],
        [video],
        [round],
        [bare],
        [voice],
        [music],
        [video, voice],
    ]);
    let results = batch(vec![json!({ "fileAttributes": lists })]);

    let empty_set = words(&[0xffb62b95]);
    let plain_sticker = |set: Bytes| [words(&[0x6319d612, 0]), string("s"), set].concat();
    let video_wire = |flags: u32, duration: f64, tail: Bytes| {
        [
            words(&[0x34b22519, flags]),
            double(duration),
            words(&[4, 6]),
            tail,
        ]
        .concat()
    };
    let event = |flags: u32, pts: i64, layout: u32| {
        [
            words(&[0xbf7291fb, flags]),
            long(pts),
            words(&[0x5617ad8a, layout]),
        ]
        .concat()
    };
    let plain_video = video_wire(0, 1.5, Vec::new());
    let voice_wire = [words(&[0x9852f9c6, 0x404, 3]), tl(&[1, 2, 3])].concat();
    let expected = vec![
        ("file", vec![]),
        (
            "file",
            vec![
                words(&[0x11b58939]),
                filename("a.bin"),
                words(&[0x6c37c15c, 10, 20]),
                words(&[0x9801d2f7]),
            ],
        ),
        (
            "file",
            vec![
                plain_sticker(empty_set.clone()),
                plain_sticker(empty_set.clone()),
                plain_sticker(empty_set.clone()),
                plain_sticker([words(&[0x861cc8a0]), string("cats")].concat()),
                plain_sticker([words(&[0x9de7a269]), long(7), long(8)].concat()),
                [
                    words(&[0x6319d612, 1]),
                    string("m"),
                    empty_set.clone(),
                    words(&[0xaed6dbb2, 1]),
                    double(0.5),
                    double(-0.25),
                    double(2.0),
                ]
                .concat(),
            ],
        ),
        ("video", vec![plain_video.clone()]),
        (
            "voiceMessages",
            vec![video_wire(
                127,
                2.5,
                [
                    words(&[100]),
                    double(0.5),
                    string("av1"),
                    words(&[0xd42e08eb]),
                    vector(&[event(1, 10, 1), event(0, 20, 2)]),
                ]
                .concat(),
            )],
        ),
        ("video", vec![plain_video.clone()]),
        ("voiceMessages", vec![voice_wire.clone()]),
        (
            "audio",
            vec![[words(&[0x9852f9c6, 3, 4]), string("T"), string("P")].concat()],
        ),
        ("video", vec![plain_video, voice_wire]),
    ];
    let expected: Vec<Value> = expected
        .into_iter()
        .map(|(category, wire)| {
            json!({"category":category,"wire":wire.iter().map(|bytes| hex(bytes)).collect::<Vec<_>>()})
        })
        .collect();
    assert_eq!(results, vec![Value::Array(expected)]);
}

#[test]
fn webpages_dice_and_secret_media_resolve_without_uploading() {
    let web = json!({"kind":"web","url":"https://t.me/x"});
    let large = |value: Value| json!({"kind":"web","large":value});
    let direct = |action: Value| with(action, "direct", json!(true));
    let empty = with(image(23, local(23)), "empty", json!(true));
    let actions = vec![
        prepare(PEER, web.clone(), vec![]),
        prepare(PEER, web.clone(), vec![large(json!(true))]),
        prepare(PEER, web.clone(), vec![large(json!(false))]),
        prepare(PEER, web.clone(), vec![large(Value::Null)]),
        direct(prepare(PEER, web.clone(), vec![large(json!(true))])),
        direct(prepare(PEER, web.clone(), vec![large(json!(false))])),
        direct(prepare(PEER, web, vec![])),
        prepare(PEER, json!({"kind":"dice","emoji":"\u{1F3B2}"}), vec![]),
        prepare(PEER, empty.clone(), vec![]),
        direct(prepare(PEER, empty, vec![])),
        prepare(SECRET, image(91, json!({"secret":91})), vec![]),
        prepare(
            SECRET,
            file(92, cloud(92), OCTET, vec![sticker(json!("cats"))]),
            vec![],
        ),
        prepare(
            PEER,
            with(image(21, local(21)), "cloudReference", json!(601)),
            vec![],
        ),
        direct(prepare(
            PEER,
            json!({"kind":"paid","amount":5,"children":[with(image(24, local(24)), "empty", json!(true))]}),
            vec![],
        )),
    ];
    let results = batch(vec![account(actions, json!({}))]);

    let page = |flags: u32| [words(&[0xc21b8849, flags]), string("https://t.me/x")].concat();
    let single = |kind: &str, event: Value| json!([kind, true, [event]]);
    let secret = [words(&[0x5a17b5e5]), long(91), long(591)].concat();
    assert_eq!(
        results[0]["trace"],
        json!([
            single("text", media(&page(4))),
            single("text", media(&page(5))),
            single("text", media(&page(6))),
            single("text", media(&page(4))),
            single("direct", media(&page(5))),
            single("direct", media(&page(6))),
            single("direct", media(&page(4))),
            single(
                "media",
                media(&[words(&[0xe66fbf7b]), string("\u{1F3B2}")].concat())
            ),
            single("text", text()),
            "none",
            single(
                "media",
                done(
                    json!(["secret", hex(&secret), 3, "01".repeat(32), "02".repeat(32)]),
                    Value::Null
                )
            ),
            single("media", text()),
            single(
                "media",
                media(&photo_media(
                    0,
                    &[[words(&[0x3bb3b94a]), long(601), long(1101), tl(&[1, 2, 3])].concat()]
                ))
            ),
            single("direct", progress(0)),
        ])
    );
}

#[test]
fn stake_dice_needs_an_available_game() {
    let dice = json!({"kind":"dice","emoji":"\u{1F3B2}","amount":1000});
    let actions = vec![
        prepare(PEER, dice.clone(), vec![]),
        json!({"op":"game","hash":"g1"}),
        prepare(PEER, dice, vec![]),
    ];
    let results = batch(vec![account(actions, json!({}))]);

    let trace = &results[0]["trace"];
    assert_eq!(trace[0], json!(["media", false, []]));
    let wire = trace[1][2][0][1][1].as_str().unwrap().to_owned();
    let prefix = hex(&[words(&[0xf3a9244a]), string("g1"), long(1000), vec![32]].concat());
    assert_eq!(&wire[..prefix.len()], prefix);
    assert_eq!(wire.len(), prefix.len() + 70);
    assert_eq!(&wire[wire.len() - 6..], "000000");
    assert_eq!(
        trace[1],
        json!([
            "media",
            true,
            [done(json!(["media", wire, "caption"]), Value::Null)]
        ])
    );
}

#[test]
fn cloud_documents_are_referenced_by_id_and_flags() {
    let cloud_file = |id: i64| file(id, cloud(id), OCTET, vec![named("a.txt")]);
    let query = json!({"kind":"emojiQuery","query":"cat"});
    let actions = vec![
        prepare(PEER, cloud_file(51), vec![]),
        prepare(PEER, cloud_file(52), vec![query, timestamp(9)]),
        prepare(
            PEER,
            file(53, json!({"cloud":53}), OCTET, vec![]),
            vec![spoiler()],
        ),
        json!({"op":"resource","resource":cloud(54),"bytes":[97,98,99]}),
        prepare(SECRET, cloud_file(54), vec![]),
    ];
    let results = batch(vec![account(actions, json!({ (PART): [truth()] }))]);

    let single = |bytes: Bytes| json!(["media", true, [media(&bytes)]]);
    assert_eq!(
        results[0]["trace"],
        json!([
            single(document_media(0, &[input_document(51, 551, &[1, 2, 3])])),
            single(document_media(
                18,
                &[
                    input_document(52, 552, &[1, 2, 3]),
                    words(&[9]),
                    string("cat")
                ]
            )),
            single(document_media(0, &[input_document(53, 553, &[])])),
            json!([
                "media",
                true,
                [
                    progress(10000),
                    done(json!(["secretUpload", "0603bd64", 3, 32, 32]), Value::Null)
                ]
            ]),
        ])
    );
    assert_eq!(payloads(&results[0], PART).len(), 1);
}

#[test]
fn expired_reference_revalidates_through_its_origin() {
    let force = |action: Value| with(action, "force", json!(true));
    let direct = |action: Value| {
        with(
            with(action, "direct", json!(true)),
            "standalone",
            json!(true),
        )
    };
    let hang = |action: Value| with(action, "pending", json!(SET));
    let gif = file(51, cloud(51), "video/mp4", vec![json!({"kind":"animated"})]);
    let stick = |pack: Value| file(52, cloud(52), "image/webp", vec![sticker(pack)]);
    let plain = file(53, cloud(53), OCTET, vec![named("a.txt")]);
    let emoji = file(
        54,
        cloud(54),
        "image/webp",
        vec![json!({"kind":"customEmoji","alt":"e","pack":null})],
    );
    let listed = |list: &str, value: &Value| json!({"op":"stickers","list":list,"file":value});
    let partial = |value: Value| json!({"kind":"info","flags":0,"partial":value});
    let mut packed = stick(Value::Null);
    packed["partial"] = json!({"pack":"cats"});
    let gifs =
        |documents: &[Bytes]| json!([words(&[0x84a02a0d]), long(0), vector(documents)].concat());
    let recents = json!([
        words(&[0x88d37c56]),
        long(0),
        vector(&[]),
        vector(&[]),
        vector(&[])
    ]
    .concat());
    let faves = json!([words(&[0x2cb51097]), long(0), vector(&[]), vector(&[])].concat());
    let cases = vec![
        (
            vec![force(prepare(PEER, gif.clone(), vec![]))],
            json!({ (GIFS): ["GIFS_FAILED", gifs(&[])] }),
        ),
        (
            vec![force(prepare(PEER, stick(Value::Null), vec![]))],
            json!({}),
        ),
        (
            vec![
                listed("recent", &stick(Value::Null)),
                force(prepare(PEER, stick(Value::Null), vec![])),
            ],
            json!({ (RECENT): [recents.clone()] }),
        ),
        (
            vec![
                listed("saved", &stick(Value::Null)),
                force(prepare(PEER, stick(Value::Null), vec![])),
            ],
            json!({ (FAVED): [faves.clone()] }),
        ),
        (
            vec![hang(force(prepare(PEER, packed, vec![])))],
            json!({ (SET): ["SET_FAILED"] }),
        ),
        (
            vec![force(prepare(
                PEER,
                plain.clone(),
                vec![partial(json!("savedSticker"))],
            ))],
            json!({ (FAVED): [faves] }),
        ),
        (
            vec![hang(direct(force(prepare(
                PEER,
                stick(json!("cats")),
                vec![],
            ))))],
            json!({ (SET): ["SET_FAILED"] }),
        ),
        (
            vec![direct(force(prepare(PEER, plain, vec![])))],
            json!({ (SET): [] }),
        ),
        (
            vec![
                listed("recent", &emoji),
                force(prepare(PEER, emoji.clone(), vec![])),
            ],
            json!({ (RECENT): [recents] }),
        ),
        (
            vec![force(prepare(
                PEER,
                with(gif, "namespace", json!(5)),
                vec![timestamp(9)],
            ))],
            json!({ (GIFS): [gifs(&[document(51, &[9, 8, 7], "video/mp4")])] }),
        ),
    ];
    let inputs = cases
        .into_iter()
        .map(|(actions, replies)| {
            let mut all = json!({ (GIFS): [], (RECENT): [], (FAVED): [], (SET): [] });
            for (method, value) in replies.as_object().unwrap() {
                all[method] = value.clone();
            }
            account(actions, all)
        })
        .collect();
    let results = batch(inputs);

    let methods = [GIFS, RECENT, FAVED, SET];
    let requests: Vec<Vec<usize>> = results
        .iter()
        .map(|result| {
            methods
                .iter()
                .map(|method| payloads(result, method).len())
                .collect()
        })
        .collect();
    assert_eq!(
        requests,
        vec![
            vec![2, 0, 0, 0],
            vec![0, 0, 0, 0],
            vec![0, 1, 0, 0],
            vec![0, 0, 1, 0],
            vec![0, 0, 0, 1],
            vec![0, 0, 1, 0],
            vec![0, 0, 0, 1],
            vec![0, 0, 0, 0],
            vec![0, 1, 0, 0],
            vec![1, 0, 0, 0],
        ]
    );
    let set = [
        words(&[0xc8a0ec74, 0x861cc8a0]),
        string("cats"),
        words(&[0]),
    ]
    .concat();
    assert_eq!(payloads(&results[4], SET), vec![set.clone()]);
    assert_eq!(payloads(&results[6], SET), vec![set]);
    assert_eq!(
        payloads(&results[9], GIFS),
        vec![[words(&[0x5cf09635]), long(0)].concat()]
    );
    let outcomes: Vec<Value> = results[..9]
        .iter()
        .map(|result| result["trace"].clone())
        .collect();
    let failed = json!([["media", false, []]]);
    assert_eq!(
        outcomes,
        vec![
            failed.clone(),
            failed.clone(),
            failed.clone(),
            failed.clone(),
            json!([["media", "pending", []]]),
            failed.clone(),
            json!([["direct", "pending", []]]),
            json!([["direct", false, []]]),
            failed,
        ]
    );
    assert_eq!(
        results[9]["trace"],
        json!([[
            "media",
            true,
            [media(&document_media(
                16,
                &[input_document(51, 551, &[9, 8, 7]), words(&[9])]
            ))]
        ]])
    );
}

#[test]
fn photos_upload_once_and_reuse_the_hash_cache() {
    let md5 = [
        0x90, 0x01, 0x50, 0x98, 0x3c, 0xd2, 0x4f, 0xb0, 0xd6, 0x96, 0x3f, 0x7d, 0x28, 0xe1, 0x7f,
        0x72,
    ];
    let cached = json!({"op":"cached","type":"image","hash":md5});
    let photo = image(21, local(11));
    let actions = vec![
        stored(11, b"abc"),
        prepare(PEER, photo.clone(), vec![]),
        cached.clone(),
        prepare(PEER, photo.clone(), vec![autoclear(5), spoiler()]),
        with(prepare(PEER, photo, vec![]), "force", json!(true)),
        cached,
        stored(12, b"xyz"),
        prepare(
            PEER,
            image(22, local(12)),
            vec![autoclear(5), spoiler(), embedded()],
        ),
    ];
    let failing = vec![
        stored(15, b"err"),
        prepare(PEER, image(25, local(15)), vec![]),
        prepare(PEER, image(25, local(15)), vec![]),
    ];
    let secret = vec![
        stored(16, b"sec"),
        prepare(SECRET, image(26, local(16)), vec![]),
    ];
    let results = batch(vec![
        account(
            actions,
            json!({ (PART): [truth(), truth(), truth()], (UPLOAD): [photo_reply(701, &[4, 5]), photo_reply(702, &[6])] }),
        ),
        account(
            failing,
            json!({ (PART): [truth(), truth()], (UPLOAD): ["MEDIA_INVALID", empty_reply()] }),
        ),
        account(secret, json!({ (PART): [truth()] })),
    ]);

    let parts = payloads(&results[0], PART);
    assert_eq!(parts.len(), 3);
    let files = [
        part_file(&parts[0], b"abc"),
        part_file(&parts[1], b"abc"),
        part_file(&parts[2], b"xyz"),
    ];
    assert_eq!(
        payloads(&results[0], UPLOAD),
        vec![
            upload_request(uploaded_photo(0, &[files[0].clone()])),
            upload_request(uploaded_photo(0, &[files[1].clone()])),
        ]
    );
    let first = input_photo(701, &[4, 5]);
    assert_eq!(
        results[0]["trace"],
        json!([
            uploaded(&photo_media(0, &[first.clone()])),
            ["image", 0, 701],
            uploaded(&photo_media(3, &[first, words(&[5])])),
            uploaded(&photo_media(0, &[input_photo(702, &[6])])),
            ["image", 0, 702],
            uploaded(&uploaded_photo(
                7,
                &[
                    files[2].clone(),
                    vector(&[input_document(81, 581, &[1, 2, 3])]),
                    words(&[5])
                ]
            )),
        ])
    );
    let failed = json!(["media", false, [progress(10000)]]);
    assert_eq!(results[1]["trace"], json!([failed, failed]));
    assert_eq!(
        results[2]["trace"],
        json!([[
            "media",
            true,
            [
                progress(10000),
                done(json!(["secretUpload", "0603bd64", 3, 32, 32]), Value::Null)
            ]
        ]])
    );
}
