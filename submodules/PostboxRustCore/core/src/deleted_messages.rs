use std::collections::{HashMap, VecDeque};
use std::time::{Duration, Instant};

use crate::ids::{IdRange, MessageId, PeerId};

const LIFETIME: Duration = Duration::from_secs(300);
const CAPACITY: usize = 10_000;
const RANGE_CAPACITY: usize = 64;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
enum DeletedId {
    Message(MessageId),
    Global(i32),
}

struct Entry {
    id: DeletedId,
    time: Instant,
    sequence: u64,
}

struct DeletedRange {
    peer: PeerId,
    namespace: i32,
    ids: IdRange,
    time: Instant,
}

#[derive(Default)]
pub struct DeletedMessages {
    last: HashMap<DeletedId, (Instant, u64)>,
    order: VecDeque<Entry>,
    ranges: Vec<DeletedRange>,
    next_sequence: u64,
}

fn is_recent(now: Instant, time: Instant) -> bool {
    now.duration_since(time) < LIFETIME
}

impl DeletedMessages {
    fn add(&mut self, ids: impl IntoIterator<Item = DeletedId>, time: Instant) {
        self.prune(time);
        for id in ids {
            let sequence = self.next_sequence;
            self.next_sequence += 1;
            self.last.insert(id, (time, sequence));
            self.order.push_back(Entry { id, time, sequence });
        }
        while self.order.len() > CAPACITY {
            self.drop_oldest();
        }
    }

    pub fn add_messages(&mut self, ids: &[MessageId]) {
        self.add(ids.iter().copied().map(DeletedId::Message), Instant::now());
    }

    pub fn add_global_ids(&mut self, ids: &[i32]) {
        self.add(ids.iter().copied().map(DeletedId::Global), Instant::now());
    }

    pub fn add_range(&mut self, peer: PeerId, namespace: i32, ids: IdRange) {
        let time = Instant::now();
        self.prune(time);
        self.ranges.push(DeletedRange { peer, namespace, ids, time });
        if self.ranges.len() > RANGE_CAPACITY {
            self.ranges.remove(0);
        }
    }

    pub fn forget(&mut self, peer: PeerId) {
        let is_kept = |id: &DeletedId| !matches!(id, DeletedId::Message(id) if id.peer == peer);
        self.last.retain(|id, _| is_kept(id));
        self.order.retain(|entry| is_kept(&entry.id));
        self.ranges.retain(|range| range.peer != peer);
    }

    pub fn contains(&self, id: MessageId, matches_global_id: bool) -> bool {
        self.contains_at(id, matches_global_id, Instant::now())
    }

    fn contains_at(&self, id: MessageId, matches_global_id: bool, now: Instant) -> bool {
        let is_deleted = |id| self.last.get(&id).is_some_and(|(time, _)| is_recent(now, *time));
        is_deleted(DeletedId::Message(id))
            || matches_global_id && is_deleted(DeletedId::Global(id.id))
            || self.ranges.iter().any(|range| {
                range.peer == id.peer
                    && range.namespace == id.namespace
                    && range.ids.contains(&id.id)
                    && is_recent(now, range.time)
            })
    }

    fn prune(&mut self, now: Instant) {
        while self.order.front().is_some_and(|entry| !is_recent(now, entry.time)) {
            self.drop_oldest();
        }
        self.ranges.retain(|range| is_recent(now, range.time));
    }

    fn drop_oldest(&mut self) {
        if let Some(entry) = self.order.pop_front() {
            if self.last.get(&entry.id).is_some_and(|(_, sequence)| *sequence == entry.sequence) {
                self.last.remove(&entry.id);
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const PEER: PeerId = PeerId { namespace: 2, id: 7 };

    #[test]
    fn a_repeated_id_lives_until_its_last_deletion_expires() {
        let start = Instant::now();
        let id = MessageId { peer: PEER, namespace: 0, id: 5 };
        let mut deleted = DeletedMessages::default();
        deleted.add([DeletedId::Message(id)], start);
        deleted.add([DeletedId::Message(id)], start + LIFETIME / 2);
        deleted.add([DeletedId::Global(9)], start + LIFETIME);
        assert!(deleted.contains_at(id, false, start + LIFETIME));
        assert!(!deleted.contains_at(id, false, start + LIFETIME * 2));
        assert!(!deleted.contains_at(MessageId { peer: PEER, namespace: 0, id: 9 }, false, start + LIFETIME));
        assert!(deleted.contains_at(MessageId { peer: PEER, namespace: 0, id: 9 }, true, start + LIFETIME));
    }

    #[test]
    fn the_oldest_ids_leave_first() {
        let start = Instant::now();
        let ids = (0..=CAPACITY as i32).map(DeletedId::Global);
        let mut deleted = DeletedMessages::default();
        deleted.add(ids, start);
        assert!(!deleted.contains_at(MessageId { peer: PEER, namespace: 0, id: 0 }, true, start));
        assert!(deleted.contains_at(MessageId { peer: PEER, namespace: 0, id: 1 }, true, start));
        deleted.forget(PEER);
        assert!(deleted.contains_at(MessageId { peer: PEER, namespace: 0, id: 1 }, true, start));
    }
}
