use std::cell::RefCell;
use std::collections::{BTreeMap, BTreeSet};
use std::rc::Rc;

use crate::complete_history::CompleteHistoryTable;
use crate::counters::{CounterChanges, CounterTables};
use crate::history_metadata::HistoryMetadata;
use crate::holes::{HoleChanges, HoleTableIds, HoleTables};
use crate::host::{Host, Object};
use crate::ids::{IdRange, MediaId, MessageId, MessageIndex, PeerId};
use crate::key::Key;
use crate::media::{MediaRow, MediaTable};
use crate::message::{flags, message_record, NewMessage, StoreMessage, StoredMessage};
use crate::message_ids::{FailedTable, UniqueIdTable, UnsentOperation, UnsentTable};
use crate::message_index::MessageIndexTable;
use crate::message_lists::{read_index, CustomTagIds, MessageList, MessageListIds, MessageLists, Start};
use crate::message_tags::{GlobalTagOperation, GlobalTagTable, LocalTagOperation, LocalTagTable};
use crate::newest_indexed::NewestIndexedTable;
use crate::pending_actions::{PendingActionChanges, PendingActionTables};
use crate::read_states::{PeerReadStates, ReadStateTable, ReadSyncChanges, ReadSyncTable};
use crate::recent_messages::{uptime, DeletedMessages, EditedMessages};
use crate::seed::Seed;
use crate::tag_summaries::{TagSummaryChanges, TagSummaryTables};
use crate::text_index::TextIndex;
use crate::time_attributes::{TimeAttributeOperation, TimeAttributeTables};
use crate::value_box::{TableSpec, ValueBox};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct RemovedMessage {
    pub index: MessageIndex,
    pub tags: u32,
    pub thread: Option<i64>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum MessageOperation {
    Insert(Box<StoredMessage>),
    Remove(Vec<RemovedMessage>),
    UpdateEmbeddedMedia(MessageIndex, Vec<Object>),
    UpdateTimestamp(MessageIndex, i32),
    UpdateGroups(BTreeMap<MessageId, u32>),
    UpdateReadState(PeerReadStates),
}

impl MessageOperation {
    pub(crate) fn changes_any(&self, messages: &BTreeSet<MessageId>) -> bool {
        match self {
            Self::Insert(message) => messages.contains(&message.index.id),
            Self::Remove(removed) => removed.iter().any(|message| messages.contains(&message.index.id)),
            _ => false,
        }
    }
}

pub type PeerOperations = BTreeMap<PeerId, Vec<MessageOperation>>;
pub type UpdatedMedia = BTreeMap<MediaId, Option<Object>>;

#[derive(Default)]
pub struct MessageChanges {
    pub operations: PeerOperations,
    pub media: UpdatedMedia,
    pub unsent: Vec<UnsentOperation>,
    pub pending_actions: PendingActionChanges,
    pub holes: HoleChanges,
    pub global_tags: Vec<GlobalTagOperation>,
    pub local_tags: Vec<LocalTagOperation>,
    pub summaries: TagSummaryChanges,
    pub read_sync: ReadSyncChanges,
    pub counters: CounterChanges,
    pub time_attributes: Vec<TimeAttributeOperation>,
}

impl MessageChanges {
    pub fn is_empty(&self) -> bool {
        self.operations.is_empty()
            && self.media.is_empty()
            && self.unsent.is_empty()
            && self.pending_actions.is_empty()
            && self.holes.is_empty()
            && self.global_tags.is_empty()
            && self.local_tags.is_empty()
            && self.summaries.is_empty()
            && self.read_sync.is_empty()
            && self.counters.stats.is_empty()
            && self.time_attributes.is_empty()
    }

    pub fn add_operation(&mut self, peer: PeerId, operation: MessageOperation) {
        self.operations.entry(peer).or_default().push(operation);
    }

    pub(crate) fn add_groups(&mut self, peer: PeerId, groups: BTreeMap<MessageId, u32>) {
        if !groups.is_empty() {
            self.add_operation(peer, MessageOperation::UpdateGroups(groups));
        }
    }
}

pub struct HistoryTables {
    pub(crate) value_box: Rc<ValueBox>,
    pub(crate) host: Rc<dyn Host>,
    pub(crate) seed: Rc<Seed>,
    pub(crate) spec: TableSpec,
    pub metadata: Rc<HistoryMetadata>,
    pub index: MessageIndexTable,
    pub holes: HoleTables,
    pub lists: MessageLists,
    pub media: MediaTable,
    pub unique_ids: UniqueIdTable,
    pub unsent: UnsentTable,
    pub failed: FailedTable,
    pub global_tags: GlobalTagTable,
    pub local_tags: LocalTagTable,
    pub summaries: TagSummaryTables,
    pub read_states: ReadStateTable,
    pub read_sync: ReadSyncTable,
    pub counters: CounterTables,
    pub time_attributes: TimeAttributeTables,
    pub text_index: TextIndex,
    pub pending_actions: PendingActionTables,
    pub newest_indexed: NewestIndexedTable,
    pub complete: CompleteHistoryTable,
    pub(crate) deleted: RefCell<DeletedMessages>,
    pub(crate) edited: RefCell<EditedMessages>,
}

pub fn single_group(key: &StoredMessage, other: &StoredMessage) -> bool {
    key.grouping_key.is_some() && key.grouping_key == other.grouping_key
}

fn forwarded_together(first: &StoredMessage, second: &StoredMessage) -> bool {
    first.forward.is_some()
        && second.forward.is_some()
        && first.author == second.author
        && first.index.timestamp == second.index.timestamp
}

fn failed_together(first: &StoredMessage, second: &StoredMessage) -> bool {
    flags::is_failed(first.flags) && flags::is_failed(second.flags) && first.author == second.author
}

impl HistoryTables {
    pub fn new(value_box: &Rc<ValueBox>, host: Rc<dyn Host>, seed: Rc<Seed>) -> Self {
        let store = || value_box.clone();
        let metadata = Rc::new(HistoryMetadata::new(store(), 10));
        let custom_tags = CustomTagIds::new(store(), 81);
        let hole_ids = HoleTableIds { main: 56, threads: 63, custom_tags: 82, custom_tags_with_tags: 84 };
        let list_ids = MessageListIds {
            history: 7,
            tags: 12,
            threads: 62,
            thread_tags: 71,
            custom_tags: 83,
            custom_tags_with_tags: 85,
        };
        Self {
            value_box: store(),
            host,
            seed: seed.clone(),
            spec: TableSpec::binary(list_ids.history),
            index: MessageIndexTable::new(store(), seed.clone(), 4, 3),
            holes: HoleTables::new(store(), metadata.clone(), custom_tags, seed.clone(), hole_ids),
            metadata,
            lists: MessageLists::new(store(), list_ids),
            media: MediaTable::new(store(), 6),
            unique_ids: UniqueIdTable::new(store(), 32),
            unsent: UnsentTable::new(store(), 11),
            failed: FailedTable::new(store(), 49),
            global_tags: GlobalTagTable::new(store(), 39),
            local_tags: LocalTagTable::new(store(), 52),
            summaries: TagSummaryTables::new(store(), 44, 47),
            read_states: ReadStateTable::new(store(), 14, seed.clone()),
            read_sync: ReadSyncTable::new(store(), 15),
            counters: CounterTables::new(store(), 86, 87, 88),
            time_attributes: TimeAttributeTables::new(store(), 33, 34),
            text_index: TextIndex::new(store(), 41),
            pending_actions: PendingActionTables::new(store(), 45, 46),
            newest_indexed: NewestIndexedTable::new(store(), 28),
            complete: CompleteHistoryTable::new(store(), 89),
            deleted: RefCell::default(),
            edited: RefCell::default(),
        }
    }

    pub fn clear_memory_cache(&self) {
        self.metadata.clear_memory_cache();
        self.index.clear_memory_cache();
        self.global_tags.clear_memory_cache();
        self.summaries.clear_memory_cache();
        self.pending_actions.clear_memory_cache();
    }

    pub fn before_commit(&self) {
        self.metadata.before_commit();
        self.failed.before_commit();
        self.read_states.before_commit();
        self.pending_actions.before_commit();
    }

    pub(crate) fn key(&self, index: MessageIndex) -> Key {
        self.lists.history(index.id.peer, index.id.namespace).key(index)
    }

    pub(crate) fn stored(&self, index: MessageIndex) -> Option<StoredMessage> {
        let value = self.value_box.get(self.spec, &self.key(index))?;
        message_record::decode(index, &value)
    }

    pub fn get(&self, index: MessageIndex) -> Option<StoredMessage> {
        self.stored(index).or_else(|| self.stored(self.index.get(index.id)?))
    }

    pub fn message(&self, id: MessageId) -> Option<StoredMessage> {
        self.get(self.index.get(id)?)
    }

    pub fn exists(&self, index: MessageIndex) -> bool {
        self.value_box.exists(self.spec, &self.key(index))
    }

    pub fn media_id(&self, media: &[u8]) -> Option<MediaId> {
        self.host.media(media).id
    }

    pub(crate) fn embedded_media(&self, index: MessageIndex, id: MediaId) -> Option<Object> {
        self.get(index)?.embedded_media.into_iter().find(|media| self.media_id(media) == Some(id))
    }

    pub(crate) fn placed_media(&self, id: MediaId) -> Option<(Option<MessageIndex>, Object)> {
        match self.media.get(id)? {
            MediaRow::Shared { media, .. } => Some((None, media)),
            MediaRow::Embedded(index) => Some((Some(index), self.embedded_media(index, id)?)),
        }
    }

    pub fn media(&self, id: MediaId) -> Option<Object> {
        self.placed_media(id).map(|(_, media)| media)
    }

    pub fn message_media(&self, message: &StoredMessage) -> Vec<Object> {
        let shared = message.referenced_media.iter().filter_map(|id| self.media.shared(*id));
        message.embedded_media.iter().cloned().chain(shared).collect()
    }

    pub fn copy(&self, message: &StoredMessage) -> StoreMessage {
        let mut copy = StoreMessage::new(message.index.id, message.index.timestamp);
        copy.data = message.clone().into();
        copy.media = self.message_media(message);
        copy
    }

    pub(crate) fn new_message(&self, message: StoreMessage) -> NewMessage {
        let StoreMessage { peer, namespace, id, timestamp, stable_id, data, media } = message;
        let id = match id {
            Some(id) => MessageId { peer, namespace, id },
            None => self.metadata.next_message_id(peer, namespace),
        };
        let custom_tags = self.host.custom_tags(&data.attributes);
        NewMessage { index: MessageIndex { id, timestamp }, stable_id, data, custom_tags, media }
    }

    pub fn was_deleted_recently(&self, id: MessageId) -> bool {
        let matches_global_id = self.seed.has_global_ids(id.peer, id.namespace);
        self.deleted.borrow().contains(id, matches_global_id, uptime())
    }

    pub(crate) fn near(&self, index: MessageIndex, is_later: bool) -> Option<StoredMessage> {
        let list = self.lists.history(index.id.peer, index.id.namespace);
        let near = match is_later {
            true => list.later(Start::after(index), 1),
            false => list.earlier(Start::after(index), None, 1),
        };
        self.stored(*near.first()?)
    }

    pub fn top(&self, peer: PeerId) -> Option<MessageIndex> {
        let namespaces = self.index.namespaces(peer);
        let chat_namespaces = namespaces.intersection(&self.seed.chat_namespaces);
        chat_namespaces.filter_map(|namespace| self.lists.history(peer, *namespace).latest()).max()
    }

    pub fn top_by_id(&self, peer: PeerId) -> Option<MessageIndex> {
        let namespaces = self.index.namespaces(peer);
        let chat_namespaces = namespaces.intersection(&self.seed.chat_namespaces);
        chat_namespaces.filter_map(|namespace| self.index.top(peer, *namespace)).max()
    }

    fn run(
        &self,
        index: MessageIndex,
        limit: usize,
        joins: impl Fn(&StoredMessage, &StoredMessage) -> bool,
    ) -> Option<Vec<StoredMessage>> {
        let central = self.stored(index)?;
        if !joins(&central, &central) {
            return Some(vec![central]);
        }
        let side = |is_later, limit: usize| {
            let mut found: Vec<StoredMessage> = Vec::new();
            while found.len() != limit {
                let last = found.last().map_or(index, |message| message.index);
                match self.near(last, is_later).filter(|message| joins(message, &central)) {
                    Some(message) => found.push(message),
                    None => break,
                }
            }
            found
        };
        let limit = if limit == 0 { usize::MAX } else { limit };
        let mut result = side(false, limit);
        result.reverse();
        if result.len() == limit {
            return Some(result);
        }
        let later = side(true, limit - result.len() - 1);
        result.push(central);
        result.extend(later);
        Some(result)
    }

    pub fn group(&self, id: MessageId, limit: usize) -> Option<Vec<StoredMessage>> {
        self.run(self.index.get(id)?, limit, single_group)
    }

    pub fn forwarded_group(&self, id: MessageId, limit: usize) -> Option<Vec<StoredMessage>> {
        let index = self.index.get(id)?;
        self.stored(index)?.forward.as_ref()?;
        self.run(index, limit, forwarded_together)
    }

    pub fn failed_group(&self, id: MessageId, limit: usize) -> Option<Vec<StoredMessage>> {
        let index = self.index.get(id)?;
        self.stored(index).filter(|message| flags::is_failed(message.flags))?;
        self.run(index, limit, failed_together)
    }

    pub fn at_timestamp(&self, peer: PeerId, namespace: i32, timestamp: i32) -> Option<MessageId> {
        let index = |id| MessageIndex { id: MessageId { peer, namespace, id }, timestamp };
        let next = self.lists.history(peer, namespace).later(Start::after(index(0)), 1);
        next.first().filter(|next| **next < index(i32::MAX)).map(|next| next.id)
    }

    pub fn closest_to_timestamp(&self, peer: PeerId, timestamp: i32) -> Option<MessageIndex> {
        let near = |namespace| {
            let list = self.lists.history(peer, namespace);
            let start = Start::after(MessageIndex { id: MessageId { peer, namespace, id: 0 }, timestamp });
            list.earlier(start, None, 1).pop().or_else(|| list.later(start, 1).pop())
        };
        let namespaces = self.index.namespaces(peer);
        namespaces.into_iter().filter_map(near).min_by_key(|index| index.timestamp.abs_diff(timestamp))
    }

    pub fn at_position(&self, peer: PeerId, namespace: i32, position: usize) -> Option<MessageIndex> {
        self.lists.history(peer, namespace).earlier(Start::EDGE, None, 10_000).get(position).copied()
    }

    pub fn failed_ids(&self) -> BTreeSet<MessageId> {
        self.failed.all().into_iter().collect()
    }

    pub fn list(&self, peer: PeerId, namespace: i32, thread: Option<i64>, tag: Option<u32>) -> MessageList {
        match (thread, tag) {
            (None, None) => self.lists.history(peer, namespace),
            (None, Some(tag)) => self.lists.tag(peer, namespace, tag),
            (Some(thread), None) => self.lists.thread(peer, namespace, thread),
            (Some(thread), Some(tag)) => self.lists.thread_tag(peer, namespace, thread, tag),
        }
    }

    pub fn custom_list(
        &self,
        peer: PeerId,
        namespace: i32,
        thread: Option<i64>,
        custom_tag: &[u8],
        tag: Option<u32>,
    ) -> MessageList {
        self.lists.custom_tag(peer, namespace, thread, self.holes.custom_tag_id(custom_tag), tag)
    }

    pub fn all(&self, peer: PeerId) -> Vec<MessageIndex> {
        let start = Key::from_i64(peer.to_i64());
        let mut indices = Vec::new();
        self.value_box.range_keys(self.spec, &start, &start.successor(), 0, |key| {
            indices.push(read_index(peer, key));
            true
        });
        indices
    }

    pub(crate) fn by_author(
        &self,
        peer: PeerId,
        namespace: i32,
        is_match: impl Fn(Option<PeerId>, Option<PeerId>) -> bool,
    ) -> Vec<MessageId> {
        let start = Key::from_i64(peer.to_i64()).with_i32(namespace);
        let mut ids = Vec::new();
        self.value_box.range(self.spec, &start, &start.successor(), 0, |key, value| {
            if message_record::decode_authors(value).is_some_and(|(author, forwarded)| is_match(author, forwarded)) {
                ids.push(read_index(peer, key).id);
            }
            true
        });
        ids
    }

    pub fn list_in_id_range(
        &self,
        list: &MessageList,
        ids: &IdRange,
        from_upper: bool,
        limit: usize,
    ) -> Vec<MessageIndex> {
        let id = |id: i32| MessageId { peer: list.peer(), namespace: list.namespace(), id };
        let (after, before) = (self.index.below(id(*ids.start())), self.index.above(id(*ids.end())));
        list.in_id_range(ids, after, before, from_upper, limit)
    }
}
