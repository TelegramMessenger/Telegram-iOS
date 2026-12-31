use std::cell::RefCell;
use std::collections::{BTreeMap, BTreeSet};
use std::rc::Rc;

use crate::buffer::{Reader, Writer};
use crate::chat_marks::ChatMarks;
use crate::history_metadata::HistoryMetadata;
use crate::host::Object;
use crate::ids::{MessageId, MessageIndex, PeerId};
use crate::key::{Key, KeyBytes};
use crate::peers::peer_key;
use crate::postbox::Transaction;
use crate::seed::Seed;
use crate::value_box::{Filter, TableSpec, ValueBox};

pub type GroupId = i32;

pub const ROOT_GROUP: GroupId = 0;

const LARGEST_PIN: u16 = u16::MAX - 1;

const fn swap_pin(pin: u16) -> u16 {
    LARGEST_PIN - pin
}

fn pin_value(pin: Option<u16>) -> u16 {
    pin.map_or(0, swap_pin)
}

fn pin_from_value(value: u16) -> Option<u16> {
    (value != 0).then(|| swap_pin(value))
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct ChatIndex {
    pub pin: Option<u16>,
    pub message: MessageIndex,
}

impl ChatIndex {
    pub const MIN: Self = Self::unpinned(MessageIndex::LOWEST);
    pub const MAX: Self = Self { pin: Some(0), message: MessageIndex::HIGHEST };
    pub const PINNED_MIN: Self = Self { pin: Some(126), message: MessageIndex::LOWEST };

    pub const fn unpinned(message: MessageIndex) -> Self {
        Self { pin: None, message }
    }

    pub const fn peer(&self) -> PeerId {
        self.message.id.peer
    }

    pub fn predecessor(self) -> Self {
        Self { pin: self.pin, message: self.message.predecessor() }
    }

    pub fn successor(self) -> Self {
        Self { pin: self.pin, message: self.message.successor() }
    }
}

impl Ord for ChatIndex {
    fn cmp(&self, other: &Self) -> std::cmp::Ordering {
        let key = |index: &Self| (index.pin.map(std::cmp::Reverse), index.message);
        key(self).cmp(&key(other))
    }
}

impl PartialOrd for ChatIndex {
    fn partial_cmp(&self, other: &Self) -> Option<std::cmp::Ordering> {
        Some(self.cmp(other))
    }
}

#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub enum ChatInclusion {
    #[default]
    Excluded,
    Included {
        group: GroupId,
        pin: Option<u16>,
        minimum: Option<i32>,
    },
}

impl ChatInclusion {
    pub fn pinned(self, group: GroupId, pin: u16) -> Self {
        let minimum = match self {
            Self::Included { minimum, .. } => minimum,
            Self::Excluded => None,
        };
        Self::Included { group, pin: Some(pin), minimum }
    }

    pub fn moved(self, group: GroupId) -> Self {
        match self {
            Self::Included { pin, minimum, .. } => Self::Included { group, pin, minimum },
            Self::Excluded => self,
        }
    }

    pub fn unpinned(self) -> Self {
        match self {
            Self::Included { group, minimum, .. } => Self::Included { group, pin: None, minimum },
            Self::Excluded => self,
        }
    }
}

#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub struct ChatPlace {
    pub top: Option<MessageIndex>,
    pub inclusion: ChatInclusion,
}

impl ChatPlace {
    pub fn listed(&self, peer: PeerId) -> Option<(GroupId, ChatIndex)> {
        let ChatInclusion::Included { group, pin, minimum } = self.inclusion else { return None };
        let empty = |timestamp| MessageIndex { id: MessageId { peer, namespace: 0, id: 0 }, timestamp };
        let message = match minimum {
            Some(minimum) => self.top.filter(|top| top.timestamp >= minimum).unwrap_or(empty(minimum)),
            None => self.top.or(pin.map(|_| empty(0)))?,
        };
        Some((group, ChatIndex { pin, message }))
    }

    fn encode(&self) -> Vec<u8> {
        let mut value = Writer::default();
        value.i8(i8::from(self.top.is_some()));
        if let Some(top) = self.top {
            value.i32(top.id.namespace).i32(top.id.id).i32(top.timestamp);
        }
        match self.inclusion {
            ChatInclusion::Excluded => value.i8(0),
            ChatInclusion::Included { group, pin, minimum } => {
                value.i8(1).raw(&pin_value(pin).to_le_bytes()).i8(i8::from(minimum.is_some()));
                if let Some(minimum) = minimum {
                    value.i32(minimum);
                }
                value.i32(group)
            }
        };
        value.take()
    }

