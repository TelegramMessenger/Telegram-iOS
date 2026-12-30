use std::collections::BTreeMap;

use crate::history::UpdatedMedia;
use crate::host::Object;
use crate::ids::{MediaId, MessageId, PeerId};
use crate::message::StoredMessage;
use crate::postbox::Tables;
use crate::stories::StoryId;

const GROUP_LIMIT: usize = 16;
const FORWARDED_GROUP_LIMIT: usize = 200;
const FAILED_GROUP_LIMIT: usize = 100;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Message {
    pub stored: StoredMessage,
    pub media: Vec<Object>,
    pub author: Option<Object>,
    pub forward_author: Option<Object>,
    pub forward_source: Option<Object>,
    pub peers: BTreeMap<PeerId, Object>,
    pub thread_info: Option<Vec<u8>>,
    pub associated_ids: Vec<MessageId>,
    pub associated_messages: BTreeMap<MessageId, Message>,
    pub associated_media: BTreeMap<MediaId, Object>,
    pub associated_stories: BTreeMap<StoryId, Vec<u8>>,
}

impl Message {
    pub fn id(&self) -> MessageId {
        self.stored.index.id
    }

    pub(crate) fn has_updated_peers(&self, updated: &BTreeMap<PeerId, Object>) -> bool {
        let author = self.stored.author.filter(|_| self.author.is_some());
        self.peers.keys().chain(&author).any(|id| updated.contains_key(id))
            || self.associated_messages.values().any(|message| message.has_updated_peers(updated))
    }

    pub(crate) fn replace_peers(&mut self, updated: &BTreeMap<PeerId, Object>) {
        let author = self.author.as_mut().zip(self.stored.author.as_ref());
        for (peer, id) in self.peers.iter_mut().map(|(id, peer)| (peer, id)).chain(author) {
            if let Some(value) = updated.get(id) {
                peer.clone_from(value);
            }
        }
        self.associated_messages.values_mut().for_each(|message| message.replace_peers(updated));
    }
}

impl Tables {
    pub fn is_contact_author(&self, message: &Message) -> bool {
        message.author.is_some() && message.stored.author.is_some_and(|author| self.peers.is_contact(author))
    }

    fn message_peers(&self, message: &StoredMessage, media: &[Object]) -> BTreeMap<PeerId, Object> {
        let host = &self.history.host;
        let mut ids = vec![message.index.id.peer];
        ids.extend(self.peers.peer(message.index.id.peer).and_then(|peer| peer.associated));
        ids.extend(message.thread.map(PeerId::from_i64));
        ids.extend(media.iter().flat_map(|media| host.media(media).peers));
        ids.extend(message.attributes.iter().flat_map(|attribute| host.attribute(attribute).peers));
        ids.into_iter().filter_map(|id| Some((id, self.peers.peers.get(id)?))).collect()
    }

    pub(crate) fn thread_info_of(&self, message: &StoredMessage) -> Option<Vec<u8>> {
        self.threads.info(message.index.id.peer, message.thread?).map(|info| info.data)
    }

    pub(crate) fn reload_message_peers(&self, message: &mut Message) {
        message.peers = self.message_peers(&message.stored, &message.media);
        if let Some(author) = message.stored.author {
            message.peers.extend(self.peers.peers.get(author).map(|peer| (author, peer)));
        }
    }

    pub(crate) fn refers_to_stories(&self, message: &Message, stories: &[StoryId]) -> bool {
        let host = &self.history.host;
        let has_story = |ids: Vec<StoryId>| ids.iter().any(|id| stories.contains(id));
        message.media.iter().any(|media| has_story(host.media(media).stories))
            || message.stored.attributes.iter().any(|attribute| has_story(host.attribute(attribute).stories))
    }

    fn stories_of(&self, message: &StoredMessage, media: &[Object]) -> BTreeMap<StoryId, Vec<u8>> {
        let host = &self.history.host;
        let from_media = media.iter().flat_map(|media| host.media(media).stories);
        let attributes = message.attributes.iter();
        let ids = from_media.chain(attributes.flat_map(|attribute| host.attribute(attribute).stories));
        ids.filter_map(|id| Some((id, self.stories.story(id)?))).collect()
    }

