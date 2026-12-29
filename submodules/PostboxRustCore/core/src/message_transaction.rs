use std::collections::{BTreeMap, BTreeSet};

use crate::host::Object;
use crate::ids::{IdRange, MediaId, MessageId, MessageIndex, PeerId};
use crate::message::{StoreMessage, StoredMessage};
use crate::postbox::Transaction;

impl Transaction<'_> {
    pub fn add_messages(&mut self, messages: Vec<StoreMessage>) -> BTreeMap<i64, MessageId> {
        self.tables.history.add(messages, &mut self.changes.messages)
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

    pub fn set_grouping_key(&mut self, ids: &[MessageId], key: i64) {
        self.tables.history.set_grouping_key(ids, key, &mut self.changes.messages);
    }

    pub fn delete_messages(&mut self, ids: &[MessageId], mut each_media: impl FnMut(&Object)) {
        self.tables.history.delete(ids, &mut each_media, &mut self.changes.messages);
    }

    pub fn delete_messages_with_global_ids(&mut self, ids: &[i32], each_media: impl FnMut(&Object)) {
        self.tables.history.deleted.borrow_mut().add_global_ids(ids);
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
}
