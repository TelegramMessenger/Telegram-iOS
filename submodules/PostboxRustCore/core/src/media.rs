use std::rc::Rc;

use crate::buffer::Reader;
use crate::host::Object;
use crate::ids::{MediaId, MessageId, MessageIndex};
use crate::key::Key;
use crate::value_box::{TableSpec, ValueBox};

const SHARED: u8 = 0;
const EMBEDDED: u8 = 1;

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum MediaRow {
    Shared { media: Object, references: i32 },
    Embedded(MessageIndex),
}

pub struct MediaTable {
    value_box: Rc<ValueBox>,
    spec: TableSpec,
}

fn key(id: MediaId) -> Key {
    Key::new().with_i32(id.namespace).with_i64(id.id)
}

fn read(value: &[u8]) -> Option<MediaRow> {
    let (kind, value) = value.split_first()?;
    let input = &mut Reader::new(value);
    match *kind {
        SHARED => Some(MediaRow::Shared { media: input.block()?.to_vec(), references: input.i32()? }),
        EMBEDDED => {
            let id = MessageId::from_bytes(input.take(16)?.try_into().ok()?);
            Some(MediaRow::Embedded(MessageIndex { id, timestamp: input.i32()? }))
        }
        _ => None,
    }
}

impl MediaTable {
    pub fn new(value_box: Rc<ValueBox>, id: i32) -> Self {
        Self { value_box, spec: TableSpec::binary(id) }
    }

    pub fn exists(&self, id: MediaId) -> bool {
        self.value_box.exists(self.spec, &key(id))
    }

    pub fn get(&self, id: MediaId) -> Option<MediaRow> {
        self.value_box.get(self.spec, &key(id)).as_deref().and_then(read)
    }

    pub fn shared(&self, id: MediaId) -> Option<Object> {
        match self.get(id)? {
            MediaRow::Shared { media, .. } => Some(media),
            MediaRow::Embedded(_) => None,
        }
    }

    pub fn set(&self, id: MediaId, row: &MediaRow) {
        let value = match row {
            MediaRow::Shared { media, references } => {
                let length = i32::try_from(media.len()).expect("a length has 32 bits");
                [&[SHARED][..], &length.to_le_bytes(), media, &references.to_le_bytes()].concat()
            }
            MediaRow::Embedded(MessageIndex { id, timestamp }) => {
                [&[EMBEDDED][..], &id.to_bytes(), &timestamp.to_le_bytes()].concat()
            }
        };
        self.value_box.set(self.spec, &key(id), &value);
    }

    pub fn remove(&self, id: MediaId) {
        self.value_box.remove(self.spec, &key(id), false);
    }
}