    pub(crate) fn reload_message_stories(&self, message: &mut Message) {
        message.associated_stories = self.stories_of(&message.stored, &message.media);
    }

    pub(crate) fn associated_messages(&self, ids: &[MessageId]) -> BTreeMap<MessageId, Message> {
        let found = ids.iter().filter_map(|id| Some((*id, self.history.message(*id)?)));
        found.map(|(id, message)| (id, self.render_alone(message))).collect()
    }

    fn render_alone(&self, stored: StoredMessage) -> Message {
        let history = &self.history;
        let host = &history.host;
        let media = history.message_media(&stored);
        let peer = |id: Option<PeerId>| self.peers.peers.get(id?);
        let attributes: Vec<_> = stored.attributes.iter().map(|attribute| host.attribute(attribute)).collect();
        let media_ids = attributes.iter().flat_map(|attribute| attribute.media.iter().copied());
        let media_ids = media_ids.chain(media.iter().flat_map(|media| host.media(media).media));
        Message {
            author: peer(stored.author),
            forward_author: peer(stored.forward.as_ref().and_then(|forward| forward.author)),
            forward_source: peer(stored.forward.as_ref().and_then(|forward| forward.source)),
            peers: self.message_peers(&stored, &media),
            thread_info: self.thread_info_of(&stored),
            associated_ids: attributes.iter().flat_map(|attribute| attribute.messages.iter().copied()).collect(),
            associated_messages: BTreeMap::new(),
            associated_media: media_ids.filter_map(|id| Some((id, history.media(id)?))).collect(),
            associated_stories: self.stories_of(&stored, &media),
            media,
            stored,
        }
    }

    pub fn render(&self, stored: StoredMessage) -> Message {
        let mut message = self.render_alone(stored);
        message.associated_messages = self.associated_messages(&message.associated_ids);
        message
    }

    fn render_all(&self, messages: Vec<StoredMessage>) -> Vec<Message> {
        messages.into_iter().map(|message| self.render(message)).collect()
    }

    pub fn message(&self, id: MessageId) -> Option<Message> {
        self.history.message(id).map(|message| self.render(message))
    }

    pub fn message_group(&self, id: MessageId) -> Option<Vec<Message>> {
        self.history.group(id, GROUP_LIMIT).map(|group| self.render_all(group))
    }

    pub fn forwarded_group(&self, id: MessageId) -> Option<Vec<Message>> {
        self.history.forwarded_group(id, FORWARDED_GROUP_LIMIT).map(|group| self.render_all(group))
    }

    pub fn failed_group(&self, id: MessageId) -> Option<Vec<Message>> {
        self.history.failed_group(id, FAILED_GROUP_LIMIT).map(|group| self.render_all(group))
    }

    pub(crate) fn update_message_media(&self, message: &mut Message, updated: &UpdatedMedia) -> Option<bool> {
        let host = &self.history.host;
        let mut is_found = false;
        let mut has_other_peers = false;
        let mut media = Vec::with_capacity(message.media.len());
        for item in &message.media {
            let info = host.media(item);
            match info.id.and_then(|id| updated.get(&id)) {
                Some(value) => {
                    is_found = true;
                    if let Some(value) = value {
                        has_other_peers |= host.media(value).peers != info.peers;
                        media.push(value.clone());
                    }
                }
                None => media.push(item.clone()),
            }
        }
        if !is_found {
            return None;
        }
        message.media = media;
        Some(has_other_peers)
    }

    pub(crate) fn has_updated_media(&self, message: &Message, updated: &UpdatedMedia) -> bool {
        let is_updated = |media: &Object| self.history.host.media(media).id.is_some_and(|id| updated.contains_key(&id));
        !updated.is_empty() && message.media.iter().any(is_updated)
    }
}
