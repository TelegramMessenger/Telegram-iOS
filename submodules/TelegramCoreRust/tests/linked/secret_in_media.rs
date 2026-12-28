use serde_json::{json, Value};

type Bytes = Vec<u8>;

const LAYERS: [i32; 4] = [46, 73, 101, 144];

fn chat() -> Value {
    json!({"role": 0, "kind": "sequence", "layer": 144, "local": 144, "remote": 144,
        "in": 0, "out": 0, "top": null})
}

fn run(layer: i32, steps: Vec<Value>) -> Vec<Value> {
    run_chat(chat(), layer, steps)
}

fn run_chat(chat: Value, layer: i32, mut steps: Vec<Value>) -> Vec<Value> {
    super::require_linked_backend();
    steps.push(json!({"do": "dump", "parts": ["messages", "incoming", "outgoing", "state"]}));
    let input = json!({"chat": chat, "layer": layer, "steps": steps});
    let mut results = crate::common::batch("linked-secret_in_media", &[input]);
    results.pop().unwrap().as_array().unwrap().clone()
}

fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}
fn int(n: i32) -> Bytes {
    n.to_le_bytes().to_vec()
}
fn long(n: i64) -> Bytes {
    n.to_le_bytes().to_vec()
}
fn double(n: f64) -> Bytes {
    n.to_le_bytes().to_vec()
}
fn bytes(data: &[u8]) -> Bytes {
    assert!(data.len() < 254);
    let mut out = vec![data.len() as u8];
    out.extend_from_slice(data);
    out.resize(out.len().next_multiple_of(4), 0);
    out
}
fn string(text: &str) -> Bytes {
    bytes(text.as_bytes())
}
fn vector(items: &[Bytes]) -> Bytes {
    [words(&[0x1cb5c415, items.len() as u32]), items.concat()].concat()
}
fn hex(data: &[u8]) -> String {
    data.iter().map(|x| format!("{x:02x}")).collect()
}

#[derive(Default)]
struct Message {
    flags: u32,
    ttl: i32,
    text: &'static str,
    media: Option<Bytes>,
    entities: Option<Vec<Bytes>>,
    via: Option<&'static str>,
    reply: Option<i64>,
    group: Option<i64>,
}

impl Message {
    fn with(media: Bytes) -> Message {
        Message {
            media: Some(media),
            ..Message::default()
        }
    }

    fn encode(&self, layer: i32, random_id: i64) -> Bytes {
        let mut flags = self.flags;
        let mut tail = Vec::new();
        if let Some(media) = &self.media {
            flags |= 1 << 9;
            tail.extend(media.clone());
        }
        if let Some(entities) = &self.entities {
            flags |= 1 << 7;
            tail.extend(vector(entities));
        }
        if let Some(via) = self.via {
            flags |= 1 << 11;
            tail.extend(string(via));
        }
        if let Some(reply) = self.reply {
            flags |= 1 << 3;
            tail.extend(long(reply));
        }
        if let (Some(group), true) = (self.group, layer > 46) {
            flags |= 1 << 17;
            tail.extend(long(group));
        }
        let constructor = if layer == 46 { 0x36b091de } else { 0x91cc4674 };
        [
            words(&[constructor, flags]),
            long(random_id),
            int(self.ttl),
            string(self.text),
            tail,
        ]
        .concat()
    }
}

fn keys(size: i32, long_size: bool) -> Bytes {
    let size = if long_size {
        long(size as i64)
    } else {
        int(size)
    };
    [size, bytes(&[1; 32]), bytes(&[2; 32])].concat()
}
fn photo(thumb: &[u8], caption: &str) -> Bytes {
    [
        words(&[0xf1fa8d78]),
        bytes(thumb),
        int(9),
        int(8),
        int(640),
        int(480),
        keys(1000, false),
        string(caption),
    ]
    .concat()
}
fn audio() -> Bytes {
    [
        words(&[0x57e0a9cb]),
        int(3),
        string("audio/ogg"),
        keys(40, false),
    ]
    .concat()
}
fn video(thumb: &[u8], caption: &str) -> Bytes {
    [
        words(&[0x970c8c0e]),
        bytes(thumb),
        int(9),
        int(8),
        int(7),
        string("video/mp4"),
        int(320),
        int(240),
        keys(2000, false),
        string(caption),
    ]
    .concat()
}
fn document(layer: i32, thumb: &[u8], mime: &str, attributes: &[Bytes], caption: &str) -> Bytes {
    let constructor = if layer == 144 { 0x6abd9782 } else { 0x7afe8ae2 };
    [
        words(&[constructor]),
        bytes(thumb),
        int(9),
        int(8),
        string(mime),
        keys(3000, layer == 144),
        vector(attributes),
        string(caption),
    ]
    .concat()
}
fn external(id: i64, thumb: Bytes, attributes: &[Bytes]) -> Bytes {
    [
        words(&[0xfa95b0dd]),
        long(id),
        long(id + 1),
        int(1500),
        string("image/webp"),
        int(321),
        thumb,
        int(4),
        vector(attributes),
    ]
    .concat()
}
fn location(volume: i64) -> Bytes {
    [
        words(&[0x53d69076]),
        int(2),
        long(volume),
        int(12),
        long(13),
    ]
    .concat()
}
fn unavailable() -> Bytes {
    [words(&[0x7c596b46]), long(11), int(12), long(13)].concat()
}
fn photo_size(location: Bytes, size: i32) -> Bytes {
    [
        words(&[0x77bfb61b]),
        string("s"),
        location,
        int(90),
        int(60),
        int(size),
    ]
    .concat()
}
fn cached_size(location: Bytes, data: &[u8]) -> Bytes {
    [
        words(&[0xe9a734fa]),
        string("s"),
        location,
        int(90),
        int(60),
        bytes(data),
    ]
    .concat()
}
fn empty_size() -> Bytes {
    [words(&[0x0e17e23c]), string("s")].concat()
}

