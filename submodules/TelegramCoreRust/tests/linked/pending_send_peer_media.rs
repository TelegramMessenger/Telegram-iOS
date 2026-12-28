use serde_json::{json, Value};

type Bytes = Vec<u8>;

const SET: &str = "messages.setChatWallPaper";
const UPLOAD: &str = "account.uploadWallPaper";
const PART: &str = "upload.saveFilePart";
const VECTOR: u32 = 0x1cb5c415;
const SEEDED: i32 = 2_000_000_000;
const SERVER: i32 = 2_000_000_100;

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
fn accepted() -> Bytes {
    words(&[0x997275b5])
}
fn user(id: i64) -> Bytes {
    [words(&[0x59511722]), long(id)].concat()
}
fn input_peer(id: i64) -> Bytes {
    [words(&[0xdde8a54c]), long(id), long(id + 1000)].concat()
}
fn set_wallpaper(flags: u32, peer: i64, tail: &[Bytes]) -> Bytes {
    [words(&[0x8ffacae1, flags]), input_peer(peer), tail.concat()].concat()
}
fn settings(flags: u32, tail: &[u32]) -> Bytes {
    [words(&[0x372efcd0, flags]), words(tail)].concat()
}
fn no_file(id: i64) -> Bytes {
    [words(&[0x967a462e]), long(id)].concat()
}
fn color_wallpaper(color: u32) -> Bytes {
    [
        words(&[0xe0804116]),
        long(0),
        words(&[4]),
        settings(1, &[color]),
    ]
    .concat()
}
fn thumb_document() -> Bytes {
    [
        words(&[0x8fd4c4d8, 1]),
        long(771),
        long(772),
        string("ref"),
        words(&[100]),
        string("image/jpeg"),
        long(4),
        vector(&[[words(&[0x75c78e60]), string("m"), words(&[90, 160, 4])].concat()]),
        words(&[2]),
        vector(&[]),
    ]
    .concat()
}
fn file_wallpaper() -> Bytes {
    [
        words(&[0xa437c3ed]),
        long(881),
        words(&[4]),
        long(882),
        string("uploaded"),
        thumb_document(),
        settings(2, &[]),
    ]
    .concat()
}
fn server_message(id: i32, peer: i64, both: u32, wallpaper: Bytes) -> Bytes {
    [
        words(&[0x7a800e0a, 0x102, id as u32]),
        user(1000),
        user(peer),
        words(&[SERVER as u32, 0x5060a3f4, both]),
        wallpaper,
    ]
    .concat()
}
fn updates(items: &[Bytes]) -> Bytes {
    [
        words(&[0x74ae4240]),
        vector(items),
        vector(&[]),
        vector(&[]),
        words(&[7200, 0]),
    ]
    .concat()
}
fn delivered(message: Bytes) -> Bytes {
    updates(&[[words(&[0x1f2b0afd]), message, words(&[1, 1])].concat()])
}
fn held(reply: Bytes, ms: u32) -> Value {
    json!({ (SET): {"reply": reply, "ms": ms} })
}
fn add(peer: i64, wallpaper: Value, both: bool) -> Value {
    json!({"op":"add","peer":peer,"wallpaper":wallpaper,"both":both})
}
fn finished(peer: i64) -> Value {
    json!({"op":"finished","peer":peer})
}
fn started(peer: i64) -> Value {
    json!({"op":"started","peer":peer})
}
fn requested(method: &str, count: u32) -> Value {
    json!({"op":"requested","method":method,"count":count})
}
fn sleep(ms: u32) -> Value {
    json!({"op":"sleep","ms":ms})
}
fn dump(peer: i64, ids: Value) -> Value {
    json!({"op":"messages","peer":peer,"ids":ids})
}
fn cached(peer: i64) -> Value {
    json!({"op":"cached","peer":peer})
}
fn local(flags: u32, both: bool, wallpaper: Value) -> Value {
    json!({"timestamp":SEEDED,"author":1000,"flags":flags,"unique":true,"outgoing":[true,false],"media":[["wallpaper",both,wallpaper]]})
}
fn cloud(both: bool, wallpaper: Value) -> Value {
    json!({"timestamp":SERVER,"author":1000,"flags":0,"unique":true,"outgoing":null,"media":[["wallpaper",both,wallpaper]]})
}
fn item(peer: i64, wallpaper: &Value, both: bool, id: i32, progress: u32) -> Value {
    json!([peer, wallpaper, both, [1, id], progress])
}
fn batch(inputs: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    let results = crate::common::batch("linked-pending_send_peer_media", &inputs);
    assert_eq!(results.len(), inputs.len());
    results
}

