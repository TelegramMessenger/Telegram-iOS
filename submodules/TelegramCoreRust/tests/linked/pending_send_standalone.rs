use serde_json::{json, Value};

type Bytes = Vec<u8>;

const PART: &str = "upload.saveFilePart";
const BIG: &str = "upload.saveBigFilePart";
const MEDIA: &str = "messages.uploadMedia";
const SECRET: &str = "messages.uploadEncryptedFile";
const VECTOR: u32 = 0x1cb5c415;

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|v| v.to_le_bytes()).collect()
}
fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}
fn string(value: &str) -> Bytes {
    let mut data = vec![value.len() as u8];
    data.extend_from_slice(value.as_bytes());
    data.resize((data.len() + 3) & !3, 0);
    data
}
fn vector(items: &[Bytes]) -> Bytes {
    [words(&[VECTOR, items.len() as u32]), items.concat()].concat()
}
fn input_peer(id: i64) -> Bytes {
    [words(&[0xdde8a54c]), long(id), long(id + 1000)].concat()
}
fn accepted() -> Bytes {
    words(&[0x997275b5])
}
fn document() -> Bytes {
    [
        words(&[0x8fd4c4d8, 0]),
        long(501),
        long(502),
        string("ref"),
        words(&[100]),
        string("application/x-fixture"),
        long(3),
        words(&[2]),
        vector(&[[words(&[0x15590068]), string("a.bin")].concat()]),
    ]
    .concat()
}
fn photo() -> Bytes {
    [
        words(&[0xfb197a65, 0]),
        long(601),
        long(602),
        string("ref"),
        words(&[100]),
        vector(&[[words(&[0x75c78e60]), string("x"), words(&[90, 160, 3])].concat()]),
        words(&[2]),
    ]
    .concat()
}
fn photo_reply() -> Bytes {
    [words(&[0xe216eb63, 1]), photo()].concat()
}
fn document_reply() -> Bytes {
    [words(&[0x52d8ccd9, 1]), document()].concat()
}
fn empty_reply() -> Bytes {
    words(&[0x3ded6320])
}
fn encrypted_file(size: i64) -> Bytes {
    [
        words(&[0xa8008cd8]),
        long(701),
        long(702),
        long(size),
        words(&[4, 99]),
    ]
    .concat()
}
fn cloud_photo() -> Value {
    json!([
        "done",
        ["image", 0, [[90, 160, "CloudPhotoSizeMediaResource"]]]
    ])
}
fn cloud_document() -> Value {
    json!([
        "done",
        [
            "file",
            5,
            "application/x-fixture",
            3,
            1,
            "CloudDocumentMediaResource"
        ]
    ])
}
fn store(local: i64, bytes: &[u8]) -> Value {
    json!({"op":"store","local":local,"bytes":bytes})
}
fn image(id: i64, local: i64) -> Value {
    json!({"kind":"image","id":id,"local":local})
}
fn file(id: i64, local: i64) -> Value {
    json!({"kind":"file","id":id,"local":local})
}
fn cloud(peer: i64, media: Value) -> Value {
    json!({"op":"cloud","peer":peer,"media":media})
}
fn scenario(replies: Value, actions: Vec<Value>) -> Value {
    json!({"users":[1000,1301],"replies":replies,"actions":actions})
}
fn batch(inputs: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    let results = crate::common::batch("linked-pending_send_standalone", &inputs);
    assert_eq!(results.len(), inputs.len());
    results
}
fn request(result: &Value, method: &str, index: usize) -> Bytes {
    serde_json::from_value(result["requests"][method][index].clone()).unwrap()
}
fn counts(result: &Value) -> [u64; 4] {
    [PART, BIG, MEDIA, SECRET].map(|method| result["counts"][method].as_u64().unwrap())
}

