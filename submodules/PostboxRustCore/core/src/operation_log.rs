use std::collections::BTreeSet;
use std::rc::Rc;

use crate::buffer::Reader;
use crate::host::Object;
use crate::ids::PeerId;
use crate::key::{Key, KeyBytes};
use crate::value_box::{TableSpec, ValueBox};

const NEXT_LOCAL_INDEX: i8 = 0;
const NEXT_MERGED_INDEX: i8 = 1;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct LogEntry {
    pub peer: PeerId,
    pub tag: u8,
    pub local_index: i32,
    pub merged_index: Option<i32>,
    pub contents: Object,
}

pub enum LogOperation {
    Append(LogEntry),
    Remove { tag: u8, peer: PeerId, merged: BTreeSet<i32> },
    UpdateContents(LogEntry),
}

pub enum MergedIndexUpdate {
    Keep,
    Remove,
    Move,
}

pub struct LogEntryUpdate {
    pub merged_index: MergedIndexUpdate,
    pub contents: Option<Object>,
}

pub struct OperationLogTables {
    value_box: Rc<ValueBox>,
    metadata: TableSpec,
    merged: TableSpec,
    entries: TableSpec,
}

fn entry_key(peer: PeerId, tag: u8, index: i32) -> Key {
    Key::from_i64(peer.to_i64()).with_u8(tag).with_i32(index)
}

fn merged_key(tag: u8, index: i32) -> Key {
    Key::new().with_u8(tag).with_i32(index)
}

fn local_index_key(peer: PeerId, tag: u8) -> Key {
    Key::new().with_i8(NEXT_LOCAL_INDEX).with_i64(peer.to_i64()).with_u8(tag)
}

fn parse(peer: PeerId, tag: u8, local_index: i32, value: &[u8]) -> Option<LogEntry> {
    let mut reader = Reader::new(value);
    let merged_index = if reader.i8()? != 0 { Some(reader.i32()?) } else { None };
    let length = usize::try_from(reader.i32()?).ok()?;
    Some(LogEntry { peer, tag, local_index, merged_index, contents: reader.take(length)?.to_vec() })
}

impl OperationLogTables {
    pub fn new(value_box: Rc<ValueBox>, metadata: i32, merged: i32, entries: i32) -> Self {
        Self {
            value_box,
            metadata: TableSpec::compact(metadata),
            merged: TableSpec::compact(merged),
            entries: TableSpec::binary(entries),
        }
    }

    fn counter(&self, key: &Key) -> Option<i32> {
        let value = self.value_box.get(self.metadata, key)?;
        Reader::new(&value).i32()
    }

    pub fn next_local_index(&self, peer: PeerId, tag: u8) -> i32 {
        self.counter(&local_index_key(peer, tag)).unwrap_or(0)
    }

    pub fn reset(&self, peer: PeerId, tag: u8, next: i32) {
        self.value_box.set(self.metadata, &local_index_key(peer, tag), &next.to_le_bytes());
    }

    fn write(&self, entry: &LogEntry) {
        let mut value = vec![u8::from(entry.merged_index.is_some())];
        if let Some(index) = entry.merged_index {
            value.extend_from_slice(&index.to_le_bytes());
        }
        value.extend_from_slice(&(entry.contents.len() as i32).to_le_bytes());
        value.extend_from_slice(&entry.contents);
        self.value_box.set(self.entries, &entry_key(entry.peer, entry.tag, entry.local_index), &value);
    }

    fn add_merged(&self, peer: PeerId, tag: u8, local_index: i32) -> i32 {
        let counter = Key::new().with_i8(NEXT_MERGED_INDEX);
        let index = self.counter(&counter).unwrap_or(1);
        self.value_box.set(self.metadata, &counter, &(index + 1).to_le_bytes());
        let mut value = peer.to_i64().to_le_bytes().to_vec();
        value.extend_from_slice(&local_index.to_le_bytes());
        self.value_box.set(self.merged, &merged_key(tag, index), &value);
        index
    }

