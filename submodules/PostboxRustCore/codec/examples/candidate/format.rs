use postbox_codec::coding::{CodableError, Object, Raw, Reader, Writer};
use postbox_codec::ids::PeerId;
use postbox_codec::json::Json;
use postbox_codec::keys::{self, Native, Part};
use postbox_codec::{hash32, type_hash};

use crate::codable::{base64, base64_bytes};
use crate::{all, bytes, f64, hex, i32, i64, text};

const LEAF: i32 = type_hash("P3FmtLeaf");
const INNER: i32 = type_hash("P3FmtCodableInner");

pub fn answer(operation: &[Json]) -> Vec<Json> {
    let rest = &operation[1..];
    match text(&operation[0]) {
        "coding_all_tags_encode" => vec![hex(every_kind()).into(), LEAF.into()],
        "coding_all_tags_decode" => read_every_kind(&bytes(&rest[0])).unwrap(),
        "coding_edges_encode" => vec![hex(edges()).into()],
        "coding_edges_decode" => read_edges(&bytes(&rest[0])).unwrap(),
        "coding_root_and_murmur" => root_and_hashes(),
        "coding_adapted_roundtrip" => adapted(&bytes(&rest[0]), &bytes(&rest[1]), &bytes(&rest[2])),
        "vbkey_endianness_and_ops" => key_parts(),
        other => panic!("unknown format operation {other}"),
    }
}

fn written(write: impl FnOnce(&mut Writer)) -> Vec<u8> {
    let mut writer = Writer::new();
    write(&mut writer);
    writer.finish().unwrap()
}

fn leaf(number: i32, name: &str) -> impl FnOnce(&mut Writer) + '_ {
    move |writer| {
        writer.i32("k", number);
        writer.str("v", name);
    }
}

fn read_leaf(object: Object) -> Vec<Json> {
    let mut reader = object.reader();
    vec![reader.i32("k").unwrap_or(0).into(), reader.str("v").unwrap_or("").into()]
}

fn every_kind() -> Vec<u8> {
    written(|writer| {
        writer.i32("i32", -1_234_567);
        writer.i64("i64", -9_000_000_000_000_000_001);
        writer.bool("bt", true);
        writer.bool("bf", false);
        writer.f64("dbl", 3.25);
        writer.str("str", "héllo");
        writer.object("obj", LEAF, leaf(7, "ok"));
        writer.i32s("i32a", &[-1, 0, 42]);
        writer.i64s("i64a", &[-2, 99]);
        writer.objects("obja", |items| {
            items.push(LEAF, leaf(1, "a"));
            items.push(LEAF, leaf(2, "b"));
        });
        writer.dictionary("dict", |entries| {
            entries.push(
                LEAF,
                LEAF,
                |writer, is_key| if is_key { leaf(10, "dk")(writer) } else { leaf(20, "dv")(writer) },
            );
        });
        writer.bytes("bin", &[0xde, 0xad, 0xbe, 0xef]);
        writer.nil("nil");
        writer.strings("stra", &["x", "", "é"]);
        writer.byte_arrays("bina", &[&[1, 2][..], &[]]);
    })
}

fn read_every_kind(data: &[u8]) -> Option<Vec<Json>> {
    let mut reader = Reader::new(data);
    Some(vec![
        reader.i32("i32")?.into(),
        reader.i64("i64")?.into(),
        reader.bool("bt")?.into(),
        reader.bool("bf")?.into(),
        f64(reader.f64("dbl")?),
        reader.str("str")?.into(),
        read_leaf(reader.object("obj").filter(|object| object.hash == LEAF)?).into(),
        reader.i32s("i32a")?.collect::<Vec<_>>().into(),
        reader.i64s("i64a")?.collect::<Vec<_>>().into(),
        reader.objects("obja")?.map(read_leaf).collect::<Vec<_>>().into(),
        reader.dictionary("dict")?.next().map(|(key, value)| [read_leaf(key), read_leaf(value)].concat())?.into(),
        hex(reader.bytes("bin")?).into(),
        reader.is_nil("nil").into(),
        reader.strings("stra")?.into(),
        reader.byte_arrays("bina")?.into_iter().map(hex).collect::<Vec<_>>().into(),
    ])
}