#[test]
fn cloud_images_reuse_the_first_upload_of_the_same_bytes() {
    let results = batch(vec![scenario(
        json!({ (PART): [accepted()], (MEDIA): [photo_reply()] }),
        vec![
            store(1, b"abc"),
            store(2, b"abc"),
            cloud(1301, image(11, 1)),
            cloud(1301, image(12, 2)),
        ],
    )]);
    assert_eq!(
        results[0]["trace"],
        json!([[cloud_photo()], [cloud_photo()]])
    );
    assert_eq!(counts(&results[0]), [1, 0, 1, 0]);
    let upload = request(&results[0], MEDIA, 0);
    let head = [
        words(&[0x14967978, 0]),
        input_peer(1301),
        words(&[0x7d8375da, 0, 0xf52ff27f]),
    ]
    .concat();
    assert_eq!(upload[..head.len()], head);
    assert_eq!(
        upload[head.len() + 8..],
        [words(&[1]), string("file.jpg"), string("")].concat()
    );
}

#[test]
fn cloud_image_failures_report_failed_without_caching_the_upload() {
    let results = batch(vec![scenario(
        json!({ (PART): ["FILE_PART_INVALID", accepted(), accepted(), accepted(), accepted()], (MEDIA): ["MEDIA_INVALID", empty_reply(), photo_reply()] }),
        vec![
            store(1, b"abc"),
            store(2, b"abd"),
            store(3, b"abe"),
            store(4, b"abd"),
            cloud(1301, image(11, 1)),
            cloud(1301, image(12, 2)),
            cloud(1301, image(13, 3)),
            cloud(1301, image(14, 4)),
            cloud(999, image(15, 1)),
            cloud(1301, json!({"kind":"image","id":16,"local":1,"empty":true})),
            cloud(1301, json!({"kind":"map","id":17})),
            json!({"op":"cloud","secret":50,"media":image(18, 1)}),
        ],
    )]);
    assert_eq!(
        results[0]["trace"],
        json!([
            [["failed"]],
            [["failed"]],
            [["failed"]],
            [cloud_photo()],
            [["failed"]],
            [["failed"]],
            [["failed"]],
            [["failed"]]
        ])
    );
}

#[test]
fn an_image_over_five_megabytes_is_uploaded_again_for_every_media() {
    let results = batch(vec![json!({
        "users":[1000,1301],"accept":true,
        "replies":{ (MEDIA): [photo_reply(), photo_reply()] },
        "actions":[
            {"op":"store","local":1,"fill":6 * 1024 * 1024},
            cloud(1301, image(11, 1)),
            cloud(1301, image(12, 1)),
        ]
    })]);
    assert_eq!(
        results[0]["trace"],
        json!([[cloud_photo()], [cloud_photo()]])
    );
    assert_eq!(results[0]["counts"][MEDIA], json!(2));
}

#[test]
fn cloud_files_upload_their_document_and_report_each_failure() {
    let sized = json!({"kind":"file","id":21,"reference":31,"path":"/nonexistent","size":3});
    let large = json!({"kind":"file","id":22,"local":2,"large":true,"partial":true,"declared":3});
    let results = batch(vec![scenario(
        json!({ (PART): [accepted(), accepted(), "FILE_PART_INVALID", accepted(), accepted(), accepted()],
            (MEDIA): [document_reply(), document_reply(), "MEDIA_INVALID", empty_reply()] }),
        vec![
            json!({"op":"store","reference":31,"path":"/nonexistent","bytes":[1,2,3]}),
            store(2, b"def"),
            store(3, b"ghi"),
            store(4, b"jkl"),
            store(5, b"mno"),
            cloud(1301, sized),
            cloud(1301, large),
            cloud(1301, file(23, 3)),
            cloud(1301, file(24, 4)),
            cloud(1301, file(25, 5)),
            cloud(999, file(26, 2)),
        ],
    )]);
    assert_eq!(
        results[0]["trace"],
        json!([
            [cloud_document()],
            [cloud_document()],
            [["failed"]],
            [["failed"]],
            [["failed"]],
            [["failed"]]
        ])
    );
    let upload = request(&results[0], MEDIA, 0);
    let head = [
        words(&[0x14967978, 0]),
        input_peer(1301),
        words(&[0x37c9330, 0]),
    ]
    .concat();
    assert_eq!(upload[..head.len()], head);
    let tail = [
        string("application/x-fixture"),
        vector(&[[words(&[0x15590068]), string("a.bin")].concat()]),
    ]
    .concat();
    assert_eq!(upload[upload.len() - tail.len()..], tail);
}

