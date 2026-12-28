use serde_json::{json, Value};

pub type Bytes = Vec<u8>;
pub const FINGERPRINT: i64 = 0x0102_0304_0506_0708;
pub const VECTOR: u32 = 0x1cb5_c415;
pub const SERVICE: &str = "messages.sendEncryptedService";
pub const TEXT: &str = "messages.sendEncrypted";
pub const FILE: &str = "messages.sendEncryptedFile";

pub fn words(parts: &[u32]) -> Bytes {
    parts.iter().flat_map(|x| x.to_le_bytes()).collect()
}
pub fn long(value: i64) -> Bytes {
    value.to_le_bytes().to_vec()
}
pub fn tl_bytes(data: &[u8]) -> Bytes {
    assert!(data.len() < 254);
    let mut out = vec![data.len() as u8];
    out.extend_from_slice(data);
    out.resize((out.len() + 3) & !3, 0);
    out
}
pub fn text(value: &str) -> Bytes {
    tl_bytes(value.as_bytes())
}
pub fn hex(data: &[u8]) -> String {
    data.iter().map(|x| format!("{x:02x}")).collect()
}
pub fn vector(items: &[Bytes]) -> Bytes {
    [words(&[VECTOR, items.len() as u32]), items.concat()].concat()
}
pub fn chat(layer: i32) -> Value {
    json!({"state":"sequence","layer":layer,"keys":[[FINGERPRINT, 9, 0, 0]],"timeout":null})
}
pub fn basic() -> Value {
    json!({"state":"basic","keys":[[FINGERPRINT, 9, null, 0]],"timeout":null})
}
pub fn message(gid: i64, body: &str) -> Value {
    json!({"gid":gid,"time":1000,"text":body,"attributes":[],"media":null,"grouping":null,
        "forward":false,"stored":false})
}
pub fn with(mut value: Value, key: &str, field: Value) -> Value {
    value[key] = field;
    value
}
pub fn send(index: i64, layer: i32) -> Value {
    json!({"message":index,"layer":layer,"file":null,"delivered":false})
}
pub fn input(chat: Value, messages: Value, ops: Value, replies: Vec<Value>) -> Value {
    json!({"chat":chat,"messages":messages,"ops":ops,"replies":replies})
}
pub fn sent_at(date: u32) -> Value {
    json!({"ok":hex(&words(&[0x560f_8935, date]))})
}
pub fn sent_file(date: u32, id: i64) -> Value {
    json!({"ok":hex(&[words(&[0x9493_ff32, date, 0xa800_8cd8]), long(id), long(id + 1), long(4096), words(&[4, 77])].concat())})
}
pub fn head(method: &str, flags: u32, random_id: i64) -> String {
    let mut out = match method {
        SERVICE => words(&[0x32d4_39a4]),
        TEXT => words(&[0x44fa_7a15, flags]),
        _ => words(&[0x5559_481d, flags]),
    };
    out.extend(words(&[0xf141_b5e1, 7]));
    out.extend(long(4007));
    out.extend(long(random_id));
    hex(&out)
}
pub fn layered(layer: i32, index: i32, body: Bytes) -> String {
    hex(&[
        words(&[0x1be3_1789]),
        tl_bytes(&[0; 15]),
        words(&[layer as u32, 0, (index * 2 + 1) as u32]),
        body,
    ]
    .concat())
}
pub fn layer8(random_id: i64, body: &str, media: Bytes) -> String {
    hex(&[
        words(&[0x1f81_4f1f]),
        long(random_id),
        tl_bytes(&[0; 15]),
        text(body),
        media,
    ]
    .concat())
}
pub struct Body<'a> {
    pub flags: u32,
    pub random_id: i64,
    pub ttl: u32,
    pub message: &'a str,
    pub media: Option<Bytes>,
    pub entities: Option<Vec<Bytes>>,
    pub via: Option<&'a str>,
    pub reply: Option<i64>,
    pub group: Option<i64>,
}
pub fn body(random_id: i64, message: &str) -> Body<'_> {
    Body {
        flags: 0,
        random_id,
        ttl: 0,
        message,
        media: None,
        entities: None,
        via: None,
        reply: None,
        group: None,
    }
}
impl Body<'_> {
    pub fn bytes(&self, layer: i32) -> Bytes {
        let constructor = if layer == 46 {
            0x36b0_91de
        } else {
            0x91cc_4674
        };
        let mut out = words(&[constructor, self.flags]);
        out.extend(long(self.random_id));
        out.extend(words(&[self.ttl]));
        out.extend(text(self.message));
        if let Some(media) = &self.media {
            out.extend(media);
        }
        if let Some(entities) = &self.entities {
            out.extend(vector(entities));
        }
        if let Some(via) = self.via {
            out.extend(text(via));
        }
        if let Some(reply) = self.reply {
            out.extend(long(reply));
        }
        if let Some(group) = self.group {
            out.extend(long(group));
        }
        out
    }
}
pub fn packet(method: &str, flags: u32, random_id: i64, plain: String, tail: Bytes) -> Value {
    json!({"method":method,"head":head(method, flags, random_id),"plain":plain,"tail":hex(&tail)})
}
pub fn run_suite(suite: &str, inputs: &[Value]) -> Vec<Value> {
    let mut outputs = crate::common::batch(suite, inputs);
    for output in &mut outputs {
        for item in output["sent"].as_array_mut().unwrap() {
            let plain = item["plain"].as_str().unwrap().to_string();
            let offset = if plain.starts_with("8917e31b") {
                Some(5)
            } else if plain.starts_with("1f4f811f") || plain.starts_with("7d3248aa") {
                Some(13)
            } else {
                None
            };
            if let Some(offset) = offset {
                let mut masked = plain[..2 * offset].to_string();
                masked.push_str(&"00".repeat(15));
                masked.push_str(&plain[2 * offset + 30..]);
                item["plain"] = json!(masked);
            }
        }
    }
    outputs
}

pub fn upload(reference: Value, size: i64) -> Value {
    json!({"ref":reference,"size":size})
}
pub fn key_iv() -> Bytes {
    [tl_bytes(&[0xa1; 32]), tl_bytes(&[0xb2; 32])].concat()
}
