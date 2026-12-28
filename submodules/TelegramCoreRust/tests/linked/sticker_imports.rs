use serde_json::{json, Value};

type Bytes = Vec<u8>;
const PART: &str = "upload.saveFilePart";
const UPLOAD: &str = "messages.uploadMedia";
const CREATE: &str = "stickers.createStickerSet";
const ADD: &str = "stickers.addStickerToSet";
const GET: &str = "messages.getStickerSet";
const WEBP: &str = "image/webp";
const TGS: &str = "application/x-tgsticker";
const VIDEO: &str = "video/webm";
const DATA: &[u8] = &[1, 2, 3];
const THUMB: &[u8] = &[7, 8];
const YES: u32 = 0x997275b5;
const UNCHANGED: u32 = 0xd3f924eb;

fn input(replies: Value, actions: Value) -> Value {
    json!({"id":51,"hash":551,"namespace":0,"replies":replies,"actions":actions})
}

fn run(inputs: &[Value]) -> Vec<Value> {
    super::require_linked_backend();
    let results = crate::common::batch("linked-sticker_imports", &inputs);
    assert_eq!(results.len(), inputs.len());
    results
}

fn check(cases: impl IntoIterator<Item = (Value, Value, Value)>) {
    let (inputs, wants): (Vec<_>, Vec<_>) = cases
        .into_iter()
        .map(|(input, trace, rpc)| (input, json!({"trace":trace,"rpc":rpc})))
        .unzip();
    for ((actual, want), input) in run(&inputs).into_iter().zip(wants).zip(inputs) {
        assert_eq!(actual, want, "{}", input["actions"]);
    }
}

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn long(n: i64) -> Bytes {
    n.to_le_bytes().to_vec()
}
fn bytes(data: &[u8]) -> Bytes {
    assert!(data.len() < 254);
    let mut out = vec![data.len() as u8];
    out.extend_from_slice(data);
    out.resize(out.len().next_multiple_of(4), 0);
    out
}
fn text(s: &str) -> Bytes {
    bytes(s.as_bytes())
}
fn vector(rows: Vec<Bytes>) -> Bytes {
    [words(&[0x1cb5c415, rows.len() as u32]), rows.concat()].concat()
}
fn pack() -> Bytes {
    [words(&[0x9de7a269]), long(51), long(551)].concat()
}
fn document(id: i64, reference: &[u8], mime: &str, preview: bool) -> Bytes {
    let mut data = [
        words(&[0x8fd4c4d8, preview as u32]),
        long(id),
        long(id + 500),
        bytes(reference),
        words(&[7200]),
        text(mime),
        long(3),
    ]
    .concat();
    if preview {
        data.extend(vector(vec![[
            words(&[0x75c78e60]),
            text("m"),
            words(&[320, 320, 2]),
        ]
        .concat()]));
    }
    data.extend(words(&[2]));
    data.extend(vector(vec![
        [words(&[0x15590068]), text("fixture.webp")].concat()
    ]));
    data
}
fn doc(id: i64) -> Bytes {
    document(id, DATA, WEBP, false)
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
fn set(title: &str, flags: u32, docs: Vec<Bytes>, tags: Vec<Bytes>, keywords: Vec<Bytes>) -> Bytes {
    [
        words(&[0x6e153f16]),
        info(51, title, flags, docs.len() as u32),
        vector(tags),
        vector(keywords),
        vector(docs),
    ]
    .concat()
}
fn updated(ids: &[i64]) -> Bytes {
    set(
        "Fixture Pack",
        0,
        ids.iter().copied().map(doc).collect(),
        vec![],
        vec![],
    )
}
fn input_doc(id: i64, reference: &[u8]) -> Bytes {
    [
        words(&[0x1abfb575]),
        long(id),
        long(id + 500),
        bytes(reference),
    ]
    .concat()
}
fn item(id: i64, reference: &[u8], emoji: &str, keywords: &str) -> Bytes {
    let mut result = [
        words(&[0x32da9e9c, if keywords.is_empty() { 0 } else { 2 }]),
        input_doc(id, reference),
        text(emoji),
    ]
    .concat();
    if !keywords.is_empty() {
        result.extend(text(keywords));
    }
    result
}
fn cloud(id: i64, reference: &[u8]) -> Value {
    json!({"id":id,"hash":id+500,"dc":2,"size":3,"ref":reference,"mime":WEBP,"name":"fixture.webp"})
}
fn sticker(file: Value, emojis: &[&str], keywords: &str) -> Value {
    json!({"cloud":file,"mime":WEBP,"width":128,"height":256,"emojis":emojis,"keywords":keywords})
}
fn seed() -> Value {
    let mut file = cloud(101, DATA);
    file["index"] = json!(0);
    json!(["seed", "Installed", "Fixture", 19, 1, [file]])
}

#[test]
fn imported_local_items_keep_image_size_thumbnail_source_and_video_duration() {
    check([
        (WEBP,"sticker.webp",false,json!(null),json!([])),
        (TGS,"sticker.tgs",true,json!(null),json!([])),
        (VIDEO,"sticker.webm",true,json!(null),json!([3])),
        (VIDEO,"sticker.webm",true,json!(2.5),json!([2.5])),
    ].map(|(mime,name,animated,duration,durations)| {
        let spec=json!({"local":10,"thumb":11,"mime":mime,"width":128,"height":256,"duration":duration,"emojis":["A"],"keywords":"word"});
        (input(json!({}),json!([["metadata",spec]])),json!([[0,0,[],name,mime,animated,[[128,256]],durations,[[320,320,11]]]]),json!({}))
    }));
}

#[test]
fn cloud_emoji_creation_serializes_thumbnail_software_keywords_and_nil_reference_without_upload() {
    let a = sticker(cloud(101, DATA), &["A", "B"], "first");
    let mut b = cloud(102, DATA);
    b["ref"] = Value::Null;
    let spec = json!({"title":"Emoji Pack","short":"fixture","content":"video","colored":true,"software":"Importer",
        "items":[a,sticker(b,&["C"],"")],"thumbnail":sticker(cloud(103,THUMB),&[],"")});
    let tags = vec![
        [
            words(&[0x12b299d4]),
            text("A"),
            vector(vec![long(101), long(102)]),
        ]
        .concat(),
        [words(&[0x12b299d4]), text("B"), vector(vec![long(101)])].concat(),
    ];
    let keys = vec![
        [
            words(&[0xfcfeb29c]),
            long(101),
            vector(vec![text("one"), text("two")]),
        ]
        .concat(),
        [words(&[0xfcfeb29c]), long(102), vector(vec![text("three")])].concat(),
    ];
    let docs = vec![
        doc(102),
        [words(&[0x36f8c871]), long(777)].concat(),
        doc(101),
        doc(104),
    ];
    let reply = set("Emoji Pack", 0x280, docs, tags, keys);
    let request = [
        words(&[0x9021ab67, 0x7c, 0xf21158c6]),
        long(1000),
        long(2000),
        text("Emoji Pack"),
        text("fixture"),
        input_doc(103, THUMB),
        vector(vec![
            item(101, DATA, "AB", "first"),
            item(102, &[], "C", ""),
        ]),
        text("Importer"),
    ]
    .concat();
    let complete = json!([
        "complete",
        8,
        51,
        "Emoji Pack",
        "Fixture",
        [
            [0, 102, ["A", "three"]],
            [1, 101, ["A", "B", "one", "two"]],
            [2, 104, []]
        ]
    ]);
    check(
        [
            (json!(reply), json!([complete])),
            (json!(words(&[UNCHANGED])), json!([])),
            (json!("STICKERSET_INVALID"), json!("generic")),
        ]
        .map(|(reply, outcome)| {
            (
                input(
                    json!({(CREATE):[reply],(PART):[],(UPLOAD):[]}),
                    json!([["users", [1000]], ["create", spec]]),
                ),
                json!([outcome]),
                json!({(CREATE):[request],(PART):[],(UPLOAD):[]}),
            )
        }),
    );
}

#[test]
fn rename_and_delete_update_installed_metadata_and_both_cache_keys_only_after_success() {
    let rename = "stickers.renameStickerSet";
    let delete = "stickers.deleteStickerSet";
    let replies = json!({(rename):[set("Renamed",0,vec![doc(101)],vec![],vec![]),words(&[UNCHANGED]),"STICKERSET_INVALID"],
        (delete):["STICKERSET_INVALID",words(&[YES])]});
    let actions = json!([
        seed(),
        ["renameResult", "Renamed"],
        ["installed"],
        ["cache", null],
        ["cache", "fixture"],
        ["rename", "Same"],
        ["rename", "Bad"],
        ["delete"],
        ["cache", null],
        ["installed"],
        ["delete"],
        ["cache", null],
        ["cache", "fixture"],
        ["installed"]
    ]);
    let row = json!(["Renamed", [101]]);
    let requests = ["Renamed", "Same", "Bad"]
        .map(|title| [words(&[0x124b1c00]), pack(), text(title)].concat());
    let remove = [words(&[0x87704394]), pack()].concat();
    check([(
        input(replies, actions),
        json!([
            [true],
            row,
            row,
            row,
            true,
            false,
            false,
            row,
            row,
            true,
            null,
            null,
            [null, []]
        ]),
        json!({(rename):requests,(delete):[remove,remove]}),
    )]);
}

#[test]
fn add_replace_reorder_and_remove_preserve_server_order_across_errors_and_unchanged_replies() {
    let replace = "stickers.replaceSticker";
    let reorder = "stickers.changeStickerPosition";
    let remove = "stickers.removeStickerFromSet";
    let new = sticker(cloud(102, THUMB), &["B"], "added");
    let replacement = sticker(cloud(103, DATA), &["C"], "");
    let old = cloud(101, DATA);
    let changed = cloud(103, DATA);
    let replies = json!({(ADD):[updated(&[101,102])],(replace):[updated(&[103,102]),"STICKER_INVALID"],
        (reorder):[updated(&[102,103]),words(&[UNCHANGED])],(remove):[updated(&[102])],(UPLOAD):[]});
    let actions = json!([
        seed(),
        ["add", new],
        ["installed"],
        ["replaceResult", old, replacement],
        ["installed"],
        ["replace", old, replacement],
        ["installed"],
        ["reorder", changed, 1],
        ["installed"],
        ["reorder", changed, 1],
        ["installed"],
        ["remove", changed],
        ["installed"],
        ["cache", "fixture"],
        ["cache", null]
    ]);
    let installed = |ids: &[i64]| json!(["Installed", ids]);
    let cached = json!(["Fixture Pack", [102]]);
    let trace = json!([
        [true],
        installed(&[101, 102]),
        [true],
        installed(&[103, 102]),
        false,
        installed(&[103, 102]),
        true,
        installed(&[102, 103]),
        true,
        installed(&[102, 103]),
        true,
        installed(&[102]),
        cached,
        cached
    ]);
    let add = [words(&[0x8653febe]), pack(), item(102, THUMB, "B", "added")].concat();
    let swap = [
        words(&[0x4696459a]),
        input_doc(101, DATA),
        item(103, DATA, "C", ""),
    ]
    .concat();
    let position = [words(&[0xffb6d4ca]), input_doc(103, DATA), words(&[1])].concat();
    let drop = [words(&[0xf7760f51]), input_doc(103, DATA)].concat();
    check([(
        input(replies, actions),
        trace,
        json!({(ADD):[add],(replace):[swap,swap],(reorder):[position,position],(remove):[drop],(UPLOAD):[]}),
    )]);
}

#[test]
fn expired_file_reference_refetches_the_pack_and_retries_with_renewed_bytes() {
    let spec = json!({"packFile":cloud(101,DATA),"emojis":["A"],"width":128,"height":256,"mime":WEBP,"keywords":"renew"});
    let reply = set(
        "Fixture Pack",
        0,
        vec![document(101, THUMB, WEBP, false)],
        vec![],
        vec![],
    );
    let add = |reference: &[u8]| {
        [
            words(&[0x8653febe]),
            pack(),
            item(101, reference, "A", "renew"),
        ]
        .concat()
    };
    let get = [words(&[0xc8a0ec74]), pack(), words(&[0])].concat();
    let cached = json!(["Fixture Pack", [101]]);
    check([(
        input(
            json!({(ADD):["FILE_REFERENCE_EXPIRED",reply],(GET):[reply]}),
            json!([
                ["add", spec],
                ["cache", null],
                ["cache", "fixture"],
                ["installed"]
            ]),
        ),
        json!([[true], cached, cached, [null, []]]),
        json!({(ADD):[add(DATA),add(THUMB)],(GET):[get]}),
    )]);
}

#[test]
fn my_sets_route_masks_and_emoji_keep_empty_documents_and_skip_unsupported_covers() {
    let method = "messages.getMyStickers";
    let covers = vector(vec![
        [words(&[0x6410a5d2]), info(52, "Masks", 8, 1), doc(202)].concat(),
        [
            words(&[0x40d13c0e]),
            info(53, "Emoji", 128, 1),
            vector(vec![]),
            vector(vec![]),
            vector(vec![doc(203)]),
        ]
        .concat(),
        [
            words(&[0x6410a5d2]),
            info(54, "Empty", 0, 1),
            words(&[0x36f8c871]),
            long(204),
        ]
        .concat(),
        [words(&[0x77b15d1c]), info(55, "Ignored", 0, 1)].concat(),
    ]);
    let reply = [words(&[0xfaff629d, 4]), covers].concat();
    let request = words(&[0xd0b5e1fc, 0, 0, 100]);
    check([(
        input(
            json!({(method):[reply,"INTERNAL"]}),
            json!([["mine"], ["mine"]]),
        ),
        json!([
            [
                [1, 52, "Masks", 202],
                [8, 53, "Emoji", 203],
                [0, 54, "Empty", null]
            ],
            []
        ]),
        json!({(method):[request,request]}),
    )]);
}

#[test]
fn short_name_suggestions_and_local_validation_precede_availability_responses() {
    let suggest = "stickers.suggestShortName";
    let validate = "stickers.checkShortName";
    let suggestion = [words(&[0x85fea03f]), text("fixture_pack")].concat();
    let replies = json!({(suggest):[suggestion,"TITLE_INVALID"],(validate):[words(&[YES]),words(&[0xbc799737]),"SHORT_NAME_OCCUPIED","SHORT_NAME_INVALID"]});
    let actions = json!([
        ["suggest", "Fixture Pack"],
        ["suggest", "bad"],
        ["validate", "_bad"],
        ["requests", validate],
        ["validate", "fresh"],
        ["validate", "taken"],
        ["validate", "occupied"],
        ["validate", "invalid"]
    ]);
    let availability = |value: &str| json!(["checking", ["availability", value]]);
    let trace = json!([
        "fixture_pack",
        null,
        [["invalidFormat", "startsWithUnderscore"]],
        [],
        availability("available"),
        availability("taken"),
        availability("taken"),
        availability("invalid")
    ]);
    let suggestions = ["Fixture Pack", "bad"].map(|s| [words(&[0x4dafc503]), text(s)].concat());
    let checks =
        ["fresh", "taken", "occupied", "invalid"].map(|s| [words(&[0x284b3639]), text(s)].concat());
    check([(
        input(replies, actions),
        trace,
        json!({(suggest):suggestions,(validate):checks}),
    )]);
}

fn part_request(part: &[u8], data: &[u8]) -> Bytes {
    let file_id = part[4..12].to_vec();
    assert_eq!(
        part,
        [
            words(&[0xb304a621]),
            file_id.clone(),
            words(&[0]),
            bytes(data)
        ]
        .concat()
    );
    [
        words(&[0xf52ff27f]),
        file_id,
        words(&[1]),
        text("file.jpg"),
        text(""),
    ]
    .concat()
}

fn upload_request(
    peer: i64,
    file: Bytes,
    thumb: Option<Bytes>,
    alt: &str,
    mime: &str,
    duration: Option<f64>,
) -> Bytes {
    let mut payload = [
        words(&[0x14967978, 0, 0xdde8a54c]),
        long(peer),
        long(peer + 1000),
        words(&[0x037c9330, if thumb.is_some() { 4 } else { 0 }]),
        file,
    ]
    .concat();
    if let Some(t) = thumb {
        payload.extend(t);
    }
    let mut attributes = vec![[words(&[0x6319d612, 0]), text(alt), words(&[0xffb62b95])].concat()];
    if let Some(d) = duration {
        attributes.push(
            [
                words(&[0x34b22519, 0]),
                d.to_le_bytes().to_vec(),
                words(&[128, 256]),
            ]
            .concat(),
        );
    }
    attributes.push(words(&[0x6c37c15c, 128, 256]));
    payload.extend(text(mime));
    payload.extend(vector(attributes));
    payload
}

#[test]
fn animated_creation_links_the_uploaded_file_reports_progress_and_omits_empty_software() {
    let upload = [words(&[0x52d8ccd9, 1]), doc(105)].concat();
    let reply = set("Animated", 0, vec![doc(105)], vec![], vec![]);
    let spec = json!({"title":"Animated","short":"fixture","content":"animation","software":"",
        "items":[{"local":14,"mime":TGS,"width":128,"height":256,"emojis":["A"],"keywords":""}]});
    let inputs = [input(
        json!({(PART):[words(&[YES])],(UPLOAD):[upload],(CREATE):[reply]}),
        json!([["users", [1000]], ["store", 14, DATA], ["create", spec]]),
    )];
    let result = &run(&inputs)[0];
    let parts: Vec<Bytes> = serde_json::from_value(result["rpc"][PART].clone()).unwrap();
    assert_eq!(parts.len(), 1);
    let file = part_request(&parts[0], DATA);
    let media = upload_request(1000, file, None, "A", TGS, None);
    let create = [
        words(&[0x9021ab67, 2, 0xf21158c6]),
        long(1000),
        long(2000),
        text("Animated"),
        text("fixture"),
        vector(vec![item(105, DATA, "A", "")]),
    ]
    .concat();
    assert_eq!(
        result["rpc"],
        json!({(PART):parts,(UPLOAD):[media],(CREATE):[create]})
    );
    assert_eq!(
        result["trace"],
        json!([[
            ["progress", 1, 1, 1],
            ["complete", 0, 51, "Animated", "Fixture", [[0, 105, []]]]
        ]])
    );
}

#[test]
fn video_upload_correlates_concurrent_parts_and_copies_both_resources() {
    let reply = [words(&[0x52d8ccd9, 1]), document(201, DATA, VIDEO, true)].concat();
    let spec = json!({"peer":1301,"local":20,"thumb":21,"alt":"X","width":128,"height":256,"duration":2.5,"mime":VIDEO});
    let mut preview = cloud(201, DATA);
    preview["preview"] = json!("m");
    let inputs = [input(
        json!({(PART):[words(&[YES]),words(&[YES])],(UPLOAD):[reply]}),
        json!([
            ["store", 20, DATA],
            ["store", 21, THUMB],
            ["upload", spec],
            ["read", cloud(201, DATA)],
            ["read", preview]
        ]),
    )];
    let result = &run(&inputs)[0];
    let parts: Vec<Bytes> = serde_json::from_value(result["rpc"][PART].clone()).unwrap();
    assert_eq!(parts.len(), 2);
    let file = |data: &[u8]| {
        part_request(
            parts.iter().find(|p| p.ends_with(&bytes(data))).unwrap(),
            data,
        )
    };
    let main = file(DATA);
    let thumb = file(THUMB);
    assert_ne!(main, thumb);
    let media = upload_request(1301, main, Some(thumb), "X", VIDEO, Some(2.5));
    assert_eq!(result["rpc"], json!({(PART):parts,(UPLOAD):[media]}));
    let trace = result["trace"].as_array().unwrap();
    assert_eq!(trace[0][0], true);
    let (last, progress) = trace[0][1].as_array().unwrap().split_last().unwrap();
    assert_eq!(last, &json!(["complete", 201, VIDEO, DATA]));
    for event in progress {
        assert_eq!(event, &json!(["progress", 1]));
    }
    assert_eq!(&trace[1..], &[json!([true, DATA]), json!([true, THUMB])]);
}

#[test]
fn unsupported_peer_part_failure_empty_media_and_rpc_error_stop_at_the_correct_stage() {
    let regular = json!({"peer":1301,"local":22,"alt":"","width":128,"height":256,"mime":WEBP});
    let mut secret = regular.clone();
    secret["secret"] = json!({"id":20,"date":7200,"hash":99,"role":0,"state":0,"timeout":null});
    let actions = json!([
        ["store", 22, DATA],
        ["upload", secret],
        ["requests", PART],
        ["requests", UPLOAD],
        ["upload", regular],
        ["upload", regular],
        ["upload", regular]
    ]);
    let inputs = [input(
        json!({(PART):["FILE_PART_INVALID",words(&[YES]),words(&[YES])],(UPLOAD):[words(&[0x3ded6320]),"MEDIA_INVALID"]}),
        actions,
    )];
    let result = &run(&inputs)[0];
    let parts: Vec<Bytes> = serde_json::from_value(result["rpc"][PART].clone()).unwrap();
    assert_eq!(parts.len(), 3);
    let files: Vec<_> = parts.iter().map(|p| part_request(p, DATA)).collect();
    let requests: Vec<_> = files
        .into_iter()
        .skip(1)
        .map(|file| upload_request(1301, file, None, "", WEBP, None))
        .collect();
    assert_eq!(result["rpc"], json!({(PART):parts,(UPLOAD):requests}));
    assert_eq!(
        result["trace"],
        json!([
            [false, []],
            [],
            [],
            [false, []],
            [false, [["progress", 1]]],
            [false, [["progress", 1]]]
        ])
    );
}
