use serde_json::{json, Value};

fn run(steps: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    let inputs = [json!({ "steps": steps })];
    let mut outputs = crate::common::batch("linked-resources_cache_usage", &inputs);
    outputs.remove(0).as_array().unwrap().clone()
}

fn users(ids: Value) -> Value {
    json!({"op":"users","ids":ids})
}
fn install(messages: Value, visible: Value, hidden: Value) -> Value {
    json!({"op":"install","messages":messages,"visible":visible,"hidden":hidden})
}
fn message(peer: i64, id: i64, media: Value) -> Value {
    json!({"peer":peer,"id":id,"media":media})
}
fn expiring(peer: i64, id: i64) -> Value {
    json!({"peer":peer,"id":id,"expiring":true})
}
fn index(items: Vec<Value>) -> Value {
    json!({"op":"index","items":items})
}
fn item(resource: Value, peer: i64, message: i64, content: u8, size: i64) -> Value {
    json!([resource, peer, message, content, size])
}
fn write(resources: Vec<Value>) -> Value {
    json!({"op":"write","resources":resources})
}
fn files(rows: Value) -> Value {
    json!({"op":"files","files":rows})
}
fn present(resources: Vec<i64>) -> Value {
    json!({"op":"present","resources":resources})
}
fn op(name: &str) -> Value {
    json!({ "op": name })
}
fn resource(number: i64) -> String {
    format!("telegram-local-file-{number}")
}
fn entry(number: i64, references: Value) -> Value {
    json!([resource(number), references])
}
fn clear(peer: Value, categories: Value, include: Value, exclude: Value) -> Value {
    json!({"op":"clear","peer":peer,"categories":categories,"include":include,"exclude":exclude})
}

#[test]
fn usage_maps_content_types_and_lists_only_peers_in_the_chat_list() {
    let types = [0u8, 1, 2, 3, 4, 5, 6, 7, 8, 9, 200];
    let mut rows: Vec<Value> = types
        .iter()
        .enumerate()
        .map(|(offset, content)| {
            item(
                json!(format!("aggregate-{offset}")),
                11,
                offset as i64 + 1,
                *content,
                offset as i64 + 11,
            )
        })
        .collect();
    rows.extend([
        item(json!("unlisted-file"), 12, 1, 4, 22),
        item(json!("unknown-peer-file"), 404, 1, 4, 23),
        item(json!("anonymous-file"), 0, 0, 0, 24),
        item(json!("zero-size-file"), 13, 1, 4, 0),
    ]);
    let output = run(vec![
        users(json!([11, 12, 13])),
        op("usageStats"),
        json!({"op":"index","cache":true,"items":[item(json!("generated"), 0, 0, 0, 10)]}),
        op("usageStats"),
        install(
            json!([
                message(11, 1, json!([])),
                message(12, 1, json!([])),
                message(13, 1, json!([]))
            ]),
            json!([11, 13]),
            json!([12]),
        ),
        index(rows),
        op("usageStats"),
        op("totals"),
        index(vec![item(json!("removed-later"), 13, 2, 4, 5)]),
        clear(json!(13), json!(["files"]), json!([]), json!([])),
        op("usageStats"),
    ]);
    let space = json!([true, true, true]);
    assert_eq!(output[0], json!({"total":{},"peers":[],"space":space}));
    assert_eq!(
        output[1],
        json!({"total":{"misc":{"size":10,"messages":[]}},"peers":[],"space":space})
    );
    let category = |size: i64, messages: Value| json!({"size":size,"messages":messages});
    assert_eq!(
        output[2],
        json!({
            "total": {
                "photos": category(12, json!([[11, 2, 12]])),
                "videos": category(13, json!([[11, 3, 13]])),
                "music": category(14, json!([[11, 4, 14]])),
                "files": category(60, json!([[11, 5, 15], [12, 1, 22], [404, 1, 23]])),
                "stickers": category(17, json!([[11, 7, 17]])),
                "avatars": category(18, json!([[11, 8, 18]])),
                "misc": category(101, json!([[11, 6, 16], [11, 9, 19], [11, 11, 21]])),
                "stories": category(20, json!([[11, 10, 20]]))
            },
            "peers": [[11, 11, {
                "photos": category(12, json!([[11, 2, 12]])),
                "videos": category(13, json!([[11, 3, 13]])),
                "music": category(14, json!([[11, 4, 14]])),
                "files": category(15, json!([[11, 5, 15]])),
                "stickers": category(17, json!([[11, 7, 17]])),
                "avatars": category(18, json!([[11, 8, 18]])),
                "misc": category(67, json!([[11, 6, 16], [11, 9, 19], [11, 11, 21]])),
                "stories": category(20, json!([[11, 10, 20]]))
            }]],
            "space": space
        })
    );
    assert_eq!(output[3], json!([245, 10]));
    assert_eq!(output[4], json!([500, 1000, 1000]));
    assert_eq!(output[5], output[2]);
}

