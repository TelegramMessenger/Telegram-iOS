use super::cursor::Cursor;
use super::{CodableError, Damage, Kind, Object, Objects, Raw};
use crate::json::Json;

#[derive(Clone)]
pub struct Reader<'a> {
    cursor: Cursor<'a>,
    keys: Keys,
    damage: Option<Damage>,
}

#[derive(Clone, Copy)]
enum Keys {
    Unknown,
    Seen(u64),
    Unreliable,
}

struct Field<'a> {
    name: &'a [u8],
    kind: Kind,
}

enum Scan {
    Found(Kind),
    Stopped,
    Passed,
}

impl<'a> Reader<'a> {
    pub fn new(data: &'a [u8]) -> Self {
        Reader { cursor: Cursor::new(data), keys: Keys::Unknown, damage: None }
    }

    pub fn take_damage(&mut self) -> Option<Damage> {
        self.damage.take()
    }

    pub fn contains(&mut self, key: &str) -> bool {
        let found = self.find(key, None).is_some();
        if found {
            self.cursor.place -= key.len() as i64 + 2;
        }
        found
    }

    pub fn is_nil(&mut self, key: &str) -> bool {
        self.find(key, Some(Kind::Nil)).is_some()
    }

    pub fn i32(&mut self, key: &str) -> Option<i32> {
        self.value(key, Kind::Int32, Cursor::array).map(i32::from_le_bytes)
    }

    pub fn i64(&mut self, key: &str) -> Option<i64> {
        self.value(key, Kind::Int64, Cursor::array).map(i64::from_le_bytes)
    }

    pub fn bool(&mut self, key: &str) -> Option<bool> {
        self.value(key, Kind::Bool, Cursor::array).map(|[byte]| byte != 0)
    }

    pub fn f64(&mut self, key: &str) -> Option<f64> {
        self.value(key, Kind::Double, Cursor::array).map(f64::from_le_bytes)
    }

