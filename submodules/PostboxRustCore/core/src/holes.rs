use std::cell::RefCell;
use std::collections::{BTreeMap, BTreeSet};
use std::rc::Rc;

use crate::history_metadata::{CustomSpace, HistoryMetadata};
use crate::hole_additions::HoleAdditions;
use crate::id_ranges::{overlaps, IdRanges};
use crate::ids::{IdRange, PeerId};
use crate::key::{Key, KeyBytes};
use crate::message_lists::CustomTagIds;
use crate::seed::Seed;
use crate::value_box::{TableSpec, ValueBox};

pub const ALL_IDS: IdRange = 1..=i32::MAX - 1;

#[derive(Debug, Clone, PartialEq, Eq, PartialOrd, Ord)]
pub enum HoleSpace {
    Everywhere,
    Tag(u32),
    Custom(Vec<u8>, Option<u32>),
}

impl HoleSpace {
    pub fn tag(tag: Option<u32>) -> Self {
        tag.map_or(Self::Everywhere, Self::Tag)
    }
}

#[derive(Debug, Clone, PartialEq, Eq, PartialOrd, Ord)]
pub struct HolePlace {
    pub peer: PeerId,
    pub namespace: i32,
    pub thread: Option<i64>,
    pub space: HoleSpace,
}

impl HolePlace {
    pub const fn new(peer: PeerId, namespace: i32, thread: Option<i64>, space: HoleSpace) -> Self {
        Self { peer, namespace, thread, space }
    }

    pub const fn everywhere(peer: PeerId, namespace: i32, thread: Option<i64>) -> Self {
        Self::new(peer, namespace, thread, HoleSpace::Everywhere)
    }

    pub fn with_space(&self, space: HoleSpace) -> Self {
        Self { space, ..*self }
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum HoleOperation {
    Insert(IdRange),
    Remove(IdRange),
}

pub type HoleChanges = BTreeMap<HolePlace, Vec<HoleOperation>>;

struct HoleList<'a> {
    value_box: &'a ValueBox,
    spec: TableSpec,
    prefix: Key,
}

fn read_hole(key: &[u8], value: &[u8]) -> IdRange {
    let low = value.get(..4).and_then(|value| value.try_into().ok()).map_or(0, i32::from_le_bytes);
    low..=key.i32_at(key.len() - 4)
}

impl HoleList<'_> {
    fn key(&self, id: i32) -> Key {
        self.prefix.clone().with_i32(id)
    }

    fn rows(&self, start: &Key, end: &Key, limit: i64) -> Vec<IdRange> {
        let mut rows = Vec::new();
        self.value_box.range(self.spec, start, end, limit, |key, value| {
            rows.push(read_hole(key, value));
            true
        });
        rows
    }

    fn above(&self, id: i32) -> Option<IdRange> {
        self.rows(&self.key(id), &self.prefix.successor(), 1).pop()
    }

    fn below(&self, id: i32) -> Option<IdRange> {
        self.rows(&self.key(id), &self.prefix, 1).pop()
    }

    fn near(&self, range: &IdRange) -> Vec<IdRange> {
        let start = self.key((*range.start()).saturating_sub(2).max(0));
        let mut rows = self.rows(&start, &self.key(*range.end()).successor(), 0);
        rows.extend(self.above(*range.end()));
        rows
    }

    fn write(&self, removed: &[IdRange], inserted: &IdRanges) {
        for range in removed {
            self.value_box.remove(self.spec, &self.key(*range.end()), false);
        }
        for range in inserted.iter() {
            self.value_box.set(self.spec, &self.key(*range.end()), &range.start().to_le_bytes());
        }
    }

    fn add(&self, range: &IdRange) -> Option<IdRange> {
        let range = (*range.start()).max(1)..=(*range.end()).min(i32::MAX - 1);
        if range.is_empty() {
            return None;
        }
        let near = self.near(&range);
        if near.iter().any(|hole| hole.start() <= range.start() && hole.end() >= range.end()) {
            return None;
        }
        let touches = |hole: &IdRange| {
            overlaps(&range, hole)
                || hole.end().checked_add(1) == Some(*range.start())
                || hole.start().checked_sub(1) == Some(*range.end())
        };
        let removed: Vec<_> = near.into_iter().filter(touches).collect();
        let mut inserted = IdRanges::from(range.clone());
        removed.iter().for_each(|hole| inserted.insert(hole));
        self.write(&removed, &inserted);
        Some(range)
    }

