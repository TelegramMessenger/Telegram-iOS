use crate::common::batch;
use serde_json::{json, Value};

const SEND: &str = "stories.sendStory";
const PART: &str = "upload.saveFilePart";
const PREVIEW: &str = "bots.addPreviewMedia";
const UPLOAD: &str = "messages.uploadMedia";
const TRUE: u32 = 0x997275b5;
const EXPIRES: u32 = 2_100_000_000;

fn words(parts: &[u32]) -> Vec<u8> {
    parts.iter().flat_map(|part| part.to_le_bytes()).collect()
}

fn long(number: i64) -> Vec<u8> {
    number.to_le_bytes().to_vec()
}

fn double(number: f64) -> Vec<u8> {
    number.to_le_bytes().to_vec()
}

fn vector(records: &[Vec<u8>]) -> Vec<u8> {
    let mut bytes = words(&[0x1cb5c415, u32::try_from(records.len()).unwrap()]);
    bytes.extend(records.iter().flatten().copied());
    bytes
}

fn tl_bytes(value: &[u8]) -> Vec<u8> {
    assert!(value.len() < 254);
    let mut bytes = vec![u8::try_from(value.len()).unwrap()];
    bytes.extend_from_slice(value);
    bytes.resize(bytes.len().next_multiple_of(4), 0);
    bytes
}

fn tl_string(text: &str) -> Vec<u8> {
    tl_bytes(text.as_bytes())
}

fn user_peer(id: i64) -> Vec<u8> {
    [words(&[0x59511722]), long(id)].concat()
}

fn channel_peer(id: i64) -> Vec<u8> {
    [words(&[0xa2a5371e]), long(id)].concat()
}

fn input_peer_user(id: i64) -> Vec<u8> {
    [words(&[0xdde8a54c]), long(id), long(id + 1000)].concat()
}

fn input_peer_channel(id: i64) -> Vec<u8> {
    [words(&[0x27bcbbfc]), long(id), long(id + 2000)].concat()
}

fn input_user(id: i64) -> Vec<u8> {
    [words(&[0xf21158c6]), long(id), long(id + 1000)].concat()
}

fn geo(latitude: f64, longitude: f64) -> Vec<u8> {
    [
        words(&[0xf9c44144, 0x48222faf, 0]),
        double(latitude),
        double(longitude),
    ]
    .concat()
}

fn photo_media(id: i64) -> Vec<u8> {
    let size = [
        words(&[0x75c78e60]),
        tl_string("x"),
        words(&[640, 480, 7000]),
    ]
    .concat();
    [
        words(&[0xe216eb63, 1, 0xfb197a65, 0]),
        long(id),
        long(412),
        words(&[0, 123]),
        vector(&[size]),
        words(&[2]),
    ]
    .concat()
}

fn story_updates(peer: Vec<u8>, from: Option<i64>, id: u32, text: &str) -> Vec<u8> {
    let flags = 1 | if from.is_some() { 1 << 18 } else { 0 };
    let item = [
        words(&[0x53a1f8f1, flags, id, 1000]),
        from.map(user_peer).unwrap_or_default(),
        words(&[EXPIRES]),
        tl_string(text),
        photo_media(i64::from(id)),
    ]
    .concat();
    let update = [words(&[0x75b3b798]), peer, item].concat();
    [
        words(&[0x74ae4240]),
        vector(&[update]),
        vector(&[]),
        vector(&[]),
        words(&[1000, 0]),
    ]
    .concat()
}

fn preview_media(id: i64, date: u32) -> Vec<u8> {
    [words(&[0x23e91ba3, date]), photo_media(id)].concat()
}

fn send(flags: u32, peer: Vec<u8>, media: Vec<u8>, rest: &[Vec<u8>]) -> Vec<u8> {
    [words(&[0x8f9e6898, flags]), peer, media, rest.concat()].concat()
}

fn plain_send(peer: Vec<u8>, latitude: f64, random: i64) -> Vec<u8> {
    send(
        8,
        peer,
        geo(latitude, 0.0),
        &[
            vector(&[words(&[0x184b35ce])]),
            long(random),
            words(&[86400]),
        ],
    )
}

fn add_preview(bot: i64, language: &str, latitude: f64) -> Vec<u8> {
    [
        words(&[0x17aeb75a]),
        input_user(bot),
        tl_string(language),
        geo(latitude, 0.0),
    ]
    .concat()
}