    pub fn str(&mut self, key: &str) -> Option<&'a str> {
        std::str::from_utf8(self.value(key, Kind::String, Cursor::sized)?).ok()
    }

    pub fn bytes(&mut self, key: &str) -> Option<&'a [u8]> {
        self.value(key, Kind::Bytes, Cursor::sized)
    }

    pub fn json(&mut self, key: &str) -> Option<Json> {
        Json::parse(std::str::from_utf8(self.bytes(key)?).ok()?)
    }

    pub fn object(&mut self, key: &str) -> Option<Object<'a>> {
        self.value(key, Kind::Object, Cursor::object).map(Object::from)
    }

    pub fn coded_object(&mut self, key: &str) -> Option<Object<'a>> {
        self.value(key, Kind::Object, Cursor::coded_object).map(Object::from)
    }

    pub fn i32s(&mut self, key: &str) -> Option<impl ExactSizeIterator<Item = i32> + Clone + use<'a>> {
        let numbers = self.list(key, Kind::Int32Array, Cursor::numbers)?;
        Some(numbers.iter().map(|bytes| i32::from_le_bytes(*bytes)))
    }

    pub fn i64s(&mut self, key: &str) -> Option<impl ExactSizeIterator<Item = i64> + Clone + use<'a>> {
        let numbers = self.list(key, Kind::Int64Array, Cursor::numbers)?;
        Some(numbers.iter().map(|bytes| i64::from_le_bytes(*bytes)))
    }

    pub fn strings(&mut self, key: &str) -> Option<Vec<&'a str>> {
        self.list(key, Kind::StringArray, Cursor::strings)
    }

    pub fn byte_arrays(&mut self, key: &str) -> Option<Vec<&'a [u8]>> {
        self.list(key, Kind::BytesArray, Cursor::byte_arrays)
    }

    pub fn objects(&mut self, key: &str) -> Option<Objects<'a>> {
        self.value(key, Kind::ObjectArray, |cursor| cursor.objects(1))
    }

    pub fn coded_objects(&mut self, key: &str) -> Option<Objects<'a>> {
        self.list(key, Kind::ObjectArray, |cursor| cursor.coded_objects(1))
    }

    pub fn objects_or_empty(&mut self, key: &str) -> Option<Objects<'a>> {
        if self.find(key, Some(Kind::ObjectArray)).is_some() {
            return self.read(|cursor| cursor.objects(1));
        }
        (self.i32s(key)?.len() == 0).then(Objects::default)
    }

    pub fn dictionary(&mut self, key: &str) -> Option<impl Iterator<Item = (Object<'a>, Object<'a>)> + use<'a>> {
        self.value(key, Kind::ObjectDictionary, |cursor| cursor.objects(2)).map(Objects::pairs)
    }

    pub fn raw(&mut self, key: &str) -> Option<Raw<'a>> {
        let kind = self.find(key, None)?;
        if kind == Kind::Object {
            let (hash, data) = self.read(Cursor::coded_object)?;
            return Some(Raw { kind, hash, data });
        }
        let start = self.cursor.rest().ok()?;
        let place = self.cursor.place;
        if self.cursor.skip(kind).is_err() {
            self.cursor.place = 0;
            return None;
        }
        Some(Raw { kind, hash: 0, data: &start[..(self.cursor.place - place) as usize] })
    }

    pub fn required<T>(
        &mut self,
        key: &str,
        read: impl FnOnce(&mut Self, &str) -> Option<T>,
    ) -> Result<T, CodableError> {
        read(self, key).ok_or_else(|| CodableError::MissingKey(key.into()))
    }

    pub fn coded<T>(
        &mut self,
        key: &str,
        read: impl FnOnce(&Raw<'a>) -> Result<T, CodableError>,
    ) -> Result<T, CodableError> {
        let raw = self.required(key, Reader::raw)?;
        read(&raw).map_err(|error| match error {
            CodableError::WrongKind(None) if !raw.kind.is_array() => CodableError::WrongKind(Some(key.into())),
            error => error,
        })
    }

    fn value<T>(
        &mut self,
        key: &str,
        kind: Kind,
        read: impl FnOnce(&mut Cursor<'a>) -> Result<T, Damage>,
    ) -> Option<T> {
        self.find(key, Some(kind))?;
        self.read(read)
    }

    fn list<T>(&mut self, key: &str, kind: Kind, read: impl FnOnce(&mut Cursor<'a>) -> Result<T, Damage>) -> Option<T> {
        self.find(key, Some(kind))?;
        let list = read(&mut self.cursor);
        self.note(list)
    }

    fn read<T>(&mut self, read: impl FnOnce(&mut Cursor<'a>) -> Result<T, Damage>) -> Option<T> {
        let value = read(&mut self.cursor);
        if value.is_err() {
            self.cursor.place = 0;
        }
        self.note(value)
    }

    fn note<T>(&mut self, result: Result<T, Damage>) -> Option<T> {
        if let Err(damage) = result {
            self.damage = Some(damage);
            self.keys = Keys::Unreliable;
        }
        result.ok()
    }

    fn find(&mut self, key: &str, wanted: Option<Kind>) -> Option<Kind> {
        let key = key.as_bytes();
        if matches!(self.keys, Keys::Seen(seen) if seen & mark(key) == 0) {
            return None;
        }
        let start = self.cursor.place;
        let mut seen = 0;
        let mut scan = self.scan(key, wanted, self.cursor.end(), &mut seen);
        if start != 0 && matches!(scan, Ok(Scan::Passed)) {
            self.cursor.place = 0;
            scan = self.scan(key, wanted, start, &mut seen);
        }
        match self.note(scan)? {
            Scan::Found(kind) => Some(kind),
            Scan::Stopped => None,
            Scan::Passed => {
                if matches!(self.keys, Keys::Unknown) && (start == 0 || self.cursor.place == start) {
                    self.keys = Keys::Seen(seen);
                }
                None
            }
        }
    }

    fn scan(&mut self, key: &[u8], wanted: Option<Kind>, end: i64, seen: &mut u64) -> Result<Scan, Damage> {
        while self.cursor.place < end {
            let Some(Field { name, kind }) = self.field()? else {
                self.cursor.place = 0;
                return Ok(Scan::Stopped);
            };
            if name == key {
                if wanted.is_none_or(|wanted| wanted == kind) {
                    return Ok(Scan::Found(kind));
                }
                if kind == Kind::Nil {
                    return Ok(Scan::Stopped);
                }
            }
            *seen |= mark(name);
            if self.cursor.skip(kind).is_err() {
                self.cursor.place = 0;
                return Ok(Scan::Stopped);
            }
        }
        Ok(Scan::Passed)
    }

    fn field(&mut self) -> Result<Option<Field<'a>>, Damage> {
        let [length] = self.cursor.array()?;
        let name = usize::try_from(length as i8).ok().and_then(|length| self.cursor.take(length).ok());
        let kind = self.cursor.array().ok().and_then(|[kind]| Kind::from_byte(kind));
        Ok(name.zip(kind).map(|(name, kind)| Field { name, kind }))
    }
}

fn mark(key: &[u8]) -> u64 {
    let ends = match key {
        [] => 0,
        [first, .., last] => usize::from(*first) * 7 + usize::from(*last),
        [only] => usize::from(*only),
    };
    1 << ((ends + key.len() * 11) % 64)
}
