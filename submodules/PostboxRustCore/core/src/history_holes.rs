use std::collections::BTreeSet;

use crate::counters::CounterChanges;
use crate::history::{HistoryTables, MessageChanges};
use crate::holes::{HoleChanges, HolePlace, HoleSpace, ALL_IDS};
use crate::host::Object;
use crate::ids::{IdRange, MessageId, MessageIndex, PeerId};
use crate::message::StoredMessage;

#[derive(Debug, Clone)]
pub enum MessageNamespaces {
    All,
    Only(BTreeSet<i32>),
    Except(BTreeSet<i32>),
}

impl MessageNamespaces {
    pub fn contains(&self, namespace: i32) -> bool {
        match self {
            Self::All => true,
            Self::Only(namespaces) => namespaces.contains(&namespace),
            Self::Except(namespaces) => !namespaces.contains(&namespace),
        }
    }
}

#[derive(Debug, Clone)]
pub struct HistoryPart {
    pub peer: PeerId,
    pub thread: Option<i64>,
    pub timestamps: Option<(i32, i32)>,
    pub namespaces: MessageNamespaces,
}

impl HistoryPart {
    fn has(&self, index: MessageIndex) -> bool {
        self.namespaces.contains(index.id.namespace)
            && self.timestamps.is_none_or(|(first, last)| (first..=last).contains(&index.timestamp))
    }
}

impl HistoryTables {
    fn hole_threads(&self, peer: PeerId, namespace: i32) -> BTreeSet<i64> {
        let mut threads: BTreeSet<_> = self.lists.thread_ids(peer, namespace).into_iter().collect();
        threads.extend(self.metadata.marked_threads(peer));
        threads.retain(|thread| self.seed.has_thread_holes(peer, Some(*thread), namespace));
        threads
    }

    pub fn add_hole_everywhere(&self, peer: PeerId, namespace: i32, range: &IdRange, changes: &mut HoleChanges) {
        self.holes.add(&HolePlace::everywhere(peer, namespace, None), range, changes);
        for thread in self.hole_threads(peer, namespace) {
            let place = HolePlace::everywhere(peer, namespace, Some(thread));
            let mark = self.metadata.fill_mark(peer, thread, namespace).filter(|mark| *mark < i32::MAX);
            let lower = mark.map_or(*range.start(), |mark| (mark + 1).max(*range.start()));
            if lower <= *range.end() {
                self.holes.add_alone(&place, &(lower..=*range.end()), changes);
            }
            for tag in self.seed.hole_tags(peer, namespace) {
                self.holes.add_if_prepared(&place.with_space(HoleSpace::Tag(tag)), range, changes);
            }
        }
        for with_regular_tag in [false, true] {
            for place in self.holes.custom_places(peer, namespace, with_regular_tag) {
                let is_tag_holed = match place.space {
                    HoleSpace::Custom(_, Some(tag)) => self.seed.hole_tags(peer, namespace).any(|other| other == tag),
                    _ => true,
                };
                if is_tag_holed && self.seed.has_thread_holes(peer, place.thread, namespace) {
                    self.holes.add_if_prepared(&place, range, changes);
                }
            }
        }
    }

    fn remove_hole_everywhere(&self, peer: PeerId, namespace: i32, range: &IdRange, changes: &mut HoleChanges) {
        self.holes.remove(&HolePlace::everywhere(peer, namespace, None), range, changes);
        for thread in self.hole_threads(peer, namespace) {
            self.holes.remove(&HolePlace::everywhere(peer, namespace, Some(thread)), range, changes);
        }
    }

    pub fn mark_history_start(&self, id: MessageId, thread: Option<i64>, changes: &mut HoleChanges) {
        if id.id < 2 {
            return;
        }
        let range = 1..=(id.id - 1).min(*ALL_IDS.end());
        match thread {
            Some(_) => self.holes.remove(&HolePlace::everywhere(id.peer, id.namespace, thread), &range, changes),
            None => self.remove_hole_everywhere(id.peer, id.namespace, &range, changes),
        }
    }

