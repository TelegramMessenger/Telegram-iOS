use std::collections::BTreeSet;

use postbox_codec::coding::{Kind, Object, Raw, Reader, Writer};
use postbox_codec::json::Json;
use postbox_codec::type_hash;

use crate::{all, bytes, hex, i32, i64, list, text};

const RECORD: i32 = type_hash("CodingProbeRecord");
const VALUE: i32 = type_hash("CodingProbeValue");
const ENVELOPE: i32 = type_hash("CodingProbeEnvelope");

pub fn encode_record(operation: &[Json]) -> Vec<Json> {
    let mut writer = Writer::new();
    writer.i32("n", i32(&operation[0]));
    writer.str("s", &utf8(&operation[1]));
    writer.nil("z");
    vec![hex(writer.finish().unwrap()).into()]
}

pub fn decode_record(operation: &[Json]) -> Vec<Json> {
    let data = bytes(&operation[0]);
    let mut reader = Reader::new(&data);
    vec![reader.i32("n").into(), reader.str("s").into(), reader.is_nil("z").into()]
}

pub fn answer(operation: &[Json]) -> Vec<Json> {
    let rest = &operation[1..];
    match text(&operation[0]) {
        "encode" => {
            let mut writer = Writer::new();
            rest.iter().for_each(|field| encode(&mut writer, list(field)));
            vec![hex(writer.finish().unwrap()).into()]
        }
        "decode" => {
            let data = bytes(&rest[0]);
            let mut reader = Reader::new(&data);
            rest[1..].iter().map(|field| decode(&mut reader, list(field))).collect()
        }
        "raw" => vec![raw(text(&rest[0]), &bytes(&rest[1]))],
        "buffers" => buffers(&bytes(&rest[0]), &bytes(&rest[1])),
        other => panic!("unknown coding operation {other}"),
    }
}

fn utf8(value: &Json) -> String {
    String::from_utf8(bytes(value)).unwrap()
}

fn number(value: i32) -> impl FnOnce(&mut Writer) {
    move |writer| writer.i32("v", value)
}

fn encode(writer: &mut Writer, field: &[Json]) {
    let [kind, key, value @ ..] = field else { panic!("no key") };
    let key = text(key);
    let values = || all(&value[0], i32);
    match text(kind) {
        "i32" => writer.i32(key, i32(&value[0])),
        "i64" => writer.i64(key, i64(&value[0])),
        "bool" => writer.bool(key, value[0].as_bool().unwrap()),
        "double" => writer.f64(key, f64::from_bits(u64::from_str_radix(text(&value[0]), 16).unwrap())),
        "string" => writer.str(key, &utf8(&value[0])),
        "nil" => writer.nil(key),
        "data" | "memory" | "write-bytes" => writer.bytes(key, &bytes(&value[0])),
        "read-bytes" => writer.bytes(key, &bytes(&value[0])[..i32(&value[1]) as usize]),
        "i32-array" => writer.i32s(key, &values()),
        "i64-array" => writer.i64s(key, &all(&value[0], i64)),
        "string-array" => writer.strings(key, &all(&value[0], utf8)),
        "bytes-array" | "data-array" => writer.byte_arrays(key, &all(&value[0], bytes)),
        "root" => writer.object("_", RECORD, number(i32(&value[0]))),
        "record" | "record-custom" => writer.object(key, RECORD, number(i32(&value[0]))),
        "record-array" | "record-array-generic" | "record-array-custom" => {
            writer.objects(key, |items| values().into_iter().for_each(|value| items.push(RECORD, number(value))));
        }
        "record-dict" | "record-dict-custom" => writer.dictionary(key, |entries| {
            for pair in all(&value[0], |pair| all(pair, i32)) {
                entries.push(RECORD, RECORD, |writer, is_key| writer.i32("v", pair[usize::from(!is_key)]));
            }
        }),
        "codable-json" => writer.json(key, &Json::map([("v", value[0].clone())])),
        "codable" => writer.object(key, VALUE, number(i32(&value[0]))),
        "codable-array" => {
            writer.objects(key, |items| values().into_iter().for_each(|value| items.push(VALUE, number(value))));
        }
        "codable-envelope" => writer.object(key, ENVELOPE, |writer| {
            writer.codable(|writer| {
                writer.objects("a", |items| values().into_iter().for_each(|value| items.push(VALUE, number(value))));
            });
        }),
        other => panic!("unknown field {other}"),
    }
}

fn is_known(object: &Object) -> bool {
    object.hash == RECORD
}

fn record(object: Object) -> i32 {
    object.reader().i32("v").unwrap_or(-1)
}

fn coded_value(object: Object) -> Option<i32> {
    object.reader().i32("v")
}

fn pairs(reader: &mut Reader, key: &str, fits: fn(&Object, &Object) -> bool) -> Json {
    let pairs: Vec<_> = reader.dictionary(key).into_iter().flatten().collect();
    if !pairs.iter().all(|(key, value)| fits(key, value)) {
        return Json::List(vec![]);
    }
    let mut numbers: Vec<_> = pairs.into_iter().map(|(key, value)| vec![record(key), record(value)]).collect();
    numbers.sort();
    numbers.into()
}

