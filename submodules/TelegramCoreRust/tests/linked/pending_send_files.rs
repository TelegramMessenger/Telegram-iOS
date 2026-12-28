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
    let results = crate::common::batch("linked-pending_send_files", &inputs);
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
fn child_progress(value: i64, id: i64) -> Value {
    json!(["progress", value, [[id, value]], "uploading"])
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
fn last(trace: &Value) -> Value {
    trace[2].as_array().unwrap().last().unwrap().clone()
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

#[test]
fn files_upload_with_flags_from_attributes() {
    let hashes = |value: Vec<u8>| json!({"31":value});
    let key = |value: &str| json!(["file", value]);
    let animation = file(
        31,
        local(31),
        "video/mp4",
        vec![json!({"kind":"animated"}), named("a.txt")],
    );
    let clip = file(
        31,
        local(31),
        "video/mp4",
        vec![json!({"kind":"video","duration":1.5,"width":4,"height":6,"flags":0})],
    );
    let cached_file = with(document_file(41), "namespace", json!(5));
    let actions = vec![
        stored(31, b"abc"),
        prepare(PEER, document_file(31), vec![]),
        with(
            prepare(
                PEER,
                document_file(31),
                vec![timestamp(12), spoiler(), embedded()],
            ),
            "hashes",
            hashes(vec![9, 9]),
        ),
        with(
            prepare(PEER, document_file(31), vec![autoclear(7)]),
            "hashes",
            hashes(vec![9, 9]),
        ),
        prepare(PEER, animation, vec![]),
        prepare(PEER, clip, vec![]),
        json!({"op":"cache","type":"file","hash":[5,5],"media":cached_file}),
        with(
            with(
                prepare(PEER, document_file(31), vec![]),
                "hashes",
                hashes(vec![5, 5]),
            ),
            "force",
            json!(true),
        ),
    ];
    let secret = vec![
        stored(31, b"abc"),
        prepare(SECRET, document_file(31), vec![]),
    ];
    let fetching = vec![
        stored(31, b"abc"),
        with(
            prepare(PEER, document_file(31), vec![]),
            "fetchProgress",
            json!(true),
        ),
    ];
    let parts: Vec<Value> = (0..6).map(|_| truth()).collect();
    let results = batch(vec![
        slow(
            account(actions, json!({ (PART): parts, (UPLOAD): [] })),
            b"abc",
        ),
        slow(account(secret, json!({ (PART): [truth()] })), b""),
        slow(account(fetching, json!({ (PART): [truth()] })), b"abc"),
    ]);

    let parts = payloads(&results[0], PART);
    assert_eq!(parts.len(), 6);
    let files: Vec<Bytes> = parts.iter().map(|part| part_file(part, b"abc")).collect();
    let name = [filename("a.txt")];
    let result = |bytes: Bytes, cache: Value| {
        json!([
            "media",
            true,
            [progress(10000), done(media_body(&bytes), cache)]
        ])
    };
    let video = [words(&[0x34b22519, 0]), double(1.5), words(&[4, 6])].concat();
    assert_eq!(
        results[0]["trace"],
        json!([
            result(
                uploaded_document(8, &files[0..1], OCTET, &name, &[]),
                Value::Null
            ),
            result(
                uploaded_document(
                    169,
                    &files[1..2],
                    OCTET,
                    &name,
                    &[vector(&[input_document(81, 581, &[1, 2, 3])]), words(&[12])]
                ),
                key("0909")
            ),
            result(
                uploaded_document(10, &files[2..3], OCTET, &name, &[words(&[7])]),
                Value::Null
            ),
            result(
                uploaded_document(
                    16,
                    &files[3..4],
                    "video/mp4",
                    &[words(&[0x11b58939]), filename("a.txt")],
                    &[]
                ),
                Value::Null
            ),
            result(
                uploaded_document(8, &files[4..5], "video/mp4", &[video], &[]),
                Value::Null
            ),
            result(
                uploaded_document(8, &files[5..6], OCTET, &name, &[]),
                key("0505")
            ),
        ])
    );
    assert_eq!(payloads(&results[0], UPLOAD), Vec::<Bytes>::new());
    assert_eq!(
        results[1]["trace"],
        json!([[
            "media",
            true,
            [
                progress(10000),
                done(json!(["secretUpload", "0603bd64", 3, 32, 32]), Value::Null)
            ]
        ]])
    );
    let fetched = part_file(&payloads(&results[2], PART)[0], b"abc");
    assert_eq!(
        last(&results[2]["trace"][0]),
        media(&uploaded_document(8, &[fetched], OCTET, &name, &[]))
    );
}

#[test]
fn grouped_files_are_uploaded_to_cloud_and_cached() {
    let hashed = |action: Value, value: Vec<u8>| with(action, "hashes", json!({"31":value}));
    let grouped = |action: Value| with(action, "grouped", json!(true));
    let cached = json!({"op":"cached","type":"file","hash":[1,2]});
    let mut covered = with(document_file(41), "namespace", json!(5));
    covered["resource"] = cloud(41);
    covered["videoCover"] = image(33, local(33));
    let actions = vec![
        stored(31, b"abc"),
        hashed(
            grouped(prepare(
                PEER,
                document_file(31),
                vec![spoiler(), timestamp(12)],
            )),
            vec![1, 2],
        ),
        cached,
        hashed(prepare(PEER, document_file(31), vec![]), vec![1, 2]),
        hashed(
            grouped(prepare(PEER, document_file(31), vec![])),
            vec![3, 3],
        ),
        stored(33, b"co"),
        json!({"op":"cache","type":"file","hash":[7,7],"media":covered}),
        hashed(
            prepare(PEER, document_file(31), vec![spoiler(), timestamp(12)]),
            vec![7, 7],
        ),
    ];
    let results = batch(vec![slow(
        account(
            actions,
            json!({ (PART): [truth(), truth(), truth()], (UPLOAD): [document_reply(61), empty_reply(), photo_reply(703, &[8])] }),
        ),
        b"abc",
    )]);

    let parts = payloads(&results[0], PART);
    assert_eq!(parts.len(), 3);
    let first = part_file(&parts[0], b"abc");
    let second = part_file(&parts[1], b"abc");
    let cover = part_file(&parts[2], b"co");
    let name = [filename("a.txt")];
    assert_eq!(
        payloads(&results[0], UPLOAD),
        vec![
            upload_request(uploaded_document(
                168,
                &[first],
                OCTET,
                &name,
                &[words(&[12])]
            )),
            upload_request(uploaded_document(8, &[second], OCTET, &name, &[])),
            upload_request(uploaded_photo(0, &[cover])),
        ]
    );
    let cloud_copy = input_document(61, 161, &[6, 7]);
    assert_eq!(
        results[0]["trace"],
        json!([
            uploaded(&document_media(20, &[cloud_copy.clone(), words(&[12])])),
            ["file", 5, 61],
            uploaded(&document_media(0, &[cloud_copy])),
            ["media", false, [progress(10000)]],
            uploaded(&document_media(
                28,
                &[
                    input_document(41, 541, &[1, 2, 3]),
                    input_photo(703, &[8]),
                    words(&[12])
                ]
            )),
        ])
    );
}

#[test]
fn thumbnails_covers_and_live_photos_are_uploaded_first() {
    let mut full = document_file(31);
    full["thumbnails"] = json!([local(32)]);
    full["videoCover"] = image(33, local(33));
    let mut covered = document_file(31);
    covered["videoCover"] = image(33, local(33));
    let clip = file(
        34,
        local(34),
        "video/mp4",
        vec![json!({"kind":"video","duration":1.0,"width":4,"height":4,"flags":0})],
    );
    let mut live = image(23, local(12));
    live["video"] = clip;
    let base = vec![stored(31, b"abc"), stored(32, b"th"), stored(33, b"co")];
    let with_base = |action: Value| [base.clone(), vec![action]].concat();
    let moving = vec![stored(12, b"xyz"), stored(34, b"vid")];
    let parts = |count: usize| (0..count).map(|_| truth()).collect::<Vec<_>>();
    let results = batch(vec![
        slow(
            account(
                with_base(prepare(PEER, full, vec![])),
                json!({ (PART): parts(3), (UPLOAD): [photo_reply(703, &[8])] }),
            ),
            b"abc",
        ),
        slow(
            account(
                with_base(prepare(1999, covered.clone(), vec![])),
                json!({ (PART): parts(2), (UPLOAD): [] }),
            ),
            b"abc",
        ),
        slow(
            account(
                with_base(with(prepare(1999, covered, vec![]), "grouped", json!(true))),
                json!({ (PART): parts(2), (UPLOAD): [] }),
            ),
            b"abc",
        ),
        slow(
            account(
                [moving.clone(), vec![prepare(PEER, live.clone(), vec![])]].concat(),
                json!({ (PART): parts(2), (UPLOAD): [document_reply(71)] }),
            ),
            b"xyz",
        ),
        slow(
            account(
                [
                    moving,
                    vec![with(prepare(PEER, live, vec![]), "grouped", json!(true))],
                ]
                .concat(),
                json!({ (PART): parts(2), (UPLOAD): [document_reply(72), photo_reply(704, &[9])] }),
            ),
            b"xyz",
        ),
    ]);

    let name = [filename("a.txt")];
    let sent = payloads(&results[0], PART);
    assert_eq!(sent.len(), 3);
    assert_eq!(
        payloads(&results[0], UPLOAD),
        vec![upload_request(uploaded_photo(0, &[file_for(&sent, b"co")]))]
    );
    assert_eq!(results[0]["trace"][0][1], json!(true));
    assert_eq!(
        last(&results[0]["trace"][0]),
        media(&uploaded_document(
            76,
            &[file_for(&sent, b"abc"), file_for(&sent, b"th")],
            OCTET,
            &name,
            &[input_photo(703, &[8])]
        ))
    );

    let sent = payloads(&results[1], PART);
    assert_eq!(
        last(&results[1]["trace"][0]),
        media(&uploaded_document(
            72,
            &[file_for(&sent, b"abc")],
            OCTET,
            &name,
            &[words(&[0x1cd7bf0d])]
        ))
    );
    assert_eq!(payloads(&results[1], UPLOAD), Vec::<Bytes>::new());
    assert_eq!(results[2]["trace"][0][1], json!(false));
    assert_eq!(payloads(&results[2], UPLOAD), Vec::<Bytes>::new());

    let video = [words(&[0x34b22519, 0]), double(1.0), words(&[4, 4])].concat();
    let sent = payloads(&results[3], PART);
    assert_eq!(
        payloads(&results[3], UPLOAD),
        vec![upload_request(uploaded_document(
            0,
            &[file_for(&sent, b"vid")],
            "video/mp4",
            &[video.clone()],
            &[]
        ))]
    );
    assert_eq!(
        last(&results[3]["trace"][0]),
        media(&uploaded_photo(
            8,
            &[file_for(&sent, b"xyz"), input_document(71, 171, &[6, 7])]
        ))
    );

    let sent = payloads(&results[4], PART);
    assert_eq!(
        payloads(&results[4], UPLOAD),
        vec![
            upload_request(uploaded_document(
                0,
                &[file_for(&sent, b"vid")],
                "video/mp4",
                &[video],
                &[]
            )),
            upload_request(uploaded_photo(
                8,
                &[file_for(&sent, b"xyz"), input_document(72, 172, &[6, 7])]
            )),
        ]
    );
    assert_eq!(
        last(&results[4]["trace"][0]),
        media(&photo_media(
            4,
            &[input_photo(704, &[9]), input_document(72, 172, &[6, 7])]
        ))
    );
}

#[test]
fn outgoing_transform_replaces_media_before_upload() {
    let read = |id: i64| json!({"op":"read","message":[PEER, 1, id]});
    let on = |action: Value, id: i64, value: Value| {
        with(
            with(action, "message", json!([PEER, 1, id])),
            "transform",
            value,
        )
    };
    let store = |id: i64, value: Value| json!({"op":"store","message":[PEER,1,id],"media":[value],"forwarded":true});
    let transformed = json!({"kind":"info","flags":1});
    let actions = vec![
        stored(13, b"old"),
        stored(14, b"new"),
        stored(15, b"kept"),
        stored(16, b"nil"),
        store(7, image(21, local(13))),
        on(
            prepare(PEER, image(21, local(13)), vec![]),
            7,
            image(21, local(14)),
        ),
        read(7),
        on(
            prepare(PEER, image(24, local(15)), vec![transformed]),
            7,
            image(24, local(14)),
        ),
        store(8, image(25, local(16))),
        on(prepare(PEER, image(25, local(16)), vec![]), 8, Value::Null),
        read(8),
    ];
    let mut replacement = document_file(31);
    replacement["resource"] = local(36);
    replacement["mime"] = json!("text/plain");
    replacement["attributes"] = json!([named("t.txt")]);
    let files = vec![
        stored(31, b"doc"),
        stored(36, b"t2"),
        store(9, document_file(31)),
        on(prepare(PEER, document_file(31), vec![]), 9, replacement),
        read(9),
    ];
    let results = batch(vec![
        account(
            actions,
            json!({ (PART): [truth(), truth(), truth()], (UPLOAD): [photo_reply(701, &[4]), photo_reply(702, &[5]), photo_reply(703, &[6])] }),
        ),
        slow(account(files, json!({ (PART): [truth()] })), b"doc"),
    ]);

    let parts = payloads(&results[0], PART);
    assert_eq!(parts.len(), 3);
    assert_eq!(
        payloads(&results[0], UPLOAD),
        vec![
            upload_request(uploaded_photo(0, &[part_file(&parts[0], b"new")])),
            upload_request(uploaded_photo(0, &[part_file(&parts[1], b"kept")])),
            upload_request(uploaded_photo(0, &[part_file(&parts[2], b"nil")])),
        ]
    );
    let sent = |id: i64, reference: u8| photo_media(0, &[input_photo(id, &[reference])]);
    let replaced =
        |bytes: Bytes| json!(["media", true, [progress(0), progress(10000), media(&bytes)]]);
    let message = |id: i64, info: Value, calls: i64, signature: &str| json!({"media":[["image",1,id]],"info":info,"forward":[3,signature],"calls":calls});
    assert_eq!(
        results[0]["trace"],
        json!([
            replaced(sent(701, 4)),
            message(21, json!([1]), 1, ""),
            uploaded(&sent(702, 5)),
            replaced(sent(703, 6)),
            message(25, json!([]), 2, "sig"),
        ])
    );
    let parts = payloads(&results[1], PART);
    assert_eq!(parts.len(), 1);
    assert_eq!(
        last(&results[1]["trace"][0]),
        media(&uploaded_document(
            8,
            &[part_file(&parts[0], b"doc")],
            "text/plain",
            &[filename("t.txt")],
            &[]
        ))
    );
    assert_eq!(
        results[1]["trace"][1],
        json!({"media":[["file",2,31]],"info":[1],"forward":[3,""],"calls":1})
    );
}

#[test]
fn paid_content_uploads_each_full_child() {
    let paid = |children: Vec<Value>| json!({"kind":"paid","amount":50,"children":children});
    let original = paid(vec![image(21, local(13)), json!({"kind":"preview"})]);
    let mut action = prepare(PEER, original.clone(), vec![]);
    action["message"] = json!([PEER, 1, 9]);
    action["transform"] = image(21, local(14));
    let actions = vec![
        stored(13, b"old"),
        stored(14, b"new"),
        json!({"op":"store","message":[PEER,1,9],"media":[original]}),
        action,
        json!({"op":"read","message":[PEER,1,9]}),
    ];
    let single = vec![
        stored(31, b"abc"),
        prepare(PEER, paid(vec![document_file(31)]), vec![]),
    ];
    let results = batch(vec![
        account(
            actions,
            json!({ (PART): [truth()], (UPLOAD): [photo_reply(701, &[4])] }),
        ),
        slow(account(single, json!({ (PART): [truth()] })), b"abc"),
    ]);

    let wrapped = |child: Bytes| [words(&[0xc4103386, 0]), long(50), vector(&[child])].concat();
    let part = part_file(&payloads(&results[0], PART)[0], b"new");
    assert_eq!(
        payloads(&results[0], UPLOAD),
        vec![upload_request(uploaded_photo(0, &[part]))]
    );
    assert_eq!(
        results[0]["trace"],
        json!([
            [
                "media",
                true,
                [
                    child_progress(0, 21),
                    child_progress(10000, 21),
                    media(&wrapped(photo_media(0, &[input_photo(701, &[4])])))
                ]
            ],
            {"media":[["paid",50,[["image",1,21],"preview"]]],"info":[],"forward":null,"calls":1},
        ])
    );
    let part = part_file(&payloads(&results[1], PART)[0], b"abc");
    assert_eq!(
        results[1]["trace"],
        json!([[
            "media",
            true,
            [
                child_progress(10000, 31),
                media(&wrapped(uploaded_document(
                    8,
                    &[part],
                    OCTET,
                    &[filename("a.txt")],
                    &[]
                )))
            ]
        ]])
    );
}
