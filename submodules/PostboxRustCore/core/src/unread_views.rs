use std::collections::BTreeSet;

use crate::chat_list::{GroupId, ROOT_GROUP};
use crate::ids::PeerId;
use crate::key::Key;
use crate::postbox::{Changes, Tables};
use crate::read_states::{is_marked_unread, unread_count, PeerReadStates};
use crate::unread_counters::UnreadTotals;
use crate::view::assign;

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum UnreadItem {
    Total { preference: Option<Key> },
    Group(GroupId),
    Peer { peer: PeerId, handles_threads: bool },
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum UnreadValue {
    Total { preference: Option<Vec<u8>>, totals: UnreadTotals },
    Group(UnreadTotals),
    Peer(Option<PeerReadStates>),
}

pub struct UnreadCountsView {
    items: Vec<UnreadItem>,
    values: Vec<UnreadValue>,
}

fn load(tables: &Tables, item: &UnreadItem) -> UnreadValue {
    match item {
        UnreadItem::Total { preference } => UnreadValue::Total {
            preference: preference.as_ref().and_then(|key| tables.preferences.get(key)),
            totals: tables.unread.totals(ROOT_GROUP),
        },
        UnreadItem::Group(group) => UnreadValue::Group(tables.unread.totals(*group)),
        UnreadItem::Peer { peer, handles_threads } => UnreadValue::Peer(tables.unread_states(*peer, *handles_threads)),
    }
}

impl UnreadCountsView {
    pub fn new(tables: &Tables, items: Vec<UnreadItem>) -> Self {
        let values = items.iter().map(|item| load(tables, item)).collect();
        Self { items, values }
    }

    pub fn values(&self) -> &[UnreadValue] {
        &self.values
    }

    pub fn total(&self) -> Option<(Option<&[u8]>, &UnreadTotals)> {
        self.values.iter().find_map(|value| match value {
            UnreadValue::Total { preference, totals } => Some((preference.as_deref(), totals)),
            _ => None,
        })
    }

    pub fn peer(&self, peer: PeerId) -> Option<(i32, bool)> {
        self.items.iter().zip(&self.values).find_map(|item| match item {
            (UnreadItem::Peer { peer: other, .. }, UnreadValue::Peer(states)) if *other == peer => {
                Some(states.as_ref().map_or((0, false), |states| (unread_count(states), is_marked_unread(states))))
            }
            _ => None,
        })
    }

    pub fn replay(&mut self, tables: &Tables, changes: &Changes) -> bool {
        let mut updated = false;
        for (item, value) in self.items.iter().zip(&mut self.values) {
            let is_affected = match item {
                UnreadItem::Total { .. } => changes.unread.totals.contains_key(&ROOT_GROUP),
                UnreadItem::Group(group) => changes.unread.totals.contains_key(group),
                UnreadItem::Peer { peer, handles_threads } => {
                    tables.may_have_unread_change(*peer, *handles_threads, changes)
                }
            };
            if is_affected {
                updated |= assign(value, load(tables, item));
            }
        }
        updated
    }

    pub fn refresh(&mut self, tables: &Tables) -> bool {
        assign(&mut self.values, self.items.iter().map(|item| load(tables, item)).collect())
    }
}

pub struct InvalidSummariesView {
    summaries: BTreeSet<(GroupId, i32)>,
}

impl InvalidSummariesView {
    pub fn new(tables: &Tables) -> Self {
        Self { summaries: tables.unread.invalid_summaries() }
    }

    pub fn summaries(&self) -> &BTreeSet<(GroupId, i32)> {
        &self.summaries
    }

    pub fn replay(&mut self, changes: &Changes) -> bool {
        changes.unread.invalid_summaries.iter().fold(false, |updated, (summary, is_invalid)| {
            let is_changed = if *is_invalid { self.summaries.insert(*summary) } else { self.summaries.remove(summary) };
            updated | is_changed
        })
    }
}
