use serde_json::{json, Value};

const SEND: &str = "messages.sendMedia";
const PART: &str = "upload.saveFilePart";
const UPLOAD: &str = "messages.uploadMedia";
const SECRET: i64 = (3_i64 << 32) | 20;
const VECTOR: u32 = 0x1cb5c415;
type Bytes = Vec<u8>;

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|v| v.to_le_bytes()).collect()
}
fn tl(bytes: &[u8]) -> Bytes {
    assert!(bytes.len() < 254);
    let mut data = vec![bytes.len() as u8];
    data.extend_from_slice(bytes);
    data.resize((data.len() + 3) & !3, 0);
    data
}
fn string(s: &str) -> Bytes {
    tl(s.as_bytes())
}
fn vector(items: &[Bytes]) -> Bytes {
    [words(&[VECTOR, items.len() as u32]), items.concat()].concat()
}
fn entities(s: &str, formatting: &[Bytes]) -> Bytes {
    [words(&[0x751f3146]), string(s), vector(formatting)].concat()
}
fn peer(id: u32) -> Bytes {
    words(&[0xdde8a54c, id, 0, id + 1000, 0])
}
fn updates() -> Bytes {
    words(&[0x74ae4240, VECTOR, 0, VECTOR, 0, VECTOR, 0, 7200, 0])
}
fn input(actions: Vec<Value>, count: usize, parts: Vec<Value>) -> Value {
    json!({"users":[1000,1301,1302],"actions":actions,"replies":{(SEND):vec![updates();count],(PART):parts,(UPLOAD):[]}})
}
fn batch(inputs: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    let results = crate::common::batch("linked-pending_content", &inputs);
    assert_eq!(results.len(), inputs.len());
    results
}
fn prepare(target: i64, media: Vec<Value>, attributes: Vec<Value>) -> Value {
    json!({"op":"prepare","peer":target,"text":"caption","media":media,"attributes":attributes,"stored":false,
        "force":false,"grouped":false,"progress":false,"small":false})
}
fn send(media: Vec<Value>) -> Value {
    json!({"op":"send","peer":1301,"text":"caption","media":media})
}
fn contact() -> Value {
    json!({"kind":"contact","first":"Anna","last":"Lane","phone":"+555"})
}
fn photo(id: u32) -> Value {
    json!({"kind":"image","namespace":0,"id":id,"cloud":id,"hash":id+500,"dc":2,"reference":[1,2,3],"spec":"m","size":3,"width":10,"height":10})
}
fn file(id: u32) -> Value {
    json!({"kind":"file","namespace":5,"id":id,"cloud":id,"hash":id+500,"dc":2,"reference":[1,2,3],"size":3,"mime":"application/octet-stream"})
}
fn input_photo(id: u32) -> Bytes {
    words(&[0xe3af4434, 0, 0x3bb3b94a, id, 0, id + 500, 0, 0x03020103])
}
fn input_file(id: u32) -> Bytes {
    words(&[0xa8763ab5, 0, 0x1abfb575, id, 0, id + 500, 0, 0x03020103])
}
fn payloads(result: &Value, method: &str) -> Vec<Bytes> {
    serde_json::from_value(result["rpc"][method].clone()).unwrap()
}
fn check_request(request: &[u8], media: Bytes, caption: &str) {
    let expected = [
        words(&[0x57af76ca, 128]),
        peer(1301),
        media,
        string(caption),
    ]
    .concat();
    assert_eq!(request.len(), expected.len() + 8);
    assert_eq!(&request[..expected.len()], expected);
}
fn check_sends(cases: Vec<Vec<(Value, Bytes, &str)>>) {
    let inputs = cases
        .iter()
        .map(|rows| {
            input(
                vec![send(rows.iter().map(|v| v.0.clone()).collect())],
                rows.len(),
                vec![],
            )
        })
        .collect();
    for (result, rows) in batch(inputs).into_iter().zip(cases) {
        assert_eq!(result["trace"], json!([[true, ["done"]]]));
        assert_eq!(result["rpc"][PART], json!([]));
        assert_eq!(result["rpc"][UPLOAD], json!([]));
        let requests = payloads(&result, SEND);
        assert_eq!(requests.len(), rows.len());
        for (request, (media, expected, caption)) in requests.iter().zip(rows) {
            assert!(!request.is_empty(), "{media}");
            check_request(request, expected, caption);
        }
    }
}
fn no_rpc(trace: Value) -> Value {
    json!({"trace":trace,"rpc":{(SEND):[],(PART):[],(UPLOAD):[]}})
}

