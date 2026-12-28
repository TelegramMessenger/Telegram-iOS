use serde_json::{json, Value};

type Bytes = Vec<u8>;
const PART: &str = "upload.saveFilePart";
const UPLOAD: &str = "messages.uploadMedia";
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
    let results = crate::common::batch("linked-pending_send_content", &inputs);
    assert_eq!(results.len(), inputs.len());
    results
}
fn account(actions: Vec<Value>, replies: Value) -> Value {
    json!({"users":[1000,1301],"actions":actions,"replies":replies})
}
fn slow(mut input: Value, data: &[u8]) -> Value {
    input["slow"] = json!(if data.is_empty() {
        Vec::new()
    } else {
        tl(data)
    });
    input["replies"]["upload.saveFilePart"] = json!([]);
    input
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
fn late(action: Value, id: i64, data: &[u8]) -> Value {
    with(
        action,
        "late",
        json!([{"resource":local(id),"bytes":data,"untilProgress":[0,1]}]),
    )
}
fn image(id: i64, resource: Value) -> Value {
    json!({"kind":"image","namespace":1,"id":id,"resource":resource})
}
fn file(id: i64, resource: Value, mime: &str, attributes: Vec<Value>) -> Value {
    json!({"kind":"file","namespace":2,"id":id,"resource":resource,"mime":mime,"size":3,"attributes":attributes})
}
fn document_file(id: i64) -> Value {
    file(id, local(id), OCTET, vec![named("a.txt")])
}
fn named(name: &str) -> Value {
    json!({"kind":"name","name":name})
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
fn file_for(parts: &[Bytes], data: &[u8]) -> Bytes {
    let part = parts
        .iter()
        .find(|part| part[16..] == tl(data))
        .expect("uploaded part");
    part_file(part, data)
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
fn uploaded_document(
    flags: u32,
    files: &[Bytes],
    mime: &str,
    attributes: &[Bytes],
    tail: &[Bytes],
) -> Bytes {
    [
        words(&[0x037c9330, flags]),
        files.concat(),
        string(mime),
        vector(attributes),
        tail.concat(),
    ]
    .concat()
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
fn document_reply(id: i64) -> Value {
    json!([words(&[0x52d8ccd9, 1]), document(id, &[6, 7], OCTET)].concat())
}
fn empty_reply() -> Value {
    json!(words(&[0x3ded6320]))
}

const BIG: &str = "upload.saveBigFilePart";
const EDIT: &str = "messages.editMessage";
const WELCOME: &str = "ephemeral.editMessage";
const ABC_MD5: [u8; 16] = [
    0x90, 0x01, 0x50, 0x98, 0x3c, 0xd2, 0x4f, 0xb0, 0xd6, 0x96, 0x3f, 0x7d, 0x28, 0xe1, 0x7f, 0x72,
];

fn cloud_image(id: i64) -> Value {
    with(image(id, local(id)), "cloudReference", json!(id + 700))
}
fn cloud_photo(id: i64) -> Bytes {
    [
        words(&[0x3bb3b94a]),
        long(id),
        long(id + 500),
        tl(&[1, 2, 3]),
    ]
    .concat()
}
fn rich(media: Vec<Value>) -> Value {
    json!({"kind":"rich","text":"r","media":media})
}
fn rich_prepare(media: Vec<Value>) -> Value {
    json!({"op":"prepare","peer":PEER,"media":[],"attributes":[rich(media)]})
}
fn paragraph() -> Bytes {
    [words(&[0x467a0766, 0x744694e0]), string("r")].concat()
}
fn image_block(id: i64) -> Bytes {
    [
        words(&[0x1759c560, 0]),
        long(id),
        words(&[0x6f747657, 0x744694e0, 0, 0x744694e0, 0]),
    ]
    .concat()
}
fn rich_body(flags: u32, blocks: &[Bytes], tail: &[Bytes]) -> Value {
    json!([
        "rich",
        hex(&[words(&[0xe4c449fc, flags]), vector(blocks), tail.concat()].concat())
    ])
}
fn paid(children: Vec<Value>) -> Value {
    json!({"kind":"paid","amount":50,"children":children})
}
fn paid_media(children: &[Bytes]) -> Bytes {
    [words(&[0xc4103386, 0]), long(50), vector(children)].concat()
}
fn map(id: i64) -> Value {
    json!({"kind":"map","namespace":2,"id":id})
}
fn preview() -> Value {
    json!({"kind":"preview"})
}
fn info(flags: i32) -> Value {
    json!({"kind":"info","flags":flags})
}
fn store(id: i64, media: Value, attributes: Vec<Value>) -> Value {
    json!({"op":"store","message":[PEER,1,id],"media":[media],"attributes":attributes})
}
fn read(id: i64) -> Value {
    json!({"op":"read","message":[PEER,1,id]})
}
fn on(action: Value, id: i64, transform: Value) -> Value {
    with(
        with(action, "message", json!([PEER, 1, id])),
        "transform",
        transform,
    )
}
fn cache(kind: &str, hash: &[u8], media: Value) -> Value {
    json!({"op":"cache","type":kind,"hash":hash,"media":media})
}
fn hashed(action: Value, hash: &[u8]) -> Value {
    with(action, "hashes", json!({"31":hash}))
}
fn empty_photo_reply() -> Value {
    json!([words(&[0xe216eb63, 1, 0x2331b22d]), long(9)].concat())
}
fn parts(count: usize) -> Vec<Value> {
    (0..count).map(|_| truth()).collect()
}
fn failed() -> Value {
    json!(["media", false, [progress(10000)]])
}
fn cover_file(id: i64) -> Value {
    let mut value = document_file(id);
    value["videoCover"] = image(33, local(33));
    value
}

#[test]
fn rich_messages_reference_sorted_cloud_media_or_fail() {
    let unreferenced = with(cloud_image(99), "noReference", json!(true));
    let results = batch(vec![
        account(
            vec![
                rich_prepare(vec![cloud_image(42), cloud_image(41)]),
                rich_prepare(vec![map(5)]),
            ],
            json!({}),
        ),
        account(
            vec![late(
                with(
                    rich_prepare(vec![image(22, local(12))]),
                    "force",
                    json!(true),
                ),
                12,
                b"xyz",
            )],
            json!({ (PART): [truth()], (UPLOAD): [photo_reply(702, &[6])] }),
        ),
        account(
            vec![
                cache("image", &ABC_MD5, unreferenced),
                late(rich_prepare(vec![image(21, local(11))]), 11, b"abc"),
            ],
            json!({ (PART): [] }),
        ),
    ]);

    assert_eq!(
        results[0]["trace"],
        json!([
            [
                "media",
                true,
                [done(
                    rich_body(
                        4,
                        &[paragraph(), image_block(742), image_block(741)],
                        &[vector(&[cloud_photo(741), cloud_photo(742)])]
                    ),
                    Value::Null
                )]
            ],
            [
                "media",
                true,
                [done(rich_body(0, &[paragraph()], &[]), Value::Null)]
            ],
        ])
    );
    assert_eq!(
        results[1]["trace"],
        json!([[
            "media",
            true,
            [
                json!(["progress", 0, [[22, 0]], "uploading"]),
                json!(["progress", 10000, [[22, 10000]], "uploading"]),
                done(
                    rich_body(
                        4,
                        &[paragraph(), image_block(702)],
                        &[vector(&[input_photo(702, &[6])])]
                    ),
                    Value::Null
                )
            ]
        ]])
    );
    assert_eq!(payloads(&results[1], PART).len(), 1);
    assert_eq!(payloads(&results[1], UPLOAD).len(), 1);
    assert_eq!(
        results[2]["trace"],
        json!([[
            "media",
            false,
            [
                json!(["progress", 0, [[21, 0]], "uploading"]),
                json!(["progress", 10000, [[21, 10000]], "uploading"])
            ]
        ]])
    );
}

#[test]
fn paid_children_skip_unidentified_media_and_keep_previews() {
    let photo = image(21, local(13));
    let document = document_file(31);
    let mut replacement = document_file(31);
    replacement["resource"] = local(36);
    let results = batch(vec![
        account(
            vec![prepare(PEER, paid(vec![json!({"kind":"map"})]), vec![])],
            json!({}),
        ),
        account(
            vec![
                stored(13, b"old"),
                stored(14, b"new"),
                store(9, paid(vec![preview(), photo.clone()]), vec![]),
                on(
                    prepare(PEER, paid(vec![photo]), vec![]),
                    9,
                    image(21, local(14)),
                ),
                read(9),
            ],
            json!({ (PART): [truth()], (UPLOAD): [photo_reply(701, &[4])] }),
        ),
        slow(
            account(
                vec![
                    stored(31, b"doc"),
                    stored(36, b"t2"),
                    store(10, paid(vec![preview(), document.clone()]), vec![]),
                    on(prepare(PEER, paid(vec![document]), vec![]), 10, replacement),
                    read(10),
                ],
                json!({ (PART): [truth()] }),
            ),
            b"doc",
        ),
    ]);

    assert_eq!(
        results[0]["trace"],
        json!([["media", true, [media(&paid_media(&[]))]]])
    );
    let replaced = &results[1]["trace"][0];
    assert_eq!(replaced[1], json!(true));
    assert_eq!(
        replaced[2].as_array().unwrap().last().unwrap(),
        &media(&paid_media(&[photo_media(0, &[input_photo(701, &[4])])]))
    );
    assert_eq!(
        results[1]["trace"][1],
        json!({"media":[["paid",50,["preview",["image",1,21]]]],"info":[],"forward":null,"calls":1})
    );
    let sent = payloads(&results[1], PART);
    assert_eq!(
        payloads(&results[1], UPLOAD),
        vec![upload_request(uploaded_photo(
            0,
            &[part_file(&sent[0], b"new")]
        ))]
    );
    let sent = payloads(&results[2], PART);
    assert_eq!(
        results[2]["trace"][0][2]
            .as_array()
            .unwrap()
            .last()
            .unwrap(),
        &media(&paid_media(&[uploaded_document(
            8,
            &[part_file(&sent[0], b"doc")],
            OCTET,
            &[filename("a.txt")],
            &[]
        )]))
    );
    assert_eq!(
        results[2]["trace"][1],
        json!({"media":[["paid",50,["preview",["file",2,31]]]],"info":[],"forward":null,"calls":1})
    );
}

#[test]
fn transforms_update_existing_info_attributes_or_keep_the_original() {
    let mut thumbed = document_file(31);
    thumbed["thumbnails"] = json!([local(32)]);
    let mut replacement = document_file(31);
    replacement["resource"] = local(36);
    let results = batch(vec![
        account(
            vec![
                stored(13, b"old"),
                stored(14, b"new"),
                store(7, image(21, local(13)), vec![info(0)]),
                on(
                    prepare(PEER, image(21, local(13)), vec![]),
                    7,
                    image(21, local(14)),
                ),
                read(7),
                on(
                    with(
                        prepare(PEER, image(21, local(13)), vec![]),
                        "force",
                        json!(true),
                    ),
                    7,
                    with(image(21, local(14)), "empty", json!(true)),
                ),
            ],
            json!({ (PART): [truth()], (UPLOAD): [photo_reply(701, &[4])] }),
        ),
        slow(
            account(
                vec![
                    stored(31, b"doc"),
                    stored(36, b"t2"),
                    store(8, document_file(31), vec![info(0)]),
                    on(prepare(PEER, document_file(31), vec![]), 8, replacement),
                    read(8),
                ],
                json!({ (PART): [truth()] }),
            ),
            b"doc",
        ),
        slow(
            account(
                vec![
                    stored(31, b"doc"),
                    on(
                        prepare(PEER, document_file(31), vec![info(1)]),
                        8,
                        image(24, local(31)),
                    ),
                    read(8),
                ],
                json!({ (PART): [truth()] }),
            ),
            b"doc",
        ),
        slow(
            account(
                vec![
                    stored(31, b"doc"),
                    on(prepare(PEER, document_file(31), vec![]), 8, Value::Null),
                ],
                json!({ (PART): [truth()] }),
            ),
            b"doc",
        ),
        slow(
            account(
                vec![
                    stored(31, b"doc"),
                    stored(32, b"th"),
                    on(prepare(PEER, thumbed, vec![]), 8, image(24, local(31))),
                ],
                json!({ (PART): [truth()] }),
            ),
            b"doc",
        ),
    ]);

    assert_eq!(
        results[0]["trace"][1],
        json!({"media":[["image",1,21]],"info":[1],"forward":null,"calls":1})
    );
    assert_eq!(
        results[0]["trace"][2],
        json!(["media", false, [progress(0)]])
    );
    assert_eq!(payloads(&results[0], PART).len(), 1);
    let original = |result: &Value, data: &[u8]| {
        media(&uploaded_document(
            8,
            &[part_file(&payloads(result, PART)[0], data)],
            OCTET,
            &[filename("a.txt")],
            &[],
        ))
    };
    let last = |result: &Value, index: usize| {
        result["trace"][index][2]
            .as_array()
            .unwrap()
            .last()
            .unwrap()
            .clone()
    };
    assert_eq!(last(&results[1], 0), original(&results[1], b"doc"));
    assert_eq!(
        results[1]["trace"][1],
        json!({"media":[["file",2,31]],"info":[1],"forward":null,"calls":1})
    );
    assert_eq!(last(&results[2], 0), original(&results[2], b"doc"));
    assert_eq!(results[2]["trace"][1]["calls"], json!(0));
    assert_eq!(last(&results[3], 0), original(&results[3], b"doc"));
    assert_eq!(last(&results[4], 0), original(&results[4], b"doc"));
    assert_eq!(payloads(&results[4], PART).len(), 1);
}

#[test]
fn unfinished_transforms_hold_back_uploaded_files() {
    let pending = |action: Value| {
        with(
            on(action, 8, json!("never")),
            "pending",
            json!("upload.saveFilePart"),
        )
    };
    let results = batch(vec![
        account(
            vec![
                stored(31, b"abc"),
                pending(prepare(PEER, document_file(31), vec![])),
            ],
            json!({ (PART): [truth()] }),
        ),
        account(
            vec![
                stored(31, b"abc"),
                pending(prepare(SECRET, document_file(31), vec![])),
            ],
            json!({ (PART): [truth()] }),
        ),
    ]);

    for result in &results {
        assert_eq!(result["trace"][0][1], json!("pending"));
        assert_eq!(result["trace"][0][2], json!([progress(10000)]));
        assert_eq!(payloads(result, PART).len(), 1);
    }
}

#[test]
fn photo_uploads_respect_cache_spoilers_and_missing_peers() {
    let results = batch(vec![
        account(
            vec![
                stored(11, b"abc"),
                cache("image", &ABC_MD5, image(99, local(99))),
                prepare(PEER, image(21, local(11)), vec![]),
                json!({"op":"cached","type":"image","hash":ABC_MD5}),
                stored(12, b"xyz"),
                prepare(PEER, image(22, local(12)), vec![spoiler()]),
            ],
            json!({ (PART): parts(2), (UPLOAD): [photo_reply(701, &[4]), photo_reply(702, &[5])] }),
        ),
        account(
            vec![
                stored(11, b"abc"),
                prepare(1999, image(21, local(11)), vec![]),
            ],
            json!({ (PART): [truth()] }),
        ),
    ]);

    let sent = payloads(&results[0], PART);
    assert_eq!(
        payloads(&results[0], UPLOAD),
        vec![
            upload_request(uploaded_photo(0, &[part_file(&sent[0], b"abc")])),
            upload_request(uploaded_photo(4, &[part_file(&sent[1], b"xyz")])),
        ]
    );
    assert_eq!(
        results[0]["trace"],
        json!([
            uploaded(&photo_media(0, &[input_photo(701, &[4])])),
            ["image", 0, 701],
            uploaded(&photo_media(2, &[input_photo(702, &[5])])),
        ])
    );
    assert_eq!(results[1]["trace"], json!([failed()]));
}

#[test]
fn live_photo_progress_averages_the_slower_video() {
    let mut clip = file(
        34,
        local(34),
        "video/mp4",
        vec![json!({"kind":"video","duration":1.0,"width":4,"height":4,"flags":0})],
    );
    clip["size"] = json!(65536);
    let mut live = image(23, local(12));
    live["video"] = clip;
    let video_bytes = vec![b'v'; 65536];
    let mut input = account(
        vec![
            stored(12, b"xyz"),
            stored(34, &video_bytes),
            with(
                prepare(PEER, live, vec![]),
                "holds",
                json!([
                    {"at":16,"bytes":tl(b"xyz"),"untilRequest":{"at":12,"bytes":words(&[3])}},
                    {"at":12,"bytes":words(&[1]),"untilProgress":[6250,2]},
                    {"at":12,"bytes":words(&[2]),"untilProgress":[7500,1]},
                    {"at":12,"bytes":words(&[3]),"untilProgress":[8750,1]},
                ]),
            ),
        ],
        json!({ (PART): [], (UPLOAD): [document_reply(71)] }),
    );
    let results = batch(vec![input]);

    let events = results[0]["trace"][0][2].as_array().unwrap();
    let sent = payloads(&results[0], PART);
    assert_eq!(
        events[..events.len() - 1],
        [
            progress(6250),
            progress(6250),
            progress(7500),
            progress(8750),
            progress(10000)
        ]
    );
    assert_eq!(
        events.last().unwrap(),
        &media(&uploaded_photo(
            8,
            &[file_for(&sent, b"xyz"), input_document(71, 171, &[6, 7])]
        ))
    );
}

#[test]
fn file_sizes_hints_partial_references_and_caches() {
    let large = file(
        31,
        local(31),
        OCTET,
        vec![json!({"kind":"large"}), named("a.txt")],
    );
    let mut unsized_file = document_file(31);
    unsized_file["resource"] = json!({"path":31,"bytes":[97,98,99],"size":3});
    unsized_file.as_object_mut().unwrap().remove("size");
    let mut full = document_file(31);
    full["thumbnails"] = json!([local(32)]);
    full["videoCover"] = image(33, local(33));
    full["partial"] = json!("savedGif");
    let mut remembered = cover_file(41);
    remembered["namespace"] = json!(5);
    remembered["resource"] = cloud(41);
    remembered["partial"] = json!("savedGif");
    let mut local_copy = document_file(42);
    local_copy["namespace"] = json!(5);
    let results = batch(vec![
        account(
            vec![stored(31, b"abc"), prepare(PEER, large, vec![])],
            json!({ (PART): [truth()], (BIG): [] }),
        ),
        account(
            vec![prepare(PEER, unsized_file, vec![])],
            json!({ (PART): [truth()] }),
        ),
        slow(
            account(
                vec![
                    stored(31, b"abc"),
                    stored(32, b"th"),
                    stored(33, b"co"),
                    prepare(PEER, full, vec![]),
                ],
                json!({ (PART): parts(3), (UPLOAD): [photo_reply(703, &[8])] }),
            ),
            b"abc",
        ),
        account(
            vec![
                stored(33, b"co"),
                cache("file", &[7, 7], remembered),
                hashed(prepare(PEER, document_file(31), vec![]), &[7, 7]),
            ],
            json!({ (PART): [truth()], (UPLOAD): [photo_reply(704, &[9])] }),
        ),
        account(
            vec![
                stored(31, b"abc"),
                cache("file", &[3, 3], local_copy),
                hashed(prepare(PEER, document_file(31), vec![]), &[3, 3]),
            ],
            json!({ (PART): [truth()] }),
        ),
    ]);

    let name = [filename("a.txt")];
    assert_eq!(payloads(&results[0], BIG), Vec::<Bytes>::new());
    let sent = payloads(&results[0], PART);
    assert_eq!(sent.len(), 1);
    assert_eq!(
        results[0]["trace"],
        json!([uploaded(&uploaded_document(
            8,
            &[part_file(&sent[0], b"abc")],
            OCTET,
            &name,
            &[]
        ))])
    );
    let sent = payloads(&results[1], PART);
    assert_eq!(
        results[1]["trace"][0][2]
            .as_array()
            .unwrap()
            .last()
            .unwrap(),
        &media(&uploaded_document(
            8,
            &[part_file(&sent[0], b"abc")],
            OCTET,
            &name,
            &[]
        ))
    );
    let sent = payloads(&results[2], PART);
    assert_eq!(
        results[2]["trace"][0][2]
            .as_array()
            .unwrap()
            .last()
            .unwrap(),
        &media(&uploaded_document(
            76,
            &[file_for(&sent, b"abc"), file_for(&sent, b"th")],
            OCTET,
            &name,
            &[input_photo(703, &[8])]
        ))
    );
    assert_eq!(
        results[3]["trace"],
        json!([uploaded(&document_media(
            8,
            &[input_document(41, 541, &[1, 2, 3]), input_photo(704, &[9])]
        ))])
    );
    let sent = payloads(&results[4], PART);
    assert_eq!(
        results[4]["trace"],
        json!([[
            "media",
            true,
            [
                progress(10000),
                done(
                    media_body(&uploaded_document(
                        8,
                        &[part_file(&sent[0], b"abc")],
                        OCTET,
                        &name,
                        &[]
                    )),
                    json!(["file", "0303"])
                )
            ]
        ]])
    );
}

#[test]
fn grouped_video_covers_and_rejected_covers() {
    let grouped = |action: Value| with(action, "grouped", json!(true));
    let base = vec![stored(31, b"abc"), stored(33, b"co")];
    let with_base = |action: Value| [base.clone(), vec![action]].concat();
    let results = batch(vec![
        slow(
            account(
                with_base(grouped(prepare(PEER, cover_file(31), vec![]))),
                json!({ (PART): parts(2), (UPLOAD): [photo_reply(703, &[8]), document_reply(61)] }),
            ),
            b"abc",
        ),
        slow(
            account(
                with_base(prepare(PEER, cover_file(31), vec![])),
                json!({ (PART): parts(2), (UPLOAD): [empty_photo_reply()] }),
            ),
            b"abc",
        ),
        slow(
            account(
                with_base(prepare(PEER, cover_file(31), vec![])),
                json!({ (PART): parts(2), (UPLOAD): [empty_reply()] }),
            ),
            b"abc",
        ),
    ]);

    assert_eq!(
        results[0]["trace"][0][2]
            .as_array()
            .unwrap()
            .last()
            .unwrap(),
        &media(&document_media(
            8,
            &[input_document(61, 161, &[6, 7]), input_photo(703, &[8])]
        ))
    );
    let name = [filename("a.txt")];
    for result in &results[1..] {
        let sent = payloads(result, PART);
        assert_eq!(
            result["trace"][0][2].as_array().unwrap().last().unwrap(),
            &media(&uploaded_document(
                72,
                &[file_for(&sent, b"abc")],
                OCTET,
                &name,
                &[words(&[0x1cd7bf0d])]
            ))
        );
    }
}

fn edit(number: i32, text: &str) -> Value {
    json!({"op":"edit","message":[PEER,0,number],"text":text})
}
fn sent_message(number: i32, media: Value) -> Value {
    json!({"op":"store","message":[PEER,0,number],"media":[media]})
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
fn updates(update: Bytes) -> Value {
    json!([
        words(&[0x74ae4240]),
        vector(&[update]),
        vector(&[]),
        vector(&[]),
        words(&[7100, 0])
    ]
    .concat())
}

#[test]
fn edits_carry_preview_order_allow_empty_captions_and_apply_rich_replies() {
    let ok = || json!(words(&[0xe317af7e]));
    let rich_reply = [
        words(&[0xf901a47e, 1 << 8, 1 << 13, 6]),
        words(&[0x59511722]),
        long(1000),
        words(&[0x59511722]),
        long(PEER),
        words(&[7100]),
        string("edited"),
        words(&[0xbaf39d8b, 0]),
        vector(&[paragraph()]),
        vector(&[]),
        vector(&[]),
    ]
    .concat();
    let new_message = [words(&[0xe40370a3]), rich_reply, words(&[1, 1])].concat();
    let deleted = [
        words(&[0xa20db0e5]),
        vector(&[words(&[99])]),
        words(&[1, 1]),
    ]
    .concat();
    let photo = cloud_image(21);
    let actions = vec![
        sent_message(5, photo.clone()),
        with(
            with(
                with(edit(5, "a"), "media", photo.clone()),
                "leading",
                json!(true),
            ),
            "invert",
            json!(true),
        ),
        edit(5, ""),
        sent_message(7, json!({"kind":"map"})),
        with(edit(7, ""), "scheduleTime", json!(8000)),
        edit(7, ""),
        json!({"op":"store","message":[PEER,9,9],"media":[]}),
        with(
            json!({"op":"edit","message":[PEER,9,9],"text":"w"}),
            "media",
            photo,
        ),
        sent_message(6, map(1)),
        with(edit(6, "r"), "rich", json!({"text":"r"})),
        edit(5, "d"),
    ];
    let results = batch(vec![account(
        actions,
        json!({ (EDIT): [ok(), ok(), ok(), updates(new_message), updates(deleted)], (WELCOME): [ok()] }),
    )]);

    let applied = json!([true, [["progress", 0], ["done", true]]]);
    assert_eq!(
        results[0]["trace"],
        json!([
            [true, [json!(["progress", 270]), json!(["done", true])]],
            applied,
            applied,
            [true, [progress_of_edit(), json!(["done", false])]],
            [true, [json!(["progress", 270]), json!(["done", true])]],
            applied,
            applied,
        ])
    );
    let media = photo_media(0, &[cloud_photo(721)]);
    let rich = [words(&[0xe4c449fc, 0]), vector(&[paragraph()])].concat();
    assert_eq!(
        payloads(&results[0], EDIT),
        vec![
            request(83968, 5, "a", &[media.clone()]),
            request(2048, 5, "", &[]),
            request(2048, 7, "", &[]),
            request(8390656, 6, "r", &[rich]),
            request(2048, 5, "d", &[]),
        ]
    );
    assert_eq!(
        payloads(&results[0], WELCOME),
        vec![[
            words(&[0x22bae135, 201]),
            peer(),
            words(&[0xb98886cf, 9]),
            string("w"),
            media,
        ]
        .concat()]
    );
}
fn progress_of_edit() -> Value {
    json!(["progress", 0])
}