fn item(stable: i32, target: Value, latitude: f64, random: i64) -> Value {
    json!({"stableId": stable, "target": target, "random": random,
        "media": {"kind": "geo", "latitude": latitude, "longitude": 0.0}})
}

fn run(actions: Vec<Value>) -> Vec<Value> {
    let inputs = [json!({"actions": actions})];
    let outputs = batch("linked-story_uploads", &inputs);
    outputs[0].as_array().unwrap().clone()
}

fn status(id: i32, progress: i32) -> Value {
    json!([id, progress, "uploading"])
}

#[test]
fn queued_stories_upload_one_at_a_time_and_publish_progress_and_ids() {
    super::require_linked_backend();
    let first = json!({"stableId": 1, "target": ["self"], "random": 11,
        "media": {"kind": "geo", "latitude": 1.5, "longitude": 2.5},
        "group": [9, 0, 2], "text": "First", "entities": [["bold", 0, 5]],
        "areas": ["https://a"], "privacy": "contacts",
        "include": [["user", 41], ["group", 60]], "pin": true, "protected": true,
        "period": 3600, "forward": {"peer": ["user", 42], "id": 7, "modified": true},
        "folders": [3, 4], "music": {"id": 900, "reference": [1, 2]}});
    let second = json!({"stableId": 2, "target": ["peer", ["channel", 50]], "random": 12,
        "media": {"kind": "geo", "latitude": 3.5, "longitude": 0.0}, "privacy": "nobody"});
    let trace = run(vec![
        json!([
            "peers",
            [
                ["user", 1000],
                ["user", 41],
                ["user", 42],
                ["group", 60],
                ["channel", 50, true]
            ]
        ]),
        json!(["clearFeeds"]),
        json!([
            "hold",
            SEND,
            "one",
            story_updates(user_peer(1000), None, 100, "First")
        ]),
        json!([
            "hold",
            SEND,
            "two",
            story_updates(channel_peer(50), Some(1000), 200, "Second")
        ]),
        json!(["items", [first, second]]),
        json!(["manager"]),
        json!(["sent", SEND, 1]),
        json!(["observe", "first", 1]),
        json!(["observe", "second", 2]),
        json!(["events", {"pending": 2, "peers": 2, "uploads": 2, "statuses": 2, "first": 1, "second": 1}]),
        json!(["release", "one"]),
        json!(["sent", SEND, 2]),
        json!(["events", {"done": 1, "peers": 1, "uploads": 1, "statuses": 1}]),
        json!(["local"]),
        json!(["release", "two"]),
        json!(["events", {"done": 1, "pending": 1, "peers": 1, "uploads": 1, "statuses": 1}]),
        json!(["local"]),
        json!(["mapping", ["user", 1000], 1]),
        json!(["mapping", ["channel", 50], 2]),
        json!(["stories", ["user", 1000]]),
        json!(["stories", ["channel", 50]]),
        json!(["payloads", SEND]),
    ]);
    assert_eq!(trace[0], json!(["sent", 1]));
    assert_eq!(
        trace[1],
        json!({
            "pending": [false, true],
            "peers": [[], [[50, 0], [1000, 0]]],
            "uploads": [[], [[1, 0], [2, 0]]],
            "statuses": [[], [status(1, 0), status(2, 0)]],
            "first": [0],
            "second": [0]
        })
    );
    assert_eq!(trace[2], json!(["sent", 2]));
    assert_eq!(
        trace[3],
        json!({
            "done": [[1, 100]],
            "peers": [[[50, 0]]],
            "uploads": [[[2, 0]]],
            "statuses": [[status(2, 0)]]
        })
    );
    assert_eq!(
        trace[4],
        json!([{"target": ["peer", 50], "stableId": 2, "timestamp": 100,
            "media": ["geo", 35, 0], "areas": [], "text": "", "entities": [], "stickers": [],
            "pin": false, "privacy": 3, "include": [], "protected": false, "period": 86400,
            "random": 12, "forward": null, "folders": [], "music": null, "group": null}])
    );
    assert_eq!(
        trace[5],
        json!({
            "done": [[2, 200]],
            "pending": [false],
            "peers": [[]],
            "uploads": [[]],
            "statuses": [[]]
        })
    );
    assert_eq!(trace[6], json!([]));
    assert_eq!(trace[7], json!([100, null]));
    assert_eq!(trace[8], json!([200, null]));
    assert_eq!(
        trace[9],
        json!([[[100, "First", 1, [41, 60], null]], [[], [50]]])
    );
    assert_eq!(
        trace[10],
        json!([[[200, "Second", 3, [], 1000]], [[], [50]]])
    );
    let coordinates = [
        words(&[0xcfc9e002, 0]),
        double(1.0),
        double(2.0),
        double(3.0),
        double(4.0),
        double(5.0),
    ]
    .concat();
    let area = [words(&[0x37381085]), coordinates, tl_string("https://a")].concat();
    let rules = vector(&[
        [words(&[0x90110467]), vector(&[input_user(41)])].concat(),
        [words(&[0xe94f0f86]), vector(&[long(60)])].concat(),
        words(&[0x0d09e07b]),
    ]);
    let music = [
        words(&[0x1abfb575]),
        long(900),
        long(901),
        tl_bytes(&[1, 2]),
    ]
    .concat();
    let full = send(
        1023,
        input_peer_user(1000),
        geo(1.5, 2.5),
        &[
            vector(&[area]),
            tl_string("First"),
            vector(&[words(&[0xbd610bc9, 0, 5])]),
            rules,
            long(11),
            words(&[3600]),
            input_peer_user(42),
            words(&[7]),
            vector(&[words(&[3]), words(&[4])]),
            music,
        ],
    );
    let own = send(
        8,
        input_peer_channel(50),
        geo(3.5, 0.0),
        &[
            vector(&[[words(&[0x131cc67f]), vector(&[words(&[0xf7c1b13f])])].concat()]),
            long(12),
            words(&[86400]),
        ],
    );
    assert_eq!(trace[11], json!([full, own]));
}

