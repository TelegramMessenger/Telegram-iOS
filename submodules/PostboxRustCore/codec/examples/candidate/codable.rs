use postbox_codec::coding::{CodableError, Object, Raw, Reader, Writer};
use postbox_codec::json::Json;
use postbox_codec::type_hash;

use crate::{all, bytes, f64, hex, i32, i64, text};

type Read<T> = Result<T, CodableError>;

const CHUNK: i32 = type_hash("ProbeChunk");
const KEY: i32 = type_hash("ArrayKey");
const ORDINAL_ITEM: i32 = type_hash("CodegapsOrdinalItem");

struct Chunk {
    id: i32,
    data: Vec<u8>,
}

impl Chunk {
    fn from_json(json: &Json) -> Chunk {
        Chunk { id: i32(json.get("id").unwrap()), data: base64_bytes(text(json.get("data").unwrap())) }
    }

    fn to_json(&self) -> Json {
        Json::map([("id", self.id.into()), ("data", base64(&self.data).into())])
    }

    fn write(&self, writer: &mut Writer) {
        writer.i32("id", self.id);
        writer.bytes("data", &self.data);
    }

    fn read(object: Object) -> Read<Chunk> {
        let mut reader = object.reader();
        Ok(Chunk { id: reader.required("id", Reader::i32)?, data: reader.coded("data", Raw::bytes)?.to_vec() })
    }
}

fn write_chunks(writer: &mut Writer, key: &str, chunks: &[Chunk]) {
    writer.objects(key, |items| chunks.iter().for_each(|chunk| items.push(CHUNK, |writer| chunk.write(writer))));
}

pub fn envelope(operation: &[Json]) -> Vec<Json> {
    let field = |key: &str| operation[0].get(key).unwrap();
    let mut writer = Writer::new();
    writer.codable(|writer| {
        writer.i32("count", i32(field("count")));
        writer.i64("ident", i64(field("ident")));
        writer.bool("enabled", field("enabled").as_bool().unwrap());
        writer.str("label", text(field("label")));
        writer.f64("fraction", field("fraction").as_f64().unwrap());
        writer.i32s("ids", &all(field("ids"), i32));
        writer.i64s("wide", &all(field("wide"), i64));
        writer.strings("titles", &all(field("titles"), |title| text(title).to_string()));
        write_chunks(writer, "chunks", &all(field("chunks"), Chunk::from_json));
        writer.byte_arrays("files", &all(field("files"), |file| base64_bytes(text(file))));
        if let Some(extra) = operation[0].get("extra") {
            writer.object("extra", CHUNK, |writer| Chunk::from_json(extra).write(writer));
        }
    });
    vec![read_envelope(&writer.finish().unwrap()).unwrap()]
}

fn read_envelope(data: &[u8]) -> Read<Json> {
    let mut reader = Reader::new(data);
    let chunks: Read<Vec<Chunk>> = reader.coded("chunks", Raw::objects)?.map(Chunk::read).collect();
    let mut fields = vec![
        ("count", reader.required("count", Reader::i32)?.into()),
        ("ident", reader.required("ident", Reader::i64)?.into()),
        ("enabled", reader.required("enabled", Reader::bool)?.into()),
        ("label", reader.required("label", Reader::str)?.into()),
        ("fraction", f64(reader.required("fraction", Reader::f64)?)),
        ("ids", reader.coded("ids", Raw::i32s)?.collect::<Vec<_>>().into()),
        ("wide", reader.coded("wide", Raw::i64s)?.collect::<Vec<_>>().into()),
        ("titles", reader.coded("titles", Raw::strings)?.into()),
        ("chunks", chunks?.iter().map(Chunk::to_json).collect::<Vec<_>>().into()),
        ("files", reader.coded("files", Raw::byte_arrays)?.into_iter().map(base64).collect::<Vec<_>>().into()),
    ];
    if reader.contains("extra") {
        fields.push(("extra", Chunk::read(reader.coded("extra", Raw::object)?)?.to_json()));
    }
    Ok(Json::Map(fields.into_iter().map(|(key, value)| (key.to_string(), value)).collect()))
}

pub fn array_record(operation: &[Json]) -> Vec<Json> {
    let damage = operation.get(1).map(|offset| (i32(offset) as usize, i32(&operation[2])));
    let chunk = |id, data: &[u8]| Chunk { id, data: data.to_vec() };
    match text(&operation[0]) {
        "small" => record(
            "Array<Int32>",
            damage,
            |writer, key| writer.i32s(key, &[1, 2, 3]),
            |raw| Ok(raw.i32s()?.collect::<Vec<_>>().into()),
        ),
        "wide" => record(
            "Array<Int64>",
            damage,
            |writer, key| writer.i64s(key, &[1, 2, 3]),
            |raw| Ok(raw.i64s()?.collect::<Vec<_>>().into()),
        ),
        "names" => names(damage, &["abc", "def"]),
        "single" => names(damage, &["abcdef"]),
        "bytes" => record(
            "Array<Data>",
            damage,
            |writer, key| writer.byte_arrays(key, &[&[1, 2, 3][..], &[4]]),
            |raw| Ok(raw.byte_arrays()?.into_iter().map(base64).collect::<Vec<_>>().into()),
        ),
        "table" => record(
            "Dictionary<ArrayKey, ArrayKey>",
            damage,
            |writer, key| {
                writer.dictionary(key, |entries| {
                    entries.push(KEY, KEY, |writer, is_key| writer.i32("id", if is_key { 1 } else { 10 }));
                });
            },
            |raw| {
                let id = |object: Object| Ok(Json::map([("id", object.reader().required("id", Reader::i32)?.into())]));
                Ok(Json::List(raw.objects()?.map(id).collect::<Read<_>>()?))
            },
        ),
        "chunks" => chunks(damage, &[chunk(1, &[1, 2, 3]), chunk(2, &[4, 5, 6])]),
        "large" => chunks(damage, &[chunk(1, &[1, 2, 3]), chunk(2, &vec![0xab; 3 << 20]), chunk(3, &[4, 5])]),
        other => panic!("unknown record {other}"),
    }
}

