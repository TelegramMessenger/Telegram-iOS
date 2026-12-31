use std::cmp::Ordering;
use std::collections::{BTreeMap, BTreeSet};
use std::rc::Rc;

use crate::history::UpdatedMedia;
use crate::history_entries::{
    position, sample_entries, sample_holes, Anchor, ClipRange, HistoryEntry, HoleDirection, RenderedEntry,
    SpaceEntries, ViewHole,
};
use crate::history_input::{index_in, HistoryHoles, HistoryInput, HistorySpace};
use crate::host::Object;
use crate::id_ranges::IdRanges;
use crate::ids::{IdRange, MessageId, MessageIndex, PeerId};
use crate::message::StoredMessage;
use crate::message_lists::{EntryLocation, Start};
use crate::postbox::Tables;
use crate::stories::StoryId;

const GROUP_LIMIT: usize = 20;

fn is_known_hole(holes: &HistoryHoles, space: HistorySpace, range: &IdRange) -> bool {
    holes.get(&space).is_some_and(|holes| holes.contains_all(range))
}

fn remove_hole(holes: &mut HistoryHoles, space: HistorySpace, range: &IdRange) -> bool {
    let Some(holes) = holes.get_mut(&space).filter(|holes| holes.intersects(range)) else { return false };
    holes.remove(range);
    true
}

pub struct Sample {
    pub anchor: Anchor,
    pub entries: Vec<RenderedEntry>,
    pub unrendered: Vec<HistoryEntry>,
    pub has_hole_below: bool,
    pub has_hole_above: bool,
    pub hole: Option<ViewHole>,
}

struct HoldBack {
    lowest: i32,
    highest: i32,
    missing: IdRanges,
}

impl HoldBack {
    fn holds(&self, id: i32) -> bool {
        let gap = if id > self.highest { self.highest + 1..=id - 1 } else { id + 1..=self.lowest - 1 };
        self.missing.intersects(&gap)
    }
}

pub struct Sampling<'a> {
    pub clips_holes: bool,
    pub kept_ids: &'a BTreeSet<MessageId>,
    pub renders: bool,
}

pub struct LoadedHistory {
    anchor: Anchor,
    input: HistoryInput,
    half_limit: usize,
    spaces: BTreeMap<HistorySpace, SpaceEntries>,
    holes: HistoryHoles,
    late_holes: HistoryHoles,
    sampled_ids: BTreeSet<MessageId>,
    shown_when_holed: BTreeSet<MessageId>,
    spaces_with_removals: BTreeSet<HistorySpace>,
    outdated_spaces: BTreeSet<HistorySpace>,
}

fn space_of(id: MessageId) -> HistorySpace {
    (id.peer, id.namespace)
}

impl LoadedHistory {
    pub fn new(tables: &Tables, input: HistoryInput, anchor: Anchor, half_limit: usize, holes: HistoryHoles) -> Self {
        let mut history = Self {
            anchor,
            half_limit,
            spaces: BTreeMap::new(),
            holes,
            late_holes: HistoryHoles::new(),
            sampled_ids: BTreeSet::new(),
            shown_when_holed: BTreeSet::new(),
            spaces_with_removals: BTreeSet::new(),
            outdated_spaces: BTreeSet::new(),
            input,
        };
        for space in history.input.spaces(tables) {
            history.fill(tables, space);
        }
        history
    }

    fn missing(
        &self,
        tables: &Tables,
        space: HistorySpace,
        known: &[HistoryEntry],
        is_later: bool,
    ) -> Vec<HistoryEntry> {
        let (first, last) = (MessageIndex::lowest_in(space.0, space.1), MessageIndex::highest_in(space.0, space.1));
        let indices = known.iter().map(HistoryEntry::index);
        let start = match (if is_later { indices.max() } else { indices.min() }, self.anchor) {
            (Some(index), _) => Start::after(index),
            (None, Anchor::Index(index)) => Start { index: Some(index_in(space, index)), is_inclusive: !is_later },
            (None, Anchor::Earliest) => Start { index: Some(first), is_inclusive: !is_later },
            (None, Anchor::Latest) => Start { index: Some(last), is_inclusive: !is_later },
        };
        let limit = self.half_limit.saturating_sub(known.len());
        if limit == 0 {
            return Vec::new();
        }
        self.input
            .fetch(tables, space, start, is_later, limit)
            .into_iter()
            .map(Box::new)
            .map(HistoryEntry::new)
            .collect()
    }