#[test]
fn screenshot_precedes_forward_and_bot_while_secret_chats_ignore_both() {
    let forward = json!({"kind":"forward","id":[1302,0,18]});
    let bot =
        json!({"kind":"bot","query":491,"id":"choice","hide":true,"url":"https://fixture.test"});
    let both = vec![bot.clone(), forward.clone()];
    let mut sticker = file(32);
    sticker["pack"] = json!([70, 80]);
    sticker["display"] = json!("");
    let cases = vec![
        input(
            vec![
                prepare(
                    1301,
                    vec![json!({"kind":"screenshot"}), contact()],
                    both.clone(),
                ),
                prepare(1301, vec![contact()], both),
                prepare(1301, vec![contact()], vec![bot.clone()]),
            ],
            0,
            vec![],
        ),
        input(
            vec![
                prepare(SECRET, vec![], vec![forward.clone(), bot.clone()]),
                prepare(SECRET, vec![sticker], vec![forward, bot]),
            ],
            0,
            vec![],
        ),
    ];
    assert_eq!(
        batch(cases),
        vec![
            no_rpc(json!([
                ["immediate", "none", [[["screenshot"], false, false]]],
                [
                    "immediate",
                    "text",
                    [[["forward", 1302, 0, 18], false, false]]
                ],
                [
                    "immediate",
                    "text",
                    [[
                        ["bot", 491, "choice", true, "https://fixture.test"],
                        false,
                        false
                    ]]
                ]
            ])),
            no_rpc(json!([
                [
                    "signal",
                    "text",
                    true,
                    [[["text", "caption"], false, false]]
                ],
                [
                    "signal",
                    "media",
                    true,
                    [[["text", "caption"], false, false]]
                ]
            ]))
        ]
    );
}

fn geo(accuracy: Option<u32>) -> Bytes {
    let mut bytes = words(&[0x48222faf, u32::from(accuracy.is_some())]);
    bytes.extend(1.25_f64.to_le_bytes());
    bytes.extend(2.5_f64.to_le_bytes());
    if let Some(value) = accuracy {
        bytes.extend(value.to_le_bytes());
    }
    bytes
}

#[test]
fn contacts_venues_and_live_locations_encode_optional_fields_in_order() {
    let contact_wire = [
        words(&[0xf8ab7dfb]),
        string("+555"),
        string("Anna"),
        string("Lane"),
        string(""),
    ]
    .concat();
    let point = [words(&[0xf9c44144]), geo(None)].concat();
    let venue = [
        words(&[0xc13d1c11]),
        geo(Some(11)),
        string("Venue"),
        string(""),
        string("map"),
        string("spot"),
        string(""),
    ]
    .concat();
    let live = [
        words(&[0x971fa843, 14]),
        geo(Some(11)),
        words(&[45, 90, 40]),
    ]
    .concat();
    check_sends(vec![vec![
        (contact(), contact_wire, "caption"),
        (json!({"kind":"map","lat":1.25,"lon":2.5}), point, "caption"),
        (
            json!({"kind":"map","lat":1.25,"lon":2.5,"accuracy":11,"venue":{"title":"Venue","provider":"map","id":"spot"}}),
            venue,
            "caption",
        ),
        (
            json!({"kind":"map","lat":1.25,"lon":2.5,"accuracy":11,"heading":45,"timeout":90,"radius":40}),
            live,
            "caption",
        ),
    ]]);
}

