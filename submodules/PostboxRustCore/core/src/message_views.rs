use std::collections::{BTreeMap, BTreeSet};

use crate::history::MessageOperation;
use crate::ids::{MessageId, MessageIndex, PeerId};
use crate::message_tags::LocalTagOperation;
use crate::postbox::{Changes, Tables};
use crate::rendered_message::Message;

fn operations(changes: &Changes, peer: PeerId) -> impl Iterator<Item = &MessageOperation> {
    changes.messages.operations.get(&peer).into_iter().flatten()
}

pub struct MessageView {
    id: MessageId,
    stable_id: Option<u32>,
    message: Option<Message>,
}

impl MessageView {
    pub fn new(tables: &Tables, id: MessageId) -> Self {
        let message = tables.message(id);
        Self { id, stable_id: message.as_ref().map(|message| message.stored.stable_id), message }
    }

    pub fn message(&self) -> Option<&Message> {
        self.message.as_ref()
    }

    pub fn replay(&mut self, tables: &Tables, changes: &Changes) -> bool {
        let mut is_updated = false;
        let mut has_new_media = false;
        for operation in operations(changes, self.id.peer) {
            match operation {
                MessageOperation::Remove(removed) => {
                    let shown = self.message.as_ref().map(|message| message.stored.index);
                    if removed.iter().any(|message| Some(message.index) == shown) {
                        self.message = None;
                        (is_updated, has_new_media) = (true, false);
                    }
                }
                MessageOperation::Insert(message) => {
                    if message.index.id == self.id || Some(message.stable_id) == self.stable_id {
                        self.stable_id = Some(message.stable_id);
                        self.message = Some(tables.render(message.as_ref().clone()));
                        (is_updated, has_new_media) = (true, false);
                    }
                }
                MessageOperation::UpdateEmbeddedMedia(index, _) => {
                    has_new_media |= self.message.as_ref().is_some_and(|message| message.id() == index.id);
                }
                _ => {}
            }
        }
        let Some(message) = &self.message else { return is_updated };
        if has_new_media || tables.has_updated_media(message, &changes.messages.media) {
            if let Some(message) = tables.message(message.id()) {
                self.message = Some(message);
                return true;
            }
        }
        is_updated
    }
}

pub struct MessagesView {
    ids: BTreeSet<MessageId>,
    messages: BTreeMap<MessageId, Message>,
}

impl MessagesView {
    pub fn new(tables: &Tables, ids: BTreeSet<MessageId>) -> Self {
        let messages = ids.iter().filter_map(|id| Some((*id, tables.message(*id)?))).collect();
        Self { ids, messages }
    }

    pub fn messages(&self) -> &BTreeMap<MessageId, Message> {
        &self.messages
    }

    pub fn replay(&mut self, tables: &Tables, changes: &Changes) -> bool {
        let mut updated = BTreeSet::new();
        let peers: BTreeSet<_> = self.ids.iter().map(|id| id.peer).collect();
        for operation in peers.into_iter().flat_map(|peer| operations(changes, peer)) {
            match operation {
                MessageOperation::Insert(message) => updated.extend([message.index.id]),
                MessageOperation::Remove(messages) => updated.extend(messages.iter().map(|message| message.index.id)),
                MessageOperation::UpdateEmbeddedMedia(index, _) => updated.extend([index.id]),
                _ => {}
            }
        }
        updated.retain(|id| self.ids.contains(id));
        let messages = self.messages.iter();
        let with_media = messages.filter(|(_, message)| tables.has_updated_media(message, &changes.messages.media));
        updated.extend(with_media.map(|(id, _)| *id));
        for id in &updated {
            match tables.message(*id) {
                Some(message) => self.messages.insert(*id, message),
                None => self.messages.remove(id),
            };
        }
        !updated.is_empty()
    }
}

pub struct DeletedMessagesView {
    peer: PeerId,
    ids: Vec<MessageId>,
}

impl DeletedMessagesView {
    pub fn new(peer: PeerId) -> Self {
        Self { peer, ids: Vec::new() }
    }

    pub fn ids(&self) -> &[MessageId] {
        &self.ids
    }

    pub fn replay(&mut self, tables: &Tables, changes: &Changes) -> bool {
        self.ids.clear();
        for operation in operations(changes, self.peer) {
            if let MessageOperation::Remove(messages) = operation {
                self.ids.extend(messages.iter().map(|message| message.index.id));
            }
        }
        self.ids.retain(|id| !tables.history.index.exists(*id));
        !self.ids.is_empty()
    }
}