fn edges() -> Vec<u8> {
    written(|writer| {
        writer.str("empty", "");
        writer.str("bom", "\u{feff}bom");
        writer.str("nul", "a\0b\0");
        writer.str("utf8", "é😀");
        writer.i32("i32min", i32::MIN);
        writer.i32("i32max", i32::MAX);
        writer.i64("i64min", i64::MIN);
        writer.i64("i64max", i64::MAX);
        writer.f64("negz", -0.0);
        writer.f64("pinf", f64::INFINITY);
        writer.f64("ninf", f64::NEG_INFINITY);
        writer.f64("sub", f64::from_bits(1));
        writer.f64("qnan", f64::from_bits(0x7ff8_0000_0000_0000));
        writer.i32s("ei32a", &[]);
        writer.i64s("ei64a", &[]);
        writer.strings("estra", &[""; 0]);
        writer.byte_arrays("ebina", &[[]; 0]);
        writer.objects("eobja", |_| {});
        writer.dictionary("edict", |_| {});
        writer.bytes("ebin", &[]);
        writer.i32("", 9);
    })
}

fn read_edges(data: &[u8]) -> Option<Vec<Json>> {
    let mut reader = Reader::new(data);
    let mut answers: Vec<Json> = vec![
        reader.str("empty")?.into(),
        hex(reader.str("bom")?).into(),
        hex(reader.str("nul")?).into(),
        reader.str("utf8")?.into(),
        reader.i32("i32min")?.into(),
        reader.i32("i32max")?.into(),
        reader.i64("i64min")?.into(),
        reader.i64("i64max")?.into(),
    ];
    for key in ["negz", "pinf", "ninf", "sub"] {
        answers.push(format!("{:016x}", reader.f64(key)?.to_bits()).into());
    }
    let not_a_number = reader.f64("qnan")?;
    answers.extend([not_a_number.is_nan().into(), format!("{:016x}", not_a_number.to_bits()).into()]);
    let counts = [
        reader.i32s("ei32a")?.len(),
        reader.i64s("ei64a")?.len(),
        reader.strings("estra")?.len(),
        reader.byte_arrays("ebina")?.len(),
        reader.objects("eobja")?.len(),
        reader.dictionary("edict")?.count(),
        reader.bytes("ebin")?.len(),
    ];
    answers.extend(counts.map(Json::from));
    answers.push(reader.i32("")?.into());
    Some(answers)
}

fn root_and_hashes() -> Vec<Json> {
    let root = written(|writer| writer.object("_", LEAF, leaf(55, "root")));
    let names = ["", "a", "ab", "abc", "abcd", "abcde", "FixturePeer", "P3FmtLeaf"];
    let hashes: Vec<i32> = names.iter().map(|name| hash32(name.as_bytes())).collect();
    let decoded = Reader::new(&root).object("_").filter(|object| object.hash == LEAF).map(read_leaf).unwrap();
    [hex(&root).into(), hashes.into()].into_iter().chain(decoded).collect()
}

struct Inner {
    code: i32,
    label: String,
}

impl Inner {
    fn new(code: i32, label: &str) -> Inner {
        Inner { code, label: label.into() }
    }

    fn write(&self, writer: &mut Writer) {
        writer.i32("code", self.code);
        writer.str("label", &self.label);
    }

    fn read(object: Object) -> Result<Inner, CodableError> {
        let mut reader = object.reader();
        Ok(Inner::new(reader.required("code", Reader::i32)?, reader.required("label", Reader::str)?))
    }

