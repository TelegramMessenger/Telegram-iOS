use std::collections::{BTreeMap, BTreeSet};
use std::rc::Rc;

use crate::history::{HistoryTables, MessageChanges};
use crate::history_holes::{HistoryPart, HoleMember, MessageNamespaces};
use crate::holes::{HoleChanges, HolePlace, HoleSpace, ALL_IDS};
use crate::host::Object;
use crate::id_ranges::IdRanges;
use crate::ids::{IdRange, MessageId, MessageIndex, PeerId};
use crate::key::Key;
use crate::message::{StoreMessage, StoredMessage};
use crate::message_actions::MessageEvents;
use crate::message_lists::Start;
use crate::postbox::{Tables, Transaction};
use crate::value_box::{TableSpec, ValueBox};

const FIRST_STEP: usize = 16;
const LARGEST_STEP: usize = 1024;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum CompleteHistory {
    Unknown,
    Through(i32),
}

impl CompleteHistory {
    pub fn id(self) -> i32 {
        match self {
            Self::Unknown => 0,
            Self::Through(id) => id,
        }
    }
}

pub struct CompleteHistoryTable {
    value_box: Rc<ValueBox>,
    spec: TableSpec,
}

fn row_key(peer: PeerId, namespace: i32) -> Key {
    Key::from_i64(peer.to_i64()).with_i32(namespace)
}

impl CompleteHistoryTable {
    pub fn new(value_box: Rc<ValueBox>, id: i32) -> Self {
        Self { value_box, spec: TableSpec::compact(id) }
    }

    pub fn get(&self, peer: PeerId, namespace: i32) -> Option<CompleteHistory> {
        let value = self.value_box.get(self.spec, &row_key(peer, namespace))?;
        Some(match value.split_first() {
            Some((1, id)) => CompleteHistory::Through(id.first_chunk().map_or(0, |id| i32::from_le_bytes(*id))),
            _ => CompleteHistory::Unknown,
        })
    }

    fn set(&self, peer: PeerId, namespace: i32, complete: CompleteHistory) {
        let mut value = vec![0];
        if let CompleteHistory::Through(id) = complete {
            value[0] = 1;
            value.extend(id.to_le_bytes());
        }
        self.value_box.set(self.spec, &row_key(peer, namespace), &value);
    }
}

#[derive(Clone, Copy)]
enum StoredWhere<'a> {
    Anywhere,
    Newest,
    InOrder,
    Filled(&'a HolePlace, &'a IdRange),
}

struct Batch {
    complete: CompleteHistory,
    newest_in_place: Option<i32>,
    members: Vec<HoleMember>,
    held: BTreeMap<i32, Option<StoredMessage>>,
}

impl HistoryTables {
    pub fn newest_id(&self, place: &HolePlace, floor: i32) -> Option<i32> {
        let HolePlace { peer, namespace, thread, .. } = *place;
        let list = match &place.space {
            HoleSpace::Everywhere if thread.is_none() => {
                return self.index.top(peer, namespace).map(|index| index.id.id)
            }
            HoleSpace::Everywhere => self.list(peer, namespace, thread, None),
            HoleSpace::Tag(tag) => self.list(peer, namespace, thread, Some(*tag)),
            HoleSpace::Custom(custom_tag, tag) => self.custom_list(peer, namespace, thread, custom_tag, *tag),
        };
        let latest = list.latest()?;
        let Some(above) = latest.id.id.max(floor).max(0).checked_add(1) else { return Some(latest.id.id) };
        let (mut upper, mut oldest, mut newest, mut step) = (i32::MAX, latest, latest.id.id, FIRST_STEP);
        loop {
            let ids = self.index.in_range(peer, namespace, &(above..=upper), true, step as i64);
            let is_earlier = |index: &&_| **index < latest && list.contains(**index);
            if let Some(index) = ids.iter().find(is_earlier) {
                return Some(index.id.id);
            }
            match ids.last().filter(|index| ids.len() == step && index.id.id > above) {
                Some(index) => upper = index.id.id - 1,
                None => return Some(latest.id.id),
            }
            let earlier = list.earlier(Start::after(oldest), None, step);
            newest = earlier.iter().map(|index| index.id.id).fold(newest, i32::max);
            match earlier.last().filter(|_| earlier.len() == step) {
                Some(index) => oldest = *index,
                None => return Some(newest),
            }
            step = (step * 2).min(LARGEST_STEP);
        }
    }

    fn fill_mark_below(&self, place: &HolePlace) -> i32 {
        let thread = place.thread.filter(|_| place.space == HoleSpace::Everywhere);
        let mark = thread.and_then(|thread| self.metadata.fill_mark(place.peer, thread, place.namespace));
        mark.filter(|mark| *mark < i32::MAX).unwrap_or(0)
    }