#[test]
fn removing_the_current_upload_cancels_it_and_starts_the_next_one() {
    super::require_linked_backend();
    let first = item(11, json!(["self"]), 1.0, 1);
    let second = item(12, json!(["self"]), 2.0, 2);
    let trace = run(vec![
        json!(["peers", [["user", 1000]]]),
        json!([
            "hold",
            SEND,
            "one",
            story_updates(user_peer(1000), None, 301, "Cancelled")
        ]),
        json!(["items", [first, second.clone()]]),
        json!(["manager"]),
        json!(["sent", SEND, 1]),
        json!(["observe", "second", 12]),
        json!(["events", {"pending": 2, "peers": 2, "uploads": 2, "statuses": 2, "second": 1}]),
        json!([
            "enqueue",
            SEND,
            [story_updates(user_peer(1000), None, 302, "Kept")]
        ]),
        json!(["items", [second]]),
        json!(["sent", SEND, 2]),
        json!(["events", {"done": 1, "pending": 1, "peers": 1, "uploads": 2, "statuses": 2}]),
        json!(["release", "one"]),
        json!(["unobserve", "second"]),
        json!(["events"]),
        json!(["stories", ["user", 1000]]),
        json!(["payloads", SEND]),
    ]);
    assert_eq!(
        trace[1],
        json!({
            "pending": [false, true],
            "peers": [[], [[1000, 0]]],
            "uploads": [[], [[11, 0], [12, 0]]],
            "statuses": [[], [status(11, 0), status(12, 0)]],
            "second": [0]
        })
    );
    assert_eq!(trace[2], json!(["sent", 2]));
    assert_eq!(
        trace[3],
        json!({
            "done": [[12, 302]],
            "pending": [false],
            "peers": [[]],
            "uploads": [[[12, 0]], []],
            "statuses": [[status(12, 0)], []]
        })
    );
    assert_eq!(trace[4], json!({}));
    assert_eq!(trace[5], json!([[[302, "Kept", 0, [], null]], [[], []]]));
    assert_eq!(
        trace[6],
        json!([
            plain_send(input_peer_user(1000), 1.0, 1),
            plain_send(input_peer_user(1000), 2.0, 2)
        ])
    );
}

