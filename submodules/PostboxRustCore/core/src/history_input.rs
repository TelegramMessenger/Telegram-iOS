use std::collections::{BTreeMap, BTreeSet};
use std::ops::RangeInclusive;

use crate::holes::{HolePlace, HoleSpace, ALL_IDS};
use crate::id_ranges::IdRanges;
use crate::ids::{MessageId, MessageIndex, PeerId};
use crate::message::StoredMessage;
use crate::message_lists::{MessageList, Start};
use crate::postbox::Tables;

pub type HistorySpace = (PeerId, i32);
pub type HistoryHoles = BTreeMap<HistorySpace, IdRanges>;

const LISTED_SPACE: HistorySpace = (PeerId::MAX, 0);
const GROUP_LIMIT: usize = 20;

pub(crate) fn index_in((peer, namespace): HistorySpace, index: MessageIndex) -> MessageIndex {
    MessageIndex { id: MessageId { peer, namespace, ..index.id }, ..index }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum HistoryLocation {
    Chat { peer: PeerId, thread: Option<i64> },
    Joined { peer: PeerId, earlier: Option<MessageId> },
    Comments { peer: PeerId, thread: i64, holes: BTreeMap<i32, IdRanges>, read: Option<MessageId> },
    Listed { indices: Vec<MessageIndex>, holes: IdRanges, read: Option<MessageId> },
}

impl HistoryLocation {
    pub fn peers(&self) -> Vec<PeerId> {
        match self {
            Self::Chat { peer, .. } | Self::Comments { peer, .. } => vec![*peer],
            Self::Joined { peer, earlier } => {
                let mut peers = vec![*peer];
                peers.extend(earlier.map(|id| id.peer));
                peers
            }
            Self::Listed { .. } => Vec::new(),
        }
    }

    pub fn main_peer(&self) -> Option<PeerId> {
        self.peers().first().copied()
    }

    pub fn thread(&self) -> Option<i64> {
        match self {
            Self::Chat { thread, .. } => *thread,
            Self::Comments { thread, .. } => Some(*thread),
            _ => None,
        }
    }

    pub fn is_stored(&self) -> bool {
        matches!(self, Self::Chat { .. } | Self::Joined { .. })
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Namespaces {
    All,
    Only(BTreeSet<i32>),
    Except(BTreeSet<i32>),
}

impl Namespaces {
    pub fn contains(&self, namespace: i32) -> bool {
        match self {
            Self::All => true,
            Self::Only(namespaces) => namespaces.contains(&namespace),
            Self::Except(namespaces) => !namespaces.contains(&namespace),
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct HistoryInput {
    pub location: HistoryLocation,
    pub space: HoleSpace,
    pub namespaces: Namespaces,
    pub completes_groups: bool,
    pub has_positions: bool,
    pub ignored_timestamps: Option<RangeInclusive<i32>>,
    pub ignored_ids: BTreeSet<MessageId>,
}

impl HistoryInput {
    pub fn is_ignored(&self, index: MessageIndex) -> bool {
        let is_ignored = |range: &RangeInclusive<i32>| range.contains(&index.timestamp);
        self.ignored_timestamps.as_ref().is_some_and(is_ignored) || self.ignored_ids.contains(&index.id)
    }

    pub fn matches(&self, message: &StoredMessage) -> bool {
        match &self.space {
            HoleSpace::Everywhere => true,
            HoleSpace::Tag(tag) => message.tags & tag == *tag,
            HoleSpace::Custom(custom_tag, tag) => {
                message.custom_tags.contains(custom_tag) && tag.is_none_or(|tag| message.tags & tag == tag)
            }
        }
    }

    pub fn has_holes(&self, tables: &Tables, space: HistorySpace) -> bool {
        match self.location {
            HistoryLocation::Comments { .. } => true,
            HistoryLocation::Listed { .. } => false,
            _ => tables.history.seed.has_holes(space.0, space.1),
        }
    }

    pub fn spaces(&self, tables: &Tables) -> Vec<HistorySpace> {
        let peers = self.location.peers().into_iter();
        let namespaces =
            |peer| tables.history.index.namespaces(peer).into_iter().map(move |namespace| (peer, namespace));
        let mut spaces: Vec<_> = peers.flat_map(namespaces).filter(|space| self.namespaces.contains(space.1)).collect();
        if matches!(self.location, HistoryLocation::Listed { .. }) {
            spaces.push(LISTED_SPACE);
        }
        spaces
    }

    pub fn holes(&self, tables: &Tables) -> HistoryHoles {
        let holes: HistoryHoles = match &self.location {
            HistoryLocation::Listed { holes, .. } => BTreeMap::from([(LISTED_SPACE, holes.clone())]),
            HistoryLocation::Comments { peer, holes, .. } => {
                let holes = holes.iter().filter(|(namespace, _)| self.namespaces.contains(**namespace));
                holes.map(|(namespace, holes)| ((*peer, *namespace), holes.clone())).collect()
            }
            _ => {
                let thread = self.location.thread();
                let mut result = HistoryHoles::new();
                for peer in self.location.peers() {
                    let namespaces = tables.history.holes.namespaces(peer, thread, &self.space).into_iter();
                    for namespace in namespaces.filter(|namespace| self.namespaces.contains(*namespace)) {
                        let place = HolePlace::new(peer, namespace, thread, self.space.clone());
                        result.insert((peer, namespace), tables.history.holes.closest(&place, &ALL_IDS));
                    }
                }
                result
            }
        };
        holes.into_iter().filter(|(_, holes)| !holes.is_empty()).collect()
    }

    fn list(&self, tables: &Tables, (peer, namespace): HistorySpace) -> MessageList {
        let thread = self.location.thread();
        match &self.space {
            HoleSpace::Everywhere => tables.history.list(peer, namespace, thread, None),
            HoleSpace::Tag(tag) => tables.history.list(peer, namespace, thread, Some(*tag)),
            HoleSpace::Custom(custom_tag, tag) => tables.history.custom_list(peer, namespace, thread, custom_tag, *tag),
        }
    }

    pub fn count(&self, tables: &Tables, space: HistorySpace, lower: MessageIndex, upper: MessageIndex) -> i64 {
        match self.space {
            HoleSpace::Custom(_, None) => 0,
            _ => self.list(tables, space).count(Some(lower), Some(upper)),
        }
    }

    fn indices(
        &self,
        tables: &Tables,
        space: HistorySpace,
        mut start: Start,
        is_later: bool,
        limit: usize,
    ) -> Vec<MessageIndex> {
        let list = match &self.location {
            HistoryLocation::Listed { .. } => None,
            _ => Some(self.list(tables, space)),
        };
        let is_main = self.space == HoleSpace::Everywhere && self.location.thread().is_none();
        let mut found = Vec::new();
        loop {
            let slice = match (&list, &self.location) {
                (Some(list), _) if is_later => list.later(start, limit),
                (Some(list), _) => list.earlier(start, None, limit),
                (None, HistoryLocation::Listed { indices, .. }) => listed(indices, start, is_later, limit),
                (None, _) => Vec::new(),
            };
            let Some(last) = slice.last() else { break };
            let is_end = slice.len() < limit || (list.is_some() && self.space != HoleSpace::Everywhere);
            start = Start::after(*last);
            found.extend(slice.into_iter().filter(|index| !self.is_ignored(*index)));
            if found.len() >= limit || is_end {
                break;
            }
        }
        if is_main && list.is_some() {
            found.truncate(limit);
        }
        found
    }

    pub fn fetch(
        &self,
        tables: &Tables,
        space: HistorySpace,
        start: Start,
        is_later: bool,
        limit: usize,
    ) -> Vec<StoredMessage> {
        let completes_groups = self.location.is_stored()
            && match self.space {
                HoleSpace::Everywhere => false,
                HoleSpace::Tag(_) => self.completes_groups,
                HoleSpace::Custom(..) => true,
            };
        let from = Start { is_inclusive: start.is_inclusive || completes_groups, ..start };
        let past_edge = limit + usize::from(completes_groups && !start.is_inclusive);
        let indices = self.indices(tables, space, from, is_later, past_edge);
        let mut messages: Vec<_> = indices.into_iter().filter_map(|index| tables.history.get(index)).collect();
        if !completes_groups {
            return messages;
        }
        let is_within = |message: &StoredMessage| {
            start.index.is_none_or(|start_index| match message.index.cmp(&start_index) {
                std::cmp::Ordering::Equal => start.is_inclusive,
                order => order.is_gt() == is_later,
            })
        };
        let count = messages.len();
        for step in 0..count {
            let position = if is_later { step } else { count - 1 - step };
            complete_group(tables, &mut messages, position, is_later, limit, is_within);
        }
        messages.retain(is_within);
        messages.truncate(limit);
        messages
    }
}

fn listed(indices: &[MessageIndex], start: Start, is_later: bool, limit: usize) -> Vec<MessageIndex> {
    let is_past = |index: &MessageIndex| {
        start.index.is_none_or(|start_index| match index.cmp(&start_index) {
            std::cmp::Ordering::Equal => start.is_inclusive,
            order => order.is_gt() == is_later,
        })
    };
    if is_later {
        indices.iter().copied().skip_while(|index| !is_past(index)).take(limit).collect()
    } else {
        indices.iter().rev().copied().skip_while(|index| !is_past(index)).take(limit).collect()
    }
}

fn complete_group(
    tables: &Tables,
    messages: &mut Vec<StoredMessage>,
    position: usize,
    is_later: bool,
    limit: usize,
    is_within: impl Fn(&StoredMessage) -> bool,
) {
    let Some(message) = messages.get(position).filter(|message| message.group_stable_id.is_some()) else { return };
    let group = tables.history.group(message.index.id, GROUP_LIMIT).filter(|group| group.len() > 1);
    let Some(group) = group else { return };
    messages.remove(position);
    for message in group.into_iter().filter(&is_within) {
        if !messages.iter().any(|other| other.index.id == message.index.id) {
            messages.push(message);
        }
    }
    messages.sort_by_key(|message| message.index);
    let limit = limit + messages.iter().filter(|message| !is_within(message)).count();
    if is_later {
        messages.drain(..messages.len().saturating_sub(limit));
    } else {
        messages.reverse();
        messages.truncate(limit);
    }
}