    fn clear_holes_above(&self, (peer, namespace): (PeerId, i32), id: i32, changes: &mut HoleChanges) {
        if self.index.top(peer, namespace).is_none_or(|top| top.id.id <= id) {
            self.holes.remove(&HolePlace::everywhere(peer, namespace, None), &(id..=*ALL_IDS.end()), changes);
        }
    }

    fn close_delivered(
        &self,
        space: (PeerId, i32),
        range: &IdRange,
        members: &[HoleMember],
        changes: &mut HoleChanges,
    ) {
        let (peer, namespace) = space;
        self.holes.remove(&HolePlace::everywhere(peer, namespace, None), range, changes);
        let mut places = BTreeSet::new();
        for member in members {
            if member.thread.is_some() && self.seed.has_thread_holes(peer, member.thread, namespace) {
                places.insert(HolePlace::everywhere(peer, namespace, member.thread));
            }
            for thread in self.custom_threads(peer, namespace, member.thread) {
                let place =
                    |tag: &Vec<u8>| HolePlace::new(peer, namespace, thread, HoleSpace::Custom(tag.clone(), None));
                places.extend(member.custom_tags.iter().map(place));
            }
        }
        for place in places {
            self.holes.remove(&place, range, changes);
            if let HoleSpace::Custom(custom_tag, None) = &place.space {
                for tag in self.seed.hole_tags(peer, namespace) {
                    let space = HoleSpace::Custom(custom_tag.clone(), Some(tag));
                    self.holes.remove_if_prepared(&place.with_space(space), range, changes);
                }
            }
        }
    }

    fn keeps_holes(&self, place: &HolePlace) -> bool {
        let HolePlace { peer, namespace, thread, .. } = *place;
        let has_tag = |tag: &u32| self.seed.hole_tags(peer, namespace).any(|other| other == *tag);
        let has_thread = || self.seed.has_thread_holes(peer, thread, namespace);
        match &place.space {
            HoleSpace::Everywhere => thread.is_none() || has_thread(),
            HoleSpace::Tag(tag) => has_tag(tag) && (thread.is_none() || has_thread()),
            HoleSpace::Custom(_, tag) => has_thread() && tag.as_ref().is_none_or(has_tag),
        }
    }

    fn hole_below_page(&self, place: &HolePlace, first: i32, floor: i32, changes: &mut HoleChanges) {
        let floor = floor.max(self.fill_mark_below(place));
        if floor < first - 1 && self.keeps_holes(place) {
            self.holes.add_alone(place, &(floor + 1..=first - 1), changes);
        }
    }
}

impl Tables {
    pub fn complete_history(&self, peer: PeerId, namespace: i32) -> Option<CompleteHistory> {
        let seed = &self.history.seed;
        if !seed.tracks_history(peer, namespace) {
            return None;
        }
        let stored = self.history.complete.get(peer, namespace);
        let complete = match stored {
            Some(stored) => (seed.stored_complete_history)(self, peer, namespace, stored),
            None => (seed.initial_complete_history)(self, peer, namespace),
        };
        if stored != Some(complete) {
            self.set_complete_history(peer, namespace, complete);
        }
        self.history.complete.get(peer, namespace)
    }

    pub(crate) fn set_complete_history(&self, peer: PeerId, namespace: i32, complete: CompleteHistory) {
        if self.history.seed.tracks_history(peer, namespace) {
            self.history.complete.set(peer, namespace, complete);
            self.raise_complete_history(peer, namespace);
        }
    }

    pub(crate) fn raise_complete_history(&self, peer: PeerId, namespace: i32) {
        let history = &self.history;
        if !history.seed.tracks_history(peer, namespace) {
            return;
        }
        let Some(CompleteHistory::Through(current)) = history.complete.get(peer, namespace) else { return };
        let Some(top) = history.index.top(peer, namespace).filter(|top| top.id.id > current) else { return };
        let hole = history.holes.first_above(&HolePlace::everywhere(peer, namespace, None), current);
        let raised = hole.map_or(top.id.id, |hole| top.id.id.min((*hole.start()).max(current + 1) - 1));
        if raised > current {
            history.complete.set(peer, namespace, CompleteHistory::Through(raised));
        }
    }

