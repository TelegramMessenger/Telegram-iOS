use std::collections::{HashMap, VecDeque};
use std::hash::Hash;
use std::sync::OnceLock;
use std::time::Instant;

use crate::host::Object;
use crate::ids::{IdRange, MessageId, PeerId};
use crate::message::StoreMessage;

const LIFETIME: f64 = 300.0;
const DELETED_CAPACITY: usize = 10_000;
const DELETED_RANGE_CAPACITY: usize = 64;
const EDITED_CAPACITY: usize = 1000;

pub fn uptime() -> f64 {
    static START: OnceLock<Instant> = OnceLock::new();
    START.get_or_init(Instant::now).elapsed().as_secs_f64()
}

struct Entry<V> {
    value: V,
    time: f64,
    sequence: u64,
}

struct RecentRecord<K, V> {
    lifetime: f64,
    capacity: usize,
    entries: HashMap<K, Entry<V>>,
    order: VecDeque<(K, f64, u64)>,
    next_sequence: u64,
}

impl<K: Copy + Eq + Hash, V> RecentRecord<K, V> {
    fn new(lifetime: f64, capacity: usize) -> Self {
        Self { lifetime, capacity, entries: HashMap::new(), order: VecDeque::new(), next_sequence: 0 }
    }

    fn add(&mut self, key: K, value: V, now: f64) {
        self.prune(now);
        let sequence = self.next_sequence;
        self.next_sequence += 1;
        self.entries.insert(key, Entry { value, time: now, sequence });
        self.order.push_back((key, now, sequence));
        if self.order.len() > self.capacity {
            self.drop_oldest();
        }
    }

    fn get(&self, key: K, since: f64, now: f64) -> Option<&V> {
        let is_recent = |entry: &&Entry<V>| now - entry.time < self.lifetime && entry.time >= since;
        self.entries.get(&key).filter(is_recent).map(|entry| &entry.value)
    }

    fn prune(&mut self, now: f64) {
        while self.order.front().is_some_and(|(_, time, _)| now - time >= self.lifetime) {
            self.drop_oldest();
        }
    }

