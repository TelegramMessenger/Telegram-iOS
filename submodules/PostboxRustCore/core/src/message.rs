use crate::host::Object;
use crate::ids::{MessageId, MessageIndex, PeerId};

pub(crate) use postbox_codec::message_record;
pub use postbox_codec::message_record::{single_tags, StoredForward, StoredMessage};

pub mod flags {
    pub const UNSENT: u32 = 1;
    pub const FAILED: u32 = 2;
    pub const INCOMING: u32 = 4;
    pub const TOP_INDEXABLE: u32 = 16;
    pub const SENDING: u32 = 32;
    pub const GROUPED_INTO_FEED: u32 = 64;
    pub const WAS_SCHEDULED: u32 = 128;
    pub const COUNTED_AS_INCOMING: u32 = 256;
    pub const COPY_PROTECTED: u32 = 512;
    pub const FORUM_TOPIC: u32 = 1024;
    pub const REACTIONS_POSSIBLE: u32 = 2048;
    pub const INCOMING_MASK: u32 = INCOMING | COUNTED_AS_INCOMING;

    pub fn is_incoming(flags: u32) -> bool {
        flags & INCOMING_MASK != 0
    }

    pub fn is_unsent(flags: u32) -> bool {
        flags & UNSENT != 0 && flags & FAILED == 0
    }

    pub fn is_failed(flags: u32) -> bool {
        flags & FAILED != 0
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct MessageData {
    pub unique_id: Option<i64>,
    pub grouping_key: Option<i64>,
    pub thread: Option<i64>,
    pub flags: u32,
    pub tags: u32,
    pub global_tags: u32,
    pub local_tags: u32,
    pub forward: Option<StoredForward>,
    pub author: Option<PeerId>,
    pub text: String,
    pub attributes: Vec<Object>,
}

impl MessageData {
    pub fn into_record(self) -> StoredMessage {
        StoredMessage {
            unique_id: self.unique_id,
            grouping_key: self.grouping_key,
            thread: self.thread,
            flags: self.flags,
            tags: self.tags,
            global_tags: self.global_tags,
            local_tags: self.local_tags,
            forward: self.forward,
            author: self.author,
            text: self.text,
            attributes: self.attributes,
            ..StoredMessage::default()
        }
    }
}

impl From<StoredMessage> for MessageData {
    fn from(message: StoredMessage) -> Self {
        Self {
            unique_id: message.unique_id,
            grouping_key: message.grouping_key,
            thread: message.thread,
            flags: message.flags,
            tags: message.tags,
            global_tags: message.global_tags,
            local_tags: message.local_tags,
            forward: message.forward,
            author: message.author,
            text: message.text,
            attributes: message.attributes,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct StoreMessage {
    pub peer: PeerId,
    pub namespace: i32,
    pub id: Option<i32>,
    pub timestamp: i32,
    pub stable_id: Option<u32>,
    pub data: MessageData,
    pub media: Vec<Object>,
}

impl StoreMessage {
    pub fn new(id: MessageId, timestamp: i32) -> Self {
        Self {
            peer: id.peer,
            namespace: id.namespace,
            id: Some(id.id),
            timestamp,
            stable_id: None,
            data: MessageData::default(),
            media: Vec::new(),
        }
    }

    pub fn index(&self) -> Option<MessageIndex> {
        self.id.map(|id| MessageIndex {
            id: MessageId { peer: self.peer, namespace: self.namespace, id },
            timestamp: self.timestamp,
        })
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct NewMessage {
    pub index: MessageIndex,
    pub stable_id: Option<u32>,
    pub data: MessageData,
    pub custom_tags: Vec<Vec<u8>>,
    pub media: Vec<Object>,
}
