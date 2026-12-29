use std::cell::{Cell, RefCell};
use std::collections::BTreeSet;
use std::rc::Rc;

use crate::ids::{MessageId, PeerId};
use crate::key::{Key, KeyBytes};
use crate::value_box::{TableSpec, ValueBox};

const CHAT_LIST_INITIALIZED: i8 = 0;
const NEXT_MESSAGE_ID: i8 = 2;
const NEXT_STABLE_ID: i8 = 3;
const CHAT_GROUP_INITIALIZED: i8 = 6;
const UNREAD_REINDEX_NEEDED: i8 = 8;
const HISTORY_INITIALIZED: i8 = 9;
const UNREAD_REINDEX_VERSION: i8 = 10;
const UNREAD_TOTALS: i8 = 11;
const TAG_INITIALIZED: i8 = 12;
const THREAD_HOLES_INITIALIZED: i8 = 13;
const NEXT_CUSTOM_TAG_ID: i8 = 14;
const CUSTOM_TAG_INITIALIZED: i8 = 15;
const CUSTOM_TAG_WITH_TAG_INITIALIZED: i8 = 16;
const CUSTOM_TAG_REINDEXED: i8 = 17;
const THREAD_FILL_MARK: i8 = 18;
const THREAD_TAGS_SEEDED: i8 = 19;

#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
pub struct CustomSpace {
    pub thread: Option<i64>,
    pub tag: i32,
    pub regular_tag: Option<u32>,
}

pub struct HistoryMetadata {
    value_box: Rc<ValueBox>,
    spec: TableSpec,
    known: RefCell<BTreeSet<Key>>,
    next_stable_id: Cell<Option<u32>>,
    is_stable_id_updated: Cell<bool>,
}

fn peer_key(peer: PeerId, prefix: i8) -> Key {
    Key::from_i64(peer.to_i64()).with_i8(prefix)
}

fn custom_key(peer: PeerId, space: CustomSpace) -> Key {
    let prefix = if space.regular_tag.is_some() { CUSTOM_TAG_WITH_TAG_INITIALIZED } else { CUSTOM_TAG_INITIALIZED };
    let key = peer_key(peer, prefix).with_i64(space.thread.unwrap_or(0)).with_i32(space.tag);
    match space.regular_tag {
        Some(tag) => key.with_u32(tag),
        None => key,
    }
}

fn fill_mark_key(peer: PeerId, thread: i64, namespace: i32) -> Key {
    peer_key(peer, THREAD_FILL_MARK).with_i64(thread).with_i32(namespace)
}

fn number(value: Vec<u8>) -> Option<[u8; 4]> {
    value.get(..4)?.try_into().ok()
}

impl HistoryMetadata {
    pub fn new(value_box: Rc<ValueBox>, id: i32) -> Self {
        Self {
            value_box,
            spec: TableSpec::compact(id),
            known: RefCell::default(),
            next_stable_id: Cell::default(),
            is_stable_id_updated: Cell::default(),
        }
    }

    fn is_marked(&self, key: Key) -> bool {
        if self.known.borrow().contains(&key) {
            return true;
        }
        let is_marked = self.value_box.exists(self.spec, &key);
        if is_marked {
            self.known.borrow_mut().insert(key);
        }
        is_marked
    }

    fn mark_once(&self, key: Key) -> bool {
        let is_new = !self.is_marked(key.clone());
        if is_new {
            self.value_box.set(self.spec, &key, &[]);
            self.known.borrow_mut().insert(key);
        }
        is_new
    }

    fn each_key(&self, start: &Key, mut row: impl FnMut(&[u8])) {
        self.value_box.range_keys(self.spec, start, &start.successor(), 0, |key| {
            row(key);
            true
        });
    }

    fn read_i32(&self, key: &Key) -> Option<i32> {
        self.value_box.get(self.spec, key).and_then(number).map(i32::from_le_bytes)
    }

    pub fn mark_chat_list(&self, group: i32) -> bool {
        self.mark_once(match group {
            0 => Key::new().with_i8(CHAT_LIST_INITIALIZED),
            _ => Key::new().with_i32(group).with_i8(CHAT_GROUP_INITIALIZED),
        })
    }

    fn unread_totals_key(group: i32) -> Key {
        Key::new().with_i8(UNREAD_TOTALS).with_i32(group)
    }

    pub fn unread_totals(&self, group: i32) -> Option<Vec<u8>> {
        self.value_box.get(self.spec, &Self::unread_totals_key(group))
    }

    pub fn set_unread_totals(&self, group: i32, totals: &[u8]) {
        self.value_box.set(self.spec, &Self::unread_totals_key(group), totals);
    }

    pub fn groups_with_unread_totals(&self) -> BTreeSet<i32> {
        let mut groups = BTreeSet::new();
        self.each_key(&Key::new().with_i8(UNREAD_TOTALS), |key| {
            if key.len() == 5 {
                groups.insert(key.i32_at(1));
            }
        });
        groups
    }

    pub fn needs_unread_reindex(&self) -> bool {
        self.value_box.exists(self.spec, &Key::new().with_i8(UNREAD_REINDEX_NEEDED))
    }

    pub fn set_needs_unread_reindex(&self, is_needed: bool) {
        let key = Key::new().with_i8(UNREAD_REINDEX_NEEDED);
        if is_needed {
            self.value_box.set(self.spec, &key, &[]);
        } else {
            self.value_box.remove(self.spec, &key, false);
        }
    }

    pub fn unread_reindex_version(&self) -> Option<i32> {
        self.read_i32(&Key::new().with_i8(UNREAD_REINDEX_VERSION))
    }