#[test]
fn delivered_wallpaper_replaces_the_local_service_message_and_reports_progress() {
    let color = json!(["color", 0x112233]);
    let results = batch(vec![json!({
        "users":[1000,1301],"cached":[1301],"seed":[[1301,5,SEEDED]],"watch":[[1301,1],[1302,1]],
        "held": held(delivered(server_message(20, 1301, 2, color_wallpaper(0x112233))), 1500),
        "record":[SET],
        "actions":[
            add(1301, json!({"color":0x112233}), true),
            started(1301),
            dump(1301, json!([[1,1],[0,20]])),
            cached(1301),
            finished(1301),
            dump(1301, json!([[1,1],[0,20]])),
            cached(1301),
        ]
    })]);
    assert_eq!(
        results[0],
        json!({
            "trace":[
                [local(0, true, color.clone()), null],
                color,
                [null, cloud(true, color.clone())],
                color,
            ],
            "states":[[], [item(1301, &color, true, 1, 0)], []],
            "progress":[[null, 0, null], [null]],
            "events":[1, 0],
            "requests":{ (SET): [set_wallpaper(13, 1301, &[no_file(0), settings(1, &[0x112233])])] }
        })
    );
}

#[test]
fn rejected_wallpaper_deletes_the_local_message_but_keeps_the_optimistic_cache() {
    let color = json!(["color", 7]);
    let emoticon = json!(["emoticon", "x"]);
    let results = batch(vec![json!({
        "users":[1000,1301,1302],"cached":[1301,1302],"seed":[[1301,5,SEEDED],[1302,5,SEEDED]],"watch":[[1301,1]],
        "replies":{ (SET): ["FLOOD_WAIT_3", "WALLPAPER_INVALID"] },
        "record":[SET],
        "actions":[
            add(1301, json!({"color":7}), false),
            finished(1301),
            json!({"op":"states","count":3}),
            add(1302, json!({"emoticon":"x"}), true),
            json!({"op":"states","count":5}),
            dump(1301, json!([[1,1]])),
            dump(1302, json!([[1,1]])),
            cached(1301),
            cached(1302),
        ]
    })]);
    assert_eq!(
        results[0],
        json!({
            "trace":[[null], [null], color, emoticon],
            "states":[[], [item(1301, &color, false, 1, 0)], [], [item(1302, &emoticon, true, 1, 0)], []],
            "progress":[[null, 0, null]],
            "events":[1],
            "requests":{ (SET): [
                set_wallpaper(5, 1301, &[no_file(0), settings(1, &[7])]),
                set_wallpaper(13, 1302, &[no_file(0), settings(128, &[]), string("x")]),
            ] }
        })
    );
}

#[test]
fn other_wallpaper_kinds_send_their_own_arguments_and_keep_the_local_message_without_a_server_copy()
{
    let gradient = json!({"id":55,"gradient":[1,2],"rotation":90});
    let gradient_snapshot = json!(["gradient", 55, [1, 2]]);
    let cases = vec![
        (
            gradient,
            gradient_snapshot,
            set_wallpaper(5, 1301, &[no_file(55), settings(17, &[1, 2, 90])]),
        ),
        (
            json!({"builtin":true}),
            json!(["builtin"]),
            set_wallpaper(0, 1301, &[]),
        ),
        (
            json!({"reference":9}),
            json!(["image", 1]),
            set_wallpaper(0, 1301, &[]),
        ),
        (
            json!({"empty":true}),
            json!(["image", 0]),
            set_wallpaper(0, 1301, &[]),
        ),
    ];
    let inputs = cases
        .iter()
        .map(|(wallpaper, _, _)| {
            json!({
                "users":[1000,1301],"cached":[1301],"seed":[[1301,5,SEEDED]],"record":[SET],
                "replies":{ (SET): [updates(&[])] },
                "actions":[
                    add(1301, wallpaper.clone(), false),
                    json!({"op":"states","count":3}),
                    dump(1301, json!([[1,1]])),
                    cached(1301),
                ]
            })
        })
        .collect();
    for (result, (_, snapshot, request)) in batch(inputs).iter().zip(&cases) {
        assert_eq!(
            *result,
            json!({
                "trace":[[local(0, false, snapshot.clone())], snapshot],
                "states":[[], [item(1301, snapshot, false, 1, 0)], []],
                "progress":[],
                "events":[],
                "requests":{ (SET): [request] }
            })
        );
    }
}