#[test]
fn rendering_prefers_supplied_rows_and_hides_self_expiring_and_unlisted_messages() {
    let stats = json!({
        "photos": [[11, 1, 33], [11, 2, 27], [11, 3, 20], [12, 1, 11], [12, 2, 10], [11, 88, 9], [99, 2, 5]],
        "files": [[11, 1, 12], [99, 1, 10], [99, 2, 3], [11, 3, 2]],
        "videos": [[99, 3, 3]]
    });
    let existing = json!([[99, 1, false], [99, 2, true], [99, 3, false]]);
    let output = run(vec![
        users(json!([11, 12])),
        install(
            json!([
                message(11, 1, json!([])),
                message(11, 2, json!([])),
                expiring(11, 3),
                message(12, 1, json!([])),
                message(12, 2, json!([]))
            ]),
            json!([11]),
            json!([12]),
        ),
        json!({"op":"render","stats":stats,"categories":["photos","files"],"existing":existing}),
        json!({"op":"render","stats":stats,"categories":[],"existing":existing}),
    ]);
    assert_eq!(
        output[0],
        json!([
            [11, 1, "stored 1"],
            [11, 2, "stored 2"],
            [99, 1, "cached 1"]
        ])
    );
    assert_eq!(output[1], json!([]));
}

#[test]
fn rendering_keeps_the_thousand_largest_rows_of_a_category() {
    let rows: Vec<Value> = (1..=1001).map(|id| json!([11, id, id])).collect();
    let existing: Vec<Value> = (1..=1001).map(|id| json!([11, id, false])).collect();
    let output = run(vec![
        json!({"op":"render","stats":{"files":rows},"categories":["files"],"existing":existing}),
    ]);
    let expected: Vec<Value> = (2..=1001)
        .map(|id| json!([11, id, format!("cached {id}")]))
        .collect();
    assert_eq!(output[0], Value::Array(expected));
}

