use std::collections::{BTreeMap, BTreeSet};
use std::rc::Rc;

use crate::buffer::Reader;
use crate::ids::PeerId;
use crate::key::{Key, KeyBytes};
use crate::value_box::{TableSpec, ValueBox};
use crate::view::assign;

const RECORD_VERSION: u8 = 100;
const ITEM_MAGIC: u32 = 0xabcd_1235;
const ITEM_MAGIC_WITHOUT_FLAGS: u32 = 0xabcd_1234;
const ITEM_LIMIT: i64 = 10_000;

#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
pub struct StoryId {
    pub peer: PeerId,
    pub id: i32,
}

impl StoryId {
    fn key(self) -> Key {
        Key::from_i64(self.peer.to_i64()).with_i32(self.id)
    }

    fn read(key: &[u8]) -> Self {
        Self { peer: PeerId::from_i64(key.i64_at(0)), id: key.i32_at(8) }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum StoryGroup {
    Hidden = 0,
    Filtered = 1,
}

impl StoryGroup {
    pub fn from_i32(value: i32) -> Option<Self> {
        match value {
            0 => Some(Self::Hidden),
            1 => Some(Self::Filtered),
            _ => None,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum StoryStateKey {
    Local,
    Group(StoryGroup),
}

impl StoryStateKey {
    fn key(self) -> Key {
        match self {
            Self::Local => Key::new().with_u8(0),
            Self::Group(group) => Key::new().with_u8(1).with_i32(group as i32),
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PeerStoryState {
    pub entry: Vec<u8>,
    pub max_seen_id: i32,
}

impl PeerStoryState {
    fn read(value: &[u8]) -> Option<Self> {
        let (version, rest) = value.split_first()?;
        if *version != RECORD_VERSION {
            return None;
        }
        let mut reader = Reader::new(rest);
        let length = usize::try_from(reader.i32()?).ok()?;
        let entry = reader.take(length)?.to_vec();
        Some(Self { entry, max_seen_id: reader.i32().unwrap_or(0) })
    }

    fn write(&self) -> Vec<u8> {
        let mut value = vec![RECORD_VERSION];
        value.extend_from_slice(&(self.entry.len() as i32).to_le_bytes());
        value.extend_from_slice(&self.entry);
        value.extend_from_slice(&self.max_seen_id.to_le_bytes());
        value
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct StoryItem {
    pub id: i32,
    pub value: Vec<u8>,
    pub expiration: Option<i32>,
    pub is_close_friends: bool,
    pub is_live_stream: bool,
}

impl StoryItem {
    fn read(id: i32, value: &[u8]) -> Self {
        let mut item = Self { id, value: Vec::new(), expiration: None, is_close_friends: false, is_live_stream: false };
        let mut reader = Reader::new(value);
        let magic = reader.i32().unwrap_or(0) as u32;
        if magic != ITEM_MAGIC && magic != ITEM_MAGIC_WITHOUT_FLAGS {
            item.value = value.to_vec();
            return item;
        }
        let length = reader.i32().and_then(|length| usize::try_from(length).ok()).unwrap_or(0);
        let Some(contents) = reader.take(length).filter(|contents| !contents.is_empty()) else { return item };
        item.value = contents.to_vec();
        let Some(expiration) = reader.i32() else { return item };
        item.expiration = Some(expiration).filter(|expiration| *expiration != 0);
        if magic == ITEM_MAGIC {
            let flags = reader.i8().unwrap_or(0);
            item.is_close_friends = flags & 1 != 0;
            item.is_live_stream = flags & 2 != 0;
        }
        item
    }

    fn write(&self) -> Vec<u8> {
        let mut value = ITEM_MAGIC.to_le_bytes().to_vec();
        value.extend_from_slice(&(self.value.len() as i32).to_le_bytes());
        value.extend_from_slice(&self.value);
        value.extend_from_slice(&self.expiration.unwrap_or(0).to_le_bytes());
        value.push(u8::from(self.is_close_friends) | u8::from(self.is_live_stream) << 1);
        value
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct StoryStats {
    pub total: usize,
    pub unseen: usize,
    pub has_unseen_close_friends: bool,
    pub has_live_items: bool,
}

struct TopItem {
    id: i32,
    is_exact: bool,
    has_live_items: bool,
}

impl TopItem {
    fn read(value: &[u8]) -> Option<Self> {
        let (version, rest) = value.split_first()?;
        if *version != RECORD_VERSION {
            return None;
        }
        let mut reader = Reader::new(rest);
        let id = reader.i32()?;
        let flags = reader.i8()?;
        Some(Self { id, is_exact: flags & 1 != 0, has_live_items: flags & 2 != 0 })
    }

    fn write(&self) -> Vec<u8> {
        let mut value = vec![RECORD_VERSION];
        value.extend_from_slice(&self.id.to_le_bytes());
        value.push(u8::from(self.is_exact) | u8::from(self.has_live_items) << 1);
        value
    }
}

#[derive(Default)]
pub struct StoryChanges {
    pub states: Vec<StoryStateKey>,
    pub peer_states: Vec<PeerId>,
    pub peers: Vec<PeerId>,
    pub groups: Vec<StoryGroup>,
    pub items: Vec<PeerId>,
    pub stories: Vec<StoryId>,
}

impl StoryChanges {
    pub fn is_empty(&self) -> bool {
        self.states.is_empty()
            && self.peers.is_empty()
            && self.groups.is_empty()
            && self.items.is_empty()
            && self.stories.is_empty()
    }
}

pub struct StoryTableIds {
    pub states: i32,
    pub items: i32,
    pub stories: i32,
    pub groups: i32,
    pub peer_states: i32,
    pub top_items: i32,
}

pub struct StoryTables {
    value_box: Rc<ValueBox>,
    states: TableSpec,
    items: TableSpec,
    stories: TableSpec,
    groups: TableSpec,
    peer_states: TableSpec,
    top_items: TableSpec,
}

fn peer_state_key(peer: PeerId) -> Key {
    Key::new().with_u8(2).with_i64(peer.to_i64())
}

fn group_key(group: StoryGroup, peer: PeerId) -> Key {
    Key::new().with_i32(group as i32).with_i64(peer.to_i64())
}

impl StoryTables {
    pub fn new(value_box: Rc<ValueBox>, ids: StoryTableIds) -> Self {
        Self {
            value_box,
            states: TableSpec::binary(ids.states),
            items: TableSpec::binary(ids.items),
            stories: TableSpec::binary(ids.stories),
            groups: TableSpec::binary(ids.groups),
            peer_states: TableSpec::binary(ids.peer_states),
            top_items: TableSpec::binary(ids.top_items),
        }
    }

    pub fn state(&self, key: StoryStateKey) -> Option<Vec<u8>> {
        self.value_box.get(self.states, &key.key())
    }

    pub fn set_state(&self, key: StoryStateKey, value: Option<&[u8]>, changes: &mut StoryChanges) {
        self.put(self.states, &key.key(), value);
        changes.states.push(key);
    }

    pub fn group(&self, group: StoryGroup) -> Vec<PeerId> {
        let mut peers = Vec::new();
        self.value_box.scan_keys(self.groups, |key| {
            if key.len() == 12 && key.i32_at(0) == group as i32 {
                peers.push(PeerId::from_i64(key.i64_at(4)));
            }
            true
        });
        peers
    }

    pub fn group_contains(&self, group: StoryGroup, peer: PeerId) -> bool {
        self.value_box.get(self.groups, &group_key(group, peer)).is_some()
    }

    pub fn replace_group(&self, group: StoryGroup, state: Option<&[u8]>, peers: &[PeerId], changes: &mut StoryChanges) {
        self.set_state(StoryStateKey::Group(group), state, changes);
        for peer in self.group(group) {
            self.value_box.remove(self.groups, &group_key(group, peer), true);
        }
        for peer in peers {
            self.value_box.set(self.groups, &group_key(group, *peer), &[]);
        }
        changes.groups.push(group);
    }

    pub fn peer_state(&self, peer: PeerId) -> Option<PeerStoryState> {
        PeerStoryState::read(&self.value_box.get(self.peer_states, &peer_state_key(peer))?)
    }

    pub fn set_peer_state(&self, peer: PeerId, state: Option<&PeerStoryState>, changes: &mut StoryChanges) {
        self.put(self.peer_states, &peer_state_key(peer), state.map(PeerStoryState::write).as_deref());
        changes.peer_states.push(peer);
        changes.peers.push(peer);
    }

    pub fn items(&self, peer: PeerId) -> Vec<StoryItem> {
        let mut items = Vec::new();
        let start = Key::from_i64(peer.to_i64());
        self.value_box.range(self.items, &start, &start.successor(), ITEM_LIMIT, |key, value| {
            items.push(StoryItem::read(key.i32_at(8), value));
            true
        });
        items
    }

    pub fn replace_items(&self, peer: PeerId, items: &[StoryItem], changes: &mut StoryChanges) {
        let mut previous = Vec::new();
        let start = Key::from_i64(peer.to_i64());
        self.value_box.range_keys(self.items, &start, &start.successor(), ITEM_LIMIT, |key| {
            previous.push(Key::from(key));
            true
        });
        for key in previous {
            self.value_box.remove(self.items, &key, true);
        }
        for item in items {
            self.value_box.set(self.items, &StoryId { peer, id: item.id }.key(), &item.write());
        }
        changes.items.push(peer);
        let top = TopItem {
            id: items.last().map_or(0, |item| item.id),
            is_exact: true,
            has_live_items: items.iter().any(|item| item.is_live_stream),
        };
        self.set_top_item(peer, Some(&top), changes);
        for item in items {
            self.set_story(StoryId { peer, id: item.id }, &item.value, changes);
        }
    }

    pub fn expired(&self, timestamp: i32) -> Vec<StoryId> {
        let mut ids = Vec::new();
        self.each_expiration(|id, expiration| {
            if expiration <= timestamp {
                ids.push(id);
            }
        });
        ids
    }

    pub fn earliest_expiration(&self) -> Option<(StoryId, i32)> {
        let mut earliest: Option<(StoryId, i32)> = None;
        self.each_expiration(|id, expiration| {
            if earliest.is_none_or(|(_, current)| expiration < current) {
                earliest = Some((id, expiration));
            }
        });
        earliest
    }

    fn each_expiration(&self, mut row: impl FnMut(StoryId, i32)) {
        self.value_box.scan(self.items, |key, value| {
            let id = StoryId::read(key);
            if let Some(expiration) = StoryItem::read(id.id, value).expiration {
                row(id, expiration);
            }
            true
        });
    }

    pub fn item_stats(&self, peer: PeerId, max_seen_id: i32) -> StoryStats {
        let items = self.items(peer);
        let unseen = || items.iter().filter(|item| item.id > max_seen_id);
        StoryStats {
            total: items.len(),
            unseen: unseen().count(),
            has_unseen_close_friends: unseen().any(|item| item.is_close_friends),
            has_live_items: items.iter().any(|item| item.is_live_stream),
        }
    }

    pub fn stats(&self, peer: PeerId) -> Option<StoryStats> {
        let top = self.top_item(peer).filter(|top| top.id != 0)?;
        let max_seen_id = self.peer_state(peer).map_or(0, |state| state.max_seen_id);
        if top.is_exact {
            return Some(self.item_stats(peer, max_seen_id));
        }
        Some(StoryStats {
            total: 1,
            unseen: usize::from(top.id > max_seen_id),
            has_unseen_close_friends: false,
            has_live_items: top.has_live_items,
        })
    }

    pub fn set_inexact_top_item(&self, peer: PeerId, id: i32, has_live_items: bool, changes: &mut StoryChanges) {
        if self.top_item(peer).is_none_or(|top| top.id < id) {
            self.set_top_item(peer, Some(&TopItem { id, is_exact: false, has_live_items }), changes);
        }
    }

    pub fn clear_inexact_top_item(&self, peer: PeerId, changes: &mut StoryChanges) {
        if self.top_item(peer).is_some_and(|top| !top.is_exact) {
            self.set_top_item(peer, None, changes);
        }
    }

    pub fn story(&self, id: StoryId) -> Option<Vec<u8>> {
        self.value_box.get(self.stories, &id.key())
    }

    pub fn set_story(&self, id: StoryId, value: &[u8], changes: &mut StoryChanges) {
        if self.story(id).as_deref() != Some(value) {
            self.value_box.set(self.stories, &id.key(), value);
            changes.stories.push(id);
        }
    }

    fn top_item(&self, peer: PeerId) -> Option<TopItem> {
        TopItem::read(&self.value_box.get(self.top_items, &Key::from_i64(peer.to_i64()))?)
    }

    fn set_top_item(&self, peer: PeerId, item: Option<&TopItem>, changes: &mut StoryChanges) {
        self.put(self.top_items, &Key::from_i64(peer.to_i64()), item.map(TopItem::write).as_deref());
        changes.peers.push(peer);
    }

    fn put(&self, spec: TableSpec, key: &Key, value: Option<&[u8]>) {
        match value {
            Some(value) => self.value_box.set(spec, key, value),
            None => self.value_box.remove(spec, key, true),
        }
    }
}

pub struct StoryGroupView {
    group: StoryGroup,
    peers: Vec<PeerId>,
}

impl StoryGroupView {
    pub fn new(tables: &StoryTables, group: StoryGroup) -> Self {
        Self { group, peers: tables.group(group) }
    }

    pub fn peers(&self) -> &[PeerId] {
        &self.peers
    }

    pub fn replay(&mut self, tables: &StoryTables, changes: &StoryChanges) -> bool {
        changes.groups.contains(&self.group) && assign(&mut self.peers, tables.group(self.group))
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum StoryStateSource {
    General(StoryStateKey),
    Peer(PeerId),
}

pub struct StoryStateView {
    source: StoryStateSource,
    value: Option<Vec<u8>>,
}

impl StoryStateView {
    pub fn new(tables: &StoryTables, source: StoryStateSource) -> Self {
        Self { source, value: Self::load(tables, source) }
    }

    fn load(tables: &StoryTables, source: StoryStateSource) -> Option<Vec<u8>> {
        match source {
            StoryStateSource::General(key) => tables.state(key),
            StoryStateSource::Peer(peer) => tables.peer_state(peer).map(|state| state.entry),
        }
    }

    pub fn value(&self) -> Option<&[u8]> {
        self.value.as_deref()
    }

    pub fn replay(&mut self, tables: &StoryTables, changes: &StoryChanges) -> bool {
        let is_changed = match &self.source {
            StoryStateSource::General(key) => changes.states.contains(key),
            StoryStateSource::Peer(peer) => changes.peer_states.contains(peer),
        };
        is_changed && assign(&mut self.value, Self::load(tables, self.source))
    }
}

pub struct StoryItemsView {
    peer: PeerId,
    items: Vec<StoryItem>,
}

impl StoryItemsView {
    pub fn new(tables: &StoryTables, peer: PeerId) -> Self {
        Self { peer, items: tables.items(peer) }
    }

    pub fn items(&self) -> &[StoryItem] {
        &self.items
    }

    pub fn replay(&mut self, tables: &StoryTables, changes: &StoryChanges) -> bool {
        changes.items.contains(&self.peer) && assign(&mut self.items, tables.items(self.peer))
    }
}

pub struct StoryView {
    id: StoryId,
    value: Option<Vec<u8>>,
}

impl StoryView {
    pub fn new(tables: &StoryTables, id: StoryId) -> Self {
        Self { id, value: tables.story(id) }
    }

    pub fn value(&self) -> Option<&[u8]> {
        self.value.as_deref()
    }

    pub fn replay(&mut self, tables: &StoryTables, changes: &StoryChanges) -> bool {
        changes.stories.contains(&self.id) && assign(&mut self.value, tables.story(self.id))
    }
}

pub struct StoryExpirationView {
    earliest: Option<(StoryId, i32)>,
}

impl StoryExpirationView {
    pub fn new(tables: &StoryTables) -> Self {
        Self { earliest: tables.earliest_expiration() }
    }

    pub fn earliest(&self) -> Option<(StoryId, i32)> {
        self.earliest
    }

    pub fn replay(&mut self, tables: &StoryTables, changes: &StoryChanges) -> bool {
        !changes.items.is_empty() && assign(&mut self.earliest, tables.earliest_expiration())
    }
}

pub struct StoryStatsView {
    peers: BTreeSet<PeerId>,
    stats: BTreeMap<PeerId, StoryStats>,
}

impl StoryStatsView {
    pub fn new(tables: &StoryTables, peers: BTreeSet<PeerId>) -> Self {
        let stats = peers.iter().filter_map(|peer| Some((*peer, tables.stats(*peer)?))).collect();
        Self { peers, stats }
    }

    pub fn stats(&self) -> &BTreeMap<PeerId, StoryStats> {
        &self.stats
    }

    pub fn replay(&mut self, tables: &StoryTables, changes: &StoryChanges) -> bool {
        let changed: BTreeSet<PeerId> = changes.peers.iter().copied().collect();
        let mut updated = false;
        for peer in changed.intersection(&self.peers) {
            updated |= match tables.stats(*peer) {
                Some(stats) => self.stats.insert(*peer, stats) != Some(stats),
                None => self.stats.remove(peer).is_some(),
            };
        }
        updated
    }
}
