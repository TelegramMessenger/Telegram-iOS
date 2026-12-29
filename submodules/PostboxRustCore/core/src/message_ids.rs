use std::cell::RefCell;
use std::collections::BTreeSet;
use std::rc::Rc;

use crate::ids::{MessageId, PeerId};
use crate::key::{Key, KeyBytes};
use crate::value_box::{TableSpec, ValueBox};

pub struct UniqueIdTable {
    value_box: Rc<ValueBox>,
    spec: TableSpec,
}

fn unique_key(peer: PeerId, unique_id: i64) -> Key {
    Key::from_i64(peer.to_i64()).with_i64(unique_id)
}

impl UniqueIdTable {
    pub fn new(value_box: Rc<ValueBox>, id: i32) -> Self {
        Self { value_box, spec: TableSpec::compact(id) }
    }

    pub fn set(&self, unique_id: i64, id: MessageId) {
        self.value_box.set(self.spec, &unique_key(id.peer, unique_id), &id.to_bytes());
    }

    pub fn get(&self, peer: PeerId, unique_id: i64) -> Option<MessageId> {
        let value = self.value_box.get(self.spec, &unique_key(peer, unique_id))?;
        value.first_chunk().map(MessageId::from_bytes)
    }

    pub fn remove(&self, peer: PeerId, unique_id: i64) {
        self.value_box.remove(self.spec, &unique_key(peer, unique_id), false);
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum UnsentOperation {
    Insert(MessageId),
    Remove(MessageId),
}

pub struct UnsentTable {
    value_box: Rc<ValueBox>,
    spec: TableSpec,
}

fn unsent_key(id: MessageId) -> Key {
    Key::new().with_i32(id.namespace).with_i32(id.id).with_i64(id.peer.to_i64())
}

impl UnsentTable {
    pub fn new(value_box: Rc<ValueBox>, id: i32) -> Self {
        Self { value_box, spec: TableSpec::compact(id) }
    }

    pub fn add(&self, id: MessageId, operations: &mut Vec<UnsentOperation>) {
        self.value_box.set(self.spec, &unsent_key(id), &[]);
        operations.push(UnsentOperation::Insert(id));
    }

    pub fn remove(&self, id: MessageId, operations: &mut Vec<UnsentOperation>) {
        self.value_box.remove(self.spec, &unsent_key(id), false);
        operations.push(UnsentOperation::Remove(id));
    }

    pub fn all(&self) -> Vec<MessageId> {
        let mut ids = Vec::new();
        self.value_box.scan_keys(self.spec, |key| {
            ids.push(MessageId { peer: PeerId::from_i64(key.i64_at(8)), namespace: key.i32_at(0), id: key.i32_at(4) });
            true
        });
        ids
    }
}

pub struct FailedTable {
    value_box: Rc<ValueBox>,
    spec: TableSpec,
    peers: RefCell<BTreeSet<PeerId>>,
    messages: RefCell<BTreeSet<MessageId>>,
}

fn failed_key(id: MessageId) -> Key {
    Key::from_i64(id.peer.to_i64()).with_i32(id.namespace).with_i32(id.id)
}

fn read_failed(key: &[u8]) -> MessageId {
    MessageId { peer: PeerId::from_i64(key.i64_at(0)), namespace: key.i32_at(8), id: key.i32_at(12) }
}

impl FailedTable {
    pub fn new(value_box: Rc<ValueBox>, id: i32) -> Self {
        Self { value_box, spec: TableSpec::compact(id), peers: RefCell::default(), messages: RefCell::default() }
    }

    pub fn add(&self, id: MessageId) {
        self.value_box.set(self.spec, &failed_key(id), &[]);
        self.peers.borrow_mut().insert(id.peer);
        self.messages.borrow_mut().insert(id);
    }

    pub fn remove(&self, id: MessageId) {
        self.value_box.remove(self.spec, &failed_key(id), false);
        self.peers.borrow_mut().insert(id.peer);
        self.messages.borrow_mut().remove(&id);
    }

    pub fn first(&self, peer: PeerId) -> Option<MessageId> {
        let start = Key::from_i64(peer.to_i64());
        let mut first = None;
        self.value_box.range_keys(self.spec, &start, &start.successor(), 1, |key| {
            first = Some(read_failed(key));
            false
        });
        self.messages.borrow_mut().extend(first);
        first
    }

    pub fn all(&self) -> Vec<MessageId> {
        let mut ids = Vec::new();
        self.value_box.scan_keys(self.spec, |key| {
            ids.push(read_failed(key));
            true
        });
        ids
    }

    pub fn contains(&self, peer: PeerId) -> bool {
        let start = Key::from_i64(peer.to_i64());
        let mut is_found = false;
        self.value_box.range_keys(self.spec, &start, &start.successor(), 1, |_| {
            is_found = true;
            false
        });
        is_found
    }

    pub fn updated_peers(&self) -> BTreeSet<PeerId> {
        self.peers.borrow().clone()
    }

    pub fn before_commit(&self) {
        self.peers.borrow_mut().clear();
    }
}

pub struct UnsentView {
    ids: BTreeSet<MessageId>,
}

impl UnsentView {
    pub fn new(table: &UnsentTable) -> Self {
        Self { ids: table.all().into_iter().collect() }
    }

    pub fn ids(&self) -> &BTreeSet<MessageId> {
        &self.ids
    }

    pub fn refresh(&mut self, table: &UnsentTable) -> bool {
        crate::view::assign(&mut self.ids, table.all().into_iter().collect())
    }

    pub fn replay(&mut self, operations: &[UnsentOperation]) -> bool {
        operations.iter().fold(false, |is_updated, operation| {
            is_updated
                | match operation {
                    UnsentOperation::Insert(id) => self.ids.insert(*id),
                    UnsentOperation::Remove(id) => self.ids.remove(id),
                }
        })
    }
}

pub struct FailedView {
    peer: PeerId,
    ids: BTreeSet<MessageId>,
}

impl FailedView {
    pub fn new(table: &FailedTable, peer: PeerId) -> Self {
        Self { peer, ids: table.first(peer).into_iter().collect() }
    }

    pub fn ids(&self) -> &BTreeSet<MessageId> {
        &self.ids
    }

    pub fn replay(&mut self, table: &FailedTable) -> bool {
        let ids = table.messages.borrow().iter().filter(|id| id.peer == self.peer).copied().collect();
        let is_updated = self.ids != ids;
        self.ids = ids;
        is_updated
    }
}