#[test]
fn clearing_one_peer_removes_the_mapped_types_and_included_media_except_excluded_ones() {
    let messages = json!([
        message(11, 1, json!([{"image":500,"resources":[501,502]}])),
        message(11, 2, json!([{"file":503,"previews":[504]}])),
        message(
            11,
            3,
            json!([{"webpage":600,"photo":{"image":601,"resources":[505]},"document":{"file":506,"previews":[507]}}])
        ),
        message(
            11,
            4,
            json!([{"game":700,"photo":{"image":701,"resources":[508]},"document":{"file":509,"previews":[510]}}])
        ),
        message(11, 5, json!([{"contact":true}])),
        message(11, 6, json!([{"webpage":602,"pending":true}])),
        message(11, 7, json!([{"image":800,"resources":[511]}])),
        message(11, 8, json!([{"file":512}]))
    ]);
    let typed = [
        (101, 1u8),
        (102, 2),
        (103, 4),
        (104, 3),
        (105, 6),
        (106, 7),
        (107, 0),
        (108, 8),
        (109, 5),
        (110, 9),
        (111, 1),
        (511, 1),
    ];
    let mut rows: Vec<Value> = typed
        .iter()
        .map(|(number, content)| {
            let peer = if *number == 111 { 12 } else { 11 };
            item(json!(number), peer, *number, *content, 3)
        })
        .collect();
    rows.extend((501..=510).map(|number| {
        let peer = if number == 509 { 12 } else { 11 };
        item(json!(number), peer, number, 9, 3)
    }));
    rows.push(item(json!([255, 254]), 11, 1, 1, 3));
    let numbers: Vec<i64> = (101..=111).chain(501..=511).collect();
    let include = json!([[11, 1], [11, 2], [11, 3], [11, 4], [11, 5], [11, 6]]);
    let exclude = json!([[11, 7], [11, 8]]);
    let output = run(vec![
        users(json!([11, 12])),
        install(messages, json!([11]), json!([])),
        write(numbers.iter().map(|number| json!([number, 3])).collect()),
        index(rows),
        clear(
            json!(11),
            json!(["photos", "music"]),
            include.clone(),
            exclude.clone(),
        ),
        present(numbers.clone()),
        clear(
            json!(11),
            json!(["videos", "files", "stickers", "avatars", "stories"]),
            json!([]),
            json!([]),
        ),
        present(numbers.clone()),
        clear(json!(11), json!(["misc"]), json!([]), json!([])),
        present(numbers.clone()),
        clear(json!(11), json!(["photos"]), json!([]), json!([])),
        clear(json!(11), json!([]), json!([]), json!([])),
        op("indexState"),
    ]);
    assert_eq!(
        output[0],
        json!([91, 182, 273, 364, 455, 545, 636, 727, 818, 909, 1000, 1000])
    );
    assert_eq!(
        output[1],
        json!([102, 103, 105, 106, 107, 108, 109, 110, 111, 509, 511])
    );
    assert_eq!(output[2], json!([200, 400, 600, 800, 1000, 1000]));
    assert_eq!(output[3], json!([107, 108, 109, 111, 509, 511]));
    assert_eq!(output[4], json!([333, 667, 1000, 1000]));
    assert_eq!(output[5], json!([111, 509, 511]));
    assert_eq!(output[6], json!([1000, 1000]));
    assert_eq!(output[7], json!([1000]));
    assert_eq!(
        output[8],
        json!([
            entry(111, json!([[12, 111]])),
            entry(509, json!([[12, 509]]))
        ])
    );
}

#[test]
fn clearing_misc_for_every_peer_also_empties_scratch_folders_and_the_generated_index() {
    let scratch = json!([
        ["media", "cache/regular"],
        ["media", "animation-cache/nested/frame"],
        ["media", "short-cache/brief"],
        ["media", "other/kept"]
    ]);
    let listing = json!({"op":"listing","files":scratch});
    let output = run(vec![
        files(json!([
            ["media", "cache/regular", 4],
            ["media", "animation-cache/nested/frame", 5],
            ["media", "short-cache/brief", 6],
            ["media", "other/kept", 7]
        ])),
        write(vec![json!([201, 3]), json!([202, 4]), json!([203, 5])]),
        index(vec![
            item(json!(201), 11, 1, 0, 3),
            item(json!(202), 12, 1, 1, 4),
            item(json!(203), 0, 0, 8, 5),
        ]),
        json!({"op":"index","cache":true,"items":[item(json!("generated"), 0, 0, 0, 10)]}),
        op("totals"),
        clear(json!(null), json!(["photos"]), json!([]), json!([])),
        listing.clone(),
        op("totals"),
        clear(json!(null), json!(["misc"]), json!([]), json!([])),
        listing,
        op("totals"),
        op("indexState"),
        present(vec![201, 202, 203]),
    ]);
    let everything = json!([
        "cache/regular",
        "animation-cache/nested/frame",
        "short-cache/brief",
        "other/kept"
    ]);
    assert_eq!(output[0], json!([12, 10]));
    assert_eq!(output[1], json!([1000, 1000]));
    assert_eq!(output[2], everything);
    assert_eq!(output[3], json!([8, 10]));
    assert_eq!(output[4], json!([500, 1000, 1000]));
    assert_eq!(output[5], json!(["other/kept"]));
    assert_eq!(output[6], json!([0, 0]));
    assert_eq!(output[7], json!([]));
    assert_eq!(output[8], json!([]));
}

