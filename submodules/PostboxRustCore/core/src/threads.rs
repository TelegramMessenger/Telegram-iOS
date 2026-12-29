use std::cell::RefCell;
use std::collections::{BTreeMap, BTreeSet};
use std::rc::Rc;

use postbox_codec::coding::{self, Object};
use postbox_codec::type_hash;

use crate::buffer::{encode_codable, Reader, Writer};
use crate::holes::{HolePlace, ALL_IDS};
use crate::host::Host;
use crate::ids::{MessageId, MessageIndex, PeerId};
use crate::key::{Key, KeyBytes};
use crate::message_lists::MessageLists;
use crate::peers::peer_key;
use crate::postbox::Transaction;
use crate::seed::Seed;
use crate::value_box::{TableSpec, ValueBox};

const SUMMARIZED_THREADS: usize = 20;

#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct ThreadInfo {
    pub data: Vec<u8>,
    pub unread: i32,
    pub is_marked_unread: bool,
    pub muted_until: Option<i32>,
    pub max_outgoing_read: i32,
}

impl ThreadInfo {
    fn encode(&self) -> Vec<u8> {
        encode_codable(|writer| {
            writer.bytes("d", &self.data);
            writer.object("s", type_hash("Summary"), |writer| {
                writer.i32("u", self.unread);
                writer.bool("mu", self.is_marked_unread);
                match self.muted_until {
                    Some(timestamp) => writer.i32("m", timestamp),
                    None => writer.nil("m"),
                }
                writer.i32("or", self.max_outgoing_read);
            });
        })
    }