#[test]
fn cancel_and_replacement_drop_the_upload_and_only_cancel_deletes_its_message() {
    let color = json!(["color", 1]);
    let emoticon = json!(["emoticon", "y"]);
    let results = batch(vec![
        json!({
            "users":[1000,1301],"seed":[[1301,5,SEEDED]],"watch":[[1301,1]],"record":[SET],
            "held": held(delivered(server_message(20, 1301, 0, color_wallpaper(1))), 1500),
            "actions":[
                add(1301, json!({"color":1}), false),
                requested(SET, 1),
                json!({"op":"cancel","peer":1302}),
                json!({"op":"cancel","peer":1301}),
                finished(1301),
                sleep(2000),
                dump(1301, json!([[1,1],[0,20]])),
            ]
        }),
        json!({
            "users":[1000,1301],"seed":[[1301,5,SEEDED]],"watch":[[1301,1],[1301,2]],
            "held": held(delivered(server_message(21, 1301, 0, color_wallpaper(1))), 1500),
            "actions":[
                add(1301, json!({"color":1}), false),
                requested(SET, 1),
                add(1301, json!({"emoticon":"y"}), false),
                json!({"op":"states","count":3}),
                finished(1301),
                sleep(300),
                dump(1301, json!([[1,1],[1,2],[0,21]])),
            ]
        }),
        json!({
            "users":[1000,1301],"seed":[[1301,5,SEEDED]],"watch":[[1301,1]],"record":[SET],
            "actions":[
                json!({"op":"block","ms":1000}),
                add(1301, json!({"color":1}), false),
                json!({"op":"cancel","peer":1301}),
                json!({"op":"settled"}),
                dump(1301, json!([[1,1]])),
            ]
        }),
        json!({
            "users":[1000,1301],"seed":[[1301,5,SEEDED]],"watch":[[1301,1]],
            "held": held(delivered(server_message(22, 1301, 0, color_wallpaper(1))), 1500),
            "actions":[
                add(1301, json!({"color":1}), false),
                requested(SET, 1),
                json!({"op":"delete","peer":1301,"id":1}),
                finished(1301),
                dump(1301, json!([[1,1],[0,22]])),
            ]
        }),
    ]);
    let request = set_wallpaper(5, 1301, &[no_file(0), settings(1, &[1])]);
    assert_eq!(
        results[0],
        json!({
            "trace":[[null, null]],
            "states":[[], [item(1301, &color, false, 1, 0)], []],
            "progress":[[null, 0, null]],
            "events":[1],
            "requests":{ (SET): [request] }
        })
    );
    assert_eq!(
        results[1],
        json!({
            "trace":[[local(0, false, color.clone()), null, cloud(false, color.clone())]],
            "states":[[], [item(1301, &color, false, 1, 0)], [item(1301, &emoticon, false, 2, 0)], []],
            "progress":[[null, 0, null], [null, 0, null]],
            "events":[2, 2],
            "requests":{}
        })
    );
    assert_eq!(
        results[2],
        json!({
            "trace":[[local(0, false, color.clone())]],
            "states":[[]],
            "progress":[[null]],
            "events":[0],
            "requests":{ (SET): [] }
        })
    );
    assert_eq!(
        results[3],
        json!({
            "trace":[[null, null]],
            "states":[[], [item(1301, &color, false, 1, 0)], []],
            "progress":[[null, 0, null]],
            "events":[1],
            "requests":{}
        })
    );
}

#[test]
fn a_peer_without_an_input_peer_stays_uploading_until_cancelled() {
    let color = json!(["color", 3]);
    let results = batch(vec![json!({
        "users":[1000],"strangers":[1400],"seed":[[1400,5,SEEDED]],"watch":[[1400,1]],"record":[SET],
        "actions":[
            add(1400, json!({"color":3}), false),
            started(1400),
            sleep(500),
            dump(1400, json!([[1,1]])),
            json!({"op":"cancel","peer":1400}),
            finished(1400),
            sleep(100),
            dump(1400, json!([[1,1]])),
        ]
    })]);
    assert_eq!(
        results[0],
        json!({
            "trace":[[local(0, false, color.clone())], [null]],
            "states":[[], [item(1400, &color, false, 1, 0)], []],
            "progress":[[null, 0, null]],
            "events":[1],
            "requests":{ (SET): [] }
        })
    );
}