#[test]
fn clearing_selected_peers_messages_and_resources_removes_only_their_files() {
    let numbers = vec![301i64, 302, 303, 304, 305, 306];
    let output = run(vec![
        users(json!([11, 12, 13])),
        install(
            json!([
                message(13, 1, json!([{"image":800,"resources":[306]}])),
                message(13, 2, json!([{"file":302}]))
            ]),
            json!([13]),
            json!([]),
        ),
        write(numbers.iter().map(|number| json!([number, 3])).collect()),
        index(vec![
            item(json!(301), 11, 1, 1, 3),
            item(json!(302), 11, 2, 9, 3),
            item(json!(303), 12, 3, 4, 3),
            item(json!(304), 13, 4, 2, 3),
            item(json!(305), 0, 0, 0, 3),
            item(json!(306), 13, 5, 1, 3),
        ]),
        json!({"op":"clearPeers","peers":[11,12],"include":[[13,1]],"exclude":[[13,2]]}),
        present(numbers.clone()),
        op("indexState"),
        json!({"op":"clearMessages","messages":[[13,2]]}),
        present(numbers.clone()),
        op("indexState"),
        json!({"op":"clearResources","resources":[304, "absent"]}),
        present(numbers.clone()),
        op("indexState"),
    ]);
    assert_eq!(output[0], json!([333, 667, 1000, 1000]));
    assert_eq!(output[1], json!([302, 304, 305]));
    assert_eq!(
        output[2],
        json!([
            entry(302, json!([[11, 2]])),
            entry(304, json!([[13, 4]])),
            entry(305, json!([[0, 0]]))
        ])
    );
    assert_eq!(output[3], json!(true));
    assert_eq!(output[4], json!([304, 305]));
    assert_eq!(
        output[5],
        json!([entry(304, json!([[13, 4]])), entry(305, json!([[0, 0]]))])
    );
    assert_eq!(output[6], json!([500, 1000, 1000]));
    assert_eq!(output[7], json!([305]));
    assert_eq!(output[8], output[5]);
}

