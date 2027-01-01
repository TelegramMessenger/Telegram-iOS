use std::collections::BTreeSet;

use crate::ids::MessageIndex;
use crate::message_tags::{GlobalTagEntry, GlobalTagOperation};
use crate::postbox::{Changes, Tables};
use crate::rendered_message::Message;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct GlobalTagKey {
    pub tag: u32,
    pub position: MessageIndex,
    pub count: usize,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum GlobalTagRow {
    Message(Box<Message>),
    Hole(MessageIndex),
}

impl GlobalTagRow {
    pub fn index(&self) -> MessageIndex {
        match self {
            Self::Message(message) => message.stored.index,
            Self::Hole(index) => *index,
        }
    }

    fn has_version_of(&self, other: &Self) -> bool {
        match (self, other) {
            (Self::Message(message), Self::Message(other)) => {
                (message.stored.index, message.stored.stable_version)
                    == (other.stored.index, other.stored.stable_version)
            }
            _ => self == other,
        }
    }
}

pub struct GlobalTagView {
    key: GlobalTagKey,
    rows: Vec<GlobalTagRow>,
    earlier: Option<MessageIndex>,
    later: Option<MessageIndex>,
}

impl Tables {
    fn global_tag_row(&self, entry: GlobalTagEntry) -> Option<GlobalTagRow> {
        Some(match entry {
            GlobalTagEntry::Hole(index) => GlobalTagRow::Hole(index),
            GlobalTagEntry::Message(index) => GlobalTagRow::Message(Box::new(self.render(self.history.get(index)?))),
        })
    }
}

impl GlobalTagView {
    pub fn new(tables: &Tables, key: GlobalTagKey) -> Self {
        tables.history.global_tags.prepare(key.tag);
        let around = tables.history.global_tags.around(key.tag, key.position, key.count);
        Self {
            key,
            rows: around.entries.into_iter().filter_map(|entry| tables.global_tag_row(entry)).collect(),
            earlier: around.lower.map(GlobalTagEntry::index),
            later: around.upper.map(GlobalTagEntry::index),
        }
    }

    pub fn rows(&self) -> &[GlobalTagRow] {
        &self.rows
    }

    pub fn earlier(&self) -> Option<MessageIndex> {
        self.earlier
    }

    pub fn later(&self) -> Option<MessageIndex> {
        self.later
    }

    fn drop_first(&mut self) {
        if self.rows.len() > self.key.count {
            self.earlier = Some(self.rows.remove(0).index());
        }
    }

    fn add(&mut self, row: GlobalTagRow) -> bool {
        let index = row.index();
        let (Some(first), Some(last)) = (self.rows.first(), self.rows.last()) else {
            self.rows.push(row);
            return true;
        };
        if index < first.index() {
            if self.earlier.is_some_and(|earlier| earlier >= index) {
                return false;
            }
            if self.rows.len() < self.key.count {
                self.rows.insert(0, row);
            } else {
                self.earlier = Some(index);
            }
            return true;
        }
        if index > last.index() {
            if self.later.is_some_and(|later| index > later) {
                return false;
            }
            self.rows.push(row);
            self.drop_first();
            return true;
        }
        if row.has_version_of(first) || row.has_version_of(last) {
            return false;
        }
        let position = self.rows.partition_point(|other| other.index() < index);
        self.rows.insert(position, row);
        self.drop_first();
        true
    }

    fn remove(&mut self, indices: &BTreeSet<MessageIndex>) -> bool {
        let count = self.rows.len();
        self.rows.retain(|row| !indices.contains(&row.index()));
        self.rows.len() != count
    }

    fn move_row(&mut self, index: MessageIndex, timestamp: i32) -> Option<bool> {
        let position = self.rows.iter().position(|row| row.index() == index)?;
        let mut row = self.rows.remove(position);
        match &mut row {
            GlobalTagRow::Hole(index) => index.timestamp = timestamp,
            GlobalTagRow::Message(message) => message.stored.index.timestamp = timestamp,
        }
        Some(self.add(row))
    }

    fn reload_window(&mut self, tables: &Tables) {
        let GlobalTagKey { tag, count, .. } = self.key;
        let table = &tables.history.global_tags;
        let anchor = self.rows.last().map(GlobalTagRow::index).or(self.later);
        let mut entries: Vec<GlobalTagRow> = Vec::new();
        let later = self.later.map(|later| table.later(tag, Some(later.predecessor()), count));
        let earlier = self.earlier.map(|earlier| table.earlier(tag, Some(earlier.successor()), count));
        for entry in later.into_iter().chain(earlier).flatten() {
            entries.extend(tables.global_tag_row(entry));
        }
        entries.append(&mut self.rows);
        entries.sort_by_key(GlobalTagRow::index);
        entries.dedup_by_key(|row| row.index().id);
        let end = anchor.map_or(entries.len(), |anchor| match entries.partition_point(|row| row.index() <= anchor) {
            0 => entries.len(),
            end => end,
        });
        self.later = entries.get(end).map(GlobalTagRow::index);
        entries.truncate(end);
        let start = end.saturating_sub(count);
        self.earlier = start.checked_sub(1).map(|before| entries[before].index());
        self.rows = entries.split_off(start);
    }

    pub fn replay(&mut self, tables: &Tables, changes: &Changes) -> bool {
        let was_single_hole = matches!(self.rows[..], [GlobalTagRow::Hole(_)]);
        let (mut is_updated, mut has_removed_rows) = (false, false);
        let (mut is_earlier_lost, mut is_later_lost) = (false, false);
        let tag = self.key.tag;
        for operation in &changes.messages.global_tags {
            match operation {
                GlobalTagOperation::InsertMessage(tags, message) if tag & tags != 0 => {
                    is_updated |= self.add(GlobalTagRow::Message(Box::new(tables.render(message.as_ref().clone()))));
                }
                GlobalTagOperation::InsertHole(tags, index) if tag & tags != 0 => {
                    is_updated |= self.add(GlobalTagRow::Hole(*index));
                }
                GlobalTagOperation::Remove(entries) => {
                    let entries = entries.iter().filter(|(tags, _)| tag & tags != 0);
                    let indices: BTreeSet<_> = entries.map(|(_, index)| *index).collect();
                    let is_lost = |index: Option<MessageIndex>| index.is_some_and(|index| indices.contains(&index));
                    is_earlier_lost |= is_lost(self.earlier);
                    is_later_lost |= is_lost(self.later);
                    has_removed_rows |= self.remove(&indices);
                }
                GlobalTagOperation::UpdateTimestamp(tags, index, timestamp) if tag & tags != 0 => {
                    if let Some(is_added) = self.move_row(*index, *timestamp) {
                        has_removed_rows = true;
                        is_updated |= is_added;
                    }
                }
                _ => {}
            }
        }
        is_updated |= has_removed_rows | is_earlier_lost | is_later_lost;
        if !is_updated {
            return false;
        }
        if was_single_hole {
            *self = Self::new(tables, self.key);
        }
        if has_removed_rows {
            self.reload_window(tables);
        } else {
            let table = &tables.history.global_tags;
            let next = |entries: Vec<GlobalTagEntry>| entries.first().map(|entry| entry.index());
            if is_earlier_lost {
                self.earlier = next(table.earlier(tag, self.rows.first().map(GlobalTagRow::index), 1));
            }
            if is_later_lost {
                self.later = next(table.later(tag, self.rows.last().map(GlobalTagRow::index), 1));
            }
        }
        true
    }
}
