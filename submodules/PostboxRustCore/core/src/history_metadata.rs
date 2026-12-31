use std::cell::Cell;
use std::rc::Rc;

use crate::ids::{MessageId, PeerId};
use crate::key::Key;
use crate::value_box::{TableSpec, ValueBox};

const NEXT_MESSAGE_ID: i8 = 2;
const NEXT_STABLE_ID: i8 = 3;

pub struct HistoryMetadata {
    value_box: Rc<ValueBox>,
    spec: TableSpec,
    next_stable_id: Cell<Option<u32>>,
    is_stable_id_updated: Cell<bool>,
}

fn peer_key(peer: PeerId, prefix: i8) -> Key {
    Key::from_i64(peer.to_i64()).with_i8(prefix)
}

fn number(value: Vec<u8>) -> Option<[u8; 4]> {
    value.get(..4)?.try_into().ok()
}

impl HistoryMetadata {
    pub fn new(value_box: Rc<ValueBox>, id: i32) -> Self {
        Self {
            value_box,
            spec: TableSpec::compact(id),
            next_stable_id: Cell::default(),
            is_stable_id_updated: Cell::default(),
        }
    }

    fn read_i32(&self, key: &Key) -> Option<i32> {
        self.value_box.get(self.spec, key).and_then(number).map(i32::from_le_bytes)
    }

    pub fn next_message_id(&self, peer: PeerId, namespace: i32) -> MessageId {
        let key = peer_key(peer, NEXT_MESSAGE_ID).with_i32(namespace);
        let id = self.read_i32(&key).unwrap_or(1);
        self.value_box.set(self.spec, &key, &(id + 1).to_le_bytes());
        MessageId { peer, namespace, id }
    }

    pub fn next_stable_id(&self) -> u32 {
        let stored = || {
            let value = self.value_box.get(self.spec, &Key::new().with_i8(NEXT_STABLE_ID));
            value.and_then(number).map_or(1, u32::from_le_bytes)
        };
        let id = self.next_stable_id.get().unwrap_or_else(stored);
        self.next_stable_id.set(Some(id + 1));
        self.is_stable_id_updated.set(true);
        id
    }

    pub fn clear_memory_cache(&self) {
        self.next_stable_id.set(None);
        self.is_stable_id_updated.set(false);
    }

    pub fn before_commit(&self) {
        if let Some(id) = self.next_stable_id.get().filter(|_| self.is_stable_id_updated.take()) {
            self.value_box.set(self.spec, &Key::new().with_i8(NEXT_STABLE_ID), &id.to_le_bytes());
        }
    }
}