    fn remove(&self, range: &IdRange) -> bool {
        let removed: Vec<_> = self.near(range).into_iter().filter(|hole| overlaps(range, hole)).collect();
        let mut inserted = IdRanges::default();
        for hole in &removed {
            let mut rest = IdRanges::from(hole.clone());
            rest.remove(range);
            rest.iter().for_each(|range| inserted.insert(&range));
        }
        self.write(&removed, &inserted);
        !removed.is_empty()
    }

    fn closest(&self, range: &IdRange) -> IdRanges {
        let mut result = IdRanges::default();
        let start = self.key(*range.start()).predecessor();
        let mut rows = self.rows(&start, &self.key(*range.end()).successor(), 0);
        rows.extend(self.above(*range.end()));
        rows.iter().filter(|hole| overlaps(range, hole)).for_each(|hole| result.insert(hole));
        if !result.contains(*range.start()) {
            self.below(*range.start()).iter().for_each(|hole| result.insert(hole));
        }
        if !result.contains(*range.end()) {
            self.above(*range.end()).iter().for_each(|hole| result.insert(hole));
        }
        result
    }
}

#[derive(Debug, Clone, Copy)]
pub struct HoleTableIds {
    pub main: i32,
    pub threads: i32,
    pub custom_tags: i32,
    pub custom_tags_with_tags: i32,
}

pub struct HoleTables {
    value_box: Rc<ValueBox>,
    metadata: Rc<HistoryMetadata>,
    custom_tags: CustomTagIds,
    seed: Rc<Seed>,
    ids: HoleTableIds,
    pub(crate) additions: RefCell<HoleAdditions>,
}

impl HoleTables {
    pub fn new(
        value_box: Rc<ValueBox>,
        metadata: Rc<HistoryMetadata>,
        custom_tags: CustomTagIds,
        seed: Rc<Seed>,
        ids: HoleTableIds,
    ) -> Self {
        Self { value_box, metadata, custom_tags, seed, ids, additions: RefCell::default() }
    }

    fn chat_prefix(&self, peer: PeerId, thread: Option<i64>) -> (TableSpec, Key) {
        let peer = Key::from_i64(peer.to_i64());
        match thread {
            Some(thread) => (TableSpec::compact(self.ids.threads), peer.with_i64(thread)),
            None => (TableSpec::compact(self.ids.main), peer),
        }
    }

    pub fn custom_tag_id(&self, tag: &[u8]) -> i32 {
        self.custom_tags.get(tag, || self.metadata.next_custom_tag_id())
    }

    pub fn custom_tag(&self, id: i32) -> Option<Vec<u8>> {
        self.custom_tags.tag(id)
    }

