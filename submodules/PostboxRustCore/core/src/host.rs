use std::collections::BTreeSet;

use crate::additional_chats::AdditionalChat;
use crate::counters::KINDS;
use crate::ids::{MediaId, MessageId, PeerId};
use crate::key::Key;
use crate::message::StoredMessage;
use crate::preferences::PreferencesTable;
use crate::stories::StoryId;
use crate::threads::ThreadInfo;

pub type Object = Vec<u8>;

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum PeerName {
    Title { title: String, address_names: Vec<String> },
    Person { first: String, last: String, address_names: Vec<String>, phone_number: Option<String> },
}

impl PeerName {
    pub fn is_empty(&self) -> bool {
        match self {
            Self::Title { title, address_names } => title.is_empty() && address_names.is_empty(),
            Self::Person { first, last, address_names, phone_number } => {
                let phone_number = phone_number.as_deref().unwrap_or("");
                first.is_empty() && last.is_empty() && address_names.is_empty() && phone_number.is_empty()
            }
        }
    }

    pub fn first_name_first(&self) -> String {
        match self {
            Self::Title { title, .. } => title.clone(),
            Self::Person { first, last, .. } => format!("{first}{last}"),
        }
    }

    pub fn last_name_first(&self) -> String {
        match self {
            Self::Title { title, .. } => title.clone(),
            Self::Person { first, last, .. } => format!("{last}{first}"),
        }
    }

    pub fn matches(&self, host: &dyn Host, query: &str) -> bool {
        let tokens = self.tokens(host);
        let query = host.tokens(query, Transliteration::None);
        !query.is_empty() && query.iter().all(|part| tokens.iter().any(|token| part.is_prefix_of(token)))
    }

    pub fn tokens(&self, host: &dyn Host) -> Vec<Key> {
        let (names, address_names, phone_number) = match self {
            Self::Title { title, address_names } => (vec![title], address_names, None),
            Self::Person { first, last, address_names, phone_number } => {
                (vec![first, last], address_names, phone_number.as_ref())
            }
        };
        let names = names.into_iter().flat_map(|name| host.tokens(name, Transliteration::Combined));
        let others = address_names.iter().chain(phone_number);
        names.chain(others.flat_map(|name| host.tokens(name, Transliteration::None))).collect()
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Transliteration {
    None,
    Combined,
    Transliterated,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Peer {
    pub id: PeerId,
    pub name: PeerName,
    pub associated: Option<PeerId>,
    pub additional_associated: Option<PeerId>,
    pub associated_overrides_identity: bool,
    pub container: Option<PeerId>,
    pub notification_settings: Option<PeerId>,
    pub timeout: Option<u32>,
}

impl Peer {
    pub fn identity(&self) -> PeerId {
        self.associated.filter(|_| self.associated_overrides_identity).unwrap_or(self.id)
    }

    pub fn settings_peer(&self) -> PeerId {
        self.notification_settings.unwrap_or(self.id)
    }

    pub fn related(&self) -> impl Iterator<Item = PeerId> {
        [self.associated, self.additional_associated, self.container].into_iter().flatten()
    }
}

#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct CachedPeerData {
    pub peers: BTreeSet<PeerId>,
    pub messages: BTreeSet<MessageId>,
    pub associated_history: Option<MessageId>,
}

#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct AttributeInfo {
    pub peers: Vec<PeerId>,
    pub messages: Vec<MessageId>,
    pub media: Vec<MediaId>,
    pub stories: Vec<StoryId>,
    pub timestamp: Option<(u16, i32)>,
}

#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct MediaInfo {
    pub id: Option<MediaId>,
    pub peers: Vec<PeerId>,
    pub stories: Vec<StoryId>,
    pub media: Vec<MediaId>,
    pub indexable_text: Option<String>,
    pub is_likely_to_be_updated: bool,
    pub keeps_message_sending: bool,
}

pub struct AttributeMerge<'a> {
    pub previous_attributes: &'a [Object],
    pub previous_text: &'a str,
    pub text: &'a str,
}

pub trait Host {
    fn collection_item_index_keys(&self, item: &[u8]) -> Vec<Vec<u8>>;
    fn tokens(&self, text: &str, transliteration: Transliteration) -> Vec<Key>;
    fn peer(&self, peer: &[u8]) -> Peer;
    fn cached_peer_data(&self, data: &[u8]) -> CachedPeerData;
    fn notification_reset_timestamp(&self, settings: &[u8]) -> Option<i32>;
    fn attribute(&self, attribute: &[u8]) -> AttributeInfo;
    fn media(&self, media: &[u8]) -> MediaInfo;
    fn additional_chat(&self, item: &[u8]) -> AdditionalChat;

    fn is_same_media(&self, first: &[u8], second: &[u8]) -> bool {
        first == second
    }

    fn custom_tags(&self, _attributes: &[Object]) -> Vec<Vec<u8>> {
        Vec::new()
    }

    fn merge_attributes(&self, _attributes: &mut Vec<Object>, _merge: &AttributeMerge) {}

    fn counter_kinds(&self, _id: MessageId, _attributes: &[Object], _media: &[Object]) -> i32 {
        0
    }

    fn mark_counters_read(&self, _kinds: i32, _attributes: &mut Vec<Object>, _media: &mut Vec<Object>) {}

    fn kept_counter_kinds(&self, _id: PeerId, _peer: Option<&[u8]>, _thread: Option<i64>) -> i32 {
        KINDS.iter().sum()
    }

    fn counts_threads(&self, _peer: &[u8], _associated: Option<&[u8]>) -> bool {
        false
    }

    fn threads_are_peers(&self, _peer: &[u8], _associated: Option<&[u8]>) -> bool {
        false
    }

    fn shows_as_regular_chat(&self, _cached_data: &[u8]) -> bool {
        false
    }

    fn message_timeout(&self, _cached_data: &[u8]) -> Option<i32> {
        None
    }

    fn is_upgrade_message(&self, _message: &StoredMessage) -> bool {
        false
    }

    fn counter_tags(&self, _peer: &[u8], _is_contact: bool) -> i32 {
        0
    }

    fn counts_by_default(&self, _preferences: &PreferencesTable, _peer: &[u8]) -> bool {
        true
    }

    fn is_silenced(&self, _settings: &[u8], default: bool) -> bool {
        default
    }

    fn automatic_thread_info(&self, _peer: PeerId, _thread: i64) -> Option<ThreadInfo> {
        None
    }
}