    fn fill(&mut self, tables: &Tables, space: HistorySpace) {
        let mut entries = self.spaces.remove(&space).unwrap_or_default();
        let mut lower = self.missing(tables, space, &entries.lower, false);
        lower.reverse();
        lower.append(&mut entries.lower);
        entries.lower = lower;
        let higher = self.missing(tables, space, &entries.higher, true);
        entries.higher.extend(higher);
        if self.input.has_positions && self.input.location.is_stored() {
            let first = entries.iter().next().map(HistoryEntry::index);
            if let Some(first) = first {
                entries.number(self.first_location(tables, space, first));
            }
        }
        if self.input.has_holes(tables, space) {
            entries.order_by_id();
        }
        self.spaces.insert(space, entries);
    }

    fn first_location(&self, tables: &Tables, space: HistorySpace, first: MessageIndex) -> EntryLocation {
        let bounds =
            |(peer, namespace)| (MessageIndex::lowest_in(peer, namespace), MessageIndex::highest_in(peer, namespace));
        let count = |space, lower, upper| self.input.count(tables, space, lower, upper);
        let (lower, upper) = bounds(space);
        let (previous, next) = (count(space, lower, first), count(space, first, upper));
        let mut location = EntryLocation { index: previous - 1, count: previous + next - 1 };
        for other in self.input.spaces(tables).into_iter().filter(|other| other.0 != space.0) {
            let (lower, upper) = bounds(other);
            location.index += count(other, lower, index_in(other, first));
            location.count += count(other, lower, upper);
        }
        location
    }

    pub fn insert_hole(&mut self, space: HistorySpace, range: &IdRange) -> bool {
        if is_known_hole(&self.holes, space, range) {
            return true;
        }
        let late = self.late_holes.entry(space).or_default();
        if late.contains_all(range) {
            return false;
        }
        late.insert(range);
        self.shown_when_holed.extend(&self.sampled_ids);
        true
    }

    pub fn remove_hole(&mut self, space: HistorySpace, range: &IdRange) -> bool {
        let is_removed = remove_hole(&mut self.holes, space, range);
        let is_late_removed = remove_hole(&mut self.late_holes, space, range);
        self.late_holes.retain(|_, holes| !holes.is_empty());
        is_removed || is_late_removed
    }

    fn hold_backs(&self, kept_ids: &BTreeSet<MessageId>, clipped: &[ClipRange]) -> BTreeMap<HistorySpace, HoldBack> {
        let is_shown = |id: &MessageId| kept_ids.contains(id) || self.shown_when_holed.contains(id);
        let mut result = BTreeMap::new();
        for (space, entries) in &self.spaces {
            let mut missing = self.holes.get(space).cloned().unwrap_or_default();
            missing.extend(self.late_holes.get(space).unwrap_or(&IdRanges::default()));
            if missing.is_empty() {
                continue;
            }
            for index in entries.iter().map(HistoryEntry::index) {
                if kept_ids.contains(&index.id) || !clipped.iter().any(|range| range.contains(&index)) {
                    missing.remove(&(index.id.id..=index.id.id));
                }
            }
            let shown = || entries.iter().map(|entry| entry.index().id).filter(is_shown).map(|id| id.id);
            if let Some((lowest, highest)) = shown().min().zip(shown().max()) {
                result.insert(*space, HoldBack { lowest, highest, missing });
            }
        }
        result
    }

    pub fn set_timestamp(&mut self, index: MessageIndex, timestamp: i32) -> bool {
        let Some(space) = self.spaces.get_mut(&space_of(index.id)) else { return false };
        let Some(mut entry) = space.find(index).cloned() else { return false };
        self.remove(index);
        entry.edit(|message| message.index.timestamp = timestamp);
        self.add(entry);
        true
    }

    pub fn set_groups(&mut self, groups: &BTreeMap<MessageId, u32>) -> bool {
        let mut is_updated = false;
        for (id, group) in groups {
            let entries = self.spaces.get_mut(&space_of(*id)).into_iter().flat_map(SpaceEntries::iter_mut);
            for entry in entries.filter(|entry| entry.index().id == *id) {
                entry.edit(|message| message.group_stable_id = Some(*group));
                is_updated = true;
            }
        }
        is_updated
    }

    pub fn set_embedded_media(&mut self, index: MessageIndex, media: &[Object]) -> bool {
        let Some(space) = self.spaces.get_mut(&space_of(index.id)) else { return false };
        let Some(entry) = space.find(index) else { return false };
        if let HistoryEntry::Stored { message, .. } = entry {
            message.embedded_media = media.to_vec();
        }
        true
    }