    fn start_batch(&self, (peer, namespace): (PeerId, i32), stored: StoredWhere) -> Batch {
        self.complete_history(peer, namespace);
        self.raise_complete_history(peer, namespace);
        let complete = self.complete_history(peer, namespace).unwrap_or(CompleteHistory::Unknown);
        let newest_in_place = match stored {
            StoredWhere::Filled(place, _) => {
                let place = HolePlace { peer, namespace, ..place.clone() };
                self.history.newest_id(&place, complete.id().max(self.history.fill_mark_below(&place)))
            }
            _ => None,
        };
        Batch { complete, newest_in_place, members: Vec::new(), held: BTreeMap::new() }
    }

    fn store(
        &self,
        messages: Vec<StoreMessage>,
        stored: StoredWhere,
        changes: &mut MessageChanges,
    ) -> BTreeMap<i64, MessageId> {
        let history = &self.history;
        let mut batches: BTreeMap<(PeerId, i32), Batch> = BTreeMap::new();
        let mut untracked: BTreeMap<(PeerId, i32), i32> = BTreeMap::new();
        for message in &messages {
            let Some(id) = message.index().map(|index| index.id) else { continue };
            let space = (id.peer, id.namespace);
            if !history.seed.tracks_history(id.peer, id.namespace) {
                let lowest = untracked.entry(space).or_insert(id.id);
                *lowest = id.id.min(*lowest);
                continue;
            }
            let batch = batches.entry(space).or_insert_with(|| self.start_batch(space, stored));
            let member = HoleMember {
                id,
                thread: message.data.thread,
                tags: message.data.tags,
                custom_tags: history.host.custom_tags(&message.data.attributes),
            };
            if !batch.held.contains_key(&id.id) && history.index.exists(id) {
                let may_join = !member.custom_tags.is_empty() || history.has_hole_tag(&member);
                batch.held.insert(id.id, may_join.then(|| history.message(id)).flatten());
            }
            batch.members.push(member);
        }
        let ids = history.add(messages, changes);
        for (space, batch) in &batches {
            self.place_batch(*space, batch, stored, &mut changes.holes);
            for held in batch.held.values().flatten() {
                if let Some(message) = history.message(held.index.id) {
                    self.hole_joined_spaces(held, &message, &mut changes.holes);
                }
            }
        }
        if let StoredWhere::Newest | StoredWhere::InOrder = stored {
            for ((peer, namespace), lowest) in untracked {
                let place = HolePlace::everywhere(peer, namespace, None);
                history.holes.remove(&place, &(lowest..=*ALL_IDS.end()), &mut changes.holes);
            }
        }
        ids
    }

    fn place_batch(&self, space: (PeerId, i32), batch: &Batch, stored: StoredWhere, changes: &mut HoleChanges) {
        let (peer, namespace) = space;
        let history = &self.history;
        let complete = batch.complete.id();
        let ids = || batch.members.iter().map(|member| member.id.id);
        let (Some(lowest), Some(highest)) = (ids().min(), ids().max()) else { return };
        let is_new = |member: &&HoleMember| !batch.held.contains_key(&member.id.id) && member.id.id > complete + 1;
        match stored {
            StoredWhere::Anywhere | StoredWhere::Newest => {
                for member in batch.members.iter().filter(is_new) {
                    history.add_hole_below(member, &(complete + 1..=member.id.id - 1), None, changes);
                }
                if matches!(stored, StoredWhere::Newest) && highest > complete {
                    history.clear_holes_above(space, highest, changes);
                }
            }
            StoredWhere::InOrder => {
                match batch.complete {
                    CompleteHistory::Through(_) if highest > complete => {
                        history.close_delivered(space, &(complete + 1..=highest), &batch.members, changes);
                    }
                    CompleteHistory::Unknown if lowest > 1 => {
                        history.add_hole_everywhere(peer, namespace, &(1..=lowest - 1), changes);
                    }
                    _ => {}
                }
                if highest > complete {
                    history.clear_holes_above(space, highest, changes);
                }
                history.complete.set(peer, namespace, CompleteHistory::Through(complete.max(highest)));
            }
            StoredWhere::Filled(place, range) => {
                let place = HolePlace { peer, namespace, ..place.clone() };
                let fills_chat = place == HolePlace::everywhere(peer, namespace, None);
                for member in batch.members.iter().filter(is_new) {
                    let upper = if fills_chat { *range.start() } else { member.id.id } - 1;
                    if upper > complete {
                        history.add_hole_below(member, &(complete + 1..=upper), Some(&place), changes);
                    }
                }
                let first = if highest >= *range.start() { *range.start() } else { lowest };
                history.hole_below_page(&place, first, complete.max(batch.newest_in_place.unwrap_or(0)), changes);
            }
        }
        self.raise_complete_history(peer, namespace);
    }

