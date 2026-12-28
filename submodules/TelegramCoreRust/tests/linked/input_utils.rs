use crate::common::batch;
use serde_json::{json, Value};

const SEND_KINDS: u32 = 66_584_904;
const STICKERS: u32 = 8;
const REACTIONS: u32 = 1 << 27;
const POST_MESSAGES: u32 = 1 << 1;

fn check(inputs: Vec<Value>, expected: Vec<Value>) {
    super::require_linked_backend();
    let results = batch("linked-input_utils", &inputs);
    assert_eq!(results, expected);
}

fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|byte| format!("{byte:02x}")).collect()
}

fn int(value: i32) -> Vec<u8> {
    value.to_le_bytes().to_vec()
}

fn constructor(value: u32) -> Vec<u8> {
    value.to_le_bytes().to_vec()
}

fn long(value: i64) -> Vec<u8> {
    value.to_le_bytes().to_vec()
}

fn tl_bytes(value: &[u8]) -> Vec<u8> {
    let mut output = Vec::new();
    if value.len() < 254 {
        output.push(value.len() as u8);
    } else {
        output.push(254);
        output.extend_from_slice(&(value.len() as u32).to_le_bytes()[..3]);
    }
    output.extend_from_slice(value);
    while output.len() % 4 != 0 {
        output.push(0);
    }
    output
}

fn vector(items: &[Vec<u8>]) -> Vec<u8> {
    let mut output = constructor(0x1cb5c415);
    output.extend(int(items.len() as i32));
    for item in items {
        output.extend_from_slice(item);
    }
    output
}

fn photo(id: i64) -> Vec<u8> {
    let small = [
        constructor(0x75c78e60),
        tl_bytes(b"m"),
        int(320),
        int(240),
        int(1000),
    ]
    .concat();
    let progressive = [
        constructor(0xfa3efb95),
        tl_bytes(b"x"),
        int(800),
        int(600),
        vector(&[int(10), int(20), int(30)]),
    ]
    .concat();
    [
        constructor(0xfb197a65),
        int(0),
        long(id),
        long(5),
        tl_bytes(&[1, 2, 3]),
        int(100),
        vector(&[small, progressive]),
        int(2),
    ]
    .concat()
}

fn document(id: i64) -> Vec<u8> {
    [
        constructor(0x8fd4c4d8),
        int(0),
        long(id),
        long(5),
        tl_bytes(&[1]),
        int(100),
        tl_bytes(b"text/plain"),
        long(42),
        int(2),
        vector(&[]),
    ]
    .concat()
}

fn crc32(data: &[u8]) -> u32 {
    let mut value = u32::MAX;
    for byte in data {
        value ^= u32::from(*byte);
        for _ in 0..8 {
            value = (value >> 1) ^ (0xedb8_8320 & (value & 1).wrapping_neg());
        }
    }
    !value
}

fn gzip_packed(data: &[u8]) -> Vec<u8> {
    let mut stream = vec![0x1f, 0x8b, 8, 0, 0, 0, 0, 0, 0, 3, 1];
    stream.extend((data.len() as u16).to_le_bytes());
    stream.extend((!(data.len() as u16)).to_le_bytes());
    stream.extend_from_slice(data);
    stream.extend(crc32(data).to_le_bytes());
    stream.extend((data.len() as u32).to_le_bytes());
    [constructor(0x3072cfa1), tl_bytes(&stream)].concat()
}

fn parse(bytes: Vec<u8>) -> Value {
    json!({"op":"parseMedia","data":hex(&bytes)})
}

fn parsed_photo(id: i64) -> Value {
    json!({"kind":"image","id":[0,id],
        "representations":[[320,240,[]],[800,600,[10,20,30]]],"progressive":[800,600]})
}

