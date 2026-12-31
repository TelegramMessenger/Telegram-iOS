use std::cell::RefCell;
use std::cmp::Ordering;
use std::collections::BTreeMap;
use std::rc::Rc;

use crate::buffer::Reader;
use crate::ids::PeerId;
use crate::key::{Key, KeyBytes};
use crate::value_box::{TableSpec, ValueBox};

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct TagSummaryKey {
    pub peer: PeerId,
    pub namespace: i32,
    pub tag: u32,
    pub thread: Option<i64>,
    pub custom_tag: Option<Vec<u8>>,
}

impl TagSummaryKey {
    fn order(&self) -> impl Ord + '_ {
        let Self { peer, namespace, tag, thread, custom_tag } = self;
        (peer, namespace, tag, thread.is_none(), thread, custom_tag.is_none(), custom_tag)
    }
}

impl Ord for TagSummaryKey {
    fn cmp(&self, other: &Self) -> Ordering {
        self.order().cmp(&other.order())
    }
}

impl PartialOrd for TagSummaryKey {
    fn partial_cmp(&self, other: &Self) -> Option<Ordering> {
        Some(self.cmp(other))
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct TagSummary {
    pub version: i32,
    pub count: i32,
    pub max_id: i32,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct InvalidatedSummary {
    pub key: TagSummaryKey,
    pub version: i32,
}

pub enum InvalidatedSummaryOperation {
    Add(InvalidatedSummary),
    Remove(TagSummaryKey),
}

#[derive(Default)]
pub struct TagSummaryChanges {
    pub updated: BTreeMap<TagSummaryKey, TagSummary>,
    pub invalidated: Vec<InvalidatedSummaryOperation>,
}

impl TagSummaryChanges {
    pub fn is_empty(&self) -> bool {
        self.updated.is_empty() && self.invalidated.is_empty()
    }
}

pub struct TagSummaryTables {
    value_box: Rc<ValueBox>,
    summaries: TableSpec,
    invalidated: TableSpec,
    cache: RefCell<BTreeMap<TagSummaryKey, Option<TagSummary>>>,
}

fn with_space(key: Key, thread: Option<i64>, custom_tag: Option<&[u8]>) -> Key {
    match (thread, custom_tag) {
        (thread, Some(tag)) => key.with_i64(thread.unwrap_or(0)).with_bytes(tag),
        (Some(thread), None) => key.with_i64(thread),
        (None, None) => key,
    }
}

fn summary_key(key: &TagSummaryKey) -> Key {
    let start = Key::new().with_u32(key.tag).with_i64(key.peer.to_i64()).with_i32(key.namespace);
    with_space(start, key.thread, key.custom_tag.as_deref())
}

fn invalidated_key(key: &TagSummaryKey) -> Key {
    let start = Key::new().with_u32(key.tag).with_i32(key.namespace).with_i64(key.peer.to_i64());
    with_space(start, key.thread, key.custom_tag.as_deref().filter(|tag| !tag.is_empty()))
}

fn read_space(key: &[u8]) -> (Option<i64>, Option<Vec<u8>>) {
    match key.len() {
        0..24 => (None, None),
        24 => (Some(key.i64_at(16)), None),
        _ => (Some(key.i64_at(16)).filter(|thread| *thread != 0), Some(key[24..].to_vec())),
    }
}

fn read_invalidated(key: &[u8], value: &[u8]) -> InvalidatedSummary {
    let (thread, custom_tag) = read_space(key);
    InvalidatedSummary {
        key: TagSummaryKey {
            peer: PeerId::from_i64(key.i64_at(8)),
            namespace: key.i32_at(4),
            tag: key.u32_at(0),
            thread,
            custom_tag,
        },
        version: Reader::new(value).i32().unwrap_or(0),
    }
}

fn read_summary(value: &[u8]) -> Option<TagSummary> {
    let input = &mut Reader::new(value);
    Some(TagSummary { version: input.i32()?, count: input.i32()?, max_id: input.i32()? })
}

impl TagSummaryTables {
    pub fn new(value_box: Rc<ValueBox>, summaries: i32, invalidated: i32) -> Self {
        Self {
            value_box,
            summaries: TableSpec::compact(summaries),
            invalidated: TableSpec::compact(invalidated),
            cache: RefCell::default(),
        }
    }

    pub fn get(&self, key: &TagSummaryKey) -> Option<TagSummary> {
        if let Some(summary) = self.cache.borrow().get(key) {
            return *summary;
        }
        let summary = self.value_box.get(self.summaries, &summary_key(key)).as_deref().and_then(read_summary);
        self.cache.borrow_mut().insert(key.clone(), summary);
        summary
    }

    fn set(&self, key: &TagSummaryKey, summary: TagSummary, changes: &mut TagSummaryChanges) {
        if self.get(key) == Some(summary) {
            return;
        }
        let value = [summary.version, summary.count, summary.max_id].map(i32::to_le_bytes).concat();
        self.value_box.set(self.summaries, &summary_key(key), &value);
        self.cache.borrow_mut().insert(key.clone(), Some(summary));
        changes.updated.insert(key.clone(), summary);
    }

    pub fn add(&self, key: &TagSummaryKey, id: i32, is_new: bool, changes: &mut TagSummaryChanges) {
        let is_uncertain = match self.get(key) {
            Some(summary) if is_new && id <= summary.max_id => false,
            Some(summary) => {
                self.set(key, TagSummary { count: summary.count.saturating_add(1), ..summary }, changes);
                summary.max_id == 0
            }
            None => {
                self.set(key, TagSummary { version: 0, count: 1, max_id: 0 }, changes);
                true
            }
        };
        if is_uncertain {
            self.invalidate(key, changes);
        }
    }

    pub fn remove(&self, key: &TagSummaryKey, changes: &mut TagSummaryChanges) {
        if let Some(summary) = self.get(key).filter(|summary| summary.count != 0) {
            self.set(key, TagSummary { count: summary.count.saturating_sub(1), ..summary }, changes);
        }
    }

    pub fn replace(&self, key: &TagSummaryKey, count: i32, max_id: i32, changes: &mut TagSummaryChanges) {
        let version = self.get(key).map_or(0, |summary| summary.version + 1);
        self.set(key, TagSummary { version, count, max_id }, changes);
    }

    pub fn custom_tags(&self, key: &TagSummaryKey) -> Vec<Vec<u8>> {
        let start = summary_key(key);
        let mut tags = Vec::new();
        self.value_box.range_keys(self.summaries, &start, &start.successor(), 0, |key| {
            tags.extend(read_space(key).1);
            true
        });
        tags
    }

    pub fn custom_tag_counts(&self, key: &TagSummaryKey) -> BTreeMap<Vec<u8>, i32> {
        let count = |tag: Vec<u8>| {
            let summary = self.get(&TagSummaryKey { custom_tag: Some(tag.clone()), ..key.clone() })?;
            (summary.count > 0).then_some((tag, summary.count))
        };
        self.custom_tags(key).into_iter().filter_map(count).collect()
    }

    pub fn remove_tag(&self, tag: u32) -> Vec<(TagSummaryKey, TagSummary)> {
        let start = Key::new().with_u32(tag);
        let mut removed = Vec::new();
        self.value_box.range(self.summaries, &start, &start.successor(), 0, |key, value| {
            if let (thread, None) = read_space(key) {
                let key = TagSummaryKey {
                    peer: PeerId::from_i64(key.i64_at(4)),
                    namespace: key.i32_at(12),
                    tag,
                    thread,
                    custom_tag: None,
                };
                removed.extend(read_summary(value).map(|summary| (key, summary)));
            }
            true
        });
        self.value_box.remove_range(self.summaries, &start, &start.successor());
        self.cache.borrow_mut().retain(|key, _| key.tag != tag);
        removed
    }

    pub fn invalidated(&self, key: &TagSummaryKey) -> Option<InvalidatedSummary> {
        let value = self.value_box.get(self.invalidated, &invalidated_key(key))?;
        Some(InvalidatedSummary { key: key.clone(), version: Reader::new(&value).i32()? })
    }

    fn invalidated_range(&self, start: &Key, end: &Key) -> Vec<InvalidatedSummary> {
        let mut entries = Vec::new();
        self.value_box.range(self.invalidated, start, end, 0, |key, value| {
            entries.push(read_invalidated(key, value));
            true
        });
        entries
    }

    pub fn all_invalidated(&self, tag: u32, namespace: i32) -> Vec<InvalidatedSummary> {
        let start = Key::new().with_u32(tag).with_i32(namespace);
        self.invalidated_range(&start, &start.successor())
    }

    pub fn invalidated_with_custom_tags(&self, key: &TagSummaryKey) -> Vec<InvalidatedSummary> {
        let start = invalidated_key(key);
        self.invalidated(key).into_iter().chain(self.invalidated_range(&start, &start.successor())).collect()
    }

    pub fn invalidate(&self, key: &TagSummaryKey, changes: &mut TagSummaryChanges) {
        let version = match self.invalidated(key) {
            Some(previous) => {
                changes.invalidated.push(InvalidatedSummaryOperation::Remove(key.clone()));
                previous.version + 1
            }
            None => 0,
        };
        self.value_box.set(self.invalidated, &invalidated_key(key), &version.to_le_bytes());
        changes.invalidated.push(InvalidatedSummaryOperation::Add(InvalidatedSummary { key: key.clone(), version }));
    }

    pub fn confirm(&self, entry: &InvalidatedSummary, changes: &mut TagSummaryChanges) {
        if self.invalidated(&entry.key).is_some_and(|current| current.version == entry.version) {
            self.remove_invalidated(&entry.key, changes);
        }
    }

    pub fn remove_invalidated(&self, key: &TagSummaryKey, changes: &mut TagSummaryChanges) {
        self.value_box.remove(self.invalidated, &invalidated_key(key), false);
        changes.invalidated.push(InvalidatedSummaryOperation::Remove(key.clone()));
    }

    pub fn clear_memory_cache(&self) {
        self.cache.borrow_mut().clear();
    }
}
