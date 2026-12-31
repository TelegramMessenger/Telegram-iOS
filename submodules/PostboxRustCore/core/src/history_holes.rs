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

pub(crate) struct HoleMember {
    pub id: MessageId,
    pub thread: Option<i64>,
    pub tags: u32,
    pub custom_tags: Vec<Vec<u8>>,
}

impl From<&StoredMessage> for HoleMember {
    fn from(message: &StoredMessage) -> Self {
        let StoredMessage { index, thread, tags, custom_tags, .. } = message;
        Self { id: index.id, thread: *thread, tags: *tags, custom_tags: custom_tags.clone() }
    }
}

#[derive(PartialEq, Eq)]
pub(crate) struct HoleTarget {
    place: HolePlace,
    needs_rows: bool,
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

    pub(crate) fn remove_hole_everywhere(
        &self,
        peer: PeerId,
        namespace: i32,
        range: &IdRange,
        changes: &mut HoleChanges,
    ) {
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

    pub(crate) fn custom_threads(&self, peer: PeerId, namespace: i32, thread: Option<i64>) -> Vec<Option<i64>> {
        if !self.seed.has_thread_holes(peer, None, namespace) {
            return Vec::new();
        }
        let own =
            Some(thread).filter(|thread| thread.is_some() && self.seed.has_thread_holes(peer, *thread, namespace));
        std::iter::once(None).chain(own).collect()
    }

    pub(crate) fn has_hole_tag(&self, member: &HoleMember) -> bool {
        self.seed.hole_tags(member.id.peer, member.id.namespace).any(|tag| member.tags & tag == tag)
    }

    pub(crate) fn hole_targets(&self, member: &HoleMember) -> Vec<HoleTarget> {
        let MessageId { peer, namespace, .. } = member.id;
        let tags = self.seed.hole_tags(peer, namespace).filter(|tag| member.tags & tag == *tag);
        let tags: Vec<_> = tags.collect();
        let mut targets = Vec::new();
        let mut push = |place: HolePlace, needs_rows| targets.push(HoleTarget { place, needs_rows });
        let thread = member.thread.filter(|thread| self.seed.has_thread_holes(peer, Some(*thread), namespace));
        for thread in std::iter::once(None).chain(thread.map(Some)) {
            let place = HolePlace::everywhere(peer, namespace, thread);
            tags.iter().for_each(|tag| push(place.with_space(HoleSpace::Tag(*tag)), thread.is_some()));
            push(place, false);
        }
        for custom_tag in &member.custom_tags {
            for thread in self.custom_threads(peer, namespace, member.thread) {
                let place = |tag| HolePlace::new(peer, namespace, thread, HoleSpace::Custom(custom_tag.clone(), tag));
                push(place(None), false);
                tags.iter().for_each(|tag| push(place(Some(*tag)), true));
            }
        }
        targets
    }

    pub(crate) fn add_to_target(&self, target: &HoleTarget, range: &IdRange, changes: &mut HoleChanges) {
        if target.needs_rows {
            self.holes.add_if_prepared(&target.place, range, changes);
        } else {
            self.holes.add_alone(&target.place, range, changes);
        }
    }

    pub(crate) fn add_hole_below(
        &self,
        member: &HoleMember,
        range: &IdRange,
        except: Option<&HolePlace>,
        changes: &mut HoleChanges,
    ) {
        let targets = self.hole_targets(member);
        for target in targets.iter().filter(|target| Some(&target.place) != except) {
            self.add_to_target(target, range, changes);
        }
    }

    pub(crate) fn rows_of(&self, part: &HistoryPart) -> Vec<MessageIndex> {
        let mut indices = self.all(part.peer);
        indices.retain(|index| part.has(*index));
        if part.thread.is_some() {
            indices.retain(|index| self.get(*index).is_some_and(|message| message.thread == part.thread));
        }
        indices
    }

    pub(crate) fn clear_rows(
        &self,
        part: &HistoryPart,
        indices: &[MessageIndex],
        each_media: &mut dyn FnMut(&Object),
        changes: &mut MessageChanges,
    ) {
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
