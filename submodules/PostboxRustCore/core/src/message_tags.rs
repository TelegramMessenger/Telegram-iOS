use std::cell::RefCell;
use std::collections::BTreeSet;
use std::rc::Rc;

use crate::ids::{MessageId, MessageIndex, PeerId};
use crate::key::{Key, KeyBytes};
use crate::message::{single_tags, StoredMessage};
use crate::value_box::{TableSpec, ValueBox};

const MESSAGE: u8 = 0;
const HOLE: u8 = 1;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum GlobalTagEntry {
    Message(MessageIndex),
    Hole(MessageIndex),
}

impl GlobalTagEntry {
    pub const fn index(self) -> MessageIndex {
        match self {
            Self::Message(index) | Self::Hole(index) => index,
        }
    }
}

pub enum GlobalTagOperation {
    InsertMessage(u32, Box<StoredMessage>),
    InsertHole(u32, MessageIndex),
    Remove(Vec<(u32, MessageIndex)>),
    UpdateTimestamp(u32, MessageIndex, i32),
}

pub struct GlobalTagTable {
    value_box: Rc<ValueBox>,
    spec: TableSpec,
    prepared: RefCell<BTreeSet<u32>>,
}

pub struct EntriesAround {
    pub entries: Vec<GlobalTagEntry>,
    pub lower: Option<GlobalTagEntry>,
    pub upper: Option<GlobalTagEntry>,
}

pub(crate) fn global_key(tag: u32, index: MessageIndex) -> Key {
    let MessageIndex { timestamp, id } = index;
    Key::new().with_u32(tag).with_i32(timestamp).with_i32(id.namespace).with_i32(id.id).with_i64(id.peer.to_i64())
}

fn read_global(key: &[u8], value: &[u8]) -> GlobalTagEntry {
    let id = MessageId { peer: PeerId::from_i64(key.i64_at(16)), namespace: key.i32_at(8), id: key.i32_at(12) };
    let index = MessageIndex { id, timestamp: key.i32_at(4) };
    if value.first() == Some(&HOLE) {
        GlobalTagEntry::Hole(index)
    } else {
        GlobalTagEntry::Message(index)
    }
}

impl GlobalTagTable {
    pub fn new(value_box: Rc<ValueBox>, id: i32) -> Self {
        Self { value_box, spec: TableSpec::compact(id), prepared: RefCell::default() }
    }

    fn entries(&self, start: &Key, end: &Key, limit: usize) -> Vec<GlobalTagEntry> {
        let mut entries = Vec::new();
        self.value_box.range(self.spec, start, end, limit as i64, |key, value| {
            entries.push(read_global(key, value));
            true
        });
        entries
    }

    pub fn prepare(&self, tags: u32) {
        for tag in single_tags(tags) {
            if self.prepared.borrow_mut().insert(tag) && self.earlier(tag, None, 1).is_empty() {
                self.add_hole(tag, MessageIndex::HIGHEST);
            }
        }
    }

    pub fn add_message(&self, tag: u32, index: MessageIndex) -> bool {
        self.prepare(tag);
        let is_known = !matches!(self.later(tag, Some(index), 1).first(), Some(GlobalTagEntry::Hole(_)));
        if is_known {
            self.value_box.set(self.spec, &global_key(tag, index), &[MESSAGE]);
        }
        is_known
    }

    pub fn add_hole(&self, tag: u32, index: MessageIndex) {
        self.value_box.set(self.spec, &global_key(tag, index), &[HOLE]);
    }

    pub fn remove(&self, tag: u32, index: MessageIndex) {
        self.value_box.remove(self.spec, &global_key(tag, index), false);
    }

    pub fn get(&self, tag: u32, index: MessageIndex) -> Option<GlobalTagEntry> {
        let key = global_key(tag, index);
        self.value_box.get(self.spec, &key).map(|value| read_global(&key, &value))
    }

    pub fn earlier(&self, tag: u32, index: Option<MessageIndex>, limit: usize) -> Vec<GlobalTagEntry> {
        let bound = Key::new().with_u32(tag);
        let start = index.map_or_else(|| bound.successor(), |index| global_key(tag, index));
        self.entries(&start, &bound, limit)
    }

    pub fn later(&self, tag: u32, index: Option<MessageIndex>, limit: usize) -> Vec<GlobalTagEntry> {
        let bound = Key::new().with_u32(tag);
        let start = index.map_or_else(|| bound.clone(), |index| global_key(tag, index));
        self.entries(&start, &bound.successor(), limit)
    }

    pub fn around(&self, tag: u32, index: MessageIndex, count: usize) -> EntriesAround {
        let bound = Key::new().with_u32(tag);
        let half = count / 2 + 1;
        let mut entries = self.earlier(tag, Some(index), half);
        let mut lower = if entries.len() >= half { entries.pop() } else { None };
        let rest = count - entries.len() + 1;
        let mut later = self.entries(&global_key(tag, index).predecessor(), &bound.successor(), rest);
        let upper = if later.len() >= rest { later.pop() } else { None };
        if let Some(last) = entries.last().filter(|_| entries.len() + later.len() < count) {
            let mut more = self.earlier(tag, Some(last.index()), count - entries.len() - later.len() + 1);
            if more.len() > count - entries.len() + later.len() {
                lower = more.pop();
            }
            entries.extend(more);
        }
        entries.reverse();
        entries.extend(later);
        EntriesAround { entries, lower, upper }
    }

    pub fn all(&self) -> Vec<GlobalTagEntry> {
        let mut entries = Vec::new();
        self.value_box.scan(self.spec, |key, value| {
            entries.push(read_global(key, value));
            true
        });
        entries
    }

    pub fn clear_memory_cache(&self) {
        self.prepared.borrow_mut().clear();
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum LocalTagOperation {
    Insert(u32, MessageId),
    Remove(u32, MessageId),
    Update(u32, MessageId),
}

pub struct LocalTagTable {
    value_box: Rc<ValueBox>,
    spec: TableSpec,
}

pub(crate) fn local_key(tag: u32, id: MessageId) -> Key {
    Key::new().with_u32(tag).with_i32(id.namespace).with_i32(id.id).with_i64(id.peer.to_i64())
}

impl LocalTagTable {
    pub fn new(value_box: Rc<ValueBox>, id: i32) -> Self {
        Self { value_box, spec: TableSpec::compact(id) }
    }

    pub fn set(&self, id: MessageId, tags: u32, previous: u32, operations: &mut Vec<LocalTagOperation>) {
        for tag in single_tags(tags & !previous) {
            self.value_box.set(self.spec, &local_key(tag, id), &[]);
            operations.push(LocalTagOperation::Insert(tag, id));
        }
        for tag in single_tags(previous & !tags) {
            self.value_box.remove(self.spec, &local_key(tag, id), false);
            operations.push(LocalTagOperation::Remove(tag, id));
        }
    }

    pub fn get(&self, tag: u32) -> Vec<MessageId> {
        let start = Key::new().with_u32(tag);
        let mut ids = Vec::new();
        self.value_box.range_keys(self.spec, &start, &start.successor(), 0, |key| {
            ids.push(MessageId { peer: PeerId::from_i64(key.i64_at(12)), namespace: key.i32_at(4), id: key.i32_at(8) });
            true
        });
        ids
    }
}