    fn decode(value: &[u8]) -> Option<Self> {
        let mut reader = coding::Reader::new(value);
        let data = reader.bytes("d")?.to_vec();
        let mut summary = reader.object("s")?.reader();
        Some(Self {
            data,
            unread: summary.i32("u").unwrap_or(0),
            is_marked_unread: summary.bool("mu").unwrap_or(false),
            muted_until: summary.i32("m"),
            max_outgoing_read: summary.i32("or").unwrap_or(0),
        })
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ThreadItem {
    pub thread: i64,
    pub index: MessageIndex,
    pub info: ThreadInfo,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
pub struct ThreadPosition {
    pub timestamp: i32,
    pub thread: i64,
    pub message: i32,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ThreadListState {
    pub data: Vec<u8>,
    pub valid_boundary: Option<ThreadPosition>,
}

impl ThreadListState {
    fn encode(&self) -> Vec<u8> {
        encode_codable(|writer| {
            writer.bytes("d", &self.data);
            if let Some(boundary) = self.valid_boundary {
                writer.object("r", type_hash("Index"), |writer| {
                    writer.i32("t", boundary.timestamp);
                    writer.i64("i", boundary.thread);
                    writer.i32("m", boundary.message);
                });
            }
        })
    }

    fn decode(value: &[u8]) -> Option<Self> {
        let mut reader = coding::Reader::new(value);
        let boundary = |boundary: Object| {
            let mut reader = boundary.reader();
            Some(ThreadPosition { timestamp: reader.i32("t")?, thread: reader.i64("i")?, message: reader.i32("m")? })
        };
        Some(Self { data: reader.bytes("d")?.to_vec(), valid_boundary: reader.object("r").and_then(boundary) })
    }
}

#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub struct ThreadsSummary {
    pub unread: i32,
    pub has_unmuted_unread: bool,
}

impl ThreadsSummary {
    fn encode(self) -> Vec<u8> {
        encode_codable(|writer| {
            writer.i32("u", self.unread);
            writer.bool("h", self.has_unmuted_unread);
            writer.objects("ts", |_| {});
        })
    }

    fn decode(value: &[u8]) -> Self {
        let mut reader = coding::Reader::new(value);
        Self { unread: reader.i32("u").unwrap_or(0), has_unmuted_unread: reader.bool("h").unwrap_or(false) }
    }
}

#[derive(Default)]
pub struct ThreadChanges {
    pub peers: BTreeSet<PeerId>,
    pub infos: BTreeSet<(PeerId, i64)>,
    pub list_states: BTreeSet<PeerId>,
    pub pinned: BTreeSet<PeerId>,
    pub previous_summaries: BTreeMap<PeerId, ThreadsSummary>,
}

impl ThreadChanges {
    pub fn is_empty(&self) -> bool {
        self.peers.is_empty()
            && self.infos.is_empty()
            && self.list_states.is_empty()
            && self.pinned.is_empty()
            && self.previous_summaries.is_empty()
    }
}

pub struct ThreadTableIds {
    pub indices: i32,
    pub items: i32,
    pub summaries: i32,
    pub pinned: i32,
    pub list_states: i32,
}

pub struct ThreadTables {
    value_box: Rc<ValueBox>,
    host: Rc<dyn Host>,
    seed: Rc<Seed>,
    indices: TableSpec,
    items: TableSpec,
    summaries: TableSpec,
    pinned: TableSpec,
    list_states: TableSpec,
    updated: RefCell<BTreeMap<(PeerId, i64), Option<ThreadInfo>>>,
}

fn item_key(thread: i64, index: MessageIndex) -> Key {
    let key = peer_key(index.id.peer).with_i32(index.timestamp).with_i64(thread);
    key.with_i32(index.id.namespace).with_i32(index.id.id)
}

fn item(peer: PeerId, key: &[u8], value: &[u8]) -> Option<ThreadItem> {
    let index = MessageIndex {
        id: MessageId { peer, namespace: key.i32_at(20), id: key.i32_at(24) },
        timestamp: key.i32_at(8),
    };
    Some(ThreadItem { thread: key.i64_at(12), index, info: ThreadInfo::decode(value)? })
}

impl ThreadTables {
    pub fn new(value_box: Rc<ValueBox>, host: Rc<dyn Host>, seed: Rc<Seed>, ids: ThreadTableIds) -> Self {
        Self {
            value_box,
            host,
            seed,
            indices: TableSpec::compact(ids.indices),
            items: TableSpec::compact(ids.items),
            summaries: TableSpec::compact(ids.summaries),
            pinned: TableSpec::compact(ids.pinned),
            list_states: TableSpec::compact(ids.list_states),
            updated: RefCell::default(),
        }
    }

    pub fn index(&self, peer: PeerId, thread: i64) -> Option<MessageIndex> {
        let value = self.value_box.get(self.indices, &peer_key(peer).with_i64(thread))?;
        let mut reader = Reader::new(&value);
        let id = MessageId { peer, namespace: reader.i32()?, id: reader.i32()? };
        Some(MessageIndex { id, timestamp: reader.i32()? })
    }

    fn set_index(&self, peer: PeerId, thread: i64, index: MessageIndex) {
        let mut value = Writer::default();
        value.i32(index.id.namespace).i32(index.id.id).i32(index.timestamp);
        self.value_box.set(self.indices, &peer_key(peer).with_i64(thread), &value.take());
    }

    pub fn info(&self, peer: PeerId, thread: i64) -> Option<ThreadInfo> {
        if let Some(info) = self.updated.borrow().get(&(peer, thread)) {
            return info.clone();
        }
        let key = item_key(thread, self.index(peer, thread)?);
        self.value_box.get(self.items, &key).as_deref().and_then(ThreadInfo::decode)
    }

    pub fn set_info(&self, peer: PeerId, thread: i64, info: Option<ThreadInfo>) {
        self.updated.borrow_mut().insert((peer, thread), info);
    }

    pub fn items(&self, peer: PeerId, limit: usize) -> Vec<ThreadItem> {
        let start = peer_key(peer);
        let mut items = Vec::new();
        self.value_box.range(self.items, &start.successor(), &start, limit as i64, |key, value| {
            items.extend(item(peer, key, value));
            true
        });
        items
    }

    pub fn count(&self, peer: PeerId) -> i64 {
        let start = peer_key(peer);
        self.value_box.count_range(self.items, &start, &start.successor())
    }

    pub fn summary(&self, peer: PeerId) -> Option<ThreadsSummary> {
        self.value_box.get(self.summaries, &peer_key(peer)).as_deref().map(ThreadsSummary::decode)
    }

    pub fn pinned(&self, peer: PeerId) -> Vec<i64> {
        let start = peer_key(peer);
        let mut threads = Vec::new();
        self.value_box.range_keys(self.pinned, &start, &start.successor(), 0, |key| {
            threads.push(key.i64_at(12));
            true
        });
        threads
    }

    pub fn set_pinned(&self, peer: PeerId, threads: &[i64], changes: &mut ThreadChanges) {
        let start = peer_key(peer);
        self.value_box.remove_range(self.pinned, &start, &start.successor());
        for (position, thread) in (0..).zip(threads) {
            self.value_box.set(self.pinned, &start.clone().with_i32(position).with_i64(*thread), &[]);
        }
        changes.pinned.insert(peer);
    }

    pub fn list_state(&self, peer: PeerId) -> Option<ThreadListState> {
        self.value_box.get(self.list_states, &peer_key(peer)).as_deref().and_then(ThreadListState::decode)
    }

    pub fn set_list_state(&self, peer: PeerId, state: Option<&ThreadListState>, changes: &mut ThreadChanges) {
        match state {
            Some(state) => self.value_box.set(self.list_states, &peer_key(peer), &state.encode()),
            None => self.value_box.remove(self.list_states, &peer_key(peer), false),
        }
        changes.list_states.insert(peer);
    }

    pub fn commit(&self, lists: &MessageLists, changes: &mut ThreadChanges) {
        let updated = self.updated.borrow();
        let changed_threads = lists.take_changed_threads();
        changes.infos.extend(updated.keys());
        for (peer, thread) in changed_threads.into_iter().chain(updated.keys().copied()).collect::<BTreeSet<_>>() {
            let update = updated.get(&(peer, thread));
            let namespaces = self.seed.chat_namespaces.iter();
            let top = namespaces.filter_map(|namespace| lists.thread(peer, *namespace, thread).latest()).max();
            let previous = self.index(peer, thread);
            if top == previous && update.is_none() {
                continue;
            }
            changes.peers.insert(peer);
            let stored = previous.and_then(|index| {
                let key = item_key(thread, index);
                let value = self.value_box.get(self.items, &key).filter(|value| !value.is_empty());
                self.value_box.remove(self.items, &key, true);
                self.value_box.remove(self.indices, &peer_key(peer).with_i64(thread), false);
                value
            });
            let value = update.map_or(stored, |info| info.as_ref().map(ThreadInfo::encode));
            let automatic = || self.host.automatic_thread_info(peer, thread).map(|info| info.encode());
            if let Some((top, value)) = top.zip(value.or_else(automatic)) {
                self.set_index(peer, thread, top);
                self.value_box.set(self.items, &item_key(thread, top), &value);
            }
        }
        for peer in &changes.peers | &changes.list_states {
            self.update_summary(peer, changes);
        }
    }

    pub fn before_commit(&self) {
        self.updated.take();
    }

    fn update_summary(&self, peer: PeerId, changes: &mut ThreadChanges) {
        let items = self.items(peer, SUMMARIZED_THREADS);
        let unread = || items.iter().filter(|item| item.info.unread > 0);
        let summary = ThreadsSummary {
            unread: unread().count() as i32,
            has_unmuted_unread: unread().any(|item| item.info.muted_until.is_none()),
        };
        let current = self.summary(peer);
        if current != Some(summary) {
            changes.previous_summaries.insert(peer, current.unwrap_or_default());
            self.value_box.set(self.summaries, &peer_key(peer), &summary.encode());
        }
    }
}

impl Transaction<'_> {
    pub fn thread_info(&self, peer: PeerId, thread: i64) -> Option<ThreadInfo> {
        self.tables.threads.info(peer, thread)
    }

    pub fn set_thread_info(&mut self, peer: PeerId, thread: i64, info: Option<ThreadInfo>) {
        self.tables.threads.set_info(peer, thread, info);
    }

    pub fn set_pinned_threads(&mut self, peer: PeerId, threads: &[i64]) {
        self.tables.threads.set_pinned(peer, threads, &mut self.changes.threads);
    }

    pub fn set_thread_list_state(&mut self, peer: PeerId, state: Option<&ThreadListState>) {
        self.tables.threads.set_list_state(peer, state, &mut self.changes.threads);
    }

    pub fn thread_message_count(&self, place: (PeerId, i32), thread: i64, after: i32, to: MessageIndex) -> Option<i64> {
        let ((peer, namespace), history) = (place, &self.tables.history);
        let after = history.index.closest(MessageId { peer, namespace, id: after })?;
        Some(history.lists.thread(peer, namespace, thread).count(Some(after.successor_in_peer()), Some(to)))
    }

    pub fn thread_start_above_holes(&self, place: &HolePlace) -> i32 {
        let history = &self.tables.history;
        let list = history.lists.thread(place.peer, place.namespace, place.thread.unwrap_or(0));
        let hole = history.holes.latest(place);
        let above = hole.as_ref().map_or(i32::MIN, |hole| hole.end().saturating_add(1))..=i32::MAX;
        match list.in_id_range(&above, None, None, true, 1).first() {
            Some(newest) => newest.id.id + 1,
            None => hole.map_or(*ALL_IDS.start(), |hole| *hole.start()),
        }
    }
}
