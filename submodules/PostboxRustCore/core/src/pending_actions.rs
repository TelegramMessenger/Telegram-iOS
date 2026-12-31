use std::cell::RefCell;
use std::collections::BTreeMap;
use std::rc::Rc;

use crate::buffer::Reader;
use crate::host::Object;
use crate::ids::{MessageId, PeerId};
use crate::key::{Key, KeyBytes};
use crate::value_box::{TableSpec, ValueBox};

const ACTIONS: u8 = 0;
const INDEX: u8 = 1;

#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
pub struct SummaryKey {
    pub kind: u32,
    pub peer: PeerId,
    pub namespace: i32,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PendingAction {
    pub id: MessageId,
    pub action: Object,
}

pub enum PendingActionOperation {
    Add(u32, PendingAction),
    Remove(u32, MessageId),
}

#[derive(Default)]
pub struct PendingActionChanges {
    pub operations: Vec<PendingActionOperation>,
    pub summaries: BTreeMap<SummaryKey, i32>,
}

impl PendingActionChanges {
    pub fn is_empty(&self) -> bool {
        self.operations.is_empty() && self.summaries.is_empty()
    }
}

#[derive(Default)]
struct Count {
    value: i32,
    updated: bool,
}

pub struct PendingActionTables {
    value_box: Rc<ValueBox>,
    metadata: TableSpec,
    actions: TableSpec,
    counts: RefCell<BTreeMap<Key, Count>>,
}

fn message_key(id: MessageId) -> Key {
    Key::new().with_u8(ACTIONS).with_i64(id.peer.to_i64()).with_i32(id.namespace).with_i32(id.id)
}

fn kind_key(kind: u32) -> Key {
    Key::new().with_u8(INDEX).with_u32(kind)
}

fn forward_key(id: MessageId, kind: u32) -> Key {
    message_key(id).with_u32(kind)
}

fn reverse_key(id: MessageId, kind: u32) -> Key {
    kind_key(kind).with_i64(id.peer.to_i64()).with_i32(id.namespace).with_i32(id.id)
}

fn namespace_count_key(peer: PeerId, namespace: i32) -> Key {
    Key::new().with_u8(0).with_i64(peer.to_i64()).with_i32(namespace)
}

fn kind_count_key(key: SummaryKey) -> Key {
    Key::new().with_u8(1).with_i64(key.peer.to_i64()).with_i32(key.namespace).with_u32(key.kind)
}

impl PendingActionTables {
    pub fn new(value_box: Rc<ValueBox>, metadata: i32, actions: i32) -> Self {
        Self {
            value_box,
            metadata: TableSpec::compact(metadata),
            actions: TableSpec::compact(actions),
            counts: RefCell::default(),
        }
    }

    fn with_count<T>(&self, key: Key, f: impl FnOnce(&mut Count) -> T) -> T {
        let mut counts = self.counts.borrow_mut();
        f(counts.entry(key).or_insert_with_key(|key| Count {
            value: self.value_box.get(self.metadata, key).and_then(|value| Reader::new(&value).i32()).unwrap_or(0),
            updated: false,
        }))
    }

    fn add_count(&self, key: Key, value: i32) -> i32 {
        self.with_count(key, |count| {
            count.updated |= value != 0;
            count.value += value;
            count.value
        })
    }

    pub fn count(&self, key: SummaryKey) -> i32 {
        self.with_count(kind_count_key(key), |count| count.value)
    }

    pub fn action(&self, id: MessageId, kind: u32) -> Option<Object> {
        self.value_box.get(self.actions, &forward_key(id, kind))
    }

    fn change_count(&self, id: MessageId, kind: u32, value: i32, changes: &mut PendingActionChanges) {
        let key = SummaryKey { kind, peer: id.peer, namespace: id.namespace };
        changes.summaries.insert(key, self.add_count(kind_count_key(key), value));
        self.add_count(namespace_count_key(id.peer, id.namespace), value);
    }

