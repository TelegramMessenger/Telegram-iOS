use std::cell::RefCell;
use std::collections::{BTreeMap, BTreeSet};
use std::rc::Rc;

use crate::buffer::Reader;
use crate::ids::{IdRange, MessageId, MessageIndex, PeerId};
use crate::key::{Key, KeyBytes};
use crate::message::{flags, NewMessage};
use crate::seed::Seed;
use crate::value_box::{TableSpec, ValueBox};

const INCOMING: u8 = 1 << 1;
const GLOBAL_ID_LENGTH: usize = 12;

pub enum IndexOperation {
    Insert(NewMessage),
    InsertExisting(NewMessage),
    Remove(MessageIndex),
    Update(MessageIndex, NewMessage),
    UpdateTimestamp(MessageIndex, i32),
}

pub struct MessageIndexTable {
    value_box: Rc<ValueBox>,
    seed: Rc<Seed>,
    spec: TableSpec,
    global_ids: TableSpec,
    namespaces: RefCell<BTreeMap<PeerId, BTreeSet<i32>>>,
}

fn key(id: MessageId) -> Key {
    namespace_key(id.peer, id.namespace).with_i32(id.id)
}

fn namespace_key(peer: PeerId, namespace: i32) -> Key {
    Key::from_i64(peer.to_i64()).with_i32(namespace)
}

fn read_timestamp(value: &[u8]) -> i32 {
    let mut input = Reader::new(value);
    input.i8();
    input.i32().unwrap_or(0)
}

impl MessageIndexTable {
    pub fn new(value_box: Rc<ValueBox>, seed: Rc<Seed>, id: i32, global_ids: i32) -> Self {
        Self {
            value_box,
            seed,
            spec: TableSpec::compact(id),
            global_ids: TableSpec::int64(global_ids),
            namespaces: RefCell::default(),
        }
    }

    pub fn get(&self, id: MessageId) -> Option<MessageIndex> {
        self.value_box.get(self.spec, &key(id)).map(|value| MessageIndex { id, timestamp: read_timestamp(&value) })
    }

    pub fn exists(&self, id: MessageId) -> bool {
        self.value_box.exists(self.spec, &key(id))
    }

    fn insert(&self, message: NewMessage, operations: &mut Vec<IndexOperation>) {
        let MessageIndex { id, timestamp } = message.index;
        let mut value = vec![if flags::is_incoming(message.data.flags) { INCOMING } else { 0 }];
        value.extend(timestamp.to_le_bytes());
        self.value_box.set(self.spec, &key(id), &value);
        if self.seed.has_global_ids(id.peer, id.namespace) {
            self.value_box.set(self.global_ids, &Key::from_i64(id.id.into()), &id.to_bytes()[..GLOBAL_ID_LENGTH]);
        }
        operations.push(IndexOperation::Insert(message));
    }

    fn remove_index(&self, index: MessageIndex, operations: &mut Vec<IndexOperation>) {
        self.value_box.remove(self.spec, &key(index.id), false);
        if self.seed.has_global_ids(index.id.peer, index.id.namespace) {
            self.value_box.remove(self.global_ids, &Key::from_i64(index.id.id.into()), false);
        }
        operations.push(IndexOperation::Remove(index));
    }

    pub fn add(&self, message: NewMessage, operations: &mut Vec<IndexOperation>) {
        let index = message.index;
        match self.get(index.id) {
            Some(current) if current.timestamp == index.timestamp => {
                operations.push(IndexOperation::InsertExisting(message));
            }
            Some(current) => {
                self.remove_index(current, operations);
                self.insert(message, operations);
            }
            None => {
                self.insert(message, operations);
                if let Some(namespaces) = self.namespaces.borrow_mut().get_mut(&index.id.peer) {
                    namespaces.insert(index.id.namespace);
                }
            }
        }
    }

    pub fn remove(&self, id: MessageId, operations: &mut Vec<IndexOperation>) {
        if let Some(index) = self.get(id) {
            self.remove_index(index, operations);
        }
    }

    pub fn update(&self, id: MessageId, message: NewMessage) -> Vec<IndexOperation> {
        let Some(previous) = self.get(id) else { return Vec::new() };
        if previous == message.index {
            return vec![IndexOperation::Update(previous, message)];
        }
        let mut steps = Vec::new();
        self.remove_index(previous, &mut steps);
        self.add(message.clone(), &mut steps);
        let mut operations = Vec::new();
        for step in steps {
            match step {
                IndexOperation::Remove(index) if index == previous => {
                    operations.push(IndexOperation::Update(previous, message.clone()));
                }
                IndexOperation::Insert(inserted) if inserted.index == message.index => {}
                IndexOperation::InsertExisting(existing) if existing.index == message.index => {
                    operations =
                        vec![IndexOperation::Remove(previous), IndexOperation::Update(existing.index, message.clone())];
                }
                step => operations.push(step),
            }
        }
        operations
    }