type Damage = Option<(usize, i32)>;

fn names(damage: Damage, names: &[&str]) -> Vec<Json> {
    record("Array<String>", damage, |writer, key| writer.strings(key, names), |raw| Ok(raw.strings()?.into()))
}

fn chunks(damage: Damage, chunks: &[Chunk]) -> Vec<Json> {
    record(
        "Array<ProbeChunk>",
        damage,
        |writer, key| write_chunks(writer, key, chunks),
        |raw| Ok(Json::List(raw.objects()?.map(|object| Ok(Chunk::read(object)?.to_json())).collect::<Read<_>>()?)),
    )
}

fn record(
    values_type: &str,
    damage: Damage,
    write: impl Fn(&mut Writer, &str),
    read: impl Fn(&Raw) -> Read<Json>,
) -> Vec<Json> {
    const KEY: &str = "values";
    let mut writer = Writer::new();
    writer.object("v", type_hash(&format!("ArrayRecord<{values_type}>")), |writer| {
        writer.codable(|writer| write(writer, KEY));
    });
    let mut data = writer.finish().unwrap();
    let decode = |data: &[u8]| -> Json {
        let raw = Reader::new(data).coded_object("v").and_then(|object| object.reader().raw(KEY));
        raw.and_then(|raw| read(&raw).ok()).map(|values| Json::map([(KEY, values)])).into()
    };
    let mut answers = vec![decode(&data)];
    if let Some((offset, number)) = damage {
        let start = data.windows(KEY.len()).position(|bytes| bytes == KEY.as_bytes()).unwrap() + KEY.len() + 1 + offset;
        data[start..start + 4].copy_from_slice(&number.to_le_bytes());
        answers.push(decode(&data));
    }
    answers
}

pub fn answer(operation: &[Json]) -> Vec<Json> {
    let rest = &operation[1..];
    match text(&operation[0]) {
        "keyed" => keyed(text(&rest[0]), &bytes(&rest[1])).unwrap_or_else(|error| match error {
            CodableError::MissingKey(key) => vec!["missing-key".into(), key.into()],
            CodableError::WrongKind(key) => {
                vec!["wrong-type".into(), key.into_iter().collect::<Vec<_>>().into()]
            }
            CodableError::Damaged => vec!["other-error".into()],
        }),
        "native-object" => native_objects(&bytes(&rest[0])),
        "ordinal-list" => {
            let mut writer = Writer::new();
            writer.codable(|writer| {
                writer.objects("items", |items| {
                    for (index, value) in (0..).zip(all(&rest[0], i32)) {
                        items.push(ORDINAL_ITEM, |writer| {
                            writer.i32("i", index);
                            writer.i32("v", value);
                        });
                    }
                });
            });
            vec![hex(writer.finish().unwrap()).into()]
        }
        other => panic!("unknown codable operation {other}"),
    }
}

fn keyed(kind: &str, data: &[u8]) -> Read<Vec<Json>> {
    let mut reader = Reader::new(data);
    let mut answers = vec!["ok".into()];
    match kind {
        "scalars" => answers.extend([
            reader.required("wide", Reader::i64)?.to_string().into(),
            reader.required("enabled", Reader::bool)?.into(),
            reader.required("title", Reader::str)?.into(),
            f64(reader.required("ratio", Reader::f64)?),
        ]),
        "data" => answers.push(hex(reader.coded("v", Raw::bytes)?).into()),
        "raw" => {
            let object = reader.coded("v", Raw::object)?;
            answers.extend([object.hash.into(), hex(object.data).into()]);
        }
        "nested" => {
            let object = reader.coded("v", Raw::object)?;
            answers.push(object.reader().required("number", Reader::i32)?.into());
        }
        other => panic!("unknown keyed value {other}"),
    }
    Ok(answers)
}

fn native_objects(data: &[u8]) -> Vec<Json> {
    let mut reader = Reader::new(data);
    let missing = reader.object("missing").map(|object| hex(object.data));
    let calls = usize::from(missing.is_some());
    let mut number = |key: &str| reader.coded_object(key).and_then(|object| object.reader().i32("number"));
    let (first, second) = (number("first"), number("second"));
    vec![missing.into(), calls.into(), first.into(), second.into(), reader.i32("tail").into()]
}

const BASE64: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";

pub fn base64(data: impl AsRef<[u8]>) -> String {
    let mut text = String::new();
    for part in data.as_ref().chunks(3) {
        let bits = part.iter().fold(0, |bits, byte| bits << 8 | u32::from(*byte)) << (8 * (3 - part.len()));
        for index in 0..4 {
            let digit = (bits >> (18 - 6 * index)) as usize % 64;
            text.push(if index > part.len() { '=' } else { BASE64[digit].into() });
        }
    }
    text
}

pub fn base64_bytes(text: &str) -> Vec<u8> {
    let mut bytes = Vec::new();
    for part in text.trim_end_matches('=').as_bytes().chunks(4) {
        let digit = |byte: &u8| BASE64.iter().position(|digit| digit == byte).expect("a base64 digit") as u32;
        let bits = part.iter().map(digit).fold(0, |bits, digit| bits << 6 | digit) << (6 * (4 - part.len()));
        bytes.extend(&bits.to_be_bytes()[1..part.len()]);
    }
    bytes
}
