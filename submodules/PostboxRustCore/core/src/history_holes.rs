use std::collections::BTreeSet;

use crate::history::HistoryTables;
use crate::holes::{HoleChanges, HolePlace, HoleSpace, ALL_IDS};
use crate::ids::{IdRange, MessageId, PeerId};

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
}