    fn custom_threads(&self, peer: PeerId, namespace: i32, thread: Option<i64>) -> Vec<Option<i64>> {
        if !self.seed.has_thread_holes(peer, None, namespace) {
            return Vec::new();
        }
        let own =
            Some(thread).filter(|thread| thread.is_some() && self.seed.has_thread_holes(peer, *thread, namespace));
        std::iter::once(None).chain(own).collect()
    }

    pub(crate) fn add_hole_below(&self, message: &StoredMessage, range: &IdRange, changes: &mut HoleChanges) {
        let MessageId { peer, namespace, .. } = message.index.id;
        let thread = message.thread;
        let main = HolePlace::everywhere(peer, namespace, None);
        let tags: Vec<_> = self.seed.hole_tags(peer, namespace).filter(|tag| message.tags & tag == *tag).collect();
        self.holes.add_alone(&main, range, changes);
        for tag in &tags {
            self.holes.add(&main.with_space(HoleSpace::Tag(*tag)), range, changes);
        }
        if thread.is_some() && self.seed.has_thread_holes(peer, thread, namespace) {
            let place = HolePlace::everywhere(peer, namespace, thread);
            self.holes.add_alone(&place, range, changes);
            for tag in &tags {
                self.holes.add_if_prepared(&place.with_space(HoleSpace::Tag(*tag)), range, changes);
            }
        }
        for custom_tag in &message.custom_tags {
            for thread in self.custom_threads(peer, namespace, thread) {
                let place = HolePlace::new(peer, namespace, thread, HoleSpace::Custom(custom_tag.clone(), None));
                self.holes.add(&place, range, changes);
                for tag in &tags {
                    let space = HoleSpace::Custom(custom_tag.clone(), Some(*tag));
                    self.holes.add_if_prepared(&place.with_space(space), range, changes);
                }
            }
        }
    }

    fn hole_cleared(&self, part: &HistoryPart, indices: &[MessageIndex], changes: &mut HoleChanges) {
        let peer = part.peer;
        let namespaces = self.seed.holes.get(&peer.namespace).into_iter().flat_map(|holes| holes.keys());
        for namespace in namespaces.copied().filter(|namespace| part.namespaces.contains(*namespace)) {
            let indices = || indices.iter().filter(|index| index.id.namespace == namespace);
            let ids = || indices().map(|index| index.id.id);
            let last = ids().max().unwrap_or(0).min(*ALL_IDS.end());
            if part.thread.is_none() && part.timestamps.is_none() {
                if last >= 1 {
                    self.add_hole_everywhere(peer, namespace, &(1..=last), changes);
                }
                continue;
            }
            let range = ids().min().unwrap_or(i32::MAX).max(1)..=last;
            if !range.is_empty() {
                let messages = indices().filter_map(|index| self.get(*index));
                messages.for_each(|message| self.add_hole_below(&message, &range, changes));
            }
        }
    }

    pub fn clear(&self, part: &HistoryPart, each_media: &mut dyn FnMut(&Object), changes: &mut MessageChanges) {
        self.metadata.remove_fill_marks(part.peer, part.thread);
        let mut indices = self.all(part.peer);
        indices.retain(|index| part.has(*index));
        if part.thread.is_some() {
            indices.retain(|index| self.get(*index).is_some_and(|message| message.thread == part.thread));
        }
        self.hole_cleared(part, &indices, &mut changes.holes);
        let ids: Vec<_> = indices.iter().map(|index| index.id).collect();
        self.delete(&ids, each_media, changes);
        self.clear_counters(part, &mut changes.counters);
    }

    fn clear_counters(&self, part: &HistoryPart, changes: &mut CounterChanges) {
        if !part.namespaces.contains(self.seed.counter_namespace) {
            return;
        }
        for key in self.counters.keys(part.peer) {
            let is_cleared = part.thread.is_none() || key.thread == part.thread;
            if is_cleared && part.timestamps.is_none() {
                self.counters.remove_range(&key, &(i32::MIN..=i32::MAX), changes);
            } else if is_cleared || key.thread.is_none() {
                self.counters.unconfirm_unknown(&key, changes);
            }
        }
    }
}
