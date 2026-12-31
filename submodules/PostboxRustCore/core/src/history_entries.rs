use std::cmp::Ordering;
use std::collections::BTreeMap;
use std::ops::RangeInclusive;
use std::rc::Rc;

use crate::history_input::{index_in, HistoryHoles, HistorySpace};
use crate::holes::ALL_IDS;
use crate::id_ranges::IdRanges;
use crate::ids::{IdRange, MessageId, MessageIndex, PeerId};
use crate::message::StoredMessage;
use crate::message_lists::EntryLocation;
use crate::rendered_message::Message;

const FIRST_ID: i32 = *ALL_IDS.start();
const LAST_ID: i32 = *ALL_IDS.end();

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Anchor {
    Earliest,
    Latest,
    Index(MessageIndex),
}

impl Anchor {
    pub fn order_in(self, space: HistorySpace, index: MessageIndex) -> Ordering {
        self.compare(index, |anchor| index_in(space, anchor))
    }

    pub fn order(self, index: MessageIndex) -> Ordering {
        self.compare(index, |anchor| anchor)
    }

    fn compare(self, index: MessageIndex, place: impl Fn(MessageIndex) -> MessageIndex) -> Ordering {
        match self {
            Self::Earliest => Ordering::Less,
            Self::Latest => Ordering::Greater,
            Self::Index(anchor) => place(anchor).cmp(&index),
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct RenderedEntry {
    pub message: Rc<Message>,
    pub location: Option<EntryLocation>,
    pub is_author_contact: bool,
}

#[derive(Debug, Clone)]
pub enum HistoryEntry {
    Stored { message: Box<StoredMessage>, location: Option<EntryLocation> },
    Rendered { entry: RenderedEntry, reloads_messages: bool, reloads_peers: bool },
}

impl HistoryEntry {
    pub fn new(message: Box<StoredMessage>) -> Self {
        Self::Stored { message, location: None }
    }

    pub fn stored(&self) -> &StoredMessage {
        match self {
            Self::Stored { message, .. } => message,
            Self::Rendered { entry, .. } => &entry.message.stored,
        }
    }

    pub fn index(&self) -> MessageIndex {
        self.stored().index
    }

    fn refers_to(&self, id: MessageId) -> bool {
        matches!(self, Self::Rendered { entry, .. } if entry.message.associated_ids.contains(&id))
    }

    pub fn edit(&mut self, edit: impl FnOnce(&mut StoredMessage)) {
        match self {
            Self::Stored { message, .. } => edit(message),
            Self::Rendered { entry, .. } => edit(&mut Rc::make_mut(&mut entry.message).stored),
        }
    }

    fn set_location(&mut self, value: EntryLocation) {
        match self {
            Self::Stored { location, .. } => *location = Some(value),
            Self::Rendered { entry, .. } => entry.location = Some(value),
        }
    }
}

pub fn position(entries: &[HistoryEntry], index: MessageIndex) -> Result<usize, usize> {
    let (mut low, mut high) = (0, entries.len());
    while low < high {
        let middle = (low + high - 1) / 2;
        match entries[middle].index().cmp(&index) {
            Ordering::Less => low = middle + 1,
            Ordering::Greater => high = middle,
            Ordering::Equal => return Ok(middle),
        }
    }
    Err(low)
}

pub fn count_to_anchor<T>(entries: &[T], anchor: Anchor, index: impl Fn(&T) -> MessageIndex) -> usize {
    let (mut low, mut high) = (0, entries.len());
    while low < high {
        let middle = (low + high - 1) / 2;
        match anchor.order(index(&entries[middle])) {
            Ordering::Greater => low = middle + 1,
            Ordering::Less => high = middle,
            Ordering::Equal => return middle + 1,
        }
    }
    high
}

#[derive(Debug, Clone, Default)]
pub struct SpaceEntries {
    pub lower: Vec<HistoryEntry>,
    pub higher: Vec<HistoryEntry>,
}

impl SpaceEntries {
    pub fn is_empty(&self) -> bool {
        self.lower.is_empty() && self.higher.is_empty()
    }

    pub fn iter(&self) -> impl Iterator<Item = &HistoryEntry> {
        self.lower.iter().chain(&self.higher)
    }

    pub fn iter_mut(&mut self) -> impl Iterator<Item = &mut HistoryEntry> {
        self.lower.iter_mut().chain(&mut self.higher)
    }

    pub fn find(&mut self, index: MessageIndex) -> Option<&mut HistoryEntry> {
        if let Ok(position) = position(&self.lower, index) {
            return self.lower.get_mut(position);
        }
        position(&self.higher, index).ok().and_then(|position| self.higher.get_mut(position))
    }

    pub fn remove(&mut self, index: MessageIndex) -> bool {
        if let Ok(position) = position(&self.lower, index) {
            self.lower.remove(position);
            return true;
        }
        position(&self.higher, index).map(|position| self.higher.remove(position)).is_ok()
    }

    pub fn referring(&mut self, id: MessageId) -> impl Iterator<Item = &mut HistoryEntry> {
        self.iter_mut().filter(move |entry| entry.refers_to(id))
    }

    pub fn reload_referring(&mut self, id: MessageId) -> bool {
        let mut is_updated = false;
        for entry in self.referring(id) {
            if let HistoryEntry::Rendered { reloads_messages, .. } = entry {
                *reloads_messages = true;
                is_updated = true;
            }
        }
        is_updated
    }

    pub fn order_by_id(&mut self) {
        let is_ordered = |entries: &[HistoryEntry]| entries.is_sorted_by_key(|entry| entry.index().id.id);
        if !is_ordered(&self.lower) || !is_ordered(&self.higher) {
            self.lower.sort_by_key(|entry| entry.index().id.id);
            self.higher.sort_by_key(|entry| entry.index().id.id);
        }
    }

    pub fn number(&mut self, mut location: EntryLocation) {
        for entry in self.iter_mut() {
            entry.set_location(location);
            location.index += 1;
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
pub enum HoleDirection {
    Around(i32),
    Range { start: i32, end: i32 },
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
pub struct ViewHole {
    pub peer: PeerId,
    pub namespace: i32,
    pub thread: Option<i64>,
    pub direction: HoleDirection,
}

pub type ClipRange = RangeInclusive<MessageIndex>;

const EVERYTHING: ClipRange = MessageIndex::LOWEST..=MessageIndex::HIGHEST;

pub struct SampledHoles {
    pub clipped: Vec<ClipRange>,
    pub hole: Option<ViewHole>,
}

struct SideHole {
    distance: usize,
    direction: HoleDirection,
    clipped: ClipRange,
}

fn id_of(entry: &HistoryEntry) -> i32 {
    entry.index().id.id
}

fn between(first: i32, second: i32) -> IdRange {
    first.min(second)..=first.max(second)
}

fn hole_below(entries: &SpaceEntries, holes: &IdRanges, half_limit: usize) -> Option<SideHole> {
    let count = entries.lower.len();
    let from = entries.higher.first().map_or(LAST_ID, id_of);
    let edge = (count < half_limit).then_some((0, FIRST_ID));
    let positions = entries.lower.iter().enumerate().map(|(position, entry)| (position + 1, id_of(entry))).rev();
    let (position, _) = positions.chain(edge).find(|(_, id)| holes.intersects(&between(*id, from)))?;
    let clipped = match (entries.lower.get(position), entries.higher.first()) {
        (Some(next), _) if holes.contains(id_of(next)) => MessageIndex::LOWEST..=next.index(),
        (Some(next), _) | (None, Some(next)) => MessageIndex::LOWEST..=next.index().predecessor_in_peer(),
        (None, None) => EVERYTHING,
    };
    let start = holes.at_or_below(from).unwrap_or(from);
    let direction = HoleDirection::Range { start, end: FIRST_ID };
    Some(SideHole { distance: count + 1 - position, direction, clipped })
}

fn hole_above(entries: &SpaceEntries, holes: &IdRanges, half_limit: usize) -> Option<SideHole> {
    let count = entries.higher.len();
    let from = entries.lower.last().map_or(FIRST_ID, id_of);
    let edge = (count < half_limit).then_some((count, LAST_ID));
    let positions = entries.higher.iter().enumerate().map(|(position, entry)| (position, id_of(entry)));
    let (distance, _) = positions.chain(edge).find(|(_, id)| holes.intersects(&between(*id, from)))?;
    let previous = distance.checked_sub(1).map(|position| &entries.higher[position]);
    let clipped = match (previous, entries.lower.last()) {
        (Some(previous), _) if holes.contains(id_of(previous)) => previous.index()..=MessageIndex::HIGHEST,
        (Some(previous), _) | (None, Some(previous)) => previous.index().successor_in_peer()..=MessageIndex::HIGHEST,
        (None, None) => EVERYTHING,
    };
    let start = holes.at_or_above(from).unwrap_or(from);
    Some(SideHole { distance, direction: HoleDirection::Range { start, end: LAST_ID }, clipped })
}

pub fn sample_holes(
    entries: &BTreeMap<HistorySpace, SpaceEntries>,
    holes: &HistoryHoles,
    thread: Option<i64>,
    anchor: Anchor,
    half_limit: usize,
) -> SampledHoles {
    let mut clipped = Vec::new();
    let mut sampled: Option<(Option<usize>, ViewHole)> = None;
    for (space, holes) in holes.iter().filter(|(_, holes)| !holes.is_empty()) {
        let hole = |direction| ViewHole { peer: space.0, namespace: space.1, thread, direction };
        let everything = |direction| SampledHoles { clipped: vec![EVERYTHING], hole: Some(hole(direction)) };
        let anchor_id = match anchor {
            Anchor::Index(index) if index.id.peer == space.0 => Some(index.id),
            _ => None,
        };
        if let Some(id) = anchor_id.filter(|id| id.namespace == space.1 && holes.contains(id.id)) {
            return everything(HoleDirection::Around(id.id));
        }
        let Some(entries) = entries.get(space).filter(|entries| !entries.is_empty()) else {
            let direction = match anchor {
                Anchor::Earliest => HoleDirection::Range { start: FIRST_ID, end: LAST_ID },
                _ => HoleDirection::Range { start: LAST_ID, end: FIRST_ID },
            };
            if anchor_id.is_some() {
                return everything(direction);
            }
            sampled = Some((None, hole(direction)));
            continue;
        };
        let lower = hole_below(entries, holes, half_limit);
        let higher = hole_above(entries, holes, half_limit);
        clipped.extend([&lower, &higher].into_iter().flatten().map(|side| side.clipped.clone()));
        let chosen = match (lower, higher) {
            (Some(lower), Some(higher)) => {
                let is_lower = match entries.lower.is_empty() == entries.higher.is_empty() {
                    true => lower.distance < higher.distance,
                    false => !entries.lower.is_empty(),
                };
                if is_lower {
                    lower
                } else {
                    higher
                }
            }
            (lower, higher) => match lower.or(higher) {
                Some(side) => side,
                None => continue,
            },
        };
        let is_closer = match &sampled {
            None => true,
            Some((distance, _)) => distance.is_some_and(|distance| chosen.distance < distance),
        };
        if is_closer {
            sampled = Some((Some(chosen.distance), hole(chosen.direction)));
        }
    }
    SampledHoles { clipped, hole: sampled.map(|(_, hole)| hole) }
}

pub type EntryPosition = (HistorySpace, usize);

pub fn sample_entries(entries: &BTreeMap<HistorySpace, SpaceEntries>, half_limit: usize) -> [Vec<EntryPosition>; 2] {
    let merge = |is_later: bool| {
        let sides: Vec<(HistorySpace, &[HistoryEntry])> = entries
            .iter()
            .map(|(space, entries)| {
                (*space, if is_later { entries.higher.as_slice() } else { entries.lower.as_slice() })
            })
            .collect();
        let mut taken = vec![0; sides.len()];
        let mut result = Vec::new();
        while result.len() < half_limit {
            let mut best: Option<(usize, usize, MessageIndex)> = None;
            for (side, (_, entries)) in
                sides.iter().enumerate().filter(|(side, (_, entries))| taken[*side] < entries.len())
            {
                let position = if is_later { taken[side] } else { entries.len() - 1 - taken[side] };
                let index = entries[position].index();
                if best.is_none_or(|(_, _, other)| if is_later { index < other } else { index > other }) {
                    best = Some((side, position, index));
                }
            }
            let Some((side, position, _)) = best else { break };
            taken[side] += 1;
            result.push((sides[side].0, position));
        }
        result
    };
    let mut lower = merge(false);
    lower.reverse();
    [lower, merge(true)]
}