#[test]
fn reindexing_records_message_media_by_content_type_and_forgets_missing_files() {
    let photo = json!({"image":900,"resources":[901,902]});
    let messages = json!([
        message(11, 1, json!([photo])),
        message(
            11,
            2,
            json!([{"file":903,"kind":"voice","previews":[904],"alternatives":[905]}])
        ),
        message(
            11,
            3,
            json!([{"webpage":910,"photo":{"image":911,"resources":[912]},"document":{"file":913,"kind":"music","previews":[914]}}])
        ),
        message(
            11,
            4,
            json!([{"game":920,"photo":{"image":921,"resources":[922]},"document":{"file":923,"kind":"sticker","previews":[924]}}])
        ),
        message(11, 5, json!([{"contact":true}])),
        message(11, 6, json!([{"webpage":915,"pending":true}])),
        message(11, 7, json!([{"file":925,"kind":"video"}])),
        message(11, 8, json!([{"file":926,"kind":"animation"}])),
        message(11, 9, json!([{"file":927,"kind":"emoji"}])),
        message(11, 10, json!([{"file":928,"kind":"instant"}])),
        message(11, 11, json!([{"file":929}])),
        message(12, 1, json!([photo]))
    ]);
    let written = [
        901i64, 903, 904, 905, 906, 912, 913, 914, 922, 923, 924, 925, 926, 927, 928, 929, 990,
    ];
    let output = run(vec![
        users(json!([11, 12])),
        install(messages, json!([11, 12]), json!([])),
        write(
            written
                .iter()
                .map(|number| json!([number, number % 100]))
                .collect(),
        ),
        index(vec![item(json!("stale"), 11, 50, 4, 8)]),
        json!({"op":"reindex","lowImpact":false}),
        op("indexState"),
        op("stats"),
    ]);
    assert_eq!(output[0], json!(true));
    let mut expected: Vec<Value> = [
        (903, 2),
        (904, 2),
        (905, 2),
        (906, 2),
        (912, 3),
        (913, 3),
        (914, 3),
        (922, 4),
        (923, 4),
        (924, 4),
        (925, 7),
        (926, 8),
        (927, 9),
        (928, 10),
        (929, 11),
    ]
    .iter()
    .map(|(number, id)| entry(*number, json!([[11, id]])))
    .collect();
    expected.insert(0, entry(901, json!([[11, 1], [12, 1]])));
    expected.push(entry(990, json!([[0, 0]])));
    assert_eq!(output[1], Value::Array(expected));
    let content = |size: i64, messages: Value| json!({"size":size,"messages":messages});
    assert_eq!(
        output[2],
        json!({
            "total": {
                "0": content(116, json!([])),
                "1": content(35, json!([[11, 1, 1], [11, 3, 12], [11, 4, 22]])),
                "2": content(25, json!([[11, 7, 25]])),
                "3": content(27, json!([[11, 3, 27]])),
                "4": content(29, json!([[11, 11, 29]])),
                "6": content(74, json!([[11, 4, 47], [11, 9, 27]])),
                "8": content(46, json!([[11, 2, 18], [11, 10, 28]]))
            },
            "peers": [
                [0, {"0": content(90, json!([]))}],
                [11, {
                    "0": content(26, json!([])),
                    "1": content(35, json!([[11, 1, 1], [11, 3, 12], [11, 4, 22]])),
                    "2": content(25, json!([[11, 7, 25]])),
                    "3": content(27, json!([[11, 3, 27]])),
                    "4": content(29, json!([[11, 11, 29]])),
                    "6": content(74, json!([[11, 4, 47], [11, 9, 27]])),
                    "8": content(46, json!([[11, 2, 18], [11, 10, 28]]))
                }],
                [12, {"1": content(1, json!([]))}]
            ]
        })
    );
}

#[test]
fn reindexing_walks_every_batch_of_messages_and_stops_once_disposed() {
    let messages: Vec<Value> = (1..=1001)
        .map(|id| {
            message(
                11,
                id,
                json!([{"image":10000 + id,"resources":[20000 + id]}]),
            )
        })
        .collect();
    let output = run(vec![
        users(json!([11])),
        install(Value::Array(messages), json!([11]), json!([])),
        write(vec![json!([20001, 3]), json!([21001, 4])]),
        op("reindexCancel"),
        op("indexState"),
        json!({"op":"reindex","lowImpact":true}),
        op("indexState"),
    ]);
    assert_eq!(output[0], json!([entry(20001, json!([[11, 1]]))]));
    assert_eq!(output[1], json!(true));
    assert_eq!(
        output[2],
        json!([
            entry(20001, json!([[11, 1]])),
            entry(21001, json!([[11, 1001]]))
        ])
    );
}

const TEMP_FOLDERS: &str = "<account> <account>/accounts \
    <account>/accounts/media <account>/accounts/media/cache <account>/accounts/media/short-cache \
    <account>/accounts/media/cache-storage <account>/accounts/media/storage <account>/postbox \
    <account>/postbox/media media:cache media:short-cache media:cache-storage media:storage";

const TEMP_DATABASES: [&str; 7] = [
    "<account>/accounts/db",
    "<account>/accounts/guard_db",
    "<account>/accounts/media/cache-storage/db",
    "<account>/accounts/media/storage/db",
    "<account>/postbox/db",
    "media:cache-storage/db",
    "media:storage/db",
];