    pub fn add(
        &self,
        peer: PeerId,
        tag: u8,
        local_index: Option<i32>,
        merged: bool,
        contents: Object,
        operations: &mut Vec<LogOperation>,
    ) {
        let local_index = local_index.unwrap_or_else(|| {
            let index = self.next_local_index(peer, tag);
            self.reset(peer, tag, index + 1);
            index
        });
        let merged_index = merged.then(|| self.add_merged(peer, tag, local_index));
        let entry = LogEntry { peer, tag, local_index, merged_index, contents };
        self.write(&entry);
        if merged {
            operations.push(LogOperation::Append(entry));
        }
    }

    pub fn entry(&self, peer: PeerId, tag: u8, local_index: i32) -> Option<LogEntry> {
        parse(peer, tag, local_index, &self.value_box.get(self.entries, &entry_key(peer, tag, local_index))?)
    }

    pub fn entries(&self, peer: PeerId, tag: u8, maximum: i32, mut row: impl FnMut(LogEntry) -> bool) {
        let (start, end) = (entry_key(peer, tag, 0).predecessor(), entry_key(peer, tag, maximum).successor());
        self.value_box.range(self.entries, &start, &end, 0, |key, value| {
            parse(peer, tag, key.i32_at(9), value).is_none_or(&mut row)
        });
    }

    fn remove_merged(&self, peer: PeerId, tag: u8, merged: BTreeSet<i32>, operations: &mut Vec<LogOperation>) {
        if merged.is_empty() {
            return;
        }
        for index in &merged {
            self.value_box.remove(self.merged, &merged_key(tag, *index), false);
        }
        operations.push(LogOperation::Remove { tag, peer, merged });
    }

    fn remove_entries(&self, peer: PeerId, tag: u8, entries: &[LogEntry], operations: &mut Vec<LogOperation>) {
        for entry in entries {
            self.value_box.remove(self.entries, &entry_key(peer, tag, entry.local_index), false);
        }
        let merged = entries.iter().filter_map(|entry| entry.merged_index).collect();
        self.remove_merged(peer, tag, merged, operations);
    }

    pub fn remove(&self, peer: PeerId, tag: u8, local_index: i32, operations: &mut Vec<LogOperation>) -> bool {
        let entry = self.entry(peer, tag, local_index);
        self.remove_entries(peer, tag, entry.as_slice(), operations);
        entry.is_some()
    }

    pub fn remove_up_to(&self, peer: PeerId, tag: u8, maximum: i32, operations: &mut Vec<LogOperation>) {
        let mut entries = Vec::new();
        self.entries(peer, tag, maximum, |entry| {
            entries.push(entry);
            true
        });
        self.remove_entries(peer, tag, &entries, operations);
    }

    pub fn update(
        &self,
        peer: PeerId,
        tag: u8,
        local_index: i32,
        update: impl FnOnce(Option<&LogEntry>) -> LogEntryUpdate,
        operations: &mut Vec<LogOperation>,
    ) {
        let Some(mut entry) = self.entry(peer, tag, local_index) else {
            update(None);
            return;
        };
        let LogEntryUpdate { merged_index, contents } = update(Some(&entry));
        let previous = entry.merged_index;
        let replaced = contents.is_some();
        if let Some(contents) = contents {
            entry.contents = contents;
        }
        match merged_index {
            MergedIndexUpdate::Keep => {
                if replaced && previous.is_some() {
                    operations.push(LogOperation::UpdateContents(entry.clone()));
                }
            }
            MergedIndexUpdate::Remove => {
                entry.merged_index = None;
                self.remove_merged(peer, tag, previous.into_iter().collect(), operations);
            }
            MergedIndexUpdate::Move => {
                self.remove_merged(peer, tag, previous.into_iter().collect(), operations);
                entry.merged_index = Some(self.add_merged(peer, tag, local_index));
                operations.push(LogOperation::Append(entry.clone()));
            }
        }
        if replaced || entry.merged_index != previous {
            self.write(&entry);
        }
    }

