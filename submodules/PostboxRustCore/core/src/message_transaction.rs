use std::collections::{BTreeMap, BTreeSet};

use crate::counters::CounterKey;
use crate::history_holes::HistoryPart;
use crate::holes::{HolePlace, HoleSpace, ALL_IDS};
use crate::host::Object;
use crate::id_ranges::IdRanges;
use crate::ids::{IdRange, MediaId, MessageId, MessageIndex, PeerId};
use crate::message::{flags, single_tags, StoreMessage, StoredMessage};
use crate::message_tags::{GlobalTagEntry, GlobalTagOperation};
use crate::postbox::Transaction;
use crate::read_states::{PeerReadStates, ReadSync};
use crate::recent_messages::uptime;
use crate::tag_summaries::{InvalidatedSummary, TagSummary, TagSummaryKey};

const UNSENT_LIFETIME: i64 = 60 * 10;

impl Transaction<'_> {
    pub fn add_messages(&mut self, messages: Vec<StoreMessage>) -> BTreeMap<i64, MessageId> {
        self.tables.history.add(messages, &mut self.changes.messages)
    }

    pub fn add_newest_messages(&mut self, messages: Vec<StoreMessage>) -> BTreeMap<i64, MessageId> {
        let mut earliest: BTreeMap<(PeerId, i32), i32> = BTreeMap::new();
        for message in &messages {
            if let Some(id) = message.id {
                let entry = earliest.entry((message.peer, message.namespace)).or_insert(id);
                *entry = id.min(*entry);
            }
        }
        let ids = self.add_messages(messages);
        for ((peer, namespace), id) in earliest {
            self.close_history_range(&HolePlace::everywhere(peer, namespace, None), &(id..=*ALL_IDS.end()));
        }
        ids
    }

    pub fn message(&self, id: MessageId) -> Option<StoredMessage> {
        self.tables.history.message(id)
    }

    pub fn message_exists(&self, id: MessageId) -> bool {
        self.tables.history.index.exists(id)
    }

    pub fn message_ids_in_range(
        &self,
        peer: PeerId,
        namespace: i32,
        range: &IdRange,
        limit: i64,
        from_upper: bool,
    ) -> Vec<i32> {
        let indices = self.tables.history.index.in_range(peer, namespace, range, from_upper, limit);
        indices.into_iter().map(|index| index.id.id).collect()
    }

    pub fn top_message_id(&self, peer: PeerId, namespace: i32) -> Option<i32> {
        self.tables.history.index.top(peer, namespace).map(|index| index.id.id)
    }

    pub fn update_message(&mut self, id: MessageId, update: impl FnOnce(&StoredMessage) -> Option<StoreMessage>) {
        let Some(message) = self.message(id) else { return };
        if let Some(message) = update(&message) {
            self.tables.history.replace(id, message, &mut self.changes.messages);
        }
    }

    pub fn update_message_timestamp(&mut self, id: MessageId, timestamp: i32) {
        self.tables.history.set_timestamp(id, timestamp, &mut self.changes.messages);
    }

    pub fn move_unsent_messages(&mut self, after: MessageId, except: &BTreeSet<MessageId>, timestamp: i32) {
        self.tables.history.move_unsent(after, except, timestamp, &mut self.changes.messages);
    }

    pub(crate) fn fail_unsent_messages(&mut self, now: i32) {
        let history = &self.tables.history;
        for id in history.unsent.all() {
            self.update_message(id, |message| {
                let mut message = history.copy(message);
                let is_failed = message.data.flags & flags::FAILED != 0;
                let is_recent = i64::from(message.timestamp) + UNSENT_LIFETIME > i64::from(now);
                if is_failed
                    || is_recent
                    || message.media.iter().any(|media| history.host.media(media).keeps_message_sending)
                {
                    return None;
                }
                message.data.flags &= !(flags::UNSENT | flags::SENDING);
                message.data.flags |= flags::FAILED;
                Some(message)
            });
        }
    }

    pub fn clear_time_attribute(&mut self, id: MessageId, tag: u16) {
        self.tables.history.time_attributes.remove(tag, id, &mut self.changes.messages.time_attributes);
    }

    pub fn set_grouping_key(&mut self, ids: &[MessageId], key: i64) {
        self.tables.history.set_grouping_key(ids, key, &mut self.changes.messages);
    }

    pub fn delete_messages(&mut self, ids: &[MessageId], mut each_media: impl FnMut(&Object)) {
        self.tables.history.delete(ids, &mut each_media, &mut self.changes.messages);
    }

    pub fn delete_messages_with_global_ids(&mut self, ids: &[i32], each_media: impl FnMut(&Object)) {
        self.tables.history.deleted.borrow_mut().add_global_ids(ids, uptime());
        self.delete_messages(&self.global_message_ids(ids), each_media);
    }

    pub fn delete_message_range(
        &mut self,
        peer: PeerId,
        namespace: i32,
        range: &IdRange,
        mut each_media: impl FnMut(&Object),
    ) {
        self.tables.history.delete_range(peer, namespace, range, &mut each_media, &mut self.changes.messages);
    }

    pub fn delete_messages_from(&mut self, place: (PeerId, i32), author: PeerId, mut each_media: impl FnMut(&Object)) {
        self.tables.history.delete_from_author(place, author, &mut each_media, &mut self.changes.messages);
    }

    pub fn delete_messages_forwarded_from(
        &mut self,
        place: (PeerId, i32),
        author: PeerId,
        mut each_media: impl FnMut(&Object),
    ) {
        self.tables.history.delete_forwarded_from(place, author, &mut each_media, &mut self.changes.messages);
    }

    pub fn clear_history(&mut self, part: &HistoryPart, mut each_media: impl FnMut(&Object)) {
        self.tables.history.clear(part, &mut each_media, &mut self.changes.messages);
    }

    pub fn set_pending_action(&mut self, id: MessageId, kind: u32, action: Option<Object>) {
        let history = &self.tables.history;
        if history.index.exists(id) {
            history.pending_actions.set(id, kind, action, &mut self.changes.messages.pending_actions);
        }
    }

    pub fn global_message_ids(&self, ids: &[i32]) -> Vec<MessageId> {
        ids.iter().filter_map(|id| self.tables.history.index.global(*id)).collect()
    }

    pub fn was_message_deleted_recently(&self, id: MessageId) -> bool {
        self.tables.history.was_deleted_recently(id)
    }

    pub fn forget_deleted_messages(&mut self, peer: PeerId) {
        self.tables.history.deleted.borrow_mut().forget(peer);
    }

    pub fn record_message_edit(&mut self, message: StoreMessage) {
        self.tables.history.edited.borrow_mut().add(message, uptime());
    }

    pub fn recent_message_edit(&self, id: MessageId, since: f64) -> Option<StoreMessage> {
        self.tables.history.edited.borrow().edit(id, since, uptime()).cloned()
    }

    pub fn record_message_part(&mut self, id: MessageId, part: i32, value: Object) {
        self.tables.history.edited.borrow_mut().add_part(id, part, value, uptime());
    }

    pub fn recent_message_part(&self, id: MessageId, part: i32, since: f64) -> Option<Object> {
        self.tables.history.edited.borrow().part(id, part, since, uptime()).cloned()
    }

    pub fn search_messages(&self, peer: Option<PeerId>, query: &str, tags: Option<u32>) -> Vec<StoredMessage> {
        let history = &self.tables.history;
        history.text_index.search(peer, query, tags).into_iter().filter_map(|id| history.message(id)).collect()
    }

    pub fn unsent_and_failed_messages(&self) -> BTreeSet<MessageId> {
        let history = &self.tables.history;
        history.unsent.all().into_iter().chain(history.failed.all()).collect()
    }

    pub fn update_media(&mut self, id: MediaId, media: Option<&Object>) -> Option<MessageIndex> {
        self.tables.history.update_media(id, media, &mut self.changes.messages)
    }

    pub fn store_media(&mut self, media: &Object) {
        self.tables.history.store_media(media);
    }

    pub fn add_hole(&mut self, place: &HolePlace, range: &IdRange) {
        self.tables.history.holes.add(place, range, &mut self.changes.messages.holes);
    }

    pub fn add_hole_everywhere(&mut self, peer: PeerId, namespace: i32, range: &IdRange) {
        self.tables.history.add_hole_everywhere(peer, namespace, range, &mut self.changes.messages.holes);
    }

    pub fn close_history_range(&mut self, place: &HolePlace, range: &IdRange) {
        self.tables.history.holes.remove(place, range, &mut self.changes.messages.holes);
    }

    pub fn mark_history_start(&mut self, id: MessageId, thread: Option<i64>) {
        self.tables.history.mark_history_start(id, thread, &mut self.changes.messages.holes);
    }

    pub fn holes(&self, place: &HolePlace, range: &IdRange) -> IdRanges {
        let mut holes = self.tables.history.holes.closest(place, range);
        if *range.start() > i32::MIN {
            holes.remove(&(i32::MIN..=*range.start() - 1));
        }
        if *range.end() < i32::MAX {
            holes.remove(&(*range.end() + 1..=i32::MAX));
        }
        holes
    }

    pub fn holes_with(&self, id: MessageId, thread: Option<i64>) -> BTreeMap<HoleSpace, IdRange> {
        let holes = &self.tables.history.holes;
        if thread.is_some() {
            return holes.containing(id.peer, id.namespace, thread, id.id);
        }
        let mut found = holes.containing(id.peer, id.namespace, None, id.id.saturating_sub(1));
        found.retain(|_, range| range.contains(&id.id));
        found
    }

    pub fn replace_global_tag_hole(
        &mut self,
        tags: u32,
        index: MessageIndex,
        updated: Option<MessageIndex>,
        messages: Vec<StoreMessage>,
    ) {
        let table = &self.tables.history.global_tags;
        table.prepare(tags);
        let is_hole = |tag| matches!(table.get(tag, index), Some(GlobalTagEntry::Hole(_)));
        if single_tags(tags).all(is_hole) {
            let operations = &mut self.changes.messages.global_tags;
            for tag in single_tags(tags) {
                table.remove(tag, index);
                operations.push(GlobalTagOperation::Remove(vec![(tag, index)]));
                if let Some(updated) = updated {
                    table.add_hole(tag, updated);
                    operations.push(GlobalTagOperation::InsertHole(tag, updated));
                }
            }
        }
        self.add_messages(messages);
    }

    pub fn delete_messages_with_global_tags(&mut self) {
        self.tables.history.delete_with_global_tags(&mut |_| {}, &mut self.changes.messages);
    }

    pub fn tag_summary(&self, key: &TagSummaryKey) -> Option<TagSummary> {
        self.tables.history.summaries.get(key)
    }

    pub fn replace_tag_summary(&mut self, key: &TagSummaryKey, count: i32, max_id: i32) {
        self.tables.history.summaries.replace(key, count, max_id, &mut self.changes.messages.summaries);
    }

    pub fn invalidate_tag_summary(&mut self, key: &TagSummaryKey) {
        self.tables.history.summaries.invalidate(key, &mut self.changes.messages.summaries);
    }

    pub fn confirm_tag_summary(&mut self, entry: &InvalidatedSummary) {
        self.tables.history.summaries.confirm(entry, &mut self.changes.messages.summaries);
    }

    pub fn confirm_custom_tag_summaries(&mut self, key: &TagSummaryKey) {
        let summaries = &self.tables.history.summaries;
        for entry in summaries.invalidated_with_custom_tags(key) {
            summaries.confirm(&entry, &mut self.changes.messages.summaries);
        }
    }

    pub fn custom_tag_is_reindexed(&self, peer: PeerId, thread: Option<i64>, tag: &[u8]) -> bool {
        let history = &self.tables.history;
        history.metadata.is_custom_tag_reindexed(peer, thread, history.holes.custom_tag_id(tag))
    }

    pub fn index_custom_tag(&mut self, peer: PeerId, thread: Option<i64>, tag: &[u8]) {
        self.tables.history.index_custom_tag(peer, thread, tag, &mut self.changes.messages.summaries);
    }

    pub fn reset_read_states(&mut self, states: &BTreeMap<PeerId, PeerReadStates>) {
        self.tables.history.reset_read_states(states, &mut self.changes.messages);
    }

    pub fn read_incoming(&mut self, id: MessageId) {
        self.tables.history.read_incoming(id, &mut self.changes.messages);
    }

    pub fn read_outgoing(&mut self, id: MessageId) {
        self.tables.history.read_outgoing(id, &mut self.changes.messages);
    }

    pub fn read_outgoing_index(&mut self, index: MessageIndex) -> Vec<MessageId> {
        self.tables.history.read_outgoing_index(index, &mut self.changes.messages)
    }

    pub fn read_interactively(&mut self, index: MessageIndex) -> Vec<MessageId> {
        self.tables.history.read_interactively(index, &mut self.changes.messages)
    }

    pub fn mark_unread(&mut self, peer: PeerId, namespace: i32, is_marked_unread: bool, is_interactive: bool) {
        let changes = &mut self.changes.messages;
        self.tables.history.mark_unread(peer, namespace, is_marked_unread, is_interactive, changes);
    }

    pub fn read_sync(&self, peer: PeerId) -> Option<ReadSync> {
        self.tables.history.read_sync.get(peer, &self.tables.history.read_states)
    }

    pub fn set_read_sync(&mut self, peer: PeerId, sync: Option<ReadSync>) {
        self.tables.history.read_sync.set(peer, sync, &mut self.changes.messages.read_sync);
    }

    pub fn reset_counter(&mut self, key: &CounterKey, last_unknown: i32, count: (i32, bool), answer: &[i32]) {
        self.tables.history.reset_counter(key, last_unknown, count, answer, &mut self.changes.messages.counters);
    }

    pub fn set_unstored_counter_member(&mut self, key: &CounterKey, id: i32, is_member: bool) {
        self.tables.history.set_unstored_member(key, id, is_member, &mut self.changes.messages.counters);
    }

    pub fn fill_counter_hole(&mut self, key: &CounterKey, range: &IdRange, members: &[i32], count: Option<i32>) {
        self.tables.history.counters.fill(key, range, members, count, &mut self.changes.messages.counters);
    }

    pub fn set_counter_confirmed(&mut self, key: &CounterKey, is_confirmed: bool) {
        self.tables.history.counters.set_confirmed(key, is_confirmed, &mut self.changes.messages.counters);
    }

    pub fn unconfirm_counters(&mut self, except: &BTreeSet<CounterKey>) {
        self.tables.history.counters.unconfirm_all(except, &mut self.changes.messages.counters);
    }

    pub fn touch_counter(&mut self, key: &CounterKey) {
        self.tables.history.counters.touch(key, &mut self.changes.messages.counters);
    }

    pub fn note_counter_write_ahead(&mut self, key: CounterKey, position: i32) {
        self.tables.history.counters.note_write_ahead(key, position, &mut self.changes.messages.counters);
    }

    pub fn drop_counter_write_ahead(&mut self, key: &CounterKey) {
        self.tables.history.counters.drop_write_ahead(key, &mut self.changes.messages.counters);
    }
}