    fn hole_joined_spaces(&self, previous: &StoredMessage, message: &StoredMessage, changes: &mut HoleChanges) {
        let history = &self.history;
        let MessageId { peer, namespace, id } = message.index.id;
        let is_same_place = (previous.index.id, previous.thread) == (message.index.id, message.thread);
        if !is_same_place || !history.seed.tracks_history(peer, namespace) {
            return;
        }
        let earlier = history.hole_targets(&previous.into());
        let mut joined = history.hole_targets(&message.into());
        joined.retain(|target| !earlier.contains(target));
        if joined.is_empty() {
            return;
        }
        self.complete_history(peer, namespace);
        self.raise_complete_history(peer, namespace);
        let complete = history.complete.get(peer, namespace).map_or(0, CompleteHistory::id);
        if complete + 1 < id {
            joined.iter().for_each(|target| history.add_to_target(target, &(complete + 1..=id - 1), changes));
        }
    }

    fn hole_cleared(&self, part: &HistoryPart, indices: &[MessageIndex], changes: &mut HoleChanges) {
        let peer = part.peer;
        let history = &self.history;
        let namespaces = history.seed.holes.get(&peer.namespace).into_iter().flat_map(|holes| holes.keys());
        for namespace in namespaces.copied().filter(|namespace| part.namespaces.contains(*namespace)) {
            let indices = || indices.iter().filter(|index| index.id.namespace == namespace);
            let ids = || indices().map(|index| index.id.id);
            let last = ids().max().unwrap_or(0);
            if part.thread.is_none() && part.timestamps.is_none() {
                let complete = self.complete_history(peer, namespace).map_or(0, CompleteHistory::id);
                let last = last.max(complete).min(*ALL_IDS.end());
                if last >= 1 {
                    history.add_hole_everywhere(peer, namespace, &(1..=last), changes);
                }
                continue;
            }
            let range = ids().min().unwrap_or(i32::MAX).max(1)..=last.min(*ALL_IDS.end());
            if !range.is_empty() {
                let messages = indices().filter_map(|index| history.get(*index));
                messages.for_each(|message| history.add_hole_below(&(&message).into(), &range, None, changes));
            }
        }
    }

    fn clear(&self, part: &HistoryPart, each_media: &mut dyn FnMut(&Object), changes: &mut MessageChanges) {
        self.history.metadata.remove_fill_marks(part.peer, part.thread);
        let indices = self.history.rows_of(part);
        self.hole_cleared(part, &indices, &mut changes.holes);
        self.history.clear_rows(part, &indices, each_media, changes);
    }

    fn clear_through(&self, top: MessageId, each_media: &mut dyn FnMut(&Object), changes: &mut MessageChanges) {
        let MessageId { peer, namespace, id: top } = top;
        self.history.metadata.remove_fill_marks(peer, None);
        let part = HistoryPart {
            peer,
            thread: None,
            timestamps: None,
            namespaces: MessageNamespaces::Only([namespace].into()),
        };
        self.history.clear_rows(&part, &self.history.rows_of(&part), each_media, changes);
        if top < 1 {
            return;
        }
        self.history.delete_range(peer, namespace, &(1..=top), each_media, changes);
        self.history.remove_hole_everywhere(peer, namespace, &(1..=top.min(*ALL_IDS.end())), &mut changes.holes);
        if self.complete_history(peer, namespace).is_some_and(|complete| complete.id() < top) {
            self.set_complete_history(peer, namespace, CompleteHistory::Through(top));
        }
    }

    fn raise_fill_mark(&self, place: (PeerId, i32), thread: i64, closed: &IdRanges, id: i32) -> bool {
        let (peer, namespace) = place;
        let history = &self.history;
        let mark = history.metadata.fill_mark(peer, thread, namespace).unwrap_or(0);
        let complete = history.complete.get(peer, namespace).map_or(0, CompleteHistory::id);
        let floor = mark.max(complete);
        if id <= floor {
            return true;
        }
        let added = floor + 1..=id;
        let is_proven = closed.contains_all(&added) || {
            let holes = history.holes.closest(&HolePlace::everywhere(peer, namespace, Some(thread)), &ALL_IDS);
            let mut proven = closed.clone();
            proven.extend(&holes);
            proven.contains_all(&added)
        };
        if is_proven {
            history.metadata.set_fill_mark(peer, thread, namespace, id);
        }
        is_proven
    }
}