pub struct MessageGroupView {
    id: MessageId,
    messages: Vec<Message>,
}

impl MessageGroupView {
    pub fn new(tables: &Tables, id: MessageId) -> Self {
        Self { id, messages: tables.message_group(id).unwrap_or_default() }
    }

    pub fn messages(&self) -> &[Message] {
        &self.messages
    }

    fn is_affected_by(&self, operation: &MessageOperation) -> bool {
        let is_shown = |id: MessageId| self.messages.iter().any(|message| message.id() == id);
        let grouping_key = self.messages.first().and_then(|message| message.stored.grouping_key);
        match operation {
            MessageOperation::Insert(message) => {
                message.index.id == self.id || grouping_key.is_some() && message.grouping_key == grouping_key
            }
            MessageOperation::Remove(messages) => messages.iter().any(|message| is_shown(message.index.id)),
            MessageOperation::UpdateGroups(groups) => {
                let group = self.messages.first().and_then(|message| message.stored.group_stable_id);
                groups.iter().any(|(id, joined)| is_shown(*id) || Some(*joined) == group)
            }
            MessageOperation::UpdateEmbeddedMedia(index, _) | MessageOperation::UpdateTimestamp(index, _) => {
                is_shown(index.id)
            }
            MessageOperation::UpdateReadState(_) => false,
        }
    }

    pub fn replay(&mut self, tables: &Tables, changes: &Changes) -> bool {
        let media = &changes.messages.media;
        let is_affected = operations(changes, self.id.peer).any(|operation| self.is_affected_by(operation))
            || self.messages.iter().any(|message| tables.has_updated_media(message, media));
        if is_affected {
            self.messages = tables.message_group(self.id).unwrap_or_default();
        }
        is_affected
    }
}

pub struct LocalTagView {
    tag: u32,
    messages: BTreeMap<MessageId, Message>,
}

impl LocalTagView {
    pub fn new(tables: &Tables, tag: u32) -> Self {
        let ids = tables.history.local_tags.get(tag).into_iter();
        Self { tag, messages: ids.filter_map(|id| Some((id, tables.message(id)?))).collect() }
    }

    pub fn messages(&self) -> &BTreeMap<MessageId, Message> {
        &self.messages
    }

    pub fn replay(&mut self, tables: &Tables, changes: &Changes) -> bool {
        let mut is_updated = false;
        for operation in &changes.messages.local_tags {
            let is_message_updated = match operation {
                LocalTagOperation::Insert(tag, id) if *tag == self.tag => tables.message(*id).is_some_and(|message| {
                    self.messages.insert(*id, message);
                    true
                }),
                LocalTagOperation::Remove(tag, id) if *tag == self.tag => self.messages.remove(id).is_some(),
                LocalTagOperation::Update(tag, id) if *tag == self.tag => {
                    let shown = self.messages.get_mut(id).zip(tables.message(*id));
                    shown.map(|(shown, message)| *shown = message).is_some()
                }
                _ => false,
            };
            is_updated |= is_message_updated;
        }
        is_updated
    }
}

pub struct TagPresenceView {
    peer: PeerId,
    tag: u32,
    index: Option<MessageIndex>,
}

fn tagged_message(tables: &Tables, peer: PeerId, tag: u32) -> Option<MessageIndex> {
    let namespaces = tables.history.index.namespaces(peer).into_iter();
    namespaces.filter_map(|namespace| tables.history.lists.tag(peer, namespace, tag).latest()).next()
}

impl TagPresenceView {
    pub fn new(tables: &Tables, peer: PeerId, tag: u32) -> Self {
        Self { peer, tag, index: tagged_message(tables, peer, tag) }
    }

    pub fn is_empty(&self) -> bool {
        self.index.is_none()
    }

    pub fn replay(&mut self, tables: &Tables, changes: &Changes) -> bool {
        let (tag, before) = (self.tag, self.index);
        let mut is_removed = false;
        for operation in operations(changes, self.peer) {
            match operation {
                MessageOperation::Insert(message) if self.index.is_none() && message.tags & tag != 0 => {
                    self.index = Some(message.index);
                }
                MessageOperation::Remove(messages)
                    if messages.iter().any(|message| message.tags & tag != 0 && Some(message.index) == self.index) =>
                {
                    self.index = None;
                    is_removed = true;
                }
                _ => {}
            }
        }
        let is_updated = is_removed || self.index != before;
        if is_removed {
            self.index = tagged_message(tables, self.peer, tag).or(self.index);
        }
        is_updated
    }
}