#[test]
fn a_refused_story_is_dropped_but_unsendable_privacy_or_peer_blocks_the_queue() {
    super::require_linked_backend();
    let refused = item(21, json!(["self"]), 1.0, 1);
    let mut blocked = item(22, json!(["self"]), 2.0, 2);
    blocked["include"] = json!([["channel", 51]]);
    let waiting = item(23, json!(["self"]), 3.0, 3);
    let trace = run(vec![
        json!(["peers", [["user", 1000], ["channel", 51]]]),
        json!(["enqueue", SEND, ["STORIES_TOO_MUCH"]]),
        json!(["items", [refused, blocked, waiting.clone()]]),
        json!(["manager"]),
        json!(["sent", SEND, 1]),
        json!(["localUntil", [22, 23]]),
        json!(["events", {"pending": 2}]),
        json!(["local"]),
        json!(["mapping", ["user", 1000], 21]),
        json!([
            "items",
            [
                item(24, json!(["peer", ["channel", 99]]), 4.0, 4),
                waiting.clone()
            ]
        ]),
        json!(["events"]),
        json!(["local"]),
        json!(["items", [{"stableId": 25, "target": ["self"], "random": 5,
            "media": {"kind": "geo", "latitude": 5.0, "longitude": 0.0},
            "include": [["user", 98]]}, waiting]]),
        json!(["events"]),
        json!(["local"]),
        json!(["payloads", SEND]),
    ]);
    let stable = |local: &Value| {
        local
            .as_array()
            .unwrap()
            .iter()
            .map(|entry| entry["stableId"].as_i64().unwrap())
            .collect::<Vec<_>>()
    };
    assert!(trace[1].get("done").is_none());
    assert_eq!(trace[1]["pending"], json!([false, true]));
    assert_eq!(stable(&trace[2]), [22, 23]);
    assert_eq!(trace[3], json!([null, null]));
    assert_eq!(trace[4]["pending"], Value::Null);
    assert_eq!(stable(&trace[5]), [24, 23]);
    assert_eq!(stable(&trace[7]), [25, 23]);
    assert_eq!(trace[8], json!([plain_send(input_peer_user(1000), 1.0, 1)]));
}

#[test]
fn image_stories_report_part_upload_progress_within_their_group() {
    super::require_linked_backend();
    let upload = json!({"stableId": 31, "target": ["self"], "random": 31, "group": [1, 1, 4],
        "media": {"kind": "image", "id": 700, "bytes": [1, 2, 3, 4, 5]},
        "stickers": [{"id": 800, "reference": [9]}]});
    let trace = run(vec![
        json!(["peers", [["user", 1000]]]),
        json!(["enqueue", PART, [words(&[TRUE])]]),
        json!(["enqueue", UPLOAD, [photo_media(999)]]),
        json!([
            "hold",
            SEND,
            "one",
            story_updates(user_peer(1000), None, 310, "")
        ]),
        json!(["items", [upload]]),
        json!(["manager"]),
        json!(["sent", SEND, 1]),
        json!(["observe", "story", 31]),
        json!(["events", {"pending": 2, "peers": 3, "uploads": 3, "statuses": 3, "story": 1}]),
        json!(["release", "one"]),
        json!(["events", {"done": 1, "pending": 1, "peers": 1, "uploads": 1, "statuses": 1}]),
        json!(["local"]),
        json!(["payloads", SEND]),
        json!(["payloads", PART]),
        json!(["payloads", UPLOAD]),
        json!(["payloads", SEND]),
    ]);
    assert_eq!(
        trace[1],
        json!({
            "pending": [false, true],
            "peers": [[], [[1000, 25]], [[1000, 50]]],
            "uploads": [[], [[31, 25]], [[31, 50]]],
            "statuses": [[], [status(31, 25)], [status(31, 50)]],
            "story": [50]
        })
    );
    assert_eq!(
        trace[2],
        json!({
            "done": [[31, 310]],
            "pending": [false],
            "peers": [[]],
            "uploads": [[]],
            "statuses": [[]]
        })
    );
    let part: Vec<u8> = serde_json::from_value(trace[5][0].clone()).unwrap();
    let file = i64::from_le_bytes(part[4..12].try_into().unwrap());
    assert_eq!(
        part,
        [
            words(&[0xb304a621]),
            long(file),
            words(&[0]),
            tl_bytes(&[1, 2, 3, 4, 5]),
        ]
        .concat()
    );
    let sticker = [words(&[0x1abfb575]), long(800), long(801), tl_bytes(&[9])].concat();
    let uploaded = [
        words(&[0x14967978, 0]),
        input_peer_user(1000),
        words(&[0x7d8375da, 1, 0xf52ff27f]),
        long(file),
        words(&[1]),
        tl_string("file.jpg"),
        tl_string(""),
        vector(&[sticker]),
    ]
    .concat();
    assert_eq!(trace[6], json!([uploaded]));
    let photo = [
        words(&[0xe3af4434, 0, 0x3bb3b94a]),
        long(999),
        long(412),
        words(&[0]),
    ]
    .concat();
    let expected = send(
        8,
        input_peer_user(1000),
        photo,
        &[vector(&[words(&[0x184b35ce])]), long(31), words(&[86400])],
    );
    assert_eq!(trace[4], json!([expected]));
}

