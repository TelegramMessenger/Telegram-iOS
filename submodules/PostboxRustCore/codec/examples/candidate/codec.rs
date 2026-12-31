use std::collections::BTreeSet;

use postbox_codec::coding::{CodableError, Kind, Object, Raw, Reader, Writer};
use postbox_codec::json::Json;
use postbox_codec::{hash32, type_hash};

use crate::{all, bytes, hex, i32, i64, list, text};

const RECORD: i32 = type_hash("CodecRecord");
const ALIAS: i32 = 0x1234_5678;

pub fn answer(operation: &[Json]) -> Vec<Json> {
    let rest = &operation[1..];
    match text(&operation[0]) {
        "encode-collections" => encode_collections(list(&rest[0])),
        "decode-collections" => {
            let data = bytes(&rest[0]);
            let mut reader = Reader::new(&data);
            let tail = reader.bool("tail");
            let collections = reader.coded_object("x").and_then(|object| collections(object).ok());
            vec![collections.map(Json::List).into(), tail.into()]
        }
        "encode-raw" => encode_raw(&all(&rest[0], i32)),
        "decode-raw" => decode_raw(&bytes(&rest[0]), &bytes(&rest[1])).unwrap(),
        "native" => native(&bytes(&rest[0])),
        "memory" => {
            let buffers = all(&rest[0], bytes);
            let shown: Vec<_> = buffers.iter().map(hex).collect();
            let different = buffers.iter().collect::<BTreeSet<_>>().len();
            let mut sorted = buffers;
            sorted.sort();
            vec![sorted.iter().map(hex).collect::<Vec<_>>().into(), different.into(), shown.into()]
        }
        "array" => match array(text(&rest[0]), &bytes(&rest[1])) {
            Ok(values) => vec!["ok".into(), values],
            Err(CodableError::Damaged) => vec!["corrupted".into()],
            Err(CodableError::WrongKind(_)) => vec!["wrong-type".into()],
            Err(CodableError::MissingKey(_)) => vec!["missing-key".into()],
        },
        other => panic!("unknown codec operation {other}"),
    }
}

fn read_number(object: Object) -> Result<i32, CodableError> {
    object.reader().required("n", Reader::i32)
}

fn read_pairs(raw: &Raw) -> Result<Json, CodableError> {
    let pairs = raw.objects()?.pairs().map(|(key, value)| Ok(vec![read_number(key)?, read_number(value)?]));
    let mut pairs = pairs.collect::<Result<Vec<_>, _>>()?;
    pairs.sort();
    Ok(pairs.into())
}

fn decimals(values: impl Iterator<Item = i64>) -> Json {
    values.map(|value| value.to_string()).collect::<Vec<_>>().into()
}

fn encode_collections(parts: &[Json]) -> Vec<Json> {
    let mut writer = Writer::new();
    writer.object("x", type_hash("CodecCollections"), |writer| {
        writer.codable(|writer| {
            writer.i32s("i", &all(&parts[0], i32));
            writer.i64s("l", &all(&parts[1], i64));
            writer.strings("s", &all(&parts[2], |part| String::from_utf8(bytes(part)).unwrap()));
            writer.byte_arrays("b", &all(&parts[3], bytes));
            writer.dictionary("d", |entries| {
                for pair in all(&parts[4], |pair| all(pair, i32)) {
                    entries.push(RECORD, RECORD, |writer, is_key| writer.i32("n", pair[usize::from(!is_key)]));
                }
            });
        });
    });
    writer.bool("tail", true);
    vec![hex(writer.finish().unwrap()).into()]
}

fn collections(object: Object) -> Result<Vec<Json>, CodableError> {
    let mut reader = object.reader();
    Ok(vec![
        reader.coded("i", Raw::i32s)?.collect::<Vec<_>>().into(),
        decimals(reader.coded("l", Raw::i64s)?),
        reader.coded("s", Raw::strings)?.into(),
        reader.coded("b", Raw::byte_arrays)?.into_iter().map(hex).collect::<Vec<_>>().into(),
        read_pairs(&reader.required("d", Reader::raw)?)?,
    ])
}