#[test]
fn todo_entities_and_widget_state_flags_are_encoded_without_upload() {
    let todo = json!({"kind":"todo","flags":3,"text":"List","bold":[],"items":[{"id":15,"text":"One","bold":[[0,3]]}]});
    let item = [
        words(&[0xcba9a52f, 15]),
        entities("One", &[words(&[0xbd610bc9, 0, 3])]),
    ]
    .concat();
    let body = [
        words(&[0x9fc55fde, 0x49b92a26, 3]),
        entities("List", &[]),
        vector(&[item]),
    ]
    .concat();
    let mut rows = vec![(todo, body, "caption")];
    for (flags, public, chat, fields) in [
        (12, Some("public"), Some("room"), vec!["public", "room"]),
        (0, None, None, vec![]),
        (4, Some("shared"), None, vec!["shared"]),
        (8, None, Some("private"), vec!["private"]),
    ] {
        let widget = json!({"kind":"widget","width":120,"height":80,"html":"<p>x</p>","chat":chat,"public":public});
        let mut wire = [words(&[0x44f6c04e, flags, 120, 80]), string("<p>x</p>")].concat();
        for field in fields {
            wire.extend(string(field));
        }
        rows.push((widget, wire, "caption"));
    }
    check_sends(vec![rows]);
}

#[test]
fn story_omits_caption_while_webpage_and_dice_keep_it() {
    let url = "https://fixture.test/page";
    check_sends(vec![vec![
        (
            json!({"kind":"web","namespace":6,"id":58,"url":url,"display":"fixture.test","hash":27}),
            [words(&[0xc21b8849, 4]), string(url)].concat(),
            "caption",
        ),
        (
            json!({"kind":"story","peer":1302,"id":45,"mention":false}),
            [words(&[0x89fdd778]), peer(1302), words(&[45])].concat(),
            "",
        ),
        (
            json!({"kind":"dice","emoji":"🎲"}),
            [words(&[0xe66fbf7b]), string("🎲")].concat(),
            "caption",
        ),
    ]]);
}

#[test]
fn missing_story_invalid_widget_and_unavailable_stake_have_distinct_terminal_events() {
    let actions = vec![
        prepare(
            1301,
            vec![json!({"kind":"story","peer":1303,"id":45,"mention":true})],
            vec![],
        ),
        prepare(
            1301,
            vec![json!({"kind":"widget","width":12,"height":12,"payload":[1]})],
            vec![],
        ),
        prepare(
            1301,
            vec![json!({"kind":"dice","emoji":"🎲","amount":10})],
            vec![],
        ),
    ];
    assert_eq!(
        batch(vec![input(actions, 0, vec![])]),
        vec![no_rpc(json!([
            ["signal", "text", true, [["progress", 0, 0, "uploading"]]],
            [
                "signal",
                "text",
                true,
                [[["text", "caption"], false, false]]
            ],
            ["signal", "media", false, []]
        ]))]
    );
}

#[test]
fn quiz_maps_answer_identifiers_to_indices_and_carries_cloud_media_and_solution() {
    let option = json!({"text":"B","bold":[],"bytes":[5]});
    let quiz = json!({"kind":"poll","namespace":15,"id":64,"quiz":true,"publicity":1,"multiple":true,"text":"Which?","bold":[],
        "options":[{"text":"A","bold":[],"bytes":[7],"media":photo(61)},option],"answers":[[5],[99]],
        "solution":{"text":"Why","bold":[[0,3]],"media":file(62)},"closed":false,"timeout":30,"date":9000,"hash":88,
        "open":true,"noRevote":true,"shuffle":true,"hide":true,"attached":photo(63),"subscribers":true,"countries":["US","DE"]});
    let simple = json!({"kind":"poll","namespace":15,"id":65,"quiz":false,"publicity":0,"multiple":true,"text":"Multiple","bold":[],
        "options":[option],"closed":false,"hash":99,"open":false,"noRevote":false,"shuffle":false,"hide":false,"subscribers":false,"countries":[]});
    let first = [words(&[0x199fed96, 1]), entities("A", &[]), input_photo(61)].concat();
    let second = [words(&[0x4b7d786a, 0]), entities("B", &[]), tl(&[5])].concat();
    let rich = [
        words(&[0x883a4108, 15, 0x966e2dbf, 0, 0, 0x1bfe]),
        entities("Which?", &[]),
        vector(&[first, second.clone()]),
        words(&[30, 9000]),
        vector(&[string("US"), string("DE")]),
        words(&[0, 0]),
        vector(&[words(&[1])]),
        input_photo(63),
        string("Why"),
        vector(&[words(&[0xbd610bc9, 0, 3])]),
        input_file(62),
    ]
    .concat();
    let plain = [
        words(&[0x883a4108, 0, 0x966e2dbf, 0, 0, 4]),
        entities("Multiple", &[]),
        vector(&[second]),
        words(&[0, 0]),
    ]
    .concat();
    check_sends(vec![vec![
        (quiz.clone(), rich, "caption"),
        (simple, plain, "caption"),
    ]]);
    assert_eq!(
        batch(vec![input(
            vec![prepare(SECRET, vec![quiz], vec![])],
            0,
            vec![]
        )]),
        vec![no_rpc(json!([["signal", "media", false, []]]))]
    );
}

