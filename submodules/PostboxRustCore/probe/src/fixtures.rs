use std::collections::{BTreeMap, BTreeSet};

use postbox_core::host::{CachedPeerData, MediaInfo, Object, Peer, PeerName, Transliteration};
use postbox_core::ids::{MediaId, MessageId, PeerId};
use postbox_core::key::Key;
use postbox_core::message::StoreMessage;
use postbox_core::seed::Seed;
use serde_json::{json, Value};

use crate::objects::{
    value, ATTACHMENT, CACHED_DATA, EXTRA_PEER, GAP_MEDIA, IDENTITY_CACHE, IDENTITY_PEER, INTEREST_MEDIA,
    LAST_ATTACHMENT, LINKED_MEDIA, LINKS, PENDING_MEDIA, SHARED_MEDIA, TIMING_PEER,
};
use crate::{int, interest, list, long, media_links, message_checks, message_gaps, replay, text};

pub const PEER_THREADS: i64 = 9930;

pub fn topics_preference() -> Key {
    Key::from(b"topics".to_vec())
}

pub fn text_message(id: MessageId, timestamp: i32, text: &str) -> StoreMessage {
    let mut message = StoreMessage::new(id, timestamp);
    message.data.text = text.to_owned();
    message
}

pub fn seed() -> Seed {
    Seed {
        global_id_namespaces: BTreeSet::from([(1, 0)]),
        text_index_namespaces: BTreeSet::from([0]),
        summary_tags: 8,
        chat_namespaces: BTreeSet::from([0]),
        topics_preference: topics_preference(),
        holes: BTreeMap::from([(3, BTreeMap::from([(0, BTreeSet::new())]))]),
        thread_holes: Box::new(|peer, thread| if peer == 3 && thread.is_some() { vec![0] } else { Vec::new() }),
        ..Seed::default()
    }
}

fn peer_id(value: &Value) -> Option<PeerId> {
    value.as_i64().map(PeerId::from_i64)
}

fn title_name(title: &str) -> PeerName {
    PeerName::Title { title: title.to_owned(), address_names: Vec::new() }
}

fn identity_name(fields: &Value) -> PeerName {
    let title = text(&fields[1]).to_owned();
    let address_names = list(&fields[2]).iter().map(|name| text(name).to_owned()).collect();
    match fields[4].as_str() {
        Some(last) => PeerName::Person {
            first: title,
            last: last.to_owned(),
            address_names,
            phone_number: fields[5].as_str().map(str::to_owned),
        },
        None => PeerName::Title { title, address_names },
    }
}

pub fn peer(object: &[u8]) -> Peer {
    let fields = value(object);
    let plain = Peer {
        id: PeerId::from_i64(long(&fields[0])),
        name: title_name(""),
        associated: None,
        additional_associated: None,
        associated_overrides_identity: false,
        container: None,
        notification_settings: None,
        timeout: None,
    };
    if TIMING_PEER.is(object) {
        Peer { name: title_name("timing"), timeout: fields[1].as_u64().map(|timeout| timeout as u32), ..plain }
    } else if EXTRA_PEER.is(object) {
        Peer { name: title_name("Owner"), additional_associated: peer_id(&fields[1]), ..plain }
    } else if IDENTITY_PEER.is(object) {
        Peer {
            name: identity_name(&fields),
            associated: peer_id(&fields[6]),
            additional_associated: peer_id(&fields[7]),
            associated_overrides_identity: fields[3] == true,
            container: peer_id(&fields[8]),
            notification_settings: peer_id(&fields[9]),
            ..plain
        }
    } else {
        Peer {
            name: title_name(text(&fields[1])),
            container: peer_id(&fields[2]),
            associated: peer_id(&fields[3]),
            associated_overrides_identity: fields[4] == true,
            ..plain
        }
    }
}

pub fn title(peer: Option<&Object>) -> Option<String> {
    peer.map(|peer| text(&value(peer)[1]).to_owned())
}

pub fn is_forum(peer: &[u8]) -> bool {
    value(peer)[5] == true
}