    fn to_json(&self) -> Json {
        Json::map([("code", self.code.into()), ("label", self.label.as_str().into())])
    }

    fn fields(&self) -> Json {
        Json::List(vec![self.code.into(), self.label.as_str().into()])
    }

    fn from_json(json: &Json) -> Inner {
        Inner::new(i32(json.get("code").unwrap()), text(json.get("label").unwrap()))
    }
}

struct Model {
    i32: i32,
    i64: i64,
    flag: bool,
    double: f64,
    text: String,
    data: Vec<u8>,
    i32s: Vec<i32>,
    i64s: Vec<i64>,
    texts: Vec<String>,
    blobs: Vec<Vec<u8>>,
    nested: Inner,
    items: Vec<Inner>,
    empty: Vec<i32>,
}

impl Model {
    fn sample() -> Model {
        Model {
            i32: -7,
            i64: 1_234_567_890_123,
            flag: true,
            double: -12.5,
            text: "\u{feff}hi".into(),
            data: vec![0xaa, 0xbb, 0xcc],
            i32s: vec![1, -2],
            i64s: vec![100, -200],
            texts: vec!["one".into(), "two".into()],
            blobs: vec![vec![0x10], vec![0x20, 0x30]],
            nested: Inner::new(42, "in"),
            items: vec![Inner::new(1, "x")],
            empty: vec![],
        }
    }

    fn write(&self, writer: &mut Writer) {
        writer.i32("i32", self.i32);
        writer.i64("i64", self.i64);
        writer.bool("flag", self.flag);
        writer.f64("dbl", self.double);
        writer.str("str", &self.text);
        writer.bytes("data", &self.data);
        writer.i32s("i32s", &self.i32s);
        writer.i64s("i64s", &self.i64s);
        writer.strings("strs", &self.texts);
        writer.byte_arrays("blobs", &self.blobs);
        writer.object("nested", INNER, |writer| self.nested.write(writer));
        writer.objects("items", |items| {
            self.items.iter().for_each(|item| items.push(INNER, |writer| item.write(writer)));
        });
        writer.i32s("emptyArr", &self.empty);
    }

    fn read(data: &[u8]) -> Result<Model, CodableError> {
        let mut reader = Reader::new(data);
        Ok(Model {
            i32: reader.required("i32", Reader::i32)?,
            i64: reader.required("i64", Reader::i64)?,
            flag: reader.required("flag", Reader::bool)?,
            double: reader.required("dbl", Reader::f64)?,
            text: reader.required("str", Reader::str)?.into(),
            data: reader.coded("data", Raw::bytes)?.into(),
            i32s: reader.coded("i32s", Raw::i32s)?.collect(),
            i64s: reader.coded("i64s", Raw::i64s)?.collect(),
            texts: reader.coded("strs", Raw::strings)?.into_iter().map(String::from).collect(),
            blobs: reader.coded("blobs", Raw::byte_arrays)?.into_iter().map(Vec::from).collect(),
            nested: Inner::read(reader.coded("nested", Raw::object)?)?,
            items: reader.coded("items", Raw::objects)?.map(Inner::read).collect::<Result<_, _>>()?,
            empty: reader.coded("emptyArr", Raw::i32s)?.collect(),
        })
    }

    fn to_json(&self) -> Json {
        Json::map([
            ("i32", self.i32.into()),
            ("i64", self.i64.into()),
            ("flag", self.flag.into()),
            ("dbl", f64(self.double)),
            ("str", self.text.as_str().into()),
            ("data", base64(&self.data).into()),
            ("i32s", self.i32s.clone().into()),
            ("i64s", self.i64s.clone().into()),
            ("strs", self.texts.clone().into()),
            ("blobs", self.blobs.iter().map(base64).collect::<Vec<_>>().into()),
            ("nested", self.nested.to_json()),
            ("items", self.items.iter().map(Inner::to_json).collect::<Vec<_>>().into()),
            ("emptyArr", self.empty.clone().into()),
        ])
    }