    fn decode(peer: PeerId, value: &[u8]) -> Option<Self> {
        let mut reader = Reader::new(value);
        let top = match reader.i8()? & 1 {
            0 => None,
            _ => Some(read_message(peer, &mut reader)?),
        };
        if reader.i8()? == 0 {
            return Some(Self { top, inclusion: ChatInclusion::Excluded });
        }
        let pin = pin_from_value(u16::from_le_bytes(reader.take(2)?.try_into().ok()?));
        let minimum = if reader.i8()? != 0 { Some(reader.i32()?) } else { None };
        Some(Self { top, inclusion: ChatInclusion::Included { group: reader.i32()?, pin, minimum } })
    }
}

fn read_message(peer: PeerId, reader: &mut Reader) -> Option<MessageIndex> {
    let id = MessageId { peer, namespace: reader.i32()?, id: reader.i32()? };
    Some(MessageIndex { id, timestamp: reader.i32()? })
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ChatEntry {
    Chat { index: ChatIndex, top: Option<MessageIndex> },
    Hole(MessageIndex),
}

impl ChatEntry {
    pub(crate) fn with_pin(self, pin: Option<u16>) -> Self {
        match self {
            Self::Chat { index, top } => Self::Chat { index: ChatIndex { pin, ..index }, top },
            Self::Hole(_) => self,
        }
    }

    pub fn index(&self) -> ChatIndex {
        match self {
            Self::Chat { index, .. } => *index,
            Self::Hole(index) => ChatIndex::unpinned(*index),
        }
    }

    pub fn bound(&self) -> ChatBound {
        ChatBound { index: self.index(), is_hole: matches!(self, Self::Hole(_)) }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
pub struct ChatBound {
    pub index: ChatIndex,
    pub is_hole: bool,
}

impl ChatBound {
    pub const fn chat(index: ChatIndex) -> Self {
        Self { index, is_hole: false }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ChatOperation {
    Insert(ChatEntry),
    Remove(ChatBound),
}

#[derive(Default)]
pub struct ChatChanges {
    pub operations: BTreeMap<GroupId, Vec<ChatOperation>>,
    pub inclusions: BTreeMap<PeerId, ChatInclusion>,
    pub additional: Option<Vec<Object>>,
    pub(crate) hidden: BTreeSet<PeerId>,
}

impl ChatChanges {
    fn toggle_hidden(&mut self, peer: PeerId) {
        if !self.hidden.remove(&peer) {
            self.hidden.insert(peer);
        }
    }

    pub fn is_empty(&self) -> bool {
        self.operations.is_empty() && self.inclusions.is_empty() && self.additional.is_none() && self.hidden.is_empty()
    }

    fn add(&mut self, group: GroupId, operation: ChatOperation) {
        self.operations.entry(group).or_default().push(operation);
    }
}

pub struct ChatListTables {
    value_box: Rc<ValueBox>,
    metadata: Rc<HistoryMetadata>,
    seed: Rc<Seed>,
    places: TableSpec,
    entries: TableSpec,
    hidden: RefCell<BTreeMap<PeerId, usize>>,
    pub marks: ChatMarks,
}

const COUNT_LIMIT: i64 = 10_000;
pub(crate) const CHAT: i8 = 1;
const HOLE: i8 = 2;

fn key(group: GroupId, bound: &ChatBound) -> Key {
    let ChatIndex { pin, message } = bound.index;
    let key = Key::new().with_i32(group).with_native_u16(pin_value(pin)).with_i32(message.timestamp);
    let key = key.with_i8(message.id.namespace as i8).with_i32(message.id.id).with_i64(message.id.peer.to_i64());
    key.with_i8(if bound.is_hole { HOLE } else { CHAT })
}

fn lower_bound(group: GroupId) -> Key {
    Key::new().with_i32(group).with_native_u16(0).with_i32(0)
}

fn upper_bound(group: GroupId) -> Key {
    Key::new().with_i32(group).with_native_u16(u16::MAX).with_i32(i32::MAX)
}

fn read_bound(key: &[u8]) -> ChatBound {
    let id =
        MessageId { peer: PeerId::from_i64(key.i64_at(15)), namespace: i32::from(key[10] as i8), id: key.i32_at(11) };
    let index =
        ChatIndex { pin: pin_from_value(key.native_u16_at(4)), message: MessageIndex { id, timestamp: key.i32_at(6) } };
    ChatBound { index, is_hole: key[23] as i8 == HOLE }
}

fn read_entry(key: &[u8], value: &[u8]) -> ChatEntry {
    let ChatBound { index, is_hole } = read_bound(key);
    if is_hole {
        return ChatEntry::Hole(index.message);
    }
    ChatEntry::Chat { index, top: read_message(index.peer(), &mut Reader::new(value)) }
}

impl ChatListTables {
    pub fn new(
        value_box: Rc<ValueBox>,
        metadata: Rc<HistoryMetadata>,
        seed: Rc<Seed>,
        places: i32,
        entries: i32,
    ) -> Self {
        let (places, entries) = (TableSpec::compact_int64(places), TableSpec::compact(entries));
        Self { value_box, metadata, seed, places, entries, hidden: RefCell::default(), marks: ChatMarks::default() }
    }

    pub(crate) fn validates_summaries(&self, namespace: i32) -> bool {
        self.seed.validated_summary_namespaces.contains(&namespace)
    }

    pub fn is_hidden(&self, peer: PeerId) -> bool {
        self.hidden.borrow().contains_key(&peer)
    }

    pub fn hide(&self, peers: &[PeerId], changes: &mut ChatChanges) {
        for peer in peers {
            let mut hidden = self.hidden.borrow_mut();
            let count = hidden.entry(*peer).or_insert(0);
            *count += 1;
            if *count == 1 {
                changes.toggle_hidden(*peer);
            }
        }
    }

    pub fn show(&self, peers: &[PeerId], changes: &mut ChatChanges) {
        let mut hidden = self.hidden.borrow_mut();
        for peer in peers {
            let Some(count) = hidden.get_mut(peer) else { continue };
            *count -= 1;
            if *count == 0 {
                hidden.remove(peer);
                changes.toggle_hidden(*peer);
            }
        }
    }

    pub fn place(&self, peer: PeerId) -> ChatPlace {
        let value = self.value_box.get(self.places, &peer_key(peer));
        value.and_then(|value| ChatPlace::decode(peer, &value)).unwrap_or_default()
    }

    pub fn all_peers(&self) -> Vec<PeerId> {
        let mut peers = Vec::new();
        self.value_box.scan_keys(self.places, |key| {
            peers.push(PeerId::from_i64(key.i64_at(0)));
            true
        });
        peers
    }

    pub fn set_place(&self, peer: PeerId, place: &ChatPlace) {
        self.value_box.set(self.places, &peer_key(peer), &place.encode());
    }

    pub fn listed(&self, peer: PeerId) -> Option<(GroupId, ChatIndex)> {
        self.place(peer).listed(peer)
    }

    pub fn prepare(&self, group: GroupId) {
        if self.metadata.mark_chat_list(group) {
            let hole = if group == ROOT_GROUP { self.seed.chat_list_hole } else { self.seed.chat_group_hole };
            if let Some(hole) = hole {
                self.put(group, &ChatEntry::Hole(hole));
            }
        }
    }

    fn put(&self, group: GroupId, entry: &ChatEntry) {
        let mut value = Writer::default();
        if let ChatEntry::Chat { top: Some(top), .. } = entry {
            value.i32(top.id.namespace).i32(top.id.id).i32(top.timestamp);
        }
        self.value_box.set(self.entries, &key(group, &entry.bound()), &value.take());
    }

    fn drop(&self, group: GroupId, bound: &ChatBound) {
        self.value_box.remove(self.entries, &key(group, bound), false);
    }

    pub fn insert(&self, group: GroupId, entry: ChatEntry, changes: &mut ChatChanges) {
        self.put(group, &entry);
        changes.add(group, ChatOperation::Insert(entry));
    }

    pub fn remove(&self, group: GroupId, bound: ChatBound, changes: &mut ChatChanges) {
        self.drop(group, &bound);
        changes.add(group, ChatOperation::Remove(bound));
    }

    pub fn remove_all(&self, group: GroupId, except_namespace: i32, changes: &mut ChatChanges) {
        for entry in self.earlier(group, None, 0) {
            let bound = entry.bound();
            if bound.is_hole || bound.index.peer().namespace != except_namespace {
                self.remove(group, bound, changes);
            }
        }
    }

    pub fn add_hole(&self, group: GroupId, index: MessageIndex, changes: &mut ChatChanges) {
        self.prepare(group);
        if !self.has_hole(group, index) {
            self.insert(group, ChatEntry::Hole(index), changes);
        }
    }

    fn has_hole(&self, group: GroupId, index: MessageIndex) -> bool {
        self.value_box.exists(self.entries, &key(group, &ChatEntry::Hole(index).bound()))
    }

    pub fn replace_hole(
        &self,
        group: GroupId,
        index: MessageIndex,
        hole: Option<MessageIndex>,
        changes: &mut ChatChanges,
    ) {
        self.prepare(group);
        if hole == Some(index) || !self.has_hole(group, index) {
            return;
        }
        self.remove(group, ChatEntry::Hole(index).bound(), changes);
        if let Some(hole) = hole {
            self.insert(group, ChatEntry::Hole(hole), changes);
        }
    }

    fn range(&self, start: &Key, end: &Key, limit: usize, mut entry: impl FnMut(ChatEntry) -> bool) {
        self.value_box.range(self.entries, start, end, limit as i64, |key, value| entry(read_entry(key, value)));
    }

    pub fn each(&self, group: GroupId, entry: impl FnMut(ChatEntry) -> bool) {
        self.range(&upper_bound(group), &lower_bound(group), 0, entry);
    }

    pub fn earlier(&self, group: GroupId, from: Option<ChatBound>, limit: usize) -> Vec<ChatEntry> {
        let start = from.map_or_else(|| upper_bound(group), |bound| key(group, &bound));
        let mut entries = Vec::new();
        self.range(&start, &lower_bound(group), limit, |entry| {
            entries.push(entry);
            true
        });
        entries
    }

    pub fn between(
        &self,
        group: GroupId,
        from: &ChatBound,
        to: &ChatBound,
        limit: usize,
        includes: impl Fn(&ChatEntry) -> bool,
    ) -> Vec<ChatEntry> {
        self.prepare(group);
        let mut entries = Vec::new();
        self.value_box.filtered_range(self.entries, &key(group, from), &key(group, to), limit as i64, |key, value| {
            let entry = read_entry(key, value);
            if !includes(&entry) {
                return Filter::Skip;
            }
            entries.push(entry);
            Filter::Accept
        });
        entries
    }

    pub fn entry(&self, peer: PeerId) -> Option<(GroupId, ChatEntry)> {
        let (group, index) = self.listed(peer)?;
        let key = key(group, &ChatBound::chat(index));
        Some((group, read_entry(&key, &self.value_box.get(self.entries, &key)?)))
    }

    pub fn standalone(&self, peer: PeerId, includes_empty: bool) -> Option<(ChatIndex, Option<MessageIndex>)> {
        let place = self.place(peer);
        if place.inclusion != ChatInclusion::Excluded {
            return None;
        }
        let empty = MessageIndex { id: MessageId { peer, namespace: 0, id: 1 }, timestamp: 1 };
        let index = place.top.or(includes_empty.then_some(empty))?;
        Some((ChatIndex::unpinned(index), place.top))
    }

    pub fn holes(&self, group: GroupId) -> Vec<MessageIndex> {
        let mut holes = Vec::new();
        self.each(group, |entry| {
            if let ChatEntry::Hole(index) = entry {
                holes.push(index);
            }
            true
        });
        holes
    }

    pub fn peers(&self, group: GroupId) -> Vec<PeerId> {
        let mut peers = Vec::new();
        self.each(group, |entry| {
            if let ChatEntry::Chat { index, .. } = entry {
                peers.push(index.peer());
            }
            true
        });
        peers
    }

    pub fn count(&self, group: GroupId, mut includes: impl FnMut(PeerId) -> bool) -> usize {
        let mut count = 0;
        self.value_box.filtered_range_keys(
            self.entries,
            &lower_bound(group),
            &upper_bound(group),
            COUNT_LIMIT,
            |key| {
                let ChatBound { index, is_hole } = read_bound(key);
                if is_hole || !includes(index.peer()) {
                    return Filter::Skip;
                }
                count += 1;
                Filter::Accept
            },
        );
        count
    }

    pub fn groups(&self) -> Vec<GroupId> {
        let mut groups = Vec::new();
        let mut start = lower_bound(1);
        let end = upper_bound(i32::MAX - 1);
        loop {
            let mut found = None;
            self.value_box.range_keys(self.entries, &start, &end, 1, |key| {
                found = Some(key.i32_at(0));
                false
            });
            let Some(group) = found else { return groups };
            groups.push(group);
            start = lower_bound(group + 1);
        }
    }

    pub fn pinned(&self, group: GroupId, pending: &BTreeMap<PeerId, ChatInclusion>) -> Vec<PeerId> {
        let lowest = ChatBound::chat(ChatIndex { pin: Some(LARGEST_PIN), message: MessageIndex::HIGHEST });
        let mut pinned = BTreeMap::new();
        self.range(&upper_bound(group), &key(group, &lowest).successor(), 0, |entry| {
            if let ChatEntry::Chat { index, .. } = entry {
                pinned.insert(index.peer(), index.pin.unwrap_or(0));
            }
            true
        });
        for (peer, inclusion) in pending {
            match inclusion {
                ChatInclusion::Included { group: other, pin: Some(pin), .. } if *other == group => {
                    pinned.entry(*peer).or_insert(*pin);
                }
                _ => {
                    pinned.remove(peer);
                }
            }
        }
        let mut pinned: Vec<_> = pinned.into_iter().map(|(peer, pin)| (pin, peer)).collect();
        pinned.sort_unstable();
        pinned.into_iter().map(|(_, peer)| peer).collect()
    }

    pub fn inclusion(&self, peer: PeerId, changes: &ChatChanges) -> ChatInclusion {
        changes.inclusions.get(&peer).copied().unwrap_or_else(|| self.place(peer).inclusion)
    }

    pub fn set_inclusion(&self, peer: PeerId, inclusion: ChatInclusion, changes: &mut ChatChanges) {
        if self.inclusion(peer, changes) != inclusion {
            changes.inclusions.insert(peer, inclusion);
        }
    }

    pub fn set_pinned(&self, group: GroupId, peers: &[PeerId], changes: &mut ChatChanges) {
        for peer in self.pinned(group, &BTreeMap::new()) {
            if !peers.contains(&peer) {
                self.set_inclusion(peer, self.inclusion(peer, changes).unpinned(), changes);
            }
        }
        for (pin, peer) in (0..).zip(peers) {
            self.set_inclusion(*peer, self.inclusion(*peer, changes).pinned(group, pin), changes);
        }
    }
}

impl Transaction<'_> {
    pub fn chat_inclusion(&self, peer: PeerId) -> ChatInclusion {
        self.tables.chat_list.inclusion(peer, &self.changes.chats)
    }

    pub fn set_chat_inclusion(&mut self, peer: PeerId, inclusion: ChatInclusion) {
        self.tables.chat_list.set_inclusion(peer, inclusion, &mut self.changes.chats);
    }

    pub fn pinned_chats(&self, group: GroupId) -> Vec<PeerId> {
        self.tables.chat_list.pinned(group, &self.changes.chats.inclusions)
    }

    pub fn set_pinned_chats(&mut self, group: GroupId, peers: &[PeerId]) {
        self.tables.chat_list.set_pinned(group, peers, &mut self.changes.chats);
    }

    pub fn add_chat_list_hole(&mut self, group: GroupId, index: MessageIndex) {
        self.tables.chat_list.add_hole(group, index, &mut self.changes.chats);
    }

    pub fn replace_chat_list_hole(&mut self, group: GroupId, index: MessageIndex, hole: Option<MessageIndex>) {
        self.tables.chat_list.replace_hole(group, index, hole, &mut self.changes.chats);
    }

    pub fn remove_chats(&mut self, group: GroupId, except_namespace: i32) {
        self.tables.chat_list.remove_all(group, except_namespace, &mut self.changes.chats);
    }

    pub fn hide_chats(&mut self, peers: &[PeerId]) {
        self.tables.chat_list.hide(peers, &mut self.changes.chats);
    }

    pub fn show_chats(&mut self, peers: &[PeerId]) {
        self.tables.chat_list.show(peers, &mut self.changes.chats);
    }

    pub fn top_chats(&self, group: GroupId, count: usize) -> Vec<ChatEntry> {
        self.tables.chat_list.prepare(group);
        self.tables.chat_list.earlier(group, None, count)
    }
}
