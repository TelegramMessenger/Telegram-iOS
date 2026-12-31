mod cursor;
mod raw;
mod reader;
mod writer;

pub(crate) use cursor::Cursor;
pub use raw::{Object, Objects, Raw};
pub use reader::Reader;
pub use writer::{Entries, Items, Writer};

#[derive(Clone, PartialEq, Eq, Debug)]
pub enum CodableError {
    MissingKey(String),
    WrongKind(Option<String>),
    Damaged,
}

#[derive(Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Debug)]
pub enum Damage {
    Before,
    Outside,
    NegativeLength,
    Count,
    Text,
    UnknownType,
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
#[repr(u8)]
pub enum Kind {
    Int32,
    Int64,
    Bool,
    Double,
    String,
    Object,
    Int32Array,
    Int64Array,
    ObjectArray,
    ObjectDictionary,
    Bytes,
    Nil,
    StringArray,
    BytesArray,
}

impl Kind {
    const ALL: [Kind; 14] = [
        Kind::Int32,
        Kind::Int64,
        Kind::Bool,
        Kind::Double,
        Kind::String,
        Kind::Object,
        Kind::Int32Array,
        Kind::Int64Array,
        Kind::ObjectArray,
        Kind::ObjectDictionary,
        Kind::Bytes,
        Kind::Nil,
        Kind::StringArray,
        Kind::BytesArray,
    ];

    pub fn is_array(self) -> bool {
        matches!(
            self,
            Kind::Int32Array
                | Kind::Int64Array
                | Kind::ObjectArray
                | Kind::ObjectDictionary
                | Kind::StringArray
                | Kind::BytesArray
        )
    }

    pub fn from_byte(byte: u8) -> Option<Kind> {
        Kind::ALL.get(usize::from(byte)).copied()
    }
}