fn encode_raw(numbers: &[i32]) -> Vec<Json> {
    let records: Vec<Vec<u8>> = numbers
        .iter()
        .map(|value| {
            let mut writer = Writer::new();
            writer.i32("n", *value);
            writer.finish().unwrap()
        })
        .collect();
    let mut adapted = Writer::new();
    adapted.codable(|writer| {
        writer.object("child", RECORD, |writer| writer.append(&records[0]));
        writer.objects("list", |items| {
            records[1..].iter().for_each(|record| items.push(RECORD, |writer| writer.append(record)));
        });
    });
    let mut plain = Writer::new();
    plain.object("e", type_hash("CodecEmpty"), |_| {});
    plain.object("x", type_hash("CodecNullable"), |writer| writer.nil("n"));
    [adapted, plain, Writer::new()].map(|writer| hex(writer.finish().unwrap()).into()).into()
}

fn decode_raw(document: &[u8], nested: &[u8]) -> Result<Vec<Json>, CodableError> {
    let shown = |hash: i32, data: &[u8]| Json::List(vec![hash.into(), hex(data).into()]);
    let mut reader = Reader::new(document);
    let child = reader.coded("child", Raw::object)?;
    let items: Vec<Json> = reader.coded("list", Raw::objects)?.map(|object| shown(0, object.data)).collect();
    let mut reader = Reader::new(nested);
    let empty = reader.coded_object("e");
    let nullable = reader.coded_object("x");
    let number = nullable.as_ref().and_then(|object| object.reader().i32("n"));
    Ok(vec![
        shown(0, document),
        shown(child.hash, child.data),
        Json::List(items),
        empty.is_some().into(),
        nullable.is_some().into(),
        number.into(),
    ])
}

fn native(data: &[u8]) -> Vec<Json> {
    let is_known = |object: &Object| [RECORD, ALIAS].contains(&object.hash);
    let record = |object: Object| object.reader().i32("n").unwrap_or(-1);
    let mut reader = Reader::new(data);
    let root = reader.object("_").filter(is_known).map(record);
    let records = reader.objects_or_empty("a").map(|objects| objects.map(record).collect::<Vec<_>>());
    let pairs: Vec<_> = reader.dictionary("d").into_iter().flatten().collect();
    let pairs = if pairs.iter().all(|(_, value)| is_known(value)) { pairs.len() } else { 0 };
    let missing = reader.objects("missing").into_iter().flatten().count();
    vec![
        RECORD.into(),
        hash32(b"CodecRecord").into(),
        root.into(),
        records.into(),
        pairs.into(),
        missing.into(),
        missing.into(),
    ]
}

fn array(kind: &str, data: &[u8]) -> Result<Json, CodableError> {
    let raw = |kind| Raw { kind, hash: 0, data };
    let counted = |count: usize, values: Json| Json::List(vec![count.into(), values]);
    Ok(match kind {
        "i32" => raw(Kind::Int32Array).i32s()?.collect::<Vec<_>>().into(),
        "i64" => decimals(raw(Kind::Int64Array).i64s()?),
        "string" => raw(Kind::StringArray).strings()?.into(),
        "bytes" => raw(Kind::BytesArray).byte_arrays()?.into_iter().map(hex).collect::<Vec<_>>().into(),
        "objects" => raw(Kind::ObjectArray).objects()?.map(read_number).collect::<Result<Vec<_>, _>>()?.into(),
        "dictionary" => read_pairs(&raw(Kind::ObjectDictionary))?,
        "typed-i32" => {
            let values = raw(Kind::Int32Array).i32s()?;
            counted(values.len(), values.collect::<Vec<_>>().into())
        }
        "typed-i64" => {
            let values = raw(Kind::Int64Array).i64s()?;
            counted(values.len(), decimals(values))
        }
        "typed-string" => {
            let values = raw(Kind::StringArray).strings()?;
            counted(values.len(), values.into())
        }
        "i32-as-i64" => decimals(raw(Kind::Int32Array).i64s()?),
        "i64-as-i32" => raw(Kind::Int64Array).i32s()?.collect::<Vec<_>>().into(),
        "i32-as-string" => raw(Kind::Int32Array).strings()?.into(),
        other => panic!("unknown array {other}"),
    })
}