fn local_file(id: u32, resource: u32) -> Value {
    json!({"kind":"file","namespace":8,"id":id,"resource":resource,"size":3,"mime":"application/octet-stream"})
}
fn local_image(id: u32, side: u32) -> Value {
    json!({"kind":"image","namespace":7,"id":id,"resource":id,"width":side,"height":side})
}
fn resource(id: u32, bytes: &[u8]) -> Value {
    json!({"op":"resource","id":id,"bytes":bytes})
}
fn part_reply() -> Value {
    json!(words(&[0x997275b5]))
}
fn uploaded(part: &[u8], data: &[u8]) -> Bytes {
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
fn document_request(flags: u32, uploaded: Bytes) -> Bytes {
    [
        words(&[0x14967978, 0]),
        peer(1301),
        words(&[0x037c9330, flags]),
        uploaded,
        string("application/octet-stream"),
        vector(&[]),
    ]
    .concat()
}
fn cloud_document(id: u32) -> Bytes {
    [
        words(&[
            0x52d8ccd9,
            1,
            0x8fd4c4d8,
            0,
            id,
            0,
            id + 500,
            0,
            0x03020103,
            7200,
        ]),
        string("application/octet-stream"),
        words(&[3, 0, 2]),
        vector(&[]),
    ]
    .concat()
}
fn completed(result: &Value) {
    let trace = result["trace"].as_array().unwrap();
    assert_eq!(trace.len(), 1);
    assert_eq!(trace[0][0], true);
    let events = trace[0][1].as_array().unwrap();
    assert_eq!(events.last(), Some(&json!("done")));
    for progress in &events[..events.len() - 1] {
        assert!((0.0..=1.0).contains(&progress.as_f64().unwrap()));
    }
}

#[test]
fn cloud_references_skip_upload_while_local_video_reuses_its_multipart_file_id() {
    check_sends(vec![vec![
        (file(91), input_file(91), "caption"),
        (photo(92), input_photo(92), "caption"),
    ]]);
    let mut video = local_file(93, 93);
    video["mime"] = json!("video/mp4");
    video["name"] = json!("clip");
    let result = batch(vec![input(
        vec![resource(93, &[1, 2, 3]), send(vec![video])],
        1,
        vec![part_reply()],
    )])
    .pop()
    .unwrap();
    completed(&result);
    let parts = payloads(&result, PART);
    assert_eq!(parts.len(), 1);
    let attr = [words(&[0x15590068]), string("clip")].concat();
    let media = [
        words(&[0x037c9330, 24]),
        uploaded(&parts[0], &[1, 2, 3]),
        string("video/mp4"),
        vector(&[attr]),
    ]
    .concat();
    let requests = payloads(&result, SEND);
    assert_eq!(requests.len(), 1);
    check_request(&requests[0], media, "caption");
    assert_eq!(result["rpc"][UPLOAD], json!([]));
}

fn store(media: Vec<Value>) -> Value {
    json!({"op":"store","message":[1301,0,81],"author":1000,"date":7000,"text":"original","media":media})
}

#[test]
fn local_image_transform_updates_postbox_once_and_is_skipped_on_second_upload() {
    let image = local_image(94, 10);
    let ttl = json!({"kind":"ttl","seconds":30});
    let mut first = prepare(
        1301,
        vec![image.clone()],
        vec![ttl.clone(), json!({"kind":"spoiler"})],
    );
    first["transform"] = local_image(94, 20);
    first["message"] = json!([1301, 0, 81]);
    let mut again = prepare(1301, vec![], vec![ttl]);
    again["stored"] = json!(true);
    again["transform"] = local_image(94, 30);
    again["message"] = json!([1301, 0, 81]);
    let read = json!({"op":"read","message":[1301,0,81]});
    let actions = vec![
        store(vec![image]),
        resource(94, &[1, 2, 3]),
        read.clone(),
        first,
        read.clone(),
        again,
        read,
    ];
    let result = batch(vec![input(actions, 0, vec![part_reply(), part_reply()])])
        .pop()
        .unwrap();
    let content = json!([["media", "caption"], false, false]);
    let stored = json!(["original", [[20, 20]], [1], 1]);
    assert_eq!(
        result["trace"],
        json!([
            ["original", [[10, 10]], [], 0],
            [
                "signal",
                "media",
                true,
                [
                    ["progress", 0, 0, "uploading"],
                    ["progress", 1, 0, "uploading"],
                    content
                ]
            ],
            stored,
            [
                "signal",
                "media",
                true,
                [["progress", 1, 0, "uploading"], content]
            ],
            stored
        ])
    );
    let parts = payloads(&result, PART);
    assert_eq!(parts.len(), 2);
    for part in parts {
        uploaded(&part, &[1, 2, 3]);
    }
    assert_eq!(result["rpc"][SEND], json!([]));
    assert_eq!(result["rpc"][UPLOAD], json!([]));
}

#[test]
fn rich_edit_remaps_cloud_ids_and_falls_back_to_one_text_edit_on_part_failure() {
    const EDIT: &str = "messages.editMessage";
    let mut image = photo(71);
    image["id"] = json!(170);
    let full = json!({"op":"edit","message":[1301,0,81],"text":"rich","media":[image,local_file(172,72)],"complete":true,"rtl":true,"url":"",
        "blocks":[{"kind":"mention","text":"Name","peer":1302},{"kind":"image","index":0,"spoiler":true},
        {"kind":"video","index":1,"autoplay":false,"loop":true,"spoiler":false}]});
    let fallback = json!({"op":"edit","message":[1301,0,81],"text":"rich","media":[local_file(73,73)],"complete":true,"rtl":false,"url":"",
        "blocks":[{"kind":"plain","text":"Text"}]});
    let mut success = input(
        vec![store(vec![]), resource(72, &[1, 2, 3]), full],
        0,
        vec![part_reply()],
    );
    success["replies"][UPLOAD] = json!([cloud_document(72)]);
    success["replies"][EDIT] = json!([updates()]);
    let mut failure = input(
        vec![store(vec![]), resource(73, &[1, 2, 3]), fallback],
        0,
        vec![json!("FILE_PART_INVALID")],
    );
    failure["replies"][EDIT] = json!([updates()]);
    let title = [
        words(&[0x467a0766, 0x01a9fbfc, 0x744694e0]),
        string("Name"),
        words(&[1302, 0]),
    ]
    .concat();
    let caption = words(&[0x6f747657, 0x744694e0, 0, 0x744694e0, 0]);
    let image = [words(&[0x1759c560, 2, 71, 0]), caption.clone()].concat();
    let video = [words(&[0x7c8fe7b6, 2, 72, 0]), caption].concat();
    let rich = [
        words(&[0xe4c449fc, 29]),
        vector(&[title, image, video]),
        vector(&[input_photo(71)[8..].to_vec()]),
        vector(&[input_file(72)[8..].to_vec()]),
        vector(&[words(&[0xf21158c6, 1302, 0, 2302, 0])]),
    ]
    .concat();
    let paragraph = [words(&[0x467a0766, 0x744694e0]), string("Text")].concat();
    let plain = [words(&[0xe4c449fc, 0]), vector(&[paragraph])].concat();
    for (result, (body, uploads)) in batch(vec![success, failure])
        .into_iter()
        .zip([(rich, true), (plain, false)])
    {
        let parts = payloads(&result, PART);
        assert_eq!(parts.len(), 1);
        let input = uploaded(&parts[0], &[1, 2, 3]);
        let expected = if uploads {
            vec![document_request(0, input)]
        } else {
            vec![]
        };
        assert_eq!(payloads(&result, UPLOAD), expected);
        let request = [
            words(&[0x56a3cbbd, 0x00800800]),
            peer(1301),
            words(&[81]),
            string("rich"),
            body,
        ]
        .concat();
        assert_eq!(payloads(&result, EDIT), vec![request]);
        assert_eq!(result["trace"], json!([[true, [0, true]]]));
        assert_eq!(result["rpc"][SEND], json!([]));
    }
}

#[test]
fn paid_children_stage_independently_and_send_in_original_order() {
    let paid =
        json!({"kind":"paid","amount":151,"children":[local_image(96,10),local_file(97,97)]});
    let mut request = input(
        vec![
            resource(96, &[4, 5]),
            resource(97, &[1, 2, 3]),
            send(vec![paid]),
        ],
        1,
        vec![part_reply(), part_reply()],
    );
    let size = [words(&[0x75c78e60]), string("m"), words(&[10, 10, 2])].concat();
    let photo = [
        words(&[
            0xe216eb63, 1, 0xfb197a65, 0, 96, 0, 596, 0, 0x03020103, 7200,
        ]),
        vector(&[size]),
        words(&[2]),
    ]
    .concat();
    request["route"] = json!({"method":UPLOAD,"offset":28,"size":4,"fallback":"UNEXPECTED_MEDIA","cases":[
        {"key":words(&[0x7d8375da]),"bytes":photo},{"key":words(&[0x037c9330]),"bytes":cloud_document(97)}]});
    let result = batch(vec![request]).pop().unwrap();
    completed(&result);
    let mut parts = payloads(&result, PART);
    assert_eq!(parts.len(), 2);
    parts.sort_by_key(|part| part[16]);
    let image = [
        words(&[0x14967978, 0]),
        peer(1301),
        words(&[0x7d8375da, 0]),
        uploaded(&parts[0], &[4, 5]),
    ]
    .concat();
    let file = document_request(8, uploaded(&parts[1], &[1, 2, 3]));
    let mut actual = payloads(&result, UPLOAD);
    actual.sort();
    let mut expected = vec![image, file];
    expected.sort();
    assert_eq!(actual, expected);
    let media = [
        words(&[0xc4103386, 0, 151, 0]),
        vector(&[input_photo(96), input_file(97)]),
    ]
    .concat();
    let sends = payloads(&result, SEND);
    assert_eq!(sends.len(), 1);
    check_request(&sends[0], media, "caption");
}

#[test]
fn failed_send_stops_the_rest_of_the_batch_without_emitting_done() {
    let rows = vec![photo(91), file(92), contact()];
    let mut first = input(vec![send(rows.clone())], 0, vec![]);
    first["replies"][SEND] = json!(["MEDIA_INVALID"]);
    let mut second = input(vec![send(rows)], 0, vec![]);
    second["replies"][SEND] = json!([updates(), "FILE_REFERENCE_EXPIRED"]);
    for (result, count) in batch(vec![first, second]).into_iter().zip([1, 2]) {
        assert_eq!(result["trace"], json!([[false, []]]));
        assert_eq!(result["rpc"][PART], json!([]));
        assert_eq!(result["rpc"][UPLOAD], json!([]));
        let sends = payloads(&result, SEND);
        assert_eq!(sends.len(), count);
        for (payload, media) in sends.iter().zip([input_photo(91), input_file(92)]) {
            check_request(payload, media, "caption");
        }
    }
}
