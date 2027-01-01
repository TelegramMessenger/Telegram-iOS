use std::collections::BTreeMap;

use crate::ids::PeerId;
use crate::postbox::{Changes, Tables};
use crate::tag_summaries::{InvalidatedSummary, InvalidatedSummaryOperation, TagSummaryKey};

pub struct TagSummaryView {
    key: TagSummaryKey,
    count: Option<i32>,
}

impl TagSummaryView {
    pub fn new(tables: &Tables, key: TagSummaryKey) -> Self {
        let count = tables.history.summaries.get(&key).map(|summary| summary.count);
        Self { key, count }
    }

    pub fn count(&self) -> Option<i32> {
        self.count
    }

    pub fn replay(&mut self, changes: &Changes) -> bool {
        let Some(summary) = changes.messages.summaries.updated.get(&self.key) else { return false };
        self.count = Some(summary.count);
        true
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct InvalidTagSummaries {
    pub tag: u32,
    pub namespace: i32,
    pub peer: Option<(PeerId, Option<i64>)>,
}

pub struct InvalidTagSummariesView {
    source: InvalidTagSummaries,
    entries: Vec<InvalidatedSummary>,
}

fn load(tables: &Tables, source: &InvalidTagSummaries) -> Vec<InvalidatedSummary> {
    let summaries = &tables.history.summaries;
    let InvalidTagSummaries { tag, namespace, peer } = *source;
    match peer {
        Some((peer, thread)) => {
            summaries.invalidated_with_custom_tags(&TagSummaryKey { peer, namespace, tag, thread, custom_tag: None })
        }
        None => summaries.all_invalidated(tag, namespace),
    }
}

impl InvalidTagSummariesView {
    pub fn new(tables: &Tables, source: InvalidTagSummaries) -> Self {
        Self { entries: load(tables, &source), source }
    }

    pub fn entries(&self) -> &[InvalidatedSummary] {
        &self.entries
    }

    fn is_affected_by(&self, key: &TagSummaryKey) -> bool {
        match self.source.peer {
            Some(peer) => peer == (key.peer, key.thread),
            None => key.custom_tag.is_none() && (key.tag, key.namespace) == (self.source.tag, self.source.namespace),
        }
    }

    pub fn replay(&mut self, tables: &Tables, changes: &Changes) -> bool {
        let is_affected = changes.messages.summaries.invalidated.iter().any(|operation| match operation {
            InvalidatedSummaryOperation::Add(entry) => self.is_affected_by(&entry.key),
            InvalidatedSummaryOperation::Remove(key) => self.is_affected_by(key),
        });
        if is_affected {
            self.entries = load(tables, &self.source);
        }
        is_affected
    }
}

pub struct CustomTagCountsView {
    key: TagSummaryKey,
    counts: BTreeMap<Vec<u8>, i32>,
}

impl CustomTagCountsView {
    pub fn new(tables: &Tables, peer: PeerId, thread: Option<i64>, namespace: i32) -> Self {
        let key = TagSummaryKey { peer, namespace, tag: 0, thread, custom_tag: None };
        Self { counts: tables.history.summaries.custom_tag_counts(&key), key }
    }

    pub fn counts(&self) -> &BTreeMap<Vec<u8>, i32> {
        &self.counts
    }

    pub fn replay(&mut self, tables: &Tables, changes: &Changes) -> bool {
        let place = |key: &TagSummaryKey| (key.peer, key.namespace, key.thread);
        let mut updated = changes.messages.summaries.updated.keys();
        let is_affected = updated.any(|key| key.custom_tag.is_some() && place(key) == place(&self.key));
        if is_affected {
            self.counts = tables.history.summaries.custom_tag_counts(&self.key);
        }
        is_affected
    }
}