#[test]
fn send_and_reaction_rights_follow_the_peer_kind_role_and_bans() {
    let channel = |fields: Value| {
        let mut peer = json!({"kind":"channel"});
        for (key, value) in fields.as_object().unwrap() {
            peer[key] = value.clone();
        }
        peer
    };
    let peers = json!([
        {"kind":"user","first":"A"},
        {"kind":"user","last":"B"},
        {"kind":"user"},
        {"kind":"user","first":"R","username":"replies"},
        {"kind":"group","role":"member"},
        {"kind":"group","role":"member","defaultBanned":REACTIONS},
        {"kind":"group","role":"creator","defaultBanned":REACTIONS},
        {"kind":"group","role":"admin","defaultBanned":REACTIONS},
        {"kind":"secret","state":"active"},
        {"kind":"secret","state":"handshake"},
        {"kind":"secret","state":"terminated"},
        channel(json!({})),
        channel(json!({"defaultBanned":SEND_KINDS})),
        channel(json!({"banned":SEND_KINDS})),
        channel(json!({"defaultBanned":SEND_KINDS - STICKERS})),
        channel(json!({"defaultBanned":SEND_KINDS | REACTIONS,"admin":0})),
        channel(json!({"banned":REACTIONS,"defaultBanned":REACTIONS,"creator":true})),
        channel(json!({"defaultBanned":REACTIONS})),
        channel(json!({"banned":REACTIONS})),
        channel(json!({"broadcast":true})),
        channel(json!({"broadcast":true,"admin":POST_MESSAGES})),
        channel(json!({"broadcast":true,"admin":0})),
        channel(json!({"broadcast":true,"creator":true})),
        {"kind":"community"},
    ]);
    let all = json!([true, true, true, true]);
    let none = json!([false, false, false, false]);
    check(
        vec![json!({"op":"peers","peers":peers})],
        vec![json!([
            all,
            all,
            none,
            [false, false, true, true],
            all,
            [true, true, false, true],
            all,
            all,
            all,
            none,
            none,
            all,
            [false, true, true, true],
            [false, false, true, true],
            all,
            all,
            all,
            [true, true, false, true],
            [true, true, false, false],
            [false, false, true, true],
            all,
            [false, false, true, true],
            all,
            none,
        ])],
    );
}

#[test]
fn engine_coding_writes_keyed_postbox_values_and_reads_them_in_any_order() {
    let name = "046e616d650402000000".to_owned() + "6162";
    let count = "05636f756e7400feffffff".to_owned();
    let flag = "04666c61670201".to_owned();
    let big = "036269670100f2052a01000000".to_owned();
    check(
        vec![
            json!({"op":"encode","name":"ab","count":-2,"flag":true,"big":5_000_000_000_i64}),
            json!({"op":"decode","data":format!("{big}{flag}{count}{name}")}),
        ],
        vec![
            json!(format!("{name}{count}{flag}{big}")),
            json!({"name":"ab","count":-2,"flag":true,"big":5_000_000_000_i64}),
        ],
    );
}

#[test]
fn resource_data_is_returned_only_when_complete_readable_and_decryptable() {
    let resource = |content: Value, complete: bool, secure: bool| json!({"op":"resource","content":content,"complete":complete,"secure":secure,"offset":1,"size":1});
    check(
        vec![
            resource(json!("0a0b0c"), false, false),
            resource(json!("0a0b0c"), true, false),
            resource(Value::Null, true, false),
            resource(json!("0a0b0c"), true, true),
        ],
        vec![Value::Null, json!("0a0b0c"), Value::Null, Value::Null],
    );
}