pub fn cached_data(peers: Value, history: Option<MessageId>) -> Object {
    let peers: BTreeSet<_> = list(&peers).iter().map(long).collect();
    let history = history.map_or(Value::Null, |id| json!([id.peer.to_i64(), id.namespace, id.id]));
    CACHED_DATA.object(&json!([peers, history[0], history[1], history[2]]))
}

pub fn cached_peer_data(object: &[u8]) -> CachedPeerData {
    let fields = value(object);
    if LINKS.is(object) {
        return CachedPeerData {
            messages: replay::linked(&fields).messages.into_iter().collect(),
            ..CachedPeerData::default()
        };
    }
    let peers = list(&fields[0]).iter().filter_map(peer_id).collect();
    if IDENTITY_CACHE.is(object) {
        let id = |id: &[Value]| MessageId { peer: PeerId::from_i64(long(&id[0])), namespace: 0, id: int(&id[1]) };
        let messages = list(&fields[1]).chunks(2).map(id).collect();
        return CachedPeerData { peers, messages, ..CachedPeerData::default() };
    }
    let associated_history =
        peer_id(&fields[1]).map(|peer| MessageId { peer, namespace: int(&fields[2]), id: int(&fields[3]) });
    CachedPeerData { peers, associated_history, ..CachedPeerData::default() }
}

pub fn media_id(id: i64) -> MediaId {
    MediaId { namespace: 22, id }
}

pub fn interest_media_id(id: i64) -> MediaId {
    MediaId { namespace: 23, id }
}

pub fn media(object: &[u8]) -> MediaInfo {
    let fields = value(object);
    if SHARED_MEDIA.is(object) {
        interest::shared_info(&fields)
    } else if ATTACHMENT.is(object) {
        replay::attached(&fields)
    } else if GAP_MEDIA.is(object) {
        message_gaps::media_info(&fields)
    } else if LAST_ATTACHMENT.is(object) {
        message_checks::media_info(&fields)
    } else if LINKED_MEDIA.is(object) {
        media_links::media_info(&fields)
    } else if PENDING_MEDIA.is(object) {
        MediaInfo { keeps_message_sending: fields == true, ..MediaInfo::default() }
    } else {
        let media_id = if INTEREST_MEDIA.is(object) { interest_media_id } else { media_id };
        MediaInfo { id: fields[0].as_i64().map(media_id), ..MediaInfo::default() }
    }
}

pub fn reset_timestamp(settings: &[u8]) -> Option<i32> {
    value(settings)[1].as_i64().map(|timestamp| timestamp as i32)
}

pub fn is_silenced(settings: &[u8]) -> bool {
    let settings = value(settings);
    settings == true || settings.as_i64().or(settings[0].as_i64()).is_some_and(|value| value > 0)
}

const CYRILLIC: [&str; 32] = [
    "a", "b", "v", "g", "d", "e", "z", "z", "i", "j", "k", "l", "m", "n", "o", "p", "r", "s", "t", "u", "f", "h", "c",
    "c", "s", "s", "", "y", "", "e", "u", "a",
];

fn latin(text: &str) -> String {
    let place = |letter: char| usize::try_from(u32::from(letter).checked_sub(u32::from('а'))?).ok();
    let part = |letter: char| match place(letter).and_then(|place| CYRILLIC.get(place)) {
        Some(latin) => (*latin).to_owned(),
        None => letter.to_string(),
    };
    text.chars().map(part).collect()
}

pub fn tokens(text: &str, transliteration: Transliteration) -> Vec<Key> {
    let text = text.to_lowercase();
    let text = match transliteration {
        Transliteration::None => text,
        Transliteration::Combined => format!("{text} {}", latin(&text)),
        Transliteration::Transliterated => latin(&text),
    };
    let mut tokens: Vec<Key> = Vec::new();
    for word in text.split(|letter: char| !letter.is_alphanumeric()).filter(|word| !word.is_empty()) {
        let token = Key::from(word.encode_utf16().flat_map(u16::to_le_bytes).collect::<Vec<u8>>());
        if !tokens.contains(&token) {
            tokens.push(token);
        }
    }
    tokens
}