    fn merged_entries(&self, tag: u8, peer: Option<PeerId>, from: i32, limit: usize) -> Vec<LogEntry> {
        let mut rows = Vec::new();
        let (start, end) = (merged_key(tag, (from - 1).max(0)), merged_key(tag, i32::MAX));
        let row_limit = if peer.is_some() { 0 } else { limit as i64 };
        self.value_box.range(self.merged, &start, &end, row_limit, |key, value| {
            let mut reader = Reader::new(value);
            let (Some(id), Some(local_index)) = (reader.i64(), reader.i32()) else { return true };
            let id = PeerId::from_i64(id);
            if peer.is_some_and(|peer| peer != id) {
                return true;
            }
            rows.push((id, local_index, key.i32_at(1)));
            peer.is_none() || rows.len() < limit
        });
        rows.into_iter()
            .filter_map(|(peer, local_index, merged_index)| {
                let entry = self.entry(peer, tag, local_index);
                if entry.is_none() {
                    self.value_box.remove(self.merged, &merged_key(tag, merged_index), false);
                }
                entry.filter(|entry| entry.merged_index.is_some())
            })
            .collect()
    }

    fn tail_index(&self, tag: u8) -> Option<i32> {
        let mut result = None;
        self.value_box.range_keys(self.merged, &merged_key(tag, i32::MAX), &merged_key(tag, 0), 1, |key| {
            result = Some(key.i32_at(1));
            false
        });
        result
    }
}

pub struct MergedLogView {
    tag: u8,
    peer: Option<PeerId>,
    limit: usize,
    entries: Vec<LogEntry>,
    tail: Option<i32>,
}

impl MergedLogView {
    pub fn new(tables: &OperationLogTables, tag: u8, peer: Option<PeerId>, limit: usize) -> Self {
        Self { tag, peer, limit, entries: tables.merged_entries(tag, peer, 0, limit), tail: tables.tail_index(tag) }
    }

    pub fn entries(&self) -> &[LogEntry] {
        &self.entries
    }

    pub fn replay(&mut self, tables: &OperationLogTables, operations: &[LogOperation]) -> bool {
        match self.peer {
            Some(peer) => self.replay_filtered(tables, operations, peer),
            None => self.replay_all(tables, operations),
        }
    }

    fn replay_filtered(&mut self, tables: &OperationLogTables, operations: &[LogOperation], peer: PeerId) -> bool {
        let updated = operations.iter().any(|operation| match operation {
            LogOperation::Append(entry) | LogOperation::UpdateContents(entry) => {
                (entry.tag, entry.peer) == (self.tag, peer)
            }
            LogOperation::Remove { tag, peer: other, .. } => (*tag, *other) == (self.tag, peer),
        });
        if updated {
            self.entries = tables.merged_entries(self.tag, Some(peer), 0, self.limit);
        }
        updated
    }

    fn replay_all(&mut self, tables: &OperationLogTables, operations: &[LogOperation]) -> bool {
        let (mut updated, mut lost_tail) = (false, false);
        for operation in operations {
            match operation {
                LogOperation::Append(entry) if entry.tag == self.tag => {
                    if self.tail.is_none() || self.entries.len() < self.limit {
                        self.entries.push(entry.clone());
                        updated = true;
                    }
                    self.tail = entry.merged_index;
                }
                LogOperation::UpdateContents(entry) if entry.tag == self.tag => {
                    let current = self.entries.iter_mut().find(|current| current.local_index == entry.local_index);
                    if let Some(current) = current {
                        *current = entry.clone();
                        updated = true;
                    }
                }
                LogOperation::Remove { tag, merged, .. } if *tag == self.tag => {
                    let removed = |index: Option<i32>| index.is_some_and(|index| merged.contains(&index));
                    self.entries.retain(|entry| !removed(entry.merged_index));
                    if removed(self.tail) {
                        self.tail = None;
                        lost_tail = true;
                    }
                    updated = true;
                }
                _ => {}
            }
        }
        if !updated {
            return false;
        }
        if lost_tail {
            self.tail = tables.tail_index(self.tag);
        }
        let last = self.entries.last().and_then(|entry| entry.merged_index);
        if self.entries.len() < self.limit && self.tail.is_some() && last < self.tail {
            let remaining = self.limit - self.entries.len();
            self.entries.extend(tables.merged_entries(self.tag, None, last.map_or(0, |last| last + 1), remaining));
        }
        true
    }
}