#[test]
fn secret_uploads_register_the_encrypted_file_and_build_secret_media() {
    let secret_resource = json!([701, 702, 4096, 4096, 4, [32, 32]]);
    let secret_image = json!([
        "result",
        ["image", 7, [[11, 12, 701, 702, 4096, 4096, 4, [32, 32]]]]
    ]);
    let secret_file = json!([
        "result",
        ["file", 8, "application/x-fixture", 4096, 1, secret_resource]
    ]);
    let results = batch(vec![
        json!({
            "users":[1000,1301],"secrets":[[50,1301]],
            "replies":{ (PART): [accepted(), accepted()], (SECRET): [encrypted_file(4096), encrypted_file(4096)] },
            "actions":[
                {"op":"image","secret":50,"bytes":[1,2,3]},
                {"op":"file","secret":50,"bytes":[4,5,6]},
            ]
        }),
        json!({
            "users":[1000,1301],"secrets":[[50,1301]],
            "replies":{ (PART): [accepted(), accepted(), "FILE_PART_INVALID", "FILE_PART_INVALID", accepted(), accepted(), accepted(), accepted()],
                (SECRET): [words(&[0xc21f497e]), words(&[0xc21f497e]), "CHAT_INVALID", "CHAT_INVALID"] },
            "actions":[
                {"op":"image","secret":50,"bytes":[1]},
                {"op":"file","secret":50,"bytes":[2]},
                {"op":"image","secret":50,"bytes":[3]},
                {"op":"file","secret":50,"bytes":[4]},
                {"op":"image","secret":50,"bytes":[5]},
                {"op":"file","secret":50,"bytes":[6]},
                {"op":"image","secret":51,"bytes":[7]},
                {"op":"file","secret":51,"bytes":[8]},
            ]
        }),
    ]);
    assert_eq!(results[0]["trace"], json!([[secret_image], [secret_file]]));
    assert_eq!(counts(&results[0]), [2, 0, 0, 2]);
    for index in 0..2 {
        let upload = request(&results[0], SECRET, index);
        let head = [
            words(&[0x5057c497, 0xf141b5e1, 50]),
            long(5050),
            words(&[0x64bd0306]),
        ]
        .concat();
        assert_eq!(upload[..head.len()], head);
        assert_eq!(upload[head.len() + 8..head.len() + 12], words(&[1]));
    }
    let failed = json!([["error"]]);
    assert_eq!(
        results[1]["trace"],
        json!([failed, failed, failed, failed, failed, failed, failed, failed])
    );
    assert_eq!(results[1]["counts"][SECRET], json!(4));
}

#[test]
fn plain_uploads_fail_on_missing_peers_and_unusable_replies() {
    let file_result = json!([[
        "result",
        [
            "file",
            5,
            "application/x-fixture",
            3,
            1,
            "CloudDocumentMediaResource"
        ]
    ]]);
    let results = batch(vec![
        scenario(
            json!({ (PART): [accepted(), accepted(), accepted(), accepted()],
                (MEDIA): [empty_reply(), words(&[0x52d8ccd9, 0])] }),
            vec![
                json!({"op":"image","peer":999,"bytes":[1]}),
                json!({"op":"file","peer":999,"bytes":[2]}),
                json!({"op":"file","peer":1301,"bytes":[3]}),
                json!({"op":"file","peer":1301,"bytes":[4]}),
            ],
        ),
        json!({
            "users":[1000,1301],"slowPart":[9,9,9,9],
            "replies":{ (MEDIA): [document_reply()] },
            "actions":[{"op":"file","peer":1301,"bytes":[1,2,3],"thumbnail":[9,9,9,9]}]
        }),
    ]);
    let failed = json!([["error"]]);
    assert_eq!(results[0]["trace"], json!([failed, failed, failed, failed]));
    assert_eq!(counts(&results[0]), [4, 0, 2, 0]);
    assert_eq!(results[1]["trace"], json!([file_result]));
    assert_eq!(counts(&results[1]), [2, 0, 1, 0]);
    let upload = request(&results[1], MEDIA, 0);
    let head = [
        words(&[0x14967978, 0]),
        input_peer(1301),
        words(&[0x37c9330, 4, 0xf52ff27f]),
    ]
    .concat();
    assert_eq!(upload[..head.len()], head);
}
