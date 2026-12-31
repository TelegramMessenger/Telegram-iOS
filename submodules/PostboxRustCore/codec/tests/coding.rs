use postbox_codec::coding::{CodableError, Damage, Kind, Raw, Reader, Writer};
use postbox_codec::json::Json;
use postbox_codec::type_hash;

const LEAF: i32 = type_hash("Leaf");

fn written(write: impl FnOnce(&mut Writer)) -> Vec<u8> {
    let mut writer = Writer::new();
    write(&mut writer);
    writer.finish().unwrap()
}

#[test]
fn every_kind_comes_back() {
    let data = written(|writer| {
        writer.i32("i", -5);
        writer.i64("l", i64::MIN);
        writer.bool("b", true);
        writer.f64("d", -0.5);
        writer.str("s", "\u{feff}é");
        writer.bytes("y", &[1, 2]);
        writer.nil("n");
        writer.i32s("I", &[1, -1]);
        writer.i64s("L", &[2, -2]);
        writer.strings("S", &["a", ""]);
        writer.byte_arrays("Y", &[[3], [4]]);
        writer.object("o", LEAF, |writer| writer.i32("x", 1));
        writer.objects("O", |items| (0..3).for_each(|index| items.push(LEAF, |writer| writer.i32("x", index))));
        writer.dictionary("D", |entries| entries.push(1, 2, |writer, is_key| writer.bool("k", is_key)));
    });
    let mut reader = Reader::new(&data);
    assert_eq!(reader.i32("i"), Some(-5));
    assert_eq!(reader.i64("l"), Some(i64::MIN));
    assert_eq!(reader.bool("b"), Some(true));
    assert_eq!(reader.f64("d"), Some(-0.5));
    assert_eq!(reader.str("s"), Some("\u{feff}é"));
    assert_eq!(reader.bytes("y"), Some(&[1, 2][..]));
    assert!(reader.is_nil("n") && !reader.is_nil("i") && reader.contains("n") && !reader.contains("z"));
    assert!(reader.i32s("I").unwrap().eq([1, -1]));
    assert!(reader.i64s("L").unwrap().eq([2, -2]));
    assert_eq!(reader.strings("S").unwrap(), ["a", ""]);
    assert_eq!(reader.byte_arrays("Y").unwrap(), [[3], [4]]);
    assert_eq!(reader.object("o").filter(|object| object.hash == LEAF).unwrap().reader().i32("x"), Some(1));
    assert!(reader.objects("O").unwrap().map(|object| object.reader().i32("x").unwrap()).eq(0..3));
    let (key, value) = reader.dictionary("D").unwrap().next().unwrap();
    assert_eq!((key.hash, key.reader().bool("k")), (1, Some(true)));
    assert_eq!((value.hash, value.reader().bool("k")), (2, Some(false)));
    assert_eq!(reader.take_damage(), None);
}

#[test]
fn doubled_keys_are_read_in_turn() {
    let mut reader = Reader::new(b"\x01b\x0b\x01a\0\x05\0\0\0\x01a\0\x06\0\0\0");
    assert_eq!([(); 3].map(|_| reader.i32("a")), [Some(5), Some(6), Some(5)]);
    assert!(reader.contains("b"));
    assert_eq!((reader.i32("b"), reader.i32("a")), (None, Some(5)));
    let mut reader = Reader::new(b"\x01a\x0b\x01a\0\x06\0\0\0");
    assert_eq!((reader.i32("a"), reader.i32("a")), (None, Some(6)));
}

#[test]
fn other_kinds_and_unknown_kinds() {
    let mut reader = Reader::new(b"\x01a\x01\x05\0\0\0\0\0\0\0\x01a\0\x06\0\0\0");
    assert_eq!((reader.i32("a"), reader.i64("a"), reader.str("a")), (Some(6), Some(5), None));
    assert_eq!(Reader::new(b"\x01z\x63\x01a\0\x06\0\0\0").i32("a"), None);
}

#[test]
fn reading_goes_on_after_a_broken_list() {
    let mut reader = Reader::new(b"\x01a\x0c\x02\0\0\0\x01\0\0\0\xff\x01\0\0\0X\x01b\x0b");
    assert_eq!(reader.i32("\0"), None);
    assert_eq!(reader.strings("a"), None);
    assert_eq!(reader.i32("\0"), Some(0x6201_5800));
    let mut reader = Reader::new(b"\x01b\0\x05\0\0\0\x01a\x08\x01\0\0\0\0\0\0\0\0");
    assert!(reader.coded_objects("a").is_none());
    assert_eq!(reader.i32("b"), None);
}

