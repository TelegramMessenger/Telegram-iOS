use serde_json::{json, Value};

#[derive(Clone)]
pub enum V {
    Int(i32),
    Long(i64),
    Flag(bool),
    Real(f64),
    Text(String),
    Object(&'static str, Rec),
    Ints(Vec<i32>),
    Longs(Vec<i64>),
    Objects(Vec<(&'static str, Rec)>),
    Pairs(Vec<(Item, Item)>),
    Data(Vec<u8>),
    Nil,
    Texts(Vec<String>),
    Datas(Vec<Vec<u8>>),
}

pub type Rec = Vec<(&'static str, V)>;
pub type Item = (&'static str, Rec);

pub fn i(x: i32) -> V {
    V::Int(x)
}
pub fn l(x: i64) -> V {
    V::Long(x)
}
pub fn b(x: bool) -> V {
    V::Flag(x)
}
pub fn real(x: f64) -> V {
    V::Real(x)
}
pub fn s(x: &str) -> V {
    V::Text(x.to_owned())
}
pub fn o(kind: &'static str, fields: Rec) -> V {
    V::Object(kind, fields)
}
pub fn ia(x: &[i32]) -> V {
    V::Ints(x.to_vec())
}
pub fn la(x: &[i64]) -> V {
    V::Longs(x.to_vec())
}
pub fn oa(x: Vec<Item>) -> V {
    V::Objects(x)
}
pub fn od(x: Vec<(Item, Item)>) -> V {
    V::Pairs(x)
}
pub fn d(x: &[u8]) -> V {
    V::Data(x.to_vec())
}
pub fn sa(x: &[&str]) -> V {
    V::Texts(x.iter().map(|x| (*x).to_owned()).collect())
}
pub fn da(x: &[&[u8]]) -> V {
    V::Datas(x.iter().map(|x| x.to_vec()).collect())
}

pub fn type_hash(name: &str) -> i32 {
    let data = name.as_bytes();
    let mix = |k: u32| {
        k.wrapping_mul(0xcc9e2d51)
            .rotate_left(15)
            .wrapping_mul(0x1b873593)
    };
    let mut h = -137723950i32 as u32;
    let mut blocks = data.chunks_exact(4);
    for block in &mut blocks {
        h ^= mix(u32::from_le_bytes(block.try_into().unwrap()));
        h = h.rotate_left(13).wrapping_mul(5).wrapping_add(0xe6546b64);
    }
    let tail = blocks.remainder();
    if !tail.is_empty() {
        let mut k = 0u32;
        for (n, byte) in tail.iter().enumerate() {
            k ^= (*byte as u32) << (8 * n);
        }
        h ^= mix(k);
    }
    h ^= data.len() as u32;
    h ^= h >> 16;
    h = h.wrapping_mul(0x85ebca6b);
    h ^= h >> 13;
    h = h.wrapping_mul(0xc2b2ae35);
    (h ^ (h >> 16)) as i32
}

fn sized(out: &mut Vec<u8>, data: &[u8]) {
    out.extend_from_slice(&(data.len() as i32).to_le_bytes());
    out.extend_from_slice(data);
}

fn item(out: &mut Vec<u8>, value: &Item) {
    out.extend_from_slice(&type_hash(value.0).to_le_bytes());
    sized(out, &bytes(&value.1));
}

pub fn bytes(record: &Rec) -> Vec<u8> {
    let mut out = vec![];
    for (key, value) in record {
        out.push(key.len() as u8);
        out.extend_from_slice(key.as_bytes());
        let kind = match value {
            V::Int(_) => 0,
            V::Long(_) => 1,
            V::Flag(_) => 2,
            V::Real(_) => 3,
            V::Text(_) => 4,
            V::Object(..) => 5,
            V::Ints(_) => 6,
            V::Longs(_) => 7,
            V::Objects(_) => 8,
            V::Pairs(_) => 9,
            V::Data(_) => 10,
            V::Nil => 11,
            V::Texts(_) => 12,
            V::Datas(_) => 13,
        };
        out.push(kind);
        match value {
            V::Int(x) => out.extend_from_slice(&x.to_le_bytes()),
            V::Long(x) => out.extend_from_slice(&x.to_le_bytes()),
            V::Flag(x) => out.push(*x as u8),
            V::Real(x) => out.extend_from_slice(&x.to_le_bytes()),
            V::Text(x) => sized(&mut out, x.as_bytes()),
            V::Object(kind, fields) => item(&mut out, &(kind, fields.clone())),
            V::Ints(x) => {
                out.extend_from_slice(&(x.len() as i32).to_le_bytes());
                x.iter()
                    .for_each(|x| out.extend_from_slice(&x.to_le_bytes()));
            }
            V::Longs(x) => {
                out.extend_from_slice(&(x.len() as i32).to_le_bytes());
                x.iter()
                    .for_each(|x| out.extend_from_slice(&x.to_le_bytes()));
            }
            V::Objects(x) => {
                out.extend_from_slice(&(x.len() as i32).to_le_bytes());
                x.iter().for_each(|x| item(&mut out, x));
            }
            V::Pairs(x) => {
                out.extend_from_slice(&(x.len() as i32).to_le_bytes());
                for (key, value) in x {
                    item(&mut out, key);
                    item(&mut out, value);
                }
            }
            V::Data(x) => sized(&mut out, x),
            V::Nil => {}
            V::Texts(x) => {
                out.extend_from_slice(&(x.len() as i32).to_le_bytes());
                x.iter().for_each(|x| sized(&mut out, x.as_bytes()));
            }
            V::Datas(x) => {
                out.extend_from_slice(&(x.len() as i32).to_le_bytes());
                x.iter().for_each(|x| sized(&mut out, x));
            }
        }
    }
    out
}

pub fn hex_of(data: &[u8]) -> String {
    data.iter().map(|x| format!("{x:02x}")).collect()
}

pub fn hex(record: &Rec) -> String {
    hex_of(&bytes(record))
}

pub fn hexes(records: &[Rec]) -> Value {
    json!(records.iter().map(hex).collect::<Vec<_>>())
}

pub fn with(record: &Rec, key: &'static str, value: V) -> Rec {
    let mut out = record.clone();
    match out.iter_mut().find(|x| x.0 == key) {
        Some(slot) => slot.1 = value,
        None => out.push((key, value)),
    }
    out
}

pub fn without(record: &Rec, keys: &[&str]) -> Rec {
    record
        .iter()
        .filter(|x| !keys.contains(&x.0))
        .cloned()
        .collect()
}

pub fn observe(suite: &str, kind: &str, records: &[Rec], want: &[&str]) -> Value {
    let input = json!({"type":kind,"records":hexes(records),"want":want});
    crate::common::invoke(suite, input)
}

pub fn tables(suite: &str, kind: &str, tables: &[&str]) -> Value {
    let input = json!({"type":kind,"tables":tables});
    crate::common::invoke(suite, input)["tables"].clone()
}

pub const EMPTY_TABLE: &str = "080000000400040004000000";

pub fn union_without_value(kind: u8) -> String {
    format!("0c000000060008000400000008000000{kind:02x}000000")
}

pub fn media_id(namespace: i32, id: i64) -> V {
    d(&[namespace.to_le_bytes().to_vec(), id.to_le_bytes().to_vec()].concat())
}

pub fn file_record(id: i64) -> Rec {
    vec![
        ("i", media_id(5, id)),
        ("prf", V::Nil),
        ("r", o("EmptyMediaResource", vec![])),
        ("pr", oa(vec![])),
        ("vr", oa(vec![])),
        ("cv", V::Nil),
        ("itd", V::Nil),
        ("mt", s("a/b")),
        ("s64", V::Nil),
        ("at", oa(vec![])),
        ("arep", oa(vec![])),
    ]
}

pub fn image_record(id: i64) -> Rec {
    vec![
        ("i", media_id(0, id)),
        ("r", oa(vec![])),
        ("vr", oa(vec![])),
        ("itd", V::Nil),
        ("em", V::Nil),
        ("rf", V::Nil),
        ("prf", V::Nil),
        ("fl", i(0)),
        ("vid", V::Nil),
    ]
}

pub fn root(kind: &'static str, record: Rec) -> String {
    hex(&vec![("_", o(kind, record))])
}

pub fn base64(data: &[u8]) -> String {
    const ALPHABET: &[u8] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let mut out = String::new();
    for chunk in data.chunks(3) {
        let bits = (0..3).fold(0u32, |acc, n| {
            acc << 8 | chunk.get(n).copied().unwrap_or(0) as u32
        });
        for n in 0..4 {
            out.push(if n <= chunk.len() {
                ALPHABET[(bits >> (18 - 6 * n) & 63) as usize] as char
            } else {
                '='
            });
        }
    }
    out
}