    fn edit_rendered(&mut self, mut edit: impl FnMut(&mut RenderedEntry, &mut bool) -> bool) -> bool {
        let mut is_updated = false;
        for entry in self.spaces.values_mut().flat_map(SpaceEntries::iter_mut) {
            if let HistoryEntry::Rendered { entry, reloads_peers, .. } = entry {
                is_updated |= edit(entry, reloads_peers);
            }
        }
        is_updated
    }

    pub fn update_media(&mut self, tables: &Tables, updated: &UpdatedMedia) -> bool {
        self.edit_rendered(|entry, reloads_peers| {
            let is_updated = tables.has_updated_media(&entry.message, updated);
            if is_updated {
                *reloads_peers |= tables.update_message_media(Rc::make_mut(&mut entry.message), updated) == Some(true);
            }
            is_updated
        })
    }

    pub fn update_stories(&mut self, tables: &Tables, updated: &[StoryId]) -> bool {
        self.edit_rendered(|entry, _| {
            let is_updated = tables.refers_to_stories(&entry.message, updated);
            if is_updated {
                tables.reload_message_stories(Rc::make_mut(&mut entry.message));
            }
            is_updated
        })
    }

    pub fn update_peers(&mut self, updated: &BTreeMap<PeerId, Object>) -> bool {
        self.edit_rendered(|entry, _| {
            let is_updated = entry.message.has_updated_peers(updated);
            if is_updated {
                Rc::make_mut(&mut entry.message).replace_peers(updated);
            }
            is_updated
        })
    }

    pub fn add_message(&mut self, message: Box<StoredMessage>) -> bool {
        self.add(HistoryEntry::new(message))
    }

    fn add(&mut self, entry: HistoryEntry) -> bool {
        let index = entry.index();
        if self.input.is_ignored(index) {
            return false;
        }
        let space = space_of(index.id);
        let is_lower = self.anchor.order_in(space, index) != Ordering::Less;
        let entries = self.spaces.entry(space).or_default();
        let is_updated = entries.reload_referring(index.id);
        let side = if is_lower { &mut entries.lower } else { &mut entries.higher };
        let position = match position(side, index) {
            Ok(position) => {
                side[position] = entry;
                return true;
            }
            Err(position) => position,
        };
        let outer = if is_lower { 0 } else { side.len() };
        if position == outer && side.len() >= self.half_limit {
            return is_updated;
        }
        if position == outer && self.spaces_with_removals.contains(&space) {
            self.outdated_spaces.insert(space);
        }
        side.insert(position, entry);
        if side.len() > self.half_limit {
            side.remove(if is_lower { 0 } else { side.len() - 1 });
        }
        true
    }

    pub fn note_message(&mut self, id: MessageId) -> bool {
        self.spaces.values_mut().fold(false, |is_updated, entries| entries.reload_referring(id) | is_updated)
    }

    pub fn remove(&mut self, index: MessageIndex) -> bool {
        let space = space_of(index.id);
        let Some(entries) = self.spaces.get_mut(&space) else { return false };
        let mut is_updated = false;
        for entry in entries.referring(index.id) {
            if let HistoryEntry::Rendered { entry, .. } = entry {
                Rc::make_mut(&mut entry.message).associated_messages.remove(&index.id);
                is_updated = true;
            }
        }
        if entries.remove(index) {
            self.spaces_with_removals.insert(space);
            is_updated = true;
        }
        is_updated
    }

    fn refill(&mut self, tables: &Tables) {
        let mut spaces = std::mem::take(&mut self.spaces_with_removals);
        if spaces.is_empty() {
            return;
        }
        if self.input.has_positions && self.input.location.peers().len() > 1 {
            spaces.extend(self.spaces.keys());
        }
        for space in std::mem::take(&mut self.outdated_spaces) {
            self.spaces.remove(&space);
        }
        for space in spaces {
            self.fill(tables, space);
        }
    }