    fn list(&self, place: &HolePlace) -> HoleList<'_> {
        let (spec, prefix) = match &place.space {
            HoleSpace::Everywhere | HoleSpace::Tag(_) => {
                let tag = if let HoleSpace::Tag(tag) = place.space { tag } else { 0 };
                let (spec, prefix) = self.chat_prefix(place.peer, place.thread);
                (spec, prefix.with_i32(place.namespace).with_u32(tag))
            }
            HoleSpace::Custom(custom_tag, tag) => {
                let prefix = Key::from_i64(place.peer.to_i64())
                    .with_i64(place.thread.unwrap_or(0))
                    .with_i32(self.custom_tag_id(custom_tag));
                match tag {
                    Some(tag) => (TableSpec::compact(self.ids.custom_tags_with_tags), prefix.with_u32(*tag)),
                    None => (TableSpec::compact(self.ids.custom_tags), prefix),
                }
            }
        };
        let is_custom = matches!(place.space, HoleSpace::Custom(..));
        let prefix = if is_custom { prefix.with_i32(place.namespace) } else { prefix };
        HoleList { value_box: &self.value_box, spec, prefix }
    }

    fn fill(&self, place: &HolePlace) {
        self.list(place).add(&ALL_IDS);
    }

    fn prepare_main(&self, peer: PeerId) {
        if self.metadata.mark_history(peer) {
            for (namespace, tags) in self.seed.holes.get(&peer.namespace).into_iter().flatten() {
                let place = HolePlace::everywhere(peer, *namespace, None);
                self.fill(&place);
                for tag in tags {
                    self.metadata.mark_tag(peer, *tag);
                    self.fill(&place.with_space(HoleSpace::Tag(*tag)));
                }
            }
            return;
        }
        for (namespace, tags) in self.seed.upgraded_holes.get(&peer.namespace).into_iter().flatten() {
            for tag in tags.iter().filter(|tag| self.metadata.mark_tag(peer, **tag)) {
                self.fill(&HolePlace::new(peer, *namespace, None, HoleSpace::Tag(*tag)));
            }
        }
    }

    fn prepare_thread(&self, peer: PeerId, thread: i64) {
        if self.metadata.mark_thread(peer, thread) {
            for namespace in self.seed.thread_hole_namespaces(peer, Some(thread)) {
                self.fill(&HolePlace::everywhere(peer, namespace, Some(thread)));
            }
        }
    }

    fn seed_thread_tag(&self, peer: PeerId, thread: i64, tag: u32) {
        let seeded = self.metadata.seeded_thread_tags(peer, thread);
        let mut namespaces = self.seed.thread_hole_namespaces(peer, Some(thread));
        namespaces.retain(|namespace| self.seed.hole_tags(peer, *namespace).any(|other| other == tag));
        if seeded & tag == tag || namespaces.is_empty() {
            return;
        }
        self.metadata.set_seeded_thread_tags(peer, thread, seeded | tag);
        for namespace in namespaces {
            self.fill(&HolePlace::new(peer, namespace, Some(thread), HoleSpace::Tag(tag)));
        }
    }

    fn custom_space(&self, place: &HolePlace) -> Option<CustomSpace> {
        let HoleSpace::Custom(custom_tag, tag) = &place.space else { return None };
        Some(CustomSpace { thread: place.thread, tag: self.custom_tag_id(custom_tag), regular_tag: *tag })
    }

    fn prepare(&self, place: &HolePlace) {
        if let Some(space) = self.custom_space(place) {
            if self.metadata.mark_custom_space(place.peer, space) {
                for namespace in self.seed.thread_hole_namespaces(place.peer, place.thread) {
                    self.fill(&HolePlace { namespace, ..place.clone() });
                }
            }
            return;
        }
        match place.thread {
            None => self.prepare_main(place.peer),
            Some(thread) => {
                self.prepare_thread(place.peer, thread);
                if let HoleSpace::Tag(tag) = place.space {
                    self.seed_thread_tag(place.peer, thread, tag);
                }
            }
        }
    }

    pub fn is_prepared(&self, place: &HolePlace) -> bool {
        if let Some(space) = self.custom_space(place) {
            return self.metadata.is_custom_space_marked(place.peer, space);
        }
        match (place.thread, &place.space) {
            (Some(thread), HoleSpace::Tag(tag)) => self.metadata.seeded_thread_tags(place.peer, thread) & tag == *tag,
            (Some(thread), _) => self.metadata.is_thread_marked(place.peer, thread),
            (None, _) => true,
        }
    }

    fn joined_tags(&self, place: &HolePlace) -> Vec<HolePlace> {
        if place.space != HoleSpace::Everywhere {
            return Vec::new();
        }
        let seeded = place.thread.map_or(u32::MAX, |thread| self.metadata.seeded_thread_tags(place.peer, thread));
        self.seed
            .hole_tags(place.peer, place.namespace)
            .filter(|tag| seeded & tag == *tag)
            .map(|tag| place.with_space(HoleSpace::Tag(tag)))
            .collect()
    }

    fn add_row(&self, place: &HolePlace, range: &IdRange, changes: &mut HoleChanges) {
        if let Some(range) = self.list(place).add(range) {
            changes.entry(place.clone()).or_default().push(HoleOperation::Insert(range));
        }
    }

    fn remove_row(&self, place: &HolePlace, range: &IdRange, changes: &mut HoleChanges) {
        if self.list(place).remove(range) {
            changes.entry(place.clone()).or_default().push(HoleOperation::Remove(range.clone()));
        }
    }

    pub fn add(&self, place: &HolePlace, range: &IdRange, changes: &mut HoleChanges) {
        self.additions.borrow_mut().record(Some((place.peer, place.namespace)), range.clone());
        self.add_alone(place, range, changes);
        self.joined_tags(place).iter().for_each(|place| self.add_row(place, range, changes));
    }

    pub fn add_alone(&self, place: &HolePlace, range: &IdRange, changes: &mut HoleChanges) {
        self.prepare(place);
        self.add_row(place, range, changes);
    }

    pub fn add_if_prepared(&self, place: &HolePlace, range: &IdRange, changes: &mut HoleChanges) {
        if let Some(thread) = place.thread.filter(|_| !matches!(place.space, HoleSpace::Custom(..))) {
            self.prepare_thread(place.peer, thread);
        }
        if self.is_prepared(place) {
            self.add_row(place, range, changes);
        }
    }

    pub fn remove(&self, place: &HolePlace, range: &IdRange, changes: &mut HoleChanges) {
        self.prepare(place);
        self.remove_row(place, range, changes);
        self.joined_tags(place).iter().for_each(|place| self.remove_row(place, range, changes));
    }

    pub fn remove_if_prepared(&self, place: &HolePlace, range: &IdRange, changes: &mut HoleChanges) {
        if self.is_prepared(place) {
            self.remove_row(place, range, changes);
        }
    }

    pub fn reset_custom_tags(&self) {
        self.additions.borrow_mut().record(None, ALL_IDS);
        self.value_box.remove_all(TableSpec::compact(self.ids.custom_tags));
        self.value_box.remove_all(TableSpec::compact(self.ids.custom_tags_with_tags));
        self.metadata.unmark_custom_tags();
    }

    pub fn first_above(&self, place: &HolePlace, id: i32) -> Option<IdRange> {
        self.prepare(place);
        self.list(place).above(id)
    }

    pub fn closest(&self, place: &HolePlace, range: &IdRange) -> IdRanges {
        self.prepare(place);
        self.list(place).closest(range)
    }

    pub fn all(&self, place: &HolePlace) -> Vec<IdRange> {
        let list = self.list(place);
        list.rows(&list.prefix, &list.prefix.successor(), 0)
    }

    pub fn latest(&self, place: &HolePlace) -> Option<IdRange> {
        self.prepare(place);
        let list = self.list(place);
        list.rows(&list.prefix.successor(), &list.prefix, 1).pop()
    }

    pub fn containing(
        &self,
        peer: PeerId,
        namespace: i32,
        thread: Option<i64>,
        id: i32,
    ) -> BTreeMap<HoleSpace, IdRange> {
        let place = HolePlace::everywhere(peer, namespace, thread);
        self.prepare(&place);
        let (spec, prefix) = self.chat_prefix(peer, thread);
        let mut start = prefix.with_i32(namespace);
        let (end, length) = (start.successor(), start.len());
        let mut result = BTreeMap::new();
        loop {
            let mut tag = None;
            self.value_box.range_keys(spec, &start, &end, 1, |key| {
                tag = Some(key.u32_at(length));
                false
            });
            let Some(tag) = tag else { return result };
            let space = HoleSpace::tag(Some(tag).filter(|tag| *tag != 0));
            let list = self.list(&place.with_space(space.clone()));
            result.extend(list.above(id).map(|hole| (space, hole)));
            start = list.prefix.successor();
        }
    }

    pub fn namespaces(&self, peer: PeerId, thread: Option<i64>, space: &HoleSpace) -> BTreeSet<i32> {
        self.prepare(&HolePlace::new(peer, 0, thread, space.clone()));
        let (spec, prefix, tag) = match space {
            HoleSpace::Custom(custom_tag, tag) => {
                let prefix =
                    Key::from_i64(peer.to_i64()).with_i64(thread.unwrap_or(0)).with_i32(self.custom_tag_id(custom_tag));
                match tag {
                    Some(tag) => (TableSpec::compact(self.ids.custom_tags_with_tags), prefix.with_u32(*tag), None),
                    None => (TableSpec::compact(self.ids.custom_tags), prefix, None),
                }
            }
            HoleSpace::Tag(tag) => {
                let (spec, prefix) = self.chat_prefix(peer, thread);
                (spec, prefix, Some(*tag))
            }
            HoleSpace::Everywhere => {
                let (spec, prefix) = self.chat_prefix(peer, thread);
                (spec, prefix, Some(0))
            }
        };
        let (end, length) = (prefix.successor(), prefix.len());
        let mut namespaces = BTreeSet::new();
        self.value_box.range_keys(spec, &prefix, &end, 0, |key| {
            if tag.is_none_or(|tag| key.u32_at(length + 4) == tag) {
                namespaces.insert(key.i32_at(length));
            }
            true
        });
        namespaces
    }

    pub fn places_of_tag(&self, tag: u32) -> BTreeSet<(PeerId, Option<i64>, i32)> {
        let mut places = BTreeSet::new();
        for (table, start) in [(self.ids.main, 8), (self.ids.threads, 16)] {
            self.value_box.scan_keys(TableSpec::compact(table), |key| {
                if key.u32_at(start + 4) == tag {
                    let thread = Some(8).filter(|place| *place < start).map(|place| key.i64_at(place));
                    places.insert((PeerId::from_i64(key.i64_at(0)), thread, key.i32_at(start)));
                }
                true
            });
        }
        places
    }

    pub fn custom_places(&self, peer: PeerId, namespace: i32, with_regular_tag: bool) -> Vec<HolePlace> {
        let spaces = self.metadata.custom_spaces(peer, with_regular_tag);
        let place = |space: CustomSpace| {
            let tag = self.custom_tags.tag(space.tag)?;
            Some(HolePlace::new(peer, namespace, space.thread, HoleSpace::Custom(tag, space.regular_tag)))
        };
        spaces.into_iter().filter_map(place).collect()
    }
}
