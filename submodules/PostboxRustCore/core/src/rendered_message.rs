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
    pub associated_ids: Vec<MessageId>,
    pub associated_messages: BTreeMap<MessageId, Message>,
    pub associated_media: BTreeMap<MediaId, Object>,
    pub associated_stories: BTreeMap<StoryId, Vec<u8>>,
}

impl Message {
    pub fn id(&self) -> MessageId {
        self.stored.index.id
    }
}

impl Tables {
    fn render_alone(&self, stored: StoredMessage) -> Message {
        let history = &self.history;
        let peer = |id: Option<PeerId>| self.peers.peers.get(id?);
        let media = history.message_media(&stored);
        let media_info: Vec<_> = media.iter().map(|media| history.host.media(media)).collect();
        let attributes: Vec<_> = stored.attributes.iter().map(|attribute| history.host.attribute(attribute)).collect();

        let mut peers = vec![stored.index.id.peer];
        peers.extend(self.peers.peer(stored.index.id.peer).and_then(|peer| peer.associated));
        peers.extend(stored.thread.map(PeerId::from_i64));
        peers.extend(media_info.iter().flat_map(|media| &media.peers));
        peers.extend(attributes.iter().flat_map(|attribute| &attribute.peers));

        let mentioned_media = attributes.iter().flat_map(|attribute| &attribute.media);
        let mentioned_media = mentioned_media.chain(media_info.iter().flat_map(|media| &media.media));
        let stories = media_info.iter().flat_map(|media| &media.stories);
        let stories = stories.chain(attributes.iter().flat_map(|attribute| &attribute.stories));

        Message {
            author: peer(stored.author),
            forward_author: peer(stored.forward.as_ref().and_then(|forward| forward.author)),
            forward_source: peer(stored.forward.as_ref().and_then(|forward| forward.source)),
            peers: peers.into_iter().filter_map(|id| Some((id, peer(Some(id))?))).collect(),
            associated_ids: attributes.iter().flat_map(|attribute| attribute.messages.iter().copied()).collect(),
            associated_messages: BTreeMap::new(),
            associated_media: mentioned_media.filter_map(|id| Some((*id, history.media(*id)?))).collect(),
            associated_stories: stories.filter_map(|id| Some((*id, self.stories.story(*id)?))).collect(),
            media,
            stored,
        }
    }

    pub fn render(&self, stored: StoredMessage) -> Message {
        let mut message = self.render_alone(stored);
        let associated = message.associated_ids.iter();
        let associated = associated.filter_map(|id| Some((*id, self.render_alone(self.history.message(*id)?))));
        message.associated_messages = associated.collect();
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

    pub(crate) fn has_updated_media(&self, message: &Message, updated: &UpdatedMedia) -> bool {
        let is_updated = |media: &Object| self.history.host.media(media).id.is_some_and(|id| updated.contains_key(&id));
        !updated.is_empty() && message.media.iter().any(is_updated)
    }
}