    fn remove(&self, id: MessageId, kind: u32, changes: &mut PendingActionChanges) {
        changes.operations.push(PendingActionOperation::Remove(kind, id));
        self.value_box.remove(self.actions, &forward_key(id, kind), false);
        self.value_box.remove(self.actions, &reverse_key(id, kind), false);
        self.change_count(id, kind, -1, changes);
    }

    pub fn set(&self, id: MessageId, kind: u32, action: Option<Object>, changes: &mut PendingActionChanges) {
        let exists = self.action(id, kind).is_some();
        let Some(action) = action else {
            if exists {
                self.remove(id, kind, changes);
            }
            return;
        };
        self.value_box.set(self.actions, &forward_key(id, kind), &action);
        self.value_box.set(self.actions, &reverse_key(id, kind), &[]);
        if exists {
            changes.operations.push(PendingActionOperation::Remove(kind, id));
        } else {
            self.change_count(id, kind, 1, changes);
        }
        changes.operations.push(PendingActionOperation::Add(kind, PendingAction { id, action }));
    }

    pub fn remove_message(&self, id: MessageId, changes: &mut PendingActionChanges) {
        if self.with_count(namespace_count_key(id.peer, id.namespace), |count| count.value) == 0 {
            return;
        }
        let mut kinds = Vec::new();
        let start = message_key(id);
        self.value_box.range_keys(self.actions, &start, &start.successor(), 0, |key| {
            kinds.push(key.u32_at(17));
            true
        });
        for kind in kinds {
            self.remove(id, kind, changes);
        }
    }

    pub fn ids(&self, kind: u32) -> Vec<MessageId> {
        let mut ids = Vec::new();
        let start = kind_key(kind);
        self.value_box.range_keys(self.actions, &start, &start.successor(), 0, |key| {
            ids.push(MessageId {
                peer: PeerId::from_i64(key.i64_at(5)),
                namespace: key.i32_at(13),
                id: key.i32_at(17),
            });
            true
        });
        ids
    }

    pub fn actions(&self, kind: u32) -> Vec<PendingAction> {
        self.ids(kind)
            .into_iter()
            .filter_map(|id| self.action(id, kind).map(|action| PendingAction { id, action }))
            .collect()
    }

    pub fn clear_memory_cache(&self) {
        self.counts.borrow_mut().retain(|_, count| count.updated);
    }

    pub fn before_commit(&self) {
        for (key, count) in self.counts.borrow_mut().iter_mut().filter(|(_, count)| count.updated) {
            self.value_box.set(self.metadata, key, &count.value.to_le_bytes());
            count.updated = false;
        }
    }
}

pub struct PendingActionsView {
    kind: u32,
    entries: Vec<PendingAction>,
}

impl PendingActionsView {
    pub fn new(tables: &PendingActionTables, kind: u32) -> Self {
        Self { kind, entries: tables.actions(kind) }
    }

    pub fn entries(&self) -> &[PendingAction] {
        &self.entries
    }

    pub fn replay(&mut self, operations: &[PendingActionOperation]) -> bool {
        let mut updated = false;
        for operation in operations {
            match operation {
                PendingActionOperation::Add(kind, action) if *kind == self.kind => {
                    let after = self.entries.iter().rposition(|entry| entry.id < action.id);
                    self.entries.insert(after.map_or(0, |index| index + 1), action.clone());
                    updated = true;
                }
                PendingActionOperation::Remove(kind, id) if *kind == self.kind => {
                    if let Some(index) = self.entries.iter().position(|entry| entry.id == *id) {
                        self.entries.remove(index);
                        updated = true;
                    }
                }
                _ => {}
            }
        }
        updated
    }
}

pub struct PendingActionsSummaryView {
    key: SummaryKey,
    count: i32,
}

impl PendingActionsSummaryView {
    pub fn new(tables: &PendingActionTables, key: SummaryKey) -> Self {
        Self { key, count: tables.count(key) }
    }

    pub fn count(&self) -> i32 {
        self.count
    }

    pub fn replay(&mut self, summaries: &BTreeMap<SummaryKey, i32>) -> bool {
        let updated = summaries.get(&self.key);
        if let Some(count) = updated {
            self.count = *count;
        }
        updated.is_some()
    }
}
