use serde_json::{json, Value};

type Bytes = Vec<u8>;

const PART: &str = "upload.saveFilePart";
const UPLOAD: &str = "messages.uploadMedia";
const CREATE: &str = "stickers.createStickerSet";
const ADD: &str = "stickers.addStickerToSet";
const GET: &str = "messages.getStickerSet";
const MOVE: &str = "stickers.changeStickerPosition";
const REMOVE: &str = "stickers.removeStickerFromSet";
const REPLACE: &str = "stickers.replaceSticker";
const MINE: &str = "messages.getMyStickers";

const MAIN: [u8; 3] = [1, 2, 3];
const THUMB: [u8; 5] = [0xab, 0xcd, 0xef, 0x12, 0x34];

fn words(values: &[u32]) -> Bytes {
    values.iter().flat_map(|x| x.to_le_bytes()).collect()
}

fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}

fn blob(value: &[u8]) -> Bytes {
    let mut out = vec![value.len() as u8];
    out.extend_from_slice(value);
    while out.len() % 4 != 0 {
        out.push(0);
    }
    out
}

fn text(value: &str) -> Bytes {
    blob(value.as_bytes())
}

fn vector(items: &[Bytes]) -> Bytes {
    [words(&[0x1cb5c415, items.len() as u32]), items.concat()].concat()
}

fn yes() -> Bytes {
    words(&[0x997275b5])
}

fn unchanged() -> Bytes {
    words(&[0xd3f924eb])
}

fn document(id: i64, reference: &[u8]) -> Bytes {
    [
        words(&[0x8fd4c4d8, 0]),
        long(id),
        long(id + 500),
        blob(reference),
        words(&[7200]),
        text("image/webp"),
        long(3),
        words(&[2]),
        vector(&[[words(&[0x15590068]), text("fixture.webp")].concat()]),
    ]
    .concat()
}

fn info(id: i64, title: &str, flags: u32, count: u32) -> Bytes {
    [
        words(&[0x2dd14edc, flags]),
        long(id),
        long(id + 500),
        text(title),
        text("Fixture"),
        words(&[count, 19]),
    ]
    .concat()
}

fn set(flags: u32, documents: &[Bytes], packs: &[Bytes], keywords: &[Bytes]) -> Bytes {
    [
        words(&[0x6e153f16]),
        info(51, "Set", flags, documents.len() as u32),
        vector(packs),
        vector(keywords),
        vector(documents),
    ]
    .concat()
}

fn simple_set() -> Bytes {
    set(0, &[document(101, &MAIN)], &[], &[])
}

fn uploaded_media() -> Bytes {
    [words(&[0x52d8ccd9, 1]), document(101, &MAIN)].concat()
}

fn input_document(id: i64, reference: &[u8]) -> Bytes {
    [
        words(&[0x1abfb575]),
        long(id),
        long(id + 500),
        blob(reference),
    ]
    .concat()
}

fn item(id: i64, reference: &[u8], keywords: &str) -> Bytes {
    let mut out = [
        words(&[0x32da9e9c, if keywords.is_empty() { 0 } else { 2 }]),
        input_document(id, reference),
        text("A"),
    ]
    .concat();
    if !keywords.is_empty() {
        out.extend(text(keywords));
    }
    out
}

fn pack(id: i64, hash: i64) -> Bytes {
    [words(&[0x9de7a269]), long(id), long(hash)].concat()
}

fn get_set(id: i64) -> Bytes {
    [words(&[0xc8a0ec74]), pack(id, id + 500), words(&[0])].concat()
}

fn add_request(item: Bytes) -> Bytes {
    [words(&[0x8653febe]), pack(51, 551), item].concat()
}

fn move_request(reference: &[u8], position: u32) -> Bytes {
    [
        words(&[0xffb6d4ca]),
        input_document(101, reference),
        words(&[position]),
    ]
    .concat()
}

fn remove_request(reference: &[u8]) -> Bytes {
    [words(&[0xf7760f51]), input_document(101, reference)].concat()
}

fn run(inputs: &[Value]) -> Vec<Value> {
    super::require_linked_backend();
    crate::common::batch("linked-enginemore_import", inputs)
}

fn done() -> Value {
    json!([[], "done"])
}

fn failed() -> Value {
    json!([[], "error generic"])
}

fn added() -> Value {
    json!([[true], "done"])
}

fn payloads(value: &Value) -> Vec<Bytes> {
    serde_json::from_value(value.clone()).unwrap()
}

