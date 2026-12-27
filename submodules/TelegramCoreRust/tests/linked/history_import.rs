use serde_json::{json, Value};

type Bytes = Vec<u8>;
const HEADER: &str = "messages.checkHistoryImport";
const CHECK: &str = "messages.checkHistoryImportPeer";
const PART: &str = "upload.saveFilePart";
const INIT: &str = "messages.initHistoryImport";
const START: &str = "messages.startHistoryImport";
const MEDIA: &str = "messages.uploadImportedMedia";
const CLOUD: &str = "messages.uploadMedia";
const SAMPLE: &[u8] = b"abc";
const MIME: &str = "application/x-fixture";

fn run(inputs: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    let actual = crate::common::batch("linked-history_import", &inputs);
    assert_eq!(actual.len(), inputs.len());
    actual
}
fn single(replies: Value, actions: Value) -> Value {
    run(vec![json!({"replies":replies,"actions":actions})])
        .pop()
        .unwrap()
}
fn w(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn long(id: i64) -> Bytes {
    id.to_le_bytes().to_vec()
}
fn bytes(value: &[u8]) -> Bytes {
    let len = value.len();
    let mut result = if len < 254 {
        vec![len as u8]
    } else {
        vec![254, len as u8, (len >> 8) as u8, (len >> 16) as u8]
    };
    result.extend_from_slice(value);
    result.resize(result.len().next_multiple_of(4), 0);
    result
}
fn text(value: &str) -> Bytes {
    bytes(value.as_bytes())
}
fn vector(rows: Vec<Bytes>) -> Bytes {
    [w(&[0x1cb5c415, rows.len() as u32]), rows.concat()].concat()
}
fn yes() -> Bytes {
    w(&[0x997275b5])
}
fn peer() -> Bytes {
    w(&[0xdde8a54c, 1301, 0, 2301, 0])
}
fn users() -> Value {
    json!({"op":"users","ids":[1301]})
}
fn temp() -> Value {
    json!({"op":"temp","process":"history-import-contracts","launch":1})
}
fn file() -> Value {
    json!({"op":"file","file":"history.txt","bytes":SAMPLE})
}
fn init(count: i32) -> Value {
    json!({"op":"init","peer":1301,"file":"history.txt","count":count})
}
fn failure(name: &str) -> Value {
    json!([false, [], name])
}
fn session(id: i64) -> Bytes {
    [w(&[0x1662af0b]), long(id)].concat()
}
fn init_request(input: Bytes, count: u32) -> Bytes {
    [w(&[0x34090c3b]), peer(), input, w(&[count])].concat()
}
fn input_file(part: &[u8], data: &[u8]) -> Bytes {
    let nonce = part[4..12].to_vec();
    assert_eq!(
        part,
        [w(&[0xb304a621]), nonce.clone(), w(&[0]), bytes(data)].concat()
    );
    [w(&[0xf52ff27f]), nonce, w(&[1]), text("file.jpg"), text("")].concat()
}
fn parts(actual: &Value, count: usize) -> Vec<Bytes> {
    let parts: Vec<Bytes> = serde_json::from_value(actual["rpc"][PART].clone()).unwrap();
    assert_eq!(parts.len(), count);
    parts
}
fn upload_photo(input: Bytes) -> Bytes {
    [w(&[0x7d8375da, 0]), input].concat()
}
fn upload_document(input: Bytes, thumb: Option<Bytes>, mime: &str, name: &str) -> Bytes {
    let attr = [w(&[0x15590068]), text(name)].concat();
    [
        w(&[0x037c9330, if thumb.is_some() { 4 } else { 0 }]),
        input,
        thumb.unwrap_or_default(),
        text(mime),
        vector(vec![attr]),
    ]
    .concat()
}
fn cloud_request(media: Bytes) -> Bytes {
    [w(&[0x14967978, 0]), peer(), media].concat()
}

#[test]
fn header_flags_prioritize_private_chat_and_preserve_optional_titles() {
    let cases = [
        (7, Some("Personal"), "private"),
        (2, None, "group"),
        (4, Some("Unknown"), "unknown"),
        (0, None, "unknown"),
        (1, None, "private"),
        (6, Some("Group 📌"), "group"),
        (3, None, "private"),
        (5, Some(""), "private"),
    ];
    let mut replies = vec![];
    let mut actions = vec![];
    let mut trace = vec![];
    let mut rpc = vec![];
    for (flags, title, kind) in cases {
        let header = format!("head {flags} 📌");
        replies.push(json!(
            ([w(&[0x5e0fb7b9, flags]), title.map(text).unwrap_or_default()].concat())
        ));
        actions.push(json!({"op":"header","header":header}));
        trace.push(json!([true, [[kind, title]], null]));
        rpc.push([w(&[0x43fe19f3]), text(&header)].concat());
    }
    let bad = "x".repeat(254);
    replies.push(json!("IMPORT_FORMAT_INVALID"));
    actions.push(json!({"op":"header","header":bad}));
    trace.push(failure("generic"));
    rpc.push([w(&[0x43fe19f3]), text(&bad)].concat());
    let actual = single(json!({(HEADER):replies}), json!(actions));
    assert_eq!(actual, json!({"trace":trace,"rpc":{(HEADER):rpc}}));
}

#[test]
fn peer_checks_distinguish_empty_confirmation_alerts_refusals_and_missing_peers() {
    let remote = [
        ("CHAT_ADMIN_REQUIRED", "chatAdminRequired"),
        ("IMPORT_PEER_TYPE_INVALID", "invalidChatType"),
        ("USER_IS_BLOCKED", "userBlocked"),
        ("USER_NOT_MUTUAL_CONTACT", "notMutualContact"),
        ("FLOOD_WAIT", "limitExceeded"),
        ("PEER_ID_INVALID", "generic"),
    ];
    let prompt = |value: &str| [w(&[0xa24de717]), text(value)].concat();
    let mut replies = vec![json!(prompt("")), json!(prompt("Import here?"))];
    let mut trace = vec![
        json!([true, [["allowed"]], null]),
        json!([true, [["alert", "Import here?"]], null]),
    ];
    for (error, expected) in remote {
        replies.push(json!(error));
        trace.push(failure(expected));
    }
    let mut actions = vec![users()];
    actions.extend(vec![json!({"op":"check","peer":1301}); replies.len()]);
    actions.push(json!({"op":"check","peer":1302}));
    trace.push(failure("generic"));
    let wire = [w(&[0x5dc60f03]), peer()].concat();
    let actual = single(json!({(CHECK):replies}), json!(actions));
    assert_eq!(actual, json!({"trace":trace,"rpc":{(CHECK):vec![wire;8]}}));
}

#[test]
fn uploaded_header_binds_media_count_and_all_start_attempts_to_the_returned_session() {
    let ids = [9001_i64, 9_007_199_254_740_993];
    let start = json!({"op":"start"});
    let inputs=ids.map(|id|json!({"replies":{(PART):[yes()],(INIT):[session(id)],(START):[yes(),w(&[0xbc799737]),"IMPORT_ID_INVALID"]},
        "actions":[users(),temp(),file(),init(6),start,start,start]}));
    for (id, actual) in ids.into_iter().zip(run(inputs.to_vec())) {
        let parts = parts(&actual, 1);
        let request = init_request(input_file(&parts[0], SAMPLE), 6);
        let wire = [w(&[0xb43df344]), peer(), long(id)].concat();
        assert_eq!(
            actual,
            json!({"trace":[[true,["session"],null],[true,[],null],failure("generic"),failure("generic")],
            "rpc":{(PART):parts,(INIT):[request],(START):[wire,wire,wire]}})
        );
    }
}

#[test]
fn session_errors_map_after_upload_and_missing_files_skip_the_upload() {
    let errors = [
        "CHAT_ADMIN_REQUIRED",
        "IMPORT_PEER_TYPE_INVALID",
        "USER_IS_BLOCKED",
        "FLOOD_WAIT",
        "IMPORT_ID_INVALID",
    ];
    let mut actions = vec![users(), temp(), file()];
    actions.extend(vec![init(0); 5]);
    actions.extend([
        json!({"op":"init","file":"history.txt","peer":1302,"count":0}),
        json!({"op":"file","file":"missing.txt"}),
        json!({"op":"init","file":"missing.txt","peer":1301,"count":0}),
    ]);
    let actual = single(json!({(PART):vec![yes();6],(INIT):errors}), json!(actions));
    let parts = parts(&actual, 6);
    let requests: Vec<_> = parts
        .iter()
        .map(|part| input_file(part, SAMPLE))
        .take(5)
        .map(|file| init_request(file, 0))
        .collect();
    input_file(&parts[5], SAMPLE);
    let trace = [
        "chatAdminRequired",
        "invalidChatType",
        "userBlocked",
        "limitExceeded",
        "generic",
        "generic",
        "generic",
    ]
    .map(failure);
    assert_eq!(
        actual,
        json!({"trace":trace,"rpc":{(PART):parts,(INIT):requests}})
    );
}

#[test]
fn attachment_types_override_mime_and_report_progress_while_empty_and_missing_files_skip_rpc() {
    let kinds = ["photo", "file", "video", "sticker", "voice", "file", "file"];
    let mime = [
        None,
        Some(MIME),
        Some("video/mp4"),
        Some("image/webp"),
        Some("audio/ogg"),
        Some(MIME),
        Some(MIME),
    ];
    let name = "attachment.dat";
    let attach = |file: &str, kind: &str| json!({"op":"attach","file":file,"kind":kind,"mime":MIME,"name":name,"dispose":false});
    let mut actions = vec![
        users(),
        temp(),
        file(),
        json!({"op":"file","file":"empty","bytes":[]}),
        json!({"op":"file","file":"absent"}),
        init(5),
        attach("empty", "photo"),
        attach("absent", "voice"),
    ];
    actions.extend(kinds.map(|kind| attach("history.txt", kind)));
    actions.push(json!({"op":"exists","file":"history.txt"}));
    let mut replies = vec![json!(w(&[0x3ded6320])); 5];
    replies.extend([json!("CHAT_ADMIN_REQUIRED"), json!("MEDIA_EMPTY")]);
    let actual = single(
        json!({(PART):vec![yes();8],(INIT):[session(9002)],(MEDIA):replies}),
        json!(actions),
    );
    let parts = parts(&actual, 8);
    let header = init_request(input_file(&parts[0], SAMPLE), 5);
    let mut requests = vec![];
    for (part, mime) in parts[1..].iter().zip(mime) {
        let file = input_file(part, SAMPLE);
        let media = match mime {
            Some(value) => upload_document(file, None, value, name),
            None => upload_photo(file),
        };
        requests.push([w(&[0x2a862092]), peer(), long(9002), text(name), media].concat());
    }
    let mut trace = vec![
        json!([true, ["session"], null]),
        json!([true, [1], null]),
        json!([true, [1], null]),
    ];
    trace.extend(vec![json!([true, [1, 1], null]); 5]);
    trace.extend([
        json!([false, [1], "chatAdminRequired"]),
        json!([false, [1], "generic"]),
        json!(true),
    ]);
    assert_eq!(
        actual,
        json!({"trace":trace,"rpc":{(PART):parts,(INIT):[header],(MEDIA):requests}})
    );
}

fn photo(id: i64) -> Bytes {
    let size = [w(&[0x75c78e60]), text("m"), w(&[10, 20, 123])].concat();
    [
        w(&[0xe216eb63, 1, 0xfb197a65, 0]),
        long(id),
        long(id + 500),
        bytes(&[3, 4]),
        w(&[7200]),
        vector(vec![size]),
        w(&[2]),
    ]
    .concat()
}
fn document(id: i64) -> Bytes {
    let attr = [w(&[0x15590068]), text("server.bin")].concat();
    [
        w(&[0x52d8ccd9, 1, 0x8fd4c4d8, 0]),
        long(id),
        long(id + 500),
        bytes(&[3, 4]),
        w(&[7200]),
        text("application/octet-stream"),
        long(23),
        w(&[2]),
        vector(vec![attr]),
    ]
    .concat()
}
fn image_row(id: i64) -> Value {
    json!([
        "image",
        0,
        id,
        [id, id + 500, [3, 4]],
        [[10, 20]],
        [false, true]
    ])
}
fn file_row(id: i64) -> Value {
    json!([
        "file",
        5,
        id,
        id,
        id + 500,
        [3, 4],
        "server.bin",
        23,
        "application/octet-stream",
        [false, true]
    ])
}

#[test]
fn standalone_image_returns_the_cloud_reference_and_rejects_empty_media_errors_and_missing_peers() {
    let upload = |id: i64, caption: &str| json!({"op":"image","peer":id,"text":caption,"bytes":SAMPLE,"width":10,"height":20});
    let actual = single(
        json!({(PART):vec![yes();4],(CLOUD):[photo(2001),w(&[0x3ded6320]),"MEDIA_EMPTY"]}),
        json!([
            users(),
            upload(1301, "ignored caption"),
            upload(1301, ""),
            upload(1301, ""),
            upload(1302, "")
        ]),
    );
    let parts = parts(&actual, 4);
    let requests: Vec<_> = parts[..3]
        .iter()
        .map(|part| cloud_request(upload_photo(input_file(part, SAMPLE))))
        .collect();
    input_file(&parts[3], SAMPLE);
    let rejected = json!([false, [1], "generic"]);
    assert_eq!(
        actual,
        json!({"trace":[[true,[1,image_row(2001)],null],rejected,rejected,rejected],
        "rpc":{(PART):parts,(CLOUD):requests}})
    );
}

#[test]
fn standalone_document_binds_thumbnail_separately_and_rejects_empty_document() {
    let thumb = [7_u8, 8];
    let plain = json!({"op":"document","peer":1301,"text":"","bytes":SAMPLE,"name":"client.bin","mime":MIME,"large":false});
    let mut with_thumb = plain.clone();
    with_thumb["thumb"] = json!(thumb);
    let empty = [w(&[0x52d8ccd9, 1, 0x36f8c871]), long(2101)].concat();
    let inputs = vec![
        json!({"replies":{(PART):[],(CLOUD):[document(2101)]},
        "gate":{"method":PART,"suffix":bytes(&thumb),"reply":yes(),"delay":100},"actions":[users(),with_thumb]}),
        json!({"replies":{(PART):[yes()],(CLOUD):[empty]},"actions":[users(),plain]}),
    ];
    let results = run(inputs);
    let first = parts(&results[0], 2);
    let main = first.iter().find(|p| p.ends_with(&bytes(SAMPLE))).unwrap();
    let preview = first.iter().find(|p| p.ends_with(&bytes(&thumb))).unwrap();
    let request = cloud_request(upload_document(
        input_file(main, SAMPLE),
        Some(input_file(preview, &thumb)),
        MIME,
        "client.bin",
    ));
    assert_eq!(
        results[0],
        json!({"trace":[[true,[1,file_row(2101)],null]],"rpc":{(PART):first,(CLOUD):[request]}})
    );
    let second = parts(&results[1], 1);
    let rejected = cloud_request(upload_document(
        input_file(&second[0], SAMPLE),
        None,
        MIME,
        "client.bin",
    ));
    assert_eq!(
        results[1],
        json!({"trace":[[false,[1],"generic"]],"rpc":{(PART):second,(CLOUD):[rejected]}})
    );
}

fn store(id: i64, data: &[u8]) -> Value {
    json!({"op":"store","resource":id,"bytes":data})
}
fn cloud_image(id: i64) -> Value {
    json!({"op":"cloud","peer":1301,"media":{"kind":"image","namespace":7,"id":id,
        "sizes":[{"resource":id,"width":10,"height":20}]}})
}

#[test]
fn cloud_images_reuse_uploaded_identical_bytes_across_resources_but_upload_changed_contents() {
    let changed = b"abd";
    let actual = single(
        json!({(PART):[yes(),yes()],(CLOUD):[photo(2201),photo(2202)]}),
        json!([
            users(),
            store(301, SAMPLE),
            cloud_image(301),
            store(302, SAMPLE),
            cloud_image(302),
            store(303, changed),
            cloud_image(303)
        ]),
    );
    let parts = parts(&actual, 2);
    let first = cloud_request(upload_photo(input_file(&parts[0], SAMPLE)));
    let last = cloud_request(upload_photo(input_file(&parts[1], changed)));
    let result = |id| json!([true, [true, [1, image_row(id)], null]]);
    assert_eq!(
        actual,
        json!({"trace":[result(2201),result(2201),result(2202)],"rpc":{(PART):parts,(CLOUD):[first,last]}})
    );
}

#[test]
fn cloud_files_reupload_and_reject_unsupported_sources_and_wrong_media() {
    let local = json!({"op":"cloud","peer":1301,"media":{"kind":"file","namespace":8,"id":353,
        "resource":353,"name":"local.bin","mime":MIME,"size":3}});
    let actual = single(
        json!({(PART):[yes(),yes()],(CLOUD):[document(2301),w(&[0x3ded6320])]}),
        json!([users(),{"op":"cloud","peer":1301,"media":{"kind":"map","latitude":1,"longitude":2}},
            {"op":"cloud","peer":1301,"media":{"kind":"image","namespace":7,"id":351,"sizes":[]}},
            store(353,SAMPLE),local,local]),
    );
    let parts = parts(&actual, 2);
    let requests: Vec<_> = parts
        .iter()
        .map(|part| {
            cloud_request(upload_document(
                input_file(part, SAMPLE),
                None,
                MIME,
                "local.bin",
            ))
        })
        .collect();
    let unsupported = json!([false, failure("generic")]);
    assert_eq!(
        actual,
        json!({"trace":[unsupported,unsupported,[true,[true,[1,file_row(2301)],null]],[true,[false,[1],"generic"]]],
        "rpc":{(PART):parts,(CLOUD):requests}})
    );
}