fn decode(reader: &mut Reader, field: &[Json]) -> Json {
    let [kind, key, fallback @ ..] = field else { panic!("no key") };
    let key = text(key);
    let or = |value: Option<Json>| value.or(fallback.first().cloned()).unwrap_or(Json::Null);
    let bits = |value: f64| format!("{:016x}", value.to_bits());
    let decimal = |value: i64| value.to_string();
    match text(kind) {
        "contains" => reader.contains(key).into(),
        "nil" => reader.is_nil(key).into(),
        "i32" => or(reader.i32(key).map(Json::from)),
        "i64" => or(reader.i64(key).map(decimal).map(Json::from)),
        "bool" => or(reader.bool(key).map(Json::from)),
        "double" => or(reader.f64(key).map(bits).map(Json::from)),
        "string" => or(reader.str(key).map(Json::from)),
        "data" | "bytes" | "bytes-no-copy" => reader.bytes(key).map(hex).into(),
        "i32-array" => reader.i32s(key).into_iter().flatten().collect::<Vec<_>>().into(),
        "i64-array" => reader.i64s(key).into_iter().flatten().map(decimal).collect::<Vec<_>>().into(),
        "string-array" => reader.strings(key).unwrap_or_default().into(),
        "string-array-optional" => reader.strings(key).into(),
        "bytes-array" => reader.byte_arrays(key).into_iter().flatten().map(hex).collect::<Vec<_>>().into(),
        "data-array" => reader.byte_arrays(key).map(|items| items.into_iter().map(hex).collect::<Vec<_>>()).into(),
        "root" => reader.object("_").filter(is_known).map(record).into(),
        "root-hash" if i32(&fallback[0]) == RECORD => reader.i32("v").unwrap_or(-1).into(),
        "root-hash" => Json::Null,
        "record" => reader.object(key).filter(is_known).map(record).into(),
        "record-custom" | "record-any" | "record-throwing" => reader.object(key).map(record).into(),
        "record-array" | "record-array-generic" => {
            let objects: Vec<_> = reader.objects(key).into_iter().flatten().collect();
            let are_known = objects.iter().all(is_known);
            objects.into_iter().filter(|_| are_known).map(record).collect::<Vec<_>>().into()
        }
        "record-array-direct" | "record-array-custom" => {
            reader.objects(key).into_iter().flatten().map(record).collect::<Vec<_>>().into()
        }
        "record-array-optional" => {
            reader.objects_or_empty(key).map(|objects| objects.map(record).collect::<Vec<_>>()).into()
        }
        "record-dict" => pairs(reader, key, |key, value| is_known(key) && is_known(value)),
        "record-dict-key" => pairs(reader, key, |_, value| is_known(value)),
        "record-dict-custom" => pairs(reader, key, |_, _| true),
        "record-data" => {
            let object = reader.coded_object(key);
            object.map(|object| Json::List(vec![object.hash.into(), hex(object.data).into()])).into()
        }
        "value-data" => reader.raw(key).map(|raw| hex(raw.data)).into(),
        "codable-json" => reader.json(key).and_then(|json| json.get("v")?.as_i32()).into(),
        "codable" => reader.coded_object(key).and_then(coded_value).into(),
        "codable-array" => {
            reader.coded_objects(key).and_then(|objects| objects.map(coded_value).collect::<Option<Vec<_>>>()).into()
        }
        "codable-envelope" => {
            let items = reader.coded_object(key).and_then(|object| object.reader().coded("a", Raw::objects).ok());
            items.and_then(|objects| objects.map(coded_value).collect::<Option<Vec<_>>>()).into()
        }
        other => panic!("unknown lookup {other}"),
    }
}

fn raw(kind: &str, data: &[u8]) -> Json {
    let raw = |kind| Raw { kind, hash: 0, data };
    match kind {
        "data" => raw(Kind::Bytes).bytes().ok().map(hex).into(),
        "i32-array" => raw(Kind::Int32Array).i32s().ok().map(|items| items.collect::<Vec<_>>()).into(),
        "i64-array" => {
            raw(Kind::Int64Array).i64s().ok().map(|items| items.map(|item| item.to_string()).collect::<Vec<_>>()).into()
        }
        "string-array" => raw(Kind::StringArray).strings().ok().into(),
        "bytes-array" => {
            raw(Kind::BytesArray).byte_arrays().ok().map(|items| items.into_iter().map(hex).collect::<Vec<_>>()).into()
        }
        "record-array" => {
            let objects = raw(Kind::ObjectArray).objects().ok();
            objects.map(|objects| objects.map(|object| hex(object.data)).collect::<Vec<_>>()).into()
        }
        "record-dict" => {
            let objects = raw(Kind::ObjectDictionary).objects().ok();
            let pair = |(key, value): (Object, Object)| vec![hex(key.data), hex(value.data)];
            objects.map(|objects| objects.pairs().map(pair).collect::<Vec<_>>()).into()
        }
        other => panic!("unknown raw kind {other}"),
    }
}

fn buffers(input: &[u8], more: &[u8]) -> Vec<Json> {
    let mut written = [input, more].concat();
    let full = hex(&written);
    let taken = std::mem::take(&mut written);
    let emptied = hex(&written);
    let (first, rest) = taken.split_at(2);
    let second = &rest[1..3];
    let place = taken.len() - rest[3..].len();
    written.extend(more);
    let borrowed = hex(&written);
    let saved = hex(&taken);
    written.clear();
    let different = BTreeSet::from([taken.clone(), input.to_vec(), taken.clone()]).len();
    let texts = [full, emptied, hex(first), hex(second)].map(Json::from);
    let later = [hex(&taken[..1]), hex(&taken[..2]), saved, borrowed, hex(&written)].map(Json::from);
    texts.into_iter().chain([place.into()]).chain(later).chain([different.into()]).collect()
}