fn account_temp_paths() -> Vec<String> {
    let mut paths: Vec<String> = TEMP_FOLDERS.split_whitespace().map(String::from).collect();
    for folder in TEMP_DATABASES {
        paths.push(folder.to_string());
        for file in ["", "-guard", "-shm", "-wal"] {
            paths.push(format!("{folder}/db_sqlite{file}"));
        }
    }
    paths
}

fn assert_cache_report(mut actual: Value, mut expected: Value, ios_temp_paths: &[&str]) {
    expected["tempSizeBesidesListed"] = json!(0);
    if super::reference_platform() == "ios" {
        let mut paths = account_temp_paths();
        paths.extend(ios_temp_paths.iter().map(|path| path.to_string()));
        paths.sort_unstable();
        expected["tempPaths"] = json!(paths);
        actual["tempPaths"]
            .as_array_mut()
            .unwrap()
            .retain(|path| path != "<account>/accounts/atomic-state");
        let size = actual.as_object_mut().unwrap().remove("tempSize").unwrap();
        assert!(size.as_i64().unwrap() > 0);
        expected.as_object_mut().unwrap().remove("tempSize");
    }
    assert_eq!(actual, expected);
}

#[test]
fn legacy_cache_report_groups_message_media_and_scans_cache_folders() {
    let photo = json!({"image":101,"resources":[101,105]});
    let messages = json!([
        message(11, 1, json!([photo])),
        message(11, 2, json!([{"file":102,"kind":"video"}])),
        message(11, 3, json!([{"file":103,"kind":"music"}])),
        message(11, 4, json!([{"file":104}])),
        message(11, 5, json!([{"file":106,"kind":"voice"}])),
        message(11, 6, json!([{"contact":true}, {"webpage":107}])),
        message(11, 7, json!([photo])),
        message(12, 1, json!([{"image":108,"resources":[108]}]))
    ]);
    let written = [101i64, 102, 103, 104, 105, 106, 107, 108];
    let mut rows: Vec<Value> = vec![
        item(json!(101), 11, 1, 1, 101),
        item(json!(101), 11, 7, 1, 101),
        item(json!(105), 11, 1, 1, 105),
        item(json!(102), 11, 2, 2, 102),
        item(json!(103), 11, 3, 3, 103),
        item(json!(104), 11, 4, 4, 104),
        item(json!(106), 11, 5, 8, 106),
        item(json!(107), 11, 6, 4, 107),
        item(json!(108), 12, 1, 1, 108),
        item(json!("orphan"), 0, 0, 0, 19),
        item(json!("dangling"), 11, 90, 4, 20),
        item(json!("vanished"), 11, 1, 1, 21),
        item(json!([255, 254]), 11, 1, 1, 22),
    ];
    rows.extend((0..5000).map(|number| item(json!(format!("filler-{number}")), 0, 0, 0, 0)));
    let mut resources: Vec<Value> = written
        .iter()
        .map(|number| json!([number, number % 100 + 10]))
        .collect();
    resources.push(json!(["orphan", 19]));
    resources.push(json!(["dangling", 20]));
    let output = run(vec![
        users(json!([11])),
        install(messages, json!([11]), json!([])),
        write(resources),
        index(rows),
        files(json!([
            ["media", "cache/regular", 21],
            ["media", "cache/empty", 0],
            ["media", "cache/.hidden", 99],
            ["media", "animation-cache/nested/frame", 22],
            ["media", "animation-cache/flat", 24],
            ["media", "short-cache/brief", 23],
            ["extra", "nested/temp", 43],
            ["logs", "first.log", 55],
            ["logs", "second.log", 7]
        ])),
        json!({"op":"link","root":"extra","name":"alias","target":"nested/temp"}),
        json!({"op":"collect","additional":true,"logs":true}),
        op("collect"),
    ]);
    let media = json!([
        [11, 0, 101, 37],
        [11, 1, 102, 12],
        [11, 2, 103, 13],
        [11, 2, 106, 16],
        [11, 3, 104, 14],
        [12, 0, 108, 18]
    ]);
    let grouped = json!([
        [101, [resource(101), resource(105)]],
        [102, [resource(102)]],
        [103, [resource(103)]],
        [104, [resource(104)]],
        [106, [resource(106)]],
        [108, [resource(108)]]
    ]);
    let other_paths = json!([
        "animation-cache/flat",
        "animation-cache/nested/frame",
        "cache/regular",
        "media:orphan",
        "media:orphan_partial",
        "short-cache/brief"
    ]);
    let scanned = [
        "<account>/extra",
        "<account>/logs",
        "extra:alias",
        "extra:nested",
        "extra:nested/temp",
        "logs:first.log",
        "logs:second.log",
        "media:animation-cache",
        "media:animation-cache/flat",
        "media:animation-cache/nested",
        "media:animation-cache/nested/frame",
        "media:cache/.hidden",
        "media:cache/empty",
        "media:cache/regular",
        "media:dangling",
        "media:orphan",
        "media:short-cache/brief",
        "media:telegram-local-file-101",
        "media:telegram-local-file-102",
        "media:telegram-local-file-103",
        "media:telegram-local-file-104",
        "media:telegram-local-file-105",
        "media:telegram-local-file-106",
        "media:telegram-local-file-107",
        "media:telegram-local-file-108",
    ];
    let mut with_additional = scanned.to_vec();
    with_additional.extend(["extra:alias", "extra:nested/temp"]);
    assert_cache_report(
        output[0].clone(),
        json!({
            "media": media,
            "resources": grouped,
            "peers": [11],
            "otherSize": 19,
            "otherPaths": other_paths,
            "cacheSize": 90,
            "tempPaths": ["extra:alias", "extra:nested/temp"],
            "tempSize": 4096,
            "immutableBesidesDatabase": 62
        }),
        &with_additional,
    );
    assert_cache_report(
        output[1].clone(),
        json!({
            "media": media,
            "resources": grouped,
            "peers": [11],
            "otherSize": 19,
            "otherPaths": other_paths,
            "cacheSize": 90,
            "tempPaths": [],
            "tempSize": 0,
            "immutableBesidesDatabase": 0
        }),
        &scanned,
    );
}

