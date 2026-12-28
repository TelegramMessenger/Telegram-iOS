use super::wire::*;
use serde_json::{json, Value};

pub const PI: i64 = 5;
pub const GROUP: i64 = (1 << 32) | 7;
pub const CHANNEL: i64 = (2 << 32) | 9;

pub struct Cursor<'a>(&'a [u8]);

impl<'a> Cursor<'a> {
    fn take(&mut self, count: usize) -> &'a [u8] {
        let (head, tail) = self.0.split_at(count);
        self.0 = tail;
        head
    }

    fn int(&mut self) -> i32 {
        i32::from_le_bytes(self.take(4).try_into().unwrap())
    }

    fn sized(&mut self) -> &'a [u8] {
        let count = self.int() as usize;
        self.take(count)
    }

    fn object(&mut self) -> Value {
        let hash = self.int();
        json!([hash, parse(self.sized())])
    }
}

pub fn parse(data: &[u8]) -> Value {
    let mut cursor = Cursor(data);
    let mut out = vec![];
    while !cursor.0.is_empty() {
        let length = cursor.take(1)[0] as usize;
        let key = std::str::from_utf8(cursor.take(length)).unwrap();
        let kind = cursor.take(1)[0];
        let value = match kind {
            0 => json!(cursor.int()),
            1 => json!(i64::from_le_bytes(cursor.take(8).try_into().unwrap())),
            2 => json!(cursor.take(1)[0] != 0),
            4 => json!(std::str::from_utf8(cursor.sized()).unwrap()),
            5 => cursor.object(),
            6 => (0..cursor.int()).map(|_| json!(cursor.int())).collect(),
            7 => (0..cursor.int())
                .map(|_| json!(i64::from_le_bytes(cursor.take(8).try_into().unwrap())))
                .collect(),
            8 => (0..cursor.int()).map(|_| cursor.object()).collect(),
            10 => {
                let data = cursor.sized();
                match serde_json::from_slice::<Value>(data) {
                    Ok(value) if matches!(data.first(), Some(b'{' | b'[')) => {
                        json!({ "json": value })
                    }
                    _ => json!(hex_of(data)),
                }
            }
            11 => Value::Null,
            _ => panic!("unexpected value type {kind}"),
        };
        out.push(json!([key, kind, value]));
    }
    Value::Array(out)
}

pub fn unhex(value: &Value) -> Vec<u8> {
    let text = value.as_str().unwrap();
    (0..text.len())
        .step_by(2)
        .map(|at| u8::from_str_radix(&text[at..at + 2], 16).unwrap())
        .collect()
}

pub fn recode(cases: &[(Rec, Rec)]) -> Vec<Value> {
    super::super::require_linked_backend();
    let inputs: Vec<Rec> = cases.iter().map(|case| case.0.clone()).collect();
    let out = observe(super::SUITE, "action", &inputs, &["bytes", "probe"]);
    for (index, case) in cases.iter().enumerate() {
        assert_eq!(
            parse(&unhex(&out["bytes"][index])),
            parse(&bytes(&case.1)),
            "case {index}"
        );
    }
    out["probe"].as_array().unwrap().clone()
}

pub fn kept(records: &[Rec]) -> Vec<Value> {
    let cases: Vec<(Rec, Rec)> = records.iter().map(|x| (x.clone(), x.clone())).collect();
    recode(&cases)
}

pub fn peers(probes: &[Value]) -> Value {
    probes.iter().map(|x| x["peerIds"].clone()).collect()
}

pub fn action(raw: i32, fields: Rec) -> Rec {
    [vec![("_rawValue", i(raw))], fields].concat()
}

pub fn nils(keys: &[&'static str]) -> Rec {
    keys.iter().map(|key| (*key, V::Nil)).collect()
}

pub fn json_bytes(text: &str) -> V {
    d(text.as_bytes())
}

pub fn entity() -> Item {
    (
        "MessageTextEntity",
        vec![("start", i(1)), ("end", i(4)), ("_rawValue", i(6))],
    )
}

pub fn captioned(present: bool) -> Rec {
    if present {
        vec![("text", s("hi")), ("entities", oa(vec![entity()]))]
    } else {
        nils(&["text", "entities"])
    }
}