impl Transaction<'_> {
    fn store(&mut self, messages: Vec<StoreMessage>, stored: StoredWhere) -> BTreeMap<i64, MessageId> {
        let chats = self.messages_for_actions(&messages);
        let ids = self.tables.store(messages, stored, &mut self.changes.messages);
        for (peer, messages) in chats {
            self.run_message_actions(peer, &messages, MessageEvents::Stored);
            self.run_message_actions(peer, &messages, MessageEvents::StoredOrUpdated);
        }
        ids
    }

    pub fn add_messages(&mut self, messages: Vec<StoreMessage>) -> BTreeMap<i64, MessageId> {
        self.store(messages, StoredWhere::Anywhere)
    }

    pub fn add_newest_messages(&mut self, messages: Vec<StoreMessage>) -> BTreeMap<i64, MessageId> {
        self.store(messages, StoredWhere::Newest)
    }

    pub fn add_messages_in_order(&mut self, messages: Vec<StoreMessage>) -> BTreeMap<i64, MessageId> {
        self.store(messages, StoredWhere::InOrder)
    }

    pub fn fill_history(
        &mut self,
        messages: Vec<StoreMessage>,
        place: &HolePlace,
        range: &IdRange,
    ) -> BTreeMap<i64, MessageId> {
        self.store(messages, StoredWhere::Filled(place, range))
    }

    pub fn update_message(&mut self, id: MessageId, update: impl FnOnce(&StoredMessage) -> Option<StoreMessage>) {
        let Some(previous) = self.message(id) else { return };
        let Some(message) = update(&previous) else { return };
        let updated = self.has_message_actions(id.peer).then(|| message.clone());
        self.tables.history.replace(id, message, &mut self.changes.messages);
        if let Some(message) = self.message(id) {
            self.tables.hole_joined_spaces(&previous, &message, &mut self.changes.messages.holes);
        }
        if let Some(message) = updated {
            self.run_message_actions(id.peer, &[message], MessageEvents::StoredOrUpdated);
        }
    }

    pub fn message_sent_in_place(&mut self, id: MessageId, is_in_order: bool) {
        let tables = self.tables;
        let Some(complete) = tables.complete_history(id.peer, id.namespace) else { return };
        if let Some(message) = self.message(id).filter(|_| !is_in_order && id.id > complete.id() + 1) {
            let range = complete.id() + 1..=id.id - 1;
            tables.history.add_hole_below(&(&message).into(), &range, None, &mut self.changes.messages.holes);
        }
        tables.raise_complete_history(id.peer, id.namespace);
    }

    pub fn complete_history(&self, peer: PeerId, namespace: i32) -> Option<CompleteHistory> {
        self.tables.complete_history(peer, namespace)
    }

    pub fn set_complete_history(&mut self, peer: PeerId, namespace: i32, complete: CompleteHistory) {
        self.tables.set_complete_history(peer, namespace, complete);
    }

    pub fn newest_message_id(&self, place: &HolePlace, floor: i32) -> Option<i32> {
        self.tables.history.newest_id(place, floor)
    }

    pub fn close_history_range(&mut self, place: &HolePlace, range: &IdRange) {
        self.tables.history.holes.remove(place, range, &mut self.changes.messages.holes);
        if place.thread.is_none() && place.space == HoleSpace::Everywhere {
            self.tables.raise_complete_history(place.peer, place.namespace);
        }
    }

    pub fn mark_history_start(&mut self, id: MessageId, thread: Option<i64>) {
        self.tables.history.mark_history_start(id, thread, &mut self.changes.messages.holes);
        if thread.is_none() {
            self.tables.raise_complete_history(id.peer, id.namespace);
        }
    }

    pub fn clear_history(&mut self, part: &HistoryPart, mut each_media: impl FnMut(&Object)) {
        self.tables.clear(part, &mut each_media, &mut self.changes.messages);
    }

    pub fn clear_history_through(&mut self, top: MessageId, mut each_media: impl FnMut(&Object)) {
        self.tables.clear_through(top, &mut each_media, &mut self.changes.messages);
    }

    pub fn add_hole_in_every_chat(&mut self, peer_namespaces: &BTreeSet<i32>, namespace: i32) {
        let history = &self.tables.history;
        for peer in self.tables.chat_list.all_peers() {
            if peer_namespaces.contains(&peer.namespace) && history.metadata.is_history_marked(peer) {
                let place = HolePlace::everywhere(peer, namespace, None);
                history.holes.add(&place, &ALL_IDS, &mut self.changes.messages.holes);
            }
        }
    }

    pub fn thread_fill_mark(&self, peer: PeerId, namespace: i32, thread: i64) -> Option<i32> {
        self.tables.history.metadata.fill_mark(peer, thread, namespace)
    }

    pub fn raise_thread_fill_mark(&mut self, place: (PeerId, i32), thread: i64, closed: &IdRanges, id: i32) -> bool {
        self.tables.raise_fill_mark(place, thread, closed, id)
    }
}
