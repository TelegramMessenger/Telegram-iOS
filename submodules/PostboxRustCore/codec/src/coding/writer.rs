use super::Kind;
use crate::json::Json;

#[derive(Default)]
pub struct Writer {
    buffer: Vec<u8>,
    too_long: bool,
    is_codable: bool,
}

impl Writer {
    pub fn new() -> Self {
        Writer::default()
    }

    pub fn finish(self) -> Option<Vec<u8>> {
        (!self.too_long).then_some(self.buffer)
    }

    pub fn bytes_so_far(&self) -> Option<&[u8]> {
        (!self.too_long).then_some(&self.buffer)
    }

    pub fn clear(&mut self) {
        self.buffer.clear();
        self.too_long = false;
    }

    pub fn codable(&mut self, write: impl FnOnce(&mut Writer)) {
        let outer = std::mem::replace(&mut self.is_codable, true);
        write(self);
        self.is_codable = outer;
    }

    pub fn append(&mut self, fields: &[u8]) {
        self.buffer.extend_from_slice(fields);
    }

    pub fn nil(&mut self, key: &str) {
        self.field(key, Kind::Nil);
    }

    pub fn i32(&mut self, key: &str, value: i32) {
        self.fixed(key, Kind::Int32, value.to_le_bytes());
    }

    pub fn i64(&mut self, key: &str, value: i64) {
        self.fixed(key, Kind::Int64, value.to_le_bytes());
    }

    pub fn bool(&mut self, key: &str, value: bool) {
        self.fixed(key, Kind::Bool, [value.into()]);
    }

    pub fn f64(&mut self, key: &str, value: f64) {
        self.fixed(key, Kind::Double, value.to_le_bytes());
    }

    pub fn str(&mut self, key: &str, value: &str) {
        self.field(key, Kind::String);
        self.sized(value.as_bytes());
    }

    pub fn bytes(&mut self, key: &str, value: &[u8]) {
        self.field(key, Kind::Bytes);
        self.sized(value);
    }

    pub fn json(&mut self, key: &str, value: &Json) {
        self.bytes(key, value.to_string().as_bytes());
    }

    pub fn object(&mut self, key: &str, hash: i32, write: impl FnOnce(&mut Writer)) {
        self.field(key, Kind::Object);
        self.item(hash, write);
    }

    pub fn i32s(&mut self, key: &str, values: &[i32]) {
        self.list(key, Kind::Int32Array, |writer| {
            writer.buffer.extend(values.iter().flat_map(|value| value.to_le_bytes()));
            values.len()
        });
    }

    pub fn i64s(&mut self, key: &str, values: &[i64]) {
        self.list(key, Kind::Int64Array, |writer| {
            writer.buffer.extend(values.iter().flat_map(|value| value.to_le_bytes()));
            values.len()
        });
    }

    pub fn strings<S: AsRef<str>>(&mut self, key: &str, values: &[S]) {
        self.list(key, Kind::StringArray, |writer| {
            values.iter().for_each(|value| writer.sized(value.as_ref().as_bytes()));
            values.len()
        });
    }

    pub fn byte_arrays<B: AsRef<[u8]>>(&mut self, key: &str, values: &[B]) {
        self.list(key, Kind::BytesArray, |writer| {
            values.iter().for_each(|value| writer.sized(value.as_ref()));
            values.len()
        });
    }

    pub fn objects(&mut self, key: &str, write: impl FnOnce(&mut Items)) {
        self.list(key, Kind::ObjectArray, |writer| {
            let mut items = Items { writer, count: 0 };
            write(&mut items);
            items.count
        });
    }

    pub fn dictionary(&mut self, key: &str, write: impl FnOnce(&mut Entries)) {
        self.list(key, Kind::ObjectDictionary, |writer| {
            let mut entries = Entries { writer, count: 0 };
            write(&mut entries);
            entries.count
        });
    }

    fn list(&mut self, key: &str, kind: Kind, write: impl FnOnce(&mut Writer) -> usize) {
        self.field(key, kind);
        let kind_place = self.buffer.len() - 1;
        if self.counted(write) == 0 && self.is_codable {
            self.buffer[kind_place] = Kind::Int32Array as u8;
        }
    }

    fn field(&mut self, key: &str, kind: Kind) {
        self.too_long |= key.len() > 127;
        self.buffer.push(key.len() as u8);
        self.buffer.extend_from_slice(key.as_bytes());
        self.buffer.push(kind as u8);
    }

    fn fixed<const N: usize>(&mut self, key: &str, kind: Kind, value: [u8; N]) {
        self.field(key, kind);
        self.buffer.extend_from_slice(&value);
    }

    fn sized(&mut self, value: &[u8]) {
        self.length(value.len());
        self.buffer.extend_from_slice(value);
    }

    fn length(&mut self, length: usize) {
        let bytes = self.length_bytes(length);
        self.buffer.extend_from_slice(&bytes);
    }

    fn length_bytes(&mut self, length: usize) -> [u8; 4] {
        let length = i32::try_from(length);
        self.too_long |= length.is_err();
        length.unwrap_or(0).to_le_bytes()
    }

    fn item(&mut self, hash: i32, write: impl FnOnce(&mut Writer)) {
        self.buffer.extend_from_slice(&hash.to_le_bytes());
        self.counted(|writer| {
            let start = writer.buffer.len();
            write(writer);
            writer.buffer.len() - start
        });
    }

    fn counted(&mut self, write: impl FnOnce(&mut Writer) -> usize) -> usize {
        let place = self.buffer.len();
        self.buffer.extend_from_slice(&[0; 4]);
        let count = write(self);
        let bytes = self.length_bytes(count);
        self.buffer[place..place + 4].copy_from_slice(&bytes);
        count
    }
}

pub struct Items<'a> {
    writer: &'a mut Writer,
    count: usize,
}

impl Items<'_> {
    pub fn push(&mut self, hash: i32, write: impl FnOnce(&mut Writer)) {
        self.writer.item(hash, write);
        self.count += 1;
    }
}

pub struct Entries<'a> {
    writer: &'a mut Writer,
    count: usize,
}

impl Entries<'_> {
    pub fn push(&mut self, key_hash: i32, value_hash: i32, mut write: impl FnMut(&mut Writer, bool)) {
        self.writer.item(key_hash, |writer| write(writer, true));
        self.writer.item(value_hash, |writer| write(writer, false));
        self.count += 1;
    }
}