#[test]
fn a_local_sticker_is_uploaded_before_it_is_added_and_a_refused_thumbnail_is_dropped() {
    let reply = simple_set();
    let media = uploaded_media();
    let out = run(&[json!({
        "files": {"10": MAIN, "11": THUMB},
        "parts": {"accept": yes(), "refuse": THUMB},
        "replies": {UPLOAD: [media], ADD: [reply]},
        "actions": [{"do": "add", "sticker": {"local": 10, "thumbnail": 11}}],
        "methods": [PART, UPLOAD, ADD]
    })]);
    assert_eq!(out[0]["trace"], json!([added()]));
    let parts = payloads(&out[0]["requests"][PART]);
    assert_eq!(parts.len(), 2);
    let main = parts
        .iter()
        .find(|part| part[16..] == blob(&MAIN)[..])
        .unwrap();
    let expected = [
        words(&[0x14967978, 0, 0xdde8a54c]),
        long(1000),
        long(2000),
        words(&[0x037c9330, 0, 0xf52ff27f]),
        main[4..12].to_vec(),
        words(&[1]),
        text("file.jpg"),
        text(""),
        text("image/webp"),
        vector(&[
            [words(&[0x6319d612, 0]), text("A"), words(&[0xffb62b95])].concat(),
            words(&[0x6c37c15c, 512, 512]),
        ]),
    ]
    .concat();
    assert_eq!(out[0]["requests"][UPLOAD], json!([expected]));
    let add = add_request(item(101, &MAIN, ""));
    assert_eq!(out[0]["requests"][ADD], json!([add]));
}

#[test]
fn the_document_is_not_registered_while_its_thumbnail_is_still_uploading() {
    let out = run(&[json!({
        "files": {"12": MAIN},
        "large": {"13": 262144},
        "parts": {"accept": yes(), "stallLaterParts": true},
        "actions": [
            {"do": "upload", "local": 12, "thumbnail": 13},
            {"do": "addUnfinished", "sticker": {"local": 13}}
        ],
        "methods": [UPLOAD, ADD]
    })]);
    assert_eq!(out[0]["trace"], json!(["pending", "pending"]));
    assert_eq!(out[0]["requests"], json!({UPLOAD: [], ADD: []}));
}

#[test]
fn set_creation_reports_progress_failures_and_needs_an_addressable_account() {
    let created = simple_set();
    let cloud = json!({"cloud": 101, "keywords": "k"});
    let out = run(&[
        json!({
            "files": {"10": MAIN},
            "parts": {"accept": yes(), "refuse": MAIN},
            "replies": {CREATE: [created]},
            "actions": [
                {"do": "create", "stickers": [{"local": 10}]},
                {"do": "create", "stickers": [cloud], "software": ""}
            ],
            "methods": [CREATE]
        }),
        json!({
            "large": {"10": 262144},
            "parts": {"accept": yes(), "stallLaterParts": true},
            "actions": [{"do": "create", "stickers": [cloud, {"local": 10}], "stalled": true}],
            "methods": [CREATE]
        }),
        json!({
            "own": "unaddressable",
            "actions": [{"do": "create", "stickers": [cloud]}],
            "methods": [CREATE]
        }),
    ]);
    assert_eq!(
        out[0]["trace"],
        json!([failed(), [[["complete", 0, 51, [[101, []]]]], "done"]])
    );
    let request = [
        words(&[0x9021ab67, 0, 0xf21158c6]),
        long(1000),
        long(2000),
        text("T"),
        text("s"),
        vector(&[item(101, &MAIN, "k")]),
    ]
    .concat();
    assert_eq!(out[0]["requests"][CREATE], json!([request]));
    assert_eq!(
        out[1]["trace"],
        json!([[[["progress", 0.53125, 1, 2]], "pending"]])
    );
    assert_eq!(out[1]["requests"][CREATE], json!([]));
    assert_eq!(out[2]["trace"], json!([failed()]));
    assert_eq!(out[2]["requests"][CREATE], json!([]));
}

#[test]
fn moving_and_removing_a_sticker_renew_an_expired_file_reference_from_its_pack() {
    let renewed = set(0, &[document(101, &[9])], &[], &[]);
    let lacking = set(0, &[document(999, &MAIN)], &[], &[]);
    let reply = simple_set();
    let packed = |pack: i64| json!({"id": 101, "pack": pack});
    let plain = json!({"id": 101});
    let out = run(&[json!({
        "replies": {
            MOVE: ["FILE_REFERENCE_EXPIRED", reply, "FILE_REFERENCE_EXPIRED", "STICKER_INVALID", unchanged()],
            REMOVE: ["STICKER_INVALID", unchanged(), reply],
            GET: [renewed, lacking]
        },
        "actions": [
            {"do": "reorder", "sticker": packed(61), "position": 2},
            {"do": "reorder", "sticker": packed(62), "position": 3},
            {"do": "reorder", "sticker": {"id": 101, "local": true}, "position": 4},
            {"do": "reorder", "sticker": plain, "position": 5},
            {"do": "reorder", "sticker": plain, "position": 6},
            {"do": "remove", "sticker": plain},
            {"do": "remove", "sticker": plain},
            {"do": "cached", "namespace": 0},
            {"do": "remove", "sticker": plain},
            {"do": "cached", "namespace": 0}
        ],
        "methods": [MOVE, REMOVE, GET]
    })]);
    assert_eq!(
        out[0]["trace"],
        json!([
            "done",
            "error generic",
            "error generic",
            "error generic",
            "done",
            "error generic",
            "done",
            [0, [[999, []]]],
            "done",
            [0, [[101, []]]]
        ])
    );
    let moves = [
        move_request(&MAIN, 2),
        move_request(&[9], 2),
        move_request(&MAIN, 3),
        move_request(&MAIN, 5),
        move_request(&MAIN, 6),
    ];
    let removals = [
        remove_request(&MAIN),
        remove_request(&MAIN),
        remove_request(&MAIN),
    ];
    let fetches = [get_set(61), get_set(62)];
    assert_eq!(
        out[0]["requests"],
        json!({MOVE: moves, REMOVE: removals, GET: fetches})
    );
}