#[test]
fn early_values_stop_at_the_first_published_value() {
    let early =
        |initial: Value, steps: Value| json!({"op":"early","initial":initial,"steps":steps});
    check(
        vec![
            early(
                Value::Null,
                json!([
                    ["early", 1],
                    ["published", 2],
                    ["early", 3],
                    ["published", 4],
                    ["completePublished"]
                ]),
            ),
            early(
                Value::Null,
                json!([["completeEarly"], ["published", 5], ["dispose"]]),
            ),
            early(json!(9), json!([["published", 10], ["dispose"]])),
            early(
                Value::Null,
                json!([["early", 1], ["dispose"], ["early", 2], ["published", 3]]),
            ),
        ],
        vec![
            json!([
                "subscribe published",
                "subscribe early",
                "> early 1",
                "next 1",
                "> published 2",
                "next 2",
                "dispose early",
                "> early 3",
                "> published 4",
                "next 4",
                "> completePublished",
                "completed",
                "dispose published"
            ]),
            json!([
                "subscribe published",
                "subscribe early",
                "> completeEarly",
                "dispose early",
                "> published 5",
                "next 5",
                "> dispose",
                "dispose published"
            ]),
            json!([
                "subscribe published",
                "next 9",
                "> published 10",
                "next 10",
                "> dispose",
                "dispose published"
            ]),
            json!([
                "subscribe published",
                "subscribe early",
                "> early 1",
                "next 1",
                "> dispose",
                "dispose early",
                "dispose published",
                "> early 2",
                "> published 3"
            ]),
        ],
    );
}

#[test]
fn flat_buffer_identifiers_digests_tags_and_memory_buffers_keep_their_values() {
    let bytes = "01020304";
    let written = "ee020304";
    check(
        vec![
            json!({"op":"flat","peer":[2,5_000_000_000_i64],"media":[5,-7],"dimensions":[640,480],"collection":[1,-9]}),
            json!({"op":"md5","data":"616263"}),
            json!({"op":"md5","data":""}),
            json!({"op":"tags","types":[null,0,1,2,3,4,6,7,8,9]}),
            json!({"op":"buffers","data":bytes}),
        ],
        vec![
            json!({
                "objects":[[2,5_000_000_000_i64],[5,-7],[640,480],[1,-9]],
                "values":[[2,5_000_000_000_i64],[5,-7],[640,480],[1,-9]],
                "missing":{"file":"F.swift","line":17}
            }),
            json!("900150983cd24fb0d6963f7d28e17f72"),
            json!("d41d8cd98f00b204e9800998ecf8427e"),
            json!([
                "call",
                "call",
                "image",
                "video",
                "audio",
                "file",
                "stickers",
                "call",
                "voiceMessages",
                "call"
            ]),
            json!({"initial":[bytes,bytes,bytes],"afterWrite":[bytes,written,written,bytes],"length":4}),
        ],
    );
}

#[test]
fn media_flat_buffers_round_trip_images_and_files_and_reject_an_empty_union() {
    let media = |kind: &str, id: i64, checked: bool| json!({"op":"mediaFlat","checked":checked,"media":{"kind":kind,"id":id}});
    let parsed = |value_type: i32, id: Value| {
        json!({"valueType":value_type,"accessorId":id,"parsedId":id,"wrappedId":id,
            "parsedEqual":true,"accessorEqual":true,"wrappedSame":true})
    };
    check(
        vec![
            media("image", 11, true),
            media("file", 12, true),
            media("image", 13, false),
            json!({"op":"mediaFlat","checked":false}),
        ],
        vec![
            parsed(2, json!([0, 11])),
            parsed(1, json!([5, 12])),
            parsed(2, json!([0, 13])),
            json!({"valueType":0,"accessorId":null,"error":"missingRequiredField"}),
        ],
    );
}

#[test]
fn serialized_api_media_is_parsed_plain_or_gzipped_and_other_objects_are_refused() {
    let file = json!({"kind":"file","id":[5,22],"mime":"text/plain","size":42});
    check(
        vec![
            parse(photo(21)),
            parse(document(22)),
            parse(gzip_packed(&photo(23))),
            parse([constructor(0x2331b22d), long(24)].concat()),
            parse([constructor(0x36f8c871), long(25)].concat()),
            parse(constructor(0x997275b5)),
            parse(constructor(0x01020304)),
            parse([constructor(0x3072cfa1), tl_bytes(&[1, 2, 3])].concat()),
            parse(Vec::new()),
        ],
        vec![
            parsed_photo(21),
            file,
            parsed_photo(23),
            Value::Null,
            Value::Null,
            Value::Null,
            Value::Null,
            Value::Null,
            Value::Null,
        ],
    );
}