    pub fn set_unread_reindex_version(&self, version: i32) {
        self.value_box.set(self.spec, &Key::new().with_i8(UNREAD_REINDEX_VERSION), &version.to_le_bytes());
    }

    pub fn is_history_marked(&self, peer: PeerId) -> bool {
        self.is_marked(peer_key(peer, HISTORY_INITIALIZED))
    }

    pub fn mark_history(&self, peer: PeerId) -> bool {
        self.mark_once(peer_key(peer, HISTORY_INITIALIZED))
    }

    pub fn mark_tag(&self, peer: PeerId, tag: u32) -> bool {
        self.mark_once(peer_key(peer, TAG_INITIALIZED).with_u32(tag))
    }

    pub fn is_thread_marked(&self, peer: PeerId, thread: i64) -> bool {
        self.is_marked(peer_key(peer, THREAD_HOLES_INITIALIZED).with_i64(thread))
    }

    pub fn mark_thread(&self, peer: PeerId, thread: i64) -> bool {
        self.mark_once(peer_key(peer, THREAD_HOLES_INITIALIZED).with_i64(thread))
    }

    pub fn marked_threads(&self, peer: PeerId) -> Vec<i64> {
        let mut threads = Vec::new();
        self.each_key(&peer_key(peer, THREAD_HOLES_INITIALIZED), |key| {
            if key.len() == 17 {
                threads.push(key.i64_at(9));
            }
        });
        threads
    }

    pub fn seeded_thread_tags(&self, peer: PeerId, thread: i64) -> u32 {
        let key = peer_key(peer, THREAD_TAGS_SEEDED).with_i64(thread);
        self.value_box.get(self.spec, &key).and_then(number).map_or(0, u32::from_le_bytes)
    }

    pub fn set_seeded_thread_tags(&self, peer: PeerId, thread: i64, tags: u32) {
        let key = peer_key(peer, THREAD_TAGS_SEEDED).with_i64(thread);
        self.value_box.set(self.spec, &key, &tags.to_le_bytes());
    }

    pub fn is_custom_space_marked(&self, peer: PeerId, space: CustomSpace) -> bool {
        self.is_marked(custom_key(peer, space))
    }

    pub fn mark_custom_space(&self, peer: PeerId, space: CustomSpace) -> bool {
        self.mark_once(custom_key(peer, space))
    }

    pub fn unmark_custom_tags(&self) {
        let mut marks = Vec::new();
        self.value_box.scan_keys(self.spec, |key| {
            if key.len() == 21 && key[8] == CUSTOM_TAG_INITIALIZED as u8 {
                marks.push(Key::from(key));
            }
            true
        });
        for mark in marks {
            self.value_box.remove(self.spec, &mark, false);
            self.known.borrow_mut().remove(&mark);
        }
    }

    pub fn custom_spaces(&self, peer: PeerId, with_regular_tag: bool) -> Vec<CustomSpace> {
        let (prefix, length) = match with_regular_tag {
            true => (CUSTOM_TAG_WITH_TAG_INITIALIZED, 25),
            false => (CUSTOM_TAG_INITIALIZED, 21),
        };
        let mut spaces = Vec::new();
        self.each_key(&peer_key(peer, prefix), |key| {
            if key.len() == length {
                spaces.push(CustomSpace {
                    thread: Some(key.i64_at(9)).filter(|thread| *thread != 0),
                    tag: key.i32_at(17),
                    regular_tag: with_regular_tag.then(|| key.u32_at(21)),
                });
            }
        });
        spaces
    }

    fn reindexed_key(peer: PeerId, thread: Option<i64>, tag: i32) -> Key {
        peer_key(peer, CUSTOM_TAG_REINDEXED).with_i64(thread.unwrap_or(0)).with_i32(tag)
    }

    pub fn is_custom_tag_reindexed(&self, peer: PeerId, thread: Option<i64>, tag: i32) -> bool {
        self.is_marked(Self::reindexed_key(peer, thread, tag))
    }

    pub fn mark_custom_tag_reindexed(&self, peer: PeerId, thread: Option<i64>, tag: i32) -> bool {
        self.mark_once(Self::reindexed_key(peer, thread, tag))
    }

    pub fn fill_mark(&self, peer: PeerId, thread: i64, namespace: i32) -> Option<i32> {
        self.read_i32(&fill_mark_key(peer, thread, namespace))
    }

    pub fn set_fill_mark(&self, peer: PeerId, thread: i64, namespace: i32, id: i32) {
        self.value_box.set(self.spec, &fill_mark_key(peer, thread, namespace), &id.to_le_bytes());
    }

    pub fn remove_fill_marks(&self, peer: PeerId, thread: Option<i64>) {
        let start = peer_key(peer, THREAD_FILL_MARK);
        let start = thread.map_or(start.clone(), |thread| start.with_i64(thread));
        self.value_box.remove_range(self.spec, &start, &start.successor());
    }

    pub fn next_custom_tag_id(&self) -> i32 {
        let key = Key::new().with_i8(NEXT_CUSTOM_TAG_ID);
        let id = self.read_i32(&key).unwrap_or(1);
        self.value_box.set(self.spec, &key, &(id + 1).to_le_bytes());
        id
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
        self.known.borrow_mut().clear();
        self.next_stable_id.set(None);
        self.is_stable_id_updated.set(false);
    }

    pub fn before_commit(&self) {
        if let Some(id) = self.next_stable_id.get().filter(|_| self.is_stable_id_updated.take()) {
            self.value_box.set(self.spec, &Key::new().with_i8(NEXT_STABLE_ID), &id.to_le_bytes());
        }
    }
}