#[test]
fn additions_swallow_unchanged_sets_and_report_refusals_as_one_error() {
    let packed = |pack: i64| json!({"packed": {"id": 101, "pack": pack}});
    let lacking = set(0, &[document(999, &MAIN)], &[], &[]);
    let refused = run(&[json!({
        "files": {"10": MAIN},
        "parts": {"accept": yes(), "refuse": MAIN},
        "replies": {ADD: ["FILE_REFERENCE_EXPIRED"], GET: [lacking.clone()]},
        "actions": [
            {"do": "add", "sticker": {"local": 10}},
            {"do": "add", "sticker": packed(66)},
            {"do": "replace", "previous": {"id": 101}, "sticker": {"local": 10}}
        ],
        "methods": [ADD, REPLACE]
    })]);
    assert_eq!(refused[0]["trace"], json!([failed(), failed(), failed()]));
    let expired = add_request(item(101, &MAIN, ""));
    assert_eq!(refused[0]["requests"], json!({ADD: [expired], REPLACE: []}));
    let out = run(&[json!({
        "replies": {
            ADD: ["STICKERPACK_STICKERS_TOO_MUCH", unchanged()],
            MOVE: ["FILE_REFERENCE_EXPIRED", "FILE_REFERENCE_EXPIRED"],
            GET: [lacking, "STICKERSET_INVALID"]
        },
        "actions": [
            {"do": "add", "sticker": packed(63)},
            {"do": "add", "sticker": {"cloud": 101}},
            {"do": "reorder", "sticker": {"id": 101, "pack": 64}, "position": 1},
            {"do": "reorderUnanswered", "sticker": {"id": 101, "pack": 65}}
        ],
        "methods": [ADD, GET]
    })]);
    assert_eq!(
        out[0]["trace"],
        json!([failed(), done(), "error generic", "pending"])
    );
    let add = add_request(item(101, &MAIN, ""));
    assert_eq!(out[0]["requests"][ADD], json!([add, add]));
    assert_eq!(out[0]["requests"][GET], json!([get_set(64), get_set(65)]));
}

#[test]
fn replacement_uploads_a_local_sticker_and_needs_a_cloud_original() {
    let reply = simple_set();
    let media = uploaded_media();
    let original = json!({"id": 101});
    let out = run(&[json!({
        "files": {"10": MAIN},
        "parts": {"accept": yes()},
        "replies": {UPLOAD: [media], REPLACE: [reply, unchanged()]},
        "actions": [
            {"do": "replace", "previous": original, "sticker": {"local": 10, "keywords": "k"}},
            {"do": "replace", "previous": original, "sticker": {"cloud": 102}},
            {"do": "replace", "previous": {"id": 101, "local": true}, "sticker": {"cloud": 102}}
        ],
        "methods": [REPLACE]
    })]);
    assert_eq!(out[0]["trace"], json!([added(), done(), failed()]));
    let replace = |new: Bytes| [words(&[0x4696459a]), input_document(101, &MAIN), new].concat();
    assert_eq!(
        out[0]["requests"][REPLACE],
        json!([
            replace(item(101, &MAIN, "k")),
            replace(item(102, &MAIN, ""))
        ])
    );
}

#[test]
fn server_set_flags_choose_the_collection_and_keywords_index_documents_without_emoji() {
    let covered = [
        words(&[0x6410a5d2]),
        info(52, "Emoji", 128, 1),
        document(202, &MAIN),
    ]
    .concat();
    let full = |id: i64, title: &str, flags: u32| {
        [
            words(&[0x40d13c0e]),
            info(id, title, flags, 1),
            vector(&[]),
            vector(&[]),
            vector(&[document(id + 150, &MAIN)]),
        ]
        .concat()
    };
    let mine = [
        words(&[0xfaff629d, 3]),
        vector(&[covered, full(53, "Masks", 8), full(54, "Plain", 0)]),
    ]
    .concat();
    let masks = set(
        8,
        &[document(101, &MAIN), document(102, &MAIN)],
        &[[words(&[0x12b299d4]), text("A"), vector(&[long(101)])].concat()],
        &[[words(&[0xfcfeb29c]), long(102), vector(&[text("key")])].concat()],
    );
    let out = run(&[json!({
        "replies": {MINE: [mine], ADD: [masks]},
        "actions": [
            {"do": "mine"},
            {"do": "add", "sticker": {"cloud": 101}},
            {"do": "cached", "namespace": 1}
        ]
    })]);
    assert_eq!(
        out[0]["trace"],
        json!([
            [
                [8, 52, "Emoji", 202],
                [1, 53, "Masks", 203],
                [0, 54, "Plain", 204]
            ],
            added(),
            [1, [[101, ["A"]], [102, ["key"]]]]
        ])
    );
}