fn animated() -> Bytes {
    words(&[0x11b58939])
}
fn filename(name: &str) -> Bytes {
    [words(&[0x15590068]), string(name)].concat()
}
fn image_size(width: i32, height: i32) -> Bytes {
    [words(&[0x6c37c15c]), int(width), int(height)].concat()
}
fn sticker(alt: &str, pack: Option<&str>) -> Bytes {
    let set = match pack {
        Some(name) => [words(&[0x861cc8a0]), string(name)].concat(),
        None => words(&[0xffb62b95]),
    };
    [words(&[0x3a556302]), string(alt), set].concat()
}
fn voice_attribute() -> Bytes {
    [
        words(&[0x9852f9c6, 1 << 10 | 7]),
        int(5),
        string("title"),
        string("performer"),
        bytes(&[5, 6]),
    ]
    .concat()
}
fn music_attribute() -> Bytes {
    [words(&[0x9852f9c6, 0]), int(6)].concat()
}
fn video_attribute(layer: i32, round: bool) -> Bytes {
    let body = [int(11), int(200), int(100)].concat();
    if layer == 46 {
        [words(&[0x5910cccb]), body].concat()
    } else {
        [words(&[0x0ef02ce6, round as u32]), body].concat()
    }
}

fn send(layer: i32, messages: Vec<Message>, with_file: &[usize]) -> Vec<Value> {
    let ops = messages
        .iter()
        .enumerate()
        .map(|(index, message)| {
            let index = index as i64;
            let body = message.encode(layer, 500 + index);
            let mut op =
                json!({"layer": layer, "date": 100 + index, "body": hex(&body), "seq": [0, index]});
            if with_file.contains(&(index as usize)) {
                op["file"] = json!([700 + index, 800 + index, 4096 + index, 2, 33]);
            }
            op
        })
        .collect::<Vec<_>>();
    vec![json!({"do": "add", "ops": ops}), json!({"do": "process"})]
}

fn expected(layer: i32, index: i64, text: &str) -> Value {
    let mut value = json!({"id": [2, index], "guid": 500 + index, "date": 100 + index, "flags": 4,
        "text": text, "from": 4000});
    if layer == 46 {
        value["attrs"] = json!([["entities", []]]);
    }
    value
}
fn attribute(message: &mut Value, attribute: Value) {
    if message.get("attrs").is_none() {
        message["attrs"] = json!([]);
    }
    message["attrs"].as_array_mut().unwrap().push(attribute);
}
fn secret(index: i64, size: i32) -> Value {
    json!([
        "secret",
        700 + index,
        800 + index,
        4096 + index,
        size,
        2,
        "01*32",
        "02*32"
    ])
}
fn local(data: &str) -> Value {
    json!(["local", data])
}
fn file(index: i64, mime: &str, size: i32, previews: Value, attributes: Value) -> Value {
    json!([
        "file",
        10,
        700 + index,
        mime,
        size,
        secret(index, size),
        previews,
        attributes
    ])
}
fn image(index: i64, thumb: Option<&str>) -> Value {
    let mut representations = vec![json!([640, 480, secret(index, 1000)])];
    if let Some(data) = thumb {
        representations.insert(0, json!([9, 8, local(data)]));
    }
    json!(["image", 9, 700 + index, representations])
}