#[test]
fn damage_is_refused() {
    let mut reader = Reader::new(b"\x01a\0\x05\0");
    assert_eq!((reader.i32("a"), reader.take_damage()), (None, Some(Damage::Outside)));
    for kind in
        [Kind::String, Kind::Object, Kind::ObjectArray, Kind::ObjectDictionary, Kind::BytesArray, Kind::Int64Array]
    {
        for length in [i32::MAX, i32::MIN, -1] {
            let data = [b"\x01a", &[kind as u8][..], &length.to_le_bytes(), &length.to_le_bytes()].concat();
            let reader = || Reader::new(&data);
            assert!(reader().str("a").is_none() && reader().coded_object("a").is_none());
            assert!(reader().i64s("a").is_none() && reader().coded_objects("a").is_none());
            assert_eq!(reader().objects("a").is_some(), kind == Kind::ObjectArray && length < 0);
            assert_eq!(reader().dictionary("a").is_some(), kind == Kind::ObjectDictionary && length < 0);
            assert_eq!(reader().byte_arrays("a").is_some(), kind == Kind::BytesArray && length < 0);
        }
    }
}

#[test]
fn an_impossible_count_is_refused_before_the_items() {
    let mut reader = Reader::new(b"\x01a\x0d\x05\0\0\0\0\0\0\0\x01b\x0b");
    assert!(reader.byte_arrays("a").is_none());
    assert_eq!((reader.take_damage(), reader.i32("")), (Some(Damage::Outside), Some(0x6201_0000)));
}

#[test]
fn an_object_with_a_negative_length_is_empty() {
    let mut reader = Reader::new(b"\x01z\x0b\x01a\x05\x07\0\0\0\xfc\xff\xff\xff");
    let object = reader.object("a").unwrap();
    assert_eq!((object.hash, object.data.len(), reader.take_damage()), (7, 0, None));
}

#[test]
fn a_negative_key_length_ends_the_search_and_keeps_earlier_fields() {
    let mut reader = Reader::new(b"\x01a\0\x07\0\0\0\x01n\x0b\xfe");
    assert_eq!((reader.i32("b"), reader.contains("b"), reader.i32("a")), (None, false, Some(7)));
    assert_eq!(reader.take_damage(), None);
    let long = [&b"\x80"[..], &[b'k'; 128], b"\0\x07\0\0\0\x01b\0\x07\0\0\0"].concat();
    assert_eq!(Reader::new(&long).i32("b"), None);
}

#[test]
fn codable_lists() {
    let data = written(|writer| {
        writer.codable(|writer| {
            writer.objects("e", |_| {});
            writer.i64s("l", &[7]);
            writer.i32s("i", &[7]);
        });
        writer.objects("p", |_| {});
    });
    let mut reader = Reader::new(&data);
    assert!(data.starts_with(b"\x01e\x06\0\0\0\0") && data.ends_with(b"\x01p\x08\0\0\0\0"));
    assert_eq!(reader.objects_or_empty("e").unwrap().len(), 0);
    assert!(reader.objects_or_empty("i").is_none());
    let empty = reader.raw("e").unwrap();
    assert!(empty.strings().unwrap().is_empty() && empty.objects().unwrap().len() == 0);
    assert!(reader.coded("l", Raw::i64s).unwrap().eq([7]));
}

#[test]
fn codable_errors_name_the_reason() {
    let data = written(|writer| {
        writer.i32("number", 1);
        writer.i64s("list", &[7]);
        writer.bytes("bytes", &[1]);
    });
    let mut reader = Reader::new(&data);
    assert_eq!(reader.required("number", Reader::i32), Ok(1));
    assert_eq!(reader.required("number", Reader::i64), Err(CodableError::MissingKey("number".into())));
    assert_eq!(reader.coded("none", Raw::bytes), Err(CodableError::MissingKey("none".into())));
    assert_eq!(reader.coded("bytes", Raw::bytes), Ok(&[1][..]));
    assert_eq!(reader.coded("number", Raw::bytes), Err(CodableError::WrongKind(Some("number".into()))));
    assert_eq!(reader.coded("list", Raw::strings), Err(CodableError::WrongKind(None)));
    let broken = Raw { kind: Kind::Int32Array, hash: 0, data: &[1, 0, 0, 0] };
    assert_eq!((broken.i32s().err(), broken.strings()), (Some(CodableError::Damaged), Err(CodableError::Damaged)));
}

#[test]
fn raw_bytes_have_exactly_their_length() {
    let bytes = |data| Raw { kind: Kind::Bytes, hash: 0, data }.bytes().ok();
    assert_eq!(bytes(b"\x02\0\0\0ab"), Some(&b"ab"[..]));
    assert_eq!(bytes(b"\x02\0\0\0abc"), None);
    assert_eq!(bytes(b"\x02\0\0\0a"), None);
}

#[test]
fn a_field_can_hold_json() {
    let data = written(|writer| writer.json("j", &Json::map([("v", 7.into())])));
    assert_eq!(Reader::new(&data).bytes("j"), Some(&br#"{"v":7}"#[..]));
    assert_eq!(Reader::new(&data).json("j").unwrap().get("v").unwrap().as_i32(), Some(7));
}

#[test]
fn too_long_keys_are_refused() {
    let mut writer = Writer::new();
    writer.nil(&"k".repeat(127));
    assert!(writer.bytes_so_far().is_some());
    writer.nil(&"k".repeat(128));
    assert!(writer.finish().is_none());
}