#[test]
fn a_local_image_is_uploaded_as_a_wallpaper_before_it_is_set_on_the_chat() {
    let image = json!(["image", 1]);
    let data = json!([119, 97, 108, 108]);
    let file = json!(["file", "uploaded", 881, 882, data, [data]]);
    let prepare = json!({"op":"resource","local":41,"bytes":[119,97,108,108]});
    let results = batch(vec![
        json!({
            "users":[1000,1301],"cached":[1301],"seed":[[1301,5,SEEDED]],"watch":[[1301,1]],"record":[SET, UPLOAD],
            "replies":{
                (PART): [accepted()],
                (UPLOAD): [file_wallpaper()],
                (SET): [delivered(server_message(23, 1301, 0, file_wallpaper()))]
            },
            "actions":[
                prepare,
                add(1301, json!({"local":41,"blur":true}), false),
                json!({"op":"states","count":2}),
                requested(SET, 1),
                finished(1301),
                dump(1301, json!([[1,1],[0,23]])),
                cached(1301),
            ]
        }),
        json!({
            "users":[1000,1301],"seed":[[1301,5,SEEDED]],"record":[SET],
            "replies":{ (PART): [accepted()], (UPLOAD): ["WALLPAPER_FILE_INVALID"] },
            "actions":[prepare, add(1301, json!({"local":41}), false), json!({"op":"states","count":2}), finished(1301), sleep(100), dump(1301, json!([[1,1]]))]
        }),
        json!({
            "users":[1000,1301],"seed":[[1301,5,SEEDED]],"record":[UPLOAD],
            "replies":{ (PART): ["FILE_PART_INVALID"] },
            "actions":[prepare, add(1301, json!({"local":41}), false), json!({"op":"states","count":2}), finished(1301), sleep(100), dump(1301, json!([[1,1]]))]
        }),
        json!({
            "users":[1000,1301],"seed":[[1301,5,SEEDED]],
            "replies":{ (PART): [accepted()], (UPLOAD): [file_wallpaper()], (SET): ["FLOOD_WAIT_1"] },
            "actions":[prepare, add(1301, json!({"local":41}), false), requested(SET, 1), finished(1301), sleep(100), dump(1301, json!([[1,1]]))]
        }),
        json!({
            "users":[1000,1301],"seed":[[1301,5,SEEDED]],
            "replies":{ (PART): [accepted()], (UPLOAD): [file_wallpaper()], (SET): ["CHAT_INVALID"] },
            "actions":[prepare, add(1301, json!({"local":41}), false), requested(SET, 1), finished(1301), sleep(100), dump(1301, json!([[1,1]]))]
        }),
    ]);
    assert_eq!(
        results[0]["trace"],
        json!([[null, cloud(false, file.clone())], file])
    );
    assert_eq!(
        results[0]["requests"][SET],
        json!([set_wallpaper(
            5,
            1301,
            &[
                [words(&[0x72091c80]), string("uploaded")].concat(),
                settings(2, &[])
            ]
        )])
    );
    let upload: Vec<u8> =
        serde_json::from_value(results[0]["requests"][UPLOAD][0].clone()).unwrap();
    assert_eq!(upload[..12], words(&[0xe39a8f03, 1, 0xf52ff27f]));
    assert_eq!(
        upload[20..],
        [
            words(&[1]),
            string("file.jpg"),
            string(""),
            string("image/jpeg"),
            settings(2, &[]),
        ]
        .concat()
    );
    let states = results[0]["states"].as_array().unwrap();
    assert_eq!(states[0], json!([]));
    assert_eq!(states[1], json!([item(1301, &image, false, 1, 0)]));
    assert_eq!(states.last().unwrap(), &json!([]));
    assert_eq!(results[0]["events"], json!([1]));
    assert_eq!(results[1]["trace"], json!([[null]]));
    assert_eq!(results[1]["requests"][SET], json!([]));
    assert_eq!(results[2]["trace"], json!([[null]]));
    assert_eq!(results[2]["requests"][UPLOAD], json!([]));
    assert_eq!(results[3]["trace"], json!([[null]]));
    assert_eq!(results[4]["trace"], json!([[null]]));
}