#[test]
fn every_layer_stores_photo_audio_and_video_media() {
    for layer in LAYERS {
        let mut hidden = Message::with(photo(&[], ""));
        hidden.ttl = 60;
        hidden.text = "keep";
        let mut visible = Message::with(photo(&[0xcc], ""));
        visible.ttl = 61;
        let messages = vec![
            Message::with(photo(&[0xaa, 0xbb], "caption")),
            hidden,
            visible,
            Message::with(audio()),
            Message::with(video(&[0xdd], "clip")),
            Message::with(video(&[], "")),
            Message::with(photo(&[0xee], "no file")),
            Message::with(audio()),
            Message::with(video(&[0xee], "no video file")),
        ];
        let results = run(layer, send(layer, messages, &[0, 1, 2, 3, 4, 5]));

        let mut first = expected(layer, 0, "caption");
        first["tags"] = json!(257);
        first["media"] = json!([image(0, Some("aabb"))]);
        let mut second = expected(layer, 1, "keep");
        attribute(&mut second, json!(["autoremove", 60, null]));
        second["media"] = json!([image(1, None)]);
        let mut third = expected(layer, 2, "");
        attribute(&mut third, json!(["autoremove", 61, null]));
        third["tags"] = json!(257);
        third["media"] = json!([image(2, Some("cc"))]);
        let mut fourth = expected(layer, 3, "");
        if layer > 46 {
            attribute(&mut fourth, json!(["consumable", false]));
        }
        fourth["tags"] = json!(16);
        fourth["media"] = json!([file(
            3,
            "audio/ogg",
            40,
            json!([]),
            json!([["audio", true, 3, null, null, null]])
        )]);
        let video_attributes = json!([["video", 7, 320, 240, 0], ["name", "video.mov"]]);
        let mut fifth = expected(layer, 4, "clip");
        fifth["tags"] = json!(513);
        fifth["media"] = json!([file(
            4,
            "video/mp4",
            2000,
            json!([[9, 8, local("dd")]]),
            video_attributes.clone()
        )]);
        let mut sixth = expected(layer, 5, "");
        sixth["tags"] = json!(513);
        sixth["media"] = json!([file(5, "video/mp4", 2000, json!([]), video_attributes)]);
        assert_eq!(
            results[0]["added"],
            json!([500, 501, 502, 503, 504, 505, 506, 507, 508])
        );
        assert_eq!(
            results[1]["messages"],
            json!([
                first,
                second,
                third,
                fourth,
                fifth,
                sixth,
                expected(layer, 6, "no file"),
                expected(layer, 7, ""),
                expected(layer, 8, "no video file")
            ]),
            "layer {layer}"
        );
        assert_eq!(results[1]["incoming"], json!([]));
    }
}

#[test]
fn every_layer_maps_document_attributes_to_tags_and_consumable_marks() {
    for layer in LAYERS {
        let lists = vec![
            vec![
                filename("s.webp"),
                image_size(512, 256),
                sticker("x", Some("pack")),
            ],
            vec![animated(), filename("g.gif")],
            vec![sticker("y", None)],
            vec![voice_attribute()],
            vec![music_attribute()],
            vec![video_attribute(layer, true)],
            vec![video_attribute(layer, false), voice_attribute()],
            vec![voice_attribute(), video_attribute(layer, true)],
        ];
        let mut messages: Vec<Message> = lists
            .iter()
            .map(|list| Message::with(document(layer, &[], "a/b", list, "")))
            .collect();
        messages.push(Message::with(document(
            layer,
            &[0xab, 0xcd],
            "c/d",
            &[],
            "named",
        )));
        messages.push(Message::with(document(
            layer,
            &[0xab],
            "c/d",
            &[],
            "no file",
        )));
        let results = run(layer, send(layer, messages, &[0, 1, 2, 3, 4, 5, 6, 7, 8]));

        let modern = layer > 46;
        let voice = json!(["audio", true, 5, "title", "performer", "0506"]);
        let round = json!(["video", 11, 200, 100, if modern { 1 } else { 0 }]);
        let flat = json!(["video", 11, 200, 100, 0]);
        let cases: Vec<(Value, i32, usize)> = vec![
            (
                json!([
                    ["name", "s.webp"],
                    ["size", 512, 256],
                    ["sticker", "x", "pack"]
                ]),
                0,
                0,
            ),
            (json!([["animated"], ["name", "g.gif"]]), 128, 0),
            (json!([["sticker", "y", null]]), 0, 0),
            (json!([voice.clone()]), 16, 1),
            (json!([["audio", false, 6, null, null, null]]), 4, 0),
            (json!([round.clone()]), if modern { 16 } else { 513 }, 1),
            (json!([flat, voice.clone()]), 16, 0),
            (json!([voice, round]), 16, 2),
        ];
        let mut rows: Vec<Value> = cases
            .into_iter()
            .enumerate()
            .map(|(index, (attributes, tags, consumable))| {
                let index = index as i64;
                let mut row = expected(layer, index, "");
                if modern {
                    for _ in 0..consumable {
                        attribute(&mut row, json!(["consumable", false]));
                    }
                }
                if tags != 0 {
                    row["tags"] = json!(tags);
                }
                row["media"] = json!([file(index, "a/b", 3000, json!([]), attributes)]);
                row
            })
            .collect();
        let mut named = expected(layer, 8, "named");
        named["tags"] = json!(2);
        named["media"] = json!([file(
            8,
            "c/d",
            3000,
            json!([[9, 8, local("abcd")]]),
            json!([])
        )]);
        rows.push(named);
        rows.push(expected(layer, 9, "no file"));
        assert_eq!(results[1]["messages"], Value::Array(rows), "layer {layer}");
    }
}

