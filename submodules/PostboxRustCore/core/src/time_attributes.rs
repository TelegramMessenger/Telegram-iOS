use std::rc::Rc;

use crate::ids::{MessageId, PeerId};
use crate::key::{Key, KeyBytes};
use crate::value_box::{TableSpec, ValueBox};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct TimeAttribute {
    pub tag: u16,
    pub timestamp: i32,
    pub id: MessageId,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum TimeAttributeOperation {
    Add(TimeAttribute),
    Remove(TimeAttribute),
}

pub struct TimeAttributeTables {
    value_box: Rc<ValueBox>,
    index: TableSpec,
    attributes: TableSpec,
}

fn key(entry: TimeAttribute) -> Key {
    let TimeAttribute { tag, timestamp, id } = entry;
    let start = Key::new().with_native_u16(tag).with_i32(timestamp);
    start.with_i64(id.peer.to_i64()).with_i32(id.namespace).with_i32(id.id)
}

fn index_key(tag: u16, id: MessageId) -> Key {
    Key::new().with_native_u16(tag).with_i64(id.peer.to_i64()).with_i32(id.namespace).with_i32(id.id)
}

impl TimeAttributeTables {
    pub fn new(value_box: Rc<ValueBox>, index: i32, attributes: i32) -> Self {
        Self { value_box, index: TableSpec::compact(index), attributes: TableSpec::compact(attributes) }
    }

    fn timestamp(&self, tag: u16, id: MessageId) -> Option<i32> {
        let value = self.value_box.get(self.index, &index_key(tag, id))?;
        value.get(..4)?.try_into().ok().map(i32::from_le_bytes)
    }

    pub fn set(&self, entry: TimeAttribute, operations: &mut Vec<TimeAttributeOperation>) {
        if let Some(timestamp) = self.timestamp(entry.tag, entry.id) {
            if timestamp == entry.timestamp {
                return;
            }
            let previous = TimeAttribute { timestamp, ..entry };
            self.value_box.remove(self.attributes, &key(previous), false);
            operations.push(TimeAttributeOperation::Remove(previous));
        }
        self.value_box.set(self.attributes, &key(entry), &[]);
        self.value_box.set(self.index, &index_key(entry.tag, entry.id), &entry.timestamp.to_le_bytes());
        operations.push(TimeAttributeOperation::Add(entry));
    }

    pub fn remove(&self, tag: u16, id: MessageId, operations: &mut Vec<TimeAttributeOperation>) {
        let timestamp = self.timestamp(tag, id);
        let entry = TimeAttribute { tag, timestamp: timestamp.unwrap_or(0), id };
        if timestamp.is_some() {
            self.value_box.remove(self.attributes, &key(entry), false);
            self.value_box.remove(self.index, &index_key(tag, id), false);
        }
        operations.push(TimeAttributeOperation::Remove(entry));
    }

    pub fn first(&self, tag: u16) -> Option<TimeAttribute> {
        let bound = |tag: u16| Key::new().with_native_u16(tag).with_i8(0);
        let mut first = None;
        self.value_box.range_keys(self.attributes, &bound(tag), &bound(tag.wrapping_add(1)), 1, |key| {
            let id = MessageId { peer: PeerId::from_i64(key.i64_at(6)), namespace: key.i32_at(14), id: key.i32_at(18) };
            first = Some(TimeAttribute { tag, timestamp: key.i32_at(2), id });
            false
        });
        first
    }
}

pub struct TimeAttributesView {
    tag: u16,
    first: Option<TimeAttribute>,
}

impl TimeAttributesView {
    pub fn new(tables: &TimeAttributeTables, tag: u16) -> Self {
        Self { tag, first: tables.first(tag) }
    }

    pub fn first(&self) -> Option<TimeAttribute> {
        self.first
    }

    pub fn replay(&mut self, tables: &TimeAttributeTables, operations: &[TimeAttributeOperation]) -> bool {
        let is_affected = operations.iter().any(|operation| match operation {
            TimeAttributeOperation::Add(entry) | TimeAttributeOperation::Remove(entry) => entry.tag == self.tag,
        });
        let first = if is_affected { tables.first(self.tag) } else { self.first };
        std::mem::replace(&mut self.first, first) != first
    }
}