#[test]
fn raw_storage_report_nests_folders_marks_links_and_reports_a_missing_container() {
    let output = run(vec![
        files(json!([
            ["documents", "inner/leaf.bin", 100],
            ["container", "c/top.bin", 6000],
            ["container", "c/nested/child.bin", 9000]
        ])),
        json!({"op":"link","root":"container","name":"c/alias","target":"c/nested/child.bin"}),
        json!({"op":"report","path":"c"}),
        json!({"op":"report","path":"absent"}),
    ]);
    let documents = [
        "Documents (<documents>): 4096",
        "  + inner: 4096",
        "    leaf.bin: 4096",
        "System Cache (<caches>): *",
    ];
    let mut full = documents.to_vec();
    full.extend([
        "Container (<container>/c): 20480",
        "  alias: SYMLINK",
        "  top.bin: 8192",
        "  + nested: 12288",
        "    child.bin: 12288",
        "",
    ]);
    assert_eq!(output[0], json!(full));
    let mut missing = documents.to_vec();
    missing.extend(["Container (<container>/absent): 0", ""]);
    assert_eq!(output[1], json!(missing));
}

#[test]
fn legacy_cache_report_never_sees_the_entry_that_sorts_last_in_the_index() {
    let output = run(vec![
        write(vec![json!(["orphan", 19])]),
        index(vec![item(json!("orphan"), 0, 0, 0, 19)]),
        op("collect"),
        op("indexState"),
    ]);
    assert_cache_report(
        output[0].clone(),
        json!({
            "media": [],
            "resources": [],
            "peers": [],
            "otherSize": 0,
            "otherPaths": [],
            "cacheSize": 0,
            "tempPaths": [],
            "tempSize": 0,
            "immutableBesidesDatabase": 0
        }),
        &["media:orphan"],
    );
    assert_eq!(output[1], json!([["orphan", [[0, 0]]]]));
}
