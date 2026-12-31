use std::collections::{BTreeMap, BTreeSet};

use crate::counters::CounterKey;
use crate::holes::{HolePlace, HoleSpace, ALL_IDS};
use crate::postbox::Transaction;
use crate::tag_summaries::{TagSummary, TagSummaryKey};

impl Transaction<'_> {
    pub fn convert_tagged_counters(&mut self) {
        let metadata = &self.tables.metadata;
        if !metadata.message_counters_converted() {
            let tags = self.tables.history.seed.tagged_counters.clone();
            let pending = self.pending_tagged_reads(&tags);
            tags.into_iter().for_each(|(kind, tag)| self.convert_tag(kind, tag, &pending));
            metadata.set_message_counters_converted(true);
        }
    }

    fn pending_tagged_reads(&self, tags: &BTreeMap<i32, u32>) -> BTreeMap<CounterKey, i32> {
        let history = &self.tables.history;
        let mut pending = BTreeMap::new();
        for (action, covered) in &history.seed.counter_pending_reads {
            for id in history.pending_actions.ids(*action) {
                let message = self.message(id).filter(|_| id.namespace == history.seed.counter_namespace);
                let Some(message) = message else { continue };
                let is_counted = |(kind, tag): &(&i32, &u32)| covered & **kind != 0 && message.tags & **tag != 0;
                for (kind, _) in tags.iter().filter(is_counted) {
                    let key = CounterKey::of_chat(id.peer, *kind);
                    let thread = message.thread.map(|thread| CounterKey { thread: Some(thread), ..key });
                    for key in [Some(key), thread].into_iter().flatten() {
                        *pending.entry(key).or_insert(0) += 1;
                    }
                }
            }
        }
        pending
    }

    fn convert_tag(&mut self, kind: i32, tag: u32, pending: &BTreeMap<CounterKey, i32>) {
        let history = &self.tables.history;
        let mut namespaces = history.seed.chat_namespaces.clone();
        let mut chats = BTreeSet::new();
        for (key, summary) in history.summaries.remove_tag(tag) {
            namespaces.insert(key.namespace);
            chats.insert((key.peer, key.namespace));
            self.convert_summary(kind, &key, summary, pending);
        }
        for (peer, namespace) in chats {
            for index in history.lists.tag(peer, namespace, tag).all() {
                self.update_message(index.id, |message| {
                    let mut message = history.copy(message);
                    message.data.tags &= !tag;
                    Some(message)
                });
            }
        }
        let changes = &mut self.changes.messages;
        for (peer, thread, namespace) in history.holes.places_of_tag(tag) {
            let place = HolePlace::new(peer, namespace, thread, HoleSpace::Tag(tag));
            history.holes.remove(&place, &ALL_IDS, &mut changes.holes);
        }
        for entry in namespaces.iter().flat_map(|namespace| history.summaries.all_invalidated(tag, *namespace)) {
            history.summaries.remove_invalidated(&entry.key, &mut changes.summaries);
        }
    }

    fn convert_summary(
        &mut self,
        kind: i32,
        summary_key: &TagSummaryKey,
        summary: TagSummary,
        pending: &BTreeMap<CounterKey, i32>,
    ) {
        let TagSummaryKey { peer, namespace, thread, .. } = *summary_key;
        let history = &self.tables.history;
        let key = CounterKey { peer, thread, kind };
        let object = self.tables.peers.peers.get(peer);
        if namespace != history.seed.counter_namespace
            || history.host.kept_counter_kinds(peer, object.as_deref(), thread) & kind == 0
            || history.counters.stats(&key).is_some()
        {
            return;
        }
        let last_unknown = summary.max_id.max(self.top_message_id(peer, namespace).unwrap_or(0));
        let count = (summary.count - pending.get(&key).unwrap_or(&0)).max(0);
        if last_unknown > 0 || count == 0 {
            self.reset_counter(&key, last_unknown, (count, false), &[]);
        }
    }
}