#[test]
fn bot_previews_prepend_the_server_media_and_announce_it() {
    super::require_linked_backend();
    let default = item(41, json!(["bot", ["user", 70], null]), 1.0, 1);
    let localized = item(42, json!(["bot", ["user", 70], "es"]), 2.0, 2);
    let repeated = item(43, json!(["bot", ["user", 70], null]), 3.0, 3);
    let failed = item(44, json!(["bot", ["user", 70], null]), 4.0, 4);
    let waiting = item(45, json!(["bot", ["user", 70], null]), 5.0, 5);
    let trace = run(vec![
        json!(["peers", [["user", 70]]]),
        json!(["seedPreview", ["user", 70], [5, 6]]),
        json!(["botEvents"]),
        json!(["hold", PREVIEW, "one", preview_media(301, 1000)]),
        json!(["items", [default]]),
        json!(["manager"]),
        json!(["sent", PREVIEW, 1]),
        json!(["events", {"pending": 2, "peers": 1, "uploads": 2, "statuses": 2}]),
        json!(["release", "one"]),
        json!(["events", {"bot": 1, "pending": 1, "uploads": 1, "statuses": 1}]),
        json!(["local"]),
        json!(["preview", ["user", 70]]),
        json!(["mapping", ["user", 70], 41]),
        json!([
            "enqueue",
            PREVIEW,
            [
                preview_media(302, 1001),
                preview_media(5, 1002),
                "BOT_INVALID"
            ]
        ]),
        json!(["items", [localized]]),
        json!(["events", {"bot": 1}]),
        json!(["preview", ["user", 70]]),
        json!(["mapping", ["user", 70], 42]),
        json!(["items", [repeated]]),
        json!(["events", {"bot": 1}]),
        json!(["preview", ["user", 70]]),
        json!(["items", [failed, waiting]]),
        json!(["sent", PREVIEW, 4]),
        json!(["events"]),
        json!(["local"]),
        json!([
            "items",
            [item(46, json!(["bot", ["user", 97], null]), 6.0, 6)]
        ]),
        json!(["events"]),
        json!(["local"]),
        json!(["payloads", PREVIEW]),
    ]);
    assert_eq!(
        trace[1],
        json!({
            "pending": [false, true],
            "peers": [[]],
            "uploads": [[], [[41, 0]]],
            "statuses": [[], [status(41, 0)]]
        })
    );
    assert_eq!(
        trace[2],
        json!({
            "bot": [[["added", 70, null, 301, 1000]]],
            "pending": [false],
            "uploads": [[]],
            "statuses": [[]]
        })
    );
    assert_eq!(trace[3], json!([]));
    assert_eq!(trace[4], json!([[301, 1000], [5, 5], [6, 6]]));
    assert_eq!(trace[5], json!([null, 301]));
    assert_eq!(trace[6]["bot"], json!([[["added", 70, "es", 302, 1001]]]));
    assert_eq!(trace[7], json!([[301, 1000], [5, 5], [6, 6]]));
    assert_eq!(trace[8], json!([null, 302]));
    assert_eq!(trace[9]["bot"], json!([[["added", 70, null, 5, 1002]]]));
    assert_eq!(trace[10], json!([[5, 1002], [301, 1000], [6, 6]]));
    assert_eq!(trace[11], json!(["sent", 4]));
    assert_eq!(trace[12]["bot"], Value::Null);
    let stable = |local: &Value| {
        local
            .as_array()
            .unwrap()
            .iter()
            .map(|entry| entry["stableId"].as_i64().unwrap())
            .collect::<Vec<_>>()
    };
    assert_eq!(stable(&trace[13]), [44, 45]);
    assert_eq!(stable(&trace[15]), [46]);
    assert_eq!(
        trace[16],
        json!([
            add_preview(70, "", 1.0),
            add_preview(70, "es", 2.0),
            add_preview(70, "", 3.0),
            add_preview(70, "", 4.0)
        ])
    );
}

