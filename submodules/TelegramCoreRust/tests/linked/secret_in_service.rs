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
    let mut results = crate::common::batch("linked-secret_in_service", &[input]);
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
fn keys(size: i32, long_size: bool) -> Bytes {
    let size = if long_size {
        long(size as i64)
    } else {
        int(size)
    };
    [size, bytes(&[1; 32]), bytes(&[2; 32])].concat()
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
fn entity(constructor: u32, offset: i32, length: i32, tail: Bytes) -> Bytes {
    [words(&[constructor]), int(offset), int(length), tail].concat()
}

#[test]
fn every_layer_maps_entities_bot_mute_reply_timer_and_grouping() {
    for layer in LAYERS {
        let mut entities = vec![
            entity(0xfa04579d, 0, 1, vec![]),
            entity(0x6f635b0d, 1, 1, vec![]),
            entity(0x6cef8ac7, 2, 1, vec![]),
            entity(0x6ed02538, 3, 1, vec![]),
            entity(0x64e475c2, 4, 1, vec![]),
            entity(0xbd610bc9, 5, 1, vec![]),
            entity(0x826f8b60, 6, 1, vec![]),
            entity(0x28a20571, 7, 1, vec![]),
            entity(0x73924be0, 8, 1, string("swift")),
            entity(0x76a6d327, 9, 1, string("https://t.me")),
            entity(0xbb92ba95, 10, 1, vec![]),
        ];
        let mut parsed = vec![
            json!([0, 1, "mention"]),
            json!([1, 2, "hashtag"]),
            json!([2, 3, "command"]),
            json!([3, 4, "url"]),
            json!([4, 5, "email"]),
            json!([5, 6, "bold"]),
            json!([6, 7, "italic"]),
            json!([7, 8, "code"]),
            json!([8, 9, "pre", "swift"]),
            json!([9, 10, "textUrl", "https://t.me"]),
        ];
        if layer >= 101 {
            entities.push(entity(0xbf0693d4, 11, 1, vec![]));
            entities.push(entity(0x9c4e7e8b, 12, 1, vec![]));
            entities.push(entity(0x020df5d0, 13, 1, vec![]));
            parsed.push(json!([11, 12, "strike"]));
            parsed.push(json!([12, 13, "underline"]));
            parsed.push(json!([13, 14, "quote", false]));
        }
        if layer >= 144 {
            entities.push(entity(0x32ca960f, 14, 1, vec![]));
            entities.push(entity(0xc8cf05f8, 15, 2, long(42)));
            parsed.push(json!([14, 15, "spoiler"]));
            parsed.push(json!([15, 17, "emoji", false, 42]));
        }
        let messages = vec![
            Message {
                text: "styled",
                entities: Some(entities),
                via: Some("bot"),
                flags: 1 << 5,
                ttl: 120,
                ..Message::default()
            },
            Message {
                text: "reply",
                via: Some(""),
                reply: Some(500),
                ttl: -1,
                ..Message::default()
            },
            Message {
                text: "lost reply",
                reply: Some(999),
                entities: Some(vec![]),
                ..Message::default()
            },
            Message {
                media: Some(photo(&[], "")),
                group: Some(4242),
                ..Message::default()
            },
            Message {
                media: Some(document(layer, &[], "a/b", &[], "")),
                group: Some(4243),
                reply: Some(501),
                ..Message::default()
            },
            Message {
                text: "nothing to group",
                group: Some(4244),
                ..Message::default()
            },
            Message {
                media: Some(words(&[0x089f5c4a])),
                group: Some(4245),
                ..Message::default()
            },
            Message {
                media: Some([words(&[0xe50511d8]), string("u")].concat()),
                group: Some(4246),
                ..Message::default()
            },
        ];
        let results = run(layer, send(layer, messages, &[3, 4]));

        let mut styled = expected(layer, 0, "styled");
        styled["attrs"] = json!([
            ["entities", parsed],
            ["via", "bot", null],
            ["notify", 1],
            ["autoremove", 120, null]
        ]);
        styled["tags"] = json!(8);
        let mut reply = expected(layer, 1, "reply");
        attribute(&mut reply, json!(["reply", [2, 0]]));
        let mut lost = expected(layer, 2, "lost reply");
        lost["attrs"] = json!([["entities", []]]);
        let mut grouped_photo = expected(layer, 3, "");
        grouped_photo["tags"] = json!(257);
        grouped_photo["media"] = json!([image(3, None)]);
        let mut grouped_file = expected(layer, 4, "");
        attribute(&mut grouped_file, json!(["reply", [2, 1]]));
        grouped_file["tags"] = json!(2);
        grouped_file["media"] = json!([file(4, "a/b", 3000, json!([]), json!([]))]);
        if layer > 46 {
            grouped_photo["group"] = json!(4242);
            grouped_file["group"] = json!(4243);
        }
        let mut webpage = expected(layer, 7, "");
        webpage["media"] = json!([["webpage", 13, 0, "u"]]);
        assert_eq!(
            results[1]["messages"],
            json!([
                styled,
                reply,
                lost,
                grouped_photo,
                grouped_file,
                expected(layer, 5, "nothing to group"),
                expected(layer, 6, ""),
                webpage
            ]),
            "layer {layer}"
        );
    }
}

#[test]
fn every_layer_keeps_screenshot_and_timer_notices_and_consumes_other_service_actions() {
    for layer in LAYERS {
        let longs = |values: &[i64]| vector(&values.iter().map(|x| long(*x)).collect::<Vec<_>>());
        let actions: Vec<Bytes> = vec![
            [words(&[0x65614304]), longs(&[999])].concat(),
            words(&[0x6719e45c]),
            [words(&[0x0c4f40be]), longs(&[999])].concat(),
            [words(&[0x8ac1f475]), longs(&[999])].concat(),
            [words(&[0xa1733aec]), int(30)].concat(),
            [words(&[0x511110b0]), int(-1), int(-1)].concat(),
            [words(&[0xdd05ec6b]), long(6)].concat(),
            words(&[0xa82fdd63]),
            words(&[0xccb27641, 0x16bf744e]),
            [words(&[0xf3048883]), int(144)].concat(),
            [words(&[0xec2e0b9b]), long(5), long(1234)].concat(),
            [words(&[0x6fe1735b]), long(8), bytes(&[6; 16]), long(1)].concat(),
            [words(&[0xf3c9611b]), long(7), bytes(&[5; 16])].concat(),
        ];
        let ops: Vec<Value> = actions
            .into_iter()
            .enumerate()
            .map(|(index, action)| {
                let index = index as i64;
                let body = [words(&[0x73164160]), long(500 + index), action].concat();
                json!({"layer": layer, "date": 100 + index, "body": hex(&body), "seq": [0, index]})
            })
            .collect();
        let mut accepted = chat();
        accepted["rekey"] = json!({"id": 5, "data": "accepted", "key": "07*256", "fp": 1234});
        let results = run_chat(
            accepted,
            layer,
            vec![json!({"do": "add", "ops": ops}), json!({"do": "process"})],
        );
        assert_eq!(results[0]["added"], json!([503, 504]), "layer {layer}");
        let notice = |index: i64, media: Value| {
            json!({"id": [2, index], "guid": 500 + index, "date": 100 + index, "flags": 4,
                "text": "", "from": 4000, "media": [media]})
        };
        assert_eq!(
            results[1]["messages"],
            json!([
                notice(3, json!(["screenshot"])),
                notice(4, json!(["timeout", 30]))
            ])
        );
        assert_eq!(results[1]["incoming"], json!([]));
        assert_eq!(
            results[1]["outgoing"],
            json!([
                [0, 1, "noop", 144],
                [1, 2, "pfsAccept", 144, 7, "05*16", 256]
            ]),
            "layer {layer}"
        );
        assert_eq!(results[1]["state"]["rekey"], json!([7, "accepting"]));
        assert_eq!(results[1]["state"]["keys"], json!([[1234, "07*256", 0, 0]]));
    }
}
