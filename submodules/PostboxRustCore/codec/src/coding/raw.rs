use super::cursor::Cursor;
use super::{CodableError, Damage, Kind, Reader};

#[derive(Clone)]
pub struct Object<'a> {
    pub hash: i32,
    pub data: &'a [u8],
}

impl<'a> Object<'a> {
    pub fn reader(&self) -> Reader<'a> {
        Reader::new(self.data)
    }
}

impl<'a> From<(i32, &'a [u8])> for Object<'a> {
    fn from((hash, data): (i32, &'a [u8])) -> Self {
        Object { hash, data }
    }
}

#[derive(Clone)]
pub struct Objects<'a> {
    rest: Cursor<'a>,
    left: usize,
}

impl<'a> Objects<'a> {
    pub(super) fn new(rest: Cursor<'a>, left: usize) -> Self {
        Objects { rest, left }
    }

    pub fn pairs(mut self) -> impl Iterator<Item = (Object<'a>, Object<'a>)> {
        std::iter::from_fn(move || Some((self.next()?, self.next()?)))
    }
}

impl<'a> Iterator for Objects<'a> {
    type Item = Object<'a>;

    fn next(&mut self) -> Option<Object<'a>> {
        self.left = self.left.checked_sub(1)?;
        self.rest.object().ok().map(Object::from)
    }

    fn size_hint(&self) -> (usize, Option<usize>) {
        (self.left, Some(self.left))
    }
}

impl ExactSizeIterator for Objects<'_> {}

impl Default for Objects<'_> {
    fn default() -> Self {
        Objects::new(Cursor::new(&[]), 0)
    }
}

#[derive(Clone, Copy)]
pub struct Raw<'a> {
    pub kind: Kind,
    pub hash: i32,
    pub data: &'a [u8],
}

impl<'a> Raw<'a> {
    pub fn object(&self) -> Result<Object<'a>, CodableError> {
        if self.kind != Kind::Object {
            return Err(CodableError::WrongKind(None));
        }
        Ok(Object { hash: self.hash, data: self.data })
    }

    pub fn bytes(&self) -> Result<&'a [u8], CodableError> {
        self.read(Kind::Bytes, |cursor| {
            let bytes = cursor.sized()?;
            if cursor.rest()?.is_empty() {
                Ok(bytes)
            } else {
                Err(Damage::Outside)
            }
        })
    }

    pub fn i32s(&self) -> Result<impl ExactSizeIterator<Item = i32> + Clone + use<'a>, CodableError> {
        let numbers = self.read(Kind::Int32Array, Cursor::numbers)?;
        Ok(numbers.iter().map(|bytes| i32::from_le_bytes(*bytes)))
    }

    pub fn i64s(&self) -> Result<impl ExactSizeIterator<Item = i64> + Clone + use<'a>, CodableError> {
        let numbers = self.read(Kind::Int64Array, Cursor::numbers)?;
        Ok(numbers.iter().map(|bytes| i64::from_le_bytes(*bytes)))
    }

    pub fn strings(&self) -> Result<Vec<&'a str>, CodableError> {
        self.read(Kind::StringArray, Cursor::strings)
    }

    pub fn byte_arrays(&self) -> Result<Vec<&'a [u8]>, CodableError> {
        self.read(Kind::BytesArray, Cursor::coded_byte_arrays)
    }

    pub fn objects(&self) -> Result<Objects<'a>, CodableError> {
        if self.kind == Kind::ObjectDictionary {
            return self.read(Kind::ObjectDictionary, |cursor| cursor.coded_objects(2));
        }
        self.read(Kind::ObjectArray, |cursor| cursor.coded_objects(1))
    }

    fn read<T>(&self, kind: Kind, read: impl FnOnce(&mut Cursor<'a>) -> Result<T, Damage>) -> Result<T, CodableError> {
        if self.kind == kind || self.is_empty_array() {
            return read(&mut Cursor::new(self.data)).map_err(|_| CodableError::Damaged);
        }
        Err(if self.is_damaged_array() { CodableError::Damaged } else { CodableError::WrongKind(None) })
    }

    fn is_empty_array(&self) -> bool {
        self.kind.is_array() && self.data == [0; 4]
    }

    fn is_damaged_array(&self) -> bool {
        let mut cursor = Cursor::new(self.data);
        match self.kind {
            Kind::StringArray => cursor.strings().is_err(),
            kind => kind.is_array() && (cursor.length().is_err() || Cursor::new(self.data).skip(kind).is_err()),
        }
    }
}