#[test]
fn pending_stories_survive_storage_and_compare_every_published_field() {
    super::require_linked_backend();
    let stored = json!([
        {"stableId": 1, "target": ["bot", ["user", 70], "es"], "random": 8,
            "media": {"kind": "image", "id": 9, "bytes": [1]}, "text": "Stored",
            "entities": [["mention", 0, 3, ["user", 41]]], "areas": ["https://b"],
            "stickers": [{"id": 800}], "pin": true, "privacy": "closeFriends",
            "include": [["user", 41]], "protected": true, "period": 7200, "timestamp": 55,
            "forward": {"peer": ["channel", 50], "id": 3, "modified": false},
            "folders": [2], "music": {"id": 900}, "group": [4, 1, 3]},
        {"stableId": 2, "target": ["bot", ["user", 70], null], "random": 9,
            "media": {"kind": "geo", "latitude": 1.0, "longitude": 2.0}},
    ]);
    let base = json!({"stableId": 1, "target": ["self"], "random": 8,
        "media": {"kind": "geo", "latitude": 1.0, "longitude": 2.0}});
    let with = |key: &str, value: Value| {
        let mut changed = base.clone();
        changed[key] = value;
        changed
    };
    let variants = json!([
        base,
        base,
        with("timestamp", json!(101)),
        with("stableId", json!(2)),
        with(
            "media",
            json!({"kind": "geo", "latitude": 3.0, "longitude": 2.0})
        ),
        with("areas", json!(["https://a"])),
        with("text", json!("other")),
        with("entities", json!([["bold", 0, 1]])),
        with("pin", json!(true)),
        with("privacy", json!("contacts")),
        with("protected", json!(true)),
        with("period", json!(5)),
        with("random", json!(9)),
        with(
            "forward",
            json!({"peer": ["user", 41], "id": 1, "modified": false})
        ),
        with("folders", json!([1])),
        with("music", json!({"id": 1})),
        with("group", json!([1, 0, 2])),
        with("target", json!(["peer", ["user", 41]])),
        with("stickers", json!([{"id": 800}])),
    ]);
    let trace = run(vec![
        json!(["items", stored]),
        json!(["local"]),
        json!(["legacy", [{"stableId": 3}, {"stableId": 4, "discriminator": 9}]]),
        json!(["local"]),
        json!(["equality", variants]),
    ]);
    let full = json!({"target": ["bot", 70, "es"], "stableId": 1, "timestamp": 55,
        "media": ["image", 9], "areas": ["https://b"], "text": "Stored", "entities": [[0, 3]],
        "stickers": [800], "pin": true, "privacy": 2, "include": [41], "protected": true,
        "period": 7200, "random": 8, "forward": [50, 3, false], "folders": [2], "music": 900,
        "group": [4, 1, 3]});
    let plain = json!({"target": ["bot", 70, null], "stableId": 2, "timestamp": 100,
        "media": ["geo", 10, 20], "areas": [], "text": "", "entities": [], "stickers": [],
        "pin": false, "privacy": 0, "include": [], "protected": false, "period": 86400,
        "random": 9, "forward": null, "folders": [], "music": null, "group": null});
    assert_eq!(trace[0], json!([full, plain]));
    let legacy = |stable: i32| {
        json!({"target": ["self"], "stableId": stable, "timestamp": 7,
            "media": ["geo", 10, 20], "areas": [], "text": "legacy", "entities": [],
            "stickers": [], "pin": true, "privacy": 1, "include": [], "protected": false,
            "period": 60, "random": 3, "forward": null, "folders": [], "music": null,
            "group": null})
    };
    assert_eq!(trace[1], json!([legacy(3), legacy(4)]));
    let mut equal = vec![false; 20];
    for index in [0, 1, 17, 18, 19] {
        equal[index] = true;
    }
    assert_eq!(trace[2], json!(equal));
}
