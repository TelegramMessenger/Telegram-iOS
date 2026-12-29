use std::cell::RefCell;
use std::collections::BTreeSet;
use std::rc::Rc;

use crate::ids::{IdRange, MessageId, MessageIndex, PeerId};
use crate::key::{Key, KeyBytes};
use crate::value_box::{TableSpec, ValueBox};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct EntryLocation {
    pub index: i64,
    pub count: i64,
}

#[derive(Debug, Clone, Copy)]
pub struct Start {
    pub index: Option<MessageIndex>,
    pub is_inclusive: bool,
}

impl Start {
    pub const EDGE: Self = Self { index: None, is_inclusive: false };

    pub const fn at(index: MessageIndex) -> Self {
        Self { index: Some(index), is_inclusive: true }
    }

    pub const fn after(index: MessageIndex) -> Self {
        Self { index: Some(index), is_inclusive: false }
    }
}

#[derive(Clone)]
pub struct MessageList {
    value_box: Rc<ValueBox>,
    spec: TableSpec,
    prefix: Key,
    peer: PeerId,
    namespace: i32,
}

pub fn read_index(peer: PeerId, key: &[u8]) -> MessageIndex {
    let end = key.len();
    MessageIndex {
        id: MessageId { peer, namespace: key.i32_at(end - 12), id: key.i32_at(end - 4) },
        timestamp: key.i32_at(end - 8),
    }
}

impl MessageList {
    pub fn new(value_box: &Rc<ValueBox>, spec: TableSpec, space: Key, peer: PeerId, namespace: i32) -> Self {
        Self { value_box: value_box.clone(), spec, prefix: space.with_i32(namespace), peer, namespace }
    }

    pub fn peer(&self) -> PeerId {
        self.peer
    }

    pub fn namespace(&self) -> i32 {
        self.namespace
    }

    pub fn key(&self, index: MessageIndex) -> Key {
        self.prefix.clone().with_i32(index.timestamp).with_i32(index.id.id)
    }

    pub fn add(&self, index: MessageIndex) {
        self.value_box.set(self.spec, &self.key(index), &[]);
    }

    pub fn remove(&self, index: MessageIndex) {
        self.value_box.remove(self.spec, &self.key(index), false);
    }

    pub fn contains(&self, index: MessageIndex) -> bool {
        self.value_box.exists(self.spec, &self.key(index))
    }

    fn indices(&self, start: &Key, end: &Key, limit: usize) -> Vec<MessageIndex> {
        let mut indices = Vec::new();
        self.value_box.range_keys(self.spec, start, end, limit as i64, |key| {
            indices.push(read_index(self.peer, key));
            true
        });
        indices
    }

    pub fn all(&self) -> Vec<MessageIndex> {
        self.indices(&self.prefix, &self.prefix.successor(), 0)
    }

    pub fn earlier(&self, start: Start, minimum: Option<MessageIndex>, limit: usize) -> Vec<MessageIndex> {
        let from = match start.index.map(|index| self.key(index)) {
            Some(key) if start.is_inclusive => key.successor(),
            Some(key) => key,
            None => self.prefix.successor(),
        };
        self.indices(&from, &minimum.map_or_else(|| self.prefix.clone(), |index| self.key(index)), limit)
    }

    pub fn later(&self, start: Start, limit: usize) -> Vec<MessageIndex> {
        let from = match start.index.map(|index| self.key(index)) {
            Some(key) if start.is_inclusive => key.predecessor(),
            Some(key) => key,
            None => self.prefix.clone(),
        };
        self.indices(&from, &self.prefix.successor(), limit)
    }

    pub fn between(&self, from: Start, to: Start, limit: usize) -> Vec<MessageIndex> {
        let is_later = from.index < to.index;
        let edge = |bound: Start, is_upper: bool| match bound.index.map(|index| self.key(index)) {
            Some(key) if bound.is_inclusive && is_upper => key.successor(),
            Some(key) if bound.is_inclusive => key.predecessor(),
            Some(key) => key,
            None if is_upper => self.prefix.successor(),
            None => self.prefix.clone(),
        };
        self.indices(&edge(from, !is_later), &edge(to, is_later), limit)
    }

    pub fn in_id_range(
        &self,
        ids: &IdRange,
        after: Option<MessageIndex>,
        before: Option<MessageIndex>,
        from_upper: bool,
        limit: usize,
    ) -> Vec<MessageIndex> {
        let mut low = after.map_or_else(|| self.prefix.clone(), |index| self.key(index));
        let mut high = before.map_or_else(|| self.prefix.successor(), |index| self.key(index));
        if low >= high {
            (low, high) = (self.prefix.clone(), self.prefix.successor());
        }
        let (start, end) = if from_upper { (high, low) } else { (low, high) };
        let mut indices = Vec::new();
        self.value_box.range_keys(self.spec, &start, &end, 0, |key| {
            let index = read_index(self.peer, key);
            if ids.contains(&index.id.id) {
                indices.push(index);
            }
            limit == 0 || indices.len() < limit
        });
        indices
    }