    fn fields(&self) -> Json {
        Json::List(vec![
            self.i32.into(),
            self.i64.into(),
            self.flag.into(),
            f64(self.double),
            self.text.as_str().into(),
            hex(&self.data).into(),
            self.i32s.clone().into(),
            self.i64s.clone().into(),
            self.texts.clone().into(),
            self.blobs.iter().map(hex).collect::<Vec<_>>().into(),
            self.nested.fields(),
            Json::List(self.items.iter().map(Inner::fields).collect()),
            self.empty.clone().into(),
        ])
    }

    fn from_json(json: &Json) -> Model {
        let field = |key: &str| json.get(key).unwrap();
        Model {
            i32: i32(field("i32")),
            i64: i64(field("i64")),
            flag: field("flag").as_bool().unwrap(),
            double: field("dbl").as_f64().unwrap(),
            text: text(field("str")).into(),
            data: base64_bytes(text(field("data"))),
            i32s: all(field("i32s"), i32),
            i64s: all(field("i64s"), i64),
            texts: all(field("strs"), |item| text(item).into()),
            blobs: all(field("blobs"), |item| base64_bytes(text(item))),
            nested: Inner::from_json(field("nested")),
            items: all(field("items"), Inner::from_json),
            empty: all(field("emptyArr"), i32),
        }
    }
}

fn adapted(model_data: &[u8], nil_data: &[u8], map_data: &[u8]) -> Vec<Json> {
    let decoded = Model::read(model_data).unwrap();
    let from_json = Model::from_json(&Json::parse(&decoded.to_json().to_string()).unwrap());
    let nil = written(|writer| {
        writer.i32("present", 5);
        writer.nil("absent");
    });
    let mut reader = Reader::new(nil_data);
    let present = reader.required("present", Reader::i32).unwrap();
    let absent = if reader.is_nil("absent") { None } else { reader.i32("absent") };
    let pair = (Inner::new(3, "k"), Inner::new(4, "v"));
    let map = written(|writer| {
        writer.codable(|writer| {
            writer.dictionary("map", |entries| {
                entries.push(INNER, INNER, |writer, is_key| if is_key { &pair.0 } else { &pair.1 }.write(writer));
            });
        });
    });
    let pairs = Reader::new(map_data).coded("map", Raw::objects).unwrap().pairs();
    let read = |object| Inner::read(object).unwrap().fields();
    vec![
        hex(written(|writer| writer.codable(|writer| Model::sample().write(writer)))).into(),
        decoded.fields(),
        from_json.fields(),
        hex(nil).into(),
        Json::List(vec![present.into(), absent.into()]),
        hex(map).into(),
        Json::List(pairs.map(|(key, value)| Json::List(vec![read(key), read(value)])).collect()),
    ]
}

fn part<T: Part>(value: T) -> Vec<u8> {
    let mut bytes = vec![0; T::SIZE];
    value.put(&mut bytes);
    bytes
}

fn key_parts() -> Vec<Json> {
    let key = [
        part(-5i8),
        part(0xfeu8),
        part(Native(0x1234)),
        part(-0x0102_0304),
        part(0x89ab_cdefu32),
        part(0x0102_0304_0506_0708i64),
        vec![0xaa, 0xbb, 0xcc],
    ]
    .concat();
    let base = [0x01, 0xff];
    let mut reversed = base;
    reversed.reverse();
    let peers = [(0, 12345), (1, 67890), (2, 0x1_0000_0005), (3, -42), (7, 0)];
    vec![
        hex(key).into(),
        hex(keys::successor(base)).into(),
        hex(keys::predecessor(&[0x01, 0x00])).into(),
        hex(keys::predecessor(&[0x00, 0x00])).into(),
        hex(reversed).into(),
        peers.map(|(namespace, id)| PeerId::new(namespace, id).unwrap().to_i64()).to_vec().into(),
    ]
}