#[test]
fn external_documents_keep_cloud_previews_only_on_layer_46() {
    for layer in LAYERS {
        let thumbs = vec![
            photo_size(location(21), 500),
            photo_size(location(22), 0),
            photo_size(unavailable(), 500),
            cached_size(location(24), &[0xab, 0xcd, 0xef]),
            cached_size(location(25), &[]),
            cached_size(unavailable(), &[0x01]),
            empty_size(),
        ];
        let messages = thumbs
            .into_iter()
            .enumerate()
            .map(|(index, thumb)| {
                Message::with(external(900 + index as i64, thumb, &[filename("e.webp")]))
            })
            .collect();
        let mut steps = send(layer, messages, &[]);
        steps.push(json!({"do": "stored", "location": [2, 24, 12, 13]}));
        steps.push(json!({"do": "stored", "location": [2, 25, 12, 13]}));
        let results = run(layer, steps);
        assert_eq!(results[1], json!("abcdef"), "layer {layer}");
        assert_eq!(results[2], json!(null));
        let rows: Vec<Value> = (0..7i64)
            .map(|index| {
                let previews = match (layer, index) {
                    (46, 0) => json!([[90, 60, ["cloudFile", 2, 21, 12, 13, 500, null]]]),
                    (46, 1) => json!([[90, 60, ["cloudFile", 2, 22, 12, 13, null, null]]]),
                    (46, 3) => json!([[90, 60, ["cloudFile", 2, 24, 12, 13, 3, "abcdef"]]]),
                    _ => json!([]),
                };
                let id = 900 + index;
                let mut row = expected(layer, index, "");
                row["tags"] = json!(2);
                row["media"] = json!([[
                    "file",
                    5,
                    id,
                    "image/webp",
                    321,
                    ["document", 4, id, id + 1, 321],
                    previews,
                    [["name", "e.webp"]]
                ]]);
                row
            })
            .collect();
        assert_eq!(results[3]["messages"], Value::Array(rows), "layer {layer}");
    }
}

#[test]
fn every_layer_stores_valid_locations_contacts_venues_and_webpages() {
    let geo = |latitude: f64, longitude: f64| {
        [words(&[0x35480a59]), double(latitude), double(longitude)].concat()
    };
    let venue = |latitude: f64, longitude: f64| {
        [
            words(&[0x8a0df56f]),
            double(latitude),
            double(longitude),
            string("title"),
            string("address"),
            string("provider"),
            string("venue"),
        ]
        .concat()
    };
    let contact = |user: i32| {
        [
            words(&[0x588a0a97]),
            string("+1"),
            string("First"),
            string("Last"),
            int(user),
        ]
        .concat()
    };
    for layer in LAYERS {
        let media = vec![
            geo(12.5, -45.25),
            geo(-85.0, 180.0),
            geo(85.5, 0.5),
            geo(1.5, -180.5),
            geo(f64::NAN, 1.5),
            geo(1.5, f64::INFINITY),
            venue(3.5, 4.5),
            venue(-86.0, 4.5),
            contact(5),
            contact(0),
            [words(&[0xe50511d8]), string("https://a.b")].concat(),
            words(&[0x089f5c4a]),
        ];
        let messages = media.into_iter().map(Message::with).collect();
        let results = run(layer, send(layer, messages, &[]));
        let stored = [
            Some(json!(["map", 12.5, -45.25, null])),
            Some(json!(["map", -85, 180, null])),
            None,
            None,
            None,
            None,
            Some(json!([
                "map",
                3.5,
                4.5,
                ["title", "address", "provider", "venue", null]
            ])),
            None,
            Some(json!(["contact", "First", "Last", "+1", 5])),
            Some(json!(["contact", "First", "Last", "+1", null])),
            Some(json!(["webpage", 13, 0, "https://a.b"])),
            None,
        ];
        let rows: Vec<Value> = stored
            .into_iter()
            .enumerate()
            .map(|(index, media)| {
                let mut row = expected(layer, index as i64, "");
                if let Some(media) = media {
                    row["media"] = json!([media]);
                }
                row
            })
            .collect();
        assert_eq!(results[1]["messages"], Value::Array(rows), "layer {layer}");
    }
}