    fn drop_oldest(&mut self) {
        if let Some((key, _, sequence)) = self.order.pop_front() {
            if self.entries.get(&key).is_some_and(|entry| entry.sequence == sequence) {
                self.entries.remove(&key);
            }
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
enum DeletedId {
    Message(MessageId),
    Global(i32),
}

struct DeletedRange {
    peer: PeerId,
    namespace: i32,
    ids: IdRange,
    time: f64,
}

pub struct DeletedMessages {
    ids: RecentRecord<DeletedId, ()>,
    ranges: VecDeque<DeletedRange>,
    range_capacity: usize,
}

impl Default for DeletedMessages {
    fn default() -> Self {
        Self::new(LIFETIME, DELETED_CAPACITY, DELETED_RANGE_CAPACITY)
    }
}

impl DeletedMessages {
    pub fn new(lifetime: f64, capacity: usize, range_capacity: usize) -> Self {
        Self { ids: RecentRecord::new(lifetime, capacity), ranges: VecDeque::new(), range_capacity }
    }

    pub fn add_messages(&mut self, ids: &[MessageId], now: f64) {
        ids.iter().for_each(|id| self.ids.add(DeletedId::Message(*id), (), now));
    }

    pub fn add_global_ids(&mut self, ids: &[i32], now: f64) {
        ids.iter().for_each(|id| self.ids.add(DeletedId::Global(*id), (), now));
    }

    pub fn add_range(&mut self, peer: PeerId, namespace: i32, ids: IdRange, now: f64) {
        let lifetime = self.ids.lifetime;
        self.ranges.retain(|range| now - range.time < lifetime);
        self.ranges.push_back(DeletedRange { peer, namespace, ids, time: now });
        if self.ranges.len() > self.range_capacity {
            self.ranges.pop_front();
        }
    }

    pub fn forget(&mut self, peer: PeerId) {
        let is_kept = |id: &DeletedId| !matches!(id, DeletedId::Message(id) if id.peer == peer);
        self.ids.entries.retain(|id, _| is_kept(id));
        self.ids.order.retain(|(id, _, _)| is_kept(id));
        self.ranges.retain(|range| range.peer != peer);
    }

    pub fn contains(&self, id: MessageId, matches_global_id: bool, now: f64) -> bool {
        let is_deleted = |id| self.ids.get(id, f64::NEG_INFINITY, now).is_some();
        is_deleted(DeletedId::Message(id))
            || matches_global_id && is_deleted(DeletedId::Global(id.id))
            || self.ranges.iter().any(|range| {
                range.peer == id.peer
                    && range.namespace == id.namespace
                    && range.ids.contains(&id.id)
                    && now - range.time < self.ids.lifetime
            })
    }
}

pub struct EditedMessages {
    edits: RecentRecord<MessageId, StoreMessage>,
    parts: RecentRecord<(MessageId, i32), Object>,
}

impl Default for EditedMessages {
    fn default() -> Self {
        Self::new(LIFETIME, EDITED_CAPACITY)
    }
}

impl EditedMessages {
    pub fn new(lifetime: f64, capacity: usize) -> Self {
        Self { edits: RecentRecord::new(lifetime, capacity), parts: RecentRecord::new(lifetime, capacity) }
    }

    pub fn add(&mut self, message: StoreMessage, now: f64) {
        let Some(id) = message.id else { return };
        let id = MessageId { peer: message.peer, namespace: message.namespace, id };
        self.edits.add(id, message, now);
        self.parts.entries.retain(|(other, _), _| *other != id);
    }

    pub fn add_part(&mut self, id: MessageId, part: i32, value: Object, now: f64) {
        self.parts.add((id, part), value, now);
    }

    pub fn edit(&self, id: MessageId, since: f64, now: f64) -> Option<&StoreMessage> {
        self.edits.get(id, since, now)
    }

    pub fn part(&self, id: MessageId, part: i32, since: f64, now: f64) -> Option<&Object> {
        self.parts.get((id, part), since, now)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const PEER: PeerId = PeerId { namespace: 2, id: 7 };

    fn message(id: i32) -> MessageId {
        MessageId { peer: PEER, namespace: 0, id }
    }

    #[test]
    fn a_repeated_id_lives_until_its_last_deletion_expires() {
        let mut deleted = DeletedMessages::new(10.0, 8, 8);
        deleted.add_messages(&[message(5)], 0.0);
        deleted.add_messages(&[message(5)], 5.0);
        deleted.add_global_ids(&[9], 10.0);
        assert!(deleted.contains(message(5), false, 10.0));
        assert!(!deleted.contains(message(5), false, 15.0));
        assert!(!deleted.contains(message(9), false, 10.0));
        assert!(deleted.contains(message(9), true, 10.0));
    }

    #[test]
    fn the_oldest_ids_leave_first() {
        let mut deleted = DeletedMessages::new(10.0, 2, 1);
        deleted.add_global_ids(&[1, 2, 3], 0.0);
        deleted.add_range(PEER, 0, 10..=20, 0.0);
        deleted.add_range(PEER, 0, 30..=40, 0.0);
        let left = [1, 2, 3, 15, 35].map(|id| deleted.contains(message(id), true, 0.0));
        assert_eq!(left, [false, true, true, false, true]);
        deleted.forget(PEER);
        assert!(deleted.contains(message(3), true, 0.0));
        assert!(!deleted.contains(message(35), true, 0.0));
    }

    #[test]
    fn an_edit_replaces_the_parts_received_before_it() {
        let mut edited = EditedMessages::new(10.0, 8);
        edited.add_part(message(5), 1, Object::from("old"), 0.0);
        edited.add_part(message(6), 1, Object::from("other"), 0.0);
        edited.add(StoreMessage::new(message(5), 100), 1.0);
        assert!(edited.part(message(5), 1, 0.0, 1.0).is_none());
        assert!(edited.part(message(6), 1, 0.0, 1.0).is_some());
        assert!(edited.edit(message(5), 1.0, 1.0).is_some());
        assert!(edited.edit(message(5), 2.0, 2.0).is_none());
    }
}