    pub fn sample(&mut self, tables: &Tables, sampling: &Sampling) -> Sample {
        self.refill(tables);
        let sides = sample_entries(&self.spaces, self.half_limit);
        let thread = self.input.location.thread();
        let holes = sample_holes(&self.spaces, &self.holes, thread, self.anchor, self.half_limit);
        let hold_backs = match sampling.clips_holes {
            true => self.hold_backs(sampling.kept_ids, &holes.clipped),
            false => BTreeMap::new(),
        };
        let is_empty = sides.iter().all(Vec::is_empty);
        let mut is_clipped = [is_empty && !holes.clipped.is_empty(); 2];
        let (mut rendered, mut unrendered) = (Vec::new(), Vec::new());
        for (side, positions) in sides.iter().enumerate() {
            let outer = if side == 0 { 0 } else { positions.len().saturating_sub(1) };
            for (step, (space, position)) in positions.iter().enumerate() {
                let entries = self.spaces.get_mut(space).expect("a sampled space has entries");
                let entry = &mut if side == 0 { &mut entries.lower } else { &mut entries.higher }[*position];
                let index = entry.index();
                let is_hidden = sampling.clips_holes
                    && !sampling.kept_ids.contains(&index.id)
                    && (holes.clipped.iter().any(|range| range.contains(&index))
                        || hold_backs.get(space).is_some_and(|hold_back| hold_back.holds(index.id.id)));
                if is_hidden {
                    is_clipped[side] |= step == outer;
                } else if sampling.renders {
                    rendered.push(render(tables, entry));
                } else {
                    unrendered.push(entry.clone());
                }
            }
        }
        self.sampled_ids = rendered.iter().map(|entry: &RenderedEntry| entry.message.id()).collect();
        self.sampled_ids.extend(unrendered.iter().map(|entry: &HistoryEntry| entry.index().id));
        if !self.late_holes.is_empty() {
            self.shown_when_holed.extend(&self.sampled_ids);
        }
        Sample {
            anchor: self.anchor,
            entries: rendered,
            unrendered,
            has_hole_below: is_clipped[0],
            has_hole_above: is_clipped[1],
            hole: holes.hole,
        }
    }
}

fn render(tables: &Tables, entry: &mut HistoryEntry) -> RenderedEntry {
    let rendered = match entry {
        HistoryEntry::Stored { message, location } => {
            let message = tables.render(StoredMessage::clone(message));
            let is_author_contact = tables.is_contact_author(&message);
            RenderedEntry { message: Rc::new(message), location: *location, is_author_contact }
        }
        HistoryEntry::Rendered { entry, reloads_messages, reloads_peers } => {
            if *reloads_messages {
                let message = Rc::make_mut(&mut entry.message);
                message.associated_messages = tables.associated_messages(&message.associated_ids);
            }
            if *reloads_peers {
                tables.reload_message_peers(Rc::make_mut(&mut entry.message));
            }
            entry.clone()
        }
    };
    *entry = HistoryEntry::Rendered { entry: rendered.clone(), reloads_messages: false, reloads_peers: false };
    rendered
}

pub struct LoadingHistory {
    pub id: MessageId,
    pub anchor: Option<MessageIndex>,
    pub entries: Vec<RenderedEntry>,
    thread: Option<i64>,
    holes: HistoryHoles,
    shows_anchor: bool,
}

pub enum LoadingStep {
    Ready(Anchor, HistoryHoles),
    Hole(ViewHole),
}

impl LoadingHistory {
    pub fn new(tables: &Tables, input: &HistoryInput, id: MessageId, thread: Option<i64>, shows_anchor: bool) -> Self {
        Self { id, anchor: None, entries: Vec::new(), thread, holes: input.holes(tables), shows_anchor }
    }

    pub fn has_hole(&self, space: HistorySpace, range: &IdRange) -> bool {
        is_known_hole(&self.holes, space, range)
    }

    pub fn remove_hole(&mut self, space: HistorySpace, range: &IdRange) -> bool {
        remove_hole(&mut self.holes, space, range)
    }

    pub fn shows_anchor(&self) -> bool {
        self.shows_anchor
    }

    pub fn step(&mut self, tables: &Tables) -> LoadingStep {
        loop {
            let MessageId { peer, namespace, id } = self.id;
            if self.holes.get(&(peer, namespace)).is_some_and(|holes| holes.contains(id)) {
                self.show_anchor(tables);
                let direction = HoleDirection::Around(id);
                return LoadingStep::Hole(ViewHole { peer, namespace, thread: self.thread, direction });
            }
            if let Some(index) = tables.history.index.get(self.id) {
                return LoadingStep::Ready(Anchor::Index(index), self.holes.clone());
            }
            match tables.history.index.above(self.id) {
                Some(index) => self.id = index.id,
                None => return LoadingStep::Ready(Anchor::Latest, self.holes.clone()),
            }
        }
    }

    fn show_anchor(&mut self, tables: &Tables) {
        self.anchor = None;
        self.entries.clear();
        if !self.shows_anchor {
            return;
        }
        let Some(message) = tables.history.message(self.id) else { return };
        self.anchor = Some(message.index);
        let mut group = tables.history.group(self.id, GROUP_LIMIT).unwrap_or_else(|| vec![message]);
        group.sort_by_key(|message| message.index);
        self.entries = group
            .into_iter()
            .map(|message| {
                let mut entry = HistoryEntry::new(Box::new(message));
                render(tables, &mut entry)
            })
            .collect();
    }
}