    pub fn count(&self, lower: Option<MessageIndex>, upper: Option<MessageIndex>) -> i64 {
        for index in [lower, upper].into_iter().flatten() {
            assert_eq!(index.id.namespace, self.namespace, "a counted range stays in its namespace");
        }
        let low = match lower {
            Some(index) if index.timestamp > 1 => self.key(index).predecessor(),
            Some(index) => self.key(index),
            None => self.prefix.clone(),
        };
        let high = match upper {
            Some(index) if index.timestamp < i32::MAX - 1 => self.key(index).successor(),
            Some(index) => self.key(index),
            None => self.prefix.successor(),
        };
        self.value_box.count_range(self.spec, &low, &high)
    }

    pub fn latest(&self) -> Option<MessageIndex> {
        self.earlier(Start::EDGE, None, 1).pop()
    }
}

#[derive(Debug, Clone, Copy)]
pub struct MessageListIds {
    pub history: i32,
    pub tags: i32,
    pub threads: i32,
    pub thread_tags: i32,
    pub custom_tags: i32,
    pub custom_tags_with_tags: i32,
}

pub struct MessageLists {
    value_box: Rc<ValueBox>,
    history: TableSpec,
    tags: TableSpec,
    threads: TableSpec,
    thread_tags: TableSpec,
    custom_tags: TableSpec,
    custom_tags_with_tags: TableSpec,
    changed_threads: RefCell<BTreeSet<(PeerId, i64)>>,
}

impl MessageLists {
    pub fn new(value_box: Rc<ValueBox>, ids: MessageListIds) -> Self {
        Self {
            value_box,
            history: TableSpec::binary(ids.history),
            tags: TableSpec::compact(ids.tags),
            threads: TableSpec::compact(ids.threads),
            thread_tags: TableSpec::compact(ids.thread_tags),
            custom_tags: TableSpec::compact(ids.custom_tags),
            custom_tags_with_tags: TableSpec::compact(ids.custom_tags_with_tags),
            changed_threads: RefCell::default(),
        }
    }

    fn list(&self, spec: TableSpec, space: Key, peer: PeerId, namespace: i32) -> MessageList {
        MessageList::new(&self.value_box, spec, space, peer, namespace)
    }

    pub fn history(&self, peer: PeerId, namespace: i32) -> MessageList {
        self.list(self.history, Key::from_i64(peer.to_i64()), peer, namespace)
    }

    pub fn tag(&self, peer: PeerId, namespace: i32, tag: u32) -> MessageList {
        self.list(self.tags, Key::from_i64(peer.to_i64()).with_u32(tag), peer, namespace)
    }

    pub fn thread(&self, peer: PeerId, namespace: i32, thread: i64) -> MessageList {
        self.list(self.threads, Key::from_i64(peer.to_i64()).with_i64(thread), peer, namespace)
    }

    pub fn thread_tag(&self, peer: PeerId, namespace: i32, thread: i64, tag: u32) -> MessageList {
        self.list(self.thread_tags, Key::from_i64(peer.to_i64()).with_i64(thread).with_u32(tag), peer, namespace)
    }

    pub fn custom_tag(
        &self,
        peer: PeerId,
        namespace: i32,
        thread: Option<i64>,
        custom_tag: i32,
        tag: Option<u32>,
    ) -> MessageList {
        let space = Key::from_i64(peer.to_i64()).with_i64(thread.unwrap_or(0)).with_i32(custom_tag);
        match tag {
            Some(tag) => self.list(self.custom_tags_with_tags, space.with_u32(tag), peer, namespace),
            None => self.list(self.custom_tags, space, peer, namespace),
        }
    }

    pub fn note_thread_change(&self, peer: PeerId, thread: i64) {
        self.changed_threads.borrow_mut().insert((peer, thread));
    }

    pub fn take_changed_threads(&self) -> BTreeSet<(PeerId, i64)> {
        self.changed_threads.take()
    }

    pub fn thread_ids(&self, peer: PeerId, namespace: i32) -> Vec<i64> {
        let end = Key::from_i64(peer.to_i64()).successor();
        let mut start = Key::from_i64(peer.to_i64());
        let mut threads = Vec::new();
        loop {
            let mut next = None;
            self.value_box.range_keys(self.threads, &start, &end, 1, |key| {
                next = Some(key.i64_at(8));
                false
            });
            let Some(thread) = next else { return threads };
            if self.thread(peer, namespace, thread).latest().is_some() {
                threads.push(thread);
            }
            start = Key::from_i64(peer.to_i64()).with_i64(thread).successor();
        }
    }
}

pub struct CustomTagIds {
    value_box: Rc<ValueBox>,
    spec: TableSpec,
}

impl CustomTagIds {
    pub fn new(value_box: Rc<ValueBox>, id: i32) -> Self {
        Self { value_box, spec: TableSpec::compact(id) }
    }

    pub fn existing(&self, tag: &[u8]) -> Option<i32> {
        let value = self.value_box.get(self.spec, tag)?;
        value.get(..4)?.try_into().ok().map(i32::from_le_bytes)
    }

    pub fn get(&self, tag: &[u8], next_id: impl FnOnce() -> i32) -> i32 {
        self.existing(tag).unwrap_or_else(|| {
            let id = next_id();
            self.value_box.set(self.spec, tag, &id.to_le_bytes());
            id
        })
    }

    pub fn tag(&self, id: i32) -> Option<Vec<u8>> {
        let mut tag = None;
        self.value_box.scan(self.spec, |key, value| {
            let is_found = value.get(..4) == Some(&id.to_le_bytes());
            if is_found {
                tag = Some(key.to_vec());
            }
            !is_found
        });
        tag
    }
}