    pub fn update_timestamp(&self, id: MessageId, timestamp: i32) -> Option<IndexOperation> {
        let mut value = self.value_box.get(self.spec, &key(id))?;
        let previous = MessageIndex { id, timestamp: read_timestamp(&value) };
        if previous.timestamp == timestamp {
            return None;
        }
        value.get_mut(1..5)?.copy_from_slice(&timestamp.to_le_bytes());
        self.value_box.set(self.spec, &key(id), &value);
        Some(IndexOperation::UpdateTimestamp(previous, timestamp))
    }

    pub fn global(&self, id: i32) -> Option<MessageId> {
        let value = self.value_box.get(self.global_ids, &Key::from_i64(id.into()))?;
        let input = &mut Reader::new(&value);
        Some(MessageId { peer: PeerId::from_i64(input.i64()?), namespace: input.i32()?, id })
    }

    fn indices(&self, peer: PeerId, namespace: i32, start: &Key, end: &Key, limit: i64) -> Vec<MessageIndex> {
        let mut indices = Vec::new();
        self.value_box.range(self.spec, start, end, limit, |key, value| {
            indices.push(MessageIndex {
                id: MessageId { peer, namespace, id: key.i32_at(12) },
                timestamp: read_timestamp(value),
            });
            true
        });
        indices
    }

    pub fn top(&self, peer: PeerId, namespace: i32) -> Option<MessageIndex> {
        let bound = namespace_key(peer, namespace);
        self.indices(peer, namespace, &bound.successor(), &bound, 1).pop()
    }

    pub fn in_range(
        &self,
        peer: PeerId,
        namespace: i32,
        range: &IdRange,
        from_upper: bool,
        limit: i64,
    ) -> Vec<MessageIndex> {
        let limit = if limit > i32::MAX.into() { 0 } else { limit };
        let low = key(MessageId { peer, namespace, id: *range.start() }).predecessor();
        let high = key(MessageId { peer, namespace, id: *range.end() }).successor();
        let (start, end) = if from_upper { (high, low) } else { (low, high) };
        self.indices(peer, namespace, &start, &end, limit)
    }

    pub fn namespaces(&self, peer: PeerId) -> BTreeSet<i32> {
        if let Some(namespaces) = self.namespaces.borrow().get(&peer) {
            return namespaces.clone();
        }
        let mut start = Key::from_i64(peer.to_i64());
        let end = start.successor();
        let mut namespaces = BTreeSet::new();
        loop {
            let mut found = None;
            self.value_box.range_keys(self.spec, &start, &end, 1, |key| {
                found = Some(key.i32_at(8));
                false
            });
            let Some(namespace) = found else { break };
            namespaces.insert(namespace);
            start = namespace_key(peer, namespace + 1);
        }
        self.namespaces.borrow_mut().insert(peer, namespaces.clone());
        namespaces
    }

    pub fn clear_memory_cache(&self) {
        self.namespaces.borrow_mut().clear();
    }

    pub fn closest(&self, id: MessageId) -> Option<MessageIndex> {
        let bound = namespace_key(id.peer, id.namespace);
        let near = |start: Key, end: &Key| self.indices(id.peer, id.namespace, &start, end, 1).pop();
        self.get(id)
            .or_else(|| near(key(id).successor(), &bound))
            .or_else(|| near(key(id).predecessor(), &bound.successor()))
    }

    pub fn incoming_in_range(&self, peer: PeerId, namespace: i32, range: &IdRange) -> i32 {
        let bound = |id: i32| key(MessageId { peer, namespace, id });
        let (low, high) = (bound(*range.start()).predecessor(), bound(*range.end()).successor());
        let mut count = 0;
        self.value_box.range(self.spec, &low, &high, 0, |_, value| {
            count += i32::from(value[0] & INCOMING != 0);
            true
        });
        count
    }

    pub fn below(&self, id: MessageId) -> Option<MessageIndex> {
        if id.id <= 0 {
            return None;
        }
        self.indices(id.peer, id.namespace, &key(id), &namespace_key(id.peer, id.namespace), 1).pop()
    }

    pub fn above(&self, id: MessageId) -> Option<MessageIndex> {
        if id.id == i32::MAX {
            return None;
        }
        let end = namespace_key(id.peer, id.namespace).successor();
        self.indices(id.peer, id.namespace, &key(id), &end, 1).pop().filter(|index| index.id.id > id.id)
    }
}
