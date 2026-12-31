use std::collections::BTreeMap;
use std::rc::Rc;

use crate::buffer::Reader;
use crate::host::Object;
use crate::ids::PeerId;
use crate::key::{Key, KeyBytes};
use crate::value_box::{TableSpec, ValueBox};
use crate::view::assign;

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

pub type LogChanges = BTreeMap<(u8, PeerId), bool>;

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
        changes: &mut LogChanges,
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
            changes.entry((tag, peer)).or_default();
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

    fn remove_merged(&self, entry: &LogEntry, changes: &mut LogChanges) {
        if let Some(index) = entry.merged_index {
            self.value_box.remove(self.merged, &merged_key(entry.tag, index), false);
            changes.insert((entry.tag, entry.peer), true);
        }
    }

    fn remove_entries(&self, peer: PeerId, tag: u8, entries: &[LogEntry], changes: &mut LogChanges) {
        for entry in entries {
            self.value_box.remove(self.entries, &entry_key(peer, tag, entry.local_index), false);
            self.remove_merged(entry, changes);
        }
    }

    pub fn remove(&self, peer: PeerId, tag: u8, local_index: i32, changes: &mut LogChanges) -> bool {
        let entry = self.entry(peer, tag, local_index);
        self.remove_entries(peer, tag, entry.as_slice(), changes);
        entry.is_some()
    }

    pub fn remove_up_to(&self, peer: PeerId, tag: u8, maximum: i32, changes: &mut LogChanges) {
        let mut entries = Vec::new();
        self.entries(peer, tag, maximum, |entry| {
            entries.push(entry);
            true
        });
        self.remove_entries(peer, tag, &entries, changes);
    }

    pub fn update(
        &self,
        peer: PeerId,
        tag: u8,
        local_index: i32,
        update: impl FnOnce(Option<&LogEntry>) -> LogEntryUpdate,
        changes: &mut LogChanges,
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
                    changes.entry((tag, peer)).or_default();
                }
            }
            MergedIndexUpdate::Remove => {
                self.remove_merged(&entry, changes);
                entry.merged_index = None;
            }
            MergedIndexUpdate::Move => {
                self.remove_merged(&entry, changes);
                entry.merged_index = Some(self.add_merged(peer, tag, local_index));
                changes.entry((tag, peer)).or_default();
            }
        }
        if replaced || entry.merged_index != previous {
            self.write(&entry);
        }
    }

    fn merged_entries(&self, tag: u8, peer: Option<PeerId>, limit: usize) -> Vec<LogEntry> {
        let mut rows = Vec::new();
        let (start, end) = (merged_key(tag, 0), merged_key(tag, i32::MAX));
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
}

pub struct MergedLogView {
    tag: u8,
    peer: Option<PeerId>,
    limit: usize,
    entries: Vec<LogEntry>,
}

impl MergedLogView {
    pub fn new(tables: &OperationLogTables, tag: u8, peer: Option<PeerId>, limit: usize) -> Self {
        Self { tag, peer, limit, entries: tables.merged_entries(tag, peer, limit) }
    }

    pub fn entries(&self) -> &[LogEntry] {
        &self.entries
    }

    pub fn replay(&mut self, tables: &OperationLogTables, changes: &LogChanges) -> bool {
        let logs = changes
            .iter()
            .filter(|((tag, peer), _)| *tag == self.tag && self.peer.is_none_or(|filter| filter == *peer));
        let Some(has_removals) = logs.map(|(_, has_removals)| *has_removals).max() else { return false };
        assign(&mut self.entries, tables.merged_entries(self.tag, self.peer, self.limit)) | has_removals
    }
}
